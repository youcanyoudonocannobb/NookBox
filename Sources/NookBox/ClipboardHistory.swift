import AppKit
import Combine
import CryptoKit
import ImageIO
import UniformTypeIdentifiers

enum ClipboardFailure: LocalizedError {
    case empty, write, missing
    var errorDescription: String? {
        switch self {
        case .empty: return "这条剪贴板内容无法读取。"
        case .write: return "无法写入系统剪贴板，请重试。"
        case .missing: return "原文件已被移动或删除，无法再次复制。"
        }
    }
}

enum ClipboardReadOutcome<Value: Sendable>: Sendable {
    case value(Value?)
    case timedOut
    case busy
}

/// Runs potentially blocking AppKit pasteboard IPC reads off the main actor on
/// a strictly capped pool of dedicated threads so a stalled/restricted remote
/// desktop pasteboard (e.g. Windows App / RDP with clipboard disabled) can
/// never freeze the UI or starve Swift's cooperative thread pool.
final class PasteboardReadRunner: @unchecked Sendable {
    static let shared = PasteboardReadRunner(maxWorkers: 2)

    private let lock = NSLock()
    private let maxWorkers: Int
    private var activeWorkers = 0
    private let timeoutQueue = DispatchQueue(label: "dev.nookbox.pasteboard-timeout", qos: .utility)

    init(maxWorkers: Int = 2) {
        self.maxWorkers = max(1, maxWorkers)
    }

    var activeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return activeWorkers
    }

    private final class CompletionBox: @unchecked Sendable {
        private let lock = NSLock()
        private var completed = false
        func tryComplete() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            if completed { return false }
            completed = true
            return true
        }
    }

    func run<Value: Sendable>(timeout: TimeInterval,
                              operation: @escaping @Sendable () -> Value?) async -> ClipboardReadOutcome<Value> {
        let canStart: Bool = lock.withLock {
            guard activeWorkers < maxWorkers else { return false }
            activeWorkers += 1
            return true
        }
        guard canStart else { return .busy }

        let completion = CompletionBox()

        return await withCheckedContinuation { continuation in
            let finish: @Sendable (ClipboardReadOutcome<Value>) -> Void = { outcome in
                if completion.tryComplete() {
                    continuation.resume(returning: outcome)
                }
            }

            let delay = max(0.05, timeout)
            timeoutQueue.asyncAfter(deadline: .now() + delay) {
                finish(.timedOut)
            }

            let thread = Thread { [weak self] in
                let result = autoreleasepool { operation() }
                self?.lock.withLock {
                    if let self, self.activeWorkers > 0 { self.activeWorkers -= 1 }
                }
                finish(.value(result))
            }
            thread.name = "dev.nookbox.pasteboard-reader"
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }
}

struct ClipboardSelectionReadResult: Sendable {
    let text: String?
    let hasDisallowedType: Bool
    let foreignSource: Bool
    let hasTypes: Bool
}

struct ClipboardSnapshot: Codable, Sendable {
    var items: [[String: Data]]
    static let maximumBytes = 64 * 1024 * 1024

    static func read(_ pasteboard: NSPasteboard, forRestoration: Bool = false, deadline: Date? = nil) -> Self? {
        let change = pasteboard.changeCount
        guard let source = pasteboard.pasteboardItems else { return nil }
        let excluded = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]
        guard !source.contains(where: { item in excluded.contains { item.types.contains(NSPasteboard.PasteboardType($0)) } }) else { return nil }
        let preferredOrder: [String] = [
            NSPasteboard.PasteboardType.string.rawValue,
            NSPasteboard.PasteboardType.png.rawValue,
            NSPasteboard.PasteboardType.fileURL.rawValue,
            UTType.gif.identifier,
            NSPasteboard.PasteboardType.tiff.rawValue,
            "org.nspasteboard.source"
        ]
        var remaining = maximumBytes
        var items: [[String: Data]] = []
        for item in source {
            if let deadline, Date() >= deadline { return nil }
            let rawTypes = item.types
            let sortedTypes = rawTypes.sorted { lhs, rhs in
                let li = preferredOrder.firstIndex(of: lhs.rawValue) ?? Int.max
                let ri = preferredOrder.firstIndex(of: rhs.rawValue) ?? Int.max
                return li < ri
            }
            var values: [String: Data] = [:]
            for type in sortedTypes {
                if let deadline, Date() >= deadline { return nil }
                guard let data = item.data(forType: type), data.count <= remaining,
                      forRestoration || !data.isEmpty else {
                    if forRestoration { return nil }
                    continue
                }
                values[type.rawValue] = data
                remaining -= data.count
            }
            if !values.isEmpty { items.append(values) }
            else if forRestoration { return nil }
        }
        guard pasteboard.changeCount == change else { return nil }
        return items.isEmpty && !forRestoration ? nil : Self(items: items)
    }

    static func readWithTimeout(pasteboardName: String,
                                forRestoration: Bool = false,
                                timeout: TimeInterval = 0.6,
                                runner: PasteboardReadRunner = .shared) async -> ClipboardReadOutcome<Self> {
        let deadline = Date().addingTimeInterval(max(0.05, timeout))
        return await runner.run(timeout: timeout) {
            let board = NSPasteboard(name: NSPasteboard.Name(pasteboardName))
            return Self.read(board, forRestoration: forRestoration, deadline: deadline)
        }
    }

    static func readSelectionTextWithTimeout(pasteboardName: String,
                                             sourceID: String?,
                                             timeout: TimeInterval = 0.45,
                                             runner: PasteboardReadRunner = .shared) async -> ClipboardReadOutcome<ClipboardSelectionReadResult> {
        return await runner.run(timeout: timeout) {
            let board = NSPasteboard(name: NSPasteboard.Name(pasteboardName))
            let types = board.types ?? []
            if types.isEmpty {
                return ClipboardSelectionReadResult(text: nil, hasDisallowedType: false, foreignSource: false, hasTypes: false)
            }
            if types.contains(NSPasteboard.PasteboardType("org.nspasteboard.source")),
               let writer = board.string(forType: NSPasteboard.PasteboardType("org.nspasteboard.source")),
               writer != sourceID {
                return ClipboardSelectionReadResult(text: nil, hasDisallowedType: false, foreignSource: true, hasTypes: true)
            }
            let excluded = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                            NSPasteboard.PasteboardType.fileURL.rawValue]
            if excluded.contains(where: { types.contains(NSPasteboard.PasteboardType($0)) }) {
                return ClipboardSelectionReadResult(text: nil, hasDisallowedType: true, foreignSource: false, hasTypes: true)
            }
            let text = board.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return ClipboardSelectionReadResult(text: text, hasDisallowedType: false, foreignSource: false, hasTypes: true)
        }
    }

    static func readImageAndTextWithTimeout(pasteboardName: String,
                                            timeout: TimeInterval = 0.6,
                                            runner: PasteboardReadRunner = .shared) async -> ClipboardReadOutcome<(Data?, String?)> {
        let deadline = Date().addingTimeInterval(max(0.05, timeout))
        return await runner.run(timeout: timeout) {
            let board = NSPasteboard(name: NSPasteboard.Name(pasteboardName))
            guard let snapshot = Self.read(board, forRestoration: false, deadline: deadline) else {
                return (nil, nil)
            }
            return (snapshot.imageData, snapshot.text)
        }
    }

    var fingerprint: String {
        var hash = SHA256()
        for item in items {
            hash.update(data: Data([0]))
            for type in item.keys.sorted() {
                let data = item[type]!
                hash.update(data: Data("\(type.utf8.count):\(type):\(data.count):".utf8))
                hash.update(data: data)
            }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    var text: String? {
        for item in items {
            if let data = item[NSPasteboard.PasteboardType.string.rawValue], let value = String(data: data, encoding: .utf8) { return value }
        }
        return nil
    }

    var fileURLs: [URL] {
        items.flatMap { item -> [URL] in
            if let data = item[NSPasteboard.PasteboardType.fileURL.rawValue],
               let string = String(data: data, encoding: .utf8), let url = URL(string: string), url.isFileURL { return [url] }
            if let data = item["NSFilenamesPboardType"],
               let names = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String] {
                return names.map { URL(fileURLWithPath: $0) }
            }
            return []
        }
    }

    var imageData: Data? {
        for type in [UTType.gif.identifier, NSPasteboard.PasteboardType.png.rawValue, NSPasteboard.PasteboardType.tiff.rawValue] {
            if let data = items.first(where: { $0[type] != nil })?[type] { return data }
        }
        return nil
    }

    func write(to pasteboard: NSPasteboard) throws {
        guard !items.isEmpty else { throw ClipboardFailure.empty }
        guard fileURLs.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { throw ClipboardFailure.missing }
        try restore(to: pasteboard)
    }

    fileprivate func restore(to pasteboard: NSPasteboard) throws {
        let objects = items.map { values -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in values { item.setData(data, forType: NSPasteboard.PasteboardType(type)) }
            return item
        }
        pasteboard.clearContents()
        if !objects.isEmpty && !pasteboard.writeObjects(objects) { throw ClipboardFailure.write }
    }

    /// PNG bytes for the pasteboard and the history payload.
    static func pngData(of image: NSImage) throws -> Data {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else { throw ClipboardFailure.empty }
        return png
    }

    /// PNG only: the pasteboard still answers `public.tiff` through the
    /// system's own conversion, so an extra uncompressed TIFF (tens of MB for a
    /// Retina screenshot) would only slow the copy, the fingerprint and every
    /// history write. `screencapture -c` publishes PNG alone for the same reason.
    static func image(_ image: NSImage) throws -> Self { try Self.image(pngData: pngData(of: image)) }

    static func image(pngData png: Data) throws -> Self {
        guard !png.isEmpty else { throw ClipboardFailure.empty }
        return Self(items: [[NSPasteboard.PasteboardType.png.rawValue: png]])
    }

    static func file(_ url: URL) throws -> Self {
        guard url.isFileURL, FileManager.default.fileExists(atPath: url.path) else { throw ClipboardFailure.missing }
        var values = [NSPasteboard.PasteboardType.fileURL.rawValue: Data(url.absoluteString.utf8)]
        if url.pathExtension.lowercased() == "gif" {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            if data.count <= maximumBytes / 2 { values[UTType.gif.identifier] = data }
            if let source = CGImageSourceCreateWithURL(url as CFURL, nil), let frame = CGImageSourceCreateImageAtIndex(source, 0, nil),
               let png = NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]) {
                values[NSPasteboard.PasteboardType.png.rawValue] = png
            }
        }
        return Self(items: [values])
    }
}

struct ClipboardPreviewData {
    var text: String?
    var image: NSImage?
    var mediaURL: URL?
}

struct ClipboardEntry: Codable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case text, image, gif, video, files, other
        var title: String {
            switch self {
            case .text: return L("文字")
            case .image: return L("图片")
            case .gif: return "GIF"
            case .video: return L("视频")
            case .files: return L("文件")
            case .other: return L("其他")
            }
        }
        var symbol: String {
            switch self {
            case .text: return "text.alignleft"
            case .image: return "photo"
            case .gif: return "photo.on.rectangle.angled"
            case .video: return "film"
            case .files: return "doc.on.doc"
            case .other: return "doc.on.clipboard"
            }
        }
    }
    let id: UUID
    var createdAt: Date
    let fingerprint: String
    let kind: Kind
    let summary: String
    let ownedFileName: String?
    var isPinned: Bool

    private enum CodingKeys: String, CodingKey {
        case id, createdAt, fingerprint, kind, summary, ownedFileName, isPinned
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        fingerprint = try container.decode(String.self, forKey: .fingerprint)
        kind = try container.decode(Kind.self, forKey: .kind)
        summary = try container.decode(String.self, forKey: .summary)
        ownedFileName = try container.decodeIfPresent(String.self, forKey: .ownedFileName)
        isPinned = try container.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
    }

    init(snapshot: ClipboardSnapshot, ownedFileName: String? = nil) {
        id = UUID()
        createdAt = Date()
        fingerprint = snapshot.fingerprint
        self.ownedFileName = ownedFileName
        isPinned = false
        let urls = snapshot.fileURLs
        if snapshot.items.contains(where: { $0[UTType.gif.identifier] != nil }) || urls.first?.pathExtension.lowercased() == "gif" {
            kind = .gif
        } else if let url = urls.first, UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) == true {
            kind = .video
        } else if snapshot.imageData != nil { kind = .image }
        else if !urls.isEmpty { kind = .files }
        else if snapshot.text != nil { kind = .text }
        else { kind = .other }
        if !urls.isEmpty { summary = urls.map(\.lastPathComponent).joined(separator: "\n") }
        else if let text = snapshot.text { summary = String(text.prefix(1000)) }
        else { summary = kind == .image ? L("截图与图片") : kind.title }
    }
}

enum ClipboardSection: String, CaseIterable, Identifiable {
    case history
    case tools

    var id: String { rawValue }
    var title: String { L(self == .history ? "历史" : "快捷工具") }
}

@MainActor
final class ClipboardHistory: ObservableObject {
    static let retentionOptions = [1, 3, 7, 15, 30, 45]
    static let defaultRetentionDays = 45

    @Published private(set) var entries: [ClipboardEntry] = []
    @Published private(set) var message = "复制的内容会显示在这里。"
    @Published var search = ""
    @Published var filter: ClipboardEntry.Kind?
    @Published var filterPinnedOnly = false
    @Published var selectedID: UUID?
    @Published var section: ClipboardSection = .history
    @Published var isImagePickerMode = false
    @Published var retentionDays: Int {
        didSet {
            preferences.set(retentionDays, forKey: "clipboard.retentionDays")
            pruneExpiredEntries()
        }
    }
    @Published var monitorsSystem: Bool {
        didSet { preferences.set(monitorsSystem, forKey: "clipboard.monitor"); observedChange = pasteboard.changeCount }
    }
    private let directory: URL
    private let pasteboard: NSPasteboard
    private let preferences: UserDefaults
    private let limit: Int?
    private let readTimeout: TimeInterval
    private let selectionReadTimeout: TimeInterval
    private let readRunner: PasteboardReadRunner
    private let snapshotReader: (@Sendable (String, Bool, TimeInterval) async -> ClipboardReadOutcome<ClipboardSnapshot>)?
    private let selectionReader: (@Sendable (String, String?, TimeInterval) async -> ClipboardReadOutcome<ClipboardSelectionReadResult>)?
    private var observedChange: Int
    private var readingSelection = false
    private var activeCaptureChange: Int?
    private var activeCaptureTask: Task<Void, Never>?
    private var timedOutChangeCounts: [Int] = []
    private var consecutiveTimeouts = 0
    private var cooldownUntil: Date = .distantPast
    private var lastKnownClipboardFileURLs: Set<URL> = []
    private var lastPublishedChange: Int?
    private(set) var lastSelectionReadTimedOut = false
    private var timer: Timer?
    private var lastPrunedDay: Date?
    private var storageAvailable = true
    private var previews: [UUID: NSImage] = [:]
    private var reservedMedia: Set<String> = []
    private var indexURL: URL { directory.appendingPathComponent("history.json") }
    private var mediaDirectory: URL { directory.appendingPathComponent("Media", isDirectory: true) }
    var canReadInBackground: Bool {
        if #available(macOS 15.4, *), pasteboard.name == NSPasteboard.general.name {
            return pasteboard.accessBehavior == .alwaysAllow
        }
        return true
    }
    var filteredEntries: [ClipboardEntry] {
        entries.filter { entry in
            (!filterPinnedOnly || entry.isPinned) &&
                (filter == nil || entry.kind == filter) &&
                (search.isEmpty || entry.summary.localizedCaseInsensitiveContains(search) || entry.kind.title.localizedCaseInsensitiveContains(search))
        }
    }

    func prepareForDisplay(initialFilter: ClipboardEntry.Kind? = nil, imagePickerMode: Bool = false) {
        captureCurrent()
        section = .history
        search = ""
        filter = initialFilter
        filterPinnedOnly = false
        isImagePickerMode = imagePickerMode
        selectedID = filteredEntries.first?.id
    }

    func prepareForTools() {
        captureCurrent()
        section = .tools
        search = ""
        filter = nil
        filterPinnedOnly = false
        isImagePickerMode = false
    }

    func moveSelection(_ delta: Int) {
        let rows = filteredEntries
        guard !rows.isEmpty else { selectedID = nil; return }
        let current = rows.firstIndex(where: { $0.id == selectedID }) ?? (delta > 0 ? -1 : rows.count)
        selectedID = rows[min(rows.count - 1, max(0, current + delta))].id
    }

    init(directory: URL,
         pasteboard: NSPasteboard = .general,
         preferences: UserDefaults = .standard,
         limit: Int? = nil,
         readTimeout: TimeInterval = 0.6,
         selectionReadTimeout: TimeInterval = 0.45,
         readRunner: PasteboardReadRunner = .shared,
         snapshotReader: (@Sendable (String, Bool, TimeInterval) async -> ClipboardReadOutcome<ClipboardSnapshot>)? = nil,
         selectionReader: (@Sendable (String, String?, TimeInterval) async -> ClipboardReadOutcome<ClipboardSelectionReadResult>)? = nil) {
        self.directory = directory.standardizedFileURL.resolvingSymlinksInPath()
        self.pasteboard = pasteboard
        self.preferences = preferences
        self.limit = limit.map { max(1, $0) }
        self.readTimeout = max(0.05, readTimeout)
        self.selectionReadTimeout = max(0.05, selectionReadTimeout)
        self.readRunner = readRunner
        self.snapshotReader = snapshotReader
        self.selectionReader = selectionReader
        let retentionMigrationKey = "clipboard.retentionDays.default45.v1"
        let storedRetention = preferences.integer(forKey: "clipboard.retentionDays")
        if !preferences.bool(forKey: retentionMigrationKey) {
            // Preserve explicit shorter choices; move fresh installs and the old 30-day default to 45 days.
            let migrated = (storedRetention > 0 && storedRetention < 30 && Self.retentionOptions.contains(storedRetention))
                ? storedRetention : Self.defaultRetentionDays
            retentionDays = migrated
            preferences.set(migrated, forKey: "clipboard.retentionDays")
            preferences.set(true, forKey: retentionMigrationKey)
        } else if Self.retentionOptions.contains(storedRetention) {
            retentionDays = storedRetention
        } else if storedRetention > (Self.retentionOptions.last ?? Self.defaultRetentionDays) {
            retentionDays = Self.retentionOptions.last ?? Self.defaultRetentionDays
        } else {
            retentionDays = Self.defaultRetentionDays
        }
        monitorsSystem = preferences.object(forKey: "clipboard.monitor") as? Bool ?? true
        observedChange = pasteboard.changeCount
        do {
            try FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            if FileManager.default.fileExists(atPath: indexURL.path) {
                let decoded = try JSONDecoder().decode([ClipboardEntry].self, from: Data(contentsOf: indexURL))
                    .filter { FileManager.default.fileExists(atPath: payloadURL($0).path) }
                entries = pinnedFirst(decoded)
                pruneExpiredEntries()
            }
        } catch {
            storageAvailable = false
            message = "剪贴板历史读取失败，原文件已保留；仍可复制新内容。"
        }
    }

    static let silentResetChangeCountKey = "clipboard.silentResetChangeCount.v1"

    var hasActiveCaptureInFlight: Bool {
        activeCaptureTask != nil || readingSelection
    }

    func start(skipInitialCaptureIfUnchangedFrom previousChangeCount: Int? = nil) {
        guard timer == nil else { return }
        if let previousChangeCount, pasteboard.changeCount == previousChangeCount {
            observedChange = pasteboard.changeCount
        } else if monitorsSystem && canReadInBackground {
            captureCurrent()
        }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        activeCaptureTask?.cancel()
        activeCaptureTask = nil
        activeCaptureChange = nil
    }
    func reportCopyError(_ error: Error) { message = "复制失败：\(error.localizedDescription)" }
    func report(_ value: String) { message = value }

    func waitForPendingCapture() async {
        while let task = activeCaptureTask {
            await task.value
        }
    }

    func poll() {
        guard !readingSelection else { return }
        let today = Calendar.current.startOfDay(for: Date())
        if lastPrunedDay != today {
            pruneExpiredEntries(now: today)
            lastPrunedDay = today
        }
        let current = pasteboard.changeCount
        guard current != observedChange else { return }
        guard !timedOutChangeCounts.contains(current) else {
            observedChange = current
            return
        }
        guard Date() >= cooldownUntil else { return }
        guard canReadInBackground else {
            let notice = "系统尚未允许后台读取；打开面板可读取当前内容，允许系统剪贴板访问后可自动记录。"
            if monitorsSystem && message != notice { message = notice }
            return
        }
        if monitorsSystem {
            startAsyncCapture(changeCount: current, ignoreCooldown: false)
        } else {
            observedChange = current
        }
    }

    func captureCurrent() {
        guard !readingSelection else { return }
        let current = pasteboard.changeCount
        guard !timedOutChangeCounts.contains(current) else {
            observedChange = current
            return
        }
        startAsyncCapture(changeCount: current, ignoreCooldown: true)
    }

    private func startAsyncCapture(changeCount: Int, ignoreCooldown: Bool) {
        if !ignoreCooldown && Date() < cooldownUntil { return }
        if activeCaptureChange == changeCount { return }
        activeCaptureTask?.cancel()
        activeCaptureChange = changeCount
        let boardName = pasteboard.name.rawValue
        let timeout = readTimeout
        let runner = readRunner
        let customReader = snapshotReader
        activeCaptureTask = Task { @MainActor [weak self] in
            defer {
                if let self, self.activeCaptureChange == changeCount {
                    self.activeCaptureChange = nil
                    self.activeCaptureTask = nil
                }
            }
            let outcome: ClipboardReadOutcome<ClipboardSnapshot>
            if let customReader {
                outcome = await customReader(boardName, false, timeout)
            } else {
                outcome = await ClipboardSnapshot.readWithTimeout(pasteboardName: boardName,
                                                                    forRestoration: false,
                                                                    timeout: timeout,
                                                                    runner: runner)
            }
            guard let self, !Task.isCancelled else { return }
            switch outcome {
            case .value(let snapshot):
                self.consecutiveTimeouts = 0
                self.cooldownUntil = .distantPast
                // Only advance observedChange when we finished reading the same changeCount;
                // a newer copy that arrived in flight will be picked up by the next poll.
                if self.pasteboard.changeCount == changeCount {
                    self.observedChange = changeCount
                    if let snapshot {
                        self.lastKnownClipboardFileURLs = Set(snapshot.fileURLs.map { $0.standardizedFileURL.resolvingSymlinksInPath() })
                        self.record(snapshot)
                    } else {
                        self.lastKnownClipboardFileURLs = []
                    }
                }
            case .timedOut:
                self.recordReadTimeout(changeCount: changeCount)
            case .busy:
                // Leave observedChange untouched so we retry once a worker frees up,
                // without spamming the user or piling up threads.
                break
            }
        }
    }

    private func recordReadTimeout(changeCount: Int) {
        if !timedOutChangeCounts.contains(changeCount) {
            timedOutChangeCounts.append(changeCount)
            if timedOutChangeCounts.count > 16 {
                timedOutChangeCounts.removeFirst(timedOutChangeCounts.count - 16)
            }
        }
        if pasteboard.changeCount == changeCount {
            observedChange = changeCount
        }
        consecutiveTimeouts += 1
        if consecutiveTimeouts >= 2 {
            cooldownUntil = Date().addingTimeInterval(3.0)
        }
        message = "当前应用的剪贴板响应超时（可能已禁止复制），已跳过本次读取。"
    }

    /// Only consume newly copied plain text. Leave newer user copies and other apps' writes alone.
    ///
    /// `requestCopy` receives the attempt number: an app that dropped the first
    /// ⌘C wrote nothing, so sending it again through another event path is safe.
    /// Once the pasteboard changed, no further copy is ever requested.
    func textFromSelectionCopy(sourceID: String?, stillFocused: () -> Bool,
                               requestCopy: (Int) -> Bool) async -> String? {
        lastSelectionReadTimedOut = false
        guard !readingSelection, stillFocused() else { return nil }
        let before = pasteboard.changeCount
        let boardName = pasteboard.name.rawValue
        let restoreTimeout = selectionReadTimeout
        let runner = readRunner
        let customSnapshotReader = snapshotReader
        let customSelectionReader = selectionReader

        readingSelection = true
        defer { readingSelection = false }

        // Best effort & bounded off the main actor: a stalled remote-desktop
        // pasteboard must never freeze the app while snapshotting prior content.
        let previousOutcome: ClipboardReadOutcome<ClipboardSnapshot>
        if let customSnapshotReader {
            previousOutcome = await customSnapshotReader(boardName, true, restoreTimeout)
        } else {
            previousOutcome = await ClipboardSnapshot.readWithTimeout(pasteboardName: boardName,
                                                                        forRestoration: true,
                                                                        timeout: restoreTimeout,
                                                                        runner: runner)
        }
        let previous: ClipboardSnapshot?
        switch previousOutcome {
        case .value(let snapshot):
            previous = snapshot
        case .timedOut:
            recordReadTimeout(changeCount: before)
            lastSelectionReadTimedOut = true
            return nil
        case .busy:
            return nil
        }

        guard pasteboard.changeCount == before, stillFocused() else { return nil }
        for attempt in 0..<2 {
            guard stillFocused(), !Task.isCancelled, requestCopy(attempt) else { return nil }
            for _ in 0..<25 {
                guard stillFocused(), !Task.isCancelled else { return nil }
                let change = pasteboard.changeCount
                if change == before {
                    do { try await Task.sleep(for: .milliseconds(20)) } catch { return nil }
                    continue
                }
                // The pasteboard moved, so this is the copy we asked for. A
                // second write means someone else copied in the meantime:
                // leave their content alone instead of reading or restoring.
                guard change == before + 1 else { return nil }

                let readOutcome: ClipboardReadOutcome<ClipboardSelectionReadResult>
                if let customSelectionReader {
                    readOutcome = await customSelectionReader(boardName, sourceID, restoreTimeout)
                } else {
                    readOutcome = await ClipboardSnapshot.readSelectionTextWithTimeout(pasteboardName: boardName,
                                                                                       sourceID: sourceID,
                                                                                       timeout: restoreTimeout,
                                                                                       runner: runner)
                }
                let result: ClipboardSelectionReadResult
                switch readOutcome {
                case .value(let parsed):
                    guard let parsed else { return nil }
                    result = parsed
                case .timedOut:
                    recordReadTimeout(changeCount: change)
                    lastSelectionReadTimedOut = true
                    return nil
                case .busy:
                    return nil
                }

                if !result.hasTypes {
                    do { try await Task.sleep(for: .milliseconds(20)) } catch { return nil }
                    continue
                }
                if result.foreignSource { return nil }
                let text = result.hasDisallowedType ? nil : result.text
                guard pasteboard.changeCount == change, stillFocused() else { return nil }
                if let previous {
                    do {
                        try previous.restore(to: pasteboard)
                        observedChange = pasteboard.changeCount
                        lastKnownClipboardFileURLs = Set(previous.fileURLs.map { $0.standardizedFileURL.resolvingSymlinksInPath() })
                    } catch { reportCopyError(error); return nil }
                } else {
                    // Nothing to restore, so keep the temporary copy out of the history.
                    observedChange = pasteboard.changeCount
                }
                consecutiveTimeouts = 0
                cooldownUntil = .distantPast
                return text?.isEmpty == false ? text : nil
            }
            // No write at all: the app dropped the event, so asking again is safe.
            // If the pasteboard already moved (even with empty types), never send a second ⌘C.
            guard pasteboard.changeCount == before else { return nil }
        }
        return nil
    }

    func copyImage(_ image: NSImage) throws { try publish(ClipboardSnapshot.image(image)) }
    /// Publishes PNG bytes that are already encoded, so the screenshot is not
    /// compressed twice when the same data also goes to the history store.
    func copyImage(pngData png: Data) throws { try publish(ClipboardSnapshot.image(pngData: png)) }
    func copyText(_ text: String,
                  successMessage: String = "已复制到剪贴板，可按 ⌘V 粘贴。") throws {
        try publish(ClipboardSnapshot(items: [[NSPasteboard.PasteboardType.string.rawValue: Data(text.utf8)]]),
                    successMessage: successMessage)
    }

    func makeMediaURL(fileExtension: String) throws -> URL {
        guard ["mp4", "gif"].contains(fileExtension) else { throw ClipboardFailure.empty }
        try FileManager.default.createDirectory(at: mediaDirectory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let url = mediaDirectory.appendingPathComponent("\(AppIdentity.mediaFilePrefix)\(UUID().uuidString).\(fileExtension)")
        reservedMedia.insert(url.lastPathComponent)
        return url
    }

    func copyMedia(_ url: URL) throws {
        guard ownedMediaURL(url.lastPathComponent) == url.standardizedFileURL.resolvingSymlinksInPath() else { throw ClipboardFailure.missing }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try publish(ClipboardSnapshot.file(url), ownedFileName: url.lastPathComponent)
        reservedMedia.remove(url.lastPathComponent)
    }

    func discardUnpublishedMedia(_ url: URL) {
        guard let owned = ownedMediaURL(url.lastPathComponent), owned == url.standardizedFileURL.resolvingSymlinksInPath(),
              !entries.contains(where: { $0.ownedFileName == owned.lastPathComponent }) else { return }
        if lastKnownClipboardFileURLs.contains(owned) { return }
        reservedMedia.remove(url.lastPathComponent)
        try? FileManager.default.removeItem(at: owned)
    }

    func copy(_ entry: ClipboardEntry) throws {
        let snapshot = try load(entry)
        try snapshot.write(to: pasteboard)
        observedChange = pasteboard.changeCount
        lastPublishedChange = observedChange
        consecutiveTimeouts = 0
        cooldownUntil = .distantPast
        lastKnownClipboardFileURLs = Set(snapshot.fileURLs.map { $0.standardizedFileURL.resolvingSymlinksInPath() })
        record(snapshot, ownedFileName: entry.ownedFileName)
        message = "已复制\(entry.kind.title)，可按 ⌘V 粘贴。"
    }

    func clearPreviewCache() {
        previews.removeAll(keepingCapacity: false)
    }

    func preview(_ entry: ClipboardEntry) -> NSImage? {
        if let cached = previews[entry.id] { return cached }
        guard entry.kind == .image || entry.kind == .gif, let snapshot = try? load(entry) else { return nil }
        let source: CGImageSource?
        if let data = snapshot.imageData { source = CGImageSourceCreateWithData(data as CFData, nil) }
        else if let url = snapshot.fileURLs.first { source = CGImageSourceCreateWithURL(url as CFURL, nil) }
        else { source = nil }
        guard let source, let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 240,
            kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: thumbnail, size: CGSize(width: thumbnail.width, height: thumbnail.height))
        if previews.count >= 60 {
            previews.removeAll(keepingCapacity: true)
        }
        previews[entry.id] = image
        return image
    }

    /// Loads the full-resolution image (and optional display filename) from a
    /// clipboard history entry for image tools such as the watermark editor.
    func loadImage(for entry: ClipboardEntry) -> (NSImage, String?)? {
        guard let snapshot = try? load(entry) else { return nil }
        if let data = snapshot.imageData, let image = NSImage(data: data) {
            let name = snapshot.fileURLs.first?.lastPathComponent ?? L("剪贴板图片")
            return (image, name)
        }
        for url in snapshot.fileURLs {
            if let image = NSImage(contentsOf: url) {
                return (image, url.lastPathComponent)
            }
        }
        return nil
    }

    /// Full plain text for the hover preview (the row summary is capped).
    func fullText(for entry: ClipboardEntry) -> String? {
        guard entry.kind == .text, let snapshot = try? load(entry) else { return nil }
        return snapshot.text
    }

    /// Backing file for video and GIF hover previews.
    func mediaFileURL(for entry: ClipboardEntry) -> URL? {
        guard entry.kind == .video || entry.kind == .gif, let snapshot = try? load(entry) else { return nil }
        return snapshot.fileURLs.first
    }

    /// Complete content shown in the hover preview card. Loading happens
    /// before the popover opens so its size is correct on the first layout.
    func previewData(for entry: ClipboardEntry) -> ClipboardPreviewData {
        switch entry.kind {
        case .text:
            return ClipboardPreviewData(text: fullText(for: entry))
        case .image:
            return ClipboardPreviewData(image: loadImage(for: entry)?.0)
        case .gif:
            let url = mediaFileURL(for: entry)
            if let url, FileManager.default.fileExists(atPath: url.path), let gif = NSImage(contentsOf: url) {
                return ClipboardPreviewData(image: gif, mediaURL: url)
            }
            return ClipboardPreviewData(image: loadImage(for: entry)?.0)
        case .video:
            return ClipboardPreviewData(mediaURL: mediaFileURL(for: entry))
        default:
            return ClipboardPreviewData()
        }
    }

    /// Pins an entry to the top of the list, or returns it to the recent section.
    /// Pinned entries are protected from retention expiry and the history limit.
    func togglePin(_ entry: ClipboardEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let visibleIndex = filteredEntries.firstIndex(where: { $0.id == entry.id })
        var updated = entries
        updated[index].isPinned.toggle()
        let changed = updated.remove(at: index)
        if changed.isPinned {
            updated.insert(changed, at: 0)
        } else {
            let pinnedCount = updated.prefix { $0.isPinned }.count
            updated.insert(changed, at: pinnedCount)
        }
        do {
            try saveIndex(updated)
            entries = updated
            if filterPinnedOnly && !changed.isPinned {
                let remaining = filteredEntries
                if let visibleIndex, !remaining.isEmpty {
                    selectedID = remaining[min(visibleIndex, remaining.count - 1)].id
                } else {
                    selectedID = remaining.first?.id
                }
            } else {
                selectedID = changed.id
            }
            message = changed.isPinned ? L("已置顶，将保留在列表顶部") : L("已取消置顶")
        } catch {
            message = "置顶失败：\(error.localizedDescription)"
        }
    }

    func clear(keepPinned: Bool = false) {
        let retained = keepPinned ? entries.filter(\.isPinned) : []
        let keptIDs = Set(retained.map(\.id))
        let removed = entries.filter { !keptIDs.contains($0.id) }
        do {
            try saveIndex(retained)
            entries = retained
            if let selectedID, !keptIDs.contains(selectedID) {
                self.selectedID = retained.first?.id
            } else if retained.isEmpty {
                selectedID = nil
            }
            storageAvailable = true
            for entry in removed {
                previews[entry.id] = nil
                try? FileManager.default.removeItem(at: payloadURL(entry))
            }
            pruneMedia()
            message = keepPinned && !retained.isEmpty
                ? L("已清空未置顶历史，已保留置顶内容。")
                : L("剪贴板历史已清空，系统当前内容仍可粘贴。")
        } catch { message = "清空失败：\(error.localizedDescription)" }
    }

    /// Deletes one entry (as in Maccy and Paste) and keeps a neighbouring row
    /// selected so the list stays keyboard-driven.
    func remove(_ entry: ClipboardEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        let visibleIndex = filteredEntries.firstIndex(where: { $0.id == entry.id })
        var updated = entries
        updated.remove(at: index)
        do {
            try saveIndex(updated)
        } catch {
            message = "删除失败：\(error.localizedDescription)"
            return
        }
        entries = updated
        previews[entry.id] = nil
        try? FileManager.default.removeItem(at: payloadURL(entry))
        pruneMedia()
        if selectedID == entry.id || selectedID == nil {
            let remaining = filteredEntries
            if let visibleIndex, !remaining.isEmpty {
                selectedID = remaining[min(visibleIndex, remaining.count - 1)].id
            } else {
                selectedID = remaining.first?.id
            }
        }
    }

    private func publish(_ snapshot: ClipboardSnapshot, ownedFileName: String? = nil,
                         successMessage: String = "已复制到剪贴板，可按 ⌘V 粘贴。") throws {
        try snapshot.write(to: pasteboard)
        observedChange = pasteboard.changeCount
        lastPublishedChange = observedChange
        consecutiveTimeouts = 0
        cooldownUntil = .distantPast
        lastKnownClipboardFileURLs = Set(snapshot.fileURLs.map { $0.standardizedFileURL.resolvingSymlinksInPath() })
        record(snapshot, ownedFileName: ownedFileName)
        message = successMessage
    }

    private func record(_ snapshot: ClipboardSnapshot, ownedFileName: String? = nil) {
        guard storageAvailable else { return }
        if let index = entries.firstIndex(where: { $0.fingerprint == snapshot.fingerprint }) {
            var existing = entries[index]
            existing.createdAt = Date()
            let updated = insertingByPin(existing, into: entries)
            let kept = retained(updated)
            do {
                try saveIndex(kept)
                entries = kept
                let keptIDs = Set(kept.map(\.id))
                for expired in updated where !keptIDs.contains(expired.id) {
                    previews[expired.id] = nil
                    try? FileManager.default.removeItem(at: payloadURL(expired))
                }
                pruneMedia()
            }
            catch { message = "已复制，历史保存失败：\(error.localizedDescription)" }
            return
        }
        let owned = ownedFileName ?? snapshot.fileURLs.first(where: {
            ownedMediaURL($0.lastPathComponent) == $0.standardizedFileURL.resolvingSymlinksInPath()
        })?.lastPathComponent
        let entry = ClipboardEntry(snapshot: snapshot, ownedFileName: owned)
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(snapshot).write(to: payloadURL(entry), options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: payloadURL(entry).path)
            let all = insertingByPin(entry, into: entries)
            let updated = retained(all)
            do { try saveIndex(updated) }
            catch { try? FileManager.default.removeItem(at: payloadURL(entry)); throw error }
            entries = updated
            let keptIDs = Set(updated.map(\.id))
            for expired in all where !keptIDs.contains(expired.id) {
                previews[expired.id] = nil
                try? FileManager.default.removeItem(at: payloadURL(expired))
            }
            pruneMedia()
        } catch { message = "已复制，历史保存失败：\(error.localizedDescription)" }
    }

    private func load(_ entry: ClipboardEntry) throws -> ClipboardSnapshot {
        try PropertyListDecoder().decode(ClipboardSnapshot.self, from: Data(contentsOf: payloadURL(entry)))
    }

    private func payloadURL(_ entry: ClipboardEntry) -> URL { directory.appendingPathComponent("\(entry.id.uuidString).plist") }

    private func retentionCutoff(now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -(retentionDays - 1), to: startOfToday) ?? startOfToday
    }

    private func pruneExpiredEntries(now: Date = Date()) {
        guard storageAvailable, !entries.isEmpty else { return }
        let cutoff = retentionCutoff(now: now)
        let retained = entries.filter { $0.isPinned || $0.createdAt >= cutoff }
        guard retained.count != entries.count else { return }
        let keptIDs = Set(retained.map(\.id))
        let expired = entries.filter { !keptIDs.contains($0.id) }
        do {
            try saveIndex(retained)
            entries = retained
            if let selectedID, !keptIDs.contains(selectedID) {
                self.selectedID = retained.first?.id
            }
            for entry in expired {
                previews[entry.id] = nil
                try? FileManager.default.removeItem(at: payloadURL(entry))
            }
            pruneMedia()
        } catch {
            message = "剪贴板历史清理失败：\(error.localizedDescription)"
        }
    }

    private func saveIndex(_ entries: [ClipboardEntry]) throws {
        try JSONEncoder().encode(entries).write(to: indexURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
    }

    private func pinnedFirst(_ list: [ClipboardEntry]) -> [ClipboardEntry] {
        list.filter(\.isPinned) + list.filter { !$0.isPinned }
    }

    private func insertingByPin(_ entry: ClipboardEntry, into list: [ClipboardEntry]) -> [ClipboardEntry] {
        var updated = list.filter { $0.id != entry.id }
        if entry.isPinned {
            updated.insert(entry, at: 0)
        } else {
            let pinnedCount = updated.prefix { $0.isPinned }.count
            updated.insert(entry, at: pinnedCount)
        }
        return updated
    }

    /// Drops expired unpinned entries and applies the unpinned limit; pinned
    /// entries are kept regardless of age or limit.
    private func retained(_ candidates: [ClipboardEntry]) -> [ClipboardEntry] {
        let fresh = candidates.filter { $0.isPinned || $0.createdAt >= retentionCutoff() }
        guard let limit else { return fresh }
        var unpinned = 0
        return fresh.filter { entry in
            if entry.isPinned { return true }
            guard unpinned < limit else { return false }
            unpinned += 1
            return true
        }
    }

    private func ownedMediaURL(_ name: String) -> URL? {
        let file = URL(fileURLWithPath: name)
        let prefixes = [AppIdentity.mediaFilePrefix] + AppIdentity.legacyMediaFilePrefixes
        guard file.lastPathComponent == name,
              let prefix = prefixes.first(where: { name.hasPrefix($0) }),
              ["mp4", "gif"].contains(file.pathExtension),
              UUID(uuidString: String(file.deletingPathExtension().lastPathComponent.dropFirst(prefix.count))) != nil else { return nil }
        let url = mediaDirectory.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
        return url.deletingLastPathComponent() == mediaDirectory.standardizedFileURL.resolvingSymlinksInPath() ? url : nil
    }

    private func pruneMedia() {
        guard canReadInBackground || lastPublishedChange == pasteboard.changeCount else { return }
        let current = lastKnownClipboardFileURLs
        let kept = Set(entries.compactMap(\.ownedFileName))
        let files = (try? FileManager.default.contentsOfDirectory(at: mediaDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            guard let url = ownedMediaURL(file.lastPathComponent), !current.contains(url),
                  !reservedMedia.contains(file.lastPathComponent), !kept.contains(file.lastPathComponent) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}

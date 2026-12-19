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

struct ClipboardSnapshot: Codable {
    var items: [[String: Data]]
    static let maximumBytes = 64 * 1024 * 1024

    static func read(_ pasteboard: NSPasteboard, forRestoration: Bool = false) -> Self? {
        let change = pasteboard.changeCount
        guard let source = pasteboard.pasteboardItems else { return nil }
        let excluded = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"]
        guard !source.contains(where: { item in excluded.contains { item.types.contains(NSPasteboard.PasteboardType($0)) } }) else { return nil }
        var remaining = maximumBytes
        var items: [[String: Data]] = []
        for item in source {
            var values: [String: Data] = [:]
            for type in item.types {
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
        else { summary = kind == .image ? "截图与图片" : kind.title }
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
    private var observedChange: Int
    private var readingSelection = false
    private var lastPublishedChange: Int?
    private var timer: Timer?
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
            (filter == nil || entry.kind == filter) &&
                (search.isEmpty || entry.summary.localizedCaseInsensitiveContains(search) || entry.kind.title.localizedCaseInsensitiveContains(search))
        }
    }

    func prepareForDisplay(initialFilter: ClipboardEntry.Kind? = nil, imagePickerMode: Bool = false) {
        captureCurrent()
        section = .history
        search = ""
        filter = initialFilter
        isImagePickerMode = imagePickerMode
        selectedID = filteredEntries.first?.id
    }

    func prepareForTools() {
        captureCurrent()
        section = .tools
        search = ""
        filter = nil
        isImagePickerMode = false
    }

    func moveSelection(_ delta: Int) {
        let rows = filteredEntries
        guard !rows.isEmpty else { selectedID = nil; return }
        let current = rows.firstIndex(where: { $0.id == selectedID }) ?? (delta > 0 ? -1 : rows.count)
        selectedID = rows[min(rows.count - 1, max(0, current + delta))].id
    }

    init(directory: URL, pasteboard: NSPasteboard = .general, preferences: UserDefaults = .standard, limit: Int? = nil) {
        self.directory = directory.standardizedFileURL.resolvingSymlinksInPath()
        self.pasteboard = pasteboard
        self.preferences = preferences
        self.limit = limit.map { max(1, $0) }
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

    func start() {
        guard timer == nil else { return }
        if monitorsSystem && canReadInBackground { captureCurrent() }
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() { timer?.invalidate(); timer = nil }
    func reportCopyError(_ error: Error) { message = "复制失败：\(error.localizedDescription)" }
    func report(_ value: String) { message = value }

    func poll() {
        guard !readingSelection else { return }
        pruneExpiredEntries()
        guard pasteboard.changeCount != observedChange else { return }
        guard canReadInBackground else {
            let notice = "系统尚未允许后台读取；打开面板可读取当前内容，允许系统剪贴板访问后可自动记录。"
            if monitorsSystem && message != notice { message = notice }
            return
        }
        observedChange = pasteboard.changeCount
        if monitorsSystem { captureCurrent() }
    }

    func captureCurrent() {
        guard !readingSelection else { return }
        observedChange = pasteboard.changeCount
        guard let snapshot = ClipboardSnapshot.read(pasteboard) else { return }
        record(snapshot)
    }

    /// Only consume newly copied plain text. Leave newer user copies and other apps' writes alone.
    ///
    /// `requestCopy` receives the attempt number: an app that dropped the first
    /// ⌘C wrote nothing, so sending it again through another event path is safe.
    /// Once the pasteboard changed, no further copy is ever requested.
    func textFromSelectionCopy(sourceID: String?, stillFocused: () -> Bool,
                               requestCopy: (Int) -> Bool) async -> String? {
        guard !readingSelection, stillFocused() else { return nil }
        let before = pasteboard.changeCount
        // Best effort: a clipboard that cannot be read back (concealed, promised
        // or oversized data) must not block the translation. The selection then
        // stays on the pasteboard, exactly like the user's own ⌘C leaves it.
        let previous = ClipboardSnapshot.read(pasteboard, forRestoration: true)
        guard pasteboard.changeCount == before, stillFocused() else { return nil }
        readingSelection = true
        defer { readingSelection = false }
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
                let types = pasteboard.types ?? []
                if types.isEmpty {
                    do { try await Task.sleep(for: .milliseconds(20)) } catch { return nil }
                    continue
                }
                if types.contains(NSPasteboard.PasteboardType("org.nspasteboard.source")),
                   let writer = pasteboard.string(forType: NSPasteboard.PasteboardType("org.nspasteboard.source")),
                   writer != sourceID { return nil }
                let excluded = ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
                                NSPasteboard.PasteboardType.fileURL.rawValue]
                let text = excluded.contains(where: { types.contains(NSPasteboard.PasteboardType($0)) })
                    ? nil : pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines)
                guard pasteboard.changeCount == change, stillFocused() else { return nil }
                if let previous {
                    do {
                        try previous.restore(to: pasteboard)
                        observedChange = pasteboard.changeCount
                    } catch { reportCopyError(error); return nil }
                } else {
                    // Nothing to restore, so keep the temporary copy out of the history.
                    observedChange = pasteboard.changeCount
                }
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
        if canReadInBackground || lastPublishedChange == pasteboard.changeCount {
            guard !(ClipboardSnapshot.read(pasteboard).map({ $0.fileURLs.contains(owned) }) ?? false) else { return }
        }
        reservedMedia.remove(url.lastPathComponent)
        try? FileManager.default.removeItem(at: owned)
    }

    func copy(_ entry: ClipboardEntry) throws {
        let snapshot = try load(entry)
        try snapshot.write(to: pasteboard)
        observedChange = pasteboard.changeCount
        lastPublishedChange = observedChange
        record(snapshot, ownedFileName: entry.ownedFileName)
        message = "已复制\(entry.kind.title)，可按 ⌘V 粘贴。"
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
        } catch {
            message = "置顶失败：\(error.localizedDescription)"
        }
    }

    func clear() {
        do {
            try saveIndex([])
            let old = entries
            entries = []
            selectedID = nil
            storageAvailable = true
            previews = [:]
            for entry in old { try? FileManager.default.removeItem(at: payloadURL(entry)) }
            pruneMedia()
            message = "剪贴板历史已清空，系统当前内容仍可粘贴。"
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
        let prefixes = [AppIdentity.mediaFilePrefix, AppIdentity.legacyMediaFilePrefix]
        guard file.lastPathComponent == name,
              let prefix = prefixes.first(where: { name.hasPrefix($0) }),
              ["mp4", "gif"].contains(file.pathExtension),
              UUID(uuidString: String(file.deletingPathExtension().lastPathComponent.dropFirst(prefix.count))) != nil else { return nil }
        let url = mediaDirectory.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
        return url.deletingLastPathComponent() == mediaDirectory.standardizedFileURL.resolvingSymlinksInPath() ? url : nil
    }

    private func pruneMedia() {
        guard canReadInBackground || lastPublishedChange == pasteboard.changeCount else { return }
        let current = Set(ClipboardSnapshot.read(pasteboard)?.fileURLs.map { $0.standardizedFileURL.resolvingSymlinksInPath() } ?? [])
        let kept = Set(entries.compactMap(\.ownedFileName))
        let files = (try? FileManager.default.contentsOfDirectory(at: mediaDirectory, includingPropertiesForKeys: nil)) ?? []
        for file in files {
            guard let url = ownedMediaURL(file.lastPathComponent), !current.contains(url),
                  !reservedMedia.contains(file.lastPathComponent), !kept.contains(file.lastPathComponent) else { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }
}

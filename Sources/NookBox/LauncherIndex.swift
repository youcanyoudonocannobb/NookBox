import AppKit
import CoreServices
import Foundation

struct LauncherEntry: Identifiable, Hashable {
    enum Kind: String, Hashable {
        case application
        case file
        case folder
        case path

        var title: String {
            switch self {
            case .application: return "应用"
            case .file: return "文件"
            case .folder: return "文件夹"
            case .path: return "地址"
            }
        }
    }

    let kind: Kind
    let title: String
    let subtitle: String
    let url: URL
    var searchTerms: [String] = []
    var modifiedAt: Date? = nil

    var id: String { url.path }
}

@MainActor
final class LauncherIndex: ObservableObject {
    static let shared = LauncherIndex()

    @Published private(set) var applications: [LauncherEntry] = []
    @Published private(set) var localFiles: [LauncherEntry] = []
    @Published private(set) var systemSettings: [SystemSettingEntry] = SystemSettingsCatalog.builtInEntries
    private var isLoading = false
    private var pendingApplicationRescan = false
    private var lastApplicationsScan: Date?
    private var lastApplicationsSignature: [String: Date] = [:]
    private var lastTopLevelAppsSignature: [String: Date] = [:]
    private var directoryWatchers: [DispatchSourceFileSystemObject] = []
    private var watchedDirectoryPaths: Set<String> = []
    private var watcherDebounceTask: Task<Void, Never>?
    private var idleTrimTask: Task<Void, Never>?
    private var localFilesTask: Task<Void, Never>?
    private var isLoadingFiles = false
    private var lastLocalFilesScan: Date?

    private nonisolated static let roots = [
        URL(fileURLWithPath: "/Applications", isDirectory: true),
        URL(fileURLWithPath: "/System/Applications", isDirectory: true),
        URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
        URL(fileURLWithPath: "/System/Applications/Utilities", isDirectory: true),
        URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications", isDirectory: true),
        URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications/Utilities", isDirectory: true),
        URL(fileURLWithPath: "/System/Library/CoreServices/Applications", isDirectory: true),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    ]

    /// Standalone core system apps that live outside the standard Applications folders.
    private nonisolated static let extraSystemApps = [
        URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
    ]

    /// Folders where newly downloaded `.app` bundles often land before users
    /// drag them into `/Applications` (scanned at top level only so it stays instant).
    private nonisolated static func topLevelAppFolders(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        ["Downloads", "Desktop"].map { home.appendingPathComponent($0, isDirectory: true) }
    }

    private nonisolated static func watchedCoreApplicationFolders(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/Applications/Utilities", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]
    }

    private nonisolated static func watchedApplicationFolders(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        watchedCoreApplicationFolders(home: home) + topLevelAppFolders(home: home)
    }

    /// Signature of only top-level `.app` bundles inside Downloads/Desktop so
    /// saving ordinary files (screenshots, PDFs, downloads) never triggers a
    /// full application rescan and ICU Pinyin churn.
    private nonisolated static func topLevelAppsSignature(for directories: [URL]) -> [String: Date] {
        var signature: [String: Date] = [:]
        let fm = FileManager.default
        for directory in directories {
            guard let items = try? fm.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for item in items where item.pathExtension.lowercased() == "app" {
                let mtime = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                signature[item.standardizedFileURL.path] = mtime
            }
        }
        return signature
    }

    nonisolated static func directoryModificationSignature(for directories: [URL]) -> [String: Date] {
        var signature: [String: Date] = [:]
        let fm = FileManager.default
        for directory in directories {
            let standardized = directory.standardizedFileURL
            guard fm.fileExists(atPath: standardized.path),
                  let values = try? standardized.resourceValues(forKeys: [.contentModificationDateKey]),
                  let mtime = values.contentModificationDate else { continue }
            signature[standardized.path] = mtime
        }
        return signature
    }

    private nonisolated static let skippedDirectoryNames: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", ".build", "DerivedData", "Pods",
        "Carthage", "target", ".venv", "venv", "__pycache__", ".cache", ".npm",
        ".pnpm-store", ".Trash", "Library", ".codex", ".cargo", ".rustup",
        ".gradle", ".m2", ".next", ".nuxt", "vendor"
    ]

    private nonisolated static let excludedPathFragments: [String] = [
        "/.Trash/", "/node_modules/", "/.git/", "/.build/", "/DerivedData/",
        "/Pods/", "/__pycache__/", "/.venv/", "/.cache/", "/.npm/",
        "/.pnpm-store/", "/.cargo/", "/.rustup/", "/.gradle/", "/.m2/"
    ]

    private nonisolated static func primaryUserFolders(
        home: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [URL] {
        ["Desktop", "Documents", "Downloads", "Pictures", "Movies", "Music"].map {
            home.appendingPathComponent($0, isDirectory: true)
        }
    }

    /// Starts filesystem watchers on `/Applications`, `~/Applications`,
    /// `~/Downloads`, and `~/Desktop` so newly installed or downloaded apps
    /// become searchable in Launcher immediately without restarting NookBox.
    func startMonitoring() {
        for folder in Self.watchedApplicationFolders() {
            let path = folder.standardizedFileURL.path
            guard !watchedDirectoryPaths.contains(path) else { continue }
            let fd = open(path, O_EVTONLY)
            guard fd >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .rename, .delete, .extend],
                queue: .main
            )
            source.setEventHandler { [weak self] in
                self?.scheduleWatchedRescan()
            }
            source.setCancelHandler {
                close(fd)
            }
            source.resume()
            directoryWatchers.append(source)
            watchedDirectoryPaths.insert(path)
        }
        refreshApplicationsIfNeeded()
    }

    private func scheduleWatchedRescan() {
        watcherDebounceTask?.cancel()
        watcherDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            let coreSig = Self.directoryModificationSignature(for: Self.watchedCoreApplicationFolders())
            let topAppSig = Self.topLevelAppsSignature(for: Self.topLevelAppFolders())
            guard self.applications.isEmpty
                    || coreSig != self.lastApplicationsSignature
                    || topAppSig != self.lastTopLevelAppsSignature else {
                return
            }
            self.refreshApplicationsIfNeeded(force: true)
        }
    }

    func cancelIdleTrim() {
        idleTrimTask?.cancel()
        idleTrimTask = nil
    }

    /// Releases the cached user-folder file list once Launcher stays closed,
    /// freeing file entry strings & metadata until Launcher is opened again.
    func scheduleIdleTrim(after seconds: TimeInterval = 60) {
        idleTrimTask?.cancel()
        idleTrimTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.localFilesTask?.cancel()
            self.localFilesTask = nil
            self.isLoadingFiles = false
            if !self.localFiles.isEmpty {
                self.localFiles.removeAll(keepingCapacity: false)
                self.lastLocalFilesScan = nil
            }
            self.idleTrimTask = nil
        }
    }

    func loadIfNeeded() {
        cancelIdleTrim()
        startMonitoring()
        refreshLocalFilesIfNeeded()
    }

    func refreshApplicationsIfNeeded(maxAge: TimeInterval = 20, force: Bool = false) {
        let coreWatched = Self.watchedCoreApplicationFolders()
        let topLevel = Self.topLevelAppFolders()
        let currentSignature = Self.directoryModificationSignature(for: coreWatched)
        let currentTopApps = Self.topLevelAppsSignature(for: topLevel)
        let signatureChanged = (!lastApplicationsSignature.isEmpty && currentSignature != lastApplicationsSignature)
            || (!lastApplicationsSignature.isEmpty && currentTopApps != lastTopLevelAppsSignature)
        let stale = lastApplicationsScan.map { Date().timeIntervalSince($0) >= maxAge } ?? true
        guard force || applications.isEmpty || signatureChanged || stale else { return }

        if isLoading {
            if force || signatureChanged {
                pendingApplicationRescan = true
            }
            return
        }
        isLoading = true
        pendingApplicationRescan = false
        let roots = Self.roots
        Task.detached(priority: .userInitiated) {
            let entries = Self.scanApplications(roots: roots, topLevelAppFolders: topLevel)
            let extraPanes = SystemSettingsCatalog.scanThirdPartyPreferencePanes()
            let allSettings = SystemSettingsCatalog.allEntries(extraPreferencePanes: extraPanes)
            let scannedSignature = Self.directoryModificationSignature(for: coreWatched)
            let scannedTopApps = Self.topLevelAppsSignature(for: topLevel)
            await MainActor.run {
                self.applications = entries
                self.systemSettings = allSettings
                self.lastApplicationsScan = Date()
                self.lastApplicationsSignature = scannedSignature
                self.lastTopLevelAppsSignature = scannedTopApps
                self.isLoading = false
                if self.pendingApplicationRescan {
                    self.pendingApplicationRescan = false
                    self.refreshApplicationsIfNeeded(force: true)
                }
            }
        }
    }

    func refreshLocalFilesIfNeeded(maxAge: TimeInterval = 45) {
        guard !isLoadingFiles else { return }
        if let lastLocalFilesScan, Date().timeIntervalSince(lastLocalFilesScan) < maxAge, !localFiles.isEmpty {
            return
        }
        isLoadingFiles = true
        localFilesTask?.cancel()
        localFilesTask = Task.detached(priority: .utility) {
            let entries = Self.scanPrimaryUserFiles()
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !Task.isCancelled else { return }
                self.localFiles = entries
                self.lastLocalFilesScan = Date()
                self.isLoadingFiles = false
                self.localFilesTask = nil
            }
        }
    }

    nonisolated static func scanApplications(
        roots: [URL] = LauncherIndex.roots,
        topLevelAppFolders: [URL] = LauncherIndex.topLevelAppFolders()
    ) -> [LauncherEntry] {
        var seen = Set<String>()
        var results: [LauncherEntry] = []

        func appendApp(at url: URL) {
            autoreleasepool {
                guard url.pathExtension.lowercased() == "app" else { return }
                let path = url.resolvingSymlinksInPath().standardizedFileURL.path
                guard !seen.contains(path) else { return }
                seen.insert(path)
                // Read Contents/Info.plist directly instead of calling Bundle(url:),
                // because CFBundle/NSBundle caches every loaded bundle permanently in
                // a process-global dictionary for the entire lifetime of the app.
                let infoURL = url.appendingPathComponent("Contents/Info.plist")
                let infoDict = NSDictionary(contentsOf: infoURL) as? [String: Any]
                let resources = url.appendingPathComponent("Contents/Resources", isDirectory: true)
                let loctableDict = NSDictionary(contentsOf: resources.appendingPathComponent("InfoPlist.loctable")) as? [String: Any]

                let fileStem = url.deletingPathExtension().lastPathComponent
                let bundleName = (infoDict?["CFBundleName"] as? String) ?? fileStem
                let bundleDisplayName = infoDict?["CFBundleDisplayName"] as? String
                let bundleIdentifier = infoDict?["CFBundleIdentifier"] as? String
                let localizedName = Self.localizedDisplayName(
                    for: url,
                    resources: resources,
                    loctable: loctableDict,
                    bundleDisplayName: bundleDisplayName,
                    bundleName: bundleName
                )

                // Collect localized names across zh-Hans, zh_CN, zh-Hant, en, and bundle metadata
                // (including modern Apple InfoPlist.loctable) so Pinyin & English searches always work.
                var candidateNames: [String] = [localizedName, bundleName, fileStem]
                if let bundleDisplayName, !bundleDisplayName.isEmpty {
                    candidateNames.append(bundleDisplayName)
                }
                candidateNames += Self.allLocalizedAppNames(for: url, resources: resources, loctable: loctableDict)

                var terms: [String] = []
                for rawCandidate in Set(candidateNames) {
                    let candidate = Self.stripAppSuffix(rawCandidate)
                    guard !candidate.isEmpty else { continue }
                    terms += Self.buildSearchTerms(for: candidate)
                }
                if let lastBundleComponent = bundleIdentifier?.split(separator: ".").last.map(String.init),
                   lastBundleComponent.count >= 2 {
                    terms += Self.buildSearchTerms(for: lastBundleComponent)
                }
                switch bundleIdentifier?.lowercased() {
                case "com.tencent.xinwechat", "com.tencent.wechat":
                    terms += ["微信", "wechat", "weixin", "wx"]
                case "com.bytedance.macos.feishu", "com.electron.lark":
                    terms += ["飞书", "feishu", "fs", "lark"]
                case "com.alibaba.dingtalkmac":
                    terms += ["钉钉", "dingding", "dd", "dingtalk"]
                case "com.tencent.weworkmac":
                    terms += ["企业微信", "qywx", "wecom", "wxwork"]
                case "com.tencent.qq":
                    terms += ["qq", "腾讯qq"]
                case "com.tencent.meeting":
                    terms += ["腾讯会议", "txhy", "voov", "meeting"]
                case "com.netease.163music":
                    terms += ["网易云音乐", "wyyyy", "wyyyl", "wyy", "netease"]
                case "com.microsoft.vscode":
                    terms += ["vscode", "code", "vs", "vsc"]
                case "com.google.chrome":
                    terms += ["chrome", "google", "浏览器", "llq", "gc"]
                case "com.apple.safari":
                    terms += ["safari", "浏览器", "llq"]
                case "com.apple.finder":
                    terms += ["finder", "访达", "fd"]
                case "com.apple.terminal":
                    terms += ["terminal", "终端", "zd"]
                case "com.googlecode.iterm2":
                    terms += ["iterm", "iterm2", "终端", "zd"]
                case "com.apple.systempreferences":
                    terms += ["settings", "preferences", "系统设置", "xtsz", "设置", "sz"]
                case "com.apple.notes":
                    terms += ["notes", "备忘录", "bwl"]
                case "com.apple.activitymonitor":
                    terms += ["activity", "活动监视器", "hdjsq"]
                default:
                    break
                }
                let searchTerms = Array(Set(terms.filter { !$0.isEmpty }.map { $0.lowercased() }))
                guard !localizedName.isEmpty else { return }
                results.append(LauncherEntry(kind: .application,
                                             title: localizedName,
                                             subtitle: url.deletingLastPathComponent().path,
                                             url: url,
                                             searchTerms: searchTerms))
            }
        }

        for extraApp in Self.extraSystemApps where FileManager.default.fileExists(atPath: extraApp.path) {
            appendApp(at: extraApp)
        }

        for root in roots {
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles],
                errorHandler: { _, _ in true }
            ) else { continue }
            for case let url as URL in enumerator {
                guard url.pathExtension.lowercased() == "app" else { continue }
                enumerator.skipDescendants()
                appendApp(at: url)
            }
        }

        for folder in topLevelAppFolders {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: folder,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for child in children where child.pathExtension.lowercased() == "app" {
                appendApp(at: child)
            }
        }

        return results.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Common polyphonic Chinese characters in app names where CoreFoundation's
    /// `.mandarinToLatin` often picks only one pronunciation (e.g. 乐 -> le instead of yue).
    private nonisolated static let polyphonicInitials: [Character: [String]] = [
        "乐": ["yue", "le"],
        "行": ["xing", "hang"],
        "重": ["chong", "zhong"],
        "长": ["chang", "zhang"],
        "调": ["tiao", "diao"],
        "传": ["chuan", "zhuan"],
        "藏": ["cang", "zang"],
        "便": ["bian", "pian"],
        "单": ["dan", "shan"],
        "卡": ["ka", "qia"],
        "校": ["xiao", "jiao"],
        "绿": ["lv", "lu"],
        "秘": ["mi", "bi"],
        "解": ["jie", "xie"],
        "省": ["sheng", "xing"],
        "奇": ["qi", "ji"],
        "朝": ["chao", "zhao"],
        "厦": ["xia", "sha"],
        "率": ["lv", "shuai"],
        "参": ["can", "shen"],
        "读": ["du"],
        "数": ["shu"],
        "查": ["cha"],
        "称": ["cheng"],
        "觉": ["jue", "jiao"],
        "广": ["guang"],
        "和": ["he", "huo"],
        "合": ["he"],
        "会": ["hui", "kuai"],
        "还": ["hai", "huan"],
        "都": ["du", "dou"],
        "系": ["xi", "ji"],
    ]

    private nonisolated static func stripAppSuffix(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasSuffix(".app") {
            return String(trimmed.dropLast(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private nonisolated static func isHanzi(_ scalar: UnicodeScalar) -> Bool {
        (0x3400...0x4DBF).contains(scalar.value)
            || (0x4E00...0x9FFF).contains(scalar.value)
            || (0xF900...0xFAFF).contains(scalar.value)
    }

    private nonisolated static func isHanzi(_ character: Character) -> Bool {
        character.unicodeScalars.count == 1 && character.unicodeScalars.allSatisfy(isHanzi)
    }

    /// Generates rich search terms for an app name: exact/compact forms, full Pinyin,
    /// Pinyin initials (including polyphonic alternatives like `wyyyy` & `wyyyl`),
    /// CamelCase initials (`ws`, `td`, `hbx`, `qtp`), acronym-expanded initials (`uuyc`, `wpso`),
    /// and Chinese-only initials (`llq` for `Safari浏览器`).
    nonisolated static func buildSearchTerms(for rawName: String) -> [String] {
        let clean = stripAppSuffix(rawName)
        guard !clean.isEmpty else { return [] }

        var terms: [String] = [
            clean,
            clean.replacingOccurrences(of: " ", with: "")
        ]

        // Segment into Hanzi characters and ASCII/Latin word tokens (splitting CamelCase).
        enum Segment {
            case hanzi(Character, [String])   // candidate pinyin syllables
            case latin(String)                // original-case ASCII/Latin token
        }

        var segments: [Segment] = []
        var latinBuffer = ""

        func flushLatinBuffer() {
            guard !latinBuffer.isEmpty else { return }
            for word in splitCamelCaseTokens(latinBuffer) {
                segments.append(.latin(word))
            }
            latinBuffer.removeAll(keepingCapacity: true)
        }

        for ch in clean {
            if isHanzi(ch) {
                flushLatinBuffer()
                let syllables = pinyinSyllables(forHanzi: ch)
                if !syllables.isEmpty {
                    segments.append(.hanzi(ch, syllables))
                }
            } else if ch.isASCII && (ch.isLetter || ch.isNumber) {
                latinBuffer.append(ch)
            } else {
                flushLatinBuffer()
            }
        }
        flushLatinBuffer()

        guard !segments.isEmpty else { return terms }

        // 1. Combine full Pinyin & initials across all segments (cap polyphonic branching at 16).
        var fullVariants: [String] = [""]
        var initialVariants: [String] = [""]
        var expandedInitialVariants: [String] = [""]
        var hanziOnlyInitials: [String] = [""]
        var hasHanzi = false
        var hasLatin = false

        for segment in segments {
            switch segment {
            case .hanzi(_, let syllables):
                hasHanzi = true
                let initials = Array(Set(syllables.compactMap { $0.first.map(String.init) })).sorted()
                fullVariants = cartesianAppend(fullVariants, choices: syllables, limit: 16)
                initialVariants = cartesianAppend(initialVariants, choices: initials, limit: 16)
                expandedInitialVariants = cartesianAppend(expandedInitialVariants, choices: initials, limit: 16)
                hanziOnlyInitials = cartesianAppend(hanziOnlyInitials, choices: initials, limit: 16)
            case .latin(let word):
                hasLatin = true
                let lower = word.lowercased()
                let first = String(lower.prefix(1))
                fullVariants = cartesianAppend(fullVariants, choices: [lower], limit: 16)
                initialVariants = cartesianAppend(initialVariants, choices: [first], limit: 16)
                // For short all-caps acronyms (e.g. "UU" in "UU远程", "WPS" in "WPS Office", "GPT" in "ChatGPT"),
                // also expand letter-by-letter so both `uyc` and `uuyc`, `wo` and `wpso`, `cg` and `cgpt` match.
                let isShortAcronym = word.count >= 2 && word.count <= 4 && word.allSatisfy { $0.isUppercase || $0.isNumber }
                let expandedChoice = isShortAcronym ? lower : first
                expandedInitialVariants = cartesianAppend(expandedInitialVariants, choices: [expandedChoice], limit: 16)
            }
        }

        terms += fullVariants
        terms += initialVariants
        terms += expandedInitialVariants
        if hasHanzi && hasLatin {
            terms += hanziOnlyInitials
        }

        // Also add whitespace-level first-letter initials (e.g. `qp` for `QuickTime Player`, `wo` for `WPS Office`).
        let spaceTokens = clean.split(whereSeparator: \.isWhitespace)
        if spaceTokens.count >= 2 {
            let spaceInitials = spaceTokens.compactMap { token -> String? in
                guard let first = token.first else { return nil }
                if isHanzi(first), let py = pinyinSyllables(forHanzi: first).first, let c = py.first {
                    return String(c)
                }
                return String(first).lowercased()
            }.joined()
            if spaceInitials.count >= 2 {
                terms.append(spaceInitials)
            }
        }

        return terms
    }

    private nonisolated static func pinyinSyllables(forHanzi ch: Character) -> [String] {
        var result: [String] = []
        if let custom = polyphonicInitials[ch] {
            result += custom
        }
        if let transformed = String(ch)
            .applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)?
            .lowercased()
            .filter(\.isLetter),
           !transformed.isEmpty,
           !result.contains(transformed) {
            result.append(transformed)
        }
        return result
    }

    private nonisolated static let camelCaseRegex = try? NSRegularExpression(
        pattern: #"[A-Z]+(?=[A-Z][a-z]|[0-9]|$)|[A-Z]?[a-z]+|[A-Z]+|[0-9]+"#
    )

    private nonisolated static func splitCamelCaseTokens(_ token: String) -> [String] {
        guard let regex = camelCaseRegex else { return [token] }
        let range = NSRange(token.startIndex..<token.endIndex, in: token)
        let matches = regex.matches(in: token, range: range).compactMap { match in
            Range(match.range, in: token).map { String(token[$0]) }
        }
        return matches.isEmpty ? [token] : matches
    }

    private nonisolated static func cartesianAppend(_ prefixes: [String], choices: [String], limit: Int) -> [String] {
        guard !choices.isEmpty else { return prefixes }
        var next: [String] = []
        next.reserveCapacity(min(limit, prefixes.count * choices.count))
        for prefix in prefixes {
            for choice in choices {
                next.append(prefix + choice)
                if next.count >= limit { return next }
            }
        }
        return next
    }

    private nonisolated static func loctableDisplayName(in dict: [String: Any]?, languages: [String]) -> String? {
        guard let dict else { return nil }
        for lang in languages {
            if let table = dict[lang] as? [String: Any] {
                for key in ["CFBundleDisplayName", "CFBundleName"] {
                    if let name = table[key] as? String, !name.isEmpty {
                        return stripAppSuffix(name)
                    }
                }
            }
        }
        return nil
    }

    private nonisolated static func lprojDisplayName(in resources: URL, languages: [String]) -> String? {
        for language in languages {
            let file = resources.appendingPathComponent("\(language).lproj/InfoPlist.strings")
            if let values = NSDictionary(contentsOf: file) as? [String: String],
               let name = values["CFBundleDisplayName"] ?? values["CFBundleName"],
               !name.isEmpty {
                return stripAppSuffix(name)
            }
        }
        return nil
    }

    private nonisolated static func allLocalizedAppNames(
        for url: URL,
        resources: URL,
        loctable: [String: Any]?
    ) -> [String] {
        var names: [String] = []
        let langGroups = [
            ["zh_CN", "zh-Hans", "zh_Hans"],
            ["zh_TW", "zh-Hant", "zh_HK"],
            ["en", "Base"],
        ]
        for group in langGroups {
            if let loc = loctableDisplayName(in: loctable, languages: group) {
                names.append(loc)
            } else if let str = lprojDisplayName(in: resources, languages: group) {
                names.append(str)
            }
        }
        if let resName = (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName, !resName.isEmpty {
            names.append(stripAppSuffix(resName))
        }
        return names
    }

    private nonisolated static func localizedDisplayName(
        for url: URL,
        resources: URL,
        loctable: [String: Any]?,
        bundleDisplayName: String?,
        bundleName: String
    ) -> String {
        let preferredLanguages: [String]
        switch AppLanguage.stored.resolved {
        case .simplifiedChinese: preferredLanguages = ["zh_CN", "zh-Hans", "zh_Hans", "zh_TW", "zh-Hant", "en", "Base"]
        case .english: preferredLanguages = ["en", "Base"]
        case .japanese: preferredLanguages = ["ja", "en", "Base"]
        case .korean: preferredLanguages = ["ko", "en", "Base"]
        case .system: preferredLanguages = ["zh_CN", "zh-Hans", "en", "Base"]
        }
        if let name = loctableDisplayName(in: loctable, languages: preferredLanguages) {
            return name
        }
        if let name = lprojDisplayName(in: resources, languages: preferredLanguages) {
            return name
        }
        let candidates = [
            (try? url.resourceValues(forKeys: [.localizedNameKey]))?.localizedName,
            bundleDisplayName,
            bundleName
        ]
        for case let name? in candidates where !name.isEmpty {
            return stripAppSuffix(name)
        }
        return url.deletingPathExtension().lastPathComponent
    }

    func matchingApplications(_ query: String, limit: Int, allowFuzzy: Bool = true) -> [LauncherEntry] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return [] }
        let tokens = value.split(whereSeparator: \.isWhitespace).map(String.init)
        let enableFuzzy = allowFuzzy && value.count >= 3 && tokens.count == 1
        let scored = applications.compactMap { entry -> (LauncherEntry, Int)? in
            let terms = entry.searchTerms.isEmpty ? [entry.title.lowercased()] : entry.searchTerms
            if terms.contains(where: { $0 == value }) { return (entry, 0) }
            if terms.contains(where: { $0.hasPrefix(value) }) { return (entry, 1) }
            if tokens.count > 1, tokens.allSatisfy({ token in terms.contains(where: { $0.contains(token) }) }) {
                return (entry, 2)
            }
            if value.count >= 2, terms.contains(where: { $0.contains(value) }) { return (entry, 3) }
            if enableFuzzy, terms.contains(where: { $0.fuzzyContains(value) }) { return (entry, 4) }
            return nil
        }
        return scored.sorted { lhs, rhs in
            lhs.1 == rhs.1 ? lhs.0.title.localizedStandardCompare(rhs.0.title) == .orderedAscending : lhs.1 < rhs.1
        }.prefix(limit).map(\.0)
    }

    func matchingSystemSettings(_ query: String, limit: Int = 5) -> [SystemSettingMatch] {
        SystemSettingsCatalog.matches(for: query, in: systemSettings, limit: limit)
    }

    func suggestedApplications(limit: Int) -> [LauncherEntry] {
        Array(applications.prefix(limit))
    }

    func recentLocalFiles(limit: Int) -> [LauncherEntry] {
        Array(localFiles.prefix(limit))
    }

    func matchingLocalFiles(_ query: String, limit: Int, allowSingleCharacter: Bool = false) -> [LauncherEntry] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.shouldSearchFiles(for: value, allowSingleCharacter: allowSingleCharacter) else { return [] }
        let homePath = FileManager.default.homeDirectoryForCurrentUser.path
        return Self.rankFileEntries(localFiles, query: value, homePath: homePath, limit: limit)
    }

    nonisolated static func shouldSearchFiles(for query: String, allowSingleCharacter: Bool = false) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if allowSingleCharacter { return true }
        if trimmed.count >= 2 { return true }
        return containsCJK(trimmed)
    }

    nonisolated static func searchFiles(
        _ query: String,
        limit: Int,
        scopes: [URL]? = nil,
        allowSingleCharacter: Bool = false
    ) async -> [LauncherEntry] {
        let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard limit > 0, shouldSearchFiles(for: value, allowSingleCharacter: allowSingleCharacter) else { return [] }
        return await Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return [] }
            let home = FileManager.default.homeDirectoryForCurrentUser
            let homePath = home.path
            let explicitScopes = scopes?.map { $0.standardizedFileURL }
            let searchScopes = explicitScopes ?? [home]

            var byPath: [String: LauncherEntry] = [:]

            // 1. Native Spotlight MDQuery scoped to user home (or explicit scopes).
            let spotlightHits = querySpotlight(value, scopes: searchScopes, homePath: homePath,
                                               allowSystemLibraryPaths: explicitScopes != nil,
                                               maxCount: max(80, limit * 24))
            for entry in spotlightHits {
                byPath[entry.url.path] = entry
            }
            guard !Task.isCancelled else { return [] }

            // 2. Supplement with direct local folder scan so newly created,
            // non-Spotlight-indexed, or Pinyin-matched files are always found.
            let directRoots = explicitScopes ?? primaryUserFolders(home: home)
            let directHits = scanDirectories(
                roots: directRoots,
                topLevelHome: explicitScopes == nil ? home : nil,
                query: value,
                homePath: homePath,
                maxDepth: explicitScopes == nil ? 3 : 5,
                maxVisited: 4500
            )
            for entry in directHits where byPath[entry.url.path] == nil {
                byPath[entry.url.path] = entry
            }
            guard !Task.isCancelled else { return [] }

            return rankFileEntries(Array(byPath.values), query: value, homePath: homePath, limit: limit)
        }.value
    }

    nonisolated static func spotlightPredicate(for query: String) -> String? {
        let tokens = query.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .map { escapeSpotlightToken(String($0)) }
            .filter { !$0.isEmpty }
        guard !tokens.isEmpty else { return nil }
        return tokens.map { "kMDItemFSName == '*\($0)*'cd" }.joined(separator: " && ")
    }

    private nonisolated static func escapeSpotlightToken(_ token: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(token.count)
        for character in token {
            switch character {
            case "\\", "'", "\"", "*", "?":
                escaped.append("\\")
                escaped.append(character)
            default:
                escaped.append(character)
            }
        }
        return escaped
    }

    private nonisolated static func querySpotlight(
        _ query: String,
        scopes: [URL],
        homePath: String,
        allowSystemLibraryPaths: Bool,
        maxCount: Int
    ) -> [LauncherEntry] {
        guard let predicate = spotlightPredicate(for: query),
              let mdQuery = MDQueryCreate(kCFAllocatorDefault, predicate as CFString, nil, nil) else {
            return []
        }
        let scopePaths = scopes.map(\.path) as CFArray
        MDQuerySetSearchScope(mdQuery, scopePaths, 0)
        MDQuerySetMaxCount(mdQuery, maxCount)
        guard MDQueryExecute(mdQuery, CFOptionFlags(kMDQuerySynchronous.rawValue)) else {
            return []
        }

        let total = MDQueryGetResultCount(mdQuery)
        var seen = Set<String>()
        var results: [LauncherEntry] = []
        results.reserveCapacity(min(total, maxCount))

        for index in 0..<total {
            if Task.isCancelled { break }
            guard let raw = MDQueryGetResultAtIndex(mdQuery, index) else { continue }
            let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
            guard let path = MDItemCopyAttribute(item, kMDItemPath) as? String,
                  !path.isEmpty, path.hasPrefix("/") else { continue }
            if !allowSystemLibraryPaths && isExcludedFilePath(path, homePath: homePath) {
                continue
            }
            guard !seen.contains(path) else { continue }
            seen.insert(path)
            let url = URL(fileURLWithPath: path)
            guard url.pathExtension.lowercased() != "app" else { continue }
            guard let entry = makeFileEntry(for: url, homePath: homePath) else { continue }
            results.append(entry)
        }
        return results
    }

    private nonisolated static func scanPrimaryUserFiles() -> [LauncherEntry] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let entries = scanDirectories(
            roots: primaryUserFolders(home: home),
            topLevelHome: home,
            query: nil,
            homePath: home.path,
            maxDepth: 3,
            maxVisited: 4000
        )
        return entries.sorted { lhs, rhs in
            let leftDate = lhs.modifiedAt ?? .distantPast
            let rightDate = rhs.modifiedAt ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    private nonisolated static func scanDirectories(
        roots: [URL],
        topLevelHome: URL?,
        query: String?,
        homePath: String,
        maxDepth: Int,
        maxVisited: Int
    ) -> [LauncherEntry] {
        let fileManager = FileManager.default
        let lowerQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = lowerQuery?.split(whereSeparator: \.isWhitespace).map(String.init) ?? []
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey]
        var seen = Set<String>()
        var visited = 0
        var results: [LauncherEntry] = []

        func consider(_ url: URL, values: URLResourceValues?) {
            let name = url.lastPathComponent
            guard !name.isEmpty, !name.hasPrefix(".") else { return }
            let ext = url.pathExtension.lowercased()
            guard ext != "app" else { return }
            let standardized = url.standardizedFileURL
            let path = standardized.path
            guard seen.insert(path).inserted else { return }
            let isDirectory = values?.isDirectory == true && values?.isPackage != true
            let terms = fileSearchTerms(for: name)
            if let lowerQuery, !lowerQuery.isEmpty {
                guard matchesFileTerms(terms, query: lowerQuery, tokens: tokens) else { return }
            }
            let parentPath = abbreviatedPath(standardized.deletingLastPathComponent().path, homePath: homePath)
            results.append(LauncherEntry(
                kind: isDirectory ? .folder : .file,
                title: name,
                subtitle: parentPath,
                url: standardized,
                searchTerms: terms,
                modifiedAt: values?.contentModificationDate
            ))
        }

        if let topLevelHome,
           let children = try? fileManager.contentsOfDirectory(
               at: topLevelHome,
               includingPropertiesForKeys: keys,
               options: [.skipsHiddenFiles]
           ) {
            for child in children {
                if Task.isCancelled || visited >= maxVisited { break }
                let name = child.lastPathComponent
                if skippedDirectoryNames.contains(name) { continue }
                visited += 1
                consider(child, values: try? child.resourceValues(forKeys: Set(keys)))
            }
        }

        for root in roots {
            if Task.isCancelled || visited >= maxVisited { break }
            let rootComponents = root.standardizedFileURL.pathComponents.count
            guard let enumerator = fileManager.enumerator(
                at: root,
                includingPropertiesForKeys: keys,
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { _, _ in true }
            ) else { continue }

            for case let url as URL in enumerator {
                if Task.isCancelled || visited >= maxVisited { break }
                let name = url.lastPathComponent
                let values = try? url.resourceValues(forKeys: Set(keys))
                let isDirectory = values?.isDirectory == true && values?.isPackage != true
                if isDirectory && skippedDirectoryNames.contains(name) {
                    enumerator.skipDescendants()
                    continue
                }
                let depth = url.standardizedFileURL.pathComponents.count - rootComponents
                if isDirectory && depth >= maxDepth {
                    enumerator.skipDescendants()
                }
                visited += 1
                consider(url, values: values)
            }
        }
        return results
    }

    private nonisolated static func makeFileEntry(for url: URL, homePath: String) -> LauncherEntry? {
        let standardized = url.standardizedFileURL
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey]
        guard FileManager.default.fileExists(atPath: standardized.path),
              let values = try? standardized.resourceValues(forKeys: keys) else { return nil }
        let name = standardized.lastPathComponent
        guard !name.isEmpty, !name.hasPrefix(".") else { return nil }
        let isDirectory = values.isDirectory == true && values.isPackage != true
        let parentPath = abbreviatedPath(standardized.deletingLastPathComponent().path, homePath: homePath)
        return LauncherEntry(
            kind: isDirectory ? .folder : .file,
            title: name,
            subtitle: parentPath,
            url: standardized,
            searchTerms: fileSearchTerms(for: name),
            modifiedAt: values.contentModificationDate
        )
    }

    private nonisolated static func fileSearchTerms(for fileName: String) -> [String] {
        let lower = fileName.lowercased()
        let stem = (fileName as NSString).deletingPathExtension.lowercased()
        var terms: [String] = [lower]
        if !stem.isEmpty && stem != lower { terms.append(stem) }
        if containsCJK(fileName) {
            let pinyin = fileName.applyingTransform(.mandarinToLatin, reverse: false)?
                .applyingTransform(.stripDiacritics, reverse: false) ?? ""
            let compact = pinyin.replacingOccurrences(of: " ", with: "").lowercased()
            let initials = pinyin.split(whereSeparator: \.isWhitespace)
                .compactMap { $0.first.map(String.init) }
                .joined()
                .lowercased()
            if !compact.isEmpty { terms.append(compact) }
            if !initials.isEmpty { terms.append(initials) }
        }
        return terms
    }

    private nonisolated static func matchesFileTerms(_ terms: [String], query: String, tokens: [String]) -> Bool {
        if terms.contains(where: { $0.contains(query) }) { return true }
        if tokens.count > 1, tokens.allSatisfy({ token in terms.contains(where: { $0.contains(token) }) }) {
            return true
        }
        return false
    }

    private nonisolated static func rankFileEntries(
        _ entries: [LauncherEntry],
        query: String,
        homePath: String,
        limit: Int
    ) -> [LauncherEntry] {
        let lower = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = lower.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !lower.isEmpty else { return [] }

        struct Scored {
            let entry: LauncherEntry
            let matchRank: Int
            let locationRank: Int
            let depth: Int
            let modified: TimeInterval
        }

        let scored: [Scored] = entries.compactMap { entry in
            let terms = entry.searchTerms.isEmpty ? fileSearchTerms(for: entry.title) : entry.searchTerms
            let nameLower = entry.title.lowercased()
            let stemLower = (entry.title as NSString).deletingPathExtension.lowercased()
            let matchRank: Int
            if nameLower == lower || stemLower == lower {
                matchRank = 0
            } else if nameLower.hasPrefix(lower) || stemLower.hasPrefix(lower) {
                matchRank = 1
            } else if terms.contains(where: { $0 == lower || $0.hasPrefix(lower) }) {
                matchRank = 2
            } else if tokens.count > 1, tokens.allSatisfy({ token in terms.contains(where: { $0.contains(token) }) }) {
                matchRank = 3
            } else if terms.contains(where: { $0.contains(lower) }) {
                matchRank = 4
            } else {
                return nil
            }
            let path = entry.url.path
            let locationRank = fileLocationPriority(path, homePath: homePath)
            let depth = entry.url.pathComponents.count
            let modified = entry.modifiedAt?.timeIntervalSince1970 ?? 0
            return Scored(entry: entry, matchRank: matchRank, locationRank: locationRank,
                          depth: depth, modified: modified)
        }

        return scored.sorted { lhs, rhs in
            if lhs.matchRank != rhs.matchRank { return lhs.matchRank < rhs.matchRank }
            if lhs.locationRank != rhs.locationRank { return lhs.locationRank < rhs.locationRank }
            if lhs.depth != rhs.depth { return lhs.depth < rhs.depth }
            if abs(lhs.modified - rhs.modified) > 60 { return lhs.modified > rhs.modified }
            return lhs.entry.title.localizedStandardCompare(rhs.entry.title) == .orderedAscending
        }
        .prefix(limit)
        .map(\.entry)
    }

    private nonisolated static func fileLocationPriority(_ path: String, homePath: String) -> Int {
        let preferred = ["\(homePath)/Desktop/", "\(homePath)/Downloads/", "\(homePath)/Documents/"]
        if preferred.contains(where: { path.hasPrefix($0) }) { return 0 }
        let secondary = ["\(homePath)/Pictures/", "\(homePath)/Movies/", "\(homePath)/Music/"]
        if secondary.contains(where: { path.hasPrefix($0) }) { return 1 }
        if path.hasPrefix("\(homePath)/") { return 2 }
        return 3
    }

    nonisolated static func isExcludedFilePath(_ path: String, homePath: String) -> Bool {
        if path.hasPrefix("\(homePath)/Library/") || path == "\(homePath)/Library" { return true }
        if path.hasPrefix("/System/") || path.hasPrefix("/usr/") || path.hasPrefix("/Library/") { return true }
        for fragment in excludedPathFragments where path.contains(fragment) {
            return true
        }
        return false
    }

    nonisolated static func abbreviatedPath(_ path: String, homePath: String) -> String {
        if path == homePath { return "~" }
        let prefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
        if path.hasPrefix(prefix) {
            return "~/" + path.dropFirst(prefix.count)
        }
        return path
    }

    private nonisolated static func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x3400...0x9FFF).contains(scalar.value)
                || (0x3040...0x30FF).contains(scalar.value)
                || (0xAC00...0xD7AF).contains(scalar.value)
        }
    }
}

private extension String {
    /// Cheap subsequence match so "gchrome" still finds "Google Chrome".
    func fuzzyContains(_ needle: String) -> Bool {
        guard !needle.isEmpty else { return true }
        var index = needle.startIndex
        for character in self {
            if character == needle[index] {
                index = needle.index(after: index)
                if index == needle.endIndex { return true }
            }
        }
        return false
    }
}

@MainActor
enum LauncherAction {
    static func isCurrentApplication(_ entry: LauncherEntry,
                                     currentBundleURL: URL = Bundle.main.bundleURL,
                                     currentBundleIdentifier: String? = Bundle.main.bundleIdentifier) -> Bool {
        guard entry.kind == .application else { return false }
        let targetURL = entry.url.resolvingSymlinksInPath().standardizedFileURL
        if targetURL == currentBundleURL.resolvingSymlinksInPath().standardizedFileURL {
            return true
        }
        if let currentBundleIdentifier,
           let targetIdentifier = Bundle(url: entry.url)?.bundleIdentifier,
           currentBundleIdentifier == targetIdentifier {
            return true
        }
        return false
    }

    static func open(_ entry: LauncherEntry) -> String? {
        switch entry.kind {
        case .path:
            return revealOrOpen(entry.url)
        case .application:
            return openApplication(entry.url, title: entry.title)
        case .file:
            return openFile(entry.url, title: entry.title)
        case .folder:
            guard FileManager.default.fileExists(atPath: entry.url.path) else {
                return "无法打开 \(entry.title)"
            }
            return openInFinder(entry.url)
        }
    }

    static func revealInFinder(_ entry: LauncherEntry) -> String? {
        guard FileManager.default.fileExists(atPath: entry.url.path) else {
            return "找不到路径：\(entry.url.path)"
        }
        yieldActivationToFinder()
        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
        return nil
    }

    private static func openApplication(_ url: URL, title: String) -> String? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return "无法打开 \(title)"
        }
        if let running = runningApplication(for: url) {
            NSApp?.yieldActivation(to: running)
            if running.isHidden { running.unhide() }
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.hidesOthers = false
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { app, error in
            Task { @MainActor in
                if let app {
                    if app.isHidden { app.unhide() }
                    if !app.isActive { app.activate() }
                } else if error != nil {
                    _ = NSWorkspace.shared.open(url)
                }
            }
        }
        return nil
    }

    private static func openFile(_ url: URL, title: String) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return "无法打开 \(title)"
        }
        if isDirectory.boolValue && url.pathExtension.lowercased() != "app" {
            return openInFinder(url)
        }
        if let handlerURL = NSWorkspace.shared.urlForApplication(toOpen: url),
           let running = runningApplication(for: handlerURL) {
            NSApp?.yieldActivation(to: running)
            if running.isHidden { running.unhide() }
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(url, configuration: configuration) { app, error in
            Task { @MainActor in
                if let app {
                    if app.isHidden { app.unhide() }
                    if !app.isActive { app.activate() }
                } else if error != nil {
                    _ = NSWorkspace.shared.open(url)
                }
            }
        }
        return nil
    }

    private static func revealOrOpen(_ url: URL) -> String? {
        var isDirectory: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
        if exists {
            if isDirectory.boolValue {
                return openInFinder(url)
            }
            yieldActivationToFinder()
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return nil
        }
        let parent = url.deletingLastPathComponent()
        var parentIsDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: parent.path, isDirectory: &parentIsDirectory),
              parentIsDirectory.boolValue else {
            return "找不到路径：\(url.path)"
        }
        return openInFinder(parent)
    }

    private static func openInFinder(_ url: URL) -> String? {
        yieldActivationToFinder()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(url, configuration: configuration) { app, error in
            Task { @MainActor in
                if let app {
                    if app.isHidden { app.unhide() }
                    if !app.isActive { app.activate() }
                } else if error != nil {
                    _ = NSWorkspace.shared.open(url)
                }
            }
        }
        return nil
    }

    private static func yieldActivationToFinder() {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder")
            .first(where: { !$0.isTerminated }) else { return }
        NSApp?.yieldActivation(to: finder)
        if finder.isHidden { finder.unhide() }
    }

    private static func runningApplication(for applicationURL: URL) -> NSRunningApplication? {
        if let bundleID = Bundle(url: applicationURL)?.bundleIdentifier,
           let match = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .first(where: { !$0.isTerminated }) {
            return match
        }
        let resolved = applicationURL.resolvingSymlinksInPath().standardizedFileURL
        return NSWorkspace.shared.runningApplications.first { app in
            !app.isTerminated &&
                app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == resolved
        }
    }

    static func icon(for entry: LauncherEntry) -> NSImage {
        NSWorkspace.shared.icon(forFile: entry.url.path)
    }
}

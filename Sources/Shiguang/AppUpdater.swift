import AppKit
import CryptoKit
import Foundation

struct AppVersion: Comparable, Equatable, Sendable, CustomStringConvertible {
    let raw: String
    let components: [Int]
    let prerelease: String?

    init?(_ string: String) {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let stripped = (trimmed.hasPrefix("v") || trimmed.hasPrefix("V"))
            ? String(trimmed.dropFirst())
            : trimmed
        let parts = stripped.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let coreParts = parts[0].split(separator: ".")
        guard !coreParts.isEmpty else { return nil }
        var parsed: [Int] = []
        for token in coreParts {
            guard let value = Int(token), value >= 0 else { return nil }
            parsed.append(value)
        }
        self.raw = stripped
        self.components = parsed
        self.prerelease = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
    }

    var description: String { raw }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for idx in 0..<count {
            let l = idx < lhs.components.count ? lhs.components[idx] : 0
            let r = idx < rhs.components.count ? rhs.components[idx] : 0
            if l != r { return l < r }
        }
        switch (lhs.prerelease, rhs.prerelease) {
        case (nil, nil): return false
        case (nil, _?): return false
        case (_?, nil): return true
        case (let l?, let r?):
            return l.compare(r, options: .numeric) == .orderedAscending
        }
    }

    static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

struct GitHubReleaseAsset: Decodable, Equatable, Sendable {
    let name: String
    let browserDownloadURL: URL
    let size: Int64?
    let contentType: String?

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
        case contentType = "content_type"
    }
}

struct GitHubReleasePayload: Decodable, Equatable, Sendable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool
    let publishedAt: String?
    let assets: [GitHubReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case publishedAt = "published_at"
        case assets
    }
}

struct AppUpdateRelease: Equatable, Sendable {
    let version: String
    let tagName: String
    let title: String
    let notes: String
    let releasePageURL: URL
    let downloadAsset: GitHubReleaseAsset?
    let checksumAsset: GitHubReleaseAsset?
    let publishedAt: String?
}

enum AppUpdateState: Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(AppUpdateRelease)
    case downloading(AppUpdateRelease, progress: Double)
    case preparing(AppUpdateRelease)
    case failed(String, release: AppUpdateRelease?)
}

enum AppUpdateError: LocalizedError {
    case httpStatus(Int)
    case rateLimited
    case invalidReleaseVersion(String)
    case noDownloadableAsset
    case checksumMismatch
    case extractionFailed(String)
    case invalidAppBundle(String)
    case codeSignatureInvalid
    case notWritable(URL)

    var errorDescription: String? {
        switch self {
        case .httpStatus(let code):
            return String(format: L("检查更新失败（HTTP %d）。"), code)
        case .rateLimited:
            return L("GitHub 接口暂时限流，请稍后再试。")
        case .invalidReleaseVersion(let tag):
            return "\(L("无法识别发布版本号："))\(tag)"
        case .noDownloadableAsset:
            return L("该版本暂未提供 macOS 安装包，请前往发布页查看。")
        case .checksumMismatch:
            return L("安装包 SHA-256 校验未通过，已中止更新以保护本机安全。")
        case .extractionFailed(let detail):
            return "\(L("解压更新包失败："))\(detail)"
        case .invalidAppBundle(let detail):
            return "\(L("更新包校验失败："))\(detail)"
        case .codeSignatureInvalid:
            return L("更新包签名校验未通过，已中止更新。")
        case .notWritable:
            return L("当前应用目录没有写入权限，已在访达中打开下载的安装包，请手动替换（配置会自动保留）。")
        }
    }
}

enum AppUpdateLogic {
    static var hostArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "universal"
        #endif
    }

    static func selectAsset(from assets: [GitHubReleaseAsset], arch: String = hostArchitecture) -> GitHubReleaseAsset? {
        let lowerArch = arch.lowercased()
        let otherArch = lowerArch == "arm64" ? "x86_64" : "arm64"

        func isCompatible(_ asset: GitHubReleaseAsset) -> Bool {
            let name = asset.name.lowercased()
            if name.contains(otherArch) && !name.contains(lowerArch) && !name.contains("universal") {
                return false
            }
            return true
        }

        let zips = assets.filter { $0.name.lowercased().hasSuffix(".zip") && isCompatible($0) }
        if let exact = zips.first(where: { $0.name.lowercased().contains(lowerArch) }) { return exact }
        if let universal = zips.first(where: { $0.name.lowercased().contains("universal") }) { return universal }
        if let firstZip = zips.first { return firstZip }

        let dmgs = assets.filter { $0.name.lowercased().hasSuffix(".dmg") && isCompatible($0) }
        if let exact = dmgs.first(where: { $0.name.lowercased().contains(lowerArch) }) { return exact }
        if let universal = dmgs.first(where: { $0.name.lowercased().contains("universal") }) { return universal }
        return dmgs.first
    }

    static func selectChecksumAsset(for asset: GitHubReleaseAsset?, in assets: [GitHubReleaseAsset]) -> GitHubReleaseAsset? {
        let checksumAssets = assets.filter {
            let lower = $0.name.lowercased()
            return lower.hasSuffix(".sha256") || lower.hasSuffix(".sha256sum") || lower.contains("checksum")
        }
        guard !checksumAssets.isEmpty else { return nil }
        if let asset {
            let base = (asset.name as NSString).deletingPathExtension.lowercased()
            if let matched = checksumAssets.first(where: { $0.name.lowercased().hasPrefix(base) }) {
                return matched
            }
        }
        return checksumAssets.first
    }

    static func expectedSHA256(forFileNamed fileName: String, in checksumText: String) -> String? {
        let target = fileName.lowercased()
        let lines = checksumText.components(separatedBy: .newlines)
        var fallbackDigest: String?
        var digestCount = 0

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }
            let tokens = line.split(maxSplits: 1, whereSeparator: \.isWhitespace)
            guard let first = tokens.first else { continue }
            let candidate = String(first).lowercased()
            guard candidate.count == 64, candidate.allSatisfy({ $0.isHexDigit }) else { continue }
            digestCount += 1
            if digestCount == 1 { fallbackDigest = candidate }
            if tokens.count == 2 {
                let referenced = String(tokens[1])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "*"))
                let baseName = (referenced as NSString).lastPathComponent.lowercased()
                if baseName == target {
                    return candidate
                }
            }
        }
        return digestCount == 1 ? fallbackDigest : nil
    }

    static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = handle.readData(ofLength: 256 * 1024)
            guard !chunk.isEmpty else { return false }
            hasher.update(data: chunk)
            return true
        }) {}
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func evaluate(payload: GitHubReleasePayload, currentVersion: String,
                         arch: String = hostArchitecture) throws -> AppUpdateRelease? {
        guard !payload.draft else { return nil }
        guard let remote = AppVersion(payload.tagName) else {
            throw AppUpdateError.invalidReleaseVersion(payload.tagName)
        }
        guard let local = AppVersion(currentVersion) else {
            throw AppUpdateError.invalidReleaseVersion(currentVersion)
        }
        guard remote > local else { return nil }

        let download = selectAsset(from: payload.assets, arch: arch)
        let checksum = selectChecksumAsset(for: download, in: payload.assets)
        let title = (payload.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? "NookBox \(remote.raw)"
        let notes = (payload.body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return AppUpdateRelease(
            version: remote.raw,
            tagName: payload.tagName,
            title: title,
            notes: notes,
            releasePageURL: payload.htmlURL,
            downloadAsset: download,
            checksumAsset: checksum,
            publishedAt: payload.publishedAt
        )
    }
}

@MainActor
final class AppUpdater: ObservableObject {
    static let repository = "youcanyoudonocannobb/shiguang-screenshot"
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/\(repository)/releases")!

    @Published private(set) var state: AppUpdateState = .idle
    @Published private(set) var lastCheckedAt: Date?

    var onBeforeRelaunchForUpdate: (() -> Void)?
    var onAvailabilityChanged: (() -> Void)?

    private var activeTask: Task<Void, Never>?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.2"
    }

    var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "-"
    }

    var availableRelease: AppUpdateRelease? {
        switch state {
        case .available(let release), .downloading(let release, _), .preparing(let release):
            return release
        case .failed(_, let release):
            return release
        case .idle, .checking, .upToDate:
            return nil
        }
    }

    var isBusy: Bool {
        switch state {
        case .checking, .downloading, .preparing:
            return true
        case .idle, .upToDate, .available, .failed:
            return false
        }
    }

    func checkForUpdates(silent: Bool = false) {
        guard !isBusy else { return }
        activeTask?.cancel()
        if !silent {
            state = .checking
        }
        let localVersion = currentVersion
        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let release = try await Self.fetchLatestUpdate(currentVersion: localVersion)
                guard !Task.isCancelled else { return }
                let now = Date()
                self.lastCheckedAt = now
                if let release {
                    self.state = .available(release)
                } else {
                    self.state = .upToDate(checkedAt: now)
                }
                self.onAvailabilityChanged?()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if !silent {
                    self.state = .failed(error.localizedDescription, release: self.availableRelease)
                    self.onAvailabilityChanged?()
                }
            }
        }
    }

    func installUpdate(_ release: AppUpdateRelease) {
        guard !isBusy else { return }
        guard let asset = release.downloadAsset else {
            NSWorkspace.shared.open(release.releasePageURL)
            return
        }
        activeTask?.cancel()
        state = .downloading(release, progress: 0)
        onAvailabilityChanged?()

        let currentBundleURL = Bundle.main.bundleURL.standardizedFileURL
        let expectedBundleID = Bundle.main.bundleIdentifier ?? "dev.shiguang.screenshot"
        let currentExecutableURL = Bundle.main.executableURL

        activeTask = Task { [weak self] in
            guard let self else { return }
            let stagingRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("nookbox-update-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
                let archiveURL = stagingRoot.appendingPathComponent(asset.name)

                try await self.downloadFile(from: asset.browserDownloadURL, expectedSize: asset.size, to: archiveURL) { progress in
                    self.state = .downloading(release, progress: progress)
                }

                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: stagingRoot)
                    return
                }
                self.state = .preparing(release)

                if let checksumAsset = release.checksumAsset {
                    let checksumText = try await Self.fetchText(from: checksumAsset.browserDownloadURL)
                    if let expected = AppUpdateLogic.expectedSHA256(forFileNamed: asset.name, in: checksumText) {
                        let actual = try await Task.detached(priority: .userInitiated) {
                            try AppUpdateLogic.sha256Hex(of: archiveURL)
                        }.value
                        guard actual.lowercased() == expected.lowercased() else {
                            throw AppUpdateError.checksumMismatch
                        }
                    }
                }

                let extractDir = stagingRoot.appendingPathComponent("extracted", isDirectory: true)
                try FileManager.default.createDirectory(at: extractDir, withIntermediateDirectories: true)

                let extractedAppURL = try await Task.detached(priority: .userInitiated) {
                    try Self.extractAndValidateApp(
                        archiveURL: archiveURL,
                        into: extractDir,
                        expectedBundleID: expectedBundleID
                    )
                }.value

                let parentDir = currentBundleURL.deletingLastPathComponent()
                guard currentBundleURL.pathExtension == "app",
                      let currentExecutableURL,
                      FileManager.default.isWritableFile(atPath: parentDir.path) else {
                    NSWorkspace.shared.activateFileViewerSelecting([archiveURL])
                    throw AppUpdateError.notWritable(currentBundleURL)
                }

                self.onBeforeRelaunchForUpdate?()
                try AppRelauncher.startUpdateInstall(
                    helperExecutableURL: currentExecutableURL,
                    targetBundleURL: currentBundleURL,
                    stagedBundleURL: extractedAppURL,
                    stagingRootURL: stagingRoot,
                    parentPID: ProcessInfo.processInfo.processIdentifier
                )
                NSApp.terminate(nil)
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: stagingRoot)
                self.state = .available(release)
                self.onAvailabilityChanged?()
            } catch let error as AppUpdateError {
                if case .notWritable = error {
                    // Keep stagingRoot so user can drag the revealed archive/app.
                } else {
                    try? FileManager.default.removeItem(at: stagingRoot)
                }
                self.state = .failed(error.localizedDescription, release: release)
                self.onAvailabilityChanged?()
            } catch {
                try? FileManager.default.removeItem(at: stagingRoot)
                self.state = .failed(error.localizedDescription, release: release)
                self.onAvailabilityChanged?()
            }
        }
    }

    func openReleasePage() {
        NSWorkspace.shared.open(availableRelease?.releasePageURL ?? Self.releasesPageURL)
    }

    /// Removes abandoned update staging folders older than `days` without touching any app configuration.
    nonisolated static func pruneExpiredTempCaches(olderThanDays days: Int = 45, now: Date = Date()) {
        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let cutoff = calendar.date(byAdding: .day, value: -(max(1, days) - 1), to: startOfToday) ?? startOfToday
        guard let items = try? fm.contentsOfDirectory(
            at: tempDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for item in items where item.lastPathComponent.hasPrefix("nookbox-update-") {
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
            let stamp = values?.contentModificationDate ?? values?.creationDate ?? .distantPast
            if stamp < cutoff {
                try? fm.removeItem(at: item)
            }
        }
    }

    // MARK: - Networking & Extraction

    private static func makeGitHubRequest(url: URL, timeout: TimeInterval = 15) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.2"
        request.setValue("NookBox/\(version)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private static func fetchLatestUpdate(currentVersion: String) async throws -> AppUpdateRelease? {
        let request = makeGitHubRequest(url: latestReleaseAPIURL)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.httpStatus(0)
        }
        if http.statusCode == 404 {
            return nil
        }
        if http.statusCode == 403,
           http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
            throw AppUpdateError.rateLimited
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AppUpdateError.httpStatus(http.statusCode)
        }
        let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        return try AppUpdateLogic.evaluate(payload: payload, currentVersion: currentVersion)
    }

    private static func fetchText(from url: URL) async throws -> String {
        let request = makeGitHubRequest(url: url, timeout: 20)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AppUpdateError.httpStatus(http.statusCode)
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func downloadFile(
        from url: URL,
        expectedSize: Int64?,
        to destination: URL,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.setValue("NookBox/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AppUpdateError.httpStatus(http.statusCode)
        }
        let total = response.expectedContentLength > 0 ? response.expectedContentLength : (expectedSize ?? -1)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let handle = try FileHandle(forWritingTo: destination)
        defer { try? handle.close() }

        var buffer = Data()
        buffer.reserveCapacity(128 * 1024)
        var written: Int64 = 0
        var lastReported: Double = -1

        for try await byte in bytes {
            try Task.checkCancellation()
            buffer.append(byte)
            if buffer.count >= 64 * 1024 {
                handle.write(buffer)
                written += Int64(buffer.count)
                buffer.removeAll(keepingCapacity: true)
                if total > 0 {
                    let progress = min(1, Double(written) / Double(total))
                    if progress - lastReported >= 0.015 || progress >= 1 {
                        lastReported = progress
                        onProgress(progress)
                    }
                }
            }
        }
        if !buffer.isEmpty {
            handle.write(buffer)
            written += Int64(buffer.count)
        }
        onProgress(1)
    }

    nonisolated private static func extractAndValidateApp(
        archiveURL: URL,
        into extractDir: URL,
        expectedBundleID: String
    ) throws -> URL {
        let lower = archiveURL.lastPathComponent.lowercased()
        if lower.hasSuffix(".zip") {
            try runTool("/usr/bin/ditto", arguments: ["-x", "-k", archiveURL.path, extractDir.path])
        } else if lower.hasSuffix(".dmg") {
            let mountPoint = extractDir.deletingLastPathComponent().appendingPathComponent("dmg-mount", isDirectory: true)
            try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
            try runTool("/usr/bin/hdiutil", arguments: [
                "attach", archiveURL.path,
                "-mountpoint", mountPoint.path,
                "-nobrowse", "-readonly", "-quiet"
            ])
            defer {
                _ = try? runTool("/usr/bin/hdiutil", arguments: ["detach", mountPoint.path, "-force", "-quiet"])
                try? FileManager.default.removeItem(at: mountPoint)
            }
            guard let mountedApp = findAppBundle(in: mountPoint) else {
                throw AppUpdateError.invalidAppBundle(L("镜像中未找到 .app 应用包。"))
            }
            let destination = extractDir.appendingPathComponent(mountedApp.lastPathComponent)
            try runTool("/usr/bin/ditto", arguments: [mountedApp.path, destination.path])
        } else {
            throw AppUpdateError.noDownloadableAsset
        }

        guard let appURL = findAppBundle(in: extractDir) else {
            throw AppUpdateError.invalidAppBundle(L("解压后未找到 .app 应用包。"))
        }
        guard let bundle = Bundle(url: appURL),
              bundle.bundleIdentifier == expectedBundleID else {
            throw AppUpdateError.invalidAppBundle(L("应用标识符不匹配，已取消安装。"))
        }
        guard let executable = bundle.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw AppUpdateError.invalidAppBundle(L("新版本缺少可执行文件。"))
        }
        do {
            try runTool("/usr/bin/codesign", arguments: ["--verify", "--deep", "--strict", appURL.path])
        } catch {
            throw AppUpdateError.codeSignatureInvalid
        }
        return appURL
    }

    nonisolated private static func findAppBundle(in directory: URL) -> URL? {
        let fm = FileManager.default
        guard let topItems = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        if let direct = topItems.first(where: { $0.pathExtension == "app" }) {
            return direct
        }
        for item in topItems {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: item.path, isDirectory: &isDir), isDir.boolValue,
               let nested = try? fm.contentsOfDirectory(
                at: item,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
               ),
               let found = nested.first(where: { $0.pathExtension == "app" }) {
                return found
            }
        }
        return nil
    }

    @discardableResult
    nonisolated private static func runTool(_ path: String, arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        let stderrPipe = Pipe()
        process.standardOutput = FileHandle.nullDevice
        process.standardError = stderrPipe
        try process.run()
        process.waitUntilExit()
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw AppUpdateError.extractionFailed(errText.isEmpty ? "exit \(process.terminationStatus)" : errText)
        }
        return errText
    }
}

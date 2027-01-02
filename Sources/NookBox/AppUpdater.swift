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

struct GitHubReleaseAsset: Codable, Equatable, Sendable {
    let name: String
    let browserDownloadURL: URL
    let size: Int64?
    let contentType: String?
    let digest: String?

    init(name: String, browserDownloadURL: URL, size: Int64?, contentType: String?, digest: String? = nil) {
        self.name = name
        self.browserDownloadURL = browserDownloadURL
        self.size = size
        self.contentType = contentType
        self.digest = digest
    }

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
        case contentType = "content_type"
        case digest
    }
}

struct GitHubReleasePayload: Codable, Equatable, Sendable {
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

    static let releaseMirrorPrefixes: [String] = [
        "https://hk.gh-proxy.com/",
        "https://ghfast.top/",
        "https://cdn.gh-proxy.com/",
        "https://gh-proxy.com/"
    ]

    /// Parses GitHub API asset `digest` field such as `"sha256:<64 hex>"`.
    static func expectedSHA256(fromDigest digest: String?) -> String? {
        guard let digest else { return nil }
        var token = digest.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if token.hasPrefix("sha256:") {
            token = String(token.dropFirst("sha256:".count))
        }
        guard token.count == 64, token.allSatisfy({ $0.isHexDigit }) else { return nil }
        return token
    }

    /// Builds candidate download URLs (direct GitHub + optional release mirrors).
    /// Mirrors are only enabled when an authoritative SHA-256 digest is available
    /// so untrusted proxies can never alter the downloaded archive.
    static func candidateDownloadURLs(for originalURL: URL, allowMirrors: Bool) -> [URL] {
        var candidates = [originalURL]
        guard allowMirrors,
              originalURL.scheme?.lowercased() == "https",
              originalURL.host?.lowercased() == "github.com",
              originalURL.path.contains("/releases/download/") else {
            return candidates
        }
        let raw = originalURL.absoluteString
        for prefix in releaseMirrorPrefixes {
            if let mirrored = URL(string: prefix + raw), !candidates.contains(mirrored) {
                candidates.append(mirrored)
            }
        }
        return candidates
    }

    /// Parses the total byte size from an HTTP `Content-Range` header such as
    /// `"bytes 0-65535/5313573"`.
    static func parseContentRangeTotal(_ header: String?) -> Int64? {
        guard let header else { return nil }
        guard let slash = header.lastIndex(of: "/") else { return nil }
        let totalToken = header[header.index(after: slash)...]
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let total = Int64(totalToken), total > 0 else { return nil }
        return total
    }

    /// Splits `[initialOffset, totalSize - 1]` into balanced contiguous byte
    /// ranges for concurrent HTTP Range downloads.
    static func byteRanges(
        totalSize: Int64,
        initialOffset: Int64 = 0,
        segmentCount: Int = 4,
        minimumChunkBytes: Int64 = 256 * 1024
    ) -> [ClosedRange<Int64>] {
        let start = max(0, initialOffset)
        guard totalSize > start else { return [] }
        let remaining = totalSize - start
        let maxByChunk = max(1, Int(remaining / max(1, minimumChunkBytes)))
        let count = max(1, min(segmentCount, maxByChunk))
        let base = remaining / Int64(count)
        let extra = remaining % Int64(count)

        var ranges: [ClosedRange<Int64>] = []
        ranges.reserveCapacity(count)
        var cursor = start
        for idx in 0..<count {
            let length = base + (Int64(idx) < extra ? 1 : 0)
            guard length > 0 else { continue }
            let end = cursor + length - 1
            ranges.append(cursor...end)
            cursor = end + 1
        }
        return ranges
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
            ?? "Trove \(remote.raw)"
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
    static let repository = "youcanyoudonocannobb/Trove"
    static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    static let releasesPageURL = URL(string: "https://github.com/\(repository)/releases")!

    @Published private(set) var state: AppUpdateState = .idle
    @Published private(set) var lastCheckedAt: Date?

    var onBeforeRelaunchForUpdate: (() -> Void)?
    var onAvailabilityChanged: (() -> Void)?

    private static let cachedCheckedAtKey = "updates.cachedLastCheckedAt.v1"
    private static let cachedETagKey = "updates.cachedETag.v1"
    private static let cachedPayloadKey = "updates.cachedPayload.v1"

    private var activeTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var isCheckingSilently = false
    private var lastReleaseETag: String?
    private var lastReleasePayload: GitHubReleasePayload?

    init() {
        let defaults = UserDefaults.standard
        if let ts = defaults.object(forKey: Self.cachedCheckedAtKey) as? TimeInterval, ts > 0 {
            self.lastCheckedAt = Date(timeIntervalSince1970: ts)
        }
        self.lastReleaseETag = defaults.string(forKey: Self.cachedETagKey)
        if let data = defaults.data(forKey: Self.cachedPayloadKey),
           let payload = try? JSONDecoder().decode(GitHubReleasePayload.self, from: data) {
            self.lastReleasePayload = payload
            if let release = try? AppUpdateLogic.evaluate(payload: payload, currentVersion: currentVersion) {
                self.state = .available(release)
            } else if let checked = self.lastCheckedAt {
                self.state = .upToDate(checkedAt: checked)
            }
        }
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.2"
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

    func checkForUpdatesIfStale(maxAge: TimeInterval, silent: Bool = true) {
        if let lastCheckedAt, Date().timeIntervalSince(lastCheckedAt) < maxAge {
            return
        }
        checkForUpdates(silent: silent)
    }

    func checkForUpdates(silent: Bool = false, retryOnFailure: Bool = false) {
        guard !isBusy else { return }
        if silent && isCheckingSilently { return }
        retryTask?.cancel()
        retryTask = nil
        activeTask?.cancel()
        if silent {
            isCheckingSilently = true
        } else {
            isCheckingSilently = false
            state = .checking
        }
        let localVersion = currentVersion
        let cachedETag = lastReleaseETag
        let cachedPayload = lastReleasePayload
        activeTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if silent {
                    self.isCheckingSilently = false
                }
            }
            do {
                let result = try await Self.fetchLatestUpdate(
                    currentVersion: localVersion,
                    ifNoneMatch: cachedETag,
                    cachedPayload: cachedPayload
                )
                guard !Task.isCancelled else { return }
                let now = Date()
                self.lastCheckedAt = now
                UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.cachedCheckedAtKey)
                if let etag = result.etag {
                    self.lastReleaseETag = etag
                    UserDefaults.standard.set(etag, forKey: Self.cachedETagKey)
                }
                if let payload = result.payload {
                    self.lastReleasePayload = payload
                    if let encoded = try? JSONEncoder().encode(payload) {
                        UserDefaults.standard.set(encoded, forKey: Self.cachedPayloadKey)
                    }
                }
                if let release = result.release {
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
                } else if retryOnFailure {
                    self.retryTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(45))
                        guard let self, !Task.isCancelled else { return }
                        self.retryTask = nil
                        self.checkForUpdates(silent: true, retryOnFailure: false)
                    }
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
        let expectedBundleID = Bundle.main.bundleIdentifier ?? "dev.nookbox.screenshot"
        let currentExecutableURL = Bundle.main.executableURL
        let userAgent = "Trove/\(currentVersion)"

        activeTask = Task { [weak self] in
            guard let self else { return }
            let stagingRoot = FileManager.default.temporaryDirectory
                .appendingPathComponent("nookbox-update-\(UUID().uuidString)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
                let archiveURL = stagingRoot.appendingPathComponent(asset.name)

                // Prefer the SHA-256 digest embedded directly in the GitHub API response
                // (zero extra round-trips). Fall back to fetching the .sha256 asset if absent.
                var expectedDigest = AppUpdateLogic.expectedSHA256(fromDigest: asset.digest)
                if expectedDigest == nil, let checksumAsset = release.checksumAsset {
                    if let checksumText = try? await Self.fetchText(from: checksumAsset.browserDownloadURL) {
                        expectedDigest = AppUpdateLogic.expectedSHA256(forFileNamed: asset.name, in: checksumText)
                    }
                }

                try await AppUpdateDownloader.downloadVerifiedArchive(
                    from: asset.browserDownloadURL,
                    expectedSize: asset.size,
                    expectedSHA256: expectedDigest,
                    userAgent: userAgent,
                    to: archiveURL
                ) { [weak self] progress in
                    guard let self, case .downloading = self.state else { return }
                    self.state = .downloading(release, progress: progress)
                }

                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: stagingRoot)
                    return
                }
                self.state = .preparing(release)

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

    private static let metadataSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 15
        config.httpMaximumConnectionsPerHost = 6
        return URLSession(configuration: config)
    }()

    private static func makeGitHubRequest(url: URL, timeout: TimeInterval = 12) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.2.2"
        request.setValue("Trove/\(version)", forHTTPHeaderField: "User-Agent")
        return request
    }

    private struct FetchLatestResult {
        let release: AppUpdateRelease?
        let etag: String?
        let payload: GitHubReleasePayload?
    }

    private static func fetchLatestUpdate(
        currentVersion: String,
        ifNoneMatch: String? = nil,
        cachedPayload: GitHubReleasePayload? = nil
    ) async throws -> FetchLatestResult {
        var request = makeGitHubRequest(url: latestReleaseAPIURL, timeout: 10)
        if let ifNoneMatch, !ifNoneMatch.isEmpty, cachedPayload != nil {
            request.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
        }
        let (data, response) = try await metadataSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppUpdateError.httpStatus(0)
        }
        if http.statusCode == 304, let cachedPayload {
            let release = try AppUpdateLogic.evaluate(payload: cachedPayload, currentVersion: currentVersion)
            return FetchLatestResult(release: release, etag: ifNoneMatch, payload: cachedPayload)
        }
        if http.statusCode == 404 {
            return FetchLatestResult(release: nil, etag: nil, payload: nil)
        }
        if http.statusCode == 403,
           http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
            throw AppUpdateError.rateLimited
        }
        guard (200..<300).contains(http.statusCode) else {
            throw AppUpdateError.httpStatus(http.statusCode)
        }
        let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: data)
        let release = try AppUpdateLogic.evaluate(payload: payload, currentVersion: currentVersion)
        let etag = http.value(forHTTPHeaderField: "ETag")
        return FetchLatestResult(release: release, etag: etag, payload: payload)
    }

    private static func fetchText(from url: URL) async throws -> String {
        let request = makeGitHubRequest(url: url, timeout: 10)
        let (data, response) = try await metadataSession.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AppUpdateError.httpStatus(http.statusCode)
        }
        return String(decoding: data, as: UTF8.self)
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
        let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw AppUpdateError.extractionFailed(errText.isEmpty ? "exit \(process.terminationStatus)" : errText)
        }
        return errText
    }
}

/// High-throughput, off-main-actor downloader for GitHub Release archives.
/// Races direct + mirror routes with a lightweight 64 KB Range probe, downloads
/// via 4 parallel HTTP Range segments using native chunked `URLSessionDataDelegate`
/// callbacks and POSIX `pwrite`, verifies SHA-256, and transparently falls back
/// to direct GitHub if any mirror fails or mismatches.
enum AppUpdateDownloader {
    private static let probeBytes: Int64 = 64 * 1024
    private static let segmentedThresholdBytes: Int64 = 512 * 1024
    private static let parallelSegmentCount = 4

    private struct RouteProbe: Sendable {
        let url: URL
        let supportsRange: Bool
        let totalSize: Int64?
        let initialData: Data
    }

    private final class ProgressTracker: @unchecked Sendable {
        private let lock = NSLock()
        private let totalBytes: Int64
        private let callback: @MainActor (Double) -> Void
        private var writtenBytes: Int64 = 0
        private var lastReportedProgress: Double = -1
        private var lastReportedTime: ContinuousClock.Instant?

        init(totalBytes: Int64, callback: @escaping @MainActor (Double) -> Void) {
            self.totalBytes = totalBytes
            self.callback = callback
        }

        func add(_ delta: Int64) {
            guard delta > 0, totalBytes > 0 else { return }
            let now = ContinuousClock.now
            var progressToEmit: Double?
            lock.lock()
            writtenBytes += delta
            let progress = min(0.999, max(0, Double(writtenBytes) / Double(totalBytes)))
            let enoughDelta = progress - lastReportedProgress >= 0.01
            let enoughTime = lastReportedTime.map { $0.duration(to: now) >= .milliseconds(50) } ?? true
            if enoughDelta || enoughTime {
                lastReportedProgress = progress
                lastReportedTime = now
                progressToEmit = progress
            }
            lock.unlock()
            if let progressToEmit {
                Task { @MainActor [callback] in
                    callback(progressToEmit)
                }
            }
        }

        func reset() {
            lock.lock()
            writtenBytes = 0
            lastReportedProgress = -1
            lastReportedTime = nil
            lock.unlock()
            Task { @MainActor [callback] in
                callback(0)
            }
        }

        func finish() {
            Task { @MainActor [callback] in
                callback(1)
            }
        }
    }

    private final class ChunkedSession: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private final class TaskState {
            let expectedStatusCodes: Set<Int>
            let onResponse: (HTTPURLResponse) throws -> Void
            let onChunk: (Data) throws -> Void
            var continuation: CheckedContinuation<HTTPURLResponse, Error>?
            var response: HTTPURLResponse?
            var failure: Error?

            init(
                expectedStatusCodes: Set<Int>,
                onResponse: @escaping (HTTPURLResponse) throws -> Void,
                onChunk: @escaping (Data) throws -> Void,
                continuation: CheckedContinuation<HTTPURLResponse, Error>
            ) {
                self.expectedStatusCodes = expectedStatusCodes
                self.onResponse = onResponse
                self.onChunk = onChunk
                self.continuation = continuation
            }
        }

        private let lock = NSLock()
        private var states: [ObjectIdentifier: TaskState] = [:]
        private var session: URLSession!

        override init() {
            super.init()
            let config = URLSessionConfiguration.ephemeral
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.urlCache = nil
            config.timeoutIntervalForRequest = 15
            config.timeoutIntervalForResource = 120
            config.httpMaximumConnectionsPerHost = 8
            let queue = OperationQueue()
            queue.name = "dev.nookbox.updater.download"
            queue.maxConcurrentOperationCount = 1
            queue.qualityOfService = .userInitiated
            self.session = URLSession(configuration: config, delegate: self, delegateQueue: queue)
        }

        func invalidate() {
            session.invalidateAndCancel()
            lock.lock()
            var continuations: [CheckedContinuation<HTTPURLResponse, Error>] = []
            for state in states.values {
                if let continuation = state.continuation {
                    state.continuation = nil
                    continuations.append(continuation)
                }
            }
            states.removeAll()
            lock.unlock()
            for continuation in continuations {
                continuation.resume(throwing: CancellationError())
            }
        }

        func stream(
            request: URLRequest,
            expectedStatusCodes: Set<Int>,
            onResponse: @escaping (HTTPURLResponse) throws -> Void = { _ in },
            onChunk: @escaping (Data) throws -> Void
        ) async throws -> HTTPURLResponse {
            try Task.checkCancellation()
            let task = session.dataTask(with: request)
            let taskKey = ObjectIdentifier(task)
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let state = TaskState(
                        expectedStatusCodes: expectedStatusCodes,
                        onResponse: onResponse,
                        onChunk: onChunk,
                        continuation: continuation
                    )
                    lock.lock()
                    let alreadyCancelled = Task.isCancelled
                    if !alreadyCancelled {
                        states[taskKey] = state
                    } else {
                        state.continuation = nil
                    }
                    lock.unlock()
                    if alreadyCancelled {
                        task.cancel()
                        continuation.resume(throwing: CancellationError())
                    } else {
                        task.resume()
                    }
                }
            } onCancel: {
                task.cancel()
                self.lock.lock()
                let state = self.states.removeValue(forKey: taskKey)
                let continuation = state?.continuation
                state?.continuation = nil
                self.lock.unlock()
                continuation?.resume(throwing: CancellationError())
            }
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            let taskKey = ObjectIdentifier(dataTask)
            lock.lock()
            let state = states[taskKey]
            lock.unlock()
            guard let state else {
                completionHandler(.cancel)
                return
            }
            guard let http = response as? HTTPURLResponse else {
                state.failure = AppUpdateError.httpStatus(0)
                completionHandler(.cancel)
                return
            }
            guard state.expectedStatusCodes.contains(http.statusCode) else {
                state.failure = AppUpdateError.httpStatus(http.statusCode)
                completionHandler(.cancel)
                return
            }
            if let contentType = http.value(forHTTPHeaderField: "Content-Type")?.lowercased(),
               contentType.contains("text/html") {
                state.failure = AppUpdateError.httpStatus(502)
                completionHandler(.cancel)
                return
            }
            do {
                try state.onResponse(http)
                state.response = http
                completionHandler(.allow)
            } catch {
                state.failure = error
                completionHandler(.cancel)
            }
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let taskKey = ObjectIdentifier(dataTask)
            lock.lock()
            let state = states[taskKey]
            lock.unlock()
            guard let state, state.failure == nil else { return }
            do {
                try state.onChunk(data)
            } catch {
                state.failure = error
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            let taskKey = ObjectIdentifier(task)
            lock.lock()
            let state = states.removeValue(forKey: taskKey)
            let continuation = state?.continuation
            state?.continuation = nil
            lock.unlock()
            guard let state, let continuation else { return }

            if let explicitFailure = state.failure {
                continuation.resume(throwing: explicitFailure)
            } else if let error {
                if (error as NSError).code == NSURLErrorCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    continuation.resume(throwing: error)
                }
            } else if let response = state.response {
                continuation.resume(returning: response)
            } else {
                continuation.resume(throwing: AppUpdateError.httpStatus(0))
            }
        }
    }

    static func downloadVerifiedArchive(
        from originalURL: URL,
        expectedSize: Int64?,
        expectedSHA256: String?,
        userAgent: String,
        to destination: URL,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws {
        // Only enable third-party GitHub mirrors when we have an authoritative SHA-256.
        let candidates = AppUpdateLogic.candidateDownloadURLs(
            for: originalURL,
            allowMirrors: expectedSHA256 != nil
        )

        let fastestProbe = await raceFastestProbe(
            urls: candidates,
            expectedSize: expectedSize,
            userAgent: userAgent
        )

        var orderedRoutes: [(url: URL, probe: RouteProbe?)] = []
        if let fastestProbe {
            orderedRoutes.append((fastestProbe.url, fastestProbe))
        }
        for url in candidates where url != fastestProbe?.url {
            orderedRoutes.append((url, nil))
        }
        if !orderedRoutes.contains(where: { $0.url == originalURL }) {
            orderedRoutes.append((originalURL, nil))
        }

        var lastError: Error = AppUpdateError.httpStatus(0)
        for route in orderedRoutes {
            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: destination)
            do {
                try await downloadRoute(
                    url: route.url,
                    probe: route.probe,
                    expectedSize: expectedSize,
                    userAgent: userAgent,
                    to: destination,
                    onProgress: onProgress
                )
                if let expectedSHA256 {
                    let actual = try AppUpdateLogic.sha256Hex(of: destination)
                    guard actual.lowercased() == expectedSHA256.lowercased() else {
                        throw AppUpdateError.checksumMismatch
                    }
                }
                return
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: destination)
                throw CancellationError()
            } catch {
                try? FileManager.default.removeItem(at: destination)
                lastError = error
                await MainActor.run { onProgress(0) }
            }
        }
        throw lastError
    }

    private static func raceFastestProbe(
        urls: [URL],
        expectedSize: Int64?,
        userAgent: String
    ) async -> RouteProbe? {
        guard !urls.isEmpty else { return nil }
        let session = ChunkedSession()
        defer { session.invalidate() }

        return await withTaskGroup(of: RouteProbe?.self) { group in
            for url in urls {
                group.addTask {
                    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
                    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                    request.setValue("bytes=0-\(probeBytes - 1)", forHTTPHeaderField: "Range")
                    var collected = Data()
                    collected.reserveCapacity(Int(probeBytes))
                    do {
                        let response = try await session.stream(
                            request: request,
                            expectedStatusCodes: [200, 206],
                            onResponse: { http in
                                if http.statusCode == 206,
                                   let expectedSize,
                                   let rangeTotal = AppUpdateLogic.parseContentRangeTotal(
                                       http.value(forHTTPHeaderField: "Content-Range")
                                   ),
                                   rangeTotal != expectedSize {
                                    throw AppUpdateError.httpStatus(502)
                                }
                            },
                            onChunk: { chunk in
                                collected.append(chunk)
                                // Guard against a server ignoring Range and streaming the entire file during probe.
                                if collected.count > Int(probeBytes * 2) {
                                    throw AppUpdateError.httpStatus(200)
                                }
                            }
                        )
                        guard !collected.isEmpty else { return nil }
                        if response.statusCode == 206 {
                            let total = AppUpdateLogic.parseContentRangeTotal(
                                response.value(forHTTPHeaderField: "Content-Range")
                            ) ?? expectedSize
                            return RouteProbe(url: url, supportsRange: true, totalSize: total, initialData: collected)
                        }
                        let total = response.expectedContentLength > 0 ? response.expectedContentLength : expectedSize
                        return RouteProbe(url: url, supportsRange: false, totalSize: total, initialData: collected)
                    } catch {
                        return nil
                    }
                }
            }

            for await result in group {
                if let winner = result {
                    group.cancelAll()
                    return winner
                }
            }
            return nil
        }
    }

    private static func downloadRoute(
        url: URL,
        probe: RouteProbe?,
        expectedSize: Int64?,
        userAgent: String,
        to destination: URL,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws {
        // Fast path: if the probe already retrieved the entire small file cleanly.
        if let probe, let total = probe.totalSize, Int64(probe.initialData.count) == total {
            try probe.initialData.write(to: destination, options: .atomic)
            await MainActor.run { onProgress(1) }
            return
        }

        // Parallel 4-segment Range download when supported and worth splitting.
        if let probe, probe.supportsRange,
           let total = probe.totalSize,
           total >= segmentedThresholdBytes {
            try await downloadSegmented(
                url: url,
                initialData: probe.initialData,
                totalSize: total,
                userAgent: userAgent,
                to: destination,
                onProgress: onProgress
            )
            return
        }

        // Single-stream native chunked download (zero byte-by-byte loop).
        try await downloadSingleStream(
            url: url,
            expectedSize: probe?.totalSize ?? expectedSize,
            userAgent: userAgent,
            to: destination,
            onProgress: onProgress
        )
    }

    private static func downloadSegmented(
        url: URL,
        initialData: Data,
        totalSize: Int64,
        userAgent: String,
        to destination: URL,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws {
        let fd = open(destination.path, O_CREAT | O_TRUNC | O_RDWR, 0o644)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { close(fd) }

        if ftruncate(fd, off_t(totalSize)) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        try pwriteAll(fd: fd, data: initialData, at: 0)

        let tracker = ProgressTracker(totalBytes: totalSize, callback: onProgress)
        tracker.add(Int64(initialData.count))

        let ranges = AppUpdateLogic.byteRanges(
            totalSize: totalSize,
            initialOffset: Int64(initialData.count),
            segmentCount: parallelSegmentCount
        )
        let session = ChunkedSession()
        defer { session.invalidate() }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for range in ranges {
                group.addTask {
                    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
                    request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
                    request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")

                    let expectedLength = range.upperBound - range.lowerBound + 1
                    var cursor = range.lowerBound
                    var segmentWritten: Int64 = 0

                    _ = try await session.stream(
                        request: request,
                        expectedStatusCodes: [206],
                        onChunk: { chunk in
                            let nextWritten = segmentWritten + Int64(chunk.count)
                            guard nextWritten <= expectedLength else {
                                throw AppUpdateError.httpStatus(502)
                            }
                            try pwriteAll(fd: fd, data: chunk, at: cursor)
                            cursor += Int64(chunk.count)
                            segmentWritten = nextWritten
                            tracker.add(Int64(chunk.count))
                        }
                    )
                    guard segmentWritten == expectedLength else {
                        throw AppUpdateError.httpStatus(502)
                    }
                }
            }
            try await group.waitForAll()
        }
        tracker.finish()
    }

    private static func downloadSingleStream(
        url: URL,
        expectedSize: Int64?,
        userAgent: String,
        to destination: URL,
        onProgress: @escaping @MainActor (Double) -> Void
    ) async throws {
        let fd = open(destination.path, O_CREAT | O_TRUNC | O_RDWR, 0o644)
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { close(fd) }

        let session = ChunkedSession()
        defer { session.invalidate() }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")

        var tracker = ProgressTracker(totalBytes: expectedSize ?? -1, callback: onProgress)
        var offset: Int64 = 0

        _ = try await session.stream(
            request: request,
            expectedStatusCodes: Set(200..<300),
            onResponse: { http in
                if http.expectedContentLength > 0 {
                    tracker = ProgressTracker(totalBytes: http.expectedContentLength, callback: onProgress)
                }
            },
            onChunk: { chunk in
                try pwriteAll(fd: fd, data: chunk, at: offset)
                offset += Int64(chunk.count)
                tracker.add(Int64(chunk.count))
            }
        )
        if let expectedSize, expectedSize > 0, offset != expectedSize {
            throw AppUpdateError.httpStatus(502)
        }
        tracker.finish()
    }

    private static func pwriteAll(fd: Int32, data: Data, at offset: Int64) throws {
        try data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var written = 0
            while written < rawBuffer.count {
                let result = pwrite(fd, base.advanced(by: written), rawBuffer.count - written, off_t(offset + Int64(written)))
                if result > 0 {
                    written += result
                } else if result < 0 && errno == EINTR {
                    continue
                } else {
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
            }
        }
    }
}

import Foundation

@main
struct AppUpdaterChecks {
    static func main() throws {
        var passed = 0
        func check(_ name: String, _ body: () throws -> Void) throws {
            try body()
            print("PASS \(name)")
            passed += 1
        }

        try check("version_comparison") {
            let v011 = try require(AppVersion("0.1.1"))
            let v012 = try require(AppVersion("v0.1.2"))
            let v0120 = try require(AppVersion("0.1.2.0"))
            let v100Beta = try require(AppVersion("v1.0.0-beta.1"))
            let v100 = try require(AppVersion("1.0.0"))
            try expect(v011 < v012, "0.1.1 < v0.1.2")
            try expect(v012 == v0120, "v0.1.2 == 0.1.2.0")
            try expect(v012 < v100Beta, "0.1.2 < 1.0.0-beta.1")
            try expect(v100Beta < v100, "1.0.0-beta.1 < 1.0.0")
            try expect(AppVersion("not-a-version") == nil, "invalid version returns nil")
        }

        try check("release_asset_and_checksum_selection") {
            let json = """
            {
              "tag_name": "v0.2.0",
              "name": "NookBox 0.2.0",
              "body": "Bug fixes and improvements",
              "html_url": "https://github.com/youcanyoudonocannobb/NookBox/releases/tag/v0.2.0",
              "draft": false,
              "prerelease": false,
              "published_at": "2026-12-12T08:00:00Z",
              "assets": [
                {
                  "name": "NookBox-0.2.0-arm64.dmg",
                  "browser_download_url": "https://example.com/NookBox-0.2.0-arm64.dmg",
                  "size": 10000
                },
                {
                  "name": "NookBox-0.2.0-arm64.zip",
                  "browser_download_url": "https://github.com/youcanyoudonocannobb/NookBox/releases/download/v0.2.0/NookBox-0.2.0-arm64.zip",
                  "size": 9000,
                  "digest": "sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
                },
                {
                  "name": "NookBox-0.2.0-arm64.sha256",
                  "browser_download_url": "https://example.com/NookBox-0.2.0-arm64.sha256",
                  "size": 160
                }
              ]
            }
            """
            let payload = try JSONDecoder().decode(GitHubReleasePayload.self, from: Data(json.utf8))
            let update = try require(AppUpdateLogic.evaluate(payload: payload, currentVersion: "0.1.1", arch: "arm64"))
            try expect(update.version == "0.2.0", "normalized version")
            try expect(update.downloadAsset?.name == "NookBox-0.2.0-arm64.zip", "prefers zip asset")
            try expect(update.checksumAsset?.name == "NookBox-0.2.0-arm64.sha256", "matches sha256 asset")

            let upToDate = try AppUpdateLogic.evaluate(payload: payload, currentVersion: "0.2.0", arch: "arm64")
            try expect(upToDate == nil, "same version returns nil")
            let newerLocal = try AppUpdateLogic.evaluate(payload: payload, currentVersion: "0.3.0", arch: "arm64")
            try expect(newerLocal == nil, "newer local returns nil")
        }

        try check("sha256_parsing_and_hashing") {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("nookbox-sha-\(UUID().uuidString).bin")
            defer { try? FileManager.default.removeItem(at: tmp) }
            try Data("nookbox-update-payload".utf8).write(to: tmp)
            let digest = try AppUpdateLogic.sha256Hex(of: tmp)
            let manifest = """
            aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa  NookBox-0.2.0-arm64.dmg
            \(digest)  NookBox-0.2.0-arm64.zip
            """
            let parsed = AppUpdateLogic.expectedSHA256(forFileNamed: "NookBox-0.2.0-arm64.zip", in: manifest)
            try expect(parsed == digest, "matched exact file checksum")
            try expect(AppUpdateLogic.expectedSHA256(forFileNamed: "missing.zip", in: manifest) == nil, "unknown file returns nil")
        }

        try check("relauncher_update_arguments_and_atomic_swap") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("nookbox-swap-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: root) }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

            let target = root.appendingPathComponent("NookBox.app", isDirectory: true)
            let staged = root.appendingPathComponent("staged/NookBox.app", isDirectory: true)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: staged, withIntermediateDirectories: true)
            try Data("old".utf8).write(to: target.appendingPathComponent("marker.txt"))
            try Data("new".utf8).write(to: staged.appendingPathComponent("marker.txt"))

            let args = ["NookBoxUpdater"] + AppRelauncher.updateArguments(
                parentPID: 4242,
                targetBundleURL: target,
                stagedBundleURL: staged,
                stagingRootURL: root
            )
            let parsed = try require(AppRelauncher.updateTarget(from: args))
            try expect(parsed.pid == 4242, "pid roundtrip")
            try expect(parsed.targetBundleURL == target.standardizedFileURL, "target roundtrip")

            try AppRelauncher.replaceBundle(at: target, with: staged)
            let content = try String(contentsOf: target.appendingPathComponent("marker.txt"), encoding: .utf8)
            try expect(content == "new", "bundle replaced atomically")
            let leftovers = try FileManager.default.contentsOfDirectory(atPath: root.path)
                .filter { $0.contains("update-backup") }
            try expect(leftovers.isEmpty, "backup cleaned up")
        }

        try check("digest_mirrors_content_range_and_byte_segmentation") {
            let validDigest = "sha256:0123456789ABCDEF0123456789abcdef0123456789abcdef0123456789abcdef"
            try expect(
                AppUpdateLogic.expectedSHA256(fromDigest: validDigest) == "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef",
                "parses sha256: API digest"
            )
            try expect(AppUpdateLogic.expectedSHA256(fromDigest: "md5:1234") == nil, "rejects non-sha256 digest")

            let ghURL = URL(string: "https://github.com/youcanyoudonocannobb/NookBox/releases/download/v0.1.6/NookBox-0.1.6-arm64.zip")!
            let withMirrors = AppUpdateLogic.candidateDownloadURLs(for: ghURL, allowMirrors: true)
            try expect(withMirrors.first == ghURL && withMirrors.count > 1, "builds direct + mirror candidates for GitHub releases")
            let directOnly = AppUpdateLogic.candidateDownloadURLs(for: ghURL, allowMirrors: false)
            try expect(directOnly == [ghURL], "disables mirrors when no SHA-256 digest is available")
            let nonGH = URL(string: "https://example.com/NookBox.zip")!
            try expect(AppUpdateLogic.candidateDownloadURLs(for: nonGH, allowMirrors: true) == [nonGH], "never wraps non-GitHub URLs")

            try expect(AppUpdateLogic.parseContentRangeTotal("bytes 0-65535/5313573") == 5313573, "parses Content-Range total")
            try expect(AppUpdateLogic.parseContentRangeTotal("bytes 0-65535/*") == nil, "ignores unknown wildcard total")

            let ranges = AppUpdateLogic.byteRanges(totalSize: 5_313_573, initialOffset: 65_536, segmentCount: 4)
            try expect(ranges.count == 4, "splits 5.3 MB into 4 segments")
            try expect(ranges.first?.lowerBound == 65_536 && ranges.last?.upperBound == 5_313_572, "exact start and end bounds")
            for idx in 1..<ranges.count {
                try expect(ranges[idx].lowerBound == ranges[idx - 1].upperBound + 1, "contiguous non-overlapping segments")
            }
            let covered = ranges.reduce(Int64(0)) { $0 + ($1.upperBound - $1.lowerBound + 1) }
            try expect(covered == 5_313_573 - 65_536, "covers exact remaining byte count")

            let small = AppUpdateLogic.byteRanges(totalSize: 100_000, initialOffset: 65_536, segmentCount: 4)
            try expect(small.count == 1 && small[0] == 65_536...99_999, "small remainder uses single segment")
            try expect(AppUpdateLogic.byteRanges(totalSize: 65_536, initialOffset: 65_536, segmentCount: 4).isEmpty, "zero remainder returns empty")
        }

        print("\(passed)/\(passed) updater checks passed")
    }

    private struct CheckError: Error, CustomStringConvertible {
        let description: String
    }

    private static func expect(_ condition: Bool, _ message: String) throws {
        if !condition { throw CheckError(description: "FAILED: \(message)") }
    }

    private static func require<T>(_ value: T?) throws -> T {
        guard let value else { throw CheckError(description: "Unexpected nil") }
        return value
    }
}

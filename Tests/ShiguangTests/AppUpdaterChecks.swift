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
              "html_url": "https://github.com/youcanyoudonocannobb/shiguang-screenshot/releases/tag/v0.2.0",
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
                  "browser_download_url": "https://example.com/NookBox-0.2.0-arm64.zip",
                  "size": 9000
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

import Foundation

/// Current app identity and one-time migration from the legacy bundle name.
/// Legacy constants are only read while migrating existing installs; all new
/// files, preferences and identifiers use the NookBox values.
enum AppIdentity {
    static let name = "NookBox"
    static let bundleIdentifier = "dev.nookbox.screenshot"
    static let legacyBundleIdentifier = "dev.shiguang.screenshot"

    static let mediaFilePrefix = "\(name)-"
    static let legacyMediaFilePrefix = "Shiguang-"
    static let aiKeyEncryptionSeed = "\(bundleIdentifier).ai-key.v1"
    static let legacyAIKeyEncryptionSeed = "\(legacyBundleIdentifier).ai-key.v1"
    static let configurationFormatIdentifier = "\(bundleIdentifier).configuration"
    static let legacyConfigurationFormatIdentifier = "\(legacyBundleIdentifier).configuration"

    static var applicationSupportURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    static var supportDirectoryURL: URL {
        applicationSupportURL.appendingPathComponent(name, isDirectory: true)
    }

    private static var legacySupportDirectoryURL: URL {
        applicationSupportURL.appendingPathComponent("Shiguang", isDirectory: true)
    }

    /// Must run before any store or preferences are created.
    static func migrateLegacyDataIfNeeded() {
        migrateSupportDirectory()
        migratePreferences()
    }

    private static func migrateSupportDirectory() {
        let manager = FileManager.default
        let legacy = legacySupportDirectoryURL
        let current = supportDirectoryURL
        guard manager.fileExists(atPath: legacy.path),
              !manager.fileExists(atPath: current.path) else { return }
        try? manager.moveItem(at: legacy, to: current)
    }

    private static func migratePreferences() {
        let defaults = UserDefaults.standard
        let marker = "identity.migratedFromLegacyBundle.v1"
        guard !defaults.bool(forKey: marker) else { return }
        defaults.set(true, forKey: marker)
        for (key, value) in legacyPreferences() {
            guard !key.hasPrefix("NS"), !key.hasPrefix("Apple"),
                  defaults.object(forKey: key) == nil else { continue }
            defaults.set(value, forKey: key)
        }
    }

    private static func legacyPreferences() -> [String: Any] {
        if let legacy = UserDefaults(suiteName: legacyBundleIdentifier),
           let domain = legacy.persistentDomain(forName: legacyBundleIdentifier),
           !domain.isEmpty {
            return domain
        }
        let url = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Preferences/\(legacyBundleIdentifier).plist")
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
              let dictionary = plist as? [String: Any] else { return [:] }
        return dictionary
    }
}

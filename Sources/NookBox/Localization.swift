import Foundation

enum AppLanguage: String, CaseIterable, Codable, Identifiable {
    case system
    case simplifiedChinese = "zh-Hans"
    case english = "en"
    case japanese = "ja"
    case korean = "ko"

    var id: String { rawValue }

    var nativeTitle: String {
        switch self {
        case .system: return L("跟随系统")
        case .simplifiedChinese: return "简体中文"
        case .english: return "English"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    static var systemResolved: AppLanguage {
        let preferred = Locale.preferredLanguages.first?.lowercased() ?? ""
        if preferred.hasPrefix("zh") { return .simplifiedChinese }
        if preferred.hasPrefix("ja") { return .japanese }
        if preferred.hasPrefix("ko") { return .korean }
        return .english
    }

    var resolved: AppLanguage {
        self == .system ? Self.systemResolved : self
    }

    var locale: Locale { Locale(identifier: resolved.rawValue) }

    static var stored: AppLanguage {
        AppLanguage(
            rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? ""
        ) ?? .system
    }
}

enum AppLocalization {
    private static let lock = NSLock()
    private static var cachedLanguageRaw: String?
    private static var cachedBundles: [String: Bundle] = [:]

    static func invalidateCache() {
        lock.withLock {
            cachedLanguageRaw = nil
            cachedBundles.removeAll(keepingCapacity: true)
        }
    }

    static func text(_ key: String, language: AppLanguage? = nil, bundle: Bundle = .main) -> String {
        let resolved: AppLanguage
        if let language {
            resolved = language.resolved
        } else {
            let storedRaw = UserDefaults.standard.string(forKey: "appLanguage") ?? ""
            let lang = AppLanguage(rawValue: storedRaw) ?? .system
            resolved = lang.resolved
        }
        guard resolved != .simplifiedChinese else { return key }
        let cacheKey = "\(bundle.bundlePath)::\(resolved.rawValue)"
        let localizedBundle: Bundle? = lock.withLock {
            if let existing = cachedBundles[cacheKey] {
                return existing
            }
            guard let path = bundle.path(forResource: resolved.rawValue, ofType: "lproj"),
                  let loaded = Bundle(path: path) else {
                return nil
            }
            cachedBundles[cacheKey] = loaded
            return loaded
        }
        guard let localizedBundle else { return key }
        return localizedBundle.localizedString(forKey: key, value: key, table: "Localizable")
    }
}

func L(_ key: String) -> String {
    AppLocalization.text(key)
}

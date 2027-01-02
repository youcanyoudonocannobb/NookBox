import AppKit
import Combine
import NaturalLanguage
import ServiceManagement
import Translation
import UniformTypeIdentifiers

struct TranslationJob: Identifiable {
    let id = UUID()
    let documentID: UUID?
    let text: String
    let source: String
    let target: String
    let provider: TranslationProvider
}

struct OCRTimingPolicy {
    var initialTimeout: Duration = .seconds(120)
    var subsequentTimeout: Duration = .seconds(45)
    var preparationNoticeDelay: Duration = .seconds(3)
}

/// User-saved website shortcut accessible directly from the Launcher.
struct QuickURLBookmark: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var title: String
    var keyword: String
    var urlString: String

    init(id: UUID = UUID(), title: String, keyword: String = "", urlString: String) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        self.urlString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var normalizedKeyword: String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var url: URL? {
        LauncherURLHelper.parse(urlString)
    }
}

/// Pure URL / domain recognition helper for Launcher quick web access.
enum LauncherURLHelper {
    private static let fileExtensions: Set<String> = [
        "txt", "md", "rtf", "pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv",
        "png", "jpg", "jpeg", "gif", "webp", "svg", "heic", "bmp", "ico", "tiff",
        "mp4", "mov", "mkv", "avi", "mp3", "wav", "m4a", "flac",
        "zip", "tar", "gz", "bz2", "xz", "7z", "rar", "dmg", "pkg", "app", "iso",
        "swift", "py", "js", "ts", "tsx", "jsx", "java", "go", "rs", "c", "cpp", "h",
        "hpp", "m", "mm", "rb", "php", "sh", "zsh", "sql", "json", "xml", "yaml", "yml",
        "toml", "ini", "plist", "html", "htm", "css", "scss", "less", "log", "env",
        "lock", "xcodeproj", "xcworkspace", "pbxproj", "strings", "entitlements"
    ]

    static func parse(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: { $0.isWhitespace }),
              !trimmed.hasPrefix("/"),
              !trimmed.hasPrefix("~"),
              !trimmed.hasPrefix(".") else {
            return nil
        }

        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            guard let components = URLComponents(string: trimmed),
                  let host = components.host,
                  !host.isEmpty,
                  let url = components.url else {
                return nil
            }
            return url
        }

        // Localhost or IPv4 address (optionally with :port and /path)
        if lower == "localhost"
            || lower.hasPrefix("localhost:")
            || lower.hasPrefix("localhost/")
            || trimmed.range(of: #"^\d{1,3}(?:\.\d{1,3}){3}(?::\d{1,5})?(?:[/?#].*)?$"#, options: .regularExpression) != nil {
            let candidate = "http://" + trimmed
            guard let components = URLComponents(string: candidate),
                  let host = components.host,
                  !host.isEmpty else {
                return nil
            }
            return components.url
        }

        // Domain name such as github.com, docs.swift.org/swift-book, www.baidu.com?q=test
        guard trimmed.range(
            of: #"^(?:[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,24}(?::\d{1,5})?(?:[/?#].*)?$"#,
            options: .regularExpression
        ) != nil else {
            return nil
        }

        // Avoid treating plain filenames like "notes.txt" or "AppModel.swift" as websites.
        let hostAndPort = trimmed.split(whereSeparator: { $0 == "/" || $0 == "?" || $0 == "#" }).first.map(String.init) ?? trimmed
        let host = hostAndPort.split(separator: ":").first.map(String.init) ?? hostAndPort
        let tld = host.split(separator: ".").last.map { String($0).lowercased() } ?? ""
        if !trimmed.contains("/") && !trimmed.contains("?") && !trimmed.contains("#") && !hostAndPort.contains(":") {
            if fileExtensions.contains(tld) {
                return nil
            }
        }

        guard let components = URLComponents(string: "https://" + trimmed),
              let parsedHost = components.host,
              !parsedHost.isEmpty else {
            return nil
        }
        return components.url
    }

    static func displayHost(for url: URL) -> String {
        guard let host = url.host else { return url.absoluteString }
        if let port = url.port {
            return "\(host):\(port)"
        }
        return host
    }

    static func normalizeURLString(_ raw: String) -> String? {
        parse(raw)?.absoluteString
    }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var records: [CaptureRecord] = []
    @Published var selectedID: UUID?
    @Published var image: NSImage? {
        // Any other image (a new capture, a history item, an adjusted
        // selection) drops the in-place translation of the previous one.
        didSet {
            if let result = imageTranslation, image !== result.original, image !== result.translated {
                imageTranslation = nil
            }
        }
    }
    @Published var sourceText = ""
    @Published var translatedText = ""
    @Published var sourceLanguage = "auto"
    @Published var targetLanguage = "zh-Hans"
    @Published var translationProvider: TranslationProvider {
        didSet { preferences.set(translationProvider.rawValue, forKey: "translationProvider") }
    }
    @Published private(set) var localAISource: LocalAISource? {
        didSet { preferences.set(localAISource?.rawValue ?? "manual", forKey: Self.aiSourceKey) }
    }
    private static let aiSourceKey = "aiConfigurationSource"
    @Published var aiAPI: AITranslationAPI = AITranslationAPI(
        rawValue: UserDefaults.standard.string(forKey: "aiAPI") ?? ""
    ) ?? .openAIChat {
        didSet {
            UserDefaults.standard.set(aiAPI.rawValue, forKey: "aiAPI")
            if aiAPI != oldValue && !isApplyingDetectedAIAPI { useManualAIConfiguration() }
            if !isApplyingDetectedAIAPI { resetAIModelDiscovery() }
        }
    }
    @Published var variableNamingStyle: VariableNamingStyle = VariableNamingStyle(
        rawValue: UserDefaults.standard.string(forKey: "variableNamingStyle") ?? ""
    ) ?? .lowerCamel {
        didSet { UserDefaults.standard.set(variableNamingStyle.rawValue, forKey: "variableNamingStyle") }
    }
    /// User-defined quick actions (uTools-style 指令): a keyword plus a template
    /// rendered with fresh random values every time.
    @Published var customQuickActions: [CustomQuickAction] {
        didSet { Self.saveCustomQuickActions(customQuickActions, preferences) }
    }
    /// User-defined variables available to every template.
    @Published var customQuickActionVariables: [CustomQuickActionVariable] {
        didSet { Self.saveCustomQuickActionVariables(customQuickActionVariables, preferences) }
    }
    static let customQuickActionsKey = "quickActions.custom.v1"
    static let customQuickActionVariablesKey = "quickActions.variables.v1"
    static let quickURLBookmarksKey = "quickURLBookmarks.v1"
    @Published var quickURLBookmarks: [QuickURLBookmark] = [] {
        didSet { saveQuickURLBookmarks() }
    }

    func matchingQuickURLBookmarks(_ query: String) -> [QuickURLBookmark] {
        let lower = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return quickURLBookmarks }
        let scored = quickURLBookmarks.compactMap { item -> (QuickURLBookmark, Int)? in
            if !item.normalizedKeyword.isEmpty && item.normalizedKeyword == lower {
                return (item, 0)
            }
            if item.title.lowercased() == lower {
                return (item, 1)
            }
            if !item.normalizedKeyword.isEmpty && item.normalizedKeyword.hasPrefix(lower) {
                return (item, 2)
            }
            if item.title.lowercased().contains(lower) || item.urlString.lowercased().contains(lower) {
                return (item, 3)
            }
            return nil
        }
        return scored.sorted { $0.1 < $1.1 }.map(\.0)
    }

    @discardableResult
    func addQuickURLBookmark(title: String, keyword: String, urlString: String) -> Bool {
        guard let normalized = LauncherURLHelper.normalizeURLString(urlString),
              let url = URL(string: normalized) else {
            return false
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTitle = cleanTitle.isEmpty ? LauncherURLHelper.displayHost(for: url) : cleanTitle
        let cleanKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if let existingIndex = quickURLBookmarks.firstIndex(where: { $0.urlString.lowercased() == normalized.lowercased() }) {
            quickURLBookmarks[existingIndex].title = resolvedTitle
            quickURLBookmarks[existingIndex].keyword = cleanKeyword
            return true
        }
        quickURLBookmarks.append(QuickURLBookmark(title: resolvedTitle, keyword: cleanKeyword, urlString: normalized))
        return true
    }

    func removeQuickURLBookmark(id: UUID) {
        quickURLBookmarks.removeAll { $0.id == id }
    }

    private func saveQuickURLBookmarks() {
        guard !isApplyingConfiguration,
              let data = try? JSONEncoder().encode(quickURLBookmarks) else { return }
        preferences.set(data, forKey: Self.quickURLBookmarksKey)
    }

    private static func loadQuickURLBookmarks(_ preferences: UserDefaults) -> [QuickURLBookmark] {
        guard let data = preferences.data(forKey: quickURLBookmarksKey),
              let decoded = try? JSONDecoder().decode([QuickURLBookmark].self, from: data) else {
            return []
        }
        return decoded
    }

    private static func loadCustomQuickActions(_ preferences: UserDefaults) -> [CustomQuickAction] {
        guard let data = preferences.data(forKey: customQuickActionsKey),
              let decoded = try? JSONDecoder().decode([CustomQuickAction].self, from: data) else {
            return []
        }
        return decoded.filter(\.isValid)
    }

    private static func loadCustomQuickActionVariables(_ preferences: UserDefaults) -> [CustomQuickActionVariable] {
        guard let data = preferences.data(forKey: customQuickActionVariablesKey),
              let decoded = try? JSONDecoder().decode([CustomQuickActionVariable].self, from: data) else {
            return []
        }
        return decoded.filter(\.isValid)
    }

    private static func saveCustomQuickActions(_ actions: [CustomQuickAction], _ preferences: UserDefaults) {
        guard let data = try? JSONEncoder().encode(actions) else { return }
        preferences.set(data, forKey: customQuickActionsKey)
    }

    private static func saveCustomQuickActionVariables(_ variables: [CustomQuickActionVariable],
                                                       _ preferences: UserDefaults) {
        guard let data = try? JSONEncoder().encode(variables) else { return }
        preferences.set(data, forKey: customQuickActionVariablesKey)
    }

    func addCustomQuickActionVariable(_ variable: CustomQuickActionVariable) {
        guard variable.isValid,
              !customQuickActionVariables.contains(where: { $0.normalizedName == variable.normalizedName }) else { return }
        customQuickActionVariables.append(variable)
    }

    func updateCustomQuickActionVariable(_ variable: CustomQuickActionVariable) {
        guard variable.isValid else { return }
        guard let index = customQuickActionVariables.firstIndex(where: { $0.id == variable.id }) else {
            addCustomQuickActionVariable(variable)
            return
        }
        customQuickActionVariables[index] = variable
    }

    func removeCustomQuickActionVariable(id: UUID) {
        customQuickActionVariables.removeAll { $0.id == id }
    }

    /// Renders a template with the user's own variables layered over the built-ins.
    func renderQuickActionTemplate(_ template: String) -> String {
        QuickActionTemplate.render(template, variables: customQuickActionVariables)
    }

    func unknownQuickActionVariables(in template: String) -> [String] {
        QuickActionTemplate.unknownVariables(in: template, variables: customQuickActionVariables)
    }

    func addCustomQuickAction(_ action: CustomQuickAction) {
        guard action.isValid else { return }
        customQuickActions.append(action)
    }

    func updateCustomQuickAction(_ action: CustomQuickAction) {
        guard action.isValid else { return }
        guard let index = customQuickActions.firstIndex(where: { $0.id == action.id }) else {
            addCustomQuickAction(action)
            return
        }
        customQuickActions[index] = action
    }

    func removeCustomQuickAction(id: UUID) {
        customQuickActions.removeAll { $0.id == id }
    }

    /// The custom action a launcher keyword resolves to, if any.
    func customQuickAction(matching keyword: String) -> CustomQuickAction? {
        let value = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        return customQuickActions.first { $0.normalizedKeyword == value }
    }
    @Published var appLanguage: AppLanguage {
        didSet {
            preferences.set(appLanguage.rawValue, forKey: "appLanguage")
            if !isApplyingConfiguration { languageChanged?() }
        }
    }
    @Published var appearanceMode: AppAppearanceMode {
        didSet {
            preferences.set(appearanceMode.rawValue, forKey: "appearanceMode")
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: "appearanceMode")
            if !isApplyingConfiguration { appearanceChanged?() }
        }
    }
    @Published var accentColor: AppAccentColor {
        didSet {
            preferences.set(accentColor.rawValue, forKey: "appAccentColor")
            UserDefaults.standard.set(accentColor.rawValue, forKey: "appAccentColor")
            if !isApplyingConfiguration { appearanceChanged?() }
        }
    }
    @Published var customAccentHex: String {
        didSet {
            guard let normalized = AppAccentColor.normalizedHex(customAccentHex) else { return }
            if customAccentHex != normalized {
                customAccentHex = normalized
                return
            }
            preferences.set(normalized, forKey: AppAccentColor.customHexKey)
            UserDefaults.standard.set(normalized, forKey: AppAccentColor.customHexKey)
            if accentColor != .custom && !isApplyingConfiguration {
                accentColor = .custom
                return
            }
            if !isApplyingConfiguration { appearanceChanged?() }
        }
    }
    @Published var selectionTranslationPinned: Bool {
        didSet {
            preferences.set(selectionTranslationPinned, forKey: "panel.selectionTranslation.pinned")
            if !isApplyingConfiguration { panelPinChanged?() }
        }
    }
    @Published var showsMenuBarIcon: Bool {
        didSet {
            preferences.set(showsMenuBarIcon, forKey: "showsMenuBarIcon")
            if !isApplyingConfiguration { statusItemPreferencesChanged?() }
        }
    }
    @Published var openMainWindowOnLaunch: Bool {
        didSet {
            preferences.set(openMainWindowOnLaunch, forKey: "openMainWindowOnLaunch")
        }
    }
    static let autoResetHighMemoryOnIdleKey = "memory.autoResetHighMemoryOnIdle.v1"
    @Published var autoResetHighMemoryOnIdle: Bool {
        didSet {
            preferences.set(autoResetHighMemoryOnIdle, forKey: Self.autoResetHighMemoryOnIdleKey)
            if !isApplyingConfiguration { idleMemoryPreferencesChanged?() }
        }
    }
    static let showMenuBarSystemStatsKey = "menuBar.showSystemStats.v1"
    static let menuBarStatsFormatKey = "menuBar.statsFormat.v1"
    static let autoReleaseMemoryEnabledKey = "systemStatus.autoReleaseMemory.v1"
    static let autoReleaseMemoryThresholdKey = "systemStatus.autoReleaseThreshold.v1"
    @Published var showMenuBarSystemStats: Bool {
        didSet {
            preferences.set(showMenuBarSystemStats, forKey: Self.showMenuBarSystemStatsKey)
            if showMenuBarSystemStats && menuBarStatsFormat == .off && !isApplyingConfiguration {
                menuBarStatsFormat = .cpuAndTemp
                return
            }
            if !showMenuBarSystemStats && menuBarStatsFormat != .off && !isApplyingConfiguration {
                menuBarStatsFormat = .off
                return
            }
            if !isApplyingConfiguration { statusItemPreferencesChanged?() }
        }
    }
    @Published var menuBarStatsFormat: MenuBarStatsFormat {
        didSet {
            preferences.set(menuBarStatsFormat.rawValue, forKey: Self.menuBarStatsFormatKey)
            let shouldShow = menuBarStatsFormat != .off
            if showMenuBarSystemStats != shouldShow {
                showMenuBarSystemStats = shouldShow
            } else if !isApplyingConfiguration {
                statusItemPreferencesChanged?()
            }
        }
    }
    @Published var autoReleaseMemoryEnabled: Bool {
        didSet {
            preferences.set(autoReleaseMemoryEnabled, forKey: Self.autoReleaseMemoryEnabledKey)
            if !isApplyingConfiguration { statusItemPreferencesChanged?() }
        }
    }
    @Published var autoReleaseMemoryThreshold: Int {
        didSet {
            let clamped = min(95, max(60, autoReleaseMemoryThreshold))
            if autoReleaseMemoryThreshold != clamped {
                autoReleaseMemoryThreshold = clamped
                return
            }
            preferences.set(autoReleaseMemoryThreshold, forKey: Self.autoReleaseMemoryThresholdKey)
            if !isApplyingConfiguration { statusItemPreferencesChanged?() }
        }
    }
    static let menuBarCollapseEnabledKey = "menuBarCollapse.enabled.v1"
    static let menuBarAutoCollapseKey = "menuBarCollapse.autoCollapse.v1"
    static let menuBarAutoCollapseSecondsKey = "menuBarCollapse.autoCollapseSeconds.v1"
    static let menuBarCollapseIsCollapsedKey = "menuBarCollapse.isCollapsed.v1"
    @Published var menuBarCollapseEnabled: Bool {
        didSet {
            preferences.set(menuBarCollapseEnabled, forKey: Self.menuBarCollapseEnabledKey)
            if !menuBarCollapseEnabled {
                menuBarCollapseIsCollapsed = false
            }
            if !isApplyingConfiguration { menuBarCollapsePreferencesChanged?() }
        }
    }
    @Published var menuBarAutoCollapse: Bool {
        didSet {
            preferences.set(menuBarAutoCollapse, forKey: Self.menuBarAutoCollapseKey)
            if !isApplyingConfiguration { menuBarCollapsePreferencesChanged?() }
        }
    }
    @Published var menuBarAutoCollapseSeconds: Int {
        didSet {
            let clamped = MenuBarCollapseState.clampedAutoCollapseSeconds(menuBarAutoCollapseSeconds)
            if menuBarAutoCollapseSeconds != clamped {
                menuBarAutoCollapseSeconds = clamped
                return
            }
            preferences.set(menuBarAutoCollapseSeconds, forKey: Self.menuBarAutoCollapseSecondsKey)
            if !isApplyingConfiguration { menuBarCollapsePreferencesChanged?() }
        }
    }
    @Published var menuBarCollapseIsCollapsed: Bool {
        didSet {
            preferences.set(menuBarCollapseIsCollapsed, forKey: Self.menuBarCollapseIsCollapsedKey)
        }
    }
    /// Runtime-only: true when the divider and chevron are not adjacent to the
    /// NookBox icon (macOS ≤ 26 separator engine).
    @Published var menuBarCollapseNeedsRearrangement = false
    /// Runtime-only: actionable blocker reported by either collapse engine.
    @Published var menuBarCollapseIssue: MenuBarCollapseIssue = .none
    /// Runtime-only: true when the macOS 27+ native allow-list engine renders
    /// the collapse chevron inside NookBox's main status item.
    @Published var menuBarCollapseUsesInlineChevron = false

    func requestMenuBarCollapseAccessibility() {
        _ = SelectedTextReader.requestAccess()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    static let dockPreviewEnabledKey = "dockPreview.enabled.v1"
    static let dockPreviewHoverDelayKey = "dockPreview.hoverDelay.v1"
    static let dockPreviewThumbnailSizeKey = "dockPreview.thumbnailSize.v1"
    static let dockPreviewShowMinimizedKey = "dockPreview.showMinimized.v1"
    static let dockPreviewShowControlsKey = "dockPreview.showControls.v1"

    @Published var dockPreviewEnabled: Bool {
        didSet {
            preferences.set(dockPreviewEnabled, forKey: Self.dockPreviewEnabledKey)
            if !isApplyingConfiguration { dockPreviewPreferencesChanged?() }
        }
    }
    @Published var dockPreviewHoverDelay: Double {
        didSet {
            let clamped = DockPreviewState.clampedHoverDelay(dockPreviewHoverDelay)
            if dockPreviewHoverDelay != clamped {
                dockPreviewHoverDelay = clamped
                return
            }
            preferences.set(dockPreviewHoverDelay, forKey: Self.dockPreviewHoverDelayKey)
            if !isApplyingConfiguration { dockPreviewPreferencesChanged?() }
        }
    }
    @Published var dockPreviewThumbnailSize: DockPreviewSize {
        didSet {
            preferences.set(dockPreviewThumbnailSize.rawValue, forKey: Self.dockPreviewThumbnailSizeKey)
            if !isApplyingConfiguration { dockPreviewPreferencesChanged?() }
        }
    }
    @Published var dockPreviewShowMinimized: Bool {
        didSet {
            preferences.set(dockPreviewShowMinimized, forKey: Self.dockPreviewShowMinimizedKey)
            if !isApplyingConfiguration { dockPreviewPreferencesChanged?() }
        }
    }
    @Published var dockPreviewShowControls: Bool {
        didSet {
            preferences.set(dockPreviewShowControls, forKey: Self.dockPreviewShowControlsKey)
            if !isApplyingConfiguration { dockPreviewPreferencesChanged?() }
        }
    }

    func openScreenRecordingSettingsForDockPreview() {
        var permission = ScreenCapturePermission()
        _ = permission.authorize()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    static let desktopOrganizerEnabledKey = "desktopOrganizer.enabled.v1"
    static let desktopOrganizerShowOrbKey = "desktopOrganizer.showOrb.v1"
    static let desktopOrganizerOrbOpacityKey = "desktopOrganizer.orbOpacity.v1"

    @Published var desktopOrganizerEnabled: Bool {
        didSet {
            preferences.set(desktopOrganizerEnabled, forKey: Self.desktopOrganizerEnabledKey)
            if !isApplyingConfiguration { desktopOrganizerPreferencesChanged?() }
        }
    }
    @Published var desktopOrganizerShowOrb: Bool {
        didSet {
            preferences.set(desktopOrganizerShowOrb, forKey: Self.desktopOrganizerShowOrbKey)
            if !isApplyingConfiguration { desktopOrganizerPreferencesChanged?() }
        }
    }
    @Published var desktopOrganizerOrbOpacity: Double {
        didSet {
            let clamped = DesktopOrganizerState.clampedOrbOpacity(desktopOrganizerOrbOpacity)
            if desktopOrganizerOrbOpacity != clamped {
                desktopOrganizerOrbOpacity = clamped
                return
            }
            preferences.set(desktopOrganizerOrbOpacity, forKey: Self.desktopOrganizerOrbOpacityKey)
            if !isApplyingConfiguration { desktopOrganizerPreferencesChanged?() }
        }
    }
    @Published var desktopIconsHidden = false
    @Published var desktopOrganizerCanUndo = false

    func openApplicationsFolderForMenuBarCollapse() {
        NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications"))
    }
    @Published var autoCheckForUpdates: Bool {
        didSet {
            preferences.set(autoCheckForUpdates, forKey: "updates.autoCheckOnLaunch.v1")
            if !isApplyingConfiguration { autoCheckForUpdatesChanged?(autoCheckForUpdates) }
        }
    }
    // Keep the original preference key so existing color and custom choices still load.
    private static let menuBarIconStyleKey = "menuBarDogStyle"
    @Published var menuBarIconStyle: MenuBarIconStyle {
        didSet {
            preferences.set(menuBarIconStyle.rawValue, forKey: Self.menuBarIconStyleKey)
            if !isApplyingConfiguration { statusItemPreferencesChanged?() }
        }
    }
    @Published var customMenuBarIconData: Data? {
        didSet {
            if let customMenuBarIconData {
                preferences.set(customMenuBarIconData, forKey: "customMenuBarIconData")
            } else {
                preferences.removeObject(forKey: "customMenuBarIconData")
            }
            if !isApplyingConfiguration { statusItemPreferencesChanged?() }
        }
    }
    @Published private(set) var launchAtLoginEnabled = false
    @Published private(set) var launchAtLoginRequiresApproval = false
    @Published private(set) var launchAtLoginMessage: String?
    @Published var aiBaseURL: String = UserDefaults.standard.string(forKey: "aiBaseURL")
        ?? AITranslationAPI(rawValue: UserDefaults.standard.string(forKey: "aiAPI") ?? "")?.defaultBaseURL
        ?? AITranslationConfiguration().baseURL {
        didSet {
            UserDefaults.standard.set(aiBaseURL, forKey: "aiBaseURL")
            if aiBaseURL != oldValue { useManualAIConfiguration() }
            resetAIModelDiscovery()
        }
    }
    @Published var aiModel: String = UserDefaults.standard.string(forKey: "aiModel")
        ?? AITranslationAPI(rawValue: UserDefaults.standard.string(forKey: "aiAPI") ?? "")?.defaultModel
        ?? AITranslationConfiguration().model {
        didSet { UserDefaults.standard.set(aiModel, forKey: "aiModel") }
    }
    @Published var aiModels: [AIModelOption] = []
    @Published var aiModelFetching = false
    @Published var aiModelFetchMessage: String?
    @Published var aiInstructions: String = UserDefaults.standard.string(forKey: "aiInstructions") ?? "" {
        didSet { UserDefaults.standard.set(aiInstructions, forKey: "aiInstructions") }
    }
    @Published var aiAPIKey: String = "" {
        didSet {
            guard !isSwitchingAIKey else { return }
            if aiAPIKey != oldValue { useManualAIConfiguration() }
            aiKeyLoadGeneration = UUID()
            scheduleAIKeySave()
            resetAIModelDiscovery()
        }
    }
    @Published var aiTesting = false
    @Published var aiTestMessage: String?
    @Published var googleTesting = false
    @Published var googleTestMessage: String?
    @Published var youdaoAppKey: String = UserDefaults.standard.string(forKey: "youdaoAppKey") ?? "" {
        didSet { UserDefaults.standard.set(youdaoAppKey, forKey: "youdaoAppKey") }
    }
    @Published var youdaoAppSecret: String = "" {
        didSet {
            guard !isSwitchingOnlineSecrets else { return }
            scheduleOnlineSecretSave(youdaoAppSecret, account: Self.youdaoSecretAccount)
        }
    }
    @Published var youdaoTesting = false
    @Published var youdaoTestMessage: String?
    @Published var baiduAppID: String = UserDefaults.standard.string(forKey: "baiduAppID") ?? "" {
        didSet { UserDefaults.standard.set(baiduAppID, forKey: "baiduAppID") }
    }
    @Published var baiduSecretKey: String = "" {
        didSet {
            guard !isSwitchingOnlineSecrets else { return }
            scheduleOnlineSecretSave(baiduSecretKey, account: Self.baiduSecretAccount)
        }
    }
    @Published var baiduTesting = false
    @Published var baiduTestMessage: String?
    @Published var tencentSecretID: String = UserDefaults.standard.string(forKey: "tencentSecretID") ?? "" {
        didSet { UserDefaults.standard.set(tencentSecretID, forKey: "tencentSecretID") }
    }
    @Published var tencentSecretKey: String = "" {
        didSet {
            guard !isSwitchingOnlineSecrets else { return }
            scheduleOnlineSecretSave(tencentSecretKey, account: Self.tencentSecretAccount)
        }
    }
    @Published var tencentRegion: String = UserDefaults.standard.string(forKey: "tencentRegion") ?? TencentTranslationCredentials.defaultRegion {
        didSet { UserDefaults.standard.set(tencentRegion, forKey: "tencentRegion") }
    }
    @Published var tencentTesting = false
    @Published var tencentTestMessage: String?
    @Published var marks: [Mark] = []
    @Published var tool: MarkTool = .pointer {
        didSet { if tool == .picker, oldValue != .picker { toolBeforePicker = oldValue } }
    }
    private var toolBeforePicker: MarkTool = .pointer
    @Published var markColor = "E45F3C"
    @Published var markLineWidthPoints = AnnotationSizeMetrics.defaultLineWidthPoints
    @Published var numberSizePoints = AnnotationSizeMetrics.defaultNumberSizePoints
    @Published var nextNumberValue = 1
    @Published var arrowDoubleHeaded = false
    @Published var textFontSize: Double = 20
    @Published var textPresentation: TextPresentation = .plain
    @Published var maskStyle: MaskStyle = .pixel
    @Published var maskSizePoints = AnnotationSizeMetrics.defaultMaskSizePoints
    @Published var spotlightStrength: SpotlightStrength = .light
    @Published var captureAspectRatio: CaptureAspectRatio = .free
    @Published var fillShapes: Bool {
        didSet { preferences.set(fillShapes, forKey: "fillShapes") }
    }
    @Published var zoomFactor: CGFloat = 1
    @Published var viewportResetID = UUID()
    @Published var recordingReady = false
    @Published var activity: String?
    @Published var notice = "随手一截，让灵感与理解同时发生。"
    @Published var errorMessage: String?
    @Published var translationJob: TranslationJob?
    @Published var showsSettings = false
    @Published var showsPermissionHelp = false
    @Published var screenPermission = ScreenCapturePermission()
    @Published var search = ""
    @Published var activeEditor: String = "editor"
    @Published var editorMode: EditorMode = .annotation
    @Published var draftImage: NSImage?
    @Published var ocrMode: OCRMode = .text
    @Published var ocrTable: OCRTable?
    @Published var ocrFormula = ""
    /// 原图翻译: the translated copy of `image`, while it exists.
    @Published private(set) var imageTranslation: ImageTranslationResult?
    /// Segments waiting for the toolbar's Apple Translation session.
    @Published private(set) var imageTranslationBatch: ImageTranslationAppleBatch?
    /// A short message shown over the translate button after a run.
    @Published private(set) var imageTranslationFeedback: String?
    /// A short message shown over the QR button when recognition finds nothing.
    @Published private(set) var qrCodeFeedback: String?
    /// Requested initial/target tab for ToolboxView (e.g. "json", "encoding", "qrcode").
    @Published var requestedToolboxTab: String?
    @Published private(set) var isTranslatingImage = false
    var imageTranslationService = AITranslationService()
    var googleTranslationService = GoogleTranslationService()
    var youdaoTranslationService = YoudaoTranslationService()
    var baiduTranslationService = BaiduTranslationService()
    var tencentTranslationService = TencentTranslationService()
    /// Translates with installed Apple languages without a view; nil sends
    /// the batch to the toolbar, which can also offer a language download.
    var translateInstalledAppleBatch: (ImageTranslationAppleBatch) async throws -> [Int: String]? =
        AppleImageTranslation.translateIfInstalled
    var finishPendingAnnotation: (() -> Void)?
    /// Values typed into toolbar fields (such as a size in pt) that are not
    /// committed yet, keyed by field. SwiftUI reports that such a field lost
    /// focus only after the click that caused it has been handled, so the
    /// canvas commits these before a click can change the selected mark.
    private var pendingToolbarEdits: [UUID: () -> Void] = [:]
    private(set) var captureRect: CGRect?
    @Published var autoOCR: Bool {
        didSet { preferences.set(autoOCR, forKey: "autoOCR.v2") }
    }
    @Published var autoTranslate: Bool {
        didSet { preferences.set(autoTranslate, forKey: "autoTranslate") }
    }
    @Published var keepHistory: Bool {
        didSet { preferences.set(keepHistory, forKey: "keepHistory") }
    }
    static let cacheRetentionDaysKey = "history.cacheRetentionDays.v1"
    @Published var autoCleanHistory: Bool {
        didSet {
            preferences.set(autoCleanHistory, forKey: "history.autoCleanHistory30Days.v1")
            if autoCleanHistory {
                pruneExpiredHistory()
                if !isApplyingConfiguration { cacheRetentionPreferencesChanged?() }
            }
        }
    }
    @Published var cacheRetentionDays: Int {
        didSet {
            let clamped = Self.clampedCacheRetentionDays(cacheRetentionDays)
            if cacheRetentionDays != clamped {
                cacheRetentionDays = clamped
                return
            }
            preferences.set(cacheRetentionDays, forKey: Self.cacheRetentionDaysKey)
            if autoCleanHistory {
                pruneExpiredHistory()
                if !isApplyingConfiguration && cacheRetentionDays != oldValue {
                    cacheRetentionPreferencesChanged?()
                }
            }
        }
    }
    enum DefaultHotkeys {
        static let capture = HotkeySettings(key: "A", option: true, shift: false)
        static let ocrCapture = HotkeySettings(key: "S", option: true, shift: false)
        static let translate = HotkeySettings(key: "T", option: true, shift: false)
        static let clipboard = HotkeySettings(key: "V", option: true, shift: false)
        static let clipboardTranslate = HotkeySettings(key: "C", option: true, shift: false)
        static let selectionTranslate = HotkeySettings(key: "D", option: true, shift: false)
        static let launcher = HotkeySettings(key: "Space", option: false, shift: true)
    }

    @Published var captureHotkey: HotkeySettings = AppModel.loadHotkey(prefix: "captureHotkey", defaultValue: AppModel.DefaultHotkeys.capture) {
        didSet {
            AppModel.saveHotkey(captureHotkey, prefix: "captureHotkey")
            if !isApplyingConfiguration { hotkeysChanged?() }
        }
    }
    @Published var ocrCaptureHotkey: HotkeySettings = AppModel.loadHotkey(prefix: "ocrCaptureHotkey", defaultValue: AppModel.DefaultHotkeys.ocrCapture) {
        didSet {
            AppModel.saveHotkey(ocrCaptureHotkey, prefix: "ocrCaptureHotkey")
            if !isApplyingConfiguration { hotkeysChanged?() }
        }
    }
    @Published var translateHotkey: HotkeySettings = AppModel.loadHotkey(prefix: "translateHotkey", defaultValue: AppModel.DefaultHotkeys.translate) {
        didSet {
            AppModel.saveHotkey(translateHotkey, prefix: "translateHotkey")
            if !isApplyingConfiguration { hotkeysChanged?() }
        }
    }
    @Published var clipboardHotkey: HotkeySettings = AppModel.loadHotkey(prefix: "clipboardHotkey", defaultValue: AppModel.DefaultHotkeys.clipboard) {
        didSet {
            AppModel.saveHotkey(clipboardHotkey, prefix: "clipboardHotkey")
            if !isApplyingConfiguration { hotkeysChanged?() }
        }
    }
    @Published var clipboardTranslateHotkey: HotkeySettings = AppModel.loadHotkey(prefix: "clipboardTranslateHotkey", defaultValue: AppModel.DefaultHotkeys.clipboardTranslate) {
        didSet {
            AppModel.saveHotkey(clipboardTranslateHotkey, prefix: "clipboardTranslateHotkey")
            if !isApplyingConfiguration { hotkeysChanged?() }
        }
    }
    @Published var selectionTranslateHotkey: HotkeySettings = AppModel.loadHotkey(prefix: "selectionTranslateHotkey", defaultValue: AppModel.DefaultHotkeys.selectionTranslate) {
        didSet {
            AppModel.saveHotkey(selectionTranslateHotkey, prefix: "selectionTranslateHotkey")
            if !isApplyingConfiguration { hotkeysChanged?() }
        }
    }
    @Published var variableNamingHotkey: HotkeySettings = AppModel.loadHotkey(prefix: "variableNamingHotkey", defaultValue: AppModel.DefaultHotkeys.launcher) {
        didSet {
            AppModel.saveHotkey(variableNamingHotkey, prefix: "variableNamingHotkey")
            if !isApplyingConfiguration { hotkeysChanged?() }
        }
    }
    @Published var customHotkeys: [CustomHotkeyAction: HotkeySettings] = AppModel.loadCustomHotkeys() {
        didSet {
            AppModel.saveCustomHotkeys(customHotkeys)
            if !isApplyingConfiguration { hotkeysChanged?() }
        }
    }
    @Published var hotkeyAvailable = true
    var hasPromptedScreenPermission = false
    var hasPromptedAccessibilityPermission = false
    var showWindow: (() -> Void)?
    var showWorkspace: (() -> Void)?
    var showEditor: (() -> Void)?
    var showFloatingEditor: (() -> Void)?
    var hideEditor: (() -> Void)?
    var showToolbox: (() -> Void)?
    var showCaptureOverlay: ((NSImage, NSRect) -> Void)?
    var beginSelection: ((Bool) -> Void)?
    var beginOCRSelection: (() -> Void)?
    var beginSilentOCRSelection: (() -> Void)?
    var closeCaptureOverlay: (() -> Void)?
    /// Pins the rendered image; the rect is the on-screen capture area in
    /// global points so the pin can appear exactly where it was taken.
    var pinImage: ((NSImage, CGRect?) -> Void)?
    var hotkeysChanged: (() -> Void)?
    var hotkeyCaptureChanged: ((UUID, Bool) -> Void)?
    var languageChanged: (() -> Void)?
    var appearanceChanged: (() -> Void)?
    var panelPinChanged: (() -> Void)?
    var statusItemPreferencesChanged: (() -> Void)?
    var menuBarCollapsePreferencesChanged: (() -> Void)?
    var dockPreviewPreferencesChanged: (() -> Void)?
    var desktopOrganizerPreferencesChanged: (() -> Void)?
    var toggleDesktopOrganizerBoard: (() -> Void)?
    var organizeDesktopAction: (() -> Void)?
    var undoDesktopOrganizeAction: (() -> Void)?
    var toggleDesktopIconsAction: (() -> Void)?
    var cacheRetentionPreferencesChanged: (() -> Void)?
    var idleMemoryPreferencesChanged: (() -> Void)?
    var autoCheckForUpdatesChanged: ((Bool) -> Void)?
    var restartApp: (() -> Void)?
    var beginRecording: ((RecordingFormat, CGRect?) -> Void)?
    var saveRecording: (() -> Void)?
    var beginScrollCapture: ((ScrollCaptureMode, CGRect?) -> Void)?
    var showClipboard: (() -> Void)?
    var pickClipboardImage: ((@escaping (NSImage, String?) -> Void) -> Void)?
    var showQuickActions: (() -> Void)?
    var showPlugins: (() -> Void)?
    var openPluginByID: ((String) -> Void)?
    var openPluginSettingsByID: ((String) -> Void)?
    var pickScreenColor: (() -> Void)?
    /// Payloads of the QR codes found in the current screenshot.
    var showQRCodes: (([String]) -> Void)?
    var openPreferences: (() -> Void)?
    var translateSelection: (() -> Void)?
    var didCopyCapture: (() -> Void)?
    var didDiscardCapture: (() -> Void)?
    var publishImage: (NSImage) throws -> Void = { image in
        guard let png = image.pngData else { throw LocalError.image }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        // PNG alone: the pasteboard still answers `public.tiff` through the
        // system's own conversion, and an extra uncompressed TIFF would only
        // make every copy of a Retina screenshot slower.
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.writeObjects([item]) else { throw LocalError.storage("无法写入系统剪贴板。") }
    }
    /// Publishes PNG bytes that are already encoded. Confirming a screenshot
    /// uses it to compress the image once for both the pasteboard and the
    /// history file instead of encoding it twice.
    var publishImageData: ((Data) throws -> Void)?
    var publishText: (String) throws -> Void = { text in
        NSPasteboard.general.clearContents()
        guard NSPasteboard.general.setString(text, forType: .string) else { throw LocalError.storage("无法写入系统剪贴板。") }
    }

    func setHotkeyCaptureActive(_ token: UUID, active: Bool) {
        hotkeyCaptureChanged?(token, active)
    }

    var hasDuplicateHotkeys: Bool {
        var symbols = [
            captureHotkey.symbol,
            ocrCaptureHotkey.symbol,
            translateHotkey.symbol,
            clipboardHotkey.symbol,
            clipboardTranslateHotkey.symbol,
            selectionTranslateHotkey.symbol,
            variableNamingHotkey.symbol
        ]
        symbols.append(contentsOf: customHotkeys.values.map(\.symbol))
        return Set(symbols).count != symbols.count
    }

    var unboundCustomHotkeyActions: [CustomHotkeyAction] {
        CustomHotkeyAction.allCases.filter { customHotkeys[$0] == nil }
    }

    func boundCustomHotkeyActions(in category: HotkeyCategory) -> [CustomHotkeyAction] {
        CustomHotkeyAction.allCases.filter { $0.category == category && customHotkeys[$0] != nil }
    }

    func addCustomHotkey(for action: CustomHotkeyAction) {
        guard customHotkeys[action] == nil else { return }
        customHotkeys[action] = suggestedHotkey(for: action)
    }

    func setCustomHotkey(_ settings: HotkeySettings, for action: CustomHotkeyAction) {
        customHotkeys[action] = settings
    }

    func removeCustomHotkey(for action: CustomHotkeyAction) {
        customHotkeys.removeValue(forKey: action)
    }

    func suggestedHotkey(for action: CustomHotkeyAction) -> HotkeySettings {
        var used = Set([
            captureHotkey.symbol,
            ocrCaptureHotkey.symbol,
            translateHotkey.symbol,
            clipboardHotkey.symbol,
            clipboardTranslateHotkey.symbol,
            selectionTranslateHotkey.symbol,
            variableNamingHotkey.symbol
        ])
        for settings in customHotkeys.values { used.insert(settings.symbol) }

        let preferred = HotkeySettings(key: action.preferredDefaultKey)
        if !used.contains(preferred.symbol) { return preferred }

        let fallbackKeys = ["L", "M", "R", "G", "I", "P", "E", "K", "B", "U", "A", "F", "H", "J", "N", "Q", "W", "Y", "Z", "1", "2", "3", "4", "5", "6", "7", "8", "9"]
        for key in fallbackKeys {
            let candidate = HotkeySettings(key: key)
            if !used.contains(candidate.symbol) { return candidate }
        }
        return HotkeySettings(key: action.preferredDefaultKey, option: true, shift: false, control: true, command: false)
    }

    func resetDefaultHotkeys() {
        isApplyingConfiguration = true
        captureHotkey = DefaultHotkeys.capture
        ocrCaptureHotkey = DefaultHotkeys.ocrCapture
        translateHotkey = DefaultHotkeys.translate
        clipboardHotkey = DefaultHotkeys.clipboard
        clipboardTranslateHotkey = DefaultHotkeys.clipboardTranslate
        selectionTranslateHotkey = DefaultHotkeys.selectionTranslate
        variableNamingHotkey = DefaultHotkeys.launcher
        customHotkeys = [:]
        isApplyingConfiguration = false
        hotkeysChanged?()
    }

    private static let customHotkeysKey = "customHotkeys.v1"

    private static func loadCustomHotkeys() -> [CustomHotkeyAction: HotkeySettings] {
        guard let data = UserDefaults.standard.data(forKey: customHotkeysKey),
              let raw = try? JSONDecoder().decode([String: HotkeySettings].self, from: data) else {
            return [:]
        }
        var result: [CustomHotkeyAction: HotkeySettings] = [:]
        for (key, value) in raw {
            if let action = CustomHotkeyAction(rawValue: key), value.isValid {
                result[action] = value
            }
        }
        return result
    }

    private static func saveCustomHotkeys(_ hotkeys: [CustomHotkeyAction: HotkeySettings]) {
        let raw = Dictionary(uniqueKeysWithValues: hotkeys.map { ($0.key.rawValue, $0.value) })
        if let data = try? JSONEncoder().encode(raw) {
            UserDefaults.standard.set(data, forKey: customHotkeysKey)
        }
    }

    var isEffectiveDarkMode: Bool {
        switch appearanceMode {
        case .dark:
            return true
        case .light:
            return false
        case .system:
            return NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        }
    }

    func toggleAppearanceMode() {
        appearanceMode = isEffectiveDarkMode ? .light : .dark
    }
    private(set) var store: HistoryStore?
    private let preferences: UserDefaults
    private let recognizeImage: (CGImage) async throws -> String
    func recognizeText(in image: CGImage) async throws -> String {
        try await recognizeImage(image)
    }
    private let recognizeTextBlocks: (CGImage) async throws -> [OCRTextBlock]
    private let ocrTiming: OCRTimingPolicy
    private var hasCompletedOCR = false
    private var ocrTask: Task<Void, Never>?
    private var ocrWatchdog: Task<Void, Never>?
    private var ocrID: UUID?
    private var imageTranslationRunID: UUID?
    private var imageTranslationTask: Task<Void, Never>?
    private var imageTranslationWatchdog: Task<Void, Never>?
    private var imageTranslationContinuation: CheckedContinuation<[Int: String], Error>?
    private var imageTranslationFeedbackTask: Task<Void, Never>?
    private var imageTranslationSegmentHandler: ((Int, String) -> Void)?
    private var qrCodeFeedbackTask: Task<Void, Never>?
    private var qrRecognitionTask: Task<Void, Never>?
    private var translationWatchdog: Task<Void, Never>?
    private var aiTranslationTask: Task<Void, Never>?
    private var aiTestTask: Task<Void, Never>?
    private var googleTestTask: Task<Void, Never>?
    private var youdaoTestTask: Task<Void, Never>?
    private var baiduTestTask: Task<Void, Never>?
    private var tencentTestTask: Task<Void, Never>?
    private var onlineSecretSaveTasks: [String: Task<Void, Never>] = [:]
    private var isSwitchingOnlineSecrets = false
    private static let youdaoSecretAccount = "provider.youdao.appSecret"
    private static let baiduSecretAccount = "provider.baidu.secretKey"
    private static let tencentSecretAccount = "provider.tencent.secretKey"
    private var aiModelFetchTask: Task<Void, Never>?
    private var aiKeyLoadTask: Task<Void, Never>?
    private var aiKeySaveTask: Task<Void, Never>?
    private var aiKeyLoadGeneration = UUID()
    private var isSwitchingAIKey = false
    private var isApplyingConfiguration = false
    private var isApplyingDetectedAIAPI = false
    private var undoMarks: [[Mark]] = []
    private var redoMarks: [[Mark]] = []
    private var draftTitle = ""
    var isBusy: Bool { activity != nil }
    enum EditorMode {
        case annotation, recognition, text
    }
    var isTextWorkspace: Bool { editorMode != .annotation }
    var canTranslate: Bool { !sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isBusy }
    var aiConfiguration: AITranslationConfiguration {
        AITranslationConfiguration(baseURL: aiBaseURL, model: aiModel,
                                   instructions: aiInstructions, api: aiAPI)
    }
    var aiReady: Bool {
        aiConfiguration.isConfigured &&
            (aiConfiguration.allowsEmptyAPIKey ||
             !aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }
    var youdaoCredentials: YoudaoTranslationCredentials {
        YoudaoTranslationCredentials(appKey: youdaoAppKey, appSecret: youdaoAppSecret)
    }
    var youdaoReady: Bool { youdaoCredentials.isConfigured }
    var baiduCredentials: BaiduTranslationCredentials {
        BaiduTranslationCredentials(appID: baiduAppID, secretKey: baiduSecretKey)
    }
    var baiduReady: Bool { baiduCredentials.isConfigured }
    var tencentCredentials: TencentTranslationCredentials {
        TencentTranslationCredentials(secretID: tencentSecretID, secretKey: tencentSecretKey, region: tencentRegion)
    }
    var tencentReady: Bool { tencentCredentials.isConfigured }
    func isProviderReady(_ provider: TranslationProvider) -> Bool {
        switch provider {
        case .google, .apple: return true
        case .youdao: return youdaoReady
        case .baidu: return baiduReady
        case .tencent: return tencentReady
        case .ai: return aiReady
        }
    }
    var currentRecord: CaptureRecord? { records.first { $0.id == selectedID } }
    var filteredRecords: [CaptureRecord] {
        search.isEmpty ? records : records.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.text.localizedCaseInsensitiveContains(search)
        }
    }

    init(historyDirectory: URL? = nil, permission: ScreenCapturePermission = ScreenCapturePermission(),
         preferences: UserDefaults = .standard,
         recognizeImage: @escaping (CGImage) async throws -> String = OCRService.recognize,
         ocrTiming: OCRTimingPolicy = OCRTimingPolicy(),
         recognizeTextBlocks: @escaping (CGImage) async throws -> [OCRTextBlock] = OCRTools.blocks(in:)) {
        self.preferences = preferences
        localAISource = preferences.string(forKey: Self.aiSourceKey).flatMap(LocalAISource.init(rawValue:))
        customQuickActions = Self.loadCustomQuickActions(preferences)
        customQuickActionVariables = Self.loadCustomQuickActionVariables(preferences)
        quickURLBookmarks = Self.loadQuickURLBookmarks(preferences)
        self.recognizeImage = recognizeImage
        self.recognizeTextBlocks = recognizeTextBlocks
        self.ocrTiming = ocrTiming
        let initialTranslationProvider: TranslationProvider
        if preferences.bool(forKey: "translationProvider.defaultGoogle.v1") {
            initialTranslationProvider = TranslationProvider(
                rawValue: preferences.string(forKey: "translationProvider") ?? ""
            ) ?? .google
        } else {
            let existing = TranslationProvider(rawValue: preferences.string(forKey: "translationProvider") ?? "")
            initialTranslationProvider = existing == .ai ? .ai : .google
            preferences.set(initialTranslationProvider.rawValue, forKey: "translationProvider")
            preferences.set(true, forKey: "translationProvider.defaultGoogle.v1")
        }
        translationProvider = initialTranslationProvider
        if let source = preferences.string(forKey: "translation.sourceLanguage"), !source.isEmpty { sourceLanguage = source }
        if let target = preferences.string(forKey: "translation.targetLanguage"), !target.isEmpty {
            targetLanguage = LanguageChoice.resolveTarget(target)
        } else {
            targetLanguage = LanguageChoice.resolveTarget("system")
        }
        showsMenuBarIcon = preferences.object(forKey: "showsMenuBarIcon") as? Bool ?? true
        openMainWindowOnLaunch = preferences.object(forKey: "openMainWindowOnLaunch") as? Bool ?? false
        autoResetHighMemoryOnIdle = preferences.object(forKey: Self.autoResetHighMemoryOnIdleKey) as? Bool ?? true
        let savedStatsFormat = preferences.string(forKey: Self.menuBarStatsFormatKey)
            .flatMap(MenuBarStatsFormat.init(rawValue:))
        let legacyShowStats = preferences.object(forKey: Self.showMenuBarSystemStatsKey) as? Bool ?? false
        menuBarStatsFormat = savedStatsFormat ?? (legacyShowStats ? .cpuAndTemp : .off)
        showMenuBarSystemStats = (savedStatsFormat.map { $0 != .off }) ?? legacyShowStats
        autoReleaseMemoryEnabled = preferences.object(forKey: Self.autoReleaseMemoryEnabledKey) as? Bool ?? false
        autoReleaseMemoryThreshold = min(95, max(60, preferences.object(forKey: Self.autoReleaseMemoryThresholdKey) as? Int ?? 85))
        menuBarCollapseEnabled = preferences.object(forKey: Self.menuBarCollapseEnabledKey) as? Bool ?? false
        menuBarAutoCollapse = preferences.object(forKey: Self.menuBarAutoCollapseKey) as? Bool ?? false
        menuBarAutoCollapseSeconds = MenuBarCollapseState.clampedAutoCollapseSeconds(
            preferences.object(forKey: Self.menuBarAutoCollapseSecondsKey) as? Int
                ?? MenuBarCollapseState.defaultAutoCollapseSeconds
        )
        menuBarCollapseIsCollapsed = (preferences.object(forKey: Self.menuBarCollapseEnabledKey) as? Bool ?? false)
            ? (preferences.object(forKey: Self.menuBarCollapseIsCollapsedKey) as? Bool ?? false)
            : false
        dockPreviewEnabled = preferences.object(forKey: Self.dockPreviewEnabledKey) as? Bool ?? false
        dockPreviewHoverDelay = DockPreviewState.clampedHoverDelay(
            preferences.object(forKey: Self.dockPreviewHoverDelayKey) as? Double
                ?? DockPreviewState.defaultHoverDelay
        )
        dockPreviewThumbnailSize = DockPreviewSize(
            rawValue: preferences.string(forKey: Self.dockPreviewThumbnailSizeKey) ?? ""
        ) ?? .medium
        dockPreviewShowMinimized = preferences.object(forKey: Self.dockPreviewShowMinimizedKey) as? Bool ?? true
        dockPreviewShowControls = preferences.object(forKey: Self.dockPreviewShowControlsKey) as? Bool ?? true
        desktopOrganizerEnabled = preferences.object(forKey: Self.desktopOrganizerEnabledKey) as? Bool ?? false
        desktopOrganizerShowOrb = preferences.object(forKey: Self.desktopOrganizerShowOrbKey) as? Bool ?? true
        desktopOrganizerOrbOpacity = DesktopOrganizerState.clampedOrbOpacity(
            preferences.object(forKey: Self.desktopOrganizerOrbOpacityKey) as? Double ?? 0.85
        )
        desktopIconsHidden = DesktopOrganizerController.areDesktopIconsHidden()
        autoCheckForUpdates = preferences.object(forKey: "updates.autoCheckOnLaunch.v1") as? Bool ?? true
        appLanguage = AppLanguage(
            rawValue: preferences.string(forKey: "appLanguage") ?? ""
        ) ?? .system
        appearanceMode = AppAppearanceMode(
            rawValue: preferences.string(forKey: "appearanceMode")
                ?? UserDefaults.standard.string(forKey: "appearanceMode") ?? ""
        ) ?? .system
        accentColor = AppAccentColor(
            rawValue: preferences.string(forKey: "appAccentColor")
                ?? UserDefaults.standard.string(forKey: "appAccentColor") ?? ""
        ) ?? .blue
        customAccentHex = AppAccentColor.normalizedHex(
            preferences.string(forKey: AppAccentColor.customHexKey)
                ?? UserDefaults.standard.string(forKey: AppAccentColor.customHexKey) ?? ""
        ) ?? "#0C6EF3"
        selectionTranslationPinned = preferences.bool(forKey: "panel.selectionTranslation.pinned")
        let storedMenuBarStyle = MenuBarIconStyle(
            savedValue: preferences.string(forKey: Self.menuBarIconStyleKey) ?? ""
        ) ?? .system
        let storedCustomMenuBarIcon = preferences.data(forKey: "customMenuBarIconData")
        menuBarIconStyle = storedMenuBarStyle == .custom && storedCustomMenuBarIcon == nil
            ? .system : storedMenuBarStyle
        customMenuBarIconData = storedCustomMenuBarIcon
        autoOCR = preferences.object(forKey: "autoOCR.v2") as? Bool
            ?? preferences.object(forKey: "autoOCR") as? Bool ?? false
        autoTranslate = preferences.bool(forKey: "autoTranslate")
        keepHistory = preferences.object(forKey: "keepHistory") as? Bool ?? true
        autoCleanHistory = preferences.object(forKey: "history.autoCleanHistory30Days.v1") as? Bool ?? true
        cacheRetentionDays = Self.clampedCacheRetentionDays(
            preferences.object(forKey: Self.cacheRetentionDaysKey) as? Int
                ?? Self.defaultCacheRetentionDays
        )
        fillShapes = preferences.bool(forKey: "fillShapes")
        screenPermission = permission
        screenPermission.refresh()
        do {
            let store = try HistoryStore(directory: historyDirectory)
            let saved = try store.load()
            self.store = store
            records = saved
            pruneExpiredHistory()
        } catch {
            errorMessage = "读取历史失败：\(error.localizedDescription)。原文件已保留。"
        }
    }

    func refreshLaunchAtLoginState() {
        switch SMAppService.mainApp.status {
        case .enabled:
            launchAtLoginEnabled = true
            launchAtLoginRequiresApproval = false
        case .requiresApproval:
            launchAtLoginEnabled = false
            launchAtLoginRequiresApproval = true
        case .notRegistered, .notFound:
            launchAtLoginEnabled = false
            launchAtLoginRequiresApproval = false
        @unknown default:
            launchAtLoginEnabled = false
            launchAtLoginRequiresApproval = false
        }
        if launchAtLoginEnabled {
            launchAtLoginMessage = nil
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginMessage = nil
        do {
            if enabled {
                guard SMAppService.mainApp.status != .enabled else {
                    refreshLaunchAtLoginState()
                    return
                }
                try SMAppService.mainApp.register()
            } else {
                guard SMAppService.mainApp.status != .notRegistered else {
                    refreshLaunchAtLoginState()
                    return
                }
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginMessage = "无法更新登录项：\(error.localizedDescription)"
        }
        refreshLaunchAtLoginState()
        if launchAtLoginRequiresApproval {
            launchAtLoginMessage = "已提交登录项，请在“系统设置 > 通用 > 登录项”中允许 Trove。"
        }
    }

    /// Apply a validated snapshot without registering intermediate shortcut combinations
    /// or rebuilding the settings window before the other values have been restored.
    func performConfigurationUpdate(_ update: () -> Void) {
        let previousLanguage = appLanguage
        let previousAppearance = appearanceMode
        isApplyingConfiguration = true
        update()
        isApplyingConfiguration = false
        hotkeysChanged?()
        statusItemPreferencesChanged?()
        if appearanceMode != previousAppearance { appearanceChanged?() }
        if appLanguage != previousLanguage { languageChanged?() }
    }

    func useManualAIConfiguration() {
        localAISource = nil
        aiTestMessage = nil
    }

    func applyLocalAIConfiguration(_ profile: LocalAIConfiguration, from source: LocalAISource) {
        applyImportedAIConfiguration(api: profile.api, baseURL: profile.baseURL,
                                     model: profile.model, instructions: aiInstructions)
        if source == .magpie {
            useMagpieGateway()
        } else {
            aiAPIKey = profile.key
            localAISource = source
        }
    }

    private func useMagpieGateway() {
        aiKeyLoadGeneration = UUID()
        aiKeyLoadTask?.cancel()
        preferences.set(true, forKey: Self.manualAIKeyEntryKey(for: aiAPI))
        isSwitchingAIKey = true
        aiAPIKey = ""
        isSwitchingAIKey = false
        localAISource = .magpie
    }

    func applyImportedAIConfiguration(api: AITranslationAPI, baseURL: String, model: String, instructions: String) {
        useManualAIConfiguration()
        let endpointChanged = aiAPI != api || aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines) !=
            baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        aiTestTask?.cancel()
        aiTestTask = nil
        aiTesting = false
        resetAIModelDiscovery()
        if endpointChanged {
            // A configuration file never authorizes sending an existing secret to a new endpoint.
            // Keep the saved secret intact, and remember this across restarts until manual entry.
            aiKeyLoadGeneration = UUID()
            aiKeyLoadTask?.cancel()
            aiKeyLoadTask = nil
            // Switching protocol may retain the imported URL, so block automatic key
            // loading for every protocol until its key is explicitly entered again.
            for candidate in AITranslationAPI.allCases {
                preferences.set(true, forKey: Self.manualAIKeyEntryKey(for: candidate))
            }
            isSwitchingAIKey = true
            aiAPIKey = ""
            isSwitchingAIKey = false
        }
        aiAPI = api
        aiBaseURL = baseURL
        aiModel = model
        aiInstructions = instructions
        aiTestMessage = nil
    }

    private static func manualAIKeyEntryKey(for api: AITranslationAPI) -> String {
        "aiKey.requiresManualEntry.\(api.rawValue)"
    }

    func selectAIAPI(_ next: AITranslationAPI) {
        guard next != aiAPI else { return }
        let previous = aiAPI
        if aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            aiBaseURL == previous.defaultBaseURL {
            aiBaseURL = next.defaultBaseURL
        }
        if aiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            aiModel == previous.defaultModel {
            aiModel = next.defaultModel
        }
        isSwitchingAIKey = true
        aiAPIKey = ""
        aiAPI = next
        isSwitchingAIKey = false
        aiTestMessage = nil
        resetAIModelDiscovery()
        loadStoredAIAPIKey(for: next)
    }

    func applyDetectedAIAPI(_ next: AITranslationAPI) {
        guard next != aiAPI else { return }
        let key = aiAPIKey
        isApplyingDetectedAIAPI = true
        aiAPI = next
        isApplyingDetectedAIAPI = false
        if !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scheduleAIKeySave(key, for: next)
        }
    }

    func loadStoredAIAPIKey() {
        loadStoredAIAPIKey(for: aiAPI)
        loadStoredOnlineTranslationSecrets()
    }

    private func loadStoredOnlineTranslationSecrets() {
        let youdaoAccount = Self.youdaoSecretAccount
        let baiduAccount = Self.baiduSecretAccount
        let tencentAccount = Self.tencentSecretAccount
        Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) {
                (
                    AITranslationKeychain.loadSecret(account: youdaoAccount),
                    AITranslationKeychain.loadSecret(account: baiduAccount),
                    AITranslationKeychain.loadSecret(account: tencentAccount)
                )
            }.value
            guard let self else { return }
            self.isSwitchingOnlineSecrets = true
            if self.youdaoAppSecret.isEmpty { self.youdaoAppSecret = loaded.0 }
            if self.baiduSecretKey.isEmpty { self.baiduSecretKey = loaded.1 }
            if self.tencentSecretKey.isEmpty { self.tencentSecretKey = loaded.2 }
            self.isSwitchingOnlineSecrets = false
        }
    }

    private func scheduleOnlineSecretSave(_ value: String, account: String) {
        onlineSecretSaveTasks[account]?.cancel()
        onlineSecretSaveTasks[account] = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            let message: String? = await Task.detached(priority: .utility) {
                do {
                    try AITranslationKeychain.saveSecret(value, account: account)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            if let message { self.errorMessage = message }
            self.onlineSecretSaveTasks[account] = nil
        }
    }

    private func loadStoredAIAPIKey(for api: AITranslationAPI) {
        guard localAISource != .magpie, !preferences.bool(forKey: Self.manualAIKeyEntryKey(for: api)) else { return }
        let generation = UUID()
        aiKeyLoadGeneration = generation
        aiKeyLoadTask?.cancel()
        aiKeyLoadTask = Task { [weak self] in
            let key = await Task.detached(priority: .utility) {
                AITranslationKeychain.load(for: api)
            }.value
            guard let self, !Task.isCancelled,
                  self.aiKeyLoadGeneration == generation,
                  self.aiAPI == api else { return }
            // Older imports persisted a dummy token and did not record the source.
            if self.preferences.object(forKey: Self.aiSourceKey) == nil, key == "magpie",
               api == .openAIChat || api == .openAIResponses,
               self.aiBaseURL == (try? LocalAISource.magpieGatewayURL()) {
                self.useMagpieGateway()
                self.aiKeyLoadTask = nil
                return
            }
            self.isSwitchingAIKey = true
            self.aiAPIKey = key
            self.isSwitchingAIKey = false
            self.aiKeyLoadTask = nil
            self.resetAIModelDiscovery()
        }
    }

    private func scheduleAIKeySave(_ value: String? = nil,
                                   for api: AITranslationAPI? = nil) {
        let key = value ?? aiAPIKey
        let target = api ?? aiAPI
        let generation = aiKeyLoadGeneration
        aiKeySaveTask?.cancel()
        aiKeySaveTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            let message: String? = await Task.detached(priority: .utility) {
                do {
                    try AITranslationKeychain.save(key, for: target)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            guard let self, !Task.isCancelled else { return }
            if let message { self.errorMessage = message }
            if self.aiAPI == target, self.aiAPIKey == key {
                self.aiKeySaveTask = nil
                if message == nil, self.aiKeyLoadGeneration == generation {
                    self.preferences.removeObject(forKey: Self.manualAIKeyEntryKey(for: target))
                }
            }
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private static func loadHotkey(prefix: String, defaultValue: HotkeySettings) -> HotkeySettings {
        let defaults = UserDefaults.standard
        let key = defaults.string(forKey: "\(prefix).key") ?? defaultValue.key
        let option = defaults.object(forKey: "\(prefix).option") as? Bool ?? defaultValue.option
        let shift = defaults.object(forKey: "\(prefix).shift") as? Bool ?? defaultValue.shift
        let control = defaults.object(forKey: "\(prefix).control") as? Bool ?? defaultValue.control
        let command = defaults.object(forKey: "\(prefix).command") as? Bool ?? defaultValue.command
        return HotkeySettings(key: key, option: option, shift: shift, control: control, command: command)
    }

    private static func saveHotkey(_ hotkey: HotkeySettings, prefix: String) {
        UserDefaults.standard.set(hotkey.key, forKey: "\(prefix).key")
        UserDefaults.standard.set(hotkey.option, forKey: "\(prefix).option")
        UserDefaults.standard.set(hotkey.shift, forKey: "\(prefix).shift")
        UserDefaults.standard.set(hotkey.control, forKey: "\(prefix).control")
        UserDefaults.standard.set(hotkey.command, forKey: "\(prefix).command")
    }

    func persistCurrent() {
        guard draftImage == nil, let id = selectedID,
              let index = records.firstIndex(where: { $0.id == id }) else { return }
        let existing = records[index]
        guard existing.text != sourceText
            || existing.translation != translatedText
            || existing.sourceLanguage != sourceLanguage
            || existing.targetLanguage != targetLanguage
            || existing.marks != marks else {
            return
        }
        records[index].text = sourceText
        records[index].translation = translatedText
        records[index].sourceLanguage = sourceLanguage
        records[index].targetLanguage = targetLanguage
        records[index].marks = marks
        saveIndex()
    }

    private func saveIndex() {
        do { try store?.save(records) }
        catch { errorMessage = "保存历史失败：\(error.localizedDescription)" }
    }

    func select(_ record: CaptureRecord) {
        guard !isBusy else { return }
        persistCurrent()
        guard let loaded = store?.image(for: record) else {
            errorMessage = "这张截图的本地文件已丢失。"
            return
        }
        selectedID = record.id
        draftImage = nil
        captureRect = nil
        editorMode = .annotation
        image = loaded
        zoomFactor = 1
        sourceText = record.text
        translatedText = record.translation
        sourceLanguage = record.sourceLanguage
        targetLanguage = record.targetLanguage
        marks = record.marks
        undoMarks = []
        redoMarks = []
        let maxNum = record.marks.filter { $0.tool == .number }
            .compactMap { Int($0.text ?? "") }.max() ?? 0
        nextNumberValue = min(AnnotationSizeMetrics.numberValueRange.upperBound,
                              max(AnnotationSizeMetrics.numberValueRange.lowerBound, maxNum + 1))
        tool = .pointer
        notice = "已打开 \(record.title)"
        showEditor?()
    }

    var defaultSourceLanguage: String {
        preferences.string(forKey: "translation.sourceLanguage") ?? "auto"
    }

    var defaultTargetLanguagePreference: String {
        let raw = preferences.string(forKey: "translation.targetLanguage") ?? ""
        return raw.isEmpty ? "system" : raw
    }

    var defaultTargetLanguage: String {
        LanguageChoice.resolveTarget(defaultTargetLanguagePreference)
    }

    func restoreTranslationLanguageDefaults(source: String, target: String) {
        preferences.set(source, forKey: "translation.sourceLanguage")
        preferences.set(target, forKey: "translation.targetLanguage")
        resetLanguagesToDefaults()
    }

    func setDefaultTargetLanguage(_ target: String) {
        preferences.set(target, forKey: "translation.targetLanguage")
        languageEdited(target: LanguageChoice.resolveTarget(target))
    }

    private func resetLanguagesToDefaults() {
        sourceLanguage = defaultSourceLanguage
        targetLanguage = defaultTargetLanguage
    }

    func newText() {
        guard !isBusy else { return }
        persistCurrent()
        selectedID = nil
        draftImage = nil
        captureRect = nil
        errorMessage = nil
        editorMode = .text
        image = nil
        sourceText = ""
        translatedText = ""
        resetLanguagesToDefaults()
        marks = []
        undoMarks = []
        redoMarks = []
        notice = "文字翻译 · 草稿不保存到历史"
        showEditor?()
    }

    func importImage() {
        guard !isBusy else { return }
        let targetMode = editorMode
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .bmp]
        panel.allowsMultipleSelection = false
        panel.level = .floating
        panel.message = "选择一张图片，识别其中的文字"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            Task { @MainActor in
                self?.openImage(
                    url,
                    translate: targetMode == .text,
                    recognizeOnly: targetMode == .recognition
                )
            }
        }
    }

    func openImage(_ url: URL, translate: Bool = false, recognizeOnly: Bool = false) {
        guard !isBusy else { return }
        guard let image = NSImage(contentsOf: url), let cg = image.cgImageValue,
              cg.width > 0, cg.height > 0 else { errorMessage = LocalError.image.localizedDescription; return }
        acceptImage(
            image,
            title: url.deletingPathExtension().lastPathComponent,
            translate: translate,
            recognizeOnly: recognizeOnly
        )
    }

    @discardableResult
    func pasteImage() -> Bool {
        guard !isBusy else { return false }
        guard let image = NSImage(pasteboard: .general) else {
            errorMessage = "剪贴板中没有图片。文字可以直接粘贴到原文输入框。"
            return false
        }
        acceptImage(image, title: "剪贴板图片")
        return true
    }

    func useDemo() {
        guard !isBusy else { return }
        acceptImage(DemoImage.make(), title: "灵感卡片 · 示例")
    }

    func acceptImage(_ newImage: NSImage, title: String, translate: Bool = false,
                     recognizeOnly: Bool = false,
                     inlineRect: NSRect? = nil, presentEditor: Bool = true) {
        if isRecognizing { cancelRecognition() }
        if translationJob != nil { cancelTranslation() }
        cancelQRRecognition()
        stopImageTranslation()
        clearQRCodeFeedback()
        activity = nil
        errorMessage = nil
        if inlineRect != nil { screenPermission.captureSucceeded() }
        persistCurrent()
        selectedID = nil
        draftImage = newImage
        captureRect = inlineRect
        draftTitle = title
        image = newImage
        editorMode = .annotation
        zoomFactor = 1
        sourceText = ""
        translatedText = ""
        resetLanguagesToDefaults()
        marks = []
        undoMarks = []
        redoMarks = []
        nextNumberValue = 1
        tool = .pointer
        captureAspectRatio = .free
        notice = "编辑中 · 点击 ✅ 复制到剪贴板"
        guard presentEditor else { return }
        let automatic = inlineRect == nil && (autoTranslate || autoOCR)
        if translate || recognizeOnly || automatic {
            let shouldTranslate = translate || (!recognizeOnly && autoTranslate)
            presentTextWorkspace(shouldTranslate ? .text : .recognition)
            recognize(thenTranslate: shouldTranslate)
        } else {
            if let inlineRect { showCaptureOverlay?(newImage, inlineRect) }
            else { showEditor?() }
        }
    }

    func updateCaptureRegion(_ newImage: NSImage, rect: CGRect, remap: (Mark) -> Mark) {
        guard draftImage != nil, editorMode == .annotation, !isBusy else { return }
        let mappedMarks = marks.map(remap)
        let mappedUndo = undoMarks.map { $0.map(remap) }
        let mappedRedo = redoMarks.map { $0.map(remap) }
        if mappedMarks != marks { marks = mappedMarks }
        if mappedUndo != undoMarks { undoMarks = mappedUndo }
        if mappedRedo != redoMarks { redoMarks = mappedRedo }
        if image !== newImage { image = newImage }
        if draftImage !== newImage { draftImage = newImage }
        captureRect = rect
        if !sourceText.isEmpty { sourceText = "" }
        if !translatedText.isEmpty { translatedText = "" }
        if zoomFactor != 1 { zoomFactor = 1 }
        let selectionNotice = "调整选区 · 点击 ✅ 复制到剪贴板"
        if notice != selectionNotice { notice = selectionNotice }
    }

    func acceptDraft(pngData: Data? = nil) {
        guard let newImage = draftImage else { return }
        let title = draftTitle.isEmpty ? "截图 \(Date().formatted(.dateTime.hour().minute()))" : draftTitle
        guard keepHistory else {
            draftImage = nil
            selectedID = nil
            notice = "已确认截图"
            return
        }
        guard let store else {
            errorMessage = "本地存储不可用，截图草稿已保留。请修复存储位置后重试。"
            return
        }
        do {
            // `pngData` is only passed when it already encodes this exact image.
            var record = try pngData.map { try store.add(pngData: $0, title: title) } ?? store.add(newImage, title: title)
            record.text = sourceText
            record.translation = translatedText
            record.sourceLanguage = sourceLanguage
            record.targetLanguage = targetLanguage
            record.marks = marks
            var updated = [record] + records
            if autoCleanHistory {
                updated = updated.filter { $0.createdAt >= screenshotRetentionCutoff() }
            }
            let retainedIDs = Set(updated.map(\.id))
            let expired = records.filter { !retainedIDs.contains($0.id) }
            // Commit the index before pruning images so a failed write cannot break existing history.
            do { try store.save(updated) }
            catch {
                try? store.removeImage(record)
                throw error
            }
            records = updated
            selectedID = record.id
            draftImage = nil
            for old in expired { try store.removeImage(old) }
            notice = "已保存到本地"
        } catch { errorMessage = error.localizedDescription }
    }

    func confirmDraft() {
        finishPendingAnnotation?()
        guard draftImage != nil else { return }
        cancelQRRecognition()
        // ✅ during 原图翻译 keeps the image as it is now.
        stopImageTranslation()
        guard let output = renderedImage() else { return }
        // Encode once and reuse: the history file stores the same PNG bytes
        // the pasteboard just received. With marks the history keeps the
        // unannotated draft plus its marks, so those bytes must not be shared.
        if let publishImageData {
            guard let png = output.pngData else {
                errorMessage = "复制失败：\(LocalError.image.localizedDescription)"
                return
            }
            do { try publishImageData(png) }
            catch { errorMessage = "复制失败：\(error.localizedDescription)"; return }
            acceptDraft(pngData: output === draftImage ? png : nil)
        } else {
            do { try publishImage(output) }
            catch { errorMessage = "复制失败：\(error.localizedDescription)"; return }
            acceptDraft()
        }
        let historyFailed = draftImage != nil
        if historyFailed { draftImage = nil; selectedID = nil; errorMessage = nil }
        captureRect = nil
        hideEditor?()
        didCopyCapture?()
        closeCaptureOverlay?()
        notice = historyFailed ? "已复制到剪贴板，截图历史未能保存。" : "已复制到剪贴板，可按 ⌘V 粘贴。"
    }

    func discardDraft(restoreFocus: Bool = true) {
        guard draftImage != nil || image != nil else { return }
        if isRecognizing { cancelRecognition() }
        if translationJob != nil { cancelTranslation() }
        cancelQRRecognition()
        stopImageTranslation()
        clearQRCodeFeedback()
        // Hide both hosts before clearing the image so cancellation cannot expose a text editor.
        hideEditor?()
        if restoreFocus { didDiscardCapture?() }
        closeCaptureOverlay?()
        draftImage = nil
        captureRect = nil
        draftTitle = ""
        image = nil
        selectedID = nil
        sourceText = ""
        translatedText = ""
        marks = []
        undoMarks = []
        redoMarks = []
        nextNumberValue = 1
        tool = .pointer
        captureAspectRatio = .free
        editorMode = .annotation
        errorMessage = nil
        notice = "已取消本次截图"
    }

    func clearDocument() {
        guard !isBusy else { return }
        if isRecognizing { cancelRecognition() }
        if translationJob != nil { cancelTranslation() }
        cancelQRRecognition()
        persistCurrent()
        draftImage = nil
        captureRect = nil
        draftTitle = ""
        image = nil
        selectedID = nil
        sourceText = ""
        translatedText = ""
        ocrTable = nil
        ocrFormula = ""
        marks = []
        undoMarks = []
        redoMarks = []
        nextNumberValue = 1
        errorMessage = nil
        notice = "已清空当前图片"
    }

    /// Drops the full-resolution screenshot kept in memory once all editor and
    /// overlay windows have closed and the capture has already been committed
    /// (or history is disabled). Opening a saved history entry reloads it from disk.
    func releaseIdleImageIfSaved() {
        guard draftImage == nil, !isBusy, image != nil else { return }
        image = nil
        marks = []
        undoMarks = []
        redoMarks = []
        ocrTable = nil
        ocrFormula = ""
    }

    func captureCancelled() {
        activity = nil
        errorMessage = nil
        notice = "已取消截图"
    }

    func startTextTranslation() {
        newText()
    }

    func translateSelectedText(_ text: String) {
        guard let text = SelectedTextReader.normalized(text) else { return }
        guard !isBusy else {
            errorMessage = "当前有正在进行的识别、翻译或录制，完成后再使用划词翻译。"
            return
        }
        newText()
        sourceText = text
        translatedText = ""
        sourceLanguage = "auto"
        notice = "划词翻译 · 已读取当前选中的文字"
        requestTranslation()
    }

    func translateClipboard(from pasteboard: NSPasteboard = .general) {
        let boardName = pasteboard.name.rawValue
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await ClipboardSnapshot.readImageAndTextWithTimeout(pasteboardName: boardName, timeout: 0.6)
            switch outcome {
            case .value(let payload):
                let image = payload?.0.flatMap { NSImage(data: $0) }
                self.translateClipboardContent(image: image, text: payload?.1)
            case .timedOut, .busy:
                self.errorMessage = "剪贴板响应超时（当前应用或远程桌面可能禁止复制），请稍后重试。"
            }
        }
    }

    func translateClipboardContent(image clipboardImage: NSImage?, text clipboardText: String?) {
        guard !isBusy else { return }
        if let image = clipboardImage {
            acceptImage(image, title: "剪贴板图片", translate: true)
            return
        }
        if let text = clipboardText?
            .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            newText()
            sourceText = text
            translatedText = ""
            sourceLanguage = "auto"
            requestTranslation()
            return
        }
        errorMessage = "剪贴板中没有可翻译的文字或图片。"
    }

    func closeEditor() {
        if isRecognizing { cancelRecognition() }
        if translationJob != nil { cancelTranslation() }
        cancelQRRecognition()
        stopImageTranslation()
        if draftImage != nil {
            discardDraft()
            return
        }
        persistCurrent()
        notice = "编辑器已关闭"
        hideEditor?()
        closeCaptureOverlay?()
    }

    func record(_ format: RecordingFormat) {
        guard !isBusy || isRecognizing || translationJob != nil else { return }
        if isRecognizing { cancelRecognition() }
        if translationJob != nil { cancelTranslation() }
        persistCurrent()
        let region = captureRect
        if draftImage != nil { discardDraft(restoreFocus: false) }
        beginRecording?(format, region)
    }

    func recognizeInWindow() {
        guard !isBusy, image != nil else { return }
        finishPendingAnnotation?()
        restoreOriginalImage()
        presentTextWorkspace(.recognition)
        runOCR(mode: ocrMode, thenTranslate: false)
    }

    /// Reads the QR codes in the screenshot and hands them to the result
    /// window. The codes come from the original picture, not from an
    /// in-place translation of it.
    func recognizeQRCodes() {
        guard !isBusy, image != nil else { return }
        finishPendingAnnotation?()
        restoreOriginalImage()
        guard let cg = image?.cgImageValue else { return }
        cancelQRRecognition()
        clearQRCodeFeedback()
        activity = "正在识别二维码…"
        errorMessage = nil
        qrRecognitionTask = Task { [weak self] in
            let payloads = await Task.detached(priority: .userInitiated) { QRCodeTools.codes(in: cg) }.value
            guard let self, !Task.isCancelled else { return }
            self.qrRecognitionTask = nil
            activity = nil
            notice = payloads.isEmpty ? "没有识别到二维码" : "识别到 \(payloads.count) 个二维码"
            if payloads.isEmpty {
                showQRCodeFeedback(L("没有识别到二维码"))
            }
            showQRCodes?(payloads)
        }
    }

    private func cancelQRRecognition() {
        if qrRecognitionTask != nil {
            qrRecognitionTask?.cancel()
            qrRecognitionTask = nil
            if activity == "正在识别二维码…" { activity = nil }
        }
    }

    private func showQRCodeFeedback(_ message: String) {
        qrCodeFeedbackTask?.cancel()
        qrCodeFeedback = message
        qrCodeFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
            self?.qrCodeFeedback = nil
        }
    }

    private func clearQRCodeFeedback() {
        qrCodeFeedbackTask?.cancel()
        qrCodeFeedbackTask = nil
        if qrCodeFeedback != nil { qrCodeFeedback = nil }
    }

    private func presentTextWorkspace(_ mode: EditorMode) {
        editorMode = mode
        hideEditor?()
        closeCaptureOverlay?()
        showEditor?()
    }

    func translateImage() {
        guard !isBusy else { return }
        finishPendingAnnotation?()
        restoreOriginalImage()
        presentTextWorkspace(.text)
        if sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            recognize(thenTranslate: true)
        } else {
            requestTranslation()
        }
    }

    // MARK: 原图翻译

    static let imageTranslationActivity = "正在原图翻译…"

    /// Recognizes the text, translates each paragraph and paints the
    /// translation over the original. The original stays available through
    /// `setImageTranslationVisible(_:)`.
    func translateImageInPlace(hostID: UUID) {
        if imageTranslation != nil {
            setImageTranslationVisible(true)
            return
        }
        guard !isBusy, editorMode == .annotation, let base = image, let baseImage = base.cgImageValue else { return }
        finishPendingAnnotation?()
        let provider = translationProvider
        let configuration = aiConfiguration
        let apiKey = aiAPIKey
        if provider == .ai {
            guard configuration.isConfigured else {
                showImageTranslationFeedback(L("请先配置 AI 翻译服务。"))
                return
            }
            guard aiReady else {
                showImageTranslationFeedback(L("请先填写 AI 服务的 API Key。"))
                return
            }
        }
        // Mosaic and redaction keep hiding what they cover. The translation
        // is painted on the clean image, so the other marks stay on top.
        let privacyMarks = marks.filter { $0.tool == .mosaic || $0.tool == .redact }
        let recognitionImage = privacyMarks.isEmpty ? baseImage
            : ImageRenderer.render(base, marks: privacyMarks).cgImageValue ?? baseImage
        let runID = UUID()
        imageTranslationRunID = runID
        isTranslatingImage = true
        clearImageTranslationFeedback()
        activity = Self.imageTranslationActivity
        let preferredTarget = defaultTargetLanguage
        imageTranslationTask = Task { [weak self] in
            await self?.runImageTranslation(runID: runID, hostID: hostID, base: base, baseImage: baseImage,
                                            recognitionImage: recognitionImage, provider: provider,
                                            preferredTarget: preferredTarget, configuration: configuration,
                                            apiKey: apiKey)
        }
        imageTranslationWatchdog = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(180)) } catch { return }
            guard let self, self.imageTranslationRunID == runID else { return }
            self.endImageTranslationRun(runID, feedback: L("原图翻译等待超时"))
        }
    }

    func setImageTranslationVisible(_ visible: Bool) {
        guard var result = imageTranslation, !isBusy, result.showsTranslation != visible else { return }
        finishPendingAnnotation?()
        result.showsTranslation = visible
        let shown = visible ? result.translated : result.original
        let isDraft = draftImage != nil
        imageTranslation = result
        image = shown
        if isDraft { draftImage = shown }
    }

    func cancelImageTranslation() {
        guard isTranslatingImage else { return }
        restoreOriginalImage()
        clearImageTranslationRun(cancel: true)
    }

    /// Called by the toolbar's Apple Translation session as each single line completes.
    func receiveImageTranslationSegment(_ id: UUID, index: Int, translation: String) {
        guard imageTranslationBatch?.id == id else { return }
        imageTranslationSegmentHandler?(index, translation)
    }

    /// Called by the toolbar's Apple Translation session.
    func completeImageTranslationBatch(_ id: UUID, translations: [Int: String]) {
        guard imageTranslationBatch?.id == id, let continuation = imageTranslationContinuation else { return }
        imageTranslationBatch = nil
        imageTranslationSegmentHandler = nil
        imageTranslationContinuation = nil
        continuation.resume(returning: translations)
    }

    func failImageTranslationBatch(_ id: UUID, error: Error) {
        guard imageTranslationBatch?.id == id, let continuation = imageTranslationContinuation else { return }
        imageTranslationBatch = nil
        imageTranslationSegmentHandler = nil
        imageTranslationContinuation = nil
        continuation.resume(throwing: error)
    }

    private func runImageTranslation(runID: UUID, hostID: UUID, base: NSImage, baseImage: CGImage,
                                     recognitionImage: CGImage, provider: TranslationProvider,
                                     preferredTarget: String, configuration: AITranslationConfiguration,
                                     apiKey: String) async {
        do {
            let blocks = try await recognizeTextBlocks(recognitionImage)
            try ensureImageTranslationRun(runID)
            let segments = ImageTextLayout.segments(
                from: blocks, imageSize: CGSize(width: baseImage.width, height: baseImage.height))
            guard !segments.isEmpty else {
                endImageTranslationRun(runID, feedback: L("没有识别到文字"))
                return
            }
            let plan = ImageTranslationPlanner.plan(segments, preferredTarget: preferredTarget)
            guard !plan.isEmpty else {
                endImageTranslationRun(runID, feedback: L("图片中的文字无需翻译"))
                return
            }
            let language = plan.target
            let createdSession = await Task.detached(priority: .userInitiated) {
                ImageTranslationRenderer.ProgressiveSession(
                    image: baseImage, segments: segments, language: language
                )
            }.value
            guard let progressiveSession = createdSession else {
                throw ImageTranslationFailure.render
            }
            try ensureImageTranslationRun(runID)
            let coordinator = ImageTranslationProgressCoordinator(session: progressiveSession)
            var translations: [Int: String] = [:]

            let applySegment: @Sendable (Int, String) async -> Void = { [weak self] index, text in
                guard let rendered = await coordinator.apply(index: index, translation: text) else { return }
                await MainActor.run { [weak self] in
                    guard let self, self.imageTranslationRunID == runID else { return }
                    guard self.image === base || self.image === self.imageTranslation?.translated else { return }
                    let partial = NSImage(cgImage: rendered, size: base.size)
                    let isDraft = self.draftImage != nil
                    // Store result before replacing image so `image.didSet` keeps it.
                    self.imageTranslation = ImageTranslationResult(original: base, translated: partial)
                    self.image = partial
                    if isDraft { self.draftImage = partial }
                }
            }

            switch provider {
            case .ai:
                let items = plan.groups.flatMap(\.indices).sorted()
                    .map { ImageTranslationItem(index: $0, text: segments[$0].text) }
                let output = try await ImageTranslationAI.translate(
                    items, source: plan.groups.count == 1 ? plan.groups[0].source : "auto", target: plan.target,
                    configuration: configuration, apiKey: apiKey, service: imageTranslationService,
                    onSegment: applySegment)
                try ensureImageTranslationRun(runID)
                applyDetectedAIAPI(output.api)
                translations = output.translations
            case .google:
                let items = plan.groups.flatMap(\.indices).sorted()
                    .map { (index: $0, text: segments[$0].text) }
                let source = plan.groups.count == 1 ? plan.groups[0].source : "auto"
                translations = try await googleTranslationService.translateProgressively(
                    items, source: source, target: plan.target, onItem: applySegment
                )
                try ensureImageTranslationRun(runID)
            case .youdao:
                let items = plan.groups.flatMap(\.indices).sorted()
                    .map { (index: $0, text: segments[$0].text) }
                let source = plan.groups.count == 1 ? plan.groups[0].source : "auto"
                translations = try await youdaoTranslationService.translateProgressively(
                    items, source: source, target: plan.target, credentials: youdaoCredentials, onItem: applySegment
                )
                try ensureImageTranslationRun(runID)
            case .baidu:
                let items = plan.groups.flatMap(\.indices).sorted()
                    .map { (index: $0, text: segments[$0].text) }
                let source = plan.groups.count == 1 ? plan.groups[0].source : "auto"
                translations = try await baiduTranslationService.translateProgressively(
                    items, source: source, target: plan.target, credentials: baiduCredentials, onItem: applySegment
                )
                try ensureImageTranslationRun(runID)
            case .tencent:
                let items = plan.groups.flatMap(\.indices).sorted()
                    .map { (index: $0, text: segments[$0].text) }
                let source = plan.groups.count == 1 ? plan.groups[0].source : "auto"
                translations = try await tencentTranslationService.translateProgressively(
                    items, source: source, target: plan.target, credentials: tencentCredentials, onItem: applySegment
                )
                try ensureImageTranslationRun(runID)
            case .apple:
                // Apple Translation takes one source language per session.
                var failure: Error?
                for group in plan.groups {
                    let batch = ImageTranslationAppleBatch(
                        hostID: hostID, source: group.source, target: plan.target,
                        items: group.indices.map { ImageTranslationItem(index: $0, text: segments[$0].text) })
                    do {
                        translations.merge(try await translateAppleBatch(batch, runID: runID, onSegment: applySegment)) { $1 }
                    } catch {
                        try ensureImageTranslationRun(runID)
                        if error is CancellationError { throw error }
                        failure = error
                    }
                }
                if translations.isEmpty, let failure { throw failure }
            }
            let patches = translations.keys.sorted().compactMap { index -> ImageTranslationPatch? in
                guard segments.indices.contains(index),
                      let text = translations[index]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !text.isEmpty, text != segments[index].text else { return nil }
                return ImageTranslationPatch(segment: segments[index], translation: text)
            }
            guard !patches.isEmpty else { throw ImageTranslationFailure.noTranslation }
            let rendered = await coordinator.finish(translations: translations)
            try ensureImageTranslationRun(runID)
            guard let rendered else { throw ImageTranslationFailure.render }
            guard image === base || image === imageTranslation?.translated else {
                endImageTranslationRun(runID, feedback: nil)
                return
            }
            let translated = NSImage(cgImage: rendered, size: base.size)
            let isDraft = draftImage != nil
            endImageTranslationRun(runID, feedback: nil)
            // Store the result before swapping the image so didSet keeps it.
            imageTranslation = ImageTranslationResult(original: base, translated: translated)
            image = translated
            if isDraft { draftImage = translated }
            sourceText = segments.map(\.text).joined(separator: "\n")
            translatedText = segments.indices.map { translations[$0] ?? segments[$0].text }
                .joined(separator: "\n")
            sourceLanguage = plan.primarySource
            targetLanguage = plan.target
            persistCurrent()
        } catch {
            guard imageTranslationRunID == runID else { return }
            endImageTranslationRun(runID, feedback: Self.imageTranslationMessage(for: error))
        }
    }

    private func translateAppleBatch(_ batch: ImageTranslationAppleBatch, runID: UUID,
                                     onSegment: @escaping @Sendable (Int, String) async -> Void) async throws -> [Int: String] {
        do {
            let direct = try await AppleImageTranslation.$onSegmentTranslated.withValue(onSegment) {
                try await translateInstalledAppleBatch(batch)
            }
            if let translations = direct { return translations }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Let the toolbar's session try; it can also offer a download.
        }
        try ensureImageTranslationRun(runID)
        return try await withCheckedThrowingContinuation { continuation in
            imageTranslationSegmentHandler = { index, text in
                Task { await onSegment(index, text) }
            }
            imageTranslationContinuation = continuation
            imageTranslationBatch = batch
        }
    }

    private func ensureImageTranslationRun(_ runID: UUID) throws {
        guard imageTranslationRunID == runID else { throw CancellationError() }
    }

    private func endImageTranslationRun(_ runID: UUID, feedback: String?) {
        guard imageTranslationRunID == runID else { return }
        clearImageTranslationRun(cancel: false)
        if let feedback { showImageTranslationFeedback(feedback) }
    }

    /// Ends the run; `cancel` also stops the work still in flight.
    private func clearImageTranslationRun(cancel: Bool) {
        guard imageTranslationRunID != nil else { return }
        imageTranslationRunID = nil
        isTranslatingImage = false
        if cancel { imageTranslationTask?.cancel() }
        imageTranslationTask = nil
        imageTranslationWatchdog?.cancel()
        imageTranslationWatchdog = nil
        imageTranslationBatch = nil
        imageTranslationSegmentHandler = nil
        if let continuation = imageTranslationContinuation {
            imageTranslationContinuation = nil
            continuation.resume(throwing: CancellationError())
        }
        if activity == Self.imageTranslationActivity { activity = nil }
    }

    /// Stops a run and its message when the image or editor goes away.
    private func stopImageTranslation() {
        clearImageTranslationRun(cancel: true)
        clearImageTranslationFeedback()
    }

    /// Text recognition and text translation read the original image.
    private func restoreOriginalImage() {
        guard let result = imageTranslation else { return }
        let isDraft = draftImage != nil
        imageTranslation = nil
        if image === result.translated { image = result.original }
        if isDraft, draftImage === result.translated { draftImage = result.original }
    }

    private func showImageTranslationFeedback(_ message: String) {
        imageTranslationFeedbackTask?.cancel()
        imageTranslationFeedback = message
        imageTranslationFeedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
            self?.imageTranslationFeedback = nil
        }
    }

    private func clearImageTranslationFeedback() {
        imageTranslationFeedbackTask?.cancel()
        imageTranslationFeedbackTask = nil
        if imageTranslationFeedback != nil { imageTranslationFeedback = nil }
    }

    private static func imageTranslationMessage(for error: Error) -> String? {
        if error is CancellationError { return nil }
        let cocoaError = error as NSError
        if cocoaError.domain == NSCocoaErrorDomain && cocoaError.code == NSUserCancelledError { return nil }
        if let failure = error as? ImageTranslationFailure { return failure.localizedDescription }
        // The message is one line over the toolbar.
        let message = L("原图翻译失败") + "：" + error.localizedDescription
        return message.count > 100 ? String(message.prefix(99)) + "…" : message
    }

    func resetViewport() {
        zoomFactor = 1
        viewportResetID = UUID()
    }

    func captureScrolling(_ mode: ScrollCaptureMode) {
        guard !isBusy || isRecognizing || translationJob != nil else { return }
        if isRecognizing { cancelRecognition() }
        if translationJob != nil { cancelTranslation() }
        persistCurrent()
        beginScrollCapture?(mode, captureRect)
    }

    func capture(translate: Bool = false) {
        guard !isBusy || isRecognizing || isTranslatingImage || translationJob != nil else { return }
        if isRecognizing { cancelRecognition() }
        if translationJob != nil { cancelTranslation() }
        stopImageTranslation()
        // Legacy preflight can report false even when the System Settings switch is on.
        // Let ScreenCaptureKit attempt the user-requested capture and report actual denial.
        // Preserve the current document until a new capture succeeds.
        persistCurrent()
        errorMessage = nil
        activity = "正在截图 · 拖动选择区域，Esc 取消"
        beginSelection?(translate)
    }

    func captureForOCR(copyToClipboardOnly: Bool = false) {
        guard !isBusy || isRecognizing || isTranslatingImage || translationJob != nil else { return }
        if isRecognizing { cancelRecognition() }
        if translationJob != nil { cancelTranslation() }
        stopImageTranslation()
        persistCurrent()
        errorMessage = nil
        activity = "正在截图识别文字 · 拖动选择区域，Esc 取消"
        if copyToClipboardOnly, let beginSilentOCRSelection {
            beginSilentOCRSelection()
        } else {
            beginOCRSelection?()
        }
    }

    func presentPermissionHelp() {
        showsSettings = true
        showsPermissionHelp = true
        showWindow?()
    }

    func requestPermission() {
        // Trigger the native macOS permission dialog first so the user can
        // click "Open System Settings" on the system prompt instead of having
        // System Settings jump ahead of the prompt.
        if screenPermission.authorize() { showsPermissionHelp = false }
        notice = screenPermission.detail
    }

    func checkPermission() {
        refreshPermissionStatus()
        notice = screenPermission.detail
    }

    func refreshPermissionStatus() {
        if screenPermission.refresh() { showsPermissionHelp = false }
    }

    func openPermissionSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"),
              NSWorkspace.shared.open(url) else {
            errorMessage = "无法打开系统设置。请手动前往“隐私与安全性 → 屏幕与系统音频录制”。"
            return
        }
    }

    func captureFailed(_ error: Error) {
        activity = nil
        if ScreenCaptureService.isPermissionError(error) {
            screenPermission.captureDenied()
            // Do not throw a blocking authorization sheet on every transient
            // ScreenCaptureKit failure. The system switch may already be on;
            // show the settings window with a retry hint instead.
            errorMessage = screenPermission.refresh()
                ? "屏幕访问暂时不可用，请再试一次。"
                : "屏幕访问尚未生效。请在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中确认 Trove 已开启，然后重启 Trove。"
            showWindow?()
        } else {
            errorMessage = "截图失败：\(error.localizedDescription)"
            showWindow?()
        }
    }

    func recognize(thenTranslate: Bool = false) {
        runOCR(mode: .text, thenTranslate: thenTranslate)
    }

    func recognizeCurrentMode() {
        runOCR(mode: ocrMode, thenTranslate: false)
    }

    func switchOCRMode(_ mode: OCRMode) {
        guard ocrMode != mode else { return }
        ocrMode = mode
        guard image != nil, !isBusy else { return }
        runOCR(mode: mode, thenTranslate: false)
    }

    private func runOCR(mode: OCRMode, thenTranslate: Bool) {
        guard !isBusy, let cg = renderedImage()?.cgImageValue else { return }
        let id = UUID()
        ocrID = id
        ocrTable = nil
        ocrFormula = ""
        activity = mode == .text ? "正在设备上识别文字…" :
            (mode == .table ? "正在识别表格结构…" : "正在识别公式…")
        ocrTask = Task {
            do {
                let result: String
                switch mode {
                case .text:
                    result = try await recognizeImage(cg)
                case .table:
                    let table = try await OCRTools.table(in: cg)
                    guard ocrID == id else { return }
                    ocrTable = table
                    result = table.markdown
                case .formula:
                    let latex = try await OCRTools.formula(in: cg)
                    guard ocrID == id else { return }
                    ocrFormula = latex
                    result = latex
                }
                guard ocrID == id else { return }
                ocrWatchdog?.cancel()
                ocrWatchdog = nil
                ocrTask = nil
                ocrID = nil
                hasCompletedOCR = true
                if mode == .text { sourceText = result }
                if mode == .table, result.isEmpty { ocrTable = nil }
                if mode == .formula { ocrFormula = result }
                activity = nil
                notice = result.isEmpty
                    ? "没有识别到内容。可以换一张更清晰的图片，或直接输入原文。"
                    : "识别完成 · \(result.count) 个字符"
                if mode == .text { persistCurrent() }
                if thenTranslate && !result.isEmpty { requestTranslation() }
            } catch {
                guard ocrID == id else { return }
                ocrWatchdog?.cancel()
                ocrWatchdog = nil
                ocrTask = nil
                ocrID = nil
                activity = nil
                errorMessage = "\(mode.title)失败：\(error.localizedDescription)"
            }
        }
        let isInitialRecognition = !hasCompletedOCR
        let timeout = isInitialRecognition ? ocrTiming.initialTimeout : ocrTiming.subsequentTimeout
        let deadline = ContinuousClock.now.advanced(by: timeout)
        let modeTitle = mode.title
        ocrWatchdog = Task {
            do {
                if isInitialRecognition && ocrTiming.preparationNoticeDelay < timeout {
                    try await Task.sleep(for: ocrTiming.preparationNoticeDelay)
                    guard ocrID == id else { return }
                    activity = "首次\(modeTitle)仍在进行，请稍候；可取消或开始新截图。"
                }
                try await Task.sleep(until: deadline, clock: .continuous)
            } catch { return }
            guard ocrID == id else { return }
            cancelRecognition()
            errorMessage = "\(modeTitle)耗时过长，已停止等待。可以重试或换一张较小的图片，也可以直接粘贴原文进行翻译。"
        }
    }

    var isRecognizing: Bool { ocrID != nil && activity != nil }

    func cancelRecognition() {
        guard ocrID != nil else { return }
        ocrID = nil
        ocrWatchdog?.cancel()
        ocrTask?.cancel()
        ocrWatchdog = nil
        ocrTask = nil
        activity = nil
        errorMessage = nil
        notice = "已取消文字识别。"
    }

    func requestTranslation() {
        guard canTranslate else { return }
        // An earlier failed attempt must not keep its alert on screen after a
        // successful retry with another provider.
        errorMessage = nil
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        if editorMode != .text { presentTextWorkspace(.text) }
        var source = sourceLanguage
        if source == "auto" {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(text)
            source = recognizer.dominantLanguage?.rawValue ?? "auto"
            sourceLanguage = source
            if preferences.object(forKey: "translation.targetLanguage") == nil
                || preferences.string(forKey: "translation.targetLanguage") == "system" {
                targetLanguage = source.hasPrefix("zh") ? "en" : LanguageChoice.resolveTarget("system")
            }
        }
        let target = targetLanguage
        let sourceBase = source.split(separator: "-").first
        let targetBase = target.split(separator: "-").first
        if sourceBase == targetBase && source != "auto" {
            errorMessage = "检测到原文与目标语言相同。请调整语言；这个初版不提供简繁转换。"
            return
        }
        let provider = translationProvider
        switch provider {
        case .ai:
            guard aiConfiguration.isConfigured else {
                errorMessage = "请先在设置中填写 AI 接口地址和模型名称。"
                return
            }
            guard aiReady else {
                errorMessage = "请先在设置中填写 AI 服务的 API Key。"
                return
            }
        case .youdao:
            guard youdaoReady else {
                errorMessage = L("请先在设置中填写有道翻译的 AppKey 和 AppSecret。")
                return
            }
        case .baidu:
            guard baiduReady else {
                errorMessage = L("请先在设置中填写百度翻译的 AppID 和密钥。")
                return
            }
        case .tencent:
            guard tencentReady else {
                errorMessage = L("请先在设置中填写腾讯翻译的 SecretId 和 SecretKey。")
                return
            }
        case .google, .apple:
            break
        }
        switch provider {
        case .google:
            activity = L("正在使用谷歌翻译…")
        case .youdao:
            activity = L("正在使用有道翻译…")
        case .baidu:
            activity = L("正在使用百度翻译…")
        case .tencent:
            activity = L("正在使用腾讯翻译…")
        case .ai:
            activity = "正在使用 \(aiAPI.title) 翻译 · \(aiModel)"
        case .apple:
            activity = "正在翻译 · 首次使用可能需要下载语言包"
        }
        let job = TranslationJob(documentID: selectedID, text: text,
                                 source: source, target: target, provider: provider)
        translationJob = job
        translationWatchdog = Task {
            do { try await Task.sleep(for: .seconds(120)) } catch { return }
            guard translationJob?.id == job.id else { return }
            cancelTranslation()
            switch job.provider {
            case .google:
                errorMessage = L("谷歌翻译等待超时。请检查网络连接或代理设置后重试。")
            case .youdao:
                errorMessage = L("有道翻译等待超时。请检查网络连接后重试。")
            case .baidu:
                errorMessage = L("百度翻译等待超时。请检查网络连接后重试。")
            case .tencent:
                errorMessage = L("腾讯翻译等待超时。请检查网络连接后重试。")
            case .ai:
                errorMessage = "AI 翻译等待超时。请检查网络、接口地址和模型状态后重试。"
            case .apple:
                errorMessage = "系统翻译服务等待超时。若正在下载语言包，请等待下载完成后重试。"
            }
        }
        switch provider {
        case .ai:
            startAITranslation(job)
        case .google:
            startGoogleTranslation(job)
        case .youdao, .baidu, .tencent:
            startOnlineProviderTranslation(job)
        case .apple:
            break
        }
    }

    private func startOnlineProviderTranslation(_ job: TranslationJob) {
        aiTranslationTask?.cancel()
        let youdaoCreds = youdaoCredentials
        let baiduCreds = baiduCredentials
        let tencentCreds = tencentCredentials
        let youdaoService = youdaoTranslationService
        let baiduService = baiduTranslationService
        let tencentService = tencentTranslationService
        aiTranslationTask = Task { [weak self] in
            do {
                let translated: String
                switch job.provider {
                case .youdao:
                    translated = try await youdaoService.translate(text: job.text, source: job.source, target: job.target, credentials: youdaoCreds)
                case .baidu:
                    translated = try await baiduService.translate(text: job.text, source: job.source, target: job.target, credentials: baiduCreds)
                case .tencent:
                    translated = try await tencentService.translate(text: job.text, source: job.source, target: job.target, credentials: tencentCreds)
                default:
                    return
                }
                guard !Task.isCancelled else { return }
                self?.finishTranslation(job, text: translated)
            } catch {
                guard !Task.isCancelled else { return }
                self?.failTranslation(job, error: error)
            }
        }
    }

    private func startGoogleTranslation(_ job: TranslationJob) {
        aiTranslationTask?.cancel()
        let service = googleTranslationService
        aiTranslationTask = Task { [weak self] in
            do {
                let translated = try await service.translate(
                    text: job.text,
                    source: job.source,
                    target: job.target
                )
                guard !Task.isCancelled else { return }
                self?.finishTranslation(job, text: translated)
            } catch {
                guard !Task.isCancelled else { return }
                self?.failTranslation(job, error: error)
            }
        }
    }

    private func startAITranslation(_ job: TranslationJob) {
        aiTranslationTask?.cancel()
        let configuration = aiConfiguration
        let apiKey = aiAPIKey
        aiTranslationTask = Task { [weak self] in
            do {
                let result = try await AITranslationService().translateWithProtocolFallback(
                    text: job.text,
                    source: job.source,
                    target: job.target,
                    configuration: configuration,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                self?.applyDetectedAIAPI(result.api)
                self?.finishTranslation(job, text: result.text)
                if result.usedFallback {
                    self?.notice = "翻译完成 · 已自动切换到 \(result.api.title)"
                }
            } catch {
                guard !Task.isCancelled else { return }
                self?.failTranslation(job, error: error)
            }
        }
    }

    func finishTranslation(_ job: TranslationJob, text: String) {
        guard translationJob?.id == job.id else { return }
        translationWatchdog?.cancel()
        translatedText = text
        activity = nil
        translationJob = nil
        aiTranslationTask = nil
        errorMessage = nil
        switch job.provider {
        case .google:
            notice = L("翻译完成 · 由谷歌翻译处理")
        case .youdao:
            notice = L("翻译完成 · 由有道翻译处理")
        case .baidu:
            notice = L("翻译完成 · 由百度翻译处理")
        case .tencent:
            notice = L("翻译完成 · 由腾讯翻译处理")
        case .ai:
            notice = "翻译完成 · 由已配置的 AI 服务处理"
        case .apple:
            notice = "翻译完成 · 由 Apple 翻译在设备上处理"
        }
        persistCurrent()
    }

    func failTranslation(_ job: TranslationJob, error: Error) {
        guard translationJob?.id == job.id else { return }
        translationWatchdog?.cancel()
        activity = nil
        translationJob = nil
        aiTranslationTask = nil
        let cocoaError = error as NSError
        if error is CancellationError || (cocoaError.domain == NSCocoaErrorDomain && cocoaError.code == NSUserCancelledError) {
            notice = "翻译已取消。"
        } else {
            switch job.provider {
            case .google:
                errorMessage = "\(L("谷歌翻译未完成："))\(error.localizedDescription)\n\(L("请检查网络连接或系统代理设置后重试。"))"
            case .youdao:
                errorMessage = "\(L("有道翻译未完成："))\(error.localizedDescription)"
            case .baidu:
                errorMessage = "\(L("百度翻译未完成："))\(error.localizedDescription)"
            case .tencent:
                errorMessage = "\(L("腾讯翻译未完成："))\(error.localizedDescription)"
            case .ai:
                errorMessage = "AI 翻译未完成：\(error.localizedDescription)\n请检查接口地址、模型、API Key 和网络连接。"
            case .apple:
                errorMessage = "翻译未完成：\(error.localizedDescription)\n首次使用请联网下载语言包，并确认系统支持所选语言。"
            }
        }
    }

    func cancelTranslation() {
        translationWatchdog?.cancel()
        aiTranslationTask?.cancel()
        aiTranslationTask = nil
        translationJob = nil
        activity = nil
        errorMessage = nil
        notice = "已取消翻译。"
    }

    func testAITranslation() {
        guard !aiTesting else { return }
        guard aiConfiguration.isConfigured else {
            aiTestMessage = "请先填写接口地址和模型名称。"
            return
        }
        guard aiReady else {
            aiTestMessage = "请先填写 API Key。"
            return
        }
        aiTesting = true
        aiTestMessage = "正在连接 AI 服务…"
        let configuration = aiConfiguration
        let apiKey = aiAPIKey
        aiTestTask?.cancel()
        aiTestTask = Task { [weak self] in
            do {
                let result = try await AITranslationService().translateWithProtocolFallback(
                    text: "Hello",
                    source: "en",
                    target: "zh-Hans",
                    configuration: configuration,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                self?.applyDetectedAIAPI(result.api)
                self?.aiTesting = false
                let prefix = result.usedFallback ? "已自动切换为 \(result.api.title) · " : ""
                self?.aiTestMessage = "\(prefix)连接成功 · 返回“\(result.text.prefix(24))”"
            } catch {
                guard !Task.isCancelled else { return }
                self?.aiTesting = false
                self?.aiTestMessage = error.localizedDescription
            }
        }
    }

    func testGoogleTranslation() {
        guard !googleTesting else { return }
        googleTesting = true
        googleTestMessage = L("正在连接谷歌翻译…")
        let service = googleTranslationService
        googleTestTask?.cancel()
        googleTestTask = Task { [weak self] in
            do {
                let translated = try await service.translate(
                    text: "Hello",
                    source: "en",
                    target: "zh-Hans"
                )
                guard !Task.isCancelled else { return }
                self?.googleTesting = false
                self?.googleTestMessage = "\(L("连接成功 · 返回"))“\(translated.prefix(24))”"
            } catch {
                guard !Task.isCancelled else { return }
                self?.googleTesting = false
                self?.googleTestMessage = error.localizedDescription
            }
        }
    }

    func testYoudaoTranslation() {
        guard !youdaoTesting else { return }
        let creds = youdaoCredentials
        guard creds.isConfigured else {
            youdaoTestMessage = L("请先填写 AppKey 和 AppSecret。")
            return
        }
        youdaoTesting = true
        youdaoTestMessage = L("正在连接有道翻译…")
        let service = youdaoTranslationService
        youdaoTestTask?.cancel()
        youdaoTestTask = Task { [weak self] in
            do {
                let translated = try await service.translate(text: "Hello", source: "en", target: "zh-Hans", credentials: creds)
                guard !Task.isCancelled else { return }
                self?.youdaoTesting = false
                self?.youdaoTestMessage = "\(L("连接成功 · 返回"))“\(translated.prefix(24))”"
            } catch {
                guard !Task.isCancelled else { return }
                self?.youdaoTesting = false
                self?.youdaoTestMessage = error.localizedDescription
            }
        }
    }

    func testBaiduTranslation() {
        guard !baiduTesting else { return }
        let creds = baiduCredentials
        guard creds.isConfigured else {
            baiduTestMessage = L("请先填写 AppID 和密钥。")
            return
        }
        baiduTesting = true
        baiduTestMessage = L("正在连接百度翻译…")
        let service = baiduTranslationService
        baiduTestTask?.cancel()
        baiduTestTask = Task { [weak self] in
            do {
                let translated = try await service.translate(text: "Hello", source: "en", target: "zh-Hans", credentials: creds)
                guard !Task.isCancelled else { return }
                self?.baiduTesting = false
                self?.baiduTestMessage = "\(L("连接成功 · 返回"))“\(translated.prefix(24))”"
            } catch {
                guard !Task.isCancelled else { return }
                self?.baiduTesting = false
                self?.baiduTestMessage = error.localizedDescription
            }
        }
    }

    func testTencentTranslation() {
        guard !tencentTesting else { return }
        let creds = tencentCredentials
        guard creds.isConfigured else {
            tencentTestMessage = L("请先填写 SecretId 和 SecretKey。")
            return
        }
        tencentTesting = true
        tencentTestMessage = L("正在连接腾讯翻译…")
        let service = tencentTranslationService
        tencentTestTask?.cancel()
        tencentTestTask = Task { [weak self] in
            do {
                let translated = try await service.translate(text: "Hello", source: "en", target: "zh-Hans", credentials: creds)
                guard !Task.isCancelled else { return }
                self?.tencentTesting = false
                self?.tencentTestMessage = "\(L("连接成功 · 返回"))“\(translated.prefix(24))”"
            } catch {
                guard !Task.isCancelled else { return }
                self?.tencentTesting = false
                self?.tencentTestMessage = error.localizedDescription
            }
        }
    }

    func fetchAIModels() {
        guard !aiModelFetching else { return }
        let configuration = aiConfiguration
        let apiKey = aiAPIKey
        guard !configuration.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            aiModelFetchMessage = "请先填写接口地址。"
            return
        }
        guard configuration.allowsEmptyAPIKey ||
                !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            aiModelFetchMessage = "请先填写 API Key。"
            return
        }

        aiModelFetching = true
        aiModelFetchMessage = "正在获取模型列表…"
        aiModelFetchTask?.cancel()
        aiModelFetchTask = Task { [weak self] in
            do {
                let models = try await AITranslationService().fetchModels(
                    configuration: configuration,
                    apiKey: apiKey
                )
                guard !Task.isCancelled else { return }
                self?.aiModels = models
                self?.aiModelFetching = false
                if self?.aiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true,
                   let first = models.first {
                    self?.aiModel = first.id
                }
                self?.aiModelFetchMessage = "已获取 \(models.count) 个模型，可从右侧列表选择。"
            } catch {
                guard !Task.isCancelled else { return }
                self?.aiModels = []
                self?.aiModelFetching = false
                self?.aiModelFetchMessage = error.localizedDescription
            }
        }
    }

    private func resetAIModelDiscovery() {
        aiModelFetchTask?.cancel()
        aiModelFetchTask = nil
        aiModelFetching = false
        aiModels = []
        aiModelFetchMessage = nil
    }

    func sourceEdited(_ value: String) {
        sourceText = value
        translatedText = ""
        persistCurrent()
    }

    func mergeSourceLineBreaks() {
        let merged = OCRTools.mergeLineBreaks(sourceText)
        guard merged != sourceText else { return }
        sourceEdited(merged)
    }

    func languageEdited(source: String? = nil, target: String? = nil) {
        if let source { sourceLanguage = source }
        if let target { targetLanguage = target }
        translatedText = ""
        persistCurrent()
    }

    func swapTranslationLanguages() {
        guard editorMode == .text else { return }
        let hadTranslation = !translatedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        var effectiveSource = sourceLanguage
        if effectiveSource == "auto" {
            let recognizer = NLLanguageRecognizer()
            recognizer.processString(sourceText)
            effectiveSource = recognizer.dominantLanguage?.rawValue ?? "en"
        }
        if effectiveSource.hasPrefix("zh-Hant") {
            effectiveSource = "zh-Hant"
        } else if effectiveSource.hasPrefix("zh") {
            effectiveSource = "zh-Hans"
        } else if let matched = LanguageChoice.targets.first(where: {
            effectiveSource == $0.id || effectiveSource.hasPrefix("\($0.id)-")
        }) {
            effectiveSource = matched.id
        } else {
            effectiveSource = "en"
        }
        let previousTarget = targetLanguage
        sourceLanguage = previousTarget
        targetLanguage = effectiveSource == previousTarget
            ? (previousTarget.hasPrefix("zh") ? "en" : "zh-Hans")
            : effectiveSource
        translatedText = ""
        persistCurrent()
        if hadTranslation && canTranslate {
            requestTranslation()
        }
    }

    func addMark(_ mark: Mark) {
        undoMarks.append(marks)
        marks.append(mark)
        redoMarks = []
        if mark.tool == .number, let value = Int(mark.text ?? "") {
            nextNumberValue = min(AnnotationSizeMetrics.numberValueRange.upperBound,
                                  max(AnnotationSizeMetrics.numberValueRange.lowerBound, value + 1))
        }
        persistCurrent()
    }

    func beginEditingMark(_ id: UUID) {
        guard marks.contains(where: { $0.id == id }) else { return }
        undoMarks.append(marks)
        redoMarks = []
    }

    func updateMark(_ mark: Mark) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }) else { return }
        marks[index] = mark
    }

    func finishEditingMark() {
        persistCurrent()
    }

    func deleteMark(_ id: UUID) {
        guard let index = marks.firstIndex(where: { $0.id == id }) else { return }
        undoMarks.append(marks)
        marks.remove(at: index)
        redoMarks = []
        persistCurrent()
    }

    /// Registers how to commit the value a toolbar field is holding, or
    /// removes it (nil) once the field commits or cancels on its own.
    func setPendingToolbarEdit(_ commit: (() -> Void)?, for field: UUID) {
        pendingToolbarEdits[field] = commit
    }

    /// Commits every value still being typed in the toolbar into the model.
    func finishPendingToolbarEdits() {
        guard !pendingToolbarEdits.isEmpty else { return }
        let commits = Array(pendingToolbarEdits.values)
        pendingToolbarEdits.removeAll()
        commits.forEach { $0() }
    }

    /// Mirrors a selected mark's style in the toolbar so its controls show, and
    /// then edit, that mark. While drawing, the active tool follows the
    /// selection the way CleanShot X and Snipaste do.
    func adoptStyle(of mark: Mark, imagePointSize size: CGSize) {
        let shortestSide = min(size.width, size.height)
        if mark.tool.usesColor, markColor.uppercased() != mark.colorHex.uppercased() {
            markColor = mark.colorHex
        }
        if mark.tool == .rectangle || mark.tool == .ellipse, fillShapes != (mark.filled == true) {
            fillShapes = mark.filled == true
        }
        if mark.tool.usesStroke, let width = mark.lineWidth {
            let points = AnnotationSizeMetrics.points(fromFraction: width, base: shortestSide,
                                                      within: AnnotationSizeMetrics.lineWidthRange)
            if markLineWidthPoints != points { markLineWidthPoints = points }
        }
        if mark.tool == .number {
            if let numberSize = mark.numberSize {
                let points = AnnotationSizeMetrics.points(fromFraction: numberSize, base: shortestSide,
                                                          within: AnnotationSizeMetrics.numberSizeRange)
                if numberSizePoints != points { numberSizePoints = points }
            }
            if let value = Int(mark.text ?? "") {
                let clamped = min(AnnotationSizeMetrics.numberValueRange.upperBound,
                                  max(AnnotationSizeMetrics.numberValueRange.lowerBound, value))
                if nextNumberValue != clamped { nextNumberValue = clamped }
            }
        }
        if mark.tool == .arrow, arrowDoubleHeaded != (mark.arrowDoubleHeaded == true) {
            arrowDoubleHeaded = mark.arrowDoubleHeaded == true
        }
        if mark.tool == .text {
            if let fontSize = mark.fontSize {
                let points = AnnotationSizeMetrics.points(fromFraction: fontSize, base: size.height,
                                                          within: AnnotationSizeMetrics.textSizeRange)
                if textFontSize != points { textFontSize = points }
            }
            let presentation = mark.textPresentation ?? .plain
            if textPresentation != presentation { textPresentation = presentation }
        }
        if mark.tool == .mosaic {
            let style = mark.maskStyle ?? .pixel
            if maskStyle != style { maskStyle = style }
            if let maskSize = mark.maskSize {
                let points = AnnotationSizeMetrics.points(fromFraction: maskSize, base: shortestSide,
                                                          within: AnnotationSizeMetrics.maskSizeRange)
                if maskSizePoints != points { maskSizePoints = points }
            }
        }
        if tool != .pointer, tool != .picker, tool != mark.tool,
           ![.pointer, .picker, .spotlight].contains(mark.tool) {
            tool = mark.tool
        }
    }

    /// The eyedropper returns to the tool it was opened from, so the picked
    /// color can be used (or applied to the selected mark) without re-choosing it.
    func applyPickedColor(_ hex: String) {
        markColor = hex
        tool = toolBeforePicker == .picker ? .pointer : toolBeforePicker
    }

    /// The text size ladder ⌘+ / ⌘− and the wheel walk (as in Kitty Tools):
    /// whole steps that read well at every size instead of ±1 pt.
    static let textFontSizeSteps: [Double] = [12, 14, 16, 20, 24, 32, 40, 56, 72]

    func stepTextFontSize(_ step: Int) {
        let range = AnnotationSizeMetrics.textSizeRange
        let current = textFontSize
        let next: Double
        if step > 0 {
            next = Self.textFontSizeSteps.first { $0 > current } ?? range.upperBound
        } else {
            next = Self.textFontSizeSteps.last { $0 < current } ?? range.lowerBound
        }
        if next != current { textFontSize = next }
    }

    func undo() {
        guard !isBusy, let previous = undoMarks.popLast() else { return }
        redoMarks.append(marks)
        marks = previous
        persistCurrent()
    }

    var canUndo: Bool { !undoMarks.isEmpty && !isBusy }

    func redo() {
        guard !isBusy, let next = redoMarks.popLast() else { return }
        undoMarks.append(marks)
        marks = next
        persistCurrent()
    }

    var canRedo: Bool { !redoMarks.isEmpty && !isBusy }

    func clearMarks() {
        guard !marks.isEmpty else { return }
        undoMarks.append(marks)
        redoMarks = []
        marks = []
        persistCurrent()
    }

    func renderedImage() -> NSImage? {
        guard let image else { return nil }
        // Long captures and unannotated screenshots need no second full-size copy.
        guard !marks.isEmpty else { return image }
        return ImageRenderer.render(image, marks: marks)
    }

    func copyImage() {
        if draftImage != nil {
            confirmDraft()
            return
        }
        guard let output = renderedImage() else { return }
        do { try publishImage(output); notice = "已复制图片（包含标注和遮盖）" }
        catch { errorMessage = "复制失败：\(error.localizedDescription)" }
    }

    func copyText(_ text: String, closeAfterCopy: Bool = false) {
        guard !text.isEmpty else { return }
        do {
            try publishText(text)
            if closeAfterCopy { closeEditor() }
            else { notice = "已复制文字" }
        }
        catch { errorMessage = "复制失败：\(error.localizedDescription)" }
    }

    func exportImage() {
        if draftImage != nil {
            notice = "点击 ✅ 复制图片；需要文件时可从截图历史单独导出。"
            return
        }
        guard let output = renderedImage(), let data = output.pngData else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let title = (currentRecord?.title ?? "Trove")
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(title).png"
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                Task { @MainActor in self?.notice = "已导出 \(url.lastPathComponent)" }
            } catch {
                Task { @MainActor in self?.errorMessage = "导出失败：\(error.localizedDescription)" }
            }
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func requestPin() {
        finishPendingAnnotation?()
        stopImageTranslation()
        guard let output = renderedImage(), let pinImage else { return }
        // Read the on-screen area before discarding the draft clears it.
        let pinRect = draftImage != nil ? captureRect : nil
        let wasDraft = draftImage != nil
        if wasDraft { discardDraft(restoreFocus: false) }
        // Create the pinned panel after dismissing the editor so the panel
        // receives key focus and can handle Esc immediately.
        pinImage(output, pinRect)
        if wasDraft { notice = "已钉住到桌面" }
    }

    func delete(_ record: CaptureRecord) {
        guard !isBusy, let store else { return }
        do {
            let updated = records.filter { $0.id != record.id }
            try store.save(updated)
            records = updated
            if selectedID == record.id {
                selectedID = nil
                image = nil
                sourceText = ""
                translatedText = ""
                marks = []
                undoMarks = []
                redoMarks = []
            }
            try store.removeImage(record)
        } catch { errorMessage = "删除失败：\(error.localizedDescription)" }
    }

    func clearHistory() {
        guard !isBusy, let store else { return }
        do {
            let old = records
            try store.save([])
            records = []
            selectedID = nil
            image = nil
            sourceText = ""
            translatedText = ""
            marks = []
            undoMarks = []
            redoMarks = []
            for record in old { try store.removeImage(record) }
            notice = "本地截图历史已清空。"
        } catch { errorMessage = "清理失败：\(error.localizedDescription)" }
    }

    static let defaultCacheRetentionDays = 3
    static let cacheRetentionDayRange = 1...365
    static let cacheRetentionOptions = [1, 3, 7, 15, 30, 45]

    static func clampedCacheRetentionDays(_ days: Int) -> Int {
        min(max(days, cacheRetentionDayRange.lowerBound), cacheRetentionDayRange.upperBound)
    }

    private func screenshotRetentionCutoff(now: Date = Date()) -> Date {
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        return calendar.date(byAdding: .day, value: -(cacheRetentionDays - 1), to: startOfToday) ?? startOfToday
    }

    func pruneExpiredHistory(now: Date = Date()) {
        guard autoCleanHistory, let store, !records.isEmpty else { return }
        let cutoff = screenshotRetentionCutoff(now: now)
        let retained = records.filter { $0.createdAt >= cutoff }
        guard retained.count != records.count else { return }
        let retainedIDs = Set(retained.map(\.id))
        let expired = records.filter { !retainedIDs.contains($0.id) }
        do {
            // Save the new index first so a write failure never deletes still-indexed files.
            try store.save(retained)
            records = retained
            if let selectedID, !retainedIDs.contains(selectedID) {
                self.selectedID = retained.first?.id
                image = nil
                sourceText = ""
                translatedText = ""
                marks = []
                undoMarks = []
                redoMarks = []
            }
            for record in expired { try store.removeImage(record) }
        } catch {
            errorMessage = "截图历史自动清理失败：\(error.localizedDescription)"
        }
    }
}

/// Serializes incremental CoreGraphics compositing off the main thread as
/// individual translated lines arrive from AI, Google, or Apple Translation.
private actor ImageTranslationProgressCoordinator {
    private let session: ImageTranslationRenderer.ProgressiveSession

    init(session: ImageTranslationRenderer.ProgressiveSession) {
        self.session = session
    }

    func apply(index: Int, translation: String) -> CGImage? {
        session.apply(index: index, translation: translation)
    }

    func finish(translations: [Int: String]) -> CGImage? {
        session.finish(translations: translations)
    }
}

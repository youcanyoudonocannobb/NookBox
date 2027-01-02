import AppKit
import SwiftUI

enum NookBoxSettingsTab: String, CaseIterable, Identifiable {
    case general
    case shortcuts
    case translation
    case capture
    case tools
    case plugins
    case system

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "通用"
        case .shortcuts: return "快捷键"
        case .translation: return "识字与翻译"
        case .capture: return "截图与历史"
        case .tools: return "效率工具"
        case .plugins: return "插件"
        case .system: return "系统监测"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .shortcuts: return "command"
        case .translation: return "text.viewfinder"
        case .capture: return "rectangle.dashed"
        case .tools: return "square.grid.2x2"
        case .plugins: return "puzzlepiece.extension"
        case .system: return "cpu"
        }
    }

    static func resolve(storedPage: String) -> (tab: NookBoxSettingsTab, captureSubtab: CaptureSubtab?, toolsSubtab: ToolsSubtab?) {
        switch storedPage {
        case "shortcuts":
            return (.shortcuts, nil, nil)
        case "translation":
            return (.translation, nil, nil)
        case "screenshot", "capture":
            return (.capture, .settings, nil)
        case "history":
            return (.capture, .history, nil)
        case "clipboard":
            return (.tools, nil, .clipboard)
        case "quickInput":
            return (.tools, nil, .launcher)
        case "finderMarkdown", "tools":
            return (.tools, nil, storedPage == "finderMarkdown" ? .finderActions : nil)
        case "plugins":
            return (.plugins, nil, nil)
        case "system":
            return (.system, nil, nil)
        default:
            return (.general, nil, nil)
        }
    }
}

enum CaptureSubtab: String, CaseIterable, Identifiable {
    case settings
    case history

    var id: String { rawValue }

    var title: String {
        switch self {
        case .settings: return "截图设置"
        case .history: return "历史记录"
        }
    }

    var symbol: String {
        switch self {
        case .settings: return "camera.viewfinder"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

enum ToolsSubtab: String, CaseIterable, Identifiable {
    case clipboard
    case launcher
    case finderActions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clipboard: return "剪贴板"
        case .launcher: return "启动台"
        case .finderActions: return "右键增强"
        }
    }

    var symbol: String {
        switch self {
        case .clipboard: return "list.clipboard"
        case .launcher: return "magnifyingglass"
        case .finderActions: return "cursorarrow.click"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var finderActions: FinderActionsCoordinator
    @ObservedObject var updater: AppUpdater
    @ObservedObject var systemStatus: SystemStatusController
    @ObservedObject var pluginManager: PluginManager
    var onToggleDesktopIcons: (() -> Void)?
    var onOpenPlugin: ((InstalledPlugin) -> Void)?
    @StateObject private var systemToolkitVM = SystemToolkitViewModel()
    @AppStorage("settings.selectedPage") private var storedPageRaw = NookBoxSettingsTab.general.rawValue
    @StoredState private var selectedTab: NookBoxSettingsTab
    @StoredState private var captureSubtab: CaptureSubtab
    @StoredState private var toolsSubtab: ToolsSubtab
    @StoredState private var githubHovered = false

    init(model: AppModel, clipboard: ClipboardHistory, finderActions: FinderActionsCoordinator,
         updater: AppUpdater, systemStatus: SystemStatusController,
         pluginManager: PluginManager,
         onToggleDesktopIcons: (() -> Void)? = nil,
         onOpenPlugin: ((InstalledPlugin) -> Void)? = nil) {
        self.model = model
        self.clipboard = clipboard
        self.finderActions = finderActions
        self.updater = updater
        self.systemStatus = systemStatus
        self.pluginManager = pluginManager
        self.onToggleDesktopIcons = onToggleDesktopIcons
        self.onOpenPlugin = onOpenPlugin
        let initialRaw = UserDefaults.standard.string(forKey: "settings.selectedPage") ?? ""
        let resolved = NookBoxSettingsTab.resolve(storedPage: initialRaw)
        _selectedTab = StoredState(initialValue: resolved.tab)
        _captureSubtab = StoredState(initialValue: resolved.captureSubtab ?? .settings)
        _toolsSubtab = StoredState(initialValue: resolved.toolsSubtab ?? .clipboard)
    }

    private var visibleTabs: [NookBoxSettingsTab] {
        NookBoxSettingsTab.allCases.filter { tab in
            if tab == .system && !pluginManager.isNativeEnabled(.systemMonitor) {
                return false
            }
            return true
        }
    }

    private var tabOptions: [MSnipSegmentOption<NookBoxSettingsTab>] {
        visibleTabs.map {
            MSnipSegmentOption(
                id: $0,
                title: $0.title,
                symbol: $0.symbol,
                showsBadge: $0 == .general && updater.availableRelease != nil
            )
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topHeaderBar
            Rectangle().fill(Palette.line).frame(height: 1)
            if selectedTab == .system {
                SystemToolkitView(
                    status: systemStatus,
                    model: model,
                    viewModel: systemToolkitVM,
                    onToggleDesktopIcons: {
                        if let onToggleDesktopIcons {
                            onToggleDesktopIcons()
                        } else {
                            model.toggleDesktopIconsAction?()
                        }
                    },
                    onLockScreen: { SystemPowerExecutor.perform(.lockScreen) },
                    onScreenSaver: { SystemPowerExecutor.perform(.screenSaver) },
                    onEmptyTrash: { SystemPowerExecutor.perform(.emptyTrash) }
                )
            } else if selectedTab == .plugins {
                PluginCenterView(model: model, manager: pluginManager) { plugin in
                    if let onOpenPlugin {
                        onOpenPlugin(plugin)
                    } else {
                        model.openPluginByID?(plugin.id)
                    }
                }
            } else {
                SettingsDetailView(
                    model: model,
                    clipboard: clipboard,
                    finderActions: finderActions,
                    updater: updater,
                    pluginManager: pluginManager,
                    onOpenPlugin: onOpenPlugin,
                    tab: selectedTab,
                    captureSubtab: $captureSubtab,
                    toolsSubtab: $toolsSubtab
                )
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .id("\(model.appLanguage.rawValue)-\(model.accentColor.rawValue)-\(model.customAccentHex)")
        .tint(Palette.accent)
        .foregroundStyle(Palette.ink)
        .background(Palette.background)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .environment(\.locale, model.appLanguage.locale)
        .frame(minWidth: 740, minHeight: 540)
        .sheet(isPresented: $model.showsPermissionHelp) { permissionHelp }
        .alert("需要留意", isPresented: Binding(
            get: { !model.isTextWorkspace && model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("知道了", role: .cancel) { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
        .onChange(of: selectedTab) { _, tab in
            storedPageRaw = tab.rawValue
            NotificationCenter.default.post(name: .nookboxCancelHotkeyRecording, object: nil)
        }
        .onChange(of: toolsSubtab) { _, _ in
            NotificationCenter.default.post(name: .nookboxCancelHotkeyRecording, object: nil)
        }
        .onChange(of: pluginManager.enabledNativeIDs) { _, _ in
            if selectedTab == .system && !pluginManager.isNativeEnabled(.systemMonitor) {
                selectedTab = .plugins
            }
        }
        .onAppear {
            if selectedTab == .system && !pluginManager.isNativeEnabled(.systemMonitor) {
                selectedTab = .plugins
            }
        }
        .onChange(of: storedPageRaw) { _, raw in
            let resolved = NookBoxSettingsTab.resolve(storedPage: raw)
            let targetTab = (resolved.tab == .system && !pluginManager.isNativeEnabled(.systemMonitor))
                ? .plugins
                : resolved.tab
            withTransaction(Transaction(animation: nil)) {
                if targetTab != selectedTab {
                    selectedTab = targetTab
                }
                if let sub = resolved.captureSubtab {
                    captureSubtab = sub
                }
                if let sub = resolved.toolsSubtab {
                    toolsSubtab = sub
                }
            }
        }
    }

    private var topHeaderBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                headerBrandCluster
                    .frame(minWidth: 160, alignment: .leading)
                Spacer(minLength: 10)
                MSnipSegmentedControl(options: tabOptions, selection: $selectedTab, compact: false)
                Spacer(minLength: 10)
                headerTrailingCluster(showsThemeLabel: true)
                    .frame(minWidth: 160, alignment: .trailing)
            }
            HStack(spacing: 10) {
                headerBrandCluster
                Spacer(minLength: 8)
                MSnipSegmentedControl(options: tabOptions, selection: $selectedTab, compact: false)
                Spacer(minLength: 8)
                headerTrailingCluster(showsThemeLabel: true)
            }
            HStack(spacing: 10) {
                headerBrandCluster
                Spacer(minLength: 8)
                MSnipSegmentedControl(options: tabOptions, selection: $selectedTab, compact: true)
                Spacer(minLength: 8)
                headerTrailingCluster(showsThemeLabel: true)
            }
            HStack(spacing: 8) {
                headerBrandCluster
                Spacer(minLength: 6)
                HorizontalWheelScrollView(showsIndicators: false) {
                    MSnipSegmentedControl(options: tabOptions, selection: $selectedTab, compact: true)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                headerTrailingCluster(showsThemeLabel: false)
            }
        }
        .frame(height: 54)
        .background(Palette.barBg)
        .alignWindowTrafficLights(headerHeight: 54, leadingInset: 18)
    }

    private var headerBrandCluster: some View {
        Text("Trove")
            .font(.system(size: 15, weight: .bold))
            .tracking(-0.2)
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.leading, 86)
    }

    private func headerTrailingCluster(showsThemeLabel: Bool) -> some View {
        HStack(spacing: 8) {
            MSnipThemeToggleButton(model: model, showsLabel: showsThemeLabel)

            Button {
                if let url = URL(string: "https://github.com/youcanyoudonocannobb/Trove") {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                GitHubOctocatIcon()
                    .fill(Palette.ink)
                    .frame(width: 15, height: 15)
                    .frame(width: 30, height: 30)
                    .background(githubHovered ? Palette.controlHover : Palette.controlBg,
                                in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .stroke(Palette.line, lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { githubHovered = $0 }
            .help("GitHub")
            .accessibilityLabel("GitHub")
        }
        .padding(.trailing, 18)
    }

    private var permissionHelp: some View {
        VStack(alignment: .leading, spacing: 18) {
            SettingsSymbolTile(symbol: "lock.shield", accented: true, size: 40)
            Text("允许 Trove 访问屏幕").font(.system(size: 20, weight: .semibold))
            Text(model.screenPermission.detail).font(.system(size: 13))
                .foregroundStyle(Palette.muted).fixedSize(horizontal: false, vertical: true)
            DraggableAppBundleBar(compact: true)
                .background(Palette.controlBg.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.line, lineWidth: 1))
            HStack(spacing: 10) {
                Button("授予屏幕权限") {
                    PermissionDragCompanionController.shared.arm(for: .screenCapture, onGranted: {
                        model.checkPermission()
                    })
                    model.requestPermission()
                }.buttonStyle(AccentButton())
                Button("打开系统设置") {
                    PermissionDragCompanionController.shared.arm(for: .screenCapture, onGranted: {
                        model.checkPermission()
                    })
                    model.openPermissionSettings()
                }.buttonStyle(QuietButton())
                Button("重新检查") { model.checkPermission() }.buttonStyle(QuietButton())
            }
            HStack {
                Button("稍后", role: .cancel) { model.showsPermissionHelp = false }.buttonStyle(QuietButton())
                Spacer()
                Button("重启 Trove") { model.restartApp?() }.buttonStyle(QuietButton())
            }
        }
        .padding(26)
        .frame(width: 500)
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
    }
}

private struct SettingsSymbolTile: View {
    let symbol: String
    var selected = false
    var accented = false
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: symbol)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(selected ? Color.white : accented ? Palette.accent : Palette.secondaryInk)
            .frame(width: size, height: size)
            .background(selected ? Palette.accent : accented ? Palette.accentSoft : Palette.controlBg,
                        in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                    .stroke(accented ? Palette.accent.opacity(0.18) : Palette.line, lineWidth: 1)
            }
            .accessibilityHidden(true)
    }
}

private struct SettingsDetailView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var clipboard: ClipboardHistory
    @ObservedObject var finderActions: FinderActionsCoordinator
    @ObservedObject var updater: AppUpdater
    @ObservedObject var pluginManager: PluginManager
    let onOpenPlugin: ((InstalledPlugin) -> Void)?
    let tab: NookBoxSettingsTab
    @Binding var captureSubtab: CaptureSubtab
    @Binding var toolsSubtab: ToolsSubtab
    @StoredState private var showAddShortcutPopover = false
    @StoredState private var shortcutSearchQuery = ""
    @FocusState private var shortcutSearchFocused: Bool
    @FocusState private var historySearchFocused: Bool
    @StoredState private var revealsAIKey = false
    @StoredState private var revealsYoudaoSecret = false
    @StoredState private var revealsBaiduSecret = false
    @StoredState private var revealsTencentSecret = false
    @StoredState private var confirmsClearHistory = false
    @StoredState private var isExportingConfiguration = false
    @StoredState private var exportedConfigurationURL: URL?
    @StoredState private var configurationExportError: String?
    @StoredState private var isImportingConfiguration = false
    @StoredState private var pendingConfigurationImport: PendingConfigurationImport?
    @StoredState private var configurationImportError: String?
    @StoredState private var configurationImportNotes: [String]?
    @StoredState private var accessibilityTrusted = SelectedTextReader.isTrusted
    @StoredState private var isOpenWithAppsExpanded = false
    @StoredState private var isFavoritesExpanded = false
    @StoredState private var cacheRetentionText = ""
    @FocusState private var cacheRetentionFocused: Bool

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                pageContent
            }
            .frame(maxWidth: 880, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .animation(nil, value: tab)
        .background(Palette.background)
        .onAppear {
            model.checkPermission()
            accessibilityTrusted = SelectedTextReader.isTrusted
            cacheRetentionText = String(model.cacheRetentionDays)
        }
        .onChange(of: model.cacheRetentionDays) { _, days in
            let text = String(days)
            if cacheRetentionText != text {
                cacheRetentionText = text
            }
        }
        .onChange(of: cacheRetentionFocused) { wasFocused, isFocused in
            if wasFocused && !isFocused {
                commitCacheRetentionText()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.checkPermission()
            accessibilityTrusted = SelectedTextReader.isTrusted
        }
        .onChange(of: tab) { _, _ in
            revealsAIKey = false
            revealsYoudaoSecret = false
            revealsBaiduSecret = false
            revealsTencentSecret = false
            accessibilityTrusted = SelectedTextReader.isTrusted
        }
        .sheet(item: $pendingConfigurationImport, onDismiss: showConfigurationImportResult) { pending in
            ConfigurationImportConfirmation(pending: pending, model: model,
                onCancel: { pendingConfigurationImport = nil },
                onApply: { applyConfigurationImport(pending) })
        }
        .alert("清空全部截图历史？", isPresented: $confirmsClearHistory) {
            Button("取消", role: .cancel) {}
            Button("全部清除", role: .destructive) { model.clearHistory() }
        } message: {
            Text("这会删除本机保存的全部截图、标注、识别文字和译文。")
        }
    }

    @ViewBuilder private var pageContent: some View {
        switch tab {
        case .general: generalContent
        case .shortcuts: shortcutsContent
        case .translation: translationContent
        case .capture: captureAndHistoryContent
        case .tools: toolsContent
        case .plugins:
            PluginCenterView(model: model, manager: pluginManager) { plugin in
                if let onOpenPlugin {
                    onOpenPlugin(plugin)
                } else {
                    model.openPluginByID?(plugin.id)
                }
            }
        case .system: EmptyView()
        }
    }

    // MARK: - General

    private var generalContent: some View {
        Group {
            SettingsSection("系统权限") {
                permissionStatusRow(
                    title: "屏幕录制",
                    granted: model.screenPermission.isGranted
                ) {
                    PermissionDragCompanionController.shared.arm(for: .screenCapture, onGranted: {
                        model.checkPermission()
                    })
                    if model.hasPromptedScreenPermission && !model.screenPermission.isGranted {
                        model.openPermissionSettings()
                    } else {
                        model.hasPromptedScreenPermission = true
                        model.requestPermission()
                    }
                }
                SettingsSeparator()
                permissionStatusRow(
                    title: "辅助功能",
                    granted: accessibilityTrusted
                ) {
                    PermissionDragCompanionController.shared.arm(for: .accessibility, onGranted: {
                        accessibilityTrusted = SelectedTextReader.isTrusted
                    })
                    if model.hasPromptedAccessibilityPermission && !accessibilityTrusted {
                        _ = SelectedTextReader.requestAccess()
                        openAccessibilitySettings()
                    } else {
                        model.hasPromptedAccessibilityPermission = true
                        _ = SelectedTextReader.requestAccess()
                    }
                }
            }

            SettingsSection("基础",
                            status: model.launchAtLoginRequiresApproval ? nil : model.launchAtLoginMessage) {
                SettingsRow("外观模式") {
                    Picker("外观模式", selection: $model.appearanceMode) {
                        ForEach(AppAppearanceMode.allCases) { mode in
                            Text(LocalizedStringKey(mode.titleKey)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.accent)
                }
                SettingsSeparator()
                SettingsRow("界面语言") {
                    Picker("界面语言", selection: $model.appLanguage) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(verbatim: lang.nativeTitle).tag(lang)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.accent)
                }
                SettingsSeparator()
                SettingsRow("强调色") {
                    AccentColorPickerRow(model: model)
                }
                SettingsSeparator()
                SettingsToggle(
                    "开机自动启动",
                    detail: model.launchAtLoginRequiresApproval ? "等待你在系统设置中允许 Trove" : nil,
                    isOn: Binding(
                        get: { model.launchAtLoginEnabled || model.launchAtLoginRequiresApproval },
                        set: { model.setLaunchAtLogin($0) }
                    )
                )
                if model.launchAtLoginRequiresApproval {
                    SettingsSeparator()
                    SettingsRow("系统登录项待确认", detail: "macOS 需要你手动允许一次") {
                        Button("打开设置") { model.openLoginItemsSettings() }
                            .buttonStyle(QuietButton())
                    }
                }
                SettingsSeparator()
                SettingsToggle(
                    "启动时打开主窗口",
                    detail: "关闭后默认静默驻留菜单栏，可显著降低后台内存占用",
                    isOn: $model.openMainWindowOnLaunch
                )
                SettingsSeparator()
                SettingsToggle(
                    "空闲自动压缩高内存",
                    detail: "所有窗口关闭且键鼠空闲 45 秒后，若占用超过 45 MB 自动静默重置回 ~23 MB",
                    isOn: $model.autoResetHighMemoryOnIdle
                )
                SettingsSeparator()
                SettingsToggle("显示菜单栏图标", isOn: $model.showsMenuBarIcon)
                SettingsSeparator()
                SettingsRow("菜单栏图标") {
                    MenuBarIconPicker(selection: $model.menuBarIconStyle,
                                      customImageData: $model.customMenuBarIconData,
                                      language: model.appLanguage)
                }
            }

            menuBarCollapseSection

            dockPreviewSection

            desktopOrganizerSection

            softwareUpdateContent

            configurationExportContent
        }
    }

    private var menuBarCollapseSection: some View {
        SettingsSection("菜单栏图标收起") {
            SettingsToggle(
                "启用菜单栏图标收缩",
                detail: "在 Trove 图标紧左侧新增收缩/展开箭头，单击收起或展开其左侧图标；被收起的应用有新消息时箭头上会显示红点提示",
                isOn: $model.menuBarCollapseEnabled
            )
            if model.menuBarCollapseEnabled {
                switch model.menuBarCollapseIssue {
                case .none:
                    EmptyView()
                case .needsRearrangement:
                    SettingsSeparator()
                    SettingsRow(
                        "需要先调整图标顺序",
                        detail: "分隔线和箭头目前不在 Trove 图标旁边，它们左侧没有可收起的图标。按住 ⌘ 把分隔线和箭头拖到 Trove 图标左侧，再把想收起的图标拖到分隔线左侧。"
                    ) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Palette.warning)
                            .accessibilityHidden(true)
                    }
                case .needsAccessibility:
                    SettingsSeparator()
                    SettingsRow(
                        "需要辅助功能权限",
                        detail: "macOS 27 起需要辅助功能权限来识别 Trove 左侧的菜单栏图标（无需屏幕录制权限）。"
                    ) {
                        Button("授权辅助功能") {
                            model.requestMenuBarCollapseAccessibility()
                        }
                        .buttonStyle(QuietButton())
                    }
                case .outsideApplications:
                    SettingsSeparator()
                    SettingsRow(
                        "需要放入应用程序文件夹",
                        detail: "macOS 27 要求从 /Applications 运行 Trove，否则系统会在收起时隐藏 Trove 自己的图标。"
                    ) {
                        Button("打开应用程序") {
                            model.openApplicationsFolderForMenuBarCollapse()
                        }
                        .buttonStyle(QuietButton())
                    }
                case .unavailable:
                    SettingsSeparator()
                    SettingsRow(
                        "当前系统暂不支持原生收起",
                        detail: "未能启用 macOS 菜单栏原生收起接口，图标将保持展开状态。"
                    ) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Palette.warning)
                            .accessibilityHidden(true)
                    }
                case .activationFailed:
                    SettingsSeparator()
                    SettingsRow(
                        "收起暂时失败",
                        detail: "系统菜单栏服务暂时未响应，稍后会自动重试。"
                    ) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Palette.warning)
                            .accessibilityHidden(true)
                    }
                }
                SettingsSeparator()
                SettingsToggle(
                    "自动重新收起",
                    detail: "展开后等待指定秒数自动再次收起",
                    isOn: $model.menuBarAutoCollapse
                )
                if model.menuBarAutoCollapse {
                    SettingsSeparator()
                    SettingsRow("自动收起延迟") {
                        Picker("自动收起延迟", selection: $model.menuBarAutoCollapseSeconds) {
                            ForEach(MenuBarCollapseState.autoCollapseOptions, id: \.self) { seconds in
                                Text(L("\(seconds) 秒")).tag(seconds)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .foregroundStyle(Palette.ink)
                        .tint(Palette.accent)
                        .frame(width: 96, alignment: .trailing)
                    }
                }
            }
        }
    }

    private var dockPreviewSection: some View {
        SettingsSection("程序坞窗口预览") {
            SettingsToggle(
                "启用程序坞窗口预览",
                detail: "悬停程序坞应用图标实时预览窗口缩略图，支持快速切换、关闭、最小化、全屏与退出",
                isOn: $model.dockPreviewEnabled
            )
            if model.dockPreviewEnabled {
                if !accessibilityTrusted {
                    SettingsSeparator()
                    SettingsRow(
                        "需要辅助功能权限",
                        detail: "用于识别悬停的应用图标以及控制窗口关闭、最小化、全屏与切换。"
                    ) {
                        Button("授权辅助功能") {
                            model.requestMenuBarCollapseAccessibility()
                        }
                        .buttonStyle(QuietButton())
                    }
                }
                if !model.screenPermission.isGranted {
                    SettingsSeparator()
                    SettingsRow(
                        "需要屏幕录制权限",
                        detail: "未授权时仍可预览标题与切换窗口，但不会显示实时窗口缩略图。"
                    ) {
                        Button("前往授权") {
                            model.openScreenRecordingSettingsForDockPreview()
                        }
                        .buttonStyle(QuietButton())
                    }
                }
                SettingsSeparator()
                SettingsRow("悬停延迟") {
                    Picker("悬停延迟", selection: $model.dockPreviewHoverDelay) {
                        ForEach(DockPreviewState.hoverDelayOptions, id: \.self) { delay in
                            Text(String(format: "%.2f %@", delay, L("秒"))).tag(delay)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.accent)
                    .frame(width: 112, alignment: .trailing)
                }
                SettingsSeparator()
                SettingsRow("缩略图尺寸") {
                    Picker("缩略图尺寸", selection: $model.dockPreviewThumbnailSize) {
                        ForEach(DockPreviewSize.allCases) { size in
                            Text(L(size.titleKey)).tag(size)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 160, alignment: .trailing)
                }
                SettingsSeparator()
                SettingsToggle(
                    "显示最小化窗口",
                    detail: "最小化的窗口会以应用图标卡片显示，点击可直接恢复",
                    isOn: $model.dockPreviewShowMinimized
                )
                SettingsSeparator()
                SettingsToggle(
                    "显示窗口控制按钮",
                    detail: "悬停缩略图时在左上角显示关闭、最小化与全屏按钮",
                    isOn: $model.dockPreviewShowControls
                )
            }
        }
    }

    private var desktopOrganizerSection: some View {
        SettingsSection("桌面整理") {
            SettingsToggle(
                "启用桌面整理",
                detail: "参考 DeskX：按分类查看桌面文件、映射常用文件夹、一键可撤销归档与隐藏桌面图标",
                isOn: $model.desktopOrganizerEnabled
            )
            SettingsSeparator()
            SettingsRow("整理面板", detail: "打开悬浮分区窗口查看桌面分类与映射文件夹") {
                HStack(spacing: 8) {
                    Button("打开面板") {
                        model.toggleDesktopOrganizerBoard?()
                    }
                    .buttonStyle(QuietButton())
                    Button("一键整理") {
                        model.organizeDesktopAction?()
                    }
                    .buttonStyle(QuietButton())
                    if model.desktopOrganizerCanUndo {
                        Button("撤销") {
                            model.undoDesktopOrganizeAction?()
                        }
                        .buttonStyle(QuietButton())
                    }
                }
            }
            SettingsSeparator()
            SettingsRow("系统桌面图标", detail: "演示或录屏时可一键隐藏桌面上的所有图标") {
                Button(model.desktopIconsHidden ? "显示桌面图标" : "隐藏桌面图标") {
                    model.toggleDesktopIconsAction?()
                }
                .buttonStyle(QuietButton())
            }
            if model.desktopOrganizerEnabled {
                SettingsSeparator()
                SettingsToggle(
                    "显示悬浮球",
                    detail: "在屏幕右侧显示快捷悬浮球，单击即可呼出/收起桌面整理面板",
                    isOn: $model.desktopOrganizerShowOrb
                )
                if model.desktopOrganizerShowOrb {
                    SettingsSeparator()
                    SettingsRow("悬浮球透明度") {
                        HStack(spacing: 8) {
                            Slider(value: $model.desktopOrganizerOrbOpacity, in: 0.35...1.0)
                                .frame(width: 120)
                            Text("\(Int((model.desktopOrganizerOrbOpacity * 100).rounded()))%")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(Palette.secondaryInk)
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private var softwareUpdateContent: some View {
        SettingsSection("软件更新") {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text("当前版本")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Palette.ink)
                        Text(verbatim: "Trove \(updater.currentVersion) (\(updater.currentBuild))")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.secondaryInk)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Palette.badgeBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    updateStatusSubtitle
                }
                Spacer(minLength: 12)
                updatePrimaryAction
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if let release = updater.availableRelease {
                SettingsSeparator()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                        Text("\(L("发现新版本")) v\(release.version)")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Spacer(minLength: 8)
                        Button("查看发布说明") {
                            updater.openReleasePage()
                        }
                        .buttonStyle(QuietButton())
                    }

                    Text("更新时会自动保留所有偏好设置、快捷键、历史记录与密钥。")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)

                    if !release.notes.isEmpty {
                        ScrollView {
                            Text(release.notes)
                                .font(.system(size: 11.5))
                                .foregroundStyle(Palette.secondaryInk)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                                .padding(10)
                        }
                        .frame(maxHeight: 112)
                        .background(Palette.inputBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Palette.line, lineWidth: 1))
                    }

                    if case .downloading(_, let progress) = updater.state {
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressView(value: progress)
                                .progressViewStyle(.linear)
                            Text("\(L("正在下载更新包…")) \(Int(progress * 100))%")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Palette.muted)
                        }
                    } else if case .preparing = updater.state {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("正在校验安装包并准备重启…")
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }

            if case .failed(let message, _) = updater.state {
                SettingsSeparator()
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(Palette.danger)
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.danger)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("打开发布页") {
                        updater.openReleasePage()
                    }
                    .buttonStyle(QuietButton())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }

            SettingsSeparator()
            SettingsToggle("自动检查更新", detail: "定期后台检查 GitHub 新版本，有更新时在菜单栏图标显示小红点", isOn: $model.autoCheckForUpdates)
        }
    }

    @ViewBuilder
    private var updateStatusSubtitle: some View {
        switch updater.state {
        case .idle:
            Text("点击检查 GitHub 是否有新版本，更新后配置完整保留")
                .font(.system(size: 11))
                .foregroundStyle(Palette.muted)
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("正在连接 GitHub 检查更新…")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
            }
        case .upToDate(let date):
            Text("\(L("当前已是最新版本")) · \(date.formatted(date: .omitted, time: .shortened))")
                .font(.system(size: 11))
                .foregroundStyle(Palette.accent)
        case .available(let release):
            Text("\(L("GitHub 已发布")) v\(release.version)")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.accent)
        case .downloading(_, let progress):
            Text("\(L("正在下载更新包…")) \(Int(progress * 100))%")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Palette.accent)
        case .preparing:
            Text("正在校验并安装更新…")
                .font(.system(size: 11))
                .foregroundStyle(Palette.accent)
        case .failed:
            Text("检查或安装更新未完成，可重试或前往发布页下载")
                .font(.system(size: 11))
                .foregroundStyle(Palette.danger)
        }
    }

    @ViewBuilder
    private var updatePrimaryAction: some View {
        switch updater.state {
        case .available(let release):
            HStack(spacing: 8) {
                Button("重新检查") {
                    updater.checkForUpdates(silent: false)
                }
                .buttonStyle(QuietButton())
                Button {
                    updater.installUpdate(release)
                } label: {
                    Label("立即更新并重启", systemImage: "arrow.down.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Palette.accent, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7.5))
            }
        case .downloading, .preparing:
            ProgressView().controlSize(.small)
        case .failed(_, let release):
            if let release {
                Button {
                    updater.installUpdate(release)
                } label: {
                    Label("重试更新", systemImage: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Palette.accent, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7.5))
            } else {
                Button("检查更新") {
                    updater.checkForUpdates(silent: false)
                }
                .buttonStyle(QuietButton())
            }
        case .idle, .checking, .upToDate:
            Button("检查更新") {
                updater.checkForUpdates(silent: false)
            }
            .buttonStyle(QuietButton())
            .disabled(updater.isBusy)
        }
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func permissionStatusRow(title: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Circle()
                .fill(granted ? Palette.accent : Palette.inactiveDot)
                .frame(width: 8, height: 8)
            Text(LocalizedStringKey(title))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 12)
            if granted {
                Text("已授权")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            } else {
                Button("去授权", action: action)
                    .buttonStyle(AccentButton())
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 46)
    }

    private var configurationExportContent: some View {
        SettingsSection("配置备份") {
            SettingsRow("导出配置", detail: "保存当前设置，不含 API Key、历史内容和系统授权") {
                Button("导出配置") { exportConfiguration() }
                    .buttonStyle(QuietButton())
                    .disabled(isExportingConfiguration || isImportingConfiguration || pendingConfigurationImport != nil)
            }
            SettingsSeparator()
            SettingsRow("导入配置", detail: "读取 Trove 配置备份，确认后恢复设置") {
                Button("导入配置") { importConfiguration() }
                    .buttonStyle(QuietButton())
                    .disabled(isExportingConfiguration || isImportingConfiguration || pendingConfigurationImport != nil || model.isBusy)
            }
            SettingsSeparator()
            SettingsRow("配置目录", detail: "查看本机保存的偏好设置、历史记录与数据文件") {
                Button {
                    openConfigDirectory()
                } label: {
                    Label("打开配置目录", systemImage: "folder")
                }
                .buttonStyle(QuietButton())
            }
            if let error = configurationImportError {
                SettingsSeparator()
                Text("\(L("配置导入失败"))：\(error)")
                    .font(.system(size: 11)).foregroundStyle(Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16).padding(.vertical, 12)
            }
            if let url = exportedConfigurationURL {
                SettingsSeparator()
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("配置已导出", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(Palette.accent)
                        Text(url.lastPathComponent).foregroundStyle(Palette.muted)
                            .textSelection(.enabled)
                    }
                    .font(.system(size: 11))
                    Spacer(minLength: 0)
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    .buttonStyle(QuietButton())
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            if let error = configurationExportError {
                SettingsSeparator()
                Label {
                    Text("\(L("配置导出失败"))：\(error)")
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.circle")
                }
                .font(.system(size: 11)).foregroundStyle(Palette.danger)
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
        }
    }

    private var configurationSnapshot: ConfigurationExport {
        ConfigurationExport(settings: .init(
            general: .init(appLanguage: model.appLanguage.rawValue,
                           launchAtLogin: model.launchAtLoginEnabled || model.launchAtLoginRequiresApproval,
                           showsMenuBarIcon: model.showsMenuBarIcon,
                           menuBarIconStyle: model.menuBarIconStyle.rawValue,
                           customMenuBarIconData: model.customMenuBarIconData),
            screenshot: .init(autoOCR: model.autoOCR, autoTranslate: model.autoTranslate,
                              keepHistory: model.keepHistory, autoCleanHistory: model.autoCleanHistory,
                              fillShapes: model.fillShapes),
            translation: .init(provider: model.translationProvider.rawValue,
                               sourceLanguage: model.defaultSourceLanguage, targetLanguage: model.defaultTargetLanguage,
                               aiAPI: model.aiAPI.rawValue, aiBaseURL: model.aiBaseURL,
                               aiModel: model.aiModel, aiInstructions: model.aiInstructions),
            clipboard: .init(monitorsSystem: clipboard.monitorsSystem, retentionDays: clipboard.retentionDays),
            shortcuts: .init(capture: model.captureHotkey, translate: model.translateHotkey,
                             clipboard: model.clipboardHotkey, clipboardTranslate: model.clipboardTranslateHotkey,
                             selectionTranslate: model.selectionTranslateHotkey, launcher: model.variableNamingHotkey),
            quickInput: .init(variableNamingStyle: model.variableNamingStyle.rawValue,
                              customActions: model.customQuickActions,
                              customVariables: model.customQuickActionVariables),
            finderActions: .init(coverage: finderActions.coverage.rawValue,
                                 selectedFolderPath: finderActions.selectedFolder?.path,
                                 menuDepth: finderActions.menuDepth.rawValue,
                                 favoriteFolders: finderActions.favorites.map {
                                     .init(path: $0.directory.path, systemTitle: $0.systemTitle, symbol: $0.symbol)
                                 },
                                 openWithApps: finderActions.apps.map {
                                     .init(path: $0.url.path, bundleIdentifier: $0.bundleIdentifier)
                                 })
        ))
    }

    private func importConfiguration() {
        guard !isImportingConfiguration, !isExportingConfiguration, !model.isBusy else { return }
        isImportingConfiguration = true
        configurationImportError = nil
        let panel = NSOpenPanel()
        panel.title = L("导入配置")
        panel.prompt = L("选择")
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            isImportingConfiguration = false
            guard response == .OK, let url = panel.url else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let plan = try ConfigurationImport(configuration: ConfigurationExport.read(from: url))
                pendingConfigurationImport = PendingConfigurationImport(url: url, plan: plan)
            } catch { configurationImportError = importErrorDescription(error) }
        }
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private func applyConfigurationImport(_ pending: PendingConfigurationImport) {
        do {
            let plan = try ConfigurationImport(configuration: pending.plan.configuration)
            configurationImportNotes = try plan.apply(to: model, clipboard: clipboard, finderActions: finderActions)
            configurationImportError = nil
            pendingConfigurationImport = nil
        } catch {
            pendingConfigurationImport = nil
            configurationImportError = importErrorDescription(error)
        }
    }

    private func showConfigurationImportResult() {
        guard let notes = configurationImportNotes else { return }
        configurationImportNotes = nil
        let alert = NSAlert()
        alert.messageText = L("配置已导入")
        alert.informativeText = ([L("设置已恢复并保存，无需重新启动。")] + notes).joined(separator: "\n\n")
        alert.addButton(withTitle: L("好"))
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    private func importErrorDescription(_ error: Error) -> String {
        guard let error = error as? ConfigurationFileError else { return error.localizedDescription }
        switch error {
        case .tooLarge: return L("配置文件超过 8 MB，请选择 Trove 导出的 JSON 文件。")
        case .invalidFormat: return L("这不是有效的 Trove 配置备份。")
        case .unsupportedVersion: return L("暂不支持此配置版本，请使用兼容版本的 Trove。")
        case .invalidData: return L("配置内容缺失或损坏，当前设置未更改。")
        case .invalidValue(let field): return "\(L("配置值无效"))：\(L(field))"
        }
    }

    private func exportConfiguration() {
        guard !isExportingConfiguration else { return }
        isExportingConfiguration = true
        let panel = NSSavePanel()
        panel.title = L("导出配置")
        panel.prompt = L("导出")
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = ConfigurationExport.suggestedFilename()
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            isExportingConfiguration = false
            guard response == .OK, let url = panel.url else { return }
            exportedConfigurationURL = nil
            configurationExportError = nil
            do {
                try configurationSnapshot.write(to: url)
                exportedConfigurationURL = url
            } catch {
                configurationExportError = importErrorDescription(error)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: completion)
        } else {
            panel.begin(completionHandler: completion)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    // MARK: - Shortcuts

    private var shortcutsConflictFree: Bool {
        model.hotkeyAvailable && !model.hasDuplicateHotkeys
    }

    private var shortcutsContent: some View {
        Group {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: shortcutsConflictFree ? "checkmark.shield" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(LocalizedStringKey(
                        shortcutsConflictFree ? "无冲突" : "部分快捷键已被占用，请更换组合键。"
                    ))
                    .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(shortcutsConflictFree ? Palette.accent : Palette.warning)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(shortcutsConflictFree ? Palette.accentSoft : Palette.warning.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                Spacer(minLength: 12)

                Button {
                    shortcutSearchQuery = ""
                    showAddShortcutPopover.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("添加快捷键")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
                .disabled(model.unboundCustomHotkeyActions.isEmpty)
                .popover(isPresented: $showAddShortcutPopover, arrowEdge: .bottom) {
                    addShortcutPopoverContent
                }

                Button {
                    model.resetDefaultHotkeys()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .semibold))
                        Text("恢复默认")
                    }
                }
                .buttonStyle(QuietButton())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Palette.line, lineWidth: 1))

            SettingsSection("截图与录屏") {
                HotkeyRow(title: "区域截图", symbol: "viewfinder", settings: $model.captureHotkey,
                          onRecordingChanged: model.setHotkeyCaptureActive)
                SettingsSeparator()
                HotkeyRow(title: "截图识别文字", symbol: "text.viewfinder", settings: $model.ocrCaptureHotkey,
                          onRecordingChanged: model.setHotkeyCaptureActive)
                customHotkeyRows(in: .capture)
            }

            SettingsSection("识别与翻译") {
                HotkeyRow(title: "截图并翻译", symbol: "translate", settings: $model.translateHotkey,
                          onRecordingChanged: model.setHotkeyCaptureActive)
                SettingsSeparator()
                HotkeyRow(title: "翻译剪贴板", symbol: "doc.on.clipboard", settings: $model.clipboardTranslateHotkey,
                          onRecordingChanged: model.setHotkeyCaptureActive)
                SettingsSeparator()
                HotkeyRow(title: "划词翻译", symbol: "text.cursor", settings: $model.selectionTranslateHotkey,
                          onRecordingChanged: model.setHotkeyCaptureActive)
                customHotkeyRows(in: .translation)
            }

            SettingsSection("效率工具") {
                HotkeyRow(title: "剪贴板历史", symbol: "list.clipboard", settings: $model.clipboardHotkey,
                          onRecordingChanged: model.setHotkeyCaptureActive)
                SettingsSeparator()
                HotkeyRow(title: "启动台", symbol: "magnifyingglass", settings: $model.variableNamingHotkey,
                          onRecordingChanged: model.setHotkeyCaptureActive)
                customHotkeyRows(in: .tools)
            }

            if !model.boundCustomHotkeyActions(in: .system).isEmpty {
                SettingsSection("系统与桌面") {
                    let items = model.boundCustomHotkeyActions(in: .system)
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, action in
                        if index > 0 { SettingsSeparator() }
                        HotkeyRow(
                            title: action.title,
                            symbol: action.symbol,
                            settings: Binding(
                                get: { model.customHotkeys[action] ?? model.suggestedHotkey(for: action) },
                                set: { model.setCustomHotkey($0, for: action) }
                            ),
                            onRecordingChanged: model.setHotkeyCaptureActive,
                            onRemove: { model.removeCustomHotkey(for: action) }
                        )
                    }
                }
            }
        }
    }

    private var addShortcutPopoverContent: some View {
        let filtered = CustomHotkeyAction.matching(shortcutSearchQuery, in: model.unboundCustomHotkeyActions)
        return VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 12))
                    .foregroundStyle(shortcutSearchFocused ? Palette.accent : Palette.muted)
                TextField(L("搜索功能或关键词…"), text: $shortcutSearchQuery)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .focused($shortcutSearchFocused)
                if !shortcutSearchQuery.isEmpty {
                    Button {
                        shortcutSearchQuery = ""
                        shortcutSearchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
            .onTapGesture { shortcutSearchFocused = true }
            Divider()
            ScrollView {
                if filtered.isEmpty {
                    Text(model.unboundCustomHotkeyActions.isEmpty ? "全部功能已添加快捷键" : "没有匹配的功能")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(HotkeyCategory.allCases, id: \.self) { category in
                            let actions = filtered.filter { $0.category == category }
                            if !actions.isEmpty {
                                Text(LocalizedStringKey(category.title))
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Palette.muted)
                                    .padding(.horizontal, 10)
                                    .padding(.top, 6)
                                ForEach(actions) { action in
                                    Button {
                                        model.addCustomHotkey(for: action)
                                        showAddShortcutPopover = false
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: action.symbol)
                                                .font(.system(size: 12))
                                                .foregroundStyle(Palette.accent)
                                                .frame(width: 18)
                                            Text(LocalizedStringKey(action.title))
                                                .font(.system(size: 12.5))
                                                .foregroundStyle(Palette.ink)
                                            Spacer()
                                            Image(systemName: "plus.circle")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(Palette.muted)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .frame(maxHeight: 320)
        }
        .frame(width: 280)
    }

    @ViewBuilder
    private func customHotkeyRows(in category: HotkeyCategory) -> some View {
        ForEach(model.boundCustomHotkeyActions(in: category)) { action in
            SettingsSeparator()
            HotkeyRow(
                title: action.title,
                symbol: action.symbol,
                settings: Binding(
                    get: { model.customHotkeys[action] ?? model.suggestedHotkey(for: action) },
                    set: { model.setCustomHotkey($0, for: action) }
                ),
                onRecordingChanged: model.setHotkeyCaptureActive,
                onRemove: { model.removeCustomHotkey(for: action) }
            )
        }
    }

    // MARK: - OCR & Translation (MSnip Master-Detail Service Split)

    private var translationContent: some View {
        Group {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    serviceSidebarRow(
                        provider: .google,
                        title: "谷歌翻译",
                        ready: true
                    )
                    serviceSidebarRow(
                        provider: .youdao,
                        title: "有道翻译",
                        ready: model.youdaoReady
                    )
                    serviceSidebarRow(
                        provider: .baidu,
                        title: "百度翻译",
                        ready: model.baiduReady
                    )
                    serviceSidebarRow(
                        provider: .tencent,
                        title: "腾讯翻译",
                        ready: model.tencentReady
                    )
                    serviceSidebarRow(
                        provider: .ai,
                        title: "AI 翻译服务",
                        ready: model.aiReady
                    )
                    serviceSidebarRow(
                        provider: .apple,
                        title: "Apple 离线翻译",
                        ready: true
                    )
                    Spacer(minLength: 0)
                }
                .padding(8)
                .frame(minWidth: 168, idealWidth: 196, maxWidth: 214, alignment: .topLeading)
                .frame(minHeight: 280, alignment: .top)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Palette.line, lineWidth: 1))

                VStack(spacing: 0) {
                    switch model.translationProvider {
                    case .google:
                        googleTranslationDetail
                    case .youdao:
                        youdaoTranslationDetail
                    case .baidu:
                        baiduTranslationDetail
                    case .tencent:
                        tencentTranslationDetail
                    case .ai:
                        aiTranslationDetail
                    case .apple:
                        appleTranslationDetail
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Palette.line, lineWidth: 1))
            }

            SettingsSection("语言与识别") {
                SettingsRow("默认目标语言") {
                    Picker("目标语言", selection: Binding(get: { model.defaultTargetLanguagePreference },
                                                        set: { model.setDefaultTargetLanguage($0) })) {
                        ForEach(LanguageChoice.defaultTargets) { Text($0.displayName).tag($0.id) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.accent)
                    .frame(width: 150, alignment: .trailing)
                }
                SettingsSeparator()
                SettingsToggle("自动识别文字", detail: "导入图片后自动提取文字", isOn: $model.autoOCR)
                SettingsSeparator()
                SettingsToggle("识别后自动翻译", detail: "使用当前选择的翻译引擎", isOn: $model.autoTranslate)
            }

            SettingsSection("快捷入口") {
                SettingsActionRow(title: "文字翻译", detail: "直接输入或粘贴原文", symbol: "text.bubble") {
                    model.startTextTranslation()
                }
                SettingsSeparator()
                SettingsActionRow(title: "翻译剪贴板", symbol: "doc.on.clipboard",
                                  shortcut: model.clipboardTranslateHotkey.symbol) { model.translateClipboard() }
                SettingsSeparator()
                SettingsActionRow(title: "划词翻译", detail: "读取其他应用选中的文字并翻译", symbol: "text.cursor",
                                  shortcut: model.selectionTranslateHotkey.symbol) { model.translateSelection?() }
            }
        }
    }

    private func serviceSidebarRow(provider: TranslationProvider, title: String, ready: Bool) -> some View {
        let active = model.translationProvider == provider
        return Button {
            withTransaction(Transaction(animation: nil)) {
                model.translationProvider = provider
            }
        } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(active ? Palette.accent : (ready ? Palette.accent.opacity(0.45) : Palette.inactiveDot))
                    .frame(width: 7.5, height: 7.5)
                Text(LocalizedStringKey(title))
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if active {
                    Text("使用中")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 6)
                        .frame(height: 19)
                        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(active ? Palette.controlBg : Color.clear,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Palette.line, lineWidth: 1)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var activeServiceBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
            Text("使用中")
                .font(.system(size: 11.5, weight: .semibold))
        }
        .foregroundStyle(Palette.accent)
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Palette.accent.opacity(0.28), lineWidth: 1)
        )
    }

    private var appleTranslationDetail: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Apple 离线翻译")
                        .font(.system(size: 15, weight: .bold))
                    Text("macOS 内置神经网络 · 免费离线")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                activeServiceBadge
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("通过 Apple 系统翻译框架在本机离线处理，无需配置 API Key，支持原图翻译、划词翻译与双栏翻译。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "globe")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("打开系统翻译语言设置…")
                    }
                }
                .buttonStyle(QuietButton())
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.inputBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line, lineWidth: 1))

            Spacer(minLength: 0)
        }
        .padding(18)
    }

    private var googleTranslationDetail: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("谷歌翻译")
                        .font(.system(size: 15, weight: .bold))
                    Text("Google 免费在线翻译 · 无需 API Key")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                activeServiceBadge
            }

            VStack(alignment: .leading, spacing: 12) {
                Text("通过 Google 翻译在线接口处理，无需配置 API Key，支持原图翻译、划词翻译与双栏翻译。请求会自动遵循系统网络与代理设置。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Button {
                        model.testGoogleTranslation()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.horizontal")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("测试连接")
                        }
                    }
                    .buttonStyle(QuietButton())
                    .disabled(model.googleTesting)

                    if model.googleTesting {
                        ProgressView().controlSize(.small)
                    }

                    if let message = model.googleTestMessage {
                        Text(message)
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondaryInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.inputBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line, lineWidth: 1))

            Spacer(minLength: 0)
        }
        .padding(18)
    }

    private var youdaoTranslationDetail: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("有道翻译")
                        .font(.system(size: 15, weight: .bold))
                    Text("有道智云开放平台 · 需要 AppKey 与 AppSecret")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                activeServiceBadge
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            SettingsSeparator()
            SettingsFieldRow("AppKey") {
                TextField("输入应用 ID (AppKey)", text: $model.youdaoAppKey)
                    .accessibilityLabel("有道翻译 AppKey")
            }
            SettingsSeparator()
            onlineSecretRow(title: "AppSecret", placeholder: "输入应用密钥 (AppSecret)",
                            text: $model.youdaoAppSecret, reveals: $revealsYoudaoSecret)
            SettingsSeparator()
            onlineTestRow(
                testing: model.youdaoTesting,
                message: model.youdaoTestMessage,
                action: { model.testYoudaoTranslation() }
            )
        }
    }

    private var baiduTranslationDetail: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("百度翻译")
                        .font(.system(size: 15, weight: .bold))
                    Text("百度翻译开放平台 · 需要 AppID 与密钥")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                activeServiceBadge
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            SettingsSeparator()
            SettingsFieldRow("AppID") {
                TextField("输入 APP ID", text: $model.baiduAppID)
                    .accessibilityLabel("百度翻译 AppID")
            }
            SettingsSeparator()
            onlineSecretRow(title: "密钥", placeholder: "输入百度翻译密钥",
                            text: $model.baiduSecretKey, reveals: $revealsBaiduSecret)
            SettingsSeparator()
            onlineTestRow(
                testing: model.baiduTesting,
                message: model.baiduTestMessage,
                action: { model.testBaiduTranslation() }
            )
        }
    }

    private var tencentTranslationDetail: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("腾讯翻译")
                        .font(.system(size: 15, weight: .bold))
                    Text("腾讯云机器翻译 TMT · 需要 SecretId 与 SecretKey")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                activeServiceBadge
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            SettingsSeparator()
            SettingsFieldRow("SecretId") {
                TextField("输入 SecretId", text: $model.tencentSecretID)
                    .accessibilityLabel("腾讯翻译 SecretId")
            }
            SettingsSeparator()
            onlineSecretRow(title: "SecretKey", placeholder: "输入 SecretKey",
                            text: $model.tencentSecretKey, reveals: $revealsTencentSecret)
            SettingsSeparator()
            SettingsRow("地域") {
                Picker("地域", selection: $model.tencentRegion) {
                    ForEach(TencentTranslationCredentials.commonRegions, id: \.id) { region in
                        Text(region.title).tag(region.id)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .foregroundStyle(Palette.ink)
                .tint(Palette.accent)
                .frame(width: 210, alignment: .trailing)
            }
            SettingsSeparator()
            onlineTestRow(
                testing: model.tencentTesting,
                message: model.tencentTestMessage,
                action: { model.testTencentTranslation() }
            )
        }
    }

    private func onlineSecretRow(title: String, placeholder: String,
                                 text: Binding<String>, reveals: Binding<Bool>) -> some View {
        SettingsFieldRow(title) {
            HStack(spacing: 8) {
                Group {
                    if reveals.wrappedValue { TextField(LocalizedStringKey(placeholder), text: text) }
                    else { SecureField(LocalizedStringKey(placeholder), text: text) }
                }
                .accessibilityLabel(Text(LocalizedStringKey(title)))
                Button { reveals.wrappedValue.toggle() } label: {
                    Image(systemName: reveals.wrappedValue ? "eye.slash" : "eye")
                        .foregroundStyle(Palette.muted)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                .help(reveals.wrappedValue ? "隐藏 API Key" : "显示 API Key")
                .accessibilityLabel(reveals.wrappedValue ? "隐藏 API Key" : "显示 API Key")
            }
        }
    }

    private func onlineTestRow(testing: Bool, message: String?, action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            if let message {
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if testing { ProgressView().controlSize(.small) }
            Button(action: action) {
                HStack(spacing: 5) {
                    Image(systemName: "bolt.horizontal")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("测试连接")
                }
            }
            .buttonStyle(QuietButton())
            .disabled(testing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var aiTranslationDetail: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("AI 翻译服务")
                        .font(.system(size: 15, weight: .bold))
                    Text(model.aiAPI.title)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                activeServiceBadge
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            SettingsSeparator()

            SettingsRow("配置来源") {
                Menu {
                    Button {
                        revealsAIKey = false
                        model.useManualAIConfiguration()
                    } label: {
                        if model.localAISource == nil { Label("手动配置", systemImage: "checkmark") }
                        else { Text("手动配置") }
                    }
                    Divider()
                    ForEach(LocalAISource.allCases, id: \.self) { source in
                        Button { importLocalAI(source) } label: {
                            if model.localAISource == source { Label(source.title, systemImage: "checkmark") }
                            else { Text(source.title) }
                        }
                    }
                } label: {
                    Text(model.localAISource?.title ?? L("手动配置"))
                }
                .fixedSize()
            }
            SettingsSeparator()
            SettingsRow("协议") {
                Picker("AI 协议", selection: Binding(
                    get: { model.aiAPI },
                    set: { model.selectAIAPI($0) }
                )) {
                    ForEach(AITranslationAPI.allCases) { api in
                        Text(api.title).tag(api)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .foregroundStyle(Palette.ink)
                .tint(Palette.accent)
                .frame(width: 210, alignment: .trailing)
            }
            SettingsSeparator()
            SettingsFieldRow("接口地址") {
                TextField(model.aiAPI.defaultBaseURL, text: $model.aiBaseURL)
                    .accessibilityLabel("AI 接口地址")
            }
            SettingsSeparator()
            SettingsFieldRow("模型") {
                aiModelField
            }
            if let message = model.aiModelFetchMessage {
                HStack(spacing: 6) {
                    Image(systemName: message.hasPrefix("已获取")
                          ? "checkmark.circle"
                          : message.hasPrefix("正在") ? "arrow.clockwise" : "exclamationmark.circle")
                    Text(!model.aiModels.isEmpty && !model.aiModel.isEmpty &&
                         !model.aiModels.contains(where: { $0.id == model.aiModel })
                         ? L("当前模型未出现在服务列表中，可从右侧改选。") : message)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 10.5))
                .foregroundStyle(message.hasPrefix("已获取")
                                 ? Palette.accent
                                 : message.hasPrefix("正在") ? Palette.muted : Palette.danger)
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
            }
            SettingsSeparator()
            if model.localAISource == .magpie {
                SettingsRow("API Key") {
                    Text("本机网关无需密钥").foregroundStyle(Palette.muted)
                }
            } else {
                aiCredentialField
            }
            SettingsSeparator()
            HStack(spacing: 10) {
                if let message = model.aiTestMessage {
                    Text(message)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if model.aiTesting { ProgressView().controlSize(.small) }
                Button {
                    model.testAITranslation()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.horizontal")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("测试连接")
                    }
                }
                .buttonStyle(QuietButton())
                .disabled(model.aiTesting)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func importLocalAI(_ source: LocalAISource) {
        do {
            let profile = try source.load()
            revealsAIKey = false
            model.applyLocalAIConfiguration(profile, from: source)
            if source == .magpie { model.fetchAIModels() }
            else if profile.model.isEmpty { model.aiTestMessage = L("已读取配置，请获取或填写模型。") }
        } catch {
            model.aiTestMessage = error.localizedDescription
        }
    }

    private var aiCredentialField: some View {
        SettingsFieldRow("API Key") {
            HStack(spacing: 8) {
                Group {
                    if revealsAIKey { TextField("输入 API Key", text: $model.aiAPIKey) }
                    else { SecureField("输入 API Key", text: $model.aiAPIKey) }
                }
                .accessibilityLabel("AI API Key")
                Button { revealsAIKey.toggle() } label: {
                    Image(systemName: revealsAIKey ? "eye.slash" : "eye")
                        .foregroundStyle(Palette.muted)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                .help(revealsAIKey ? "隐藏 API Key" : "显示 API Key")
                .accessibilityLabel(revealsAIKey ? "隐藏 API Key" : "显示 API Key")
            }
        }
    }

    private var aiModelField: some View {
        HStack(spacing: 7) {
            TextField(model.aiAPI.defaultModel, text: $model.aiModel)
                .accessibilityLabel("AI 模型")
                .layoutPriority(1)

            if !model.aiModels.isEmpty {
                Menu {
                    ForEach(model.aiModels) { option in
                        Button {
                            model.aiModel = option.id
                        } label: {
                            if option.title == option.id {
                                Text(option.id)
                            } else {
                                Text("\(option.title) · \(option.id)")
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 24, height: 24)
                        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.line))
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("选择已获取的模型")
                .accessibilityLabel("选择已获取的模型")
            }

            Button { model.fetchAIModels() } label: {
                HStack(spacing: 5) {
                    if model.aiModelFetching {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    Text(model.aiModelFetching ? "获取中" : "获取模型")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: true, vertical: false)
            .disabled(model.aiModelFetching)
            .help("从当前接口获取可用模型")
            .accessibilityLabel("获取 AI 模型列表")
        }
    }

    // MARK: - Capture & History

    private var captureSubtabOptions: [MSnipSegmentOption<CaptureSubtab>] {
        CaptureSubtab.allCases.map {
            MSnipSegmentOption(id: $0, title: $0.title, symbol: $0.symbol)
        }
    }

    private var captureAndHistoryContent: some View {
        Group {
            HStack {
                MSnipSegmentedControl(options: captureSubtabOptions, selection: $captureSubtab, compact: true)
                Spacer()
                if captureSubtab == .settings {
                    HStack(spacing: 8) {
                        Button { model.importImage() } label: {
                            Label("导入图片", systemImage: "photo.badge.plus")
                        }
                        .buttonStyle(QuietButton())
                        Button { model.capture() } label: {
                            Label("截取屏幕区域", systemImage: "viewfinder")
                        }
                        .buttonStyle(AccentButton())
                    }
                }
            }

            if captureSubtab == .settings {
                SettingsSection("截图与存储") {
                    SettingsToggle("保留截图历史", detail: "本机保存截图、标注与译文", isOn: $model.keepHistory)
                    SettingsSeparator()
                    SettingsToggle("自动清理缓存", detail: "自动删除超过所选天数的截图、录屏草稿与临时缓存，不清理任何配置", isOn: $model.autoCleanHistory)
                    SettingsSeparator()
                    SettingsRow("清理周期", detail: "支持自定义 1–365 天，默认 3 天") {
                        HStack(spacing: 6) {
                            TextField("天数", text: $cacheRetentionText)
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .font(.system(size: 12).monospacedDigit())
                                .multilineTextAlignment(.center)
                                .frame(width: 56)
                                .focused($cacheRetentionFocused)
                                .onSubmit { commitCacheRetentionText() }
                                .accessibilityLabel("清理周期")
                            Stepper("", value: $model.cacheRetentionDays, in: AppModel.cacheRetentionDayRange)
                                .labelsHidden()
                                .accessibilityLabel("调整清理天数")
                            Text("天")
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.secondaryInk)
                        }
                        .disabled(!model.autoCleanHistory)
                        .opacity(model.autoCleanHistory ? 1 : 0.5)
                    }
                    SettingsSeparator()
                    SettingsRow("本地存储") {
                        Button("在访达中打开") { openDataDirectory() }
                            .buttonStyle(QuietButton())
                    }
                    SettingsSeparator()
                    SettingsRow("清空截图历史", detail: "移除已保存的截图、识别文字和译文") {
                        Button("全部清除", role: .destructive) { confirmsClearHistory = true }
                            .buttonStyle(QuietButton())
                            .disabled(model.records.isEmpty)
                    }
                }
            } else {
                historyContent
            }
        }
    }

    private var historyContent: some View {
        SettingsSection("最近截图") {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(historySearchFocused ? Palette.accent : Palette.muted)
                TextField("搜索标题或识别文字", text: $model.search)
                    .textFieldStyle(.plain)
                    .focused($historySearchFocused)
                    .accessibilityLabel("搜索截图历史")
                if !model.search.isEmpty {
                    Button { model.search = ""; historySearchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill")
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                    .accessibilityLabel("清除历史搜索")
                }
                if !model.records.isEmpty {
                    Divider().frame(height: 14)
                    Button { confirmsClearHistory = true } label: {
                        Label("全部清除", systemImage: "trash")
                            .padding(.horizontal, 6)
                            .frame(height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                    .foregroundStyle(Palette.danger)
                    .accessibilityLabel("全部清除")
                }
            }
            .font(.system(size: 12)).padding(14)
            .contentShape(Rectangle())
            .onTapGesture { historySearchFocused = true }
            SettingsSeparator()
            if model.filteredRecords.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "photo.on.rectangle").font(.system(size: 24, weight: .light))
                    Text(model.records.isEmpty ? "暂无截图历史" : "没有匹配的记录").font(.system(size: 12))
                }
                .foregroundStyle(Palette.muted).frame(maxWidth: .infinity).padding(.vertical, 32)
            } else {
                ForEach(model.filteredRecords) { record in
                    SettingsHistoryRow(model: model, record: record)
                    if record.id != model.filteredRecords.last?.id { SettingsSeparator() }
                }
            }
        }
    }

    // MARK: - Efficiency Tools

    private var toolsSubtabOptions: [MSnipSegmentOption<ToolsSubtab>] {
        ToolsSubtab.allCases.map {
            MSnipSegmentOption(id: $0, title: $0.title, symbol: $0.symbol)
        }
    }

    private var toolsContent: some View {
        Group {
            HStack {
                MSnipSegmentedControl(options: toolsSubtabOptions, selection: $toolsSubtab, compact: true)
                Spacer()
            }

            switch toolsSubtab {
            case .clipboard:
                clipboardContent
            case .launcher:
                quickInputContent
            case .finderActions:
                finderActionsContent
            }
        }
    }

    private var clipboardContent: some View {
        SettingsSection("系统剪贴板") {
            SettingsToggle("记录剪贴板历史", detail: "支持文字、图片、GIF、视频和文件", isOn: $clipboard.monitorsSystem)
            SettingsSeparator()
            SettingsRow("保留时间", detail: "超过所选日期的记录会自动删除") {
                Picker("保留时间", selection: $clipboard.retentionDays) {
                    ForEach(ClipboardHistory.retentionOptions, id: \.self) { days in
                        Text(L("\(days) 天")).tag(days)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .foregroundStyle(Palette.ink)
                .tint(Palette.accent)
                .frame(width: 96, alignment: .trailing)
            }
            SettingsSeparator()
            SettingsRow("清除记录", detail: "删除本机保存的全部剪贴板历史") {
                Button("清除记录", role: .destructive) { clipboard.clear() }
                    .buttonStyle(QuietButton())
                    .disabled(clipboard.entries.isEmpty)
            }
        }
    }

    private var quickInputContent: some View {
        Group {
            SettingsSection("启动台") {
                HotkeyRow(title: "启动台", symbol: "magnifyingglass", settings: $model.variableNamingHotkey,
                          onRecordingChanged: model.setHotkeyCaptureActive)
                SettingsSeparator()
                SettingsActionRow(title: "自定义快捷操作", detail: "用 ${变量} 拼模板，启动台输入快捷语即可复制",
                                  symbol: "wand.and.stars") {
                    model.showQuickActions?()
                }
                SettingsSeparator()
                SettingsActionRow(title: "打开工具箱", detail: "已启用的工具箱插件聚合入口，支持单窗口独立打开",
                                  symbol: "wrench.and.screwdriver") {
                    model.showToolbox?()
                }
                SettingsSeparator()
                SettingsActionRow(title: "管理插件中心", detail: "启停内置原生插件、安装或导入 Web 扩展插件",
                                  symbol: "puzzlepiece.extension") {
                    model.showPlugins?()
                }
            }

            quickURLBookmarksSection

            SettingsSection("使用方法") {
                QuickInputGuideRow(
                    symbol: "globe",
                    title: "快速访问网址",
                    detail: "直接输入网址、域名或 localhost 地址回车打开；输入 web 浏览和管理常用网址收藏。",
                    example: "github.com / localhost:3000 / web"
                )
                SettingsSeparator()
                QuickInputGuideRow(
                    symbol: "magnifyingglass",
                    title: "搜索应用与文件",
                    detail: "输入应用名即可打开；也可以搜索本机文件并用访达显示。",
                    example: "Safari / 访达 / 项目文档"
                )
                SettingsSeparator()
                QuickInputGuideRow(
                    symbol: "textformat.abc",
                    title: "直接生成变量名",
                    detail: "输入中文或英文名称，选择小驼峰、大驼峰、下划线、短横线或常量格式。",
                    example: "用户登录 → userLogin / UserLogin / user_login"
                )
                SettingsSeparator()
                QuickInputGuideRow(
                    symbol: "chevron.left.forwardslash.chevron.right",
                    title: "用快捷语指定格式",
                    detail: "在内容前加入 xt、dt、snake、kebab 或 const，快速选择命名方式。",
                    example: "xt 用户登录 → userLogin"
                )
                SettingsSeparator()
                QuickInputGuideRow(
                    symbol: "wand.and.stars",
                    title: "自定义快捷操作",
                    detail: "在快捷操作里新建模板，例如「${姓名} ${手机号} ${邮箱}」，并给它一个快捷语。",
                    example: "testuser → 孙诗语 18641979837 echo81@example.net"
                )
                SettingsSeparator()
                QuickInputGuideRow(
                    symbol: "dice",
                    title: "生成随机测试数据",
                    detail: "输入 random 查看全部 12 种测试数据，或直接输入姓名、身份证、银行卡、公司、网址、时间戳。",
                    example: "random / 姓名 / sfz / yhk / 公司 / 网址 / ts"
                )
                SettingsSeparator()
                QuickInputGuideRow(
                    symbol: "paintpalette",
                    title: "颜色、时间戳与内置指令",
                    detail: "输入 #HEX 或 rgb() 即时互转色值，粘贴时间戳转换日期，输入截图、OCR、剪贴板直达功能。",
                    example: "#0C6EF3 → rgb(12, 110, 243) / hsl(215, 91%, 50%)"
                )
                SettingsSeparator()
                QuickInputGuideRow(
                    symbol: "power",
                    title: "系统电源与控制",
                    detail: "输入睡眠、锁屏、息屏、关机、重启、退出登录、屏保或清空废纸篓，关机/重启等会先弹窗确认。",
                    example: "睡眠 / sleep / 锁屏 / 关机 / 重启 / 息屏"
                )
            }
        }
    }

    private var quickURLBookmarksSection: some View {
        QuickURLBookmarksSection(model: model)
    }

    private var finderActionsContent: some View {
        Group {
            SettingsSection("访达扩展") {
                if finderActions.coverage == .allFolders {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(finderActions.fullDiskAccessGranted ? Palette.accent : Palette.inactiveDot)
                            .frame(width: 8, height: 8)
                        SettingsRowLabel(
                            title: "完整磁盘访问",
                            detail: finderActions.fullDiskAccessGranted
                                ? "已授权 · 可直接操作桌面、文稿等受保护目录"
                                : "操作桌面、文稿等受保护目录时需单独在系统隐私中授权一次"
                        )
                        Spacer(minLength: 12)
                        if finderActions.fullDiskAccessGranted {
                            Text("已授权")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Palette.accent)
                        } else {
                            Button("打开系统设置") {
                                PermissionDragCompanionController.shared.arm(
                                    for: .fullDiskAccess,
                                    checkGranted: {
                                        finderActions.refreshExtensionStatus()
                                        return finderActions.fullDiskAccessGranted
                                    },
                                    onGranted: {
                                        finderActions.refreshExtensionStatus()
                                    }
                                )
                                finderActions.openDiskAccessSettings()
                            }
                            .buttonStyle(QuietButton())
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: 48)
                    SettingsSeparator()
                }
                HStack(spacing: 10) {
                    Circle()
                        .fill(finderActions.extensionEnabled ? Palette.accent : Palette.inactiveDot)
                        .frame(width: 8, height: 8)
                    SettingsRowLabel(
                        title: "右键增强",
                        detail: finderActions.extensionEnabled ? "已启用" : "未启用"
                    )
                    Spacer(minLength: 12)
                    Button("系统设置") { finderActions.manageExtension() }
                        .buttonStyle(QuietButton())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(minHeight: 48)
                SettingsSeparator()
                SettingsRow("菜单层数", detail: finderActions.menuDepth == .two ? "新建文件、压缩、移动复制、应用和常用目录按类展开" : "操作直接显示在右键菜单") {
                    Picker("菜单层数", selection: $finderActions.menuDepth) {
                        ForEach(FinderMenuDepth.allCases, id: \.rawValue) { depth in
                            Text(LocalizedStringKey(depth.title)).tag(depth)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.accent)
                }
                SettingsSeparator()
                SettingsRow("操作范围") {
                    Picker("操作范围", selection: Binding(
                        get: { finderActions.coverage },
                        set: { finderActions.setCoverage($0) }
                    )) {
                        ForEach(FinderCoverage.allCases, id: \.rawValue) { coverage in
                            Text(LocalizedStringKey(coverage.title)).tag(coverage)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.accent)
                }
                if finderActions.coverage != .allFolders {
                    SettingsSeparator()
                    SettingsRow("操作文件夹", detail: finderActions.selectedFolder?.path ?? "尚未选择文件夹") {
                        HStack(spacing: 8) {
                            if finderActions.selectedFolder != nil {
                                Button("取消选择") { finderActions.clearFolder() }
                                    .buttonStyle(QuietButton())
                            }
                            Button("选择文件夹…") { finderActions.selectFolder() }
                                .buttonStyle(QuietButton())
                        }
                    }
                }
            }
            CollapsibleSettingsSection(
                "用应用打开",
                summary: finderActions.apps.isEmpty
                    ? L("尚未添加应用")
                    : finderActions.apps.map(\.title).joined(separator: "、"),
                count: finderActions.apps.count,
                isExpanded: $isOpenWithAppsExpanded
            ) {
                Button {
                    finderActions.addApps()
                    if !finderActions.apps.isEmpty { isOpenWithAppsExpanded = true }
                } label: {
                    Label("添加应用", systemImage: "plus.app")
                }
                .buttonStyle(QuietButton())
            } content: {
                if finderActions.apps.isEmpty {
                    Text("点击右上角「添加应用」，即可在访达右键菜单中用指定软件打开文件")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                } else {
                    ForEach(Array(finderActions.apps.enumerated()), id: \.element.id) { index, app in
                        if index > 0 { SettingsSeparator() }
                        FinderAppRow(app: app) { finderActions.removeApp(app.id) }
                    }
                }
            }
            CollapsibleSettingsSection(
                "常用目录",
                summary: finderActions.favorites.isEmpty
                    ? L("尚未添加目录")
                    : finderActions.favorites.map(\.title).joined(separator: "、"),
                count: finderActions.favorites.count,
                isExpanded: $isFavoritesExpanded
            ) {
                Button {
                    finderActions.addFavorite()
                    if !finderActions.favorites.isEmpty { isFavoritesExpanded = true }
                } label: {
                    Label("添加目录", systemImage: "folder.badge.plus")
                }
                .buttonStyle(QuietButton())
            } content: {
                if finderActions.favorites.isEmpty {
                    Text("点击右上角「添加目录」，即可在访达右键快速移动、复制或直达常用文件夹")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                } else {
                    ForEach(Array(finderActions.favorites.enumerated()), id: \.element.id) { index, favorite in
                        if index > 0 { SettingsSeparator() }
                        SettingsRow(favorite.title, detail: favorite.directory.path) {
                            Button {
                                finderActions.removeFavorite(favorite.id)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .foregroundStyle(Palette.muted)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                            .accessibilityLabel(Text("移除常用目录"))
                        }
                    }
                }
            }
            if let error = finderActions.settingsError {
                Text(error).font(.system(size: 11)).foregroundStyle(Palette.danger)
            }
        }
        .onAppear { finderActions.refreshExtensionStatus() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            finderActions.refreshExtensionStatus()
        }
    }

    private func commitCacheRetentionText() {
        let trimmed = cacheRetentionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed) else {
            cacheRetentionText = String(model.cacheRetentionDays)
            return
        }
        let clamped = AppModel.clampedCacheRetentionDays(parsed)
        model.cacheRetentionDays = clamped
        cacheRetentionText = String(clamped)
    }

    private func openDataDirectory() {
        if let directory = model.store?.directory { NSWorkspace.shared.open(directory) }
    }

    private func openConfigDirectory() {
        let dir = model.store?.directory ?? AppIdentity.supportDirectoryURL
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }
}

private struct PendingConfigurationImport: Identifiable {
    let id = UUID()
    let url: URL
    let plan: ConfigurationImport
}

private struct ConfigurationImportConfirmation: View {
    let pending: PendingConfigurationImport
    @ObservedObject var model: AppModel
    let onCancel: () -> Void
    let onApply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("导入配置", systemImage: "square.and.arrow.down")
                .font(.system(size: 18, weight: .semibold))
            Text("请核对备份信息，确认后将覆盖当前设置。")
                .font(.system(size: 12)).foregroundStyle(Palette.muted)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                        previewRow("备份文件", pending.url.lastPathComponent)
                        previewRow("导出时间", pending.plan.configuration.exportedAt.formatted(date: .abbreviated, time: .shortened))
                        previewRow("备份版本", "Trove \(pending.plan.configuration.appVersion) (\(pending.plan.configuration.buildNumber))")
                        previewRow("界面语言", pending.plan.appLanguage.nativeTitle)
                        previewRow("翻译引擎", pending.plan.provider.title)
                        previewRow("AI 接口", pending.plan.aiAPI.title)
                        previewRow("AI 接口地址", pending.plan.configuration.settings.translation.aiBaseURL)
                        previewRow("剪贴板保留天数", String(pending.plan.configuration.settings.clipboard.retentionDays))
                        previewRow("操作范围", L(pending.plan.coverage.title))
                        if let path = pending.plan.configuration.settings.finderActions.selectedFolderPath {
                            previewRow("备份操作文件夹", path)
                        }
                    }
                    Divider()
                    Text("将恢复通用、截图、翻译、剪贴板、六组快捷键、启动台和右键增强设置。")
                    Text("历史保留策略会立即生效，过期的截图或剪贴板记录可能被清理。")
                        .foregroundStyle(Palette.danger)
                    Text("系统授权保留本机状态；操作文件夹需在右键增强中重新选择并授权。")
                    if pending.plan.coverage == .allFolders {
                        Text("备份将启用所有文件夹范围，右键增强菜单会出现在本机有权访问的所有目录中。")
                    }
                    if pending.plan.changesAIEndpoint(in: model) {
                        Text("AI 接口已更改，请重新填写 API Key；本机保存的密钥未删除。")
                    }
                    if pending.plan.hasConflictingShortcuts {
                        Text("备份中的快捷键存在重复，导入后请在快捷键设置中调整。")
                            .foregroundStyle(Palette.danger)
                    }
                    if pending.plan.unavailableItemCount > 0 {
                        Text("未找到的目录或应用已跳过；整组都不可用时保留本机列表。")
                    }
                }
                .font(.system(size: 12)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 380)
            Divider()
            HStack {
                Spacer()
                Button("取消", action: onCancel).buttonStyle(QuietButton()).keyboardShortcut(.cancelAction)
                Button("确认导入", action: onApply)
                    .buttonStyle(AccentButton())
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.isBusy)
            }
        }
        .padding(24)
        .frame(width: 520)
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
    }

    private func previewRow(_ title: String, _ value: String) -> some View {
        GridRow(alignment: .top) {
            Text(LocalizedStringKey(title)).foregroundStyle(Palette.muted)
            Text(verbatim: value).frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct AccentColorPickerRow: View {
    @ObservedObject var model: AppModel
    @StoredState private var showsCustomPopover = false
    @StoredState private var hexDraft = ""
    @FocusState private var hexFocused: Bool

    var body: some View {
        HStack(spacing: 8) {
            ForEach(AppAccentColor.presets) { choice in
                let selected = model.accentColor == choice
                let fill = Color(nsColor: model.appearanceMode == .dark ? choice.darkNSColor : choice.lightNSColor)
                Button {
                    model.accentColor = choice
                } label: {
                    ZStack {
                        Circle()
                            .fill(fill)
                            .frame(width: 22, height: 22)
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 26, height: 26)
                    .contentShape(Circle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 13))
                .help(L(choice.titleKey))
                .accessibilityLabel(L(choice.titleKey))
            }

            let isCustom = model.accentColor == .custom
            let customFill = Color(nsColor: model.appearanceMode == .dark
                                   ? AppAccentColor.custom.darkNSColor
                                   : AppAccentColor.custom.lightNSColor)
            Button {
                hexDraft = model.customAccentHex
                showsCustomPopover.toggle()
            } label: {
                ZStack {
                    Circle()
                        .fill(isCustom
                              ? AnyShapeStyle(customFill)
                              : AnyShapeStyle(AngularGradient(
                                colors: [.red, .orange, .yellow, .green, .cyan, .blue, .purple, .pink, .red],
                                center: .center
                              )))
                        .frame(width: 22, height: 22)
                    if isCustom {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .fill(Palette.panel)
                            .frame(width: 10, height: 10)
                    }
                }
                .frame(width: 26, height: 26)
                .contentShape(Circle())
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 13))
            .help(L("自定义强调色"))
            .accessibilityLabel(L("自定义强调色"))
            .popover(isPresented: $showsCustomPopover, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("自定义强调色"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Palette.ink)

                    ColorPicker(
                        L("选择颜色"),
                        selection: Binding(
                            get: {
                                let sourceHex = AppAccentColor.normalizedHex(hexDraft) ?? model.customAccentHex
                                return Color(nsColor: AppAccentColor.nsColor(fromHex: sourceHex) ?? AppAccentColor.blue.lightNSColor)
                            },
                            set: { newColor in
                                hexDraft = AppAccentColor.hexString(from: NSColor(newColor))
                            }
                        ),
                        supportsOpacity: false
                    )
                    .font(.system(size: 12))

                    InputBoxSurface(cornerRadius: 7, minHeight: 30, horizontalPadding: 9,
                                    focused: hexFocused, onTapFocus: { hexFocused = true }) {
                        TextField("#0C6EF3", text: $hexDraft)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .focused($hexFocused)
                            .onSubmit { applyHex() }
                    }

                    HStack {
                        if let valid = AppAccentColor.normalizedHex(hexDraft) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(Color(nsColor: AppAccentColor.nsColor(fromHex: valid) ?? .systemBlue))
                                .frame(width: 18, height: 18)
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Palette.line, lineWidth: 0.75))
                            Text(valid)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Palette.secondaryInk)
                        } else {
                            Text(L("请输入 3 位或 6 位 Hex 颜色"))
                                .font(.system(size: 10.5))
                                .foregroundStyle(Palette.danger)
                        }
                        Spacer()
                        Button(L("应用")) { applyHex() }
                            .buttonStyle(AccentButton())
                            .disabled(AppAccentColor.normalizedHex(hexDraft) == nil)
                    }
                }
                .padding(12)
                .frame(width: 230)
                .background(Palette.panel)
            }
        }
    }

    private func applyHex() {
        guard let normalized = AppAccentColor.normalizedHex(hexDraft) else { return }
        hexDraft = normalized
        model.customAccentHex = normalized
        model.accentColor = .custom
        showsCustomPopover = false
    }
}

private struct MenuBarIconPicker: View {
    @Binding var selection: MenuBarIconStyle
    @Binding var customImageData: Data?
    let language: AppLanguage
    @StoredState private var showsPicker = false
    @StoredState private var showsImporter = false
    @StoredState private var errorMessage: String?
    @StoredState private var hovered = false

    var body: some View {
        Button { showsPicker.toggle() } label: {
            HStack(spacing: 8) {
                iconPreview(selection)
                    .frame(width: 18, height: 18)
                Text(AppLocalization.text(selection.titleKey, language: language))
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(hovered ? Palette.controlHover : Palette.controlBg,
                        in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help("选择菜单栏图标")
        .accessibilityLabel(
            Text(AppLocalization.text("菜单栏图标：", language: language))
                + Text(verbatim: AppLocalization.text(selection.titleKey, language: language))
        )
        .popover(isPresented: $showsPicker, arrowEdge: .bottom) {
            pickerPanel
        }
        .fileImporter(isPresented: $showsImporter, allowedContentTypes: [.image],
                      allowsMultipleSelection: false, onCompletion: importCustomIcon)
    }

    private var pickerPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("菜单栏图标")
                .font(.system(size: 13, weight: .semibold))

            HStack(spacing: 7) {
                ForEach(MenuBarIconStyle.allCases.filter { $0 != .custom }) { style in
                    styleButton(style)
                }
            }

            Divider()

            HStack(spacing: 8) {
                Button {
                    errorMessage = nil
                    showsImporter = true
                } label: {
                    Label(customImageData == nil ? "上传图标图片…" : "更换图标图片…",
                          systemImage: "square.and.arrow.up")
                }
                .buttonStyle(QuietButton())
                Spacer(minLength: 0)
                if customImageData != nil {
                    Button(selection == .custom ? "正在使用" : "使用图片") {
                        selection = .custom
                        showsPicker = false
                    }
                    .buttonStyle(QuietButton())
                    .disabled(selection == .custom)
                    Button {
                        customImageData = nil
                        if selection == .custom { selection = .system }
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(Palette.danger)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                    .help("移除自定义图标")
                    .accessibilityLabel("移除自定义菜单栏图标")
                }
            }
            .controlSize(.small)

            if let errorMessage {
                Text(errorMessage)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: 318)
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
    }

    private func styleButton(_ style: MenuBarIconStyle) -> some View {
        Button {
            selection = style
            showsPicker = false
        } label: {
            VStack(spacing: 5) {
                iconPreview(style)
                    .frame(width: 20, height: 18)
                Text(AppLocalization.text(style.titleKey, language: language))
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(selection == style ? Palette.accent : Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(width: 48, height: 52)
            .background(
                previewTint(style).opacity(selection == style ? 0.16 : 0.05),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(selection == style ? Palette.accent : Palette.line,
                            lineWidth: selection == style ? 1.5 : 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(Text(AppLocalization.text(style.titleKey, language: language)))
        .accessibilityLabel(Text(AppLocalization.text(style.titleKey, language: language)))
        .accessibilityAddTraits(selection == style ? .isSelected : [])
    }

    private func iconPreview(_ style: MenuBarIconStyle) -> some View {
        let image = BrandArtwork.menuBarImage(tintHex: style.colorHex,
                                              customImageData: style == .custom ? customImageData : nil)
        return Image(nsImage: image)
            .resizable()
            .renderingMode(image.isTemplate ? .template : .original)
            .scaledToFit()
            .foregroundStyle(Palette.ink)
    }

    private func importCustomIcon(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard let normalized = BrandArtwork.normalizedMenuBarIconData(from: data) else {
                    errorMessage = "无法读取这张图片，请改用 PNG、JPG、HEIC 或 TIFF。"
                    return
                }
                customImageData = normalized
                selection = .custom
                errorMessage = nil
                showsPicker = false
            } catch {
                errorMessage = "读取图片失败：\(error.localizedDescription)"
            }
        case .failure(let error):
            errorMessage = "选择图片失败：\(error.localizedDescription)"
        }
    }

    private func previewTint(_ style: MenuBarIconStyle) -> Color {
        style.colorHex.map(Color.init(hex:)) ?? Palette.ink
    }
}

private struct SettingsSection<Content: View>: View {
    let title: String
    var status: String?
    @ViewBuilder var content: Content

    init(_ title: String, status: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.status = status
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 4)
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Palette.line, lineWidth: 1))
            if let status {
                Label {
                    Text(L(status)).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.system(size: 11))
                .foregroundStyle(Palette.warning)
                .padding(.horizontal, 4)
            }
        }
    }
}

private struct CollapsibleSettingsSection<HeaderAction: View, Content: View>: View {
    let title: String
    let summary: String
    let count: Int
    @Binding var isExpanded: Bool
    @ViewBuilder var headerAction: HeaderAction
    @ViewBuilder var content: Content
    @StoredState private var headerHovered = false

    init(
        _ title: String,
        summary: String,
        count: Int,
        isExpanded: Binding<Bool>,
        @ViewBuilder headerAction: () -> HeaderAction,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.summary = summary
        self.count = count
        self._isExpanded = isExpanded
        self.headerAction = headerAction()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(LocalizedStringKey(title))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.leading, 4)
                Spacer(minLength: 8)
                headerAction
            }

            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text(summary)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(count == 0 ? Palette.muted : Palette.ink)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 8)
                        Text("\(count) \(L("项"))")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.secondaryInk)
                            .padding(.horizontal, 7)
                            .frame(height: 20)
                            .background(Palette.badgeBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(headerHovered ? Palette.controlHover.opacity(0.6) : Color.clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { headerHovered = $0 }

                if isExpanded {
                    SettingsSeparator()
                    content
                }
            }
            .frame(maxWidth: .infinity)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Palette.line, lineWidth: 1))
        }
    }
}

private struct SettingsSeparator: View {
    var body: some View {
        Rectangle().fill(Palette.divider).frame(height: 1).padding(.horizontal, 16)
    }
}

private struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control

    init(_ title: String, detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 16) {
            SettingsRowLabel(title: title, detail: detail)
            Spacer(minLength: 0)
            control.fixedSize(horizontal: true, vertical: false).controlSize(.small)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 46)
    }
}

private struct SettingsToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        SettingsRow(title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(Palette.accent)
                .accessibilityLabel(Text(LocalizedStringKey(title)))
        }
    }
}

private struct SettingsFieldRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @FocusState private var isFocused: Bool

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 16) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Palette.ink)
                .frame(width: 72, alignment: .leading)
            InputBoxSurface(cornerRadius: 7, minHeight: 30, horizontalPadding: 10,
                            focused: isFocused, onTapFocus: { isFocused = true }) {
                content
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .multilineTextAlignment(.leading)
                    .focused($isFocused)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
    }
}

private struct SettingsRowLabel: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Palette.ink)
            if let detail {
                Text(LocalizedStringKey(detail))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsActionRow: View {
    let title: String
    var detail: String?
    let symbol: String
    var shortcut: String?
    let action: () -> Void
    @StoredState private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                SettingsSymbolTile(symbol: symbol, accented: false, size: 28)
                SettingsRowLabel(title: title, detail: detail)
                Spacer(minLength: 0)
                if let shortcut { SettingsKeycap(text: shortcut) }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
            .background(hovered ? Palette.hoverSoft : Color.clear)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityLabel(Text(LocalizedStringKey(title)))
    }
}

private struct FinderAppRow: View {
    let app: FinderApp
    let onRemove: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: app.icon).resizable().interpolation(.high).frame(width: 30, height: 30)
                .accessibilityHidden(true)
            SettingsRowLabel(title: app.title, detail: app.resolvedURL()?.path ?? "找不到应用")
            Spacer(minLength: 0)
            Button(action: onRemove) {
                Image(systemName: "minus.circle")
                    .foregroundStyle(Palette.muted)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
            .accessibilityLabel(Text("移除应用"))
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
    }
}

private struct QuickInputGuideRow: View {
    let symbol: String
    let title: String
    let detail: String
    let example: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            SettingsSymbolTile(symbol: symbol, accented: false, size: 28)
            VStack(alignment: .leading, spacing: 4) {
                Text(LocalizedStringKey(title))
                    .font(.system(size: 12.5, weight: .medium))
                Text(LocalizedStringKey(detail))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Text(LocalizedStringKey(example))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 62)
    }
}

private struct SettingsKeycap: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(Palette.secondaryInk)
            .padding(.horizontal, 8)
            .frame(height: 23)
            .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
    }
}

private struct SettingsHistoryRow: View {
    @ObservedObject var model: AppModel
    let record: CaptureRecord
    @Environment(\.locale) private var locale
    @StoredState private var hovered = false

    private var localizedTitle: String {
        for prefix in ["长截图", "截图"] where record.title.hasPrefix(prefix) {
            return L(prefix) + String(record.title.dropFirst(prefix.count))
        }
        return record.title
    }

    var body: some View {
        HStack(spacing: 12) {
            if let image = model.store?.image(for: record) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 48, height: 36)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Palette.line, lineWidth: 1))
            } else {
                SettingsSymbolTile(symbol: "photo", size: 36)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(localizedTitle)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Text(record.createdAt.formatted(
                    .dateTime.month().day().hour().minute().locale(locale)
                ))
                .font(.system(size: 10.5))
                .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 8)
            Button { model.select(record) } label: {
                Image(systemName: "arrow.up.right")
                    .foregroundStyle(Palette.secondaryInk)
            }
            .buttonStyle(.borderless)
            .help("打开截图")
            .accessibilityLabel("打开截图")

            Button(role: .destructive) { model.delete(record) } label: {
                Image(systemName: "trash")
                    .foregroundStyle(Palette.danger)
            }
            .buttonStyle(.borderless)
            .help("删除截图")
            .accessibilityLabel("删除截图")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(hovered ? Palette.hoverSoft : Color.clear)
        .onHover { hovered = $0 }
    }
}

/// Horizontal quick-add bar that lets the user drag the running `.app` bundle
/// straight into macOS System Settings privacy lists instead of clicking "+"
/// and browsing folders.
private struct DraggableAppBundleBar: View {
    var compact = false
    private let appURL = Bundle.main.bundleURL.standardizedFileURL

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                    .resizable()
                    .frame(width: 20, height: 20)
                Text(appURL.lastPathComponent)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Image(systemName: "hand.draw")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.accent)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background(Palette.accentSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Palette.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
            .overlay {
                DraggableAppOverlay(appURL: appURL)
            }
            .help("按住拖到「系统设置」权限列表中即可直接添加")

            Text("拖到系统设置权限列表快速添加")
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.muted)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            if !compact {
                Button("定位应用") {
                    NSWorkspace.shared.activateFileViewerSelecting([appURL])
                }
                .buttonStyle(QuietButton())
            }
        }
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.vertical, compact ? 10 : 11)
    }
}

private struct QuickURLBookmarksSection: View {
    @ObservedObject var model: AppModel
    @StoredState private var titleDraft = ""
    @StoredState private var keywordDraft = ""
    @StoredState private var urlDraft = ""
    @StoredState private var validationMessage: String?

    var body: some View {
        SettingsSection("常用网址") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    TextField(L("名称（可选）"), text: $titleDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 120)
                    TextField(L("快捷词（如 gh）"), text: $keywordDraft)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 110)
                    TextField(L("网址，如 github.com"), text: $urlDraft)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addBookmark)
                    Button("添加") { addBookmark() }
                        .buttonStyle(QuietButton())
                        .disabled(urlDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let validationMessage {
                    Text(validationMessage)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.danger)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            if model.quickURLBookmarks.isEmpty {
                SettingsSeparator()
                Text("暂无收藏网址。在上方添加，或在启动台输入网址后选择「收藏到常用网址」。")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            } else {
                ForEach(model.quickURLBookmarks) { bookmark in
                    SettingsSeparator()
                    HStack(spacing: 10) {
                        Image(systemName: "globe")
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.accent)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(bookmark.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                if !bookmark.keyword.isEmpty {
                                    Text(bookmark.keyword)
                                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(Palette.accent)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                }
                            }
                            Text(bookmark.urlString)
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer(minLength: 8)
                        Button("打开") {
                            if let url = bookmark.url {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(QuietButton())
                        Button {
                            model.removeQuickURLBookmark(id: bookmark.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Palette.muted)
                                .frame(width: 24, height: 24)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                        .help(L("删除"))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                }
            }
        }
    }

    private func addBookmark() {
        if model.addQuickURLBookmark(title: titleDraft, keyword: keywordDraft, urlString: urlDraft) {
            titleDraft = ""
            keywordDraft = ""
            urlDraft = ""
            validationMessage = nil
        } else {
            validationMessage = L("请输入有效的网址或域名，例如 github.com 或 localhost:3000")
        }
    }
}

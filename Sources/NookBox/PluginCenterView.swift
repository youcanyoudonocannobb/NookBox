import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PluginCenterView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var manager: PluginManager
    let onOpenPlugin: (InstalledPlugin) -> Void

    @StoredState private var query = ""
    @StoredState private var selectedCategory: PluginCategory?
    @StoredState private var runtimeFilter: PluginRuntimeFilter = .all
    @StoredState private var installedOnly = false
    @StoredState private var showsRemoteDownloadSheet = false
    @StoredState private var remoteURLText = ""
    @StoredState private var remoteDownloadError: String?
    @FocusState private var searchFocused: Bool
    @FocusState private var remoteURLFocused: Bool

    private var items: [PluginDisplayItem] {
        manager.displayItems(
            query: query,
            category: selectedCategory,
            installedOnly: installedOnly,
            runtimeFilter: runtimeFilter
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            // Fixed sticky header: stays pinned while scrolling the plugin grid below.
            VStack(alignment: .leading, spacing: 12) {
                headerSection
                searchAndFilterBar
                statusBanner
            }
            .frame(maxWidth: 920, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .top)
            .background(Palette.barBg)

            Rectangle().fill(Palette.line).frame(height: 1)

            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    pluginGrid
                    launcherHintBanner
                }
                .frame(maxWidth: 920, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 18)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .background(Palette.background)
        }
        .sheet(isPresented: $showsRemoteDownloadSheet) {
            remoteDownloadSheet
        }
        .onAppear {
            manager.reloadInstalledPlugins()
        }
    }

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(L("插件中心"))
                        .font(.system(size: 16, weight: .bold))
                    Text("\(L("已启用")) \(manager.activePluginCount)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Palette.accentSoft, in: Capsule())
                    Text("\(L("原生")) \(manager.enabledNativeCount)/\(manager.nativePlugins.count) · \(L("扩展")) \(manager.installedPlugins.count)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Palette.muted)
                }
                Text(L("统一管理内置原生插件与 Web 扩展插件；原生插件支持按需启停与独立窗口单开，所有已启用插件均可在启动台搜索直达"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.secondaryInk)
            }
            Spacer(minLength: 8)
            HStack(spacing: 7) {
                Button {
                    importLocalPlugin()
                } label: {
                    Label(L("导入插件"), systemImage: "square.and.arrow.down")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7.5))

                Button {
                    remoteDownloadError = nil
                    showsRemoteDownloadSheet = true
                } label: {
                    Label(L("从链接下载"), systemImage: "icloud.and.arrow.down")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Palette.accent, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7.5))

                Menu {
                    Button {
                        if let starter = try? manager.createStarterPlugin() {
                            NSWorkspace.shared.activateFileViewerSelecting([starter.directoryURL])
                        }
                    } label: {
                        Label(L("新建示例插件"), systemImage: "sparkles")
                    }
                    Button {
                        NSWorkspace.shared.open(manager.installedDirectoryURL)
                    } label: {
                        Label(L("插件目录"), systemImage: "folder")
                    }
                    Divider()
                    Button {
                        manager.reloadInstalledPlugins()
                    } label: {
                        Label(L("重新加载"), systemImage: "arrow.clockwise")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 30, height: 30)
                        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
    }

    private var searchAndFilterBar: some View {
        VStack(alignment: .leading, spacing: 10) {
            InputBoxSurface(cornerRadius: 9, minHeight: 36, horizontalPadding: 11,
                            focused: searchFocused, fillColor: Palette.panel,
                            onTapFocus: { searchFocused = true }) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(searchFocused ? Palette.accent : Palette.muted)
                    TextField(L("搜索插件名称、关键词、作者或分类…"), text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .focused($searchFocused)
                    if !query.isEmpty {
                        Button { query = ""; searchFocused = true } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Palette.muted)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                    }
                }
            }

            HorizontalWheelScrollView(showsIndicators: false) {
                HStack(spacing: 6) {
                    filterChip(
                        title: L("全部插件"),
                        symbol: "square.grid.2x2",
                        count: manager.displayItems(query: "", category: nil, installedOnly: false, runtimeFilter: .all).count,
                        selected: !installedOnly && selectedCategory == nil && runtimeFilter == .all
                    ) {
                        installedOnly = false
                        selectedCategory = nil
                        runtimeFilter = .all
                    }
                    filterChip(
                        title: L("已启用"),
                        symbol: "checkmark.circle.fill",
                        count: manager.activePluginCount,
                        selected: installedOnly && selectedCategory == nil && runtimeFilter == .all
                    ) {
                        installedOnly = true
                        selectedCategory = nil
                        runtimeFilter = .all
                    }
                    filterChip(
                        title: L("内置原生"),
                        symbol: "macwindow.on.rectangle",
                        count: manager.nativePlugins.count,
                        selected: runtimeFilter == .native && selectedCategory == nil && !installedOnly
                    ) {
                        installedOnly = false
                        selectedCategory = nil
                        runtimeFilter = .native
                    }
                    filterChip(
                        title: L("扩展商店"),
                        symbol: "globe",
                        count: manager.displayItems(query: "", category: nil, installedOnly: false, runtimeFilter: .web).count,
                        selected: runtimeFilter == .web && selectedCategory == nil && !installedOnly
                    ) {
                        installedOnly = false
                        selectedCategory = nil
                        runtimeFilter = .web
                    }
                    ForEach(PluginCategory.allCases) { category in
                        let count = manager.displayItems(query: "", category: category, installedOnly: false, runtimeFilter: .all).count
                        filterChip(
                            title: category.title,
                            symbol: category.symbol,
                            count: count,
                            selected: !installedOnly && selectedCategory == category
                        ) {
                            installedOnly = false
                            runtimeFilter = .all
                            selectedCategory = category
                        }
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let err = manager.errorMessage, !err.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Palette.danger)
                Text(err)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Button { manager.errorMessage = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Palette.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.danger.opacity(0.3)))
        } else if let status = manager.statusMessage, !status.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.success)
                Text(status)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Button { manager.statusMessage = nil } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Palette.emeraldSoft, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.success.opacity(0.3)))
        }
    }

    @ViewBuilder
    private var pluginGrid: some View {
        if items.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "puzzlepiece.extension")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(Palette.muted)
                Text(L("暂无匹配的插件"))
                    .font(.system(size: 13.5, weight: .semibold))
                Text(L("试试更换关键词，或点击右上角「导入插件」添加本地 / 在线插件包"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.muted)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 44)
            .background(Palette.panel.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Palette.line))
        } else {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 12),
                    GridItem(.flexible(), spacing: 12)
                ],
                spacing: 12
            ) {
                ForEach(items) { item in
                    pluginCard(item)
                }
            }
        }
    }

    private func pluginCard(_ item: PluginDisplayItem) -> some View {
        let manifest = item.manifest
        let isInstalling = manager.installingIDs.contains(item.id)
        let isNativeDisabled = item.runtime == .native && !item.isNativeEnabled
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: manifest.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(isNativeDisabled ? Palette.muted : manifest.accentColor)
                    .frame(width: 40, height: 40)
                    .background(
                        (isNativeDisabled ? Palette.badgeBg : manifest.accentColor.opacity(0.14)),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(
                                isNativeDisabled ? Palette.line : manifest.accentColor.opacity(0.24),
                                lineWidth: 1
                            )
                    )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(manifest.localizedName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        if item.runtime == .web {
                            Text("v\(manifest.version)")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    HStack(spacing: 5) {
                        Text(item.source.badgeTitle)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(item.isInstalled ? Palette.accent : Palette.secondaryInk)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(item.isInstalled ? Palette.accentSoft : Palette.badgeBg, in: Capsule())
                        if let native = item.nativeDescriptor, native.isBackgroundService {
                            Text(L("系统服务"))
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(Palette.secondaryInk)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Palette.badgeBg, in: Capsule())
                        } else if item.runtime == .web {
                            Text(manifest.author)
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 4)

                if let native = item.nativeDescriptor {
                    Toggle("", isOn: Binding(
                        get: { manager.isNativeEnabled(native.nativeID) },
                        set: { manager.setNativeEnabled(native.nativeID, enabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(Palette.accent)
                    .help(item.isNativeEnabled ? L("停用此原生插件") : L("启用此原生插件"))
                }
            }

            Text(manifest.localizedDescription.isEmpty ? manifest.id : manifest.localizedDescription)
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .topLeading)

            HStack(spacing: 6) {
                if !manifest.keywords.isEmpty {
                    ForEach(manifest.keywords.prefix(3), id: \.self) { kw in
                        Text(kw)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Palette.badgeBg, in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))
                    }
                }
                Spacer(minLength: 4)

                if let native = item.nativeDescriptor {
                    if native.hasSettingsLink {
                        Button {
                            model.openPluginSettingsByID?(native.id)
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Palette.secondaryInk)
                                .frame(width: 27, height: 27)
                                .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line))
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
                        .help(L("偏好设置"))
                    }

                    if item.isNativeEnabled {
                        Button {
                            model.openPluginByID?(native.id)
                        } label: {
                            Label(L(native.openButtonTitleKey), systemImage: native.openButtonSymbol)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .frame(height: 27)
                                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
                    } else {
                        Text(L("已停用"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 9)
                            .frame(height: 27)
                            .background(Palette.badgeBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                } else if let installed = item.installed {
                    Button {
                        onOpenPlugin(installed)
                    } label: {
                        Label(L("打开"), systemImage: "macwindow.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 27)
                            .background(Palette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))

                    Menu {
                        Button {
                            onOpenPlugin(installed)
                        } label: {
                            Label(L("打开插件"), systemImage: "macwindow")
                        }
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([installed.directoryURL])
                        } label: {
                            Label(L("在访达中显示"), systemImage: "folder")
                        }
                        Button {
                            exportInstalledPlugin(installed)
                        } label: {
                            Label(L("导出插件"), systemImage: "square.and.arrow.up")
                        }
                        Divider()
                        Button(role: .destructive) {
                            manager.uninstall(pluginID: installed.id)
                        } label: {
                            Label(L("卸载"), systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.secondaryInk)
                            .frame(width: 27, height: 27)
                            .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                } else if let catalogItem = item.catalogItem {
                    Button {
                        _ = try? manager.installCatalogItem(catalogItem)
                    } label: {
                        HStack(spacing: 4) {
                            if isInstalling {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.down.circle.fill")
                                    .font(.system(size: 11))
                            }
                            Text(isInstalling ? L("安装中…") : L("下载安装"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 11)
                        .frame(height: 27)
                        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(Palette.accent.opacity(0.32), lineWidth: 1)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
                    .disabled(isInstalling)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(item.isInstalled ? Palette.accent.opacity(0.22) : Palette.line, lineWidth: 1)
        )
        .opacity(isNativeDisabled ? 0.78 : 1)
    }

    private var launcherHintBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Palette.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("所有已启用的原生插件与已安装的 Web 插件均可在启动台直接搜索并独立窗口运行"))
                    .font(.system(size: 11.5, weight: .semibold))
                Text(String(
                    format: L("按 %@ 唤起启动台，输入插件名称或关键词回车即可独立开窗；停用某原生插件会自动停止其后台服务并隐藏非核心入口。"),
                    model.variableNamingHotkey.symbol
                ))
                .font(.system(size: 10.5))
                .foregroundStyle(Palette.muted)
            }
            Spacer()
        }
        .padding(12)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Palette.line))
    }

    private var remoteDownloadSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("从链接下载"))
                .font(.system(size: 15, weight: .semibold))
            Text(L("输入插件下载链接（支持 .nookplugin / .zip / .html / plugin.json）"))
                .font(.system(size: 11.5))
                .foregroundStyle(Palette.secondaryInk)
            InputBoxSurface(cornerRadius: 8, minHeight: 36, horizontalPadding: 10,
                            focused: remoteURLFocused, onTapFocus: { remoteURLFocused = true }) {
                TextField("https://example.com/my-plugin.nookplugin", text: $remoteURLText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, design: .monospaced))
                    .focused($remoteURLFocused)
                    .onSubmit { startRemoteDownload() }
            }
            if let remoteDownloadError {
                Text(remoteDownloadError)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.danger)
            }
            HStack(spacing: 8) {
                Spacer()
                Button(L("取消")) {
                    showsRemoteDownloadSheet = false
                }
                .buttonStyle(QuietButton())
                Button {
                    startRemoteDownload()
                } label: {
                    HStack(spacing: 6) {
                        if manager.isDownloadingRemote {
                            ProgressView().controlSize(.mini)
                        }
                        Text(L("下载并安装"))
                    }
                }
                .buttonStyle(AccentButton())
                .disabled(manager.isDownloadingRemote || remoteURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .frame(width: 460)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
    }

    private func filterChip(title: String, symbol: String, count: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(selected ? .white.opacity(0.75) : Palette.muted)
            }
            .foregroundStyle(selected ? .white : Palette.ink)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(selected ? Palette.accent : Palette.controlBg, in: Capsule())
            .overlay(Capsule().stroke(selected ? Palette.accent : Palette.line, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func importLocalPlugin() {
        let panel = NSOpenPanel()
        panel.title = L("导入插件")
        panel.message = L("选择 .nookplugin、.zip、.html 文件或包含 plugin.json 的插件文件夹")
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.zip, .html, .folder]
        if let nookPlugin = UTType(filenameExtension: "nookplugin") {
            types.insert(nookPlugin, at: 0)
        }
        panel.allowedContentTypes = types
        if panel.runModal() == .OK, let url = panel.url {
            _ = try? manager.importPlugin(from: url)
        }
    }

    private func exportInstalledPlugin(_ plugin: InstalledPlugin) {
        let panel = NSSavePanel()
        panel.title = L("导出插件")
        panel.nameFieldStringValue = "\(PluginManager.sanitizedID(from: plugin.id)).nookplugin"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try manager.exportPlugin(plugin, to: url)
                manager.statusMessage = "\(L("已导出插件："))\(url.lastPathComponent)"
            } catch {
                manager.errorMessage = error.localizedDescription
            }
        }
    }

    private func startRemoteDownload() {
        remoteDownloadError = nil
        let target = remoteURLText
        Task { @MainActor in
            do {
                _ = try await manager.downloadAndInstall(from: target)
                remoteURLText = ""
                showsRemoteDownloadSheet = false
            } catch {
                remoteDownloadError = error.localizedDescription
            }
        }
    }
}

import AppKit
import SwiftUI

enum SystemToolkitSection: String, CaseIterable, Identifiable {
    case overview
    case memory
    case cpu
    case gpu
    case power
    case fans
    case keepAwake
    case uninstaller
    case cleanup
    case diskAnalyzer

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .overview: return "概览"
        case .memory: return "内存"
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .power: return "功耗"
        case .fans: return "风扇"
        case .keepAwake: return "保持唤醒"
        case .uninstaller: return "应用卸载"
        case .cleanup: return "空间清理"
        case .diskAnalyzer: return "磁盘分析"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .memory: return "memorychip"
        case .cpu: return "cpu"
        case .gpu: return "cube.transparent"
        case .power: return "bolt.fill"
        case .fans: return "fan"
        case .keepAwake: return "moon.zzz"
        case .uninstaller: return "shippingbox"
        case .cleanup: return "sparkles"
        case .diskAnalyzer: return "internaldrive"
        }
    }
}

@MainActor
final class SystemToolkitViewModel: ObservableObject {
    @Published var selectedSection: SystemToolkitSection = .overview
    @Published var diskFolders: [DiskFolderEntry] = []
    @Published var isScanningDisk = false
    @Published var installedApps: [InstalledAppEntry] = []
    @Published var isScanningApps = false
    @Published var appSearchQuery = ""
    @Published var pendingUninstallApp: InstalledAppEntry?
    @Published var uninstallIncludeRelated = true
    @Published var uninstallMessage: String?

    // Process monitor state (Memory tab)
    @Published var processes: [SystemProcessEntry] = []
    @Published var isLoadingProcesses = false
    @Published var isProcessesExpanded = true
    @Published var processSearchQuery = ""
    @Published var processSortField: SystemProcessSortField = .memory
    @Published var processSortAscending = false
    @Published var processActionMessage: String?
    @Published var processActionIsError = false
    @Published var copiedPID: Int32?
    @Published var selectedProcessDetail: SystemProcessDetail?
    @Published var pendingProcessAction: PendingProcessAction?

    struct PendingProcessAction: Identifiable {
        let entry: SystemProcessEntry
        let force: Bool
        var id: String { "\(entry.pid)-\(force)" }
    }

    private var didScanDisk = false
    private var didScanApps = false
    private var isFetchingProcesses = false
    private var processPollingTokens = Set<String>()
    private var processRefreshTimer: Timer?
    private var processNoticeTask: Task<Void, Never>?
    private var copiedPIDTask: Task<Void, Never>?

    deinit {
        processRefreshTimer?.invalidate()
        processNoticeTask?.cancel()
        copiedPIDTask?.cancel()
    }

    var filteredSortedProcesses: [SystemProcessEntry] {
        let filtered = SystemProcessMonitor.filter(processes, query: processSearchQuery)
        return SystemProcessMonitor.sort(filtered, by: processSortField, ascending: processSortAscending)
    }

    func setProcessSort(_ field: SystemProcessSortField) {
        if processSortField == field {
            processSortAscending.toggle()
        } else {
            processSortField = field
            processSortAscending = field.defaultAscending
        }
    }

    func startProcessPolling(token: String = "default") {
        processPollingTokens.insert(token)
        refreshProcesses(showSpinner: processes.isEmpty)
        guard processRefreshTimer == nil else { return }
        let timer = Timer(timeInterval: 2.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.selectedSection == .memory, self.isProcessesExpanded else { return }
                self.refreshProcesses(showSpinner: false)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        processRefreshTimer = timer
    }

    func stopProcessPolling(token: String? = nil) {
        if let token {
            processPollingTokens.remove(token)
            guard processPollingTokens.isEmpty else { return }
        } else {
            processPollingTokens.removeAll()
        }
        processRefreshTimer?.invalidate()
        processRefreshTimer = nil
    }

    func refreshProcesses(showSpinner: Bool = false) {
        if isFetchingProcesses { return }
        isFetchingProcesses = true
        if showSpinner { isLoadingProcesses = true }
        let runningApps = SystemProcessMonitor.captureRunningAppSnapshots()
        Task.detached(priority: .utility) {
            let list = SystemProcessMonitor.snapshotProcesses(runningApps: runningApps)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.processes = list
                self.isFetchingProcesses = false
                self.isLoadingProcesses = false
            }
        }
    }

    func openProcessDetail(_ entry: SystemProcessEntry) {
        let runningApps = SystemProcessMonitor.captureRunningAppSnapshots()
        let currentList = processes
        Task.detached(priority: .userInitiated) {
            let detail = SystemProcessMonitor.loadDetail(
                for: entry,
                allProcesses: currentList,
                runningApps: runningApps
            )
            await MainActor.run { [weak self] in
                self?.selectedProcessDetail = detail
            }
        }
    }

    func copyPID(_ pid: Int32) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(String(pid), forType: .string)
        copiedPID = pid
        showProcessNotice(String(format: L("已复制 PID：%d"), pid), isError: false)
        copiedPIDTask?.cancel()
        copiedPIDTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            if self?.copiedPID == pid { self?.copiedPID = nil }
        }
    }

    func performPendingProcessAction(_ action: PendingProcessAction) {
        pendingProcessAction = nil
        let result = SystemProcessMonitor.terminate(entry: action.entry, force: action.force)
        showProcessNotice(result.message, isError: !result.ok)
        if result.ok, selectedProcessDetail?.entry.pid == action.entry.pid {
            selectedProcessDetail = nil
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            self?.refreshProcesses(showSpinner: false)
        }
    }

    private func showProcessNotice(_ text: String, isError: Bool) {
        processActionMessage = text
        processActionIsError = isError
        processNoticeTask?.cancel()
        processNoticeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            self?.processActionMessage = nil
        }
    }

    func ensureDiskScan(force: Bool = false) {
        if isScanningDisk || (didScanDisk && !force) { return }
        isScanningDisk = true
        Task.detached(priority: .utility) {
            let entries = DiskAnalyzer.scanHomeFolders()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.diskFolders = entries
                self.didScanDisk = true
                self.isScanningDisk = false
            }
        }
    }

    func ensureAppScan(force: Bool = false) {
        if isScanningApps || (didScanApps && !force) { return }
        isScanningApps = true
        Task.detached(priority: .utility) {
            let apps = AppUninstaller.scanInstalledApps()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.installedApps = apps
                self.didScanApps = true
                self.isScanningApps = false
            }
        }
    }

    func uninstall(_ app: InstalledAppEntry, includeRelated: Bool) {
        let name = app.name
        Task.detached(priority: .userInitiated) {
            let res = AppUninstaller.moveToTrash(app, includeRelated: includeRelated)
            let updated = AppUninstaller.scanInstalledApps()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.installedApps = updated
                self.pendingUninstallApp = nil
                if res.failedCount == 0 {
                    self.uninstallMessage = String(format: L("已将「%@」及 %d 项关联文件移到废纸篓"), name, max(0, res.removedCount - 1))
                } else {
                    self.uninstallMessage = String(format: L("已移除 %d 项，有 %d 项未能移动（可能正在运行或受系统保护）"), res.removedCount, res.failedCount)
                }
            }
        }
    }
}

struct SystemToolkitView: View {
    @ObservedObject var status: SystemStatusController
    @ObservedObject var model: AppModel
    @ObservedObject var viewModel: SystemToolkitViewModel

    var onToggleDesktopIcons: () -> Void
    var onLockScreen: () -> Void
    var onScreenSaver: () -> Void
    var onEmptyTrash: () -> Void

    @StoredState private var monitorReason = "systemTab-\(UUID().uuidString)"

    private var thermalTint: Color {
        status.snapshot.thermalStatus.badgeColor
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Palette.line).frame(width: 1)
            ScrollView(showsIndicators: true) {
                VStack(alignment: .leading, spacing: 18) {
                    sectionContent
                }
                .frame(maxWidth: 880, alignment: .leading)
                .padding(.horizontal, 26)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .background(Palette.background)
        }
        .onAppear {
            status.startMonitoring(reason: monitorReason)
            if viewModel.selectedSection == .memory && viewModel.isProcessesExpanded {
                viewModel.startProcessPolling(token: monitorReason)
            }
            if viewModel.selectedSection == .diskAnalyzer { viewModel.ensureDiskScan() }
            if viewModel.selectedSection == .uninstaller { viewModel.ensureAppScan() }
        }
        .onDisappear {
            status.stopMonitoring(reason: monitorReason)
            viewModel.stopProcessPolling(token: monitorReason)
        }
        .onChange(of: viewModel.selectedSection) { _, section in
            if section == .memory && viewModel.isProcessesExpanded {
                viewModel.startProcessPolling(token: monitorReason)
            } else {
                viewModel.stopProcessPolling(token: monitorReason)
            }
            if section == .diskAnalyzer { viewModel.ensureDiskScan() }
            if section == .uninstaller { viewModel.ensureAppScan() }
            if section == .cleanup { status.scanCleanup() }
        }
        .onChange(of: viewModel.isProcessesExpanded) { _, expanded in
            if viewModel.selectedSection == .memory && expanded {
                viewModel.startProcessPolling(token: monitorReason)
            } else {
                viewModel.stopProcessPolling(token: monitorReason)
            }
        }
        .sheet(item: $viewModel.selectedProcessDetail) { detail in
            ProcessDetailSheet(
                detail: detail,
                onCopyPID: { viewModel.copyPID(detail.entry.pid) },
                onTerminate: {
                    viewModel.selectedProcessDetail = nil
                    Task { @MainActor in
                        viewModel.pendingProcessAction = .init(entry: detail.entry, force: false)
                    }
                },
                onForceKill: {
                    viewModel.selectedProcessDetail = nil
                    Task { @MainActor in
                        viewModel.pendingProcessAction = .init(entry: detail.entry, force: true)
                    }
                },
                onClose: { viewModel.selectedProcessDetail = nil }
            )
        }
        .alert(
            viewModel.pendingProcessAction?.force == true ? L("确认强制结束进程？") : L("确认终止进程？"),
            isPresented: Binding(
                get: { viewModel.pendingProcessAction != nil },
                set: { if !$0 { viewModel.pendingProcessAction = nil } }
            ),
            presenting: viewModel.pendingProcessAction
        ) { action in
            Button(L("取消"), role: .cancel) { viewModel.pendingProcessAction = nil }
            Button(action.force ? L("强制结束") : L("终止"), role: .destructive) {
                viewModel.performPendingProcessAction(action)
            }
        } message: { action in
            Text(String(
                format: action.force
                    ? L("将立即强制结束「%@」(PID %d)，未保存的数据可能会丢失。")
                    : L("将向「%@」(PID %d) 发送正常终止信号（SIGTERM）。"),
                action.entry.name,
                action.entry.pid
            ))
        }
        .alert(
            L("确认移到废纸篓？"),
            isPresented: Binding(
                get: { viewModel.pendingUninstallApp != nil },
                set: { if !$0 { viewModel.pendingUninstallApp = nil } }
            ),
            presenting: viewModel.pendingUninstallApp
        ) { app in
            Button(L("取消"), role: .cancel) { viewModel.pendingUninstallApp = nil }
            Button(L("移到废纸篓"), role: .destructive) {
                viewModel.uninstall(app, includeRelated: viewModel.uninstallIncludeRelated)
            }
        } message: { app in
            let extra = app.relatedURLs.isEmpty
                ? ""
                : String(format: L("（含 %d 个关联缓存/配置项）"), app.relatedURLs.count)
            Text(String(format: L("将「%@」%@移到废纸篓，可随时从废纸篓还原。"), app.name, extra))
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(SystemToolkitSection.allCases) { section in
                        sidebarItem(section)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 12)
            }

            Spacer(minLength: 8)
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack(spacing: 6) {
                Circle()
                    .fill(thermalTint)
                    .frame(width: 6, height: 6)
                Text(L("实时监测"))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                Spacer()
                Text("2s")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: 172)
        .background(Palette.sidebar)
    }

    private func sidebarItem(_ section: SystemToolkitSection) -> some View {
        let active = viewModel.selectedSection == section
        return Button {
            viewModel.selectedSection = section
        } label: {
            HStack(spacing: 8) {
                Image(systemName: section.symbol)
                    .font(.system(size: 12.5, weight: .medium))
                    .frame(width: 18)
                Text(L(section.titleKey))
                    .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                Spacer()
            }
            .foregroundStyle(active ? Color.white : Palette.ink.opacity(0.86))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                active ? Palette.accent : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch viewModel.selectedSection {
        case .overview: overviewSection
        case .memory: memorySection
        case .cpu: cpuSection
        case .gpu: gpuSection
        case .power: powerSection
        case .fans: fansSection
        case .keepAwake: keepAwakeSection
        case .uninstaller: uninstallerSection
        case .cleanup: cleanupSection
        case .diskAnalyzer: diskAnalyzerSection
        }
    }

    private func sectionHeader(title: String, subtitle: String, badge: String? = nil, onRefresh: (() -> Void)? = nil) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(L(title))
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Palette.ink)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.secondaryInk)
            }
            Spacer()
            if let badge {
                HStack(spacing: 5) {
                    Circle().fill(thermalTint).frame(width: 6, height: 6)
                    Text(badge)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(thermalTint)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(thermalTint.opacity(0.18), in: Capsule())
                .overlay(Capsule().strokeBorder(thermalTint.opacity(0.32), lineWidth: 0.75))
            }
            if let onRefresh {
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12.5, weight: .medium))
                        .frame(width: 30, height: 30)
                        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 8))
                .help(L("刷新"))
            }
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
    }

    private func metricCard(symbol: String, title: String, value: String, footer: String? = nil) -> some View {
        card {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: symbol)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                    Text(L(title))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                }
                Text(value)
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                if let footer {
                    Text(footer)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - 1. Overview

    private var overviewSection: some View {
        let snap = status.snapshot
        return Group {
            sectionHeader(
                title: "概览",
                subtitle: "\(snap.hostName) · macOS \(SystemStatusSnapshot.formattedOSVersion()) · \(L("运行")) \(SystemStatusSnapshot.formattedUptime(snap.uptime))",
                badge: L(snap.thermalStatus.titleKey),
                onRefresh: { status.refreshNow() }
            )

            if let banner = status.statusBanner {
                bannerRow(banner)
            }

            HStack(spacing: 12) {
                metricCard(symbol: "cpu", title: "CPU", value: SystemStatusSnapshot.formattedPercent(snap.cpuUsage), footer: String(format: L("%d 核心"), snap.cpuCoreCount))
                metricCard(symbol: "memorychip", title: "内存", value: SystemStatusSnapshot.formattedPercent(snap.memoryUsage), footer: "\(SystemStatusSnapshot.formattedMemoryBytes(snap.memoryUsedBytes)) / \(SystemStatusSnapshot.formattedMemoryBytes(snap.memoryTotalBytes))")
                metricCard(symbol: "internaldrive", title: "磁盘", value: SystemStatusSnapshot.formattedPercent(snap.diskUsage), footer: "\(L("可用")) \(SystemStatusSnapshot.formattedBytes(snap.diskFreeBytes))")
            }

            HStack(spacing: 12) {
                metricCard(symbol: "thermometer.medium", title: "CPU 温度", value: SystemStatusSnapshot.formattedTemperature(snap.cpuTemperature), footer: L("核心实时温度"))
                metricCard(symbol: "thermometer.sun", title: "GPU 温度", value: SystemStatusSnapshot.formattedTemperature(snap.gpuTemperature), footer: snap.ssdTemperature.map { String(format: "SSD %.1f °C", $0) } ?? (snap.gpuName ?? ""))
                metricCard(
                    symbol: "fan",
                    title: "风扇转速",
                    value: snap.fans.first.map { $0.rpm < 10 ? L("待机静音") : SystemStatusSnapshot.formattedRPM($0.rpm) } ?? L("无风扇静音"),
                    footer: snap.fans.isEmpty ? L("被动散热") : String(format: L("%d 个风扇"), snap.fans.count)
                )
            }

            card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("快捷系统控制"))
                        .font(.system(size: 13, weight: .semibold))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
                        quickTile(symbol: status.isLidSleepDisabled ? "laptopcomputer.slash" : "laptopcomputer", title: "合盖不休眠", active: status.isLidSleepDisabled, enabled: !status.isUpdatingLidSleep) {
                            status.toggleLidSleepDisabled()
                        }
                        quickTile(symbol: "menubar.arrow.up.rectangle", title: "自动隐藏菜单栏", active: status.isMenuBarAutoHidden) {
                            status.toggleMenuBarAutoHide()
                        }
                        quickTile(symbol: status.isDarkMode ? "moon.fill" : "sun.max.fill", title: status.isDarkMode ? "深色模式" : "浅色模式", active: status.isDarkMode) {
                            status.toggleDarkMode()
                        }
                        quickTile(symbol: status.desktopIconsHidden ? "eye.slash" : "eye", title: status.desktopIconsHidden ? "已隐藏桌面" : "桌面图标", active: status.desktopIconsHidden) {
                            onToggleDesktopIcons()
                            status.syncAppearanceAndDesktopState()
                        }
                        quickTile(symbol: status.isDockAutoHidden ? "dock.arrow.up.rectangle" : "dock.arrow.down.rectangle", title: status.isDockAutoHidden ? "自动隐藏 Dock" : "固定显示 Dock", active: status.isDockAutoHidden) {
                            status.toggleDockAutoHide()
                        }
                        quickTile(symbol: "lock.fill", title: "锁屏", active: false, action: onLockScreen)
                        quickTile(symbol: "sparkles.tv", title: "屏幕保护", active: false, action: onScreenSaver)
                        quickTile(symbol: "trash", title: "清空废纸篓", active: false, action: onEmptyTrash)
                    }
                }
            }

            deviceQuickControlsCard

            HStack(spacing: 12) {
                card {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("实时网络"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Palette.secondaryInk)
                            Text("↑ \(SystemStatusSnapshot.formattedByteRate(snap.uploadBytesPerSec))   ↓ \(SystemStatusSnapshot.formattedByteRate(snap.downloadBytesPerSec))")
                                .font(.system(size: 14, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                        }
                        Spacer()
                        if let ip = snap.localIP {
                            Button { status.copyLocalIP() } label: {
                                Label(status.copiedLocalIP ? L("已复制 IP") : ip, systemImage: status.copiedLocalIP ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Palette.controlHover, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                card {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L("菜单栏实时显示"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Palette.secondaryInk)
                            Text(L(model.menuBarStatsFormat.titleKey))
                                .font(.system(size: 14, weight: .semibold))
                        }
                        Spacer()
                        Picker("", selection: $model.menuBarStatsFormat) {
                            ForEach(MenuBarStatsFormat.allCases) { fmt in
                                Text(L(fmt.titleKey)).tag(fmt)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .foregroundStyle(Palette.ink)
                        .tint(Palette.accent)
                        .frame(width: 125)
                    }
                }
            }
        }
    }

    private func quickTile(symbol: String, title: String, active: Bool, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .frame(width: 15, height: 14)
                    .foregroundStyle(active ? Color.white : Palette.accent)
                Text(L(title))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(active ? Color.white : Palette.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(active ? Palette.accent : Palette.controlBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(active ? Color.clear : Palette.line, lineWidth: 0.75))
            .opacity(enabled ? 1 : 0.45)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Device & Connectivity Quick Controls Card

    private var deviceQuickControlsCard: some View {
        let qc = status.quickControls
        let battery = status.snapshot.battery
        return card {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(L("设备与连接控制"))
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Button {
                        status.refreshQuickControls()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
                    .help(L("刷新设备与连接状态"))
                }
                .padding(.bottom, 8)

                // 1. Battery / Power row
                batteryControlRow(battery)
                quickControlDivider

                // 2. Wi-Fi row
                wifiControlRow(qc.wifi)
                quickControlDivider

                // 3. Bluetooth row
                bluetoothControlRow(qc.bluetooth)
                quickControlDivider

                // 4. Volume row
                volumeControlRow(qc.audio)
                quickControlDivider

                // 5. Input Source row
                inputSourceControlRow(qc.inputSource)
            }
        }
    }

    private var quickControlDivider: some View {
        Rectangle()
            .fill(Palette.line.opacity(0.65))
            .frame(height: 0.75)
            .padding(.vertical, 7)
    }

    private func quickControlSettingsButton(_ urlString: String, help: String) -> some View {
        Button {
            status.openSystemSettings(urlString)
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 26, height: 26)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
        .help(help)
    }

    private func batteryControlRow(_ battery: SystemBatteryInfo) -> some View {
        let iconName: String = {
            guard battery.hasBattery else { return "powerplug.fill" }
            if battery.isCharging || battery.isOnAC { return "battery.100.bolt" }
            if battery.percent >= 75 { return "battery.100" }
            if battery.percent >= 50 { return "battery.75" }
            if battery.percent >= 25 { return "battery.50" }
            return "battery.25"
        }()
        let iconColor: Color = {
            if !battery.hasBattery { return SystemThermalStatus.normal.badgeColor }
            if battery.isCharging || battery.percent >= 30 { return SystemThermalStatus.normal.badgeColor }
            return SystemThermalStatus.hot.badgeColor
        }()
        let titleText: String = battery.hasBattery
            ? "\(L("电池")) · \(battery.percent)%"
            : L("电源 · 交流供电")
        let subtitleText: String = {
            var parts: [String] = []
            if battery.hasBattery {
                if battery.isCharging {
                    parts.append(L("正在充电"))
                } else if battery.isOnAC {
                    parts.append(L("已连接电源"))
                } else {
                    parts.append(L("使用电池"))
                }
                if let health = battery.healthPercent {
                    parts.append("\(L("健康度")) \(health)%")
                }
            } else {
                parts.append(L("已连接电源"))
            }
            if status.snapshot.isLowPowerMode {
                parts.append(L("低电量模式"))
            }
            return parts.joined(separator: " · ")
        }()
        return HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .monospacedDigit()
                Text(subtitleText)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button {
                viewModel.selectedSection = .power
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 24, height: 26)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
            .help(L("查看功耗与电池详情"))

            quickControlSettingsButton(SystemSettingsDeepLinks.battery, help: L("打开电池与电源设置"))
        }
        .padding(.vertical, 2)
    }

    private func wifiControlRow(_ wifi: SystemWiFiSnapshot) -> some View {
        let subtitle: String = {
            if !wifi.isAvailable { return L("无可用无线网卡") }
            if !wifi.isPoweredOn { return L("已关闭") }
            if let ssid = wifi.ssid { return ssid }
            if wifi.isConnected {
                return wifi.rssi != 0
                    ? String(format: L("已连接 (%d dBm)"), wifi.rssi)
                    : L("已连接")
            }
            return L("已开启 · 未连接")
        }()
        return HStack(spacing: 10) {
            Image(systemName: wifi.isPoweredOn ? "wifi" : "wifi.slash")
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(wifi.isConnected ? Palette.accent : (wifi.isPoweredOn ? Palette.ink : Palette.muted))
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text("Wi-Fi")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Menu {
                Button(wifi.isPoweredOn ? L("关闭 Wi-Fi") : L("开启 Wi-Fi")) {
                    status.toggleWiFi()
                }
                .disabled(!wifi.isAvailable || status.isUpdatingWiFi)
                if let ip = status.snapshot.localIP {
                    Button("\(L("复制局域网 IP")) (\(ip))") {
                        status.copyLocalIP()
                    }
                }
                Divider()
                Button(L("打开 Wi-Fi 设置…")) {
                    status.openSystemSettings(SystemSettingsDeepLinks.wifi)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("Wi-Fi 快捷操作"))

            Button {
                status.toggleWiFi()
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(wifi.isPoweredOn ? Palette.accent : Palette.muted)
                    .frame(width: 26, height: 26)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
            .disabled(!wifi.isAvailable || status.isUpdatingWiFi)
            .help(wifi.isPoweredOn ? L("关闭 Wi-Fi") : L("开启 Wi-Fi"))

            quickControlSettingsButton(SystemSettingsDeepLinks.wifi, help: L("打开 Wi-Fi 设置"))
        }
        .padding(.vertical, 2)
    }

    private func bluetoothControlRow(_ bt: SystemBluetoothSnapshot) -> some View {
        let subtitle: String = {
            if !bt.isAvailable { return L("无可用蓝牙设备") }
            if !bt.isPoweredOn { return L("已关闭") }
            let connected = bt.connectedDevices
            if connected.isEmpty {
                return bt.pairedDevices.isEmpty
                    ? L("已开启")
                    : String(format: L("已开启 · %d 台已配对"), bt.pairedDevices.count)
            }
            if connected.count == 1 {
                return "\(L("已连接")) · \(connected[0].name)"
            }
            return String(format: L("已连接 %d 台设备"), connected.count)
        }()
        return HStack(spacing: 10) {
            BluetoothGlyphShape()
                .stroke(
                    bt.isPoweredOn ? Palette.accent : Palette.muted,
                    style: StrokeStyle(lineWidth: 1.45, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 11, height: 15)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(L("蓝牙"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Menu {
                if bt.pairedDevices.isEmpty {
                    Text(L("暂无已配对蓝牙设备"))
                } else {
                    ForEach(bt.pairedDevices) { device in
                        Button {
                            status.toggleBluetoothDevice(device.id)
                        } label: {
                            HStack {
                                Text(device.name)
                                if device.isConnected {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                        .disabled(!bt.isPoweredOn)
                    }
                }
                Divider()
                Button(bt.isPoweredOn ? L("关闭蓝牙") : L("开启蓝牙")) {
                    status.toggleBluetooth()
                }
                Button(L("重启蓝牙")) {
                    status.restartBluetooth()
                }
                Divider()
                Button(L("打开蓝牙设置…")) {
                    status.openSystemSettings(SystemSettingsDeepLinks.bluetooth)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(status.isUpdatingBluetooth)
            .help(L("已配对蓝牙设备"))

            Button {
                status.toggleBluetooth()
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(bt.isPoweredOn ? Palette.accent : Palette.muted)
                    .frame(width: 26, height: 26)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
            .disabled(!bt.isAvailable || status.isUpdatingBluetooth)
            .help(bt.isPoweredOn ? L("关闭蓝牙") : L("开启蓝牙"))

            Button {
                status.restartBluetooth()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 26, height: 26)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
            .disabled(!bt.isAvailable || status.isUpdatingBluetooth)
            .help(L("重启蓝牙"))

            quickControlSettingsButton(SystemSettingsDeepLinks.bluetooth, help: L("打开蓝牙设置"))
        }
        .padding(.vertical, 2)
    }

    private func volumeControlRow(_ audio: SystemAudioSnapshot) -> some View {
        let effectiveVol = audio.isMuted ? 0 : audio.volume
        let speakerSymbol: String = {
            if audio.isMuted || effectiveVol <= 0.001 { return "speaker.slash.fill" }
            if effectiveVol < 0.34 { return "speaker.wave.1.fill" }
            if effectiveVol < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }()
        return HStack(spacing: 10) {
            Button {
                status.toggleOutputMute()
            } label: {
                Image(systemName: speakerSymbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(audio.isMuted ? Palette.muted : Palette.ink)
                    .frame(width: 24, height: 26)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
            .help(audio.isMuted ? L("取消静音") : L("静音"))

            Slider(
                value: Binding(
                    get: { audio.isMuted ? 0 : audio.volume },
                    set: { status.setOutputVolume($0) }
                ),
                in: 0...1
            )
            .tint(Palette.accent)
            .disabled(!audio.canControlVolume)

            Text("\(audio.effectivePercent)%")
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 36, alignment: .trailing)

            Menu {
                if audio.outputDevices.isEmpty {
                    Text(L("未检测到音频输出设备"))
                } else {
                    ForEach(audio.outputDevices) { dev in
                        Button {
                            status.selectAudioOutputDevice(dev.id)
                        } label: {
                            HStack {
                                Text(dev.name)
                                if dev.isDefault {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Divider()
                Button(audio.isMuted ? L("取消静音") : L("静音")) {
                    status.toggleOutputMute()
                }
                Button(L("打开声音设置…")) {
                    status.openSystemSettings(SystemSettingsDeepLinks.sound)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(audio.defaultDeviceName.isEmpty ? L("切换音频输出设备") : "\(L("当前输出"))：\(audio.defaultDeviceName)")

            quickControlSettingsButton(SystemSettingsDeepLinks.sound, help: L("打开声音设置"))
        }
        .padding(.vertical, 2)
    }

    private func inputSourceControlRow(_ input: SystemInputSourceSnapshot) -> some View {
        HStack(spacing: 10) {
            Button {
                status.cycleInputSource()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "keyboard")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("输入法"))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                        Text(input.currentName.isEmpty ? L("未知输入法") : input.currentName)
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("点击切换下一个输入法"))

            Spacer(minLength: 6)

            Menu {
                if input.sources.isEmpty {
                    Text(L("未检测到可用输入法"))
                } else {
                    ForEach(input.sources) { source in
                        Button {
                            status.selectInputSource(source.id)
                        } label: {
                            HStack {
                                Text(source.name)
                                if source.isSelected {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                }
                Divider()
                Button(L("打开输入法设置…")) {
                    status.openSystemSettings(SystemSettingsDeepLinks.keyboard)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 24, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("选择输入法"))

            quickControlSettingsButton(SystemSettingsDeepLinks.keyboard, help: L("打开输入法设置"))
        }
        .padding(.vertical, 2)
    }

    // MARK: - 2. Memory

    private var memorySection: some View {
        let snap = status.snapshot
        let total = max(1, Double(snap.memoryTotalBytes))
        return Group {
            sectionHeader(
                title: "内存",
                subtitle: "\(SystemStatusSnapshot.formattedMemoryBytes(snap.memoryUsedBytes)) / \(SystemStatusSnapshot.formattedMemoryBytes(snap.memoryTotalBytes)) · \(SystemStatusSnapshot.formattedPercent(snap.memoryUsage))",
                onRefresh: { status.sampleOnce() }
            )
            if let banner = status.statusBanner { bannerRow(banner) }

            card {
                VStack(alignment: .leading, spacing: 12) {
                    GeometryReader { geo in
                        let w = geo.size.width
                        HStack(spacing: 2) {
                            Rectangle().fill(Palette.accent).frame(width: max(2, w * CGFloat(Double(snap.memoryActiveBytes) / total)))
                            Rectangle().fill(Color.orange).frame(width: max(2, w * CGFloat(Double(snap.memoryWiredBytes) / total)))
                            Rectangle().fill(Color.purple).frame(width: max(2, w * CGFloat(Double(snap.memoryCompressedBytes) / total)))
                            Rectangle().fill(Color.green.opacity(0.65)).frame(width: max(2, w * CGFloat(Double(snap.memoryCachedBytes) / total)))
                            Spacer(minLength: 0)
                        }
                        .background(Color.primary.opacity(0.08))
                        .clipShape(Capsule())
                    }
                    .frame(height: 12)

                    HStack(spacing: 12) {
                        memoryStatDot(color: Palette.accent, title: "活跃内存", value: SystemStatusSnapshot.formattedMemoryBytes(snap.memoryActiveBytes))
                        memoryStatDot(color: .orange, title: "联动内存", value: SystemStatusSnapshot.formattedMemoryBytes(snap.memoryWiredBytes))
                        memoryStatDot(color: .purple, title: "已压缩", value: SystemStatusSnapshot.formattedMemoryBytes(snap.memoryCompressedBytes))
                        memoryStatDot(color: .green, title: "缓存文件", value: SystemStatusSnapshot.formattedMemoryBytes(snap.memoryCachedBytes))
                    }
                }
            }

            HStack(spacing: 12) {
                metricCard(symbol: "arrow.left.arrow.right", title: "交换内存 (Swap)", value: SystemStatusSnapshot.formattedMemoryBytes(snap.swapUsedBytes), footer: "\(L("总分配")) \(SystemStatusSnapshot.formattedMemoryBytes(snap.swapTotalBytes))")
                metricCard(symbol: "checkmark.circle", title: "空闲内存", value: SystemStatusSnapshot.formattedMemoryBytes(snap.memoryFreeBytes), footer: L("随时可分配"))
            }

            card {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("内存优化与自动释放"))
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(L("释放应用缓存与内存压力；可设置阈值自动触发（冷却 60 秒）。"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                    Spacer()
                    Toggle(L("自动释放"), isOn: $model.autoReleaseMemoryEnabled)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                    Picker("", selection: $model.autoReleaseMemoryThreshold) {
                        ForEach([75, 80, 85, 90], id: \.self) { t in Text("\(t)%").tag(t) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.accent)
                    .frame(width: 68)
                    Button {
                        status.optimizeMemory()
                    } label: {
                        HStack(spacing: 5) {
                            if status.isOptimizingMemory { ProgressView().controlSize(.small) }
                            Text(L("立即优化"))
                        }
                    }
                    .buttonStyle(AccentButton())
                    .disabled(status.isOptimizingMemory)
                }
            }

            memoryProcessesCard
        }
    }

    private var memoryProcessesCard: some View {
        let rows = viewModel.filteredSortedProcesses
        return card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            viewModel.isProcessesExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: viewModel.isProcessesExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Palette.secondaryInk)
                                .frame(width: 14)
                            Image(systemName: "list.bullet.rectangle.portrait")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(Palette.accent)
                            Text(L("进程"))
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(Palette.ink)
                            Text("\(rows.count)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundStyle(Palette.accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Palette.accentSoft, in: Capsule())
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 8)

                    if viewModel.isProcessesExpanded {
                        HStack(spacing: 6) {
                            Picker("", selection: $viewModel.processSortField) {
                                ForEach(SystemProcessSortField.allCases) { field in
                                    Text(L(field.titleKey)).tag(field)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .foregroundStyle(Palette.ink)
                            .tint(Palette.accent)
                            .frame(width: 82)
                            .onChange(of: viewModel.processSortField) { _, field in
                                viewModel.processSortAscending = field.defaultAscending
                            }

                            Button {
                                viewModel.processSortAscending.toggle()
                            } label: {
                                Image(systemName: viewModel.processSortAscending ? "arrow.up" : "arrow.down")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Palette.secondaryInk)
                                    .frame(width: 26, height: 26)
                                    .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
                            }
                            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6.5))
                            .help(viewModel.processSortAscending ? L("当前升序，点击切换降序") : L("当前降序，点击切换升序"))

                            Button {
                                viewModel.refreshProcesses(showSpinner: true)
                            } label: {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(Palette.secondaryInk)
                                    .frame(width: 26, height: 26)
                                    .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
                            }
                            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6.5))
                            .help(L("刷新进程列表"))
                        }
                    } else {
                        Text(L("点击展开查看与管理正在运行的进程"))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                    }
                }

                if viewModel.isProcessesExpanded {
                    HStack(spacing: 8) {
                        HStack(spacing: 7) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Palette.muted)
                            TextField(L("搜索进程名称、PID、用户或路径…"), text: $viewModel.processSearchQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                            if !viewModel.processSearchQuery.isEmpty {
                                Button { viewModel.processSearchQuery = "" } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 11))
                                        .foregroundStyle(Palette.muted)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(Palette.inputBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
                    }

                    if let msg = viewModel.processActionMessage {
                        HStack(spacing: 6) {
                            Image(systemName: viewModel.processActionIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(viewModel.processActionIsError ? Palette.danger : Palette.accent)
                            Text(msg)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(Palette.ink)
                            Spacer()
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            (viewModel.processActionIsError ? Palette.danger.opacity(0.1) : Palette.accentSoft),
                            in: RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                        )
                    }

                    // Sortable column header bar
                    HStack(spacing: 8) {
                        processColumnHeader(L("名称"), field: .name, alignment: .leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        processColumnHeader("PID", field: .pid, alignment: .trailing)
                            .frame(width: 62, alignment: .trailing)
                        processColumnHeader("CPU", field: .cpu, alignment: .trailing)
                            .frame(width: 66, alignment: .trailing)
                        processColumnHeader(L("内存"), field: .memory, alignment: .trailing)
                            .frame(width: 82, alignment: .trailing)
                        Text(L("操作"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 116, alignment: .trailing)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Palette.inputBg.opacity(0.75), in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                    if viewModel.isLoadingProcesses && rows.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L("正在读取系统进程…"))
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.secondaryInk)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else if rows.isEmpty {
                        Text(L("没有匹配的进程"))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 3) {
                                ForEach(rows.prefix(150)) { entry in
                                    processRow(entry)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                        .frame(maxHeight: 360)
                    }
                }
            }
        }
    }

    private func processColumnHeader(_ title: String, field: SystemProcessSortField, alignment: Alignment) -> some View {
        let active = viewModel.processSortField == field
        return Button {
            viewModel.setProcessSort(field)
        } label: {
            HStack(spacing: 3) {
                if alignment == .trailing, active {
                    Image(systemName: viewModel.processSortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 10.5, weight: active ? .bold : .semibold))
                if alignment == .leading, active {
                    Image(systemName: viewModel.processSortAscending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                }
            }
            .foregroundStyle(active ? Palette.accent : Palette.muted)
            .frame(maxWidth: .infinity, alignment: alignment)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func processRow(_ entry: SystemProcessEntry) -> some View {
        let isCopied = viewModel.copiedPID == entry.pid
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text(entry.name)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if entry.isCurrentProcess {
                        Text(L("当前"))
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Palette.accentSoft, in: Capsule())
                    }
                }
                Text("\(entry.user) · \(L(entry.stateDescriptionKey))")
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { viewModel.openProcessDetail(entry) }

            Text("\(entry.pid)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 62, alignment: .trailing)

            Text(String(format: "%.1f%%", entry.cpuPercent))
                .font(.system(size: 11, weight: entry.cpuPercent >= 25 ? .semibold : .regular, design: .monospaced))
                .foregroundStyle(entry.cpuPercent >= 50 ? Palette.danger : (entry.cpuPercent >= 20 ? Palette.warning : Palette.secondaryInk))
                .frame(width: 66, alignment: .trailing)

            Text(SystemStatusSnapshot.formattedMemoryBytes(entry.memoryBytes))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Palette.ink)
                .frame(width: 82, alignment: .trailing)

            HStack(spacing: 4) {
                processIconAction(symbol: "info.circle", help: L("查看详情")) {
                    viewModel.openProcessDetail(entry)
                }
                processIconAction(
                    symbol: isCopied ? "checkmark" : "doc.on.doc",
                    tint: isCopied ? Palette.accent : Palette.secondaryInk,
                    help: L("复制 PID")
                ) {
                    viewModel.copyPID(entry.pid)
                }
                processIconAction(
                    symbol: "stop.circle",
                    tint: entry.isSystemProtected ? Palette.muted.opacity(0.45) : Palette.warning,
                    disabled: entry.isSystemProtected,
                    help: L("终止")
                ) {
                    viewModel.pendingProcessAction = .init(entry: entry, force: false)
                }
                processIconAction(
                    symbol: "xmark.octagon",
                    tint: entry.isSystemProtected ? Palette.muted.opacity(0.45) : Palette.danger,
                    disabled: entry.isSystemProtected,
                    help: L("强制结束")
                ) {
                    viewModel.pendingProcessAction = .init(entry: entry, force: true)
                }
            }
            .frame(width: 116, alignment: .trailing)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Palette.inputBg.opacity(0.42), in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        .contextMenu {
            Button(L("查看详情")) { viewModel.openProcessDetail(entry) }
            Button(L("复制 PID")) { viewModel.copyPID(entry.pid) }
            Divider()
            Button(L("终止")) { viewModel.pendingProcessAction = .init(entry: entry, force: false) }
                .disabled(entry.isSystemProtected)
            Button(L("强制结束"), role: .destructive) { viewModel.pendingProcessAction = .init(entry: entry, force: true) }
                .disabled(entry.isSystemProtected)
        }
    }

    private func processIconAction(
        symbol: String,
        tint: Color = Palette.secondaryInk,
        disabled: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }

    private func memoryStatDot(color: Color, title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(L(title)).font(.system(size: 11)).foregroundStyle(Palette.secondaryInk)
            }
            Text(value).font(.system(size: 13.5, weight: .bold, design: .rounded)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 3. CPU

    private var cpuSection: some View {
        let snap = status.snapshot
        let cpuSensors = snap.sensors.filter { $0.kind == .cpu || $0.kind == .soc }
        return Group {
            sectionHeader(title: "CPU", subtitle: String(format: L("%d 核心 · 实时负载与温度曲线"), snap.cpuCoreCount), badge: SystemStatusSnapshot.formattedPercent(snap.cpuUsage))
            HStack(spacing: 12) {
                metricCard(symbol: "cpu", title: "当前占用", value: SystemStatusSnapshot.formattedPercent(snap.cpuUsage))
                metricCard(symbol: "thermometer.medium", title: "CPU 温度", value: SystemStatusSnapshot.formattedTemperature(snap.cpuTemperature))
                metricCard(symbol: "gauge.with.dots.needle.50percent", title: "平均负载", value: String(format: "%.2f", snap.loadAverage.first ?? 0), footer: snap.loadAverage.map { String(format: "%.2f", $0) }.joined(separator: " / "))
            }
            card {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("最近 60 秒负载趋势"))
                        .font(.system(size: 13, weight: .semibold))
                    CPUSparklineView(samples: status.cpuHistory)
                        .frame(height: 130)
                }
            }
            if !cpuSensors.isEmpty {
                sensorGridCard(title: "CPU 传感器", sensors: cpuSensors)
            }
        }
    }

    // MARK: - 4. GPU

    private var gpuSection: some View {
        let snap = status.snapshot
        let gpuSensors = snap.sensors.filter { $0.kind == .gpu }
        return Group {
            sectionHeader(title: "GPU", subtitle: snap.gpuName ?? L("图形处理器"))
            HStack(spacing: 12) {
                metricCard(symbol: "thermometer.sun", title: "GPU 温度", value: SystemStatusSnapshot.formattedTemperature(snap.gpuTemperature))
                metricCard(symbol: "internaldrive", title: "SSD 温度", value: SystemStatusSnapshot.formattedTemperature(snap.ssdTemperature))
            }
            if !gpuSensors.isEmpty {
                sensorGridCard(title: "GPU 传感器", sensors: gpuSensors)
            } else {
                card {
                    Text(L("当前硬件未暴露更多独立 GPU 传感器。"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.secondaryInk)
                }
            }
        }
    }

    // MARK: - 5. Power

    private var powerSection: some View {
        let bat = status.snapshot.battery
        return Group {
            sectionHeader(title: "功耗", subtitle: bat.hasBattery ? L("电池健康度、循环次数与电源状态") : L("当前设备使用交流电源供电"))
            HStack(spacing: 12) {
                metricCard(
                    symbol: bat.isOnAC ? "powerplug.fill" : "battery.75",
                    title: "电源状态",
                    value: bat.powerSourceName,
                    footer: status.snapshot.isLowPowerMode ? L("省电模式已开启") : L("正常性能模式")
                )
                if bat.hasBattery {
                    metricCard(
                        symbol: bat.isCharging ? "battery.100.bolt" : "battery.100",
                        title: "电池电量",
                        value: "\(bat.percent)%",
                        footer: bat.isCharging ? L("正在充电") : (bat.isOnAC ? L("已接通电源") : L("使用电池"))
                    )
                }
            }
            if bat.hasBattery {
                HStack(spacing: 12) {
                    metricCard(symbol: "heart.fill", title: "电池健康度", value: bat.healthPercent.map { "\($0)%" } ?? "—")
                    metricCard(symbol: "arrow.2.circlepath", title: "循环次数", value: bat.cycleCount.map { "\($0)" } ?? "—")
                    metricCard(symbol: "thermometer.medium", title: "电池温度", value: SystemStatusSnapshot.formattedTemperature(bat.temperatureC))
                }
            }
        }
    }

    // MARK: - 6. Fans (WonderBox-inspired layout!)

    private var fansSection: some View {
        let snap = status.snapshot
        return Group {
            sectionHeader(
                title: "风扇",
                subtitle: L("Apple SMC · 实时转速与核心温度传感器"),
                badge: snap.fans.isEmpty ? L("无风扇静音") : String(format: L("已连接 %d 个风扇"), snap.fans.count),
                onRefresh: { status.sampleOnce() }
            )

            HStack(spacing: 12) {
                metricCard(symbol: "thermometer.medium", title: "CPU 温度", value: SystemStatusSnapshot.formattedTemperature(snap.cpuTemperature))
                metricCard(symbol: "thermometer.sun", title: "GPU 温度", value: SystemStatusSnapshot.formattedTemperature(snap.gpuTemperature))
            }

            if snap.fans.isEmpty {
                card {
                    HStack(spacing: 14) {
                        Image(systemName: "fan.slash")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(Palette.muted)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("当前设备为被动散热（无风扇）"))
                                .font(.system(size: 14, weight: .semibold))
                            Text(L("静音运行中，温控由系统自动管理。"))
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.secondaryInk)
                        }
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                    ForEach(snap.fans) { fan in
                        card {
                            HStack(spacing: 16) {
                                FanGaugeView(rpm: fan.rpm, minRPM: fan.minRPM ?? 1000, maxRPM: fan.maxRPM ?? 6000)
                                    .frame(width: 68, height: 68)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(fan.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(Palette.secondaryInk)
                                    Text(fan.rpm < 10 ? L("待机静音") : String(format: "%.0f", fan.rpm))
                                        .font(.system(size: 24, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                    if let minR = fan.minRPM, let maxR = fan.maxRPM {
                                        Text("RPM · \(Int(minR))–\(Int(maxR))")
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(Palette.muted)
                                    }
                                }
                                Spacer()
                            }
                        }
                    }
                }

                fanControlCard(fans: snap.fans)
            }

            if !snap.sensors.isEmpty {
                sensorGridCard(title: "核心温度", subtitle: "逐项展示可读取的 CPU/GPU/SoC/SSD 传感器，不会估算缺失核心温度。", sensors: Array(snap.sensors.prefix(24)))
            }
        }
    }

    private func fanControlCard(fans: [SystemFanReading]) -> some View {
        let minRPM = fans.compactMap(\.minRPM).filter { $0 > 0 }.max() ?? 1_200
        let maxRPM = fans.compactMap(\.maxRPM).filter { $0 > minRPM }.min() ?? 6_000
        let clampedCustom = min(maxRPM, max(minRPM, status.customFanRPM))
        return card {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(L("控制模式"))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                    Spacer()
                    Text(L("应用模式时需管理员授权"))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                }

                HStack(spacing: 12) {
                    Text(L("风扇模式"))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.secondaryInk)

                    HStack(spacing: 2) {
                        ForEach(FanControlMode.allCases) { mode in
                            let active = status.selectedFanMode == mode
                            Button {
                                status.selectedFanMode = mode
                                if mode == .custom && (status.customFanRPM < minRPM || status.customFanRPM > maxRPM) {
                                    status.customFanRPM = (minRPM + maxRPM) / 2
                                }
                            } label: {
                                Text(L(mode.titleKey))
                                    .font(.system(size: 12, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? Color.white : Palette.ink)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 5)
                                    .background(
                                        active ? Palette.accent : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                    .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))

                    Spacer()
                }

                if status.selectedFanMode == .custom {
                    HStack(spacing: 12) {
                        Text(L("目标转速"))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.secondaryInk)
                        Slider(
                            value: Binding(
                                get: { clampedCustom },
                                set: { status.customFanRPM = $0 }
                            ),
                            in: minRPM...maxRPM,
                            step: 50
                        )
                        .tint(Palette.accent)
                        Text(SystemStatusSnapshot.formattedRPM(clampedCustom))
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(width: 82, alignment: .trailing)
                    }
                }

                if let banner = status.fanControlBanner {
                    let tint: Color = banner.tone == .success ? Palette.accent : Color.orange
                    HStack(spacing: 7) {
                        Image(systemName: banner.tone == .success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(tint)
                        Text(banner.message)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Palette.ink)
                        Spacer()
                        Button { status.dismissFanControlBanner() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Palette.muted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                HStack {
                    Text(status.appliedFanMode == .automatic
                         ? L("当前由系统自动管理风扇转速")
                         : String(format: L("当前模式：%@ · 退出前建议切回「自动」"), L(status.appliedFanMode.titleKey)))
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                    Spacer()
                    Button {
                        status.applyFanMode()
                    } label: {
                        HStack(spacing: 5) {
                            if status.isApplyingFanMode {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "checkmark.circle")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            Text(L("应用模式"))
                        }
                    }
                    .buttonStyle(AccentButton())
                    .disabled(status.isApplyingFanMode)
                }
            }
        }
    }

    private func sensorGridCard(title: String, subtitle: String? = nil, sensors: [SystemSensorReading]) -> some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Image(systemName: "thermometer.medium")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Palette.secondaryInk)
                    Text(L(title))
                        .font(.system(size: 13.5, weight: .semibold))
                }
                if let subtitle {
                    Text(L(subtitle))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.secondaryInk)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 136), spacing: 10)], spacing: 10) {
                    ForEach(sensors) { sensor in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L(sensor.kind.titleKey))
                                .font(.system(size: 10))
                                .foregroundStyle(Palette.muted)
                            Text(String(format: "%.1f °C", sensor.celsius))
                                .font(.system(size: 16, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(Palette.ink)
                            Text(sensor.name)
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(Palette.muted)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
                    }
                }
            }
        }
    }

    // MARK: - 7. Keep Awake

    private var keepAwakeSection: some View {
        Group {
            sectionHeader(title: "保持唤醒", subtitle: L("防止 Mac 自动休眠或熄屏，适合下载、演示与编译任务"))
            card {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Image(systemName: status.isKeepAwakeActive ? "moon.zzz.fill" : "moon.zzz")
                            .font(.system(size: 28, weight: .medium))
                            .foregroundStyle(status.isKeepAwakeActive ? Palette.accent : Palette.muted)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(status.isKeepAwakeActive ? L("正在保持唤醒") : L("当前未启用保持唤醒"))
                                .font(.system(size: 16, weight: .bold))
                            if let remaining = status.keepAwakeRemainingSeconds {
                                Text(String(format: L("剩余时间：%@"), SystemStatusSnapshot.formattedCountdown(remaining)))
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundStyle(Palette.accent)
                            } else if status.isKeepAwakeActive {
                                Text(L("持续保持，直到手动停止或退出应用"))
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Palette.secondaryInk)
                            } else {
                                Text(L("选择下方时长后点击开始"))
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Palette.secondaryInk)
                            }
                        }
                        Spacer()
                        Button {
                            status.toggleKeepAwake()
                        } label: {
                            Text(L(status.isKeepAwakeActive ? "停止保持" : "开始保持"))
                        }
                        .buttonStyle(AccentButton())
                    }

                    HStack(spacing: 8) {
                        ForEach(KeepAwakeDuration.allCases) { duration in
                            let selected = status.selectedKeepAwakeDuration == duration
                            Button {
                                status.startKeepAwake(duration: duration)
                            } label: {
                                Text(L(duration.titleKey))
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(selected && status.isKeepAwakeActive ? Color.white : Palette.ink)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 9)
                                    .background(selected && status.isKeepAwakeActive ? Palette.accent : Palette.controlBg, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 8. Cleanup

    private var cleanupSection: some View {
        Group {
            sectionHeader(
                title: "空间清理",
                subtitle: L("安全扫描用户缓存、应用日志与临时文件，不触碰文档与废纸篓"),
                onRefresh: { status.scanCleanup() }
            )
            if let banner = status.statusBanner { bannerRow(banner) }
            card {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L("预计可回收空间"))
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.secondaryInk)
                            Text(status.isScanningCleanup
                                 ? L("正在扫描…")
                                 : SystemStatusSnapshot.formattedBytes(status.reclaimableReport?.totalBytes ?? 0))
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .monospacedDigit()
                            if let count = status.reclaimableReport?.itemCount, !status.isScanningCleanup {
                                Text(String(format: L("共 %d 个可安全清理文件"), count))
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                        Spacer()
                        Button { status.scanCleanup() } label: { Text(L("重新扫描")) }
                            .buttonStyle(QuietButton())
                            .disabled(status.isScanningCleanup || status.isCleaning)
                        Button { status.cleanNow() } label: {
                            HStack(spacing: 5) {
                                if status.isCleaning { ProgressView().controlSize(.small) }
                                Text(L("一键清理"))
                            }
                        }
                        .buttonStyle(AccentButton())
                        .disabled(status.isCleaning || status.isScanningCleanup)
                    }
                    Divider().opacity(0.45)
                    ForEach(SystemCleanupCategory.allCases) { cat in
                        HStack(spacing: 10) {
                            Image(systemName: cat.symbol)
                                .font(.system(size: 14))
                                .foregroundStyle(Palette.accent)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L(cat.titleKey)).font(.system(size: 13, weight: .semibold))
                                Text(L(cat.detailKey)).font(.system(size: 11.5)).foregroundStyle(Palette.secondaryInk)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }

    // MARK: - 9. Disk Analyzer

    private var diskAnalyzerSection: some View {
        let snap = status.snapshot
        let maxFolderSize = max(UInt64(1), viewModel.diskFolders.first?.sizeBytes ?? 1)
        return Group {
            sectionHeader(
                title: "磁盘分析",
                subtitle: "\(L("总容量")) \(SystemStatusSnapshot.formattedBytes(snap.diskTotalBytes)) · \(L("可用")) \(SystemStatusSnapshot.formattedBytes(snap.diskFreeBytes))",
                onRefresh: { viewModel.ensureDiskScan(force: true) }
            )
            card {
                VStack(alignment: .leading, spacing: 10) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.08))
                            Capsule().fill(Palette.accent).frame(width: geo.size.width * CGFloat(min(1, max(0, snap.diskUsage))))
                        }
                    }
                    .frame(height: 12)
                    HStack {
                        Text("\(L("已用")) \(SystemStatusSnapshot.formattedBytes(snap.diskUsedBytes)) (\(SystemStatusSnapshot.formattedPercent(snap.diskUsage)))")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        Text("\(L("可用")) \(SystemStatusSnapshot.formattedBytes(snap.diskFreeBytes))")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                }
            }
            card {
                VStack(alignment: .leading, spacing: 12) {
                    Text(L("常用目录占用排行"))
                        .font(.system(size: 13.5, weight: .semibold))
                    if viewModel.isScanningDisk {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L("正在统计目录大小…")).font(.system(size: 12)).foregroundStyle(Palette.secondaryInk)
                        }
                        .padding(.vertical, 12)
                    } else if viewModel.diskFolders.isEmpty {
                        Text(L("暂无目录数据")).font(.system(size: 12)).foregroundStyle(Palette.secondaryInk)
                    } else {
                        ForEach(viewModel.diskFolders) { folder in
                            HStack(spacing: 10) {
                                Text(folder.name)
                                    .font(.system(size: 12.5, weight: .medium))
                                    .frame(width: 96, alignment: .leading)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.06))
                                        Capsule().fill(Palette.accent.opacity(0.85))
                                            .frame(width: max(4, geo.size.width * CGFloat(Double(folder.sizeBytes) / Double(maxFolderSize))))
                                    }
                                }
                                .frame(height: 8)
                                Text(SystemStatusSnapshot.formattedBytes(folder.sizeBytes))
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .frame(width: 78, alignment: .trailing)
                                Button {
                                    NSWorkspace.shared.activateFileViewerSelecting([folder.url])
                                } label: {
                                    Image(systemName: "folder")
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(Palette.secondaryInk)
                                        .frame(width: 24, height: 24)
                                }
                                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
                                .help(L("在访达中显示"))
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 10. App Uninstaller

    private var uninstallerSection: some View {
        let query = viewModel.appSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let apps = query.isEmpty ? viewModel.installedApps : viewModel.installedApps.filter {
            $0.name.lowercased().contains(query) || $0.bundleID.lowercased().contains(query)
        }
        return Group {
            sectionHeader(
                title: "应用卸载",
                subtitle: L("扫描已安装第三方应用及关联缓存/配置，安全移到废纸篓"),
                onRefresh: { viewModel.ensureAppScan(force: true) }
            )
            if let message = viewModel.uninstallMessage {
                bannerRow(SystemStatusBanner(message: message, tone: .success))
            }
            card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").font(.system(size: 11.5)).foregroundStyle(Palette.muted)
                            TextField(L("搜索应用名称或 Bundle ID…"), text: $viewModel.appSearchQuery)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Palette.inputBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))

                        Toggle(L("同时清理关联残留"), isOn: $viewModel.uninstallIncludeRelated)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .fixedSize()
                    }

                    if viewModel.isScanningApps {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(L("正在扫描已安装应用…")).font(.system(size: 12)).foregroundStyle(Palette.secondaryInk)
                        }
                        .padding(.vertical, 16)
                    } else if apps.isEmpty {
                        Text(L("未找到匹配的第三方应用")).font(.system(size: 12.5)).foregroundStyle(Palette.secondaryInk).padding(.vertical, 12)
                    } else {
                        Divider().opacity(0.4)
                        ForEach(apps.prefix(40)) { app in
                            HStack(spacing: 10) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.url.path))
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 28, height: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(app.name)
                                        .font(.system(size: 13, weight: .semibold))
                                        .lineLimit(1)
                                    Text("v\(app.version) · \(app.bundleID)" + (app.relatedURLs.isEmpty ? "" : " · \(String(format: L("%d 项残留"), app.relatedURLs.count))"))
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(Palette.muted)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                                Spacer()
                                Text(SystemStatusSnapshot.formattedBytes(app.totalSizeBytes))
                                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(Palette.secondaryInk)
                                Button(L("卸载")) {
                                    viewModel.pendingUninstallApp = app
                                }
                                .buttonStyle(QuietButton())
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }
        }
    }

    private func bannerRow(_ banner: SystemStatusBanner) -> some View {
        let tint: Color = switch banner.tone {
        case .success: Palette.accent
        case .info: Palette.accent
        case .warning: Color.orange
        }
        return HStack(spacing: 8) {
            Image(systemName: banner.tone == .success ? "checkmark.circle.fill" : "info.circle.fill")
                .foregroundStyle(tint)
            Text(banner.message).font(.system(size: 12.5, weight: .semibold))
            Spacer()
            Button {
                status.dismissBanner()
                viewModel.uninstallMessage = nil
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.muted)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct CPUSparklineView: View {
    let samples: [Double]

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let pts = samples.isEmpty ? [0, 0] : (samples.count == 1 ? [samples[0], samples[0]] : samples)
            let step = w / CGFloat(max(1, pts.count - 1))

            ZStack {
                VStack(spacing: 0) {
                    Divider().opacity(0.25)
                    Spacer()
                    Divider().opacity(0.25)
                    Spacer()
                    Divider().opacity(0.25)
                }

                Path { path in
                    path.move(to: CGPoint(x: 0, y: h))
                    for (idx, val) in pts.enumerated() {
                        let x = CGFloat(idx) * step
                        let y = h * (1 - CGFloat(min(1, max(0, val))))
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                    path.addLine(to: CGPoint(x: CGFloat(pts.count - 1) * step, y: h))
                    path.closeSubpath()
                }
                .fill(LinearGradient(colors: [Palette.accent.opacity(0.28), Palette.accent.opacity(0.02)], startPoint: .top, endPoint: .bottom))

                Path { path in
                    for (idx, val) in pts.enumerated() {
                        let x = CGFloat(idx) * step
                        let y = h * (1 - CGFloat(min(1, max(0, val))))
                        if idx == 0 { path.move(to: CGPoint(x: x, y: y)) }
                        else { path.addLine(to: CGPoint(x: x, y: y)) }
                    }
                }
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct FanGaugeView: View {
    let rpm: Double
    let minRPM: Double
    let maxRPM: Double

    private var progress: Double {
        guard rpm >= 10 else { return 0.03 }
        let span = max(1, maxRPM - minRPM)
        return min(1, max(0.08, (rpm - minRPM) / span))
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Palette.accent.opacity(0.18), lineWidth: 7)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(Palette.accent, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: "fan.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Palette.ink.opacity(0.82))
        }
    }
}

private struct ProcessDetailSheet: View {
    let detail: SystemProcessDetail
    let onCopyPID: () -> Void
    let onTerminate: () -> Void
    let onForceKill: () -> Void
    let onClose: () -> Void

    private var appIcon: NSImage? {
        if let bundlePath = detail.bundleURLPath {
            return NSWorkspace.shared.icon(forFile: bundlePath)
        }
        if FileManager.default.fileExists(atPath: detail.entry.executablePath) {
            return NSWorkspace.shared.icon(forFile: detail.entry.executablePath)
        }
        return nil
    }

    var body: some View {
        let entry = detail.entry
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                if let appIcon {
                    Image(nsImage: appIcon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 40, height: 40)
                } else {
                    Image(systemName: "gearshape.2.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 40, height: 40)
                        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name)
                        .font(.system(size: 16, weight: .bold))
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("PID \(entry.pid)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Palette.accentSoft, in: Capsule())
                        Text("\(L("用户"))：\(entry.user)")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondaryInk)
                        Text("· \(L(entry.stateDescriptionKey))")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                    }
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 26, height: 26)
                        .background(Palette.controlBg, in: Circle())
                        .overlay(Circle().stroke(Palette.line))
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 10) {
                statBox(title: L("内存占用"), value: SystemStatusSnapshot.formattedMemoryBytes(entry.memoryBytes))
                statBox(title: "RSS", value: SystemStatusSnapshot.formattedMemoryBytes(entry.rssBytes))
                statBox(title: "CPU", value: String(format: "%.1f%%", entry.cpuPercent))
                statBox(title: L("运行时长"), value: entry.elapsedTime)
            }

            VStack(alignment: .leading, spacing: 8) {
                detailRow(L("父进程 (PPID)"), value: detail.parentName.map { "\($0) (\(entry.ppid))" } ?? "\(entry.ppid)")
                if let bundleID = entry.bundleID, !bundleID.isEmpty {
                    detailRow("Bundle ID", value: bundleID)
                }
                if let launchDate = detail.launchDate {
                    detailRow(
                        L("启动时间"),
                        value: launchDate.formatted(.dateTime.year().month().day().hour().minute().second().locale(AppLanguage.stored.locale))
                    )
                }
                detailRow(L("可执行路径"), value: entry.executablePath, monospaced: true)
                detailRow(L("启动命令"), value: detail.commandLine, monospaced: true, multiline: true)
            }
            .padding(12)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))

            HStack(spacing: 8) {
                Button {
                    onCopyPID()
                } label: {
                    Label(L("复制 PID"), systemImage: "doc.on.doc")
                }
                .buttonStyle(QuietButton())

                if FileManager.default.fileExists(atPath: detail.bundleURLPath ?? entry.executablePath) {
                    Button {
                        let target = URL(fileURLWithPath: detail.bundleURLPath ?? entry.executablePath)
                        NSWorkspace.shared.activateFileViewerSelecting([target])
                    } label: {
                        Label(L("在访达中显示"), systemImage: "folder")
                    }
                    .buttonStyle(QuietButton())
                }

                Spacer()

                Button {
                    onTerminate()
                } label: {
                    Label(L("终止"), systemImage: "stop.circle")
                }
                .buttonStyle(QuietButton())
                .disabled(entry.isSystemProtected)

                Button {
                    onForceKill()
                } label: {
                    Label(L("强制结束"), systemImage: "xmark.octagon")
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(entry.isSystemProtected ? Palette.muted.opacity(0.4) : Palette.danger,
                                    in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(entry.isSystemProtected)
            }
        }
        .padding(18)
        .frame(width: 540)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
    }

    private func statBox(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(Palette.muted)
            Text(value)
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Palette.line, lineWidth: 0.75))
    }

    private func detailRow(_ label: String, value: String, monospaced: Bool = false, multiline: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Palette.muted)
            Text(value)
                .font(monospaced ? .system(size: 11, design: .monospaced) : .system(size: 11.5))
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
                .lineLimit(multiline ? 4 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

import AppKit
import SwiftUI

/// Frosted-glass menu bar status popover combining WonderBox's clean metric
/// layout with Better365 State's real-time hardware monitoring and quick toggles.
struct SystemStatusPopoverView: View {
    @ObservedObject var status: SystemStatusController
    @ObservedObject var model: AppModel

    var onOpenApp: () -> Void
    var onOpenToolsMenu: (NSView?) -> Void
    var onToggleDesktopIcons: () -> Void
    var onLockScreen: () -> Void
    var onScreenSaver: () -> Void
    var onEmptyTrash: () -> Void
    var onQuit: () -> Void

    private let menuAnchorBox = MenuAnchorBox()

    private var thermalTint: Color {
        switch status.snapshot.thermalStatus {
        case .normal: return Color(red: 0.08, green: 0.72, blue: 0.52)
        case .warm: return Color(red: 0.94, green: 0.59, blue: 0.12)
        case .hot: return Color(red: 0.91, green: 0.28, blue: 0.28)
        }
    }

    var body: some View {
        VStack(spacing: 11) {
            headerRow
            primaryMetricsRow
            thermalMetricsRow
            fanCard
            liveStripRow
            keepAwakeButton
            maintenanceButtonsRow
            reclaimableHintRow
            if let banner = status.statusBanner {
                resultBanner(banner)
            }
            quickActionsRow
            Divider().opacity(0.45)
            footerRow
        }
        .padding(14)
        .frame(width: 326)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .preferredColorScheme(AppAppearanceMode.stored.preferredColorScheme)
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 36, height: 36)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .shadow(color: Color.black.opacity(0.12), radius: 3, y: 1)

            VStack(alignment: .leading, spacing: 2) {
                Text("NookBox")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.primary)
                Text(status.snapshot.hostName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if status.snapshot.isLowPowerMode {
                Image(systemName: "bolt.batteryblock.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(red: 0.94, green: 0.65, blue: 0.12))
                    .help(L("省电模式已开启"))
            }

            HStack(spacing: 5) {
                Circle()
                    .fill(thermalTint)
                    .frame(width: 6, height: 6)
                Text(L(status.snapshot.thermalStatus.titleKey))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(thermalTint)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(thermalTint.opacity(0.13), in: Capsule())

            Button {
                status.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 12))
            .help(L("刷新状态"))
        }
    }

    private var primaryMetricsRow: some View {
        HStack(spacing: 8) {
            metricTile(
                title: "CPU",
                value: SystemStatusSnapshot.formattedPercent(status.snapshot.cpuUsage),
                subtitle: String(format: L("%d 核"), status.snapshot.cpuCoreCount),
                tooltip: String(format: L("CPU 当前占用 %@ · %d 核心"), SystemStatusSnapshot.formattedPercent(status.snapshot.cpuUsage), status.snapshot.cpuCoreCount)
            )
            metricTile(
                title: L("内存"),
                value: SystemStatusSnapshot.formattedPercent(status.snapshot.memoryUsage),
                subtitle: "\(compactGB(status.snapshot.memoryUsedBytes, memory: true))/\(compactGB(status.snapshot.memoryTotalBytes, memory: true))",
                tooltip: "\(SystemStatusSnapshot.formattedMemoryBytes(status.snapshot.memoryUsedBytes)) / \(SystemStatusSnapshot.formattedMemoryBytes(status.snapshot.memoryTotalBytes))"
            )
            metricTile(
                title: L("磁盘"),
                value: SystemStatusSnapshot.formattedPercent(status.snapshot.diskUsage),
                subtitle: "\(L("剩")) \(compactGB(status.snapshot.diskFreeBytes, memory: false))",
                tooltip: "\(L("可用")) \(SystemStatusSnapshot.formattedBytes(status.snapshot.diskFreeBytes)) / \(SystemStatusSnapshot.formattedBytes(status.snapshot.diskTotalBytes))"
            )
        }
    }

    private func compactGB(_ bytes: UInt64, memory: Bool) -> String {
        let divisor: Double = memory ? (1024 * 1024 * 1024) : (1000 * 1000 * 1000)
        let gb = Double(bytes) / divisor
        if gb >= 100 { return String(format: "%.0fG", gb) }
        return String(format: "%.1fG", gb)
    }

    private var thermalMetricsRow: some View {
        HStack(spacing: 8) {
            metricTile(
                title: L("CPU 温度"),
                value: SystemStatusSnapshot.formattedTemperature(status.snapshot.cpuTemperature),
                subtitle: nil,
                tooltip: L("CPU 核心/Die 实时温度")
            )
            metricTile(
                title: L("GPU 温度"),
                value: SystemStatusSnapshot.formattedTemperature(status.snapshot.gpuTemperature),
                subtitle: status.snapshot.ssdTemperature.map { String(format: "SSD %.0f°", $0) },
                tooltip: L("GPU 实时温度")
            )
        }
    }

    private func metricTile(title: String, value: String, subtitle: String?, tooltip: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let subtitle {
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
        .help(tooltip)
    }

    private var fanCard: some View {
        VStack(spacing: 6) {
            HStack {
                if status.snapshot.isLowPowerMode {
                Image(systemName: "bolt.batteryblock.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(red: 0.94, green: 0.65, blue: 0.12))
                    .help(L("省电模式已开启"))
            }

            HStack(spacing: 5) {
                    Image(systemName: "fan")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(L("风扇转速"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(fanCountText)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
            }

            if status.snapshot.fans.isEmpty {
                HStack {
                    Text(L("散热模式"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Spacer()
                    Text(L("无风扇静音"))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            } else {
                ForEach(status.snapshot.fans) { fan in
                    HStack {
                        Text(fan.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(fan.rpm < 10 ? L("待机静音") : SystemStatusSnapshot.formattedRPM(fan.rpm))
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
        )
    }

    private var fanCountText: String {
        let count = status.snapshot.fans.count
        if count == 0 { return L("被动散热") }
        return String(format: L("%d 个风扇"), count)
    }

    private var liveStripRow: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Label(SystemStatusSnapshot.formattedByteRate(status.snapshot.uploadBytesPerSec), systemImage: "arrow.up")
                    Label(SystemStatusSnapshot.formattedByteRate(status.snapshot.downloadBytesPerSec), systemImage: "arrow.down")
                }
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .labelStyle(.titleAndIcon)
                .lineLimit(1)

                Spacer(minLength: 4)

                Text(String(format: L("运行 %@"), SystemStatusSnapshot.formattedUptime(status.snapshot.uptime)))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(spacing: 6) {
                if let ip = status.snapshot.localIP {
                    Button {
                        status.copyLocalIP()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: status.copiedLocalIP ? "checkmark" : "network")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(status.copiedLocalIP ? L("已复制 IP") : ip)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                        }
                        .foregroundStyle(status.copiedLocalIP ? Color(red: 0.08, green: 0.68, blue: 0.48) : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(cardSurface, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L("点击复制局域网 IP"))
                }

                Spacer(minLength: 2)

                Menu {
                    Toggle(isOn: $model.autoReleaseMemoryEnabled) {
                        Text(L("达到阈值自动释放内存"))
                    }
                    Divider()
                    ForEach([75, 80, 85, 90], id: \.self) { threshold in
                        Button {
                            model.autoReleaseMemoryThreshold = threshold
                            model.autoReleaseMemoryEnabled = true
                        } label: {
                            HStack {
                                Text("\(threshold)%")
                                if model.autoReleaseMemoryEnabled && model.autoReleaseMemoryThreshold == threshold {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "memorychip")
                            .font(.system(size: 9.5))
                        Text(model.autoReleaseMemoryEnabled ? ">\(model.autoReleaseMemoryThreshold)%" : L("自动释放"))
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                    }
                    .foregroundStyle(model.autoReleaseMemoryEnabled ? Color.accentColor : Color.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        model.autoReleaseMemoryEnabled ? Color.accentColor.opacity(0.14) : cardSurface,
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("设置内存自动释放阈值"))

                Menu {
                    ForEach(MenuBarStatsFormat.allCases) { format in
                        Button {
                            model.menuBarStatsFormat = format
                        } label: {
                            HStack {
                                Text(L(format.titleKey))
                                if model.menuBarStatsFormat == format {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: model.menuBarStatsFormat == .off ? "menubar.rectangle" : "menubar.dock.rectangle.badge.record")
                            .font(.system(size: 9.5))
                        Text(L("状态栏"))
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(model.menuBarStatsFormat == .off ? Color.secondary : Color.accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        model.menuBarStatsFormat == .off ? cardSurface : Color.accentColor.opacity(0.14),
                        in: Capsule()
                    )
                    .contentShape(Capsule())
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(L("选择菜单栏实时显示内容"))
            }
        }
        .padding(.horizontal, 2)
    }

    private var keepAwakeButton: some View {
        HStack(spacing: 0) {
            Button {
                status.toggleKeepAwake()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: status.isKeepAwakeActive ? "moon.zzz.fill" : "moon.zzz")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(keepAwakeTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 38)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()
                .frame(height: 18)
                .overlay(Color.white.opacity(0.28))

            Menu {
                ForEach(KeepAwakeDuration.allCases) { duration in
                    Button {
                        status.startKeepAwake(duration: duration)
                    } label: {
                        HStack {
                            Text(L(duration.titleKey))
                            if status.selectedKeepAwakeDuration == duration && status.isKeepAwakeActive {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                if status.isKeepAwakeActive {
                    Divider()
                    Button(L("停止保持唤醒")) {
                        status.stopKeepAwake()
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: 32, height: 38)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(L("选择保持唤醒时长"))
        }
        .background(
            LinearGradient(
                colors: status.isKeepAwakeActive
                    ? [Color(red: 0.08, green: 0.56, blue: 0.96), Color(red: 0.03, green: 0.41, blue: 0.88)]
                    : [Color(red: 0.05, green: 0.49, blue: 0.99), Color(red: 0.03, green: 0.42, blue: 0.93)],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .shadow(color: Color.accentColor.opacity(0.24), radius: 5, y: 2)
    }

    private var keepAwakeTitle: String {
        if status.isKeepAwakeActive {
            if let remaining = status.keepAwakeRemainingSeconds {
                return String(format: L("保持唤醒中 · %@"), SystemStatusSnapshot.formattedCountdown(remaining))
            }
            return L("保持唤醒中 · 一直保持")
        }
        return String(format: L("保持唤醒 · %@"), L(status.selectedKeepAwakeDuration.titleKey))
    }

    private var maintenanceButtonsRow: some View {
        HStack(spacing: 8) {
            Button {
                status.optimizeMemory()
            } label: {
                HStack(spacing: 6) {
                    if status.isOptimizingMemory {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "memorychip")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(L("优化内存"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 35)
                .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(status.isOptimizingMemory)

            Button {
                status.cleanNow()
            } label: {
                HStack(spacing: 6) {
                    if status.isCleaning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Text(L("一键清理"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 35)
                .background(cardSurface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.75)
                )
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(status.isCleaning)
        }
    }

    private var reclaimableHintRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "leaf.arrow.circlepath")
                .font(.system(size: 11))
                .foregroundStyle(Color(red: 0.16, green: 0.64, blue: 0.48))
            Text(reclaimableText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 2)
    }

    private var reclaimableText: String {
        if status.isScanningCleanup {
            return L("正在扫描可清理缓存与日志…")
        }
        if let report = status.reclaimableReport {
            if report.totalBytes > 0 {
                return String(
                    format: L("一键清理 · 预计可回收 %@"),
                    SystemStatusSnapshot.formattedBytes(report.totalBytes)
                )
            }
            return L("一键清理 · 暂无可回收缓存")
        }
        return L("一键清理 · 点击刷新扫描")
    }

    private func resultBanner(_ banner: SystemStatusBanner) -> some View {
        let tint: Color = switch banner.tone {
        case .success: Color(red: 0.08, green: 0.68, blue: 0.48)
        case .info: Color.accentColor
        case .warning: Color.orange
        }
        let symbol: String = switch banner.tone {
        case .success: "checkmark.circle.fill"
        case .info: "info.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        }
        return HStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 12.5))
                .foregroundStyle(tint)
            Text(banner.message)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                status.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Circle())
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 10))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 0.75)
        )
    }

    private var quickActionsRow: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                quickChip(
                    symbol: "wifi",
                    title: "Wi-Fi",
                    active: status.isWiFiOn,
                    enabled: status.hasWiFi,
                    tooltip: L(status.isWiFiOn ? "关闭 Wi-Fi" : "开启 Wi-Fi"),
                    action: { status.toggleWiFi() }
                )
                quickChip(
                    symbol: "bluetooth",
                    title: L("蓝牙"),
                    active: status.isBluetoothOn,
                    enabled: status.hasBluetooth,
                    tooltip: L(status.isBluetoothOn ? "关闭蓝牙" : "开启蓝牙"),
                    action: { status.toggleBluetooth() }
                )
                quickChip(
                    symbol: status.isDarkMode ? "sun.max.fill" : "moon.fill",
                    title: L(status.isDarkMode ? "浅色" : "深色"),
                    action: { status.toggleDarkMode() }
                )
                quickChip(
                    symbol: status.desktopIconsHidden ? "eye" : "eye.slash",
                    title: L(status.desktopIconsHidden ? "显示桌面" : "隐藏桌面"),
                    action: {
                        onToggleDesktopIcons()
                        status.syncAppearanceAndDesktopState()
                    }
                )
            }
            HStack(spacing: 6) {
                quickChip(
                    symbol: status.isDockAutoHidden ? "dock.arrow.up.rectangle" : "dock.arrow.down.rectangle",
                    title: L(status.isDockAutoHidden ? "显示Dock" : "隐藏Dock"),
                    action: { status.toggleDockAutoHide() }
                )
                quickChip(
                    symbol: "lock.fill",
                    title: L("锁屏"),
                    action: onLockScreen
                )
                quickChip(
                    symbol: "sparkles.tv",
                    title: L("屏保"),
                    action: onScreenSaver
                )
                quickChip(
                    symbol: "trash",
                    title: L("废纸篓"),
                    action: onEmptyTrash
                )
            }
        }
    }

    private func quickChip(symbol: String, title: String, active: Bool = false, enabled: Bool = true, tooltip: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Group {
                    if symbol == "bluetooth" {
                        BluetoothRuneIcon()
                            .frame(width: 11, height: 12)
                    } else {
                        Image(systemName: symbol)
                            .font(.system(size: 11.5, weight: .medium))
                    }
                }
                .frame(height: 13)
                .foregroundStyle(active ? Color.white : .primary.opacity(0.88))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(active ? Color.white.opacity(0.95) : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(active ? Color.accentColor : cardSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(active ? Color.clear : Color.primary.opacity(0.07), lineWidth: 0.75)
            )
            .opacity(enabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(tooltip ?? title)
    }

    private var footerRow: some View {
        HStack(spacing: 12) {
            Button(action: onOpenApp) {
                if status.snapshot.isLowPowerMode {
                Image(systemName: "bolt.batteryblock.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(red: 0.94, green: 0.65, blue: 0.12))
                    .help(L("省电模式已开启"))
            }

            HStack(spacing: 5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 12, weight: .medium))
                    Text(L("打开完整应用"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                onOpenToolsMenu(menuAnchorBox.view)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 12, weight: .medium))
                    Text(L("工具"))
                        .font(.system(size: 11.5, weight: .medium))
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .background(MenuAnchorProbe { menuAnchorBox.view = $0 })
            .help(L("打开快捷工具菜单"))

            Button(action: onQuit) {
                HStack(spacing: 4) {
                    Image(systemName: "power")
                        .font(.system(size: 11.5, weight: .medium))
                    Text(L("退出"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 2)
    }

    private var cardSurface: Color {
        Color.primary.opacity(0.055)
    }
}

struct BluetoothRuneIcon: View {
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { path in
                // Classic Bluetooth rune silhouette.
                path.move(to: CGPoint(x: w * 0.22, y: h * 0.30))
                path.addLine(to: CGPoint(x: w * 0.78, y: h * 0.70))
                path.addLine(to: CGPoint(x: w * 0.50, y: h * 0.94))
                path.addLine(to: CGPoint(x: w * 0.50, y: h * 0.06))
                path.addLine(to: CGPoint(x: w * 0.78, y: h * 0.30))
                path.addLine(to: CGPoint(x: w * 0.22, y: h * 0.70))
            }
            .stroke(style: StrokeStyle(lineWidth: max(1.3, min(w, h) * 0.13), lineCap: .round, lineJoin: .round))
        }
    }
}

private final class MenuAnchorBox {
    weak var view: NSView?
}

private struct MenuAnchorProbe: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onResolve(view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onResolve(nsView) }
    }
}

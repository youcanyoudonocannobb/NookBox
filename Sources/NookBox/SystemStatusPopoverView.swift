import AppKit
import SwiftUI

extension SystemThermalStatus {
    var badgeColor: Color { Color(nsColor: badgeNSColor) }
}

/// Frosted-glass menu bar status popover combining WonderBox's clean metric
/// layout with Better365 State's real-time hardware monitoring and quick toggles.
struct SystemStatusPopoverView: View {
    static let cornerRadius: CGFloat = 12

    @ObservedObject var status: SystemStatusController
    @ObservedObject var model: AppModel
    @ObservedObject var updater: AppUpdater

    var onOpenApp: () -> Void
    var onOpenUpdate: () -> Void
    var onOpenToolsMenu: (NSView?) -> Void
    var onOpenActivityMonitor: () -> Void
    var onToggleDesktopIcons: () -> Void
    var onLockScreen: () -> Void
    var onScreenSaver: () -> Void
    var onEmptyTrash: () -> Void
    var onQuit: () -> Void

    private let menuAnchorBox = MenuAnchorBox()

    private var thermalTint: Color {
        status.snapshot.thermalStatus.badgeColor
    }

    var body: some View {
        VStack(spacing: 11) {
            headerRow
            if let release = updater.availableRelease {
                updateAvailableBanner(release)
            }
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
            volumeControlCard
            quickActionsRow
            Divider().opacity(0.45)
            footerRow
        }
        .padding(14)
        .frame(width: 326)
        .frame(maxHeight: .infinity, alignment: .top)
        .tint(Palette.accent)
        .foregroundStyle(Palette.ink)
        .background(Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75)
        )
        .id("\(model.appLanguage.rawValue)-\(model.accentColor.rawValue)-\(model.customAccentHex)")
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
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
            .background(thermalTint.opacity(0.18), in: Capsule())
            .overlay(Capsule().strokeBorder(thermalTint.opacity(0.32), lineWidth: 0.75))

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

    private func updateAvailableBanner(_ release: AppUpdateRelease) -> some View {
        Button(action: onOpenUpdate) {
            HStack(spacing: 7) {
                Circle()
                    .fill(Color(nsColor: NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0)))
                    .frame(width: 7, height: 7)
                Text("\(L("发现新版本")) v\(release.version)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Text(L("立即更新"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Palette.accent)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                Color(nsColor: NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 0.10)),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 0.28)),
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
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
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(status.copiedLocalIP ? SystemThermalStatus.normal.badgeColor : Color.secondary)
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
                    .foregroundStyle(model.autoReleaseMemoryEnabled ? Palette.accent : Palette.ink.opacity(0.85))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        model.autoReleaseMemoryEnabled ? Palette.accent.opacity(0.14) : cardSurface,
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
                    .foregroundStyle(model.menuBarStatsFormat == .off ? Palette.ink.opacity(0.85) : Palette.accent)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(
                        model.menuBarStatsFormat == .off ? cardSurface : Palette.accent.opacity(0.14),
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
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 38)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .tint(.white)
            .foregroundStyle(.white)
            .fixedSize()
            .help(L("选择保持唤醒时长"))
        }
        .background(
            LinearGradient(
                colors: [Palette.accentTop, Palette.accentDeep],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .shadow(color: Palette.accent.opacity(0.24), radius: 5, y: 2)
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
                .foregroundStyle(SystemThermalStatus.normal.badgeColor)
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
        case .success: SystemThermalStatus.normal.badgeColor
        case .info: Palette.accent
        case .warning: SystemThermalStatus.warm.badgeColor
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

    private var volumeControlCard: some View {
        let audio = status.quickControls.audio
        let effectiveVol = audio.isMuted ? 0 : audio.volume
        let speakerSymbol: String = {
            if audio.isMuted || effectiveVol <= 0.001 { return "speaker.slash.fill" }
            if effectiveVol < 0.34 { return "speaker.wave.1.fill" }
            if effectiveVol < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }()

        return HStack(spacing: 7) {
            Button {
                status.toggleOutputMute()
            } label: {
                Image(systemName: speakerSymbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(audio.isMuted ? .secondary : .primary)
                    .frame(width: 22, height: 22)
                    .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
            .help(audio.isMuted ? L("取消静音") : L("静音"))

            Slider(
                value: Binding(
                    get: { audio.isMuted ? 0 : audio.volume },
                    set: { status.setOutputVolume($0) }
                ),
                in: 0...1
            )
            .controlSize(.small)
            .tint(Palette.accent)
            .disabled(!audio.canControlVolume)

            Text("\(audio.effectivePercent)%")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)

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
                Button(L("打开声音设置…")) {
                    status.openSystemSettings(SystemSettingsDeepLinks.sound)
                }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 18, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(audio.defaultDeviceName.isEmpty ? L("切换音频输出设备") : "\(L("当前输出"))：\(audio.defaultDeviceName)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6.5)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 9.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
        )
    }

    private func popoverWiFiMenu(_ wifi: SystemWiFiSnapshot) -> some View {
        let active = wifi.isPoweredOn
        return QuickPopupMenuChip(
            title: "Wi-Fi",
            active: active,
            tint: Palette.accent,
            cardSurface: cardSurface,
            help: wifi.ssid ?? (wifi.isConnected ? L("Wi-Fi 已连接") : (active ? L("Wi-Fi 已开启") : L("Wi-Fi 已关闭"))),
            buildMenu: { buildWiFiNSMenu(wifi) }
        ) {
            Image(systemName: active ? "wifi" : "wifi.slash")
                .font(.system(size: 11.5, weight: .medium))
                .frame(height: 13)
        }
    }

    private func popoverBluetoothMenu(_ bt: SystemBluetoothSnapshot) -> some View {
        let active = bt.isPoweredOn
        return QuickPopupMenuChip(
            title: bt.connectedDevices.isEmpty ? L("蓝牙") : "\(L("蓝牙")) \(bt.connectedDevices.count)",
            active: active,
            tint: Palette.accent,
            cardSurface: cardSurface,
            help: active ? L("管理或重启蓝牙") : L("蓝牙已关闭"),
            buildMenu: { buildBluetoothNSMenu(bt) }
        ) {
            BluetoothGlyphShape()
                .stroke(
                    active ? Color.white : Color.primary.opacity(0.88),
                    style: StrokeStyle(lineWidth: 1.35, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 9, height: 12)
                .frame(height: 13)
        }
    }

    private func popoverInputMenu(_ input: SystemInputSourceSnapshot) -> some View {
        let shortLabel: String = {
            let raw = input.currentName.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { return L("输入法") }
            if raw.count <= 5 { return raw }
            return String(raw.prefix(4)) + "…"
        }()
        return QuickPopupMenuChip(
            title: shortLabel,
            active: false,
            tint: Palette.accent,
            cardSurface: cardSurface,
            help: input.currentName.isEmpty ? L("切换输入法") : "\(L("当前输入法"))：\(input.currentName)",
            buildMenu: { buildInputSourceNSMenu(input) }
        ) {
            Image(systemName: "keyboard")
                .font(.system(size: 11.5, weight: .medium))
                .frame(height: 13)
        }
    }

    private func buildWiFiNSMenu(_ wifi: SystemWiFiSnapshot) -> NSMenu {
        let menu = NSMenu()
        let toggleItem = QuickClosureMenuItem(
            title: wifi.isPoweredOn ? L("关闭 Wi-Fi") : L("开启 Wi-Fi"),
            symbol: wifi.isPoweredOn ? "wifi.slash" : "wifi",
            enabled: wifi.isAvailable && !status.isUpdatingWiFi
        ) {
            status.toggleWiFi()
        }
        menu.addItem(toggleItem)
        if let ssid = wifi.ssid {
            let infoItem = NSMenuItem(title: "\(L("当前网络"))：\(ssid)", action: nil, keyEquivalent: "")
            infoItem.isEnabled = false
            menu.addItem(infoItem)
        } else if wifi.isConnected {
            let infoItem = NSMenuItem(title: L("Wi-Fi 已连接"), action: nil, keyEquivalent: "")
            infoItem.isEnabled = false
            menu.addItem(infoItem)
        }
        if let ip = status.snapshot.localIP {
            menu.addItem(QuickClosureMenuItem(title: "\(L("复制局域网 IP")) (\(ip))", symbol: "doc.on.doc") {
                status.copyLocalIP()
            })
        }
        menu.addItem(.separator())
        menu.addItem(QuickClosureMenuItem(title: L("打开 Wi-Fi 设置…"), symbol: "gearshape") {
            status.openSystemSettings(SystemSettingsDeepLinks.wifi)
        })
        return menu
    }

    private func buildBluetoothNSMenu(_ bt: SystemBluetoothSnapshot) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(QuickClosureMenuItem(
            title: bt.isPoweredOn ? L("关闭蓝牙") : L("开启蓝牙"),
            symbol: "power",
            enabled: bt.isAvailable && !status.isUpdatingBluetooth
        ) {
            status.toggleBluetooth()
        })
        menu.addItem(QuickClosureMenuItem(
            title: L("重启蓝牙"),
            symbol: "arrow.clockwise",
            enabled: bt.isAvailable && !status.isUpdatingBluetooth
        ) {
            status.restartBluetooth()
        })
        if !bt.pairedDevices.isEmpty {
            menu.addItem(.separator())
            for dev in bt.pairedDevices.prefix(10) {
                let item = QuickClosureMenuItem(
                    title: dev.name,
                    symbol: nil,
                    checked: dev.isConnected,
                    enabled: bt.isPoweredOn && !status.isUpdatingBluetooth
                ) {
                    status.toggleBluetoothDevice(dev.id)
                }
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        menu.addItem(QuickClosureMenuItem(title: L("打开蓝牙设置…"), symbol: "gearshape") {
            status.openSystemSettings(SystemSettingsDeepLinks.bluetooth)
        })
        return menu
    }

    private func buildInputSourceNSMenu(_ input: SystemInputSourceSnapshot) -> NSMenu {
        let menu = NSMenu()
        if input.sources.isEmpty {
            let empty = NSMenuItem(title: L("未检测到可用输入法"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for source in input.sources {
                let item = QuickClosureMenuItem(
                    title: source.name,
                    symbol: nil,
                    checked: source.isSelected
                ) {
                    status.selectInputSource(source.id)
                }
                menu.addItem(item)
            }
        }
        menu.addItem(.separator())
        menu.addItem(QuickClosureMenuItem(title: L("打开输入法设置…"), symbol: "gearshape") {
            status.openSystemSettings(SystemSettingsDeepLinks.keyboard)
        })
        return menu
    }

    private var quickActionsRow: some View {
        let qc = status.quickControls
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                popoverWiFiMenu(qc.wifi)
                popoverBluetoothMenu(qc.bluetooth)
                popoverInputMenu(qc.inputSource)
                quickChip(
                    symbol: "waveform.path.ecg",
                    title: L("活动监视器"),
                    tooltip: L("打开系统活动监视器"),
                    action: onOpenActivityMonitor
                )
            }
            HStack(spacing: 6) {
                quickChip(
                    symbol: status.isLidSleepDisabled ? "laptopcomputer.slash" : "laptopcomputer",
                    title: L("合盖不休眠"),
                    active: status.isLidSleepDisabled,
                    enabled: !status.isUpdatingLidSleep,
                    tooltip: L(status.isLidSleepDisabled ? "关闭合盖不休眠（恢复自动休眠）" : "开启合盖不休眠（需管理员授权）"),
                    action: { status.toggleLidSleepDisabled() }
                )
                quickChip(
                    symbol: "menubar.arrow.up.rectangle",
                    title: L("隐藏菜单栏"),
                    active: status.isMenuBarAutoHidden,
                    tooltip: L(status.isMenuBarAutoHidden ? "关闭自动隐藏菜单栏" : "开启自动隐藏菜单栏"),
                    action: { status.toggleMenuBarAutoHide() }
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
                Image(systemName: symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(height: 13)
                    .foregroundStyle(active ? Color.white : .primary.opacity(0.88))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(active ? Color.white.opacity(0.95) : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(active ? Palette.accent : cardSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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
                        .font(.system(size: 11.5, weight: .medium))
                    Text(L("工具"))
                        .font(.system(size: 12, weight: .semibold))
                }
                .foregroundStyle(.primary)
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

private final class MenuAnchorBox {
    weak var view: NSView?
}

@MainActor
private final class QuickClosureMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(
        title: String,
        symbol: String? = nil,
        checked: Bool = false,
        enabled: Bool = true,
        handler: @escaping @MainActor () -> Void
    ) {
        self.handler = handler
        super.init(title: title, action: #selector(invokeAction), keyEquivalent: "")
        self.target = self
        self.isEnabled = enabled
        self.state = checked ? .on : .off
        if let symbol, let img = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            img.isTemplate = true
            self.image = img
        }
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func invokeAction() {
        handler()
    }
}

/// Real clickable SwiftUI `Button` styled identically to `quickChip` that pops up
/// a native AppKit `NSMenu` anchored directly below the card on every click.
private struct QuickPopupMenuChip<Icon: View>: View {
    let title: String
    let active: Bool
    let tint: Color
    let cardSurface: Color
    let help: String
    let buildMenu: @MainActor () -> NSMenu
    @ViewBuilder let icon: () -> Icon

    @StoredState private var anchorBox = MenuAnchorBox()

    var body: some View {
        Button {
            let menu = buildMenu()
            if let anchor = anchorBox.view, anchor.window != nil {
                let y = anchor.isFlipped ? anchor.bounds.maxY + 4 : -4
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: anchor)
            }
        } label: {
            VStack(spacing: 3) {
                icon()
                    .foregroundStyle(active ? Color.white : .primary.opacity(0.88))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(active ? Color.white.opacity(0.95) : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(active ? tint : cardSurface, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(active ? Color.clear : Color.primary.opacity(0.07), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(MenuAnchorProbe { anchorBox.view = $0 })
        .help(help)
    }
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

/// Crisp geometric Bluetooth rune (`ᛒ`) matching macOS Control Center iconography.
struct BluetoothGlyphShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let cx = rect.midX
        let top = rect.minY
        let bot = rect.maxY
        let left = rect.minX
        let right = rect.maxX
        let upperY = rect.minY + rect.height * 0.27
        let lowerY = rect.minY + rect.height * 0.73

        p.move(to: CGPoint(x: left, y: upperY))
        p.addLine(to: CGPoint(x: right, y: lowerY))
        p.addLine(to: CGPoint(x: cx, y: bot))
        p.addLine(to: CGPoint(x: cx, y: top))
        p.addLine(to: CGPoint(x: right, y: upperY))
        p.addLine(to: CGPoint(x: left, y: lowerY))
        return p
    }
}

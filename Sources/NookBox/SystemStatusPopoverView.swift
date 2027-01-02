import AppKit
import SwiftUI

extension SystemThermalStatus {
    var badgeColor: Color { Color(nsColor: badgeNSColor) }
}

/// Smooth-inspired frosted-glass menu bar control center:
/// translucent glass islands, circular progress metrics, 2×2 rich status cards,
/// thick capsule volume slider, inline maintenance strip, and 4×2 quick tiles.
struct SystemStatusPopoverView: View {
    static let panelWidth: CGFloat = 344
    static let cornerRadius: CGFloat = 20

    @Environment(\.colorScheme) private var colorScheme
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

    @StoredState private var menuAnchorBox = MenuAnchorBox()

    private var isDark: Bool { colorScheme == .dark }

    private var thermalTint: Color {
        status.snapshot.thermalStatus.badgeColor
    }

    private var cardSurface: Color {
        isDark ? Color.white.opacity(0.075) : Color.white.opacity(0.68)
    }

    private var cardSurfaceSubtle: Color {
        isDark ? Color.white.opacity(0.05) : Color.white.opacity(0.50)
    }

    private var cardStroke: Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.065)
    }

    private var outerRimStroke: Color {
        isDark ? Color.white.opacity(0.14) : Color.white.opacity(0.55)
    }

    var body: some View {
        VStack(spacing: 10) {
            headerRow
            if let release = updater.availableRelease {
                updateAvailableBanner(release)
            }
            primaryMetricsRow
            telemetryIslandCard
            smoothControlGrid
            smoothVolumeBar
            maintenanceStrip
            if let banner = status.statusBanner {
                resultBanner(banner)
            }
            quickActionsGrid
            footerRow
        }
        .padding(14)
        .frame(width: Self.panelWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .tint(Palette.accent)
        .foregroundStyle(Palette.ink)
        .background(
            isDark
                ? Color(nsColor: NSColor(srgbRed: 0.08, green: 0.09, blue: 0.12, alpha: 0.32))
                : Color(nsColor: NSColor(srgbRed: 0.96, green: 0.97, blue: 0.99, alpha: 0.28))
        )
        .clipShape(RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(outerRimStroke, lineWidth: 0.9)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
                .strokeBorder(Color.black.opacity(isDark ? 0.35 : 0.08), lineWidth: 0.5)
        )
        .id("\(model.appLanguage.rawValue)-\(model.accentColor.rawValue)-\(model.customAccentHex)")
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
    }

    // MARK: - Header

    private static let cachedSmallAppIcon: NSImage = {
        let size = NSSize(width: 32, height: 32)
        let source = NSApp.applicationIconImage
        let rendered = NSImage(size: size)
        rendered.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        source?.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1.0)
        rendered.unlockFocus()
        return rendered
    }()

    private var headerRow: some View {
        HStack(spacing: 9) {
            Image(nsImage: Self.cachedSmallAppIcon)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 32, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
                .shadow(color: Color.black.opacity(0.14), radius: 3, y: 1)

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 5) {
                    Text("Trove")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.primary)
                    if status.snapshot.isLowPowerMode {
                        Image(systemName: "bolt.batteryblock.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color(red: 0.94, green: 0.65, blue: 0.12))
                            .help(L("省电模式已开启"))
                    }
                }
                Text("\(status.snapshot.hostName) · \(String(format: L("运行 %@"), SystemStatusSnapshot.formattedUptime(status.snapshot.uptime)))")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
            }

            Spacer(minLength: 4)

            HStack(spacing: 5) {
                Circle()
                    .fill(thermalTint)
                    .frame(width: 6, height: 6)
                Text(L(status.snapshot.thermalStatus.titleKey))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(thermalTint)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(thermalTint.opacity(isDark ? 0.20 : 0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(thermalTint.opacity(0.28), lineWidth: 0.75))

            Button {
                status.refreshNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 26, height: 26)
                    .background(cardSurface, in: Circle())
                    .overlay(Circle().strokeBorder(cardStroke, lineWidth: 0.75))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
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
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(
                Color(nsColor: NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: isDark ? 0.16 : 0.10)),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 0.28)),
                        lineWidth: 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Ring Metric Cards (CPU / Memory / Disk)

    private var primaryMetricsRow: some View {
        HStack(spacing: 8) {
            metricTile(
                title: "CPU",
                progress: status.snapshot.cpuUsage,
                value: SystemStatusSnapshot.formattedPercent(status.snapshot.cpuUsage),
                subtitle: String(format: L("%d 核"), status.snapshot.cpuCoreCount),
                tooltip: String(format: L("CPU 当前占用 %@ · %d 核心"), SystemStatusSnapshot.formattedPercent(status.snapshot.cpuUsage), status.snapshot.cpuCoreCount)
            )
            metricTile(
                title: L("内存"),
                progress: status.snapshot.memoryUsage,
                value: SystemStatusSnapshot.formattedPercent(status.snapshot.memoryUsage),
                subtitle: "\(compactGB(status.snapshot.memoryUsedBytes, memory: true))/\(compactGB(status.snapshot.memoryTotalBytes, memory: true))",
                tooltip: "\(SystemStatusSnapshot.formattedMemoryBytes(status.snapshot.memoryUsedBytes)) / \(SystemStatusSnapshot.formattedMemoryBytes(status.snapshot.memoryTotalBytes))"
            )
            metricTile(
                title: L("磁盘"),
                progress: status.snapshot.diskUsage,
                value: SystemStatusSnapshot.formattedPercent(status.snapshot.diskUsage),
                subtitle: "\(L("剩")) \(compactGB(status.snapshot.diskFreeBytes, memory: false))",
                tooltip: "\(L("可用")) \(SystemStatusSnapshot.formattedBytes(status.snapshot.diskFreeBytes)) / \(SystemStatusSnapshot.formattedBytes(status.snapshot.diskTotalBytes))"
            )
        }
    }

    private func metricTile(title: String, progress: Double, value: String, subtitle: String, tooltip: String) -> some View {
        let clamped = min(max(progress, 0), 1)
        let barColor: Color = clamped >= 0.88 ? Palette.danger : (clamped >= 0.75 ? Palette.warning : Palette.accent)

        return VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(value)
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(isDark ? 0.13 : 0.085))
                    Capsule()
                        .fill(barColor)
                        .frame(width: max(4, proxy.size.width * clamped))
                }
            }
            .frame(height: 3.5)

            Text(subtitle)
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.75)
        )
        .help(tooltip)
    }

    private func compactGB(_ bytes: UInt64, memory: Bool) -> String {
        let divisor: Double = memory ? (1024 * 1024 * 1024) : (1000 * 1000 * 1000)
        let gb = Double(bytes) / divisor
        if gb >= 100 { return String(format: "%.0fG", gb) }
        return String(format: "%.1fG", gb)
    }

    private func compactRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1024 { return "\(Int(bytesPerSec.rounded()))B/s" }
        let kb = bytesPerSec / 1024
        if kb < 100 { return String(format: "%.1fK", kb) }
        if kb < 1024 { return String(format: "%.0fK", kb) }
        let mb = kb / 1024
        if mb < 100 { return String(format: "%.1fM", mb) }
        return String(format: "%.0fM", mb)
    }

    // MARK: - Unified Thermal, Fan & Live Network Island

    private var telemetryIslandCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                telemetryStat(
                    symbol: "thermometer.medium",
                    label: "CPU",
                    value: SystemStatusSnapshot.formattedTemperature(status.snapshot.cpuTemperature),
                    tooltip: L("CPU 核心/Die 实时温度")
                )
                telemetryDivider
                telemetryStat(
                    symbol: "cpu",
                    label: status.snapshot.gpuTemperature != nil ? "GPU" : "SSD",
                    value: status.snapshot.gpuTemperature != nil
                        ? SystemStatusSnapshot.formattedTemperature(status.snapshot.gpuTemperature)
                        : SystemStatusSnapshot.formattedTemperature(status.snapshot.ssdTemperature),
                    tooltip: status.snapshot.gpuTemperature != nil ? L("GPU 实时温度") : L("固态硬盘温度")
                )
                telemetryDivider
                telemetryStat(
                    symbol: "fan",
                    label: status.snapshot.fans.first?.name ?? L("风扇"),
                    value: compactFanText,
                    tooltip: fanCountText
                )
            }

            Rectangle()
                .fill(Color.primary.opacity(isDark ? 0.08 : 0.06))
                .frame(height: 0.75)

            HStack(spacing: 5) {
                HStack(spacing: 6) {
                    HStack(spacing: 2) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Palette.accent)
                        Text(compactRate(status.snapshot.uploadBytesPerSec))
                    }
                    HStack(spacing: 2) {
                        Image(systemName: "arrow.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.secondary)
                        Text(compactRate(status.snapshot.downloadBytesPerSec))
                    }
                }
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 2)

                if let ip = status.snapshot.localIP {
                    Button {
                        status.copyLocalIP()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: status.copiedLocalIP ? "checkmark" : "network")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text(status.copiedLocalIP ? L("已复制") : ip)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                        }
                        .foregroundStyle(status.copiedLocalIP ? Palette.accent : .secondary)
                        .padding(.horizontal, 6.5)
                        .frame(minHeight: 22)
                        .background(Color.primary.opacity(isDark ? 0.08 : 0.055), in: Capsule())
                        .overlay(Capsule().strokeBorder(cardStroke.opacity(0.65), lineWidth: 0.5))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(L("点击复制局域网 IP"))
                }

                SmoothMenuButton(
                    help: L("设置内存自动释放阈值"),
                    buildMenu: { buildAutoReleaseMemoryNSMenu() }
                ) {
                    Text(model.autoReleaseMemoryEnabled ? ">\(model.autoReleaseMemoryThreshold)%" : L("阈值"))
                        .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(model.autoReleaseMemoryEnabled ? Palette.accent : .secondary)
                        .padding(.horizontal, 7)
                        .frame(minHeight: 22)
                        .background(
                            model.autoReleaseMemoryEnabled
                                ? Palette.accent.opacity(isDark ? 0.22 : 0.14)
                                : Color.primary.opacity(isDark ? 0.08 : 0.055),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                model.autoReleaseMemoryEnabled
                                    ? Palette.accent.opacity(0.28)
                                    : cardStroke.opacity(0.65),
                                lineWidth: 0.5
                            )
                        )
                        .contentShape(Capsule())
                }

                SmoothMenuButton(
                    help: L("选择菜单栏实时显示内容"),
                    buildMenu: { buildMenuBarStatsNSMenu() }
                ) {
                    Image(systemName: model.menuBarStatsFormat == .off ? "menubar.rectangle" : "menubar.dock.rectangle.badge.record")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(model.menuBarStatsFormat == .off ? .secondary : Palette.accent)
                        .frame(width: 26, height: 22)
                        .background(
                            model.menuBarStatsFormat == .off
                                ? Color.primary.opacity(isDark ? 0.08 : 0.055)
                                : Palette.accent.opacity(isDark ? 0.22 : 0.14),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                model.menuBarStatsFormat == .off
                                    ? cardStroke.opacity(0.65)
                                    : Palette.accent.opacity(0.28),
                                lineWidth: 0.5
                            )
                        )
                        .contentShape(Capsule())
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(cardStroke, lineWidth: 0.75)
        )
    }

    private func telemetryStat(symbol: String, label: String, value: String, tooltip: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 13)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(value)
                    .font(.system(size: 11.5, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(tooltip)
    }

    private var telemetryDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(isDark ? 0.09 : 0.07))
            .frame(width: 0.75, height: 22)
            .padding(.horizontal, 6)
    }

    private var compactFanText: String {
        guard let fan = status.snapshot.fans.first else { return L("静音") }
        return fan.rpm < 10 ? L("待机") : SystemStatusSnapshot.formattedRPM(fan.rpm)
    }

    private var fanCountText: String {
        let count = status.snapshot.fans.count
        if count == 0 { return L("被动散热") }
        return String(format: L("%d 个风扇"), count)
    }

    // MARK: - Smooth 2×2 Rich Control Pill-Cards

    private var smoothControlGrid: some View {
        let qc = status.quickControls
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                smoothWiFiCard(qc.wifi)
                smoothBluetoothCard(qc.bluetooth)
            }
            HStack(spacing: 8) {
                smoothInputCard(qc.inputSource)
                smoothKeepAwakeCard
            }
        }
    }

    private func smoothWiFiCard(_ wifi: SystemWiFiSnapshot) -> some View {
        let active = wifi.isPoweredOn
        let subtitle: String = {
            if !active { return L("已关闭") }
            if let ssid = wifi.ssid, !ssid.isEmpty { return ssid }
            return wifi.isConnected ? L("已连接") : L("未连接")
        }()
        return SmoothMenuStatusCard(
            title: "Wi-Fi",
            subtitle: subtitle,
            active: active,
            isDark: isDark,
            cardSurface: cardSurface,
            cardStroke: cardStroke,
            help: wifi.ssid ?? subtitle,
            buildMenu: { buildWiFiNSMenu(wifi) }
        ) {
            Image(systemName: active ? "wifi" : "wifi.slash")
                .font(.system(size: 12.5, weight: .semibold))
        }
    }

    private func smoothBluetoothCard(_ bt: SystemBluetoothSnapshot) -> some View {
        let active = bt.isPoweredOn
        let subtitle: String = {
            if !active { return L("已关闭") }
            if let first = bt.connectedDevices.first {
                return bt.connectedDevices.count == 1
                    ? first.name
                    : "\(bt.connectedDevices.count) \(L("台已连接"))"
            }
            return L("已开启")
        }()
        return SmoothMenuStatusCard(
            title: L("蓝牙"),
            subtitle: subtitle,
            active: active,
            isDark: isDark,
            cardSurface: cardSurface,
            cardStroke: cardStroke,
            help: active ? L("管理或重启蓝牙") : L("蓝牙已关闭"),
            buildMenu: { buildBluetoothNSMenu(bt) }
        ) {
            BluetoothGlyphShape()
                .stroke(
                    active ? Color.white : Color.primary.opacity(0.85),
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round)
                )
                .frame(width: 9, height: 13)
        }
    }

    private func smoothInputCard(_ input: SystemInputSourceSnapshot) -> some View {
        let raw = input.currentName.trimmingCharacters(in: .whitespacesAndNewlines)
        let subtitle = raw.isEmpty ? L("默认") : raw
        return SmoothMenuStatusCard(
            title: L("输入法"),
            subtitle: subtitle,
            active: false,
            isDark: isDark,
            cardSurface: cardSurface,
            cardStroke: cardStroke,
            help: raw.isEmpty ? L("切换输入法") : "\(L("当前输入法"))：\(raw)",
            buildMenu: { buildInputSourceNSMenu(input) }
        ) {
            Image(systemName: "keyboard")
                .font(.system(size: 12, weight: .semibold))
        }
    }

    private var smoothKeepAwakeCard: some View {
        let active = status.isKeepAwakeActive
        let subtitle: String = {
            if active {
                if let remaining = status.keepAwakeRemainingSeconds {
                    return SystemStatusSnapshot.formattedCountdown(remaining)
                }
                return L("一直保持")
            }
            return L(status.selectedKeepAwakeDuration.titleKey)
        }()

        return HStack(spacing: 0) {
            Button {
                status.toggleKeepAwake()
            } label: {
                HStack(spacing: 9) {
                    ZStack {
                        Circle()
                            .fill(active ? Palette.accent : Color.primary.opacity(isDark ? 0.12 : 0.08))
                            .frame(width: 30, height: 30)
                        Image(systemName: active ? "moon.zzz.fill" : "moon.zzz")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(active ? Color.white : .primary.opacity(0.85))
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(L("保持唤醒"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(active ? Palette.accent : .secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.leading, 9)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(active ? L("点击关闭保持唤醒") : L("点击开启保持唤醒"))

            SmoothMenuButton(
                help: L("选择保持唤醒时长"),
                buildMenu: { buildKeepAwakeNSMenu() }
            ) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary.opacity(0.75))
                    .frame(width: 26, height: 46)
                    .contentShape(Rectangle())
            }
        }
        .frame(maxWidth: .infinity)
        .background(
            active
                ? Palette.accent.opacity(isDark ? 0.16 : 0.10)
                : cardSurface,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(active ? Palette.accent.opacity(0.32) : cardStroke, lineWidth: 0.75)
        )
    }

    // MARK: - Smooth Thick Capsule Volume Bar

    private var smoothVolumeBar: some View {
        let audio = status.quickControls.audio
        let effectiveVol = audio.isMuted ? 0 : min(max(Double(audio.volume), 0), 1)
        let speakerSymbol: String = {
            if audio.isMuted || effectiveVol <= 0.001 { return "speaker.slash.fill" }
            if effectiveVol < 0.34 { return "speaker.wave.1.fill" }
            if effectiveVol < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }()

        return HStack(spacing: 8) {
            SmoothCapsuleSlider(
                value: Binding(
                    get: { audio.isMuted ? 0 : audio.volume },
                    set: { status.setOutputVolume($0) }
                ),
                symbol: speakerSymbol,
                isMuted: audio.isMuted,
                enabled: audio.canControlVolume,
                trackColor: cardSurface,
                strokeColor: cardStroke,
                onTapIcon: { status.toggleOutputMute() }
            )

            SmoothMenuButton(
                help: audio.defaultDeviceName.isEmpty ? L("切换音频输出设备") : "\(L("当前输出"))：\(audio.defaultDeviceName)",
                buildMenu: { buildAudioOutputNSMenu(audio) }
            ) {
                HStack(spacing: 4) {
                    Text("\(audio.effectivePercent)%")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.primary.opacity(0.85))
                        .frame(minWidth: 30, alignment: .trailing)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary.opacity(0.75))
                }
                .padding(.horizontal, 10)
                .frame(height: 34)
                .background(cardSurface, in: Capsule())
                .overlay(Capsule().strokeBorder(cardStroke, lineWidth: 0.75))
                .contentShape(Capsule())
            }
        }
    }

    // MARK: - Smooth Inline Maintenance Strip

    private var maintenanceStrip: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "leaf.arrow.circlepath")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                Text(compactReclaimableText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 4)

            Button {
                status.optimizeMemory()
            } label: {
                HStack(spacing: 4) {
                    if status.isOptimizingMemory {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "memorychip")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    Text(L("优化内存"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(
                    Color.primary.opacity(isDark ? 0.11 : 0.065),
                    in: Capsule()
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(status.isOptimizingMemory)

            Button {
                status.cleanNow()
            } label: {
                HStack(spacing: 4) {
                    if status.isCleaning {
                        ProgressView().controlSize(.mini)
                    } else {
                        Image(systemName: "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    Text(L("一键清理"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(Palette.accent, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(status.isCleaning)
        }
        .padding(.leading, 11)
        .padding(.trailing, 7)
        .padding(.vertical, 6)
        .background(cardSurface, in: Capsule())
        .overlay(Capsule().strokeBorder(cardStroke, lineWidth: 0.75))
    }

    private var compactReclaimableText: String {
        if status.isScanningCleanup {
            return L("正在扫描缓存…")
        }
        if let report = status.reclaimableReport {
            if report.totalBytes > 0 {
                return "\(L("可回收")) \(SystemStatusSnapshot.formattedBytes(report.totalBytes))"
            }
            return L("暂无可回收缓存")
        }
        return L("点击刷新扫描")
    }

    private func resultBanner(_ banner: SystemStatusBanner) -> some View {
        let tint: Color = switch banner.tone {
        case .success: Palette.accent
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
                .font(.system(size: 12))
                .foregroundStyle(tint)
            Text(banner.message)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                status.dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(isDark ? 0.18 : 0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 0.75)
        )
    }

    // MARK: - Smooth 4×2 Quick Action Tiles

    private var quickActionsGrid: some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                smoothActionTile(
                    symbol: status.isLidSleepDisabled ? "laptopcomputer.slash" : "laptopcomputer",
                    title: L("合盖不休眠"),
                    active: status.isLidSleepDisabled,
                    enabled: !status.isUpdatingLidSleep,
                    tooltip: L(status.isLidSleepDisabled ? "关闭合盖不休眠（恢复自动休眠）" : "开启合盖不休眠（需管理员授权）"),
                    action: { status.toggleLidSleepDisabled() }
                )
                smoothActionTile(
                    symbol: "menubar.arrow.up.rectangle",
                    title: L("隐藏菜单栏"),
                    active: status.isMenuBarAutoHidden,
                    tooltip: L(status.isMenuBarAutoHidden ? "关闭自动隐藏菜单栏" : "开启自动隐藏菜单栏"),
                    action: { status.toggleMenuBarAutoHide() }
                )
                smoothActionTile(
                    symbol: status.isDarkMode ? "sun.max.fill" : "moon.fill",
                    title: L(status.isDarkMode ? "浅色" : "深色"),
                    active: status.isDarkMode,
                    action: { status.toggleDarkMode() }
                )
                smoothActionTile(
                    symbol: status.desktopIconsHidden ? "eye" : "eye.slash",
                    title: L(status.desktopIconsHidden ? "显示桌面" : "隐藏桌面"),
                    active: status.desktopIconsHidden,
                    action: {
                        onToggleDesktopIcons()
                        status.syncAppearanceAndDesktopState()
                    }
                )
            }
            HStack(spacing: 7) {
                smoothActionTile(
                    symbol: status.isDockAutoHidden ? "dock.arrow.up.rectangle" : "dock.arrow.down.rectangle",
                    title: L(status.isDockAutoHidden ? "显示Dock" : "隐藏Dock"),
                    active: status.isDockAutoHidden,
                    action: { status.toggleDockAutoHide() }
                )
                smoothActionTile(
                    symbol: "lock.fill",
                    title: L("锁屏"),
                    action: onLockScreen
                )
                smoothActionTile(
                    symbol: "sparkles.tv",
                    title: L("屏保"),
                    action: onScreenSaver
                )
                smoothActionTile(
                    symbol: "trash",
                    title: L("废纸篓"),
                    action: onEmptyTrash
                )
            }
        }
    }

    private func smoothActionTile(
        symbol: String,
        title: String,
        active: Bool = false,
        enabled: Bool = true,
        tooltip: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4.5) {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: .semibold))
                    .frame(height: 16)
                    .foregroundStyle(active ? Color.white : .primary.opacity(0.86))
                Text(title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(active ? Color.white.opacity(0.95) : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                active ? Palette.accent : cardSurface,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(active ? Color.white.opacity(0.18) : cardStroke, lineWidth: 0.75)
            )
            .shadow(color: active ? Palette.accent.opacity(0.28) : Color.clear, radius: 6, y: 2)
            .opacity(enabled ? 1 : 0.45)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(tooltip ?? title)
    }

    // MARK: - Minimal Smooth Footer

    private var footerRow: some View {
        HStack(spacing: 8) {
            Button(action: onOpenApp) {
                HStack(spacing: 5) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(L("打开完整应用"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(cardSurfaceSubtle, in: Capsule())
                .overlay(Capsule().strokeBorder(cardStroke, lineWidth: 0.75))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)

            footerIconButton(symbol: "waveform.path.ecg", help: L("打开系统活动监视器"), action: onOpenActivityMonitor)

            Button {
                onOpenToolsMenu(menuAnchorBox.view)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(L("工具"))
                        .font(.system(size: 11.5, weight: .semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(cardSurfaceSubtle, in: Capsule())
                .overlay(Capsule().strokeBorder(cardStroke, lineWidth: 0.75))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .background(MenuAnchorProbe { menuAnchorBox.view = $0 })
            .help(L("打开快捷工具菜单"))

            footerIconButton(symbol: "power", help: L("退出"), action: onQuit)
        }
        .padding(.top, 2)
    }

    private func footerIconButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(cardSurfaceSubtle, in: Circle())
                .overlay(Circle().strokeBorder(cardStroke, lineWidth: 0.75))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Native Menus (Wi-Fi / Bluetooth / Input Source)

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

    private func buildKeepAwakeNSMenu() -> NSMenu {
        let menu = NSMenu()
        for duration in KeepAwakeDuration.allCases {
            menu.addItem(QuickClosureMenuItem(
                title: L(duration.titleKey),
                symbol: nil,
                checked: status.selectedKeepAwakeDuration == duration && status.isKeepAwakeActive
            ) {
                status.startKeepAwake(duration: duration)
            })
        }
        if status.isKeepAwakeActive {
            menu.addItem(.separator())
            menu.addItem(QuickClosureMenuItem(title: L("停止保持唤醒"), symbol: "moon.zzz") {
                status.stopKeepAwake()
            })
        }
        return menu
    }

    private func buildAutoReleaseMemoryNSMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(QuickClosureMenuItem(
            title: L("达到阈值自动释放内存"),
            symbol: nil,
            checked: model.autoReleaseMemoryEnabled
        ) {
            model.autoReleaseMemoryEnabled.toggle()
        })
        menu.addItem(.separator())
        for threshold in [75, 80, 85, 90] {
            menu.addItem(QuickClosureMenuItem(
                title: "\(threshold)%",
                symbol: nil,
                checked: model.autoReleaseMemoryEnabled && model.autoReleaseMemoryThreshold == threshold
            ) {
                model.autoReleaseMemoryThreshold = threshold
                model.autoReleaseMemoryEnabled = true
            })
        }
        return menu
    }

    private func buildMenuBarStatsNSMenu() -> NSMenu {
        let menu = NSMenu()
        for format in MenuBarStatsFormat.allCases {
            menu.addItem(QuickClosureMenuItem(
                title: L(format.titleKey),
                symbol: nil,
                checked: model.menuBarStatsFormat == format
            ) {
                model.menuBarStatsFormat = format
            })
        }
        return menu
    }

    private func buildAudioOutputNSMenu(_ audio: SystemAudioSnapshot) -> NSMenu {
        let menu = NSMenu()
        if audio.outputDevices.isEmpty {
            let empty = NSMenuItem(title: L("未检测到音频输出设备"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for dev in audio.outputDevices {
                menu.addItem(QuickClosureMenuItem(
                    title: dev.name,
                    symbol: nil,
                    checked: dev.isDefault
                ) {
                    status.selectAudioOutputDevice(dev.id)
                })
            }
        }
        menu.addItem(.separator())
        menu.addItem(QuickClosureMenuItem(title: L("打开声音设置…"), symbol: "gearshape") {
            status.openSystemSettings(SystemSettingsDeepLinks.sound)
        })
        return menu
    }
}

// MARK: - Smooth Control Components

/// Smooth-style rich 2×2 status card with a circular icon badge, title, live subtitle,
/// and right chevron anchoring a native `NSMenu`.
private struct SmoothMenuStatusCard<Icon: View>: View {
    let title: String
    let subtitle: String
    let active: Bool
    let isDark: Bool
    let cardSurface: Color
    let cardStroke: Color
    let help: String
    let buildMenu: @MainActor () -> NSMenu
    @ViewBuilder let icon: () -> Icon

    @StoredState private var anchorBox = MenuAnchorBox()

    var body: some View {
        Button {
            popUpSmoothMenu(buildMenu(), anchor: anchorBox.view)
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(active ? Palette.accent : Color.primary.opacity(isDark ? 0.12 : 0.08))
                        .frame(width: 30, height: 30)
                    icon()
                        .foregroundStyle(active ? Color.white : .primary.opacity(0.85))
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary.opacity(0.75))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .background(MenuAnchorProbe { anchorBox.view = $0 })
        .help(help)
    }
}

/// Native AppKit `NSMenu` popup trigger that preserves exact custom SwiftUI styling
/// (no default macOS `Menu` accent tinting or background stripping).
private struct SmoothMenuButton<Label: View>: View {
    let help: String
    let buildMenu: @MainActor () -> NSMenu
    @ViewBuilder let label: () -> Label

    @StoredState private var anchorBox = MenuAnchorBox()

    var body: some View {
        Button {
            popUpSmoothMenu(buildMenu(), anchor: anchorBox.view)
        } label: {
            label()
        }
        .buttonStyle(.plain)
        .background(MenuAnchorProbe { anchorBox.view = $0 })
        .help(help)
    }
}

@MainActor
private func popUpSmoothMenu(_ menu: NSMenu, anchor: NSView?) {
    if let anchor, anchor.window != nil {
        let y = anchor.isFlipped ? anchor.bounds.maxY + 4 : -4
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: anchor)
    } else {
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

/// Smooth-style thick capsule slider: filled accent capsule expands across the full
/// pill track, with an interactive mute icon tucked inside the left head.
private struct SmoothCapsuleSlider: View {
    @Binding var value: Double
    let symbol: String
    let isMuted: Bool
    let enabled: Bool
    let trackColor: Color
    let strokeColor: Color
    let onTapIcon: () -> Void

    private let barHeight: CGFloat = 34

    var body: some View {
        GeometryReader { proxy in
            let totalWidth = max(barHeight, proxy.size.width)
            let clamped = min(max(value, 0), 1)
            let fillWidth = barHeight + (totalWidth - barHeight) * clamped
            let iconOverFill = !isMuted && clamped > 0.01

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)

                if iconOverFill {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Palette.accentTop, Palette.accent],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: fillWidth)
                }

                Button(action: onTapIcon) {
                    Image(systemName: symbol)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(iconOverFill ? Color.white : .secondary)
                        .frame(width: barHeight, height: barHeight)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(isMuted ? L("取消静音") : L("静音"))
            }
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(strokeColor, lineWidth: 0.75))
            .contentShape(Capsule())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard enabled else { return }
                        // Let quick taps directly on the speaker button toggle mute without scrubbing.
                        if gesture.startLocation.x <= barHeight && abs(gesture.translation.width) < 4 {
                            return
                        }
                        let fraction = (gesture.location.x - barHeight * 0.5) / max(1, totalWidth - barHeight)
                        value = min(max(fraction, 0), 1)
                    }
            )
            .opacity(enabled ? 1 : 0.5)
        }
        .frame(height: barHeight)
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

private final class PassthroughAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct MenuAnchorProbe: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = PassthroughAnchorView()
        onResolve(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        onResolve(nsView)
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

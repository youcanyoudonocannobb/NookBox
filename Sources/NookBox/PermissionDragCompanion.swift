import AppKit
import SwiftUI

enum PermissionGuideKind: Equatable {
    case screenCapture
    case accessibility
    case fullDiskAccess

    var guideText: String {
        switch self {
        case .screenCapture:
            return L("把 Trove.app 拖到上方「录屏与系统录音」列表")
        case .accessibility:
            return L("把 Trove.app 拖到上方「辅助功能」列表")
        case .fullDiskAccess:
            return L("把 Trove.app 拖到上方「完全磁盘访问」列表")
        }
    }

    func defaultIsGranted() -> Bool {
        switch self {
        case .screenCapture:
            return CGPreflightScreenCaptureAccess()
        case .accessibility:
            return SelectedTextReader.isTrusted
        case .fullDiskAccess:
            return false
        }
    }
}

/// Transparent AppKit drag source overlaid on a SwiftUI app chip.
/// Uses `NSDraggingItem(pasteboardWriter: appURL as NSURL)` so macOS System
/// Settings accepts the dropped `.app` bundle identically to a Finder drag,
/// even when the host window is not active (`acceptsFirstMouse`).
struct DraggableAppOverlay: NSViewRepresentable {
    let appURL: URL
    var onDragEnded: ((NSDragOperation, NSPoint) -> Void)? = nil

    func makeNSView(context: Context) -> DraggableAppDragView {
        DraggableAppDragView(appURL: appURL, onDragEnded: onDragEnded)
    }

    func updateNSView(_ nsView: DraggableAppDragView, context: Context) {
        nsView.appURL = appURL
        nsView.onDragEnded = onDragEnded
    }
}

final class DraggableAppDragView: NSView, NSDraggingSource {
    var appURL: URL
    var onDragEnded: ((NSDragOperation, NSPoint) -> Void)?
    private var mouseDownPoint: NSPoint?
    private var startedDrag = false

    init(appURL: URL, onDragEnded: ((NSDragOperation, NSPoint) -> Void)? = nil) {
        self.appURL = appURL
        self.onDragEnded = onDragEnded
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        startedDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !startedDrag else { return }
        let current = convert(event.locationInWindow, from: nil)
        if let start = mouseDownPoint, hypot(current.x - start.x, current.y - start.y) < 2 {
            return
        }
        startedDrag = true
        let item = NSDraggingItem(pasteboardWriter: appURL as NSURL)
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 48, height: 48)
        item.setDraggingFrame(NSRect(x: current.x - 24, y: current.y - 24, width: 48, height: 48), contents: icon)
        beginDraggingSession(with: [item], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDownPoint = nil
        startedDrag = false
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? [.copy, .generic] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        mouseDownPoint = nil
        startedDrag = false
        onDragEnded?(operation, screenPoint)
    }
}

@MainActor
private final class PermissionCompanionState: ObservableObject {
    @Published var kind: PermissionGuideKind = .screenCapture
    @Published var completedMessage: String?
}

/// Non-activating floating companion panel that docks right beneath macOS
/// System Settings whenever the user enters a permission pane, letting them
/// drag `NookBox.app` straight up into the list and auto-dismissing as soon as
/// it is added or granted.
@MainActor
final class PermissionDragCompanionController {
    static let shared = PermissionDragCompanionController()

    private static let settingsBundleID = "com.apple.systempreferences"
    private static let panelSize = CGSize(width: 268, height: 158)

    private var panel: NSPanel?
    private let state = PermissionCompanionState()
    private var timer: Timer?
    private var dismissWorkItem: DispatchWorkItem?
    private var activeKind: PermissionGuideKind?
    private var checkGranted: (() -> Bool)?
    private var onGranted: (() -> Void)?
    private var armedAt = Date.distantPast
    private var hasShownForSession = false
    private var userMovedPanel = false
    private var lastAnchorFrame: CGRect?
    private var moveObserver: NSObjectProtocol?

    private init() {}

    /// Arms the companion for `kind`. It stays hidden while the native macOS
    /// authorization dialog is on screen, then docks below System Settings as
    /// soon as System Settings opens.
    func arm(for kind: PermissionGuideKind,
             checkGranted: (() -> Bool)? = nil,
             onGranted: (() -> Void)? = nil) {
        let isAlreadyGranted = checkGranted?() ?? kind.defaultIsGranted()
        guard !isAlreadyGranted else {
            dismiss()
            return
        }
        dismiss()
        activeKind = kind
        self.checkGranted = checkGranted
        self.onGranted = onGranted
        state.kind = kind
        state.completedMessage = nil
        armedAt = Date()
        hasShownForSession = false
        userMovedPanel = false
        lastAnchorFrame = nil

        let pollTimer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        RunLoop.main.add(pollTimer, forMode: .common)
        timer = pollTimer
        tick()
    }

    func dismiss() {
        timer?.invalidate()
        timer = nil
        dismissWorkItem?.cancel()
        dismissWorkItem = nil
        if let moveObserver {
            NotificationCenter.default.removeObserver(moveObserver)
            self.moveObserver = nil
        }
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        activeKind = nil
        checkGranted = nil
        onGranted = nil
        hasShownForSession = false
        userMovedPanel = false
        lastAnchorFrame = nil
    }

    private func tick() {
        guard let kind = activeKind else { dismiss(); return }

        if checkGranted?() ?? kind.defaultIsGranted() {
            onGranted?()
            if panel != nil {
                finishAndAutoDismiss(message: L("已授权"))
            } else {
                dismiss()
            }
            return
        }

        let settingsFrame = systemSettingsAppKitFrame()
        let settingsIsFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.settingsBundleID

        if !hasShownForSession {
            if let settingsFrame, settingsIsFront {
                showPanel(below: settingsFrame)
                hasShownForSession = true
            } else if Date().timeIntervalSince(armedAt) > 60 {
                dismiss()
            }
            return
        }

        // Once shown, auto-dismiss if System Settings has been closed.
        guard let settingsFrame else {
            dismiss()
            return
        }

        if !userMovedPanel, settingsFrame != lastAnchorFrame {
            positionPanel(below: settingsFrame)
        }
    }

    private func showPanel(below settingsFrame: CGRect) {
        let panel = NSPanel(
            contentRect: CGRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.floatingWindow)) + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = AppAppearanceMode.stored.nsAppearance
        panel.contentView = FirstMouseDraggableHostingView(
            rootView: PermissionDragCompanionView(
                state: state,
                onDragEnded: { [weak self] operation, screenPoint in
                    self?.handleDragEnded(operation: operation, screenPoint: screenPoint)
                },
                onClose: { [weak self] in
                    self?.dismiss()
                }
            )
            .environment(\.locale, AppLanguage.stored.locale)
        )
        self.panel = panel
        positionPanel(below: settingsFrame)
        panel.orderFrontRegardless()

        moveObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didMoveNotification,
            object: panel,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let panel = self.panel, let anchor = self.lastAnchorFrame else { return }
                let expected = self.targetOrigin(below: anchor, size: panel.frame.size)
                if hypot(panel.frame.origin.x - expected.x, panel.frame.origin.y - expected.y) > 4 {
                    self.userMovedPanel = true
                }
            }
        }
    }

    private func positionPanel(below settingsFrame: CGRect) {
        guard let panel else { return }
        lastAnchorFrame = settingsFrame
        panel.setFrameOrigin(targetOrigin(below: settingsFrame, size: panel.frame.size))
    }

    private func targetOrigin(below settingsFrame: CGRect, size: CGSize) -> CGPoint {
        let center = CGPoint(x: settingsFrame.midX, y: settingsFrame.midY)
        let screen = NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let preferredX = settingsFrame.midX - size.width / 2
        let preferredY = settingsFrame.minY - size.height - 10
        let clampedX = min(max(preferredX, visible.minX + 12), visible.maxX - size.width - 12)
        let clampedY = min(max(preferredY, visible.minY + 12), visible.maxY - size.height - 12)
        return CGPoint(x: clampedX.rounded(), y: clampedY.rounded())
    }

    private func handleDragEnded(operation: NSDragOperation, screenPoint: NSPoint) {
        guard operation != [] else { return }
        let droppedOnSettings = systemSettingsAppKitFrame()?.insetBy(dx: -32, dy: -32).contains(screenPoint) ?? false
        let settingsIsFront = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.settingsBundleID
        guard droppedOnSettings || settingsIsFront else { return }
        finishAndAutoDismiss(message: L("已拖入系统设置"))
    }

    private func finishAndAutoDismiss(message: String) {
        guard dismissWorkItem == nil else { return }
        state.completedMessage = message
        let item = DispatchWorkItem { [weak self] in
            self?.dismiss()
        }
        dismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: item)
    }

    private func systemSettingsAppKitFrame() -> CGRect? {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: Self.settingsBundleID)
        guard !apps.isEmpty else { return nil }
        let pids = Set(apps.map(\.processIdentifier))
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] else { return nil }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? NSScreen.main?.frame.maxY ?? 0
        var best: CGRect?
        for window in windows {
            guard let pid = window[kCGWindowOwnerPID as String] as? Int32, pids.contains(pid),
                  let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let alpha = window[kCGWindowAlpha as String] as? Double, alpha > 0.1,
                  let dict = window[kCGWindowBounds as String] as? NSDictionary,
                  let cgRect = CGRect(dictionaryRepresentation: dict),
                  cgRect.width >= 300, cgRect.height >= 260 else { continue }
            if let existing = best, existing.width * existing.height >= cgRect.width * cgRect.height {
                continue
            }
            best = cgRect
        }
        guard let cgRect = best else { return nil }
        return CGRect(x: cgRect.minX, y: primaryTop - cgRect.maxY, width: cgRect.width, height: cgRect.height)
    }
}

private final class FirstMouseDraggableHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct PermissionDragCompanionView: View {
    @ObservedObject var state: PermissionCompanionState
    let onDragEnded: (NSDragOperation, NSPoint) -> Void
    let onClose: () -> Void
    private let appURL = Bundle.main.bundleURL.standardizedFileURL

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if let completed = state.completedMessage {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(Palette.accent)
                    Text(completed)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 8) {
                    VStack(spacing: 5) {
                        ZStack(alignment: .topTrailing) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: appURL.path))
                                .resizable()
                                .frame(width: 54, height: 54)
                                .padding(.horizontal, 6)
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Palette.accent)
                                .background(Circle().fill(Palette.panel).padding(2))
                                .offset(x: 4, y: -4)
                        }
                        Text(appURL.lastPathComponent)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(Palette.accentSoft.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Palette.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    )
                    .overlay {
                        DraggableAppOverlay(appURL: appURL, onDragEnded: onDragEnded)
                    }
                    .help("按住拖到「系统设置」权限列表中即可直接添加")

                    Text(state.kind.guideText)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                }
                .padding(.top, 14)
                .padding(.bottom, 12)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 22, height: 22)
                        .background(Palette.controlBg, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 11))
                .padding(10)
                .help("关闭")
                .accessibilityLabel("关闭")
            }
        }
        .frame(width: 268, height: 158)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(AppAppearanceMode.stored.preferredColorScheme)
        .background { PorcelainBarBackground(cornerRadius: 16, shadowRadius: 16, shadowY: 6) }
    }
}

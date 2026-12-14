import AppKit
import SwiftUI

struct RecordingStatusView: View {
    @ObservedObject var session: RecordingSession
    @ObservedObject var recorder: ScreenRecorder
    var onStart: () -> Void
    var onStop: () -> Void
    var onPause: () -> Void
    var onConfirm: () -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                // Labels let drags through to the bar's drag surface; only the
                // buttons take clicks.
                Group {
                    VStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in
                            HStack(spacing: 3) {
                                Circle().fill(Palette.muted.opacity(0.65)).frame(width: 2.5, height: 2.5)
                                Circle().fill(Palette.muted.opacity(0.65)).frame(width: 2.5, height: 2.5)
                            }
                        }
                    }
                    .frame(width: 12, height: 24)
                    .accessibilityHidden(true)

                    Circle()
                        .fill(session.phase == .paused ? Palette.warning : Palette.danger)
                        .frame(width: 7.5, height: 7.5)
                    Text(verbatim: session.format == .gif ? "GIF" : "MP4")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(Palette.secondaryInk)
                        .padding(.horizontal, 6)
                        .frame(height: 20)
                        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Palette.line, lineWidth: 1))
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        let seconds = Int(recorder.elapsedSeconds)
                        Text(verbatim: String(format: "%02d:%02d", seconds / 60, seconds % 60))
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.ink)
                    }
                    Spacer()
                    if [.starting, .pausing, .stopping, .copying].contains(session.phase) { ProgressView().controlSize(.small) }
                    if session.phase == .paused {
                        Text("已暂停")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Palette.warning)
                    }
                }
                .allowsHitTesting(false)
                if session.phase == .ready {
                    Button(action: onStart) { Image(systemName: "record.circle") }
                        .buttonStyle(RecordingControlStyle())
                        .help("开始录制").accessibilityLabel("开始录制")
                }
                if session.phase == .recording || session.phase == .paused {
                    Button(action: onPause) { Image(systemName: session.phase == .paused ? "play.fill" : "pause.fill") }
                        .buttonStyle(RecordingControlStyle())
                        .help(L(session.phase == .paused ? "继续录制" : "暂停录制"))
                        .accessibilityLabel(L(session.phase == .paused ? "继续录制" : "暂停录制"))
                    Button(action: onStop) { Image(systemName: "stop.fill") }
                        .buttonStyle(RecordingControlStyle())
                        .help("停止并复制").accessibilityLabel("停止并复制")
                }
                Rectangle().fill(Palette.line).frame(width: 1, height: 18).allowsHitTesting(false)
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.danger)
                }
                .buttonStyle(RecordingControlStyle())
                    .help("取消录制").accessibilityLabel("取消录制")
                let canConfirm = [.recording, .paused, .review].contains(session.phase)
                Button(action: onConfirm) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13.5, weight: .bold))
                }
                .buttonStyle(RecordingConfirmStyle(active: canConfirm))
                .disabled(!canConfirm)
                .help("复制到剪贴板").accessibilityLabel("复制到剪贴板")
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 10).frame(height: 42)
            .background(WindowDragHandle())
            .background { PorcelainBarBackground(cornerRadius: 10, shadowRadius: 10, shadowY: 4) }
            if let error = session.copyError {
                Text(error).font(.system(size: 11)).foregroundStyle(Palette.danger).lineLimit(2)
                    .padding(8).frame(maxWidth: .infinity)
                    .background { PorcelainBarBackground(cornerRadius: 8, shadowRadius: 8, shadowY: 3) }
            }
        }
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(AppAppearanceMode.stored.preferredColorScheme)
    }
}
private struct WindowDragHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> DraggableView { DraggableView() }
    func updateNSView(_ nsView: DraggableView, context: Context) {}
}

/// Moves a borderless window by following the pointer. `performDrag(with:)`
/// did not move the non-activating recording bar: an inactive panel swallows
/// the first click, so the drag never started.
struct ManualWindowDrag {
    private var mouseStart = CGPoint.zero
    private var originStart = CGPoint.zero
    private(set) var isActive = false

    mutating func begin(_ event: NSEvent, window: NSWindow) {
        mouseStart = Self.globalLocation(of: event)
        originStart = window.frame.origin
        isActive = true
    }

    mutating func drag(_ event: NSEvent, window: NSWindow, useVisibleFrame: Bool = false) {
        guard isActive else { return }
        let mouse = Self.globalLocation(of: event)
        let proposed = CGPoint(x: originStart.x + mouse.x - mouseStart.x,
                               y: originStart.y + mouse.y - mouseStart.y)
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? window.screen ?? NSScreen.main
        guard let screenFrame = (useVisibleFrame ? screen?.visibleFrame : screen?.frame) else {
            window.setFrameOrigin(proposed)
            return
        }
        window.setFrameOrigin(Self.constrained(proposed, size: window.frame.size, screen: screenFrame))
    }

    mutating func end() { isActive = false }

    /// Keeps part of the window on screen, and its top edge below the top of
    /// the screen, the way macOS constrains titled windows.
    static func constrained(_ origin: CGPoint, size: CGSize, screen: CGRect) -> CGPoint {
        let keep: CGFloat = 40
        let x = min(max(origin.x, screen.minX - size.width + keep), screen.maxX - keep)
        let y = min(max(origin.y, screen.minY - size.height + keep), screen.maxY - size.height)
        return CGPoint(x: x, y: y)
    }

    /// The event's own position in global Cocoa coordinates. Unlike
    /// `locationInWindow`, it does not shift while the window moves.
    static func globalLocation(of event: NSEvent) -> CGPoint {
        if let location = event.cgEvent?.location, let primary = NSScreen.screens.first {
            return CGPoint(x: location.x, y: primary.frame.maxY - location.y)
        }
        if let window = event.window { return window.convertPoint(toScreen: event.locationInWindow) }
        return NSEvent.mouseLocation
    }
}

private final class DraggableView: NSView {
    private var drag = ManualWindowDrag()

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        drag.begin(event, window: window)
        NSCursor.closedHand.set()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        drag.drag(event, window: window)
    }

    override func mouseUp(with event: NSEvent) {
        drag.end()
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}

private struct RecordingControlStyle: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    @StoredState private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Palette.ink)
            .frame(width: 28, height: 28)
            .background(configuration.isPressed ? Palette.line : (hovered ? Palette.controlHover : .clear),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .opacity(enabled ? 1 : 0.35)
            .onHover { hovered = $0 }
    }
}

private struct RecordingConfirmStyle: ButtonStyle {
    let active: Bool
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let foreground = active ? Palette.success : Palette.secondaryInk
        let background = active
            ? (configuration.isPressed ? Palette.success.opacity(0.24) : (hovered ? Palette.success.opacity(0.18) : Palette.emeraldSoft))
            : Palette.sidebar
        let border = active ? Palette.success.opacity(0.38) : Palette.borderStrong
        return configuration.label
            .foregroundStyle(foreground)
            .frame(width: 28, height: 28)
            .background(background, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).stroke(border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .onHover { hovered = $0 }
    }
}

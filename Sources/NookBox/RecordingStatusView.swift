import AppKit
import SwiftUI

struct RecordingStatusView: View {
    @ObservedObject var session: RecordingSession
    @ObservedObject var recorder: ScreenRecorder
    @ObservedObject var annotations: RecordingAnnotationState
    var onOpenMicrophoneSettings: (() -> Void)?
    var onStart: () -> Void
    var onPause: () -> Void
    var onToggleSystemAudio: () -> Void
    var onToggleMicrophone: () -> Void
    var onConfirm: () -> Void
    var onCancel: () -> Void
    var onPreferredSizeChange: ((CGSize) -> Void)?

    private var barWidth: CGFloat {
        if annotations.isToolbarVisible { return 430 }
        return session.format == .video ? 430 : 374
    }

    private var preferredHeight: CGFloat {
        var height: CGFloat = 42
        if annotations.isToolbarVisible { height += 4 + 36 }
        if session.copyError != nil || session.audioNotice != nil { height += 4 + 34 }
        return height
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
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
                    Spacer(minLength: 4)
                    if [.starting, .pausing, .stopping, .copying].contains(session.phase) { ProgressView().controlSize(.small) }
                    if session.phase == .paused {
                        Text(L("已暂停"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Palette.warning)
                    }
                }
                .allowsHitTesting(false)

                if session.format == .video {
                    let sysOn = recorder.audioOptions.captureSystemAudio
                    Button(action: onToggleSystemAudio) {
                        Image(systemName: sysOn ? "speaker.wave.2.fill" : "speaker.slash")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(RecordingToggleStyle(active: sysOn))
                    .help(L(sysOn ? "系统声音：已开启（点击静音）" : "系统声音：已关闭（点击开启）"))
                    .accessibilityLabel(L(sysOn ? "关闭系统声音" : "开启系统声音"))

                    let micOn = recorder.audioOptions.captureMicrophone
                    Button(action: onToggleMicrophone) {
                        Image(systemName: micOn ? "mic.fill" : "mic.slash")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(RecordingToggleStyle(active: micOn))
                    .help(L(micOn ? "麦克风：已开启（点击关闭）" : "麦克风：已关闭（点击开启）"))
                    .accessibilityLabel(L(micOn ? "关闭麦克风" : "开启麦克风"))
                }

                Button {
                    annotations.toggleAnnotationDrawer()
                } label: {
                    Image(systemName: annotations.isDrawingEnabled ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle")
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .buttonStyle(RecordingToggleStyle(active: annotations.isToolbarVisible || annotations.isDrawingEnabled))
                .help(L("录屏标注（画笔 / 箭头 / 图形）"))
                .accessibilityLabel(L("录屏标注"))

                Rectangle().fill(Palette.line).frame(width: 1, height: 18).allowsHitTesting(false)

                if session.phase == .ready {
                    Button(action: onStart) { Image(systemName: "record.circle") }
                        .buttonStyle(RecordingControlStyle())
                        .help(L("开始录制")).accessibilityLabel(L("开始录制"))
                }
                if session.phase == .recording || session.phase == .paused {
                    Button(action: onPause) { Image(systemName: session.phase == .paused ? "play.fill" : "pause.fill") }
                        .buttonStyle(RecordingControlStyle())
                        .help(L(session.phase == .paused ? "继续录制" : "暂停录制"))
                        .accessibilityLabel(L(session.phase == .paused ? "继续录制" : "暂停录制"))
                }
                Rectangle().fill(Palette.line).frame(width: 1, height: 18).allowsHitTesting(false)
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.danger)
                }
                .buttonStyle(RecordingControlStyle())
                .help(L("取消录制")).accessibilityLabel(L("取消录制"))
                let canConfirm = [.recording, .paused, .review].contains(session.phase)
                Button(action: onConfirm) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13.5, weight: .bold))
                }
                .buttonStyle(RecordingConfirmStyle(active: canConfirm))
                .disabled(!canConfirm)
                .help(L("完成并复制到剪贴板")).accessibilityLabel(L("完成并复制到剪贴板"))
            }
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 10).frame(height: 42)
            .background(WindowDragHandle())
            .background { PorcelainBarBackground(cornerRadius: 10, shadowRadius: 10, shadowY: 4) }

            if annotations.isToolbarVisible {
                annotationDrawer
            }

            if let error = session.copyError {
                Text(error).font(.system(size: 11)).foregroundStyle(Palette.danger).lineLimit(2)
                    .padding(.horizontal, 10).frame(height: 34).frame(maxWidth: .infinity)
                    .background { PorcelainBarBackground(cornerRadius: 8, shadowRadius: 8, shadowY: 3) }
            } else if let audioNotice = session.audioNotice {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.warning)
                    Text(audioNotice)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if let onOpenMicrophoneSettings {
                        Button { onOpenMicrophoneSettings() } label: {
                            Text(L("去开启"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Palette.accent)
                                .padding(.horizontal, 6)
                                .frame(height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                    }
                }
                .padding(.horizontal, 10).frame(height: 34).frame(maxWidth: .infinity)
                .background { PorcelainBarBackground(cornerRadius: 8, shadowRadius: 8, shadowY: 3) }
            }
        }
        .frame(width: barWidth, height: preferredHeight, alignment: .top)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(AppAppearanceMode.stored.preferredColorScheme)
        .onChange(of: CGSize(width: barWidth, height: preferredHeight), initial: true) { _, newSize in
            onPreferredSizeChange?(newSize)
        }
    }

    private var annotationDrawer: some View {
        HStack(spacing: 4) {
            ForEach(RecordingAnnotationTool.allCases) { tool in
                Button {
                    annotations.selectTool(tool)
                } label: {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(RecordingToggleStyle(active: annotations.activeTool == tool, compact: true))
                .help(tool.title)
                .accessibilityLabel(tool.title)
            }

            Rectangle().fill(Palette.line).frame(width: 1, height: 16).padding(.horizontal, 2)

            ForEach(RecordingAnnotationState.presetColors, id: \.self) { hex in
                let selected = annotations.colorHex == hex
                Button {
                    annotations.selectColor(hex)
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 14, height: 14)
                        .overlay {
                            Circle()
                                .stroke(
                                    hex == "FFFFFF" ? Palette.borderStrong : Color.black.opacity(0.15),
                                    lineWidth: 0.8
                                )
                        }
                        .padding(2.5)
                        .overlay {
                            if selected {
                                Circle().stroke(Palette.accent, lineWidth: 1.6)
                            }
                        }
                        .frame(width: 22, height: 22)
                        .contentShape(Circle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 11))
                .help(L("切换画笔颜色"))
            }

            Rectangle().fill(Palette.line).frame(width: 1, height: 16).padding(.horizontal, 2)

            Button {
                annotations.cycleLineWidth()
            } label: {
                let diameter = max(4, min(11, annotations.lineWidth * 1.6))
                Circle()
                    .fill(Palette.ink)
                    .frame(width: diameter, height: diameter)
            }
            .buttonStyle(RecordingControlStyle(compact: true))
            .help(L("切换线条粗细"))
            .accessibilityLabel(L("切换线条粗细"))

            Button {
                annotations.undo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(RecordingControlStyle(compact: true))
            .disabled(!annotations.canUndo)
            .help(L("撤销"))
            .accessibilityLabel(L("撤销"))

            Button {
                annotations.redo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(RecordingControlStyle(compact: true))
            .disabled(!annotations.canRedo)
            .help(L("重做"))
            .accessibilityLabel(L("重做"))

            Button {
                annotations.clear()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(annotations.hasAnnotations ? Palette.danger : Palette.muted)
            }
            .buttonStyle(RecordingControlStyle(compact: true))
            .disabled(!annotations.hasAnnotations)
            .help(L("清空标注"))
            .accessibilityLabel(L("清空标注"))
        }
        .padding(.horizontal, 8)
        .frame(height: 36)
        .frame(maxWidth: .infinity)
        .background { PorcelainBarBackground(cornerRadius: 9, shadowRadius: 8, shadowY: 3) }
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
    var compact = false
    @Environment(\.isEnabled) var enabled
    @StoredState private var hovered = false
    func makeBody(configuration: Configuration) -> some View {
        let side: CGFloat = compact ? 25 : 28
        configuration.label
            .foregroundStyle(Palette.ink)
            .frame(width: side, height: side)
            .background(configuration.isPressed ? Palette.line : (hovered ? Palette.controlHover : .clear),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .opacity(enabled ? 1 : 0.35)
            .onHover { hovered = $0 }
    }
}

private struct RecordingToggleStyle: ButtonStyle {
    let active: Bool
    var compact = false
    @Environment(\.isEnabled) var enabled
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let side: CGFloat = compact ? 25 : 28
        let foreground = active ? Palette.accent : Palette.secondaryInk
        let background = active
            ? (configuration.isPressed ? Palette.accent.opacity(0.24) : (hovered ? Palette.accent.opacity(0.18) : Palette.accentSoft))
            : (configuration.isPressed ? Palette.line : (hovered ? Palette.controlHover : .clear))
        return configuration.label
            .foregroundStyle(foreground)
            .frame(width: side, height: side)
            .background(background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Palette.accent.opacity(0.35), lineWidth: 1)
                }
            }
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

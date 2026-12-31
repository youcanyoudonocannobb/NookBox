import AppKit
import SwiftUI
import Translation

extension AppAppearanceMode {
    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// MSnip-inspired dual-mode design tokens (Daylight Porcelain / Carbon Dark).
enum Palette {
    private static func dynamicColor(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: dynamicNSColor(light: light, dark: dark))
    }

    static func dynamicNSColor(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }

    static let nsWindowBackground = dynamicNSColor(
        light: NSColor(srgbRed: 0.953, green: 0.961, blue: 0.976, alpha: 1.0),
        dark: NSColor(srgbRed: 0.067, green: 0.075, blue: 0.090, alpha: 1.0)
    )

    static let background = Color(nsColor: nsWindowBackground)

    static let barBg = dynamicColor(
        light: NSColor(srgbRed: 0.980, green: 0.984, blue: 0.992, alpha: 1.0),
        dark: NSColor(srgbRed: 0.082, green: 0.094, blue: 0.118, alpha: 1.0)
    )

    /// Segmented pill track & subtle surface.
    static let sidebar = dynamicColor(
        light: NSColor(srgbRed: 0.933, green: 0.945, blue: 0.965, alpha: 1.0),
        dark: NSColor(srgbRed: 0.075, green: 0.086, blue: 0.106, alpha: 1.0)
    )

    static let panel = dynamicColor(
        light: NSColor.white,
        dark: NSColor(srgbRed: 0.106, green: 0.122, blue: 0.149, alpha: 1.0)
    )

    static let segActiveBg = dynamicColor(
        light: NSColor.white,
        dark: NSColor(srgbRed: 0.192, green: 0.220, blue: 0.275, alpha: 1.0)
    )

    static let controlBg = dynamicColor(
        light: NSColor(srgbRed: 0.984, green: 0.988, blue: 0.996, alpha: 1.0),
        dark: NSColor(srgbRed: 0.145, green: 0.165, blue: 0.204, alpha: 1.0)
    )

    static let controlHover = dynamicColor(
        light: NSColor(srgbRed: 0.937, green: 0.949, blue: 0.973, alpha: 1.0),
        dark: NSColor(srgbRed: 0.188, green: 0.216, blue: 0.267, alpha: 1.0)
    )

    static let inputBg = dynamicColor(
        light: NSColor(srgbRed: 0.961, green: 0.969, blue: 0.980, alpha: 1.0),
        dark: NSColor(srgbRed: 0.075, green: 0.086, blue: 0.106, alpha: 1.0)
    )

    static let sage = dynamicColor(
        light: NSColor(srgbRed: 0.953, green: 0.973, blue: 1.000, alpha: 1.0),
        dark: NSColor(srgbRed: 0.094, green: 0.125, blue: 0.180, alpha: 1.0)
    )

    static let porcelainTop = dynamicColor(
        light: NSColor.white,
        dark: NSColor(srgbRed: 0.145, green: 0.161, blue: 0.198, alpha: 1.0)
    )

    static let porcelainBottom = dynamicColor(
        light: NSColor(srgbRed: 0.958, green: 0.967, blue: 0.982, alpha: 1.0),
        dark: NSColor(srgbRed: 0.100, green: 0.114, blue: 0.145, alpha: 1.0)
    )

    static let porcelainSpecular = dynamicColor(
        light: NSColor.white.withAlphaComponent(0.95),
        dark: NSColor.white.withAlphaComponent(0.14)
    )

    static let ink = dynamicColor(
        light: NSColor(srgbRed: 0.078, green: 0.098, blue: 0.137, alpha: 1.0),
        dark: NSColor(srgbRed: 0.949, green: 0.961, blue: 0.980, alpha: 1.0)
    )

    static let secondaryInk = dynamicColor(
        light: NSColor(srgbRed: 0.318, green: 0.357, blue: 0.427, alpha: 1.0),
        dark: NSColor(srgbRed: 0.624, green: 0.671, blue: 0.749, alpha: 1.0)
    )

    static let muted = dynamicColor(
        light: NSColor(srgbRed: 0.475, green: 0.514, blue: 0.584, alpha: 1.0),
        dark: NSColor(srgbRed: 0.455, green: 0.502, blue: 0.580, alpha: 1.0)
    )

    static var accent: Color {
        let choice = AppAccentColor.stored
        return dynamicColor(light: choice.lightNSColor, dark: choice.darkNSColor)
    }

    static var accentDeep: Color {
        let choice = AppAccentColor.stored
        return dynamicColor(light: choice.lightDeepNSColor, dark: choice.darkDeepNSColor)
    }

    static var accentTop: Color {
        let choice = AppAccentColor.stored
        return dynamicColor(light: choice.lightTopNSColor, dark: choice.darkTopNSColor)
    }

    static var accentSoft: Color {
        let choice = AppAccentColor.stored
        return dynamicColor(
            light: choice.lightNSColor.withAlphaComponent(0.13),
            dark: choice.darkNSColor.withAlphaComponent(0.18)
        )
    }

    static let line = dynamicColor(
        light: NSColor(srgbRed: 0.06, green: 0.10, blue: 0.18, alpha: 0.095),
        dark: NSColor(white: 1.0, alpha: 0.085)
    )

    static let borderStrong = dynamicColor(
        light: NSColor(srgbRed: 0.06, green: 0.10, blue: 0.18, alpha: 0.165),
        dark: NSColor(white: 1.0, alpha: 0.160)
    )

    static let divider = dynamicColor(
        light: NSColor(srgbRed: 0.06, green: 0.10, blue: 0.18, alpha: 0.065),
        dark: NSColor(white: 1.0, alpha: 0.060)
    )

    static let hoverSoft = dynamicColor(
        light: NSColor(white: 0.0, alpha: 0.036),
        dark: NSColor(white: 1.0, alpha: 0.045)
    )

    static let badgeBg = dynamicColor(
        light: NSColor(srgbRed: 0.06, green: 0.10, blue: 0.18, alpha: 0.058),
        dark: NSColor(white: 1.0, alpha: 0.075)
    )

    static let inactiveDot = dynamicColor(
        light: NSColor(white: 0.0, alpha: 0.180),
        dark: NSColor(white: 1.0, alpha: 0.180)
    )

    static let shadow = dynamicColor(
        light: NSColor(srgbRed: 0.06, green: 0.10, blue: 0.18, alpha: 0.09),
        dark: NSColor.black.withAlphaComponent(0.32)
    )

    static let success = dynamicColor(
        light: NSColor(srgbRed: 0.051, green: 0.580, blue: 0.408, alpha: 1.0),
        dark: NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 1.0)
    )

    static let emeraldSoft = dynamicColor(
        light: NSColor(srgbRed: 0.051, green: 0.580, blue: 0.408, alpha: 0.12),
        dark: NSColor(srgbRed: 0.204, green: 0.827, blue: 0.600, alpha: 0.15)
    )

    static let warning = dynamicColor(
        light: NSColor(srgbRed: 0.847, green: 0.467, blue: 0.024, alpha: 1.0),
        dark: NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 1.0)
    )

    static let danger = dynamicColor(
        light: NSColor(srgbRed: 0.863, green: 0.149, blue: 0.149, alpha: 1.0),
        dark: NSColor(srgbRed: 0.973, green: 0.443, blue: 0.443, alpha: 1.0)
    )

    // Floating overlay tokens mapped to MSnip Carbon/Porcelain surfaces.
    static let overlay = Color(nsColor: NSColor(srgbRed: 0.082, green: 0.094, blue: 0.118, alpha: 0.96))
    static let overlayRaised = Color(nsColor: NSColor(srgbRed: 0.145, green: 0.165, blue: 0.204, alpha: 0.96))
    static let overlayInk = Color(nsColor: NSColor(srgbRed: 0.949, green: 0.961, blue: 0.980, alpha: 1.0))
    static let overlayMuted = Color(nsColor: NSColor(srgbRed: 0.624, green: 0.671, blue: 0.749, alpha: 1.0))
    static let overlayAccent = Color(nsColor: NSColor(srgbRed: 0.310, green: 0.565, blue: 1.000, alpha: 1.0))

    // AppKit twins of the tokens above, for views that draw text themselves
    // (the placeholder text editor).
    static let inkNS = dynamicNSColor(
        light: NSColor(srgbRed: 0.078, green: 0.098, blue: 0.137, alpha: 1.0),
        dark: NSColor(srgbRed: 0.949, green: 0.961, blue: 0.980, alpha: 1.0)
    )

    static let mutedNS = dynamicNSColor(
        light: NSColor(srgbRed: 0.475, green: 0.514, blue: 0.584, alpha: 1.0),
        dark: NSColor(srgbRed: 0.455, green: 0.502, blue: 0.580, alpha: 1.0)
    )
}

extension Color {
    init(hex: String) { self.init(nsColor: NSColor(hex: hex)) }
}

// Select the property wrapper explicitly on SDKs that also expose a State macro.
typealias StoredState<Value> = SwiftUI.State<Value>

@MainActor
private final class HotkeyCaptureCoordinator: ObservableObject {
    let id = UUID()
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []
    private weak var window: NSWindow?
    private var onCapture: ((HotkeySettings) -> Void)?
    private var onInvalid: ((String) -> Void)?
    private var onCancel: (() -> Void)?

    var isActive: Bool { monitor != nil }

    func start(window: NSWindow?,
               onCapture: @escaping (HotkeySettings) -> Void,
               onInvalid: @escaping (String) -> Void,
               onCancel: @escaping () -> Void) {
        stop()
        self.window = window
        self.onCapture = onCapture
        self.onInvalid = onInvalid
        self.onCancel = onCancel
        let center = NotificationCenter.default
        let cancelNow: () -> Void = { [weak self] in
            guard let self else { return }
            let cancel = self.onCancel
            self.stop()
            cancel?()
        }
        if let window {
            for name in [NSWindow.didResignKeyNotification,
                         NSWindow.willCloseNotification,
                         NSWindow.didMiniaturizeNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { _ in
                    Task { @MainActor in cancelNow() }
                })
            }
        }
        observers.append(center.addObserver(forName: NSApplication.willResignActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in cancelNow() }
        })
        observers.append(center.addObserver(forName: .nookboxCancelHotkeyRecording, object: nil, queue: .main) { _ in
            Task { @MainActor in cancelNow() }
        })
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if let window = self.window, let eventWindow = event.window, eventWindow !== window {
                if event.type == .leftMouseDown {
                    let cancel = self.onCancel
                    self.stop()
                    cancel?()
                }
                return event
            }

            if event.type == .leftMouseDown {
                // Keep recording active when clicking inside the focused field editor
                // so the user can reposition the cursor while typing a shortcut string.
                if let editor = event.window?.firstResponder as? NSTextView {
                    let rectInWindow = editor.convert(editor.bounds, to: nil).insetBy(dx: -8, dy: -8)
                    if rectInWindow.contains(event.locationInWindow) {
                        return event
                    }
                }
                let cancel = self.onCancel
                self.stop()
                cancel?()
                return event
            }

            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if event.keyCode == 53 && flags.isEmpty {
                let cancel = self.onCancel
                self.stop()
                cancel?()
                return nil
            }

            // Plain typing (including Shift for capitals) remains available for
            // manual notation such as "option+shift+s", while non-typing Shift
            // combinations like Shift+Space are captured immediately.
            guard HotkeySettings.shouldCaptureLiveKeyEvent(keyCode: event.keyCode, modifiers: flags) else {
                return event
            }
            guard let captured = HotkeySettings.fromKeyEvent(keyCode: event.keyCode, modifiers: flags) else {
                self.onInvalid?("这个按键不能作为快捷键，请换一个按键")
                return nil
            }
            self.onCapture?(captured)
            return nil
        }
    }

    func stop() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        if !observers.isEmpty {
            let center = NotificationCenter.default
            for observer in observers {
                center.removeObserver(observer)
            }
            observers.removeAll()
        }
        window = nil
        onCapture = nil
        onInvalid = nil
        onCancel = nil
    }
}

struct HotkeyRow: View {
    let title: String
    var symbol: String? = nil
    @Binding var settings: HotkeySettings
    var onRecordingChanged: (UUID, Bool) -> Void = { _, _ in }
    var onRemove: (() -> Void)? = nil
    @StoredState private var draft = ""
    @StoredState private var message: String?
    @StoredState private var isRecording = false
    @StoredState private var hovered = false
    @StateObject private var captureCoordinator = HotkeyCaptureCoordinator()
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 26, height: 26)
                    .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(title))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Palette.ink)
                if isRecording {
                    Text("请按下组合键，按 Esc 取消")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.accent)
                        .lineLimit(1)
                } else if let message {
                    Text(LocalizedStringKey(message))
                        .font(.system(size: 10.5))
                        .foregroundStyle(Palette.accent)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 8) {
                let fieldShape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                ZStack {
                    fieldShape
                        .fill(isRecording ? Palette.accentSoft : Palette.inputBg)
                        .contentShape(fieldShape)
                        .onTapGesture { focused = true }
                    TextField("⌥A", text: $draft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .multilineTextAlignment(.center)
                        .labelsHidden()
                        .focused($focused)
                        .onSubmit { apply() }
                        .help("点击后直接按下组合键，也可以输入 option+shift+s")
                        .padding(.horizontal, 10)
                }
                .frame(width: 126, height: 29)
                .overlay {
                    fieldShape
                        .stroke(isRecording ? Palette.accent : focused ? Palette.accent.opacity(0.75) : Palette.borderStrong.opacity(0.75),
                                lineWidth: isRecording || focused ? 1.5 : 1)
                        .allowsHitTesting(false)
                }
                if draft != settings.symbol {
                    Button("应用") { apply() }
                        .buttonStyle(QuietButton())
                }
                if let onRemove {
                    Button {
                        if isRecording { finishRecording() }
                        onRemove()
                    } label: {
                        Image(systemName: "minus.circle")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("移除快捷键"))
                    .accessibilityLabel(L("移除快捷键"))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(minHeight: 48)
        .background(hovered ? Palette.hoverSoft : Color.clear)
        .onHover { hovered = $0 }
        .onAppear {
            draft = settings.symbol
        }
        .onChange(of: settings) { _, value in
            if !focused { draft = value.symbol }
        }
        .onChange(of: focused) { _, active in
            if active { beginRecording() }
            else { finishRecording() }
        }
        .onChange(of: draft) { _, _ in
            if message?.hasPrefix(L("已应用")) != true { message = nil }
        }
        .onDisappear {
            captureCoordinator.stop()
            if isRecording {
                isRecording = false
                onRecordingChanged(captureCoordinator.id, false)
            }
        }
    }

    private func apply() {
        finishRecording()
        guard let parsed = HotkeySettings.parseInput(draft) else {
            message = L("格式无效，请包含至少一个修饰键")
            return
        }
        settings = parsed
        draft = parsed.symbol
        message = "\(L("已应用")) \(parsed.symbol)"
        focused = false
    }

    private func beginRecording() {
        guard !isRecording else { return }
        isRecording = true
        message = nil
        onRecordingChanged(captureCoordinator.id, true)
        captureCoordinator.start(window: NSApp.keyWindow, onCapture: { captured in
            settings = captured
            draft = captured.symbol
            message = "\(L("已应用")) \(captured.symbol)"
            finishRecording()
            focused = false
        }, onInvalid: { text in
            message = L(text)
        }, onCancel: {
            finishRecording()
            focused = false
        })
    }

    private func finishRecording() {
        guard isRecording else { return }
        captureCoordinator.stop()
        isRecording = false
        onRecordingChanged(captureCoordinator.id, false)
    }
}

struct CaptureEditorView: View {
    @ObservedObject var model: AppModel
    @StoredState private var configuration: TranslationSession.Configuration?
    var floating = false

    var body: some View {
        Group {
            if model.editorMode == .annotation {
                VStack(spacing: 2) {
                    if let image = model.image {
                        ImageCanvas(model: model, image: image, marks: model.marks, tool: model.tool,
                                    colorHex: model.markColor, zoom: $model.zoomFactor,
                                    resetID: model.viewportResetID, movesWindow: floating, enabled: !model.isBusy,
                                    filledShapes: model.fillShapes,
                                    lineWidthPoints: model.markLineWidthPoints,
                                    numberSizePoints: model.numberSizePoints,
                                    nextNumberValue: model.nextNumberValue,
                                    arrowDoubleHeaded: model.arrowDoubleHeaded,
                                    textFontSize: model.textFontSize,
                                    textPresentation: model.textPresentation,
                                    maskStyle: model.maskStyle,
                                    maskSizePoints: model.maskSizePoints,
                                    spotlightStrength: model.spotlightStrength,
                                    onEscape: model.closeEditor)
                            .frame(minHeight: 130, maxHeight: .infinity).layoutPriority(1)
                        AnnotationToolbar(model: model, showsSelectionTools: true, showsChevrons: false)
                            .padding(.horizontal, 4)
                            .padding(.bottom, floating ? 0 : 12)
                    }
                }
                .padding(.top, floating ? 0 : 28)
            } else if model.editorMode == .recognition {
                OCRWorkspaceView(model: model)
            } else {
                TextWorkspaceView(model: model)
            }
        }
        .background { if !floating { VisualBackground() } }
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .onChange(of: model.translationJob?.id, initial: true) { _, _ in configureTranslation() }
        .onChange(of: model.activeEditor) { _, _ in configureTranslation() }
        .translationTask(configuration) { session in
            guard model.activeEditor == (floating ? "overlay" : "editor"),
                  let job = model.translationJob else { return }
            do {
                let result = try await session.translate(job.text)
                model.finishTranslation(job, text: result.targetText)
            } catch { model.failTranslation(job, error: error) }
        }
    }

    private func configureTranslation() {
        guard model.activeEditor == (floating ? "overlay" : "editor"),
              let job = model.translationJob,
              job.provider == .apple else { configuration = nil; return }
        let source = job.source == "auto" ? nil : Locale.Language(identifier: job.source)
        let target = Locale.Language(identifier: job.target)
        configuration = TranslationSession.Configuration(source: source, target: target)
    }
}

struct VisualBackground: View {
    var body: some View {
        Palette.background
    }
}

/// MSnip zero-blur Porcelain surface: subtle top-to-bottom gradient + 1px top specular highlight + crisp hairline border.
struct PorcelainBarBackground: View {
    var cornerRadius: CGFloat = 10
    var shadowRadius: CGFloat = 10
    var shadowY: CGFloat = 4

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Palette.porcelainTop, Palette.porcelainBottom],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .overlay(alignment: .top) {
                RoundedRectangle(cornerRadius: max(1, cornerRadius - 0.75), style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Palette.porcelainSpecular, .clear],
                            startPoint: .top,
                            endPoint: .center
                        ),
                        lineWidth: 1
                    )
                    .padding(0.75)
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Palette.borderStrong, lineWidth: 1)
            }
            .shadow(color: Palette.shadow, radius: shadowRadius, y: shadowY)
    }
}

struct FullHitPlainButtonStyle: ButtonStyle {
    var cornerRadius: CGFloat = 7
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .opacity(configuration.isPressed && isEnabled ? 0.78 : 1)
    }
}

/// Renders an input box background behind a plain `TextField`/`SecureField` so
/// clicking anywhere in the padding or empty space focuses the field (without
/// intercepting text clicks or drag-selection) and highlights the border while
/// focused.
struct InputBoxSurface<Content: View>: View {
    let cornerRadius: CGFloat
    let minHeight: CGFloat?
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let focused: Bool
    let fillColor: Color
    let onTapFocus: () -> Void
    @ViewBuilder let content: () -> Content

    init(cornerRadius: CGFloat = 8,
         minHeight: CGFloat? = 34,
         horizontalPadding: CGFloat = 10,
         verticalPadding: CGFloat = 0,
         focused: Bool = false,
         fillColor: Color = Palette.inputBg,
         onTapFocus: @escaping () -> Void,
         @ViewBuilder content: @escaping () -> Content) {
        self.cornerRadius = cornerRadius
        self.minHeight = minHeight
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.focused = focused
        self.fillColor = fillColor
        self.onTapFocus = onTapFocus
        self.content = content
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content()
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(maxWidth: .infinity, minHeight: minHeight, alignment: .leading)
            .background {
                shape
                    .fill(fillColor)
                    .contentShape(shape)
                    .onTapGesture(perform: onTapFocus)
            }
            .overlay {
                shape
                    .stroke(focused ? Palette.accent : Palette.line,
                            lineWidth: focused ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
    }
}

struct AccentButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 13)
            .frame(minHeight: 30)
            .foregroundStyle(.white)
            .background(
                LinearGradient(
                    colors: configuration.isPressed
                        ? [Palette.accentDeep, Palette.accentDeep]
                        : [Palette.accentTop.opacity(hovered ? 0.94 : 1), Palette.accentDeep],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovered = $0 }
    }
}

struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 11)
            .frame(minHeight: 28)
            .foregroundStyle(Palette.ink)
            .background(configuration.isPressed ? Palette.line : hovered ? Palette.controlHover : Palette.controlBg,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(isEnabled ? 1 : 0.45)
            .onHover { hovered = $0 }
    }
}

struct MSnipSegmentOption<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    var symbol: String? = nil
    var localized: Bool = true
    var showsBadge: Bool = false
}

struct MSnipSegmentedControl<ID: Hashable>: View {
    let options: [MSnipSegmentOption<ID>]
    @Binding var selection: ID
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                segmentButton(option)
            }
        }
        .padding(3)
        .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: compact ? 8 : 9.5, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 8 : 9.5, style: .continuous)
                .stroke(Palette.line, lineWidth: 1)
        )
    }

    private func segmentButton(_ option: MSnipSegmentOption<ID>) -> some View {
        let isSelected = selection == option.id
        return Button {
            guard selection != option.id else { return }
            withTransaction(Transaction(animation: nil)) {
                selection = option.id
            }
        } label: {
            HStack(spacing: 5) {
                if let symbol = option.symbol {
                    Image(systemName: symbol)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Palette.accent : Palette.secondaryInk)
                }
                Group {
                    if option.localized {
                        Text(LocalizedStringKey(option.title))
                    } else {
                        Text(verbatim: option.title)
                    }
                }
                .font(.system(size: compact ? 11.5 : 12.5, weight: isSelected ? .semibold : .medium))
                .foregroundStyle(isSelected ? Palette.ink : Palette.secondaryInk)
                .lineLimit(1)
                if option.showsBadge {
                    Circle()
                        .fill(Color(nsColor: NSColor(srgbRed: 1.0, green: 0.23, blue: 0.19, alpha: 1.0)))
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, compact ? 10 : 13)
            .frame(height: compact ? 24 : 28)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous)
                        .fill(Palette.segActiveBg)
                        .shadow(color: Palette.shadow.opacity(0.6), radius: 2, y: 1)
                        .overlay(
                            RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous)
                                .stroke(Palette.line, lineWidth: 1)
                        )
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

struct MSnipThemeToggleButton: View {
    @ObservedObject var model: AppModel
    var showsLabel: Bool = true
    @Environment(\.colorScheme) private var colorScheme
    @StoredState private var hovered = false

    private var isDark: Bool {
        switch model.appearanceMode {
        case .dark: return true
        case .light: return false
        case .system: return colorScheme == .dark
        }
    }

    var body: some View {
        Button {
            model.appearanceMode = isDark ? .light : .dark
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isDark ? "sun.max" : "moon")
                    .font(.system(size: showsLabel ? 11.5 : 12.5, weight: .medium))
                if showsLabel {
                    Text(LocalizedStringKey(isDark ? "明亮" : "暗黑"))
                        .font(.system(size: 12, weight: .semibold))
                }
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, showsLabel ? 11 : 0)
            .frame(width: showsLabel ? nil : 30, height: 30)
            .background(hovered ? Palette.controlHover : Palette.controlBg,
                        in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .stroke(Palette.line, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(L(isDark ? "切换到明亮模式" : "切换到暗黑模式"))
        .accessibilityLabel(Text(LocalizedStringKey(isDark ? "切换到明亮模式" : "切换到暗黑模式")))
    }
}

struct PanelPinToggleButton: View {
    @Binding var isPinned: Bool
    var height: CGFloat = 30
    var cornerRadius: CGFloat = 7.5
    var showsLabel: Bool = true
    @StoredState private var hovered = false

    var body: some View {
        Button {
            isPinned.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: isPinned ? "pin.fill" : "pin")
                    .font(.system(size: showsLabel ? (height <= 28 ? 10.5 : 11.5) : (height <= 26 ? 10.5 : 12.5), weight: .semibold))
                if showsLabel {
                    Text(LocalizedStringKey(isPinned ? "已置顶" : "置顶"))
                        .font(.system(size: height <= 28 ? 10.5 : 12, weight: .semibold))
                }
            }
            .foregroundStyle(isPinned ? Palette.accent : Palette.ink)
            .padding(.horizontal, showsLabel ? (height <= 28 ? 9 : 11) : 0)
            .frame(width: showsLabel ? nil : height, height: height)
            .background(
                isPinned ? Palette.accentSoft : (hovered ? Palette.controlHover : Palette.controlBg),
                in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(isPinned ? Palette.accent.opacity(0.65) : Palette.line, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(L(isPinned ? "取消窗口置顶" : "置顶窗口"))
        .accessibilityLabel(Text(LocalizedStringKey(isPinned ? "取消窗口置顶" : "置顶窗口")))
        .accessibilityAddTraits(isPinned ? .isSelected : [])
    }
}

struct GitHubOctocatIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 16.0
        let ox = rect.midX - 8 * scale
        let oy = rect.midY - 8 * scale
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * scale, y: oy + y * scale)
        }
        var p = Path()
        p.move(to: pt(8, 0.2))
        p.addCurve(to: pt(0, 8.2), control1: pt(3.58, 0.2), control2: pt(0, 3.78))
        p.addCurve(to: pt(5.47, 15.79), control1: pt(0, 11.74), control2: pt(2.29, 14.73))
        p.addCurve(to: pt(6.02, 15.39), control1: pt(5.87, 15.86), control2: pt(6.02, 15.62))
        p.addLine(to: pt(6.02, 13.86))
        p.addCurve(to: pt(3.32, 12.71), control1: pt(3.79, 14.35), control2: pt(3.32, 12.71))
        p.addCurve(to: pt(2.43, 11.54), control1: pt(2.96, 11.78), control2: pt(2.43, 11.54))
        p.addCurve(to: pt(2.5, 11.16), control1: pt(1.7, 11.05), control2: pt(2.5, 11.16))
        p.addCurve(to: pt(3.73, 12.22), control1: pt(3.3, 11.22), control2: pt(3.73, 12.22))
        p.addCurve(to: pt(6.05, 12.97), control1: pt(4.44, 13.44), control2: pt(5.59, 13.09))
        p.addCurve(to: pt(6.42, 11.98), control1: pt(6.12, 12.45), control2: pt(6.33, 12.1))
        p.addCurve(to: pt(3.15, 7.98), control1: pt(4.64, 11.78), control2: pt(2.77, 11.09))
        p.addCurve(to: pt(4.02, 5.75), control1: pt(3.15, 7.09), control2: pt(3.47, 6.36))
        p.addCurve(to: pt(4.1, 3.55), control1: pt(3.92, 5.54), control2: pt(3.63, 4.69))
        p.addCurve(to: pt(6.3, 4.4), control1: pt(4.1, 3.55), control2: pt(4.77, 3.34))
        p.addCurve(to: pt(8, 4.17), control1: pt(6.94, 4.22), control2: pt(7.47, 4.17))
        p.addCurve(to: pt(9.7, 4.4), control1: pt(8.53, 4.17), control2: pt(9.06, 4.22))
        p.addCurve(to: pt(11.9, 3.55), control1: pt(11.23, 3.34), control2: pt(11.9, 3.55))
        p.addCurve(to: pt(11.98, 5.75), control1: pt(12.37, 4.69), control2: pt(12.08, 5.54))
        p.addCurve(to: pt(12.85, 7.98), control1: pt(12.53, 6.36), control2: pt(12.85, 7.09))
        p.addCurve(to: pt(9.57, 11.97), control1: pt(13.22, 11.1), control2: pt(11.35, 11.78))
        p.addCurve(to: pt(10.02, 13.38), control1: pt(9.83, 12.2), control2: pt(10.02, 12.66))
        p.addLine(to: pt(10.02, 15.39))
        p.addCurve(to: pt(10.58, 15.79), control1: pt(10.02, 15.62), control2: pt(10.17, 15.87))
        p.addCurve(to: pt(16, 8.2), control1: pt(13.71, 14.73), control2: pt(16, 11.74))
        p.addCurve(to: pt(8, 0.2), control1: pt(16, 3.78), control2: pt(12.42, 0.2))
        p.closeSubpath()
        return p
    }
}

struct DotGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        for x in stride(from: CGFloat(12), to: rect.width, by: 20) {
            for y in stride(from: CGFloat(12), to: rect.height, by: 20) {
                path.addEllipse(in: CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
        return path
    }
}

// MARK: - Traffic Light Vertical Alignment

private final class TrafficLightAlignerView: NSView {
    var headerHeight: CGFloat = 54 {
        didSet {
            if headerHeight != oldValue, let window { applyLayout(in: window) }
        }
    }
    var leadingInset: CGFloat = 18
    var buttonSpacing: CGFloat = 20

    private weak var observedWindow: NSWindow?
    private var observers: [NSObjectProtocol] = []
    private var isAdjusting = false

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, let current = observedWindow {
            restoreDefaultLayout(in: current)
            removeObservers()
            observedWindow = nil
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeObservers()
        guard let window else { return }
        observedWindow = window
        applyLayout(in: window)

        let center = NotificationCenter.default
        for name in [
            NSWindow.didResizeNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didResignKeyNotification,
            NSWindow.didExitFullScreenNotification
        ] {
            observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window else { return }
                    self.applyLayout(in: window)
                }
            })
        }

        if let close = window.standardWindowButton(.closeButton) {
            close.postsFrameChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: close, queue: .main) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let self, let window else { return }
                    self.applyLayout(in: window)
                }
            })
            if let tbView = close.superview {
                tbView.postsFrameChangedNotifications = true
                observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: tbView, queue: .main) { [weak self, weak window] _ in
                    MainActor.assumeIsolated {
                        guard let self, let window else { return }
                        self.applyLayout(in: window)
                    }
                })
            }
        }
    }

    override func layout() {
        super.layout()
        if let window { applyLayout(in: window) }
    }

    private func removeObservers() {
        let center = NotificationCenter.default
        for token in observers {
            center.removeObserver(token)
        }
        observers.removeAll()
    }

    private func restoreDefaultLayout(in window: NSWindow) {
        guard !isAdjusting, !window.styleMask.contains(.fullScreen) else { return }
        guard let close = window.standardWindowButton(.closeButton),
              let tbView = close.superview,
              let tbContainer = tbView.superview else { return }
        isAdjusting = true
        defer { isAdjusting = false }
        let defaultHeight: CGFloat = 32
        tbContainer.frame = NSRect(
            x: 0,
            y: window.frame.height - defaultHeight,
            width: window.frame.width,
            height: defaultHeight
        )
        tbView.frame = tbContainer.bounds
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (idx, type) in types.enumerated() {
            guard let btn = window.standardWindowButton(type) else { continue }
            btn.setFrameOrigin(NSPoint(x: 9 + CGFloat(idx) * 20, y: 9))
        }
    }

    func applyLayout(in window: NSWindow) {
        guard !isAdjusting, !window.styleMask.contains(.fullScreen) else { return }
        guard let close = window.standardWindowButton(.closeButton),
              let tbView = close.superview,
              let tbContainer = tbView.superview else { return }
        isAdjusting = true
        defer { isAdjusting = false }

        let targetContainer = NSRect(
            x: 0,
            y: window.frame.height - headerHeight,
            width: window.frame.width,
            height: headerHeight
        )
        if tbContainer.frame != targetContainer {
            tbContainer.frame = targetContainer
        }
        if tbView.frame != tbContainer.bounds {
            tbView.frame = tbContainer.bounds
        }
        let types: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
        for (idx, type) in types.enumerated() {
            guard let btn = window.standardWindowButton(type) else { continue }
            let targetOrigin = NSPoint(
                x: leadingInset + CGFloat(idx) * buttonSpacing,
                y: round((headerHeight - btn.frame.height) / 2)
            )
            if btn.frame.origin != targetOrigin {
                btn.setFrameOrigin(targetOrigin)
            }
        }
    }
}

private struct WindowTrafficLightsAligner: NSViewRepresentable {
    var headerHeight: CGFloat
    var leadingInset: CGFloat = 18

    func makeNSView(context: Context) -> TrafficLightAlignerView {
        let view = TrafficLightAlignerView(frame: .zero)
        view.headerHeight = headerHeight
        view.leadingInset = leadingInset
        return view
    }

    func updateNSView(_ nsView: TrafficLightAlignerView, context: Context) {
        nsView.leadingInset = leadingInset
        nsView.headerHeight = headerHeight
        if let window = nsView.window {
            nsView.applyLayout(in: window)
        }
    }
}

extension View {
    /// Centers macOS window traffic lights vertically inside a custom full-size header bar.
    func alignWindowTrafficLights(headerHeight: CGFloat, leadingInset: CGFloat = 18) -> some View {
        background(
            WindowTrafficLightsAligner(headerHeight: headerHeight, leadingInset: leadingInset)
                .frame(width: 0, height: 0)
        )
    }
}


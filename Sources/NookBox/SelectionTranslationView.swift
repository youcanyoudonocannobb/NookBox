import AppKit
import NaturalLanguage
import SwiftUI
import Translation

@MainActor
final class SelectionTranslationController: ObservableObject {
    @Published var translatedText = ""
    @Published var errorMessage: String?
    @Published var isLoading = true
    @Published var appleConfiguration: TranslationSession.Configuration?
    @Published var sourceLanguage: String
    @Published var targetLanguage: String

    let text: String
    let provider: TranslationProvider
    private let model: AppModel
    private var started = false
    private var requestGeneration = UUID()
    private var aiTask: Task<Void, Never>?

    init(model: AppModel, text: String) {
        self.model = model
        self.text = text
        provider = model.translationProvider
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let detected = recognizer.dominantLanguage?.rawValue ?? "auto"
        let source = Self.supportedLanguage(containing: detected)
        sourceLanguage = source
        targetLanguage = source.hasPrefix("zh") ? "en" : "zh-Hans"
    }

    func start() {
        guard !started else { return }
        started = true
        beginTranslation()
    }

    func changeLanguages(source: String? = nil, target: String? = nil) {
        var nextSource = source.map(Self.supportedLanguage(containing:)) ?? sourceLanguage
        var nextTarget = target ?? targetLanguage

        if source != nil, nextSource != "auto", Self.sameLanguageFamily(nextSource, nextTarget) {
            nextTarget = nextSource.hasPrefix("zh") ? "en" : "zh-Hans"
        } else if target != nil, nextSource != "auto", Self.sameLanguageFamily(nextSource, nextTarget) {
            nextSource = "auto"
        }

        guard nextSource != sourceLanguage || nextTarget != targetLanguage else { return }
        sourceLanguage = nextSource
        targetLanguage = nextTarget
        beginTranslation()
    }

    func swapLanguages() {
        let normalizedSource: String
        if sourceLanguage == "auto" {
            normalizedSource = targetLanguage.hasPrefix("zh") ? "en" : "zh-Hans"
        } else {
            let resolved = Self.supportedLanguage(containing: sourceLanguage)
            normalizedSource = resolved == "auto" ? (targetLanguage.hasPrefix("zh") ? "en" : "zh-Hans") : resolved
        }
        let nextSource = targetLanguage
        let nextTarget = normalizedSource
        guard nextSource != sourceLanguage || nextTarget != targetLanguage else { return }
        sourceLanguage = nextSource
        targetLanguage = nextTarget
        beginTranslation()
    }

    func canSelect(target: String) -> Bool {
        sourceLanguage == "auto" ||
            target == targetLanguage ||
            !Self.sameLanguageFamily(sourceLanguage, target)
    }

    private func beginTranslation() {
        requestGeneration = UUID()
        aiTask?.cancel()
        aiTask = nil
        translatedText = ""
        errorMessage = nil
        isLoading = true

        switch provider {
        case .apple:
            var previousConfiguration = appleConfiguration
            appleConfiguration = nil
            previousConfiguration?.invalidate()
            let source = sourceLanguage == "auto" ? nil : Locale.Language(identifier: sourceLanguage)
            appleConfiguration = TranslationSession.Configuration(
                source: source,
                target: Locale.Language(identifier: targetLanguage)
            )
        case .google:
            translateWithGoogle()
        case .youdao, .baidu, .tencent:
            translateWithOnlineProvider(provider)
        case .ai:
            translateWithAI()
        }
    }

    func translate(session: TranslationSession) async {
        let generation = requestGeneration
        do {
            let response = try await session.translate(text)
            guard generation == requestGeneration else { return }
            translatedText = response.targetText
            isLoading = false
        } catch is CancellationError {
            return
        } catch {
            guard generation == requestGeneration else { return }
            errorMessage = error.localizedDescription
            isLoading = false
        }
    }

    func cancel() {
        aiTask?.cancel()
        aiTask = nil
        appleConfiguration = nil
    }

    private func translateWithGoogle() {
        let generation = requestGeneration
        let source = sourceLanguage
        let target = targetLanguage
        let service = model.googleTranslationService
        aiTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await service.translate(
                    text: text,
                    source: source,
                    target: target
                )
                guard !Task.isCancelled, generation == requestGeneration else { return }
                translatedText = result
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, generation == requestGeneration else { return }
                errorMessage = error.localizedDescription
            }
            guard generation == requestGeneration else { return }
            isLoading = false
        }
    }

    private func translateWithOnlineProvider(_ targetProvider: TranslationProvider) {
        let generation = requestGeneration
        let source = sourceLanguage
        let target = targetLanguage
        let youdaoCreds = model.youdaoCredentials
        let baiduCreds = model.baiduCredentials
        let tencentCreds = model.tencentCredentials
        let youdaoService = model.youdaoTranslationService
        let baiduService = model.baiduTranslationService
        let tencentService = model.tencentTranslationService
        aiTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result: String
                switch targetProvider {
                case .youdao:
                    result = try await youdaoService.translate(text: text, source: source, target: target, credentials: youdaoCreds)
                case .baidu:
                    result = try await baiduService.translate(text: text, source: source, target: target, credentials: baiduCreds)
                case .tencent:
                    result = try await tencentService.translate(text: text, source: source, target: target, credentials: tencentCreds)
                default:
                    return
                }
                guard !Task.isCancelled, generation == requestGeneration else { return }
                translatedText = result
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, generation == requestGeneration else { return }
                errorMessage = error.localizedDescription
            }
            guard generation == requestGeneration else { return }
            isLoading = false
        }
    }

    private func translateWithAI() {
        let configuration = model.aiConfiguration
        guard configuration.isConfigured else {
            errorMessage = L("请先配置 AI 翻译服务。")
            isLoading = false
            return
        }
        let apiKey = model.aiAPIKey
        guard configuration.allowsEmptyAPIKey ||
                !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = L("请先填写 AI 服务的 API Key。")
            isLoading = false
            return
        }
        let generation = requestGeneration
        let source = sourceLanguage
        let target = targetLanguage
        aiTask = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await AITranslationService().translateWithProtocolFallback(
                    text: text,
                    source: source,
                    target: target,
                    configuration: configuration,
                    apiKey: apiKey
                )
                guard !Task.isCancelled, generation == requestGeneration else { return }
                model.applyDetectedAIAPI(result.api)
                translatedText = result.text
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, generation == requestGeneration else { return }
                errorMessage = error.localizedDescription
            }
            guard generation == requestGeneration else { return }
            isLoading = false
        }
    }

    private static func sameLanguageFamily(_ lhs: String, _ rhs: String) -> Bool {
        lhs.split(separator: "-").first == rhs.split(separator: "-").first
    }

    private static func supportedLanguage(containing identifier: String) -> String {
        if identifier.hasPrefix("zh-Hant") { return "zh-Hant" }
        if identifier.hasPrefix("zh") { return "zh-Hans" }
        return LanguageChoice.targets.first(where: {
            identifier == $0.id || identifier.hasPrefix("\($0.id)-")
        })?.id ?? "auto"
    }
}

struct SelectionTranslationView: View {
    @ObservedObject var model: AppModel
    let text: String
    let onClose: () -> Void
    @StateObject private var controller: SelectionTranslationController
    @StoredState private var copiedFeedback = false

    init(model: AppModel, text: String, onClose: @escaping () -> Void) {
        self.model = model
        self.text = text
        self.onClose = onClose
        _controller = StateObject(wrappedValue: SelectionTranslationController(model: model, text: text))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Longer interface languages drop the title rather than squeeze the
            // language menus out of the header.
            ViewThatFits(in: .horizontal) {
                header(showsTitle: true)
                header(showsTitle: false)
            }

            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(2)

            Group {
                if controller.isLoading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在翻译…")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else if let errorMessage = controller.errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.danger)
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                } else {
                    ScrollView {
                        Text(controller.translatedText)
                            .font(.system(size: 13.5))
                            .foregroundStyle(Palette.ink)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.sage, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Palette.line, lineWidth: 1))

            if !controller.translatedText.isEmpty {
                HStack {
                    Spacer()
                    Button {
                        model.copyText(controller.translatedText)
                        if model.selectionTranslationPinned {
                            copiedFeedback = true
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(1200))
                                copiedFeedback = false
                            }
                        } else {
                            close()
                        }
                    } label: {
                        Label(copiedFeedback ? "已复制" : "复制译文",
                              systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 28)
                            .background(
                                LinearGradient(colors: [Palette.accentTop, Palette.accentDeep],
                                               startPoint: .top, endPoint: .bottom),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .stroke(Color.white.opacity(0.16), lineWidth: 0.75))
                            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
                }
            }
        }
        .padding(13)
        .frame(width: SelectionTranslationLayout.width, height: SelectionTranslationLayout.height)
        .background { PorcelainBarBackground(cornerRadius: 12, shadowRadius: 14, shadowY: 5) }
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .onAppear(perform: controller.start)
        .onDisappear(perform: controller.cancel)
        .onExitCommand(perform: close)
        .translationTask(controller.appleConfiguration) { session in
            await controller.translate(session: session)
        }
    }

    private func header(showsTitle: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "character.bubble.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .frame(width: 28, height: 28)
                .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityLabel(Text("划词翻译"))
                .accessibilityHidden(showsTitle)
            if showsTitle {
                Text("划词翻译")
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.trailing, 4)
            }
            HStack(spacing: 4) {
                languagePicker(
                    "原文语言",
                    selection: controller.sourceLanguage,
                    choices: LanguageChoice.sources
                ) { controller.changeLanguages(source: $0) }

                Button {
                    controller.swapLanguages()
                } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Palette.secondaryInk)
                        .frame(width: 20, height: 20)
                        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Palette.line, lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                .help(L("交换语言"))
                .accessibilityLabel(Text("交换语言"))

                languagePicker(
                    "目标语言",
                    selection: controller.targetLanguage,
                    choices: LanguageChoice.targets,
                    isEnabled: controller.canSelect(target:)
                ) { controller.changeLanguages(target: $0) }
            }
            Spacer(minLength: 6)
            HStack(spacing: 6) {
                PanelPinToggleButton(
                    isPinned: $model.selectionTranslationPinned,
                    height: 24,
                    cornerRadius: 6,
                    showsLabel: false
                )
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 24, height: 24)
                        .background(Palette.ink.opacity(0.045), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 12))
                .accessibilityLabel(Text("关闭划词翻译"))
            }
        }
    }

    /// Native AppKit `NSMenu` popup trigger so selecting languages works on the
    /// very first click inside the non-activating floating panel (even when pinned
    /// while another app is active), avoiding `NSPopUpButton`'s first-mouse drop.
    private func languagePicker(
        _ title: String,
        selection: String,
        choices: [LanguageChoice],
        isEnabled: @escaping (String) -> Bool = { _ in true },
        onSelect: @escaping (String) -> Void
    ) -> some View {
        SelectionLanguageMenuButton(
            accessibilityTitle: title,
            selection: selection,
            choices: choices,
            isEnabled: isEnabled,
            onSelect: onSelect
        )
    }

    private func close() {
        controller.cancel()
        onClose()
    }
}

private struct SelectionLanguageMenuButton: View {
    let accessibilityTitle: String
    let selection: String
    let choices: [LanguageChoice]
    let isEnabled: (String) -> Bool
    let onSelect: (String) -> Void

    @StoredState private var anchorBox = SelectionMenuAnchorBox()

    private var selectedTitle: String {
        choices.first(where: { $0.id == selection })?.displayName ?? selection
    }

    var body: some View {
        Button {
            let menu = NSMenu()
            for language in choices {
                let item = SelectionLanguageMenuItem(
                    title: language.displayName,
                    checked: language.id == selection,
                    enabled: isEnabled(language.id)
                ) {
                    onSelect(language.id)
                }
                menu.addItem(item)
            }
            if let anchor = anchorBox.view, anchor.window != nil {
                let y = anchor.isFlipped ? anchor.bounds.maxY + 4 : -4
                menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: anchor)
            } else {
                menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            }
        } label: {
            HStack(spacing: 4) {
                Text(selectedTitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
            }
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5.5))
        .background(SelectionMenuAnchorProbe { anchorBox.view = $0 })
        .accessibilityLabel(Text(LocalizedStringKey(accessibilityTitle)))
    }
}

private final class SelectionMenuAnchorBox {
    weak var view: NSView?
}

private final class SelectionPassthroughAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct SelectionMenuAnchorProbe: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = SelectionPassthroughAnchorView()
        onResolve(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        onResolve(nsView)
    }
}

@MainActor
private final class SelectionLanguageMenuItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    init(title: String, checked: Bool, enabled: Bool, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(invoke), keyEquivalent: "")
        self.target = self
        self.isEnabled = enabled
        self.state = checked ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    @objc private func invoke() {
        handler()
    }
}

enum SelectionTranslationLayout {
    static let width: CGFloat = 390
    static let height: CGFloat = 252
}

/// Borderless floating panel for selection translation. Like `QuickToolPanel`,
/// drags smoothly via `ManualWindowDrag` anywhere outside native pop-up menus
/// and the selectable translation scroll box, while keeping clicks responsive.
final class SelectionTranslationPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onUserDragged: ((CGRect) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func sendEvent(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard event.type == .leftMouseDown,
              event.clickCount == 1,
              flags.intersection([.command, .control, .option]).isEmpty,
              !shouldPassThroughMouseDown(at: event.locationInWindow) else {
            super.sendEvent(event)
            return
        }

        let startGlobal = ManualWindowDrag.globalLocation(of: event)
        var drag = ManualWindowDrag()
        var didStartDrag = false
        defer {
            if didStartDrag {
                drag.end()
                NSCursor.pop()
            }
        }

        while let next = nextEvent(
            matching: [.leftMouseDragged, .leftMouseUp],
            until: .distantFuture,
            inMode: .eventTracking,
            dequeue: true
        ) {
            switch next.type {
            case .leftMouseDragged:
                let currentGlobal = ManualWindowDrag.globalLocation(of: next)
                let distance = hypot(currentGlobal.x - startGlobal.x, currentGlobal.y - startGlobal.y)
                if !didStartDrag && distance >= 3.5 {
                    didStartDrag = true
                    drag.begin(event, window: self)
                    NSCursor.closedHand.push()
                }
                if didStartDrag {
                    drag.drag(next, window: self, useVisibleFrame: true)
                    onUserDragged?(frame)
                }
            case .leftMouseUp:
                if didStartDrag {
                    onUserDragged?(frame)
                } else {
                    NSApp.postEvent(next, atStart: true)
                    super.sendEvent(event)
                }
                return
            default:
                break
            }
        }
    }

    /// Let native pop-up menus and the selectable translation scroll view
    /// handle their own mouse-down tracking; everything else drags the panel.
    func shouldPassThroughMouseDown(at pointInWindow: NSPoint) -> Bool {
        guard let content = contentView else { return false }
        let pointInContent = content.convert(pointInWindow, from: nil)
        var current: NSView? = content.hitTest(pointInContent)
        while let view = current {
            if view is NSPopUpButton || view is NSScroller || view is NSTextView || view is NSScrollView {
                return true
            }
            if view === content { break }
            current = view.superview
        }
        return false
    }
}

import AppKit
import SwiftUI

struct TextWorkspaceView: View {
    private enum LeftPaneMode: String, CaseIterable, Identifiable {
        case image
        case sourceText

        var id: String { rawValue }
    }

    @ObservedObject var model: AppModel
    @StoredState private var setupHintDismissed = false
    @StoredState private var leftPaneMode: LeftPaneMode = .image
    @StoredState private var imageZoom: CGFloat = 1.0
    private var isRecognition: Bool { model.editorMode == .recognition }
    private var hasSourceImage: Bool { !isRecognition && model.image != nil }
    private var needsAISetup: Bool {
        !isRecognition && !setupHintDismissed && !model.isProviderReady(model.translationProvider)
    }

    private var providerMenu: some View {
        Menu {
            ForEach(TranslationProvider.allCases) { item in
                Button {
                    model.translationProvider = item
                } label: {
                    if model.translationProvider == item {
                        Label(LocalizedStringKey(item.titleKey), systemImage: "checkmark")
                    } else {
                        Label(LocalizedStringKey(item.titleKey), systemImage: item.symbol)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.translationProvider.symbol)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Palette.accent)
                Text(LocalizedStringKey(model.translationProvider.titleKey))
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.isBusy)
        .accessibilityLabel("翻译引擎")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Palette.line).frame(height: 1)
            VStack(alignment: .leading, spacing: 10) {
                VStack(spacing: 0) {
                    if !isRecognition {
                        languageHeaderBar
                        Rectangle().fill(Palette.line).frame(height: 1)
                    }
                    HStack(spacing: 0) {
                        if hasSourceImage && leftPaneMode == .image, let image = model.image {
                            imagePreviewPanel(image)
                        } else {
                            sourcePanel
                        }
                        if !isRecognition {
                            Rectangle().fill(Palette.line).frame(width: 1)
                            resultPanel
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .background(Palette.panel)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Palette.line, lineWidth: 1))
                if model.errorMessage != nil || needsAISetup { feedback }
            }
            .padding(12)
            .frame(maxHeight: .infinity)
            Rectangle().fill(Palette.line).frame(height: 1)
            actionBar
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: isRecognition ? 480 : 660, minHeight: isRecognition ? 330 : 420)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .onChange(of: model.translationProvider) { _, _ in setupHintDismissed = false }
        .onChange(of: model.image.map(ObjectIdentifier.init)) { _, imageID in
            leftPaneMode = imageID != nil ? .image : .sourceText
            imageZoom = 1.0
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(isRecognition ? "文字识别" : (hasSourceImage ? "截图翻译" : "翻译"))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, 86)

            Spacer(minLength: 10)

            if isRecognition {
                Label("本机识别", systemImage: "lock.shield")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted)
                    .lineLimit(1)
            } else {
                providerMenu

                Button {
                    openTranslationSettings()
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 30, height: 30)
                        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7.5))
                .help(L("翻译设置…"))
                .accessibilityLabel("翻译设置…")
            }
        }
        .padding(.trailing, 18)
        .frame(height: 50)
        .background(Palette.barBg)
        .alignWindowTrafficLights(headerHeight: 50, leadingInset: 18)
    }

    private var languageHeaderBar: some View {
        ViewThatFits(in: .horizontal) {
            languageHeaderRow(compact: false)
            languageHeaderRow(compact: true)
        }
        .frame(height: 42)
        .background(Palette.barBg)
    }

    private func languageHeaderRow(compact: Bool) -> some View {
        HStack(spacing: 0) {
            HStack(spacing: compact ? 6 : 8) {
                if hasSourceImage {
                    leftPaneSwitch
                } else {
                    Text("原文")
                        .font(.system(size: 12, weight: .semibold))
                        .fixedSize()
                }
                languageControl(
                    accessibilityTitle: "原文语言",
                    selection: Binding(get: { model.sourceLanguage }, set: { model.languageEdited(source: $0) }),
                    choices: LanguageChoice.sources
                )
                .disabled(model.isBusy)
                if !compact {
                    if hasSourceImage && leftPaneMode == .image, let img = model.image {
                        Text(verbatim: "\(Int(img.size.width)) × \(Int(img.size.height))")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                            .fixedSize()
                    } else {
                        Text("\(model.sourceText.count) \(L("字符"))")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                            .fixedSize()
                    }
                }
                Spacer(minLength: 4)
                if hasSourceImage && leftPaneMode == .image {
                    if !compact {
                        Button {
                            model.importImage()
                        } label: {
                            Label("更换图片", systemImage: "photo")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(TextPanelButtonStyle())
                        .disabled(model.isBusy)
                        .help(L("选择图片"))
                    }
                    if !model.sourceText.isEmpty {
                        copyButton("复制原文", text: model.sourceText)
                    }
                } else {
                    Button {
                        model.mergeSourceLineBreaks()
                    } label: {
                        if compact {
                            Image(systemName: "text.alignleft")
                                .font(.system(size: 11, weight: .medium))
                        } else {
                            Label("合并断行", systemImage: "text.alignleft")
                                .font(.system(size: 11, weight: .medium))
                        }
                    }
                    .buttonStyle(TextPanelButtonStyle())
                    .disabled(model.sourceText.isEmpty || model.isBusy)
                    .help(L("合并断行"))
                    copyButton("复制原文", text: model.sourceText)
                }
            }
            .padding(.leading, compact ? 12 : 16)
            .padding(.trailing, 8)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                model.swapTranslationLanguages()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 28, height: 26)
                    .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6.5))
            .disabled(model.isBusy)
            .help(L("交换语言"))
            .accessibilityLabel("交换语言")

            HStack(spacing: compact ? 6 : 8) {
                Text("译文")
                    .font(.system(size: 12, weight: .semibold))
                    .fixedSize()
                languageControl(
                    accessibilityTitle: "目标语言",
                    selection: Binding(get: { model.targetLanguage }, set: { model.languageEdited(target: $0) }),
                    choices: LanguageChoice.targets
                )
                .disabled(model.isBusy)
                Spacer(minLength: 4)
                copyButton("复制译文", text: model.translatedText)
            }
            .padding(.leading, compact ? 10 : 14)
            .padding(.trailing, compact ? 12 : 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 42)
    }

    private func languageControl(accessibilityTitle: String, selection: Binding<String>,
                                 choices: [LanguageChoice]) -> some View {
        Picker(accessibilityTitle, selection: selection) {
            ForEach(choices) { Text($0.displayName).tag($0.id) }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel(accessibilityTitle)
    }

    private var leftPaneSwitch: some View {
        HStack(spacing: 2) {
            paneSwitchButton("原图", active: leftPaneMode == .image) {
                leftPaneMode = .image
            }
            paneSwitchButton("原文", active: leftPaneMode == .sourceText) {
                leftPaneMode = .sourceText
            }
        }
        .padding(2)
        .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line, lineWidth: 1))
        .fixedSize()
    }

    private func paneSwitchButton(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Palette.accent : Palette.secondaryInk)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background(active ? Palette.segActiveBg : Color.clear,
                            in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                .overlay {
                    if active {
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .stroke(Palette.line, lineWidth: 1)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func imagePreviewPanel(_ image: NSImage) -> some View {
        GeometryReader { proxy in
            let availableW = max(120, proxy.size.width - 28)
            let availableH = max(120, proxy.size.height - 28)
            let baseScale = min(1.0, min(availableW / max(1, image.size.width),
                                         availableH / max(1, image.size.height)))
            let displayW = max(40, image.size.width * baseScale * imageZoom)
            let displayH = max(40, image.size.height * baseScale * imageZoom)

            ZStack(alignment: .bottomTrailing) {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: displayW, height: displayH)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: Color.black.opacity(0.08), radius: 6, y: 2)
                        .padding(14)
                        .frame(minWidth: proxy.size.width, minHeight: proxy.size.height, alignment: .center)
                }
                .background(Palette.inputBg)

                HStack(spacing: 2) {
                    imageZoomButton(symbol: "minus", help: "缩小图片") {
                        imageZoom = max(0.5, (imageZoom / 1.25 * 100).rounded() / 100)
                    }
                    .disabled(imageZoom <= 0.51)

                    Button {
                        imageZoom = 1.0
                    } label: {
                        Text("\(Int((imageZoom * 100).rounded()))%")
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.secondaryInk)
                            .frame(minWidth: 38, minHeight: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("恢复适应窗口"))

                    imageZoomButton(symbol: "plus", help: "放大图片") {
                        imageZoom = min(3.0, (imageZoom * 1.25 * 100).rounded() / 100)
                    }
                    .disabled(imageZoom >= 2.99)
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7.5, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 7.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
                .padding(10)
            }
        }
        .frame(minWidth: 240, maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
    }

    private func imageZoomButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Palette.ink)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L(help))
        .accessibilityLabel(L(help))
    }

    private var sourcePanel: some View {
        VStack(spacing: 0) {
            if isRecognition {
                HStack(spacing: 8) {
                    Text("识别文字").font(.system(size: 12, weight: .semibold))
                    Text("\(model.sourceText.count) \(L("字符"))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                    Spacer()
                    Button {
                        model.mergeSourceLineBreaks()
                    } label: {
                        Label("合并断行", systemImage: "text.alignleft")
                    }
                    .buttonStyle(TextPanelButtonStyle())
                    .disabled(model.sourceText.isEmpty || model.isBusy)
                    copyButton("复制原文", text: model.sourceText)
                }
                .padding(.horizontal, 16)
                .frame(height: 40)
                Rectangle().fill(Palette.divider).frame(height: 1)
            }
            ZStack(alignment: .topLeading) {
                PlaceholderTextEditor(
                    text: Binding(get: { model.sourceText }, set: { model.sourceEdited($0) }),
                    placeholder: L(model.isRecognizing ? "正在设备上识别文字…" :
                                    isRecognition ? "没有识别到文字，可以重试或输入。" : "粘贴或输入原文…"),
                    font: .systemFont(ofSize: 14),
                    lineSpacing: 5,
                    accessibilityLabel: isRecognition ? "识别文字" : "原文"
                )
                    .padding(.horizontal, 12).padding(.vertical, 9)
            }
        }
        .frame(minWidth: 220, maxWidth: .infinity, minHeight: 160, maxHeight: .infinity)
    }

    private var resultPanel: some View {
        VStack(spacing: 0) {
            if model.translatedText.isEmpty {
                VStack(spacing: 10) {
                    if model.isRecognizing || model.translationJob != nil {
                        ProgressView()
                            .controlSize(.regular)
                    } else {
                        Image(systemName: "text.bubble")
                            .font(.system(size: 24, weight: .light)).foregroundStyle(Palette.accent.opacity(0.65))
                    }
                    Text(model.isRecognizing ? "正在识别原图文字…" :
                            (model.translationJob != nil ? "正在翻译…" : "译文将在这里呈现"))
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    Text(model.translatedText)
                        .foregroundStyle(Palette.ink).font(.system(size: 14)).lineSpacing(6)
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 13)
                }
            }
        }
        .frame(minWidth: 240, maxWidth: .infinity, minHeight: 180, maxHeight: .infinity)
        .background(Palette.sage)
    }

    private func copyButton(_ title: String, text: String) -> some View {
        Button { model.copyText(text) } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(TextPanelButtonStyle()).disabled(text.isEmpty)
            .help(title).accessibilityLabel(title)
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            statusBar.layoutPriority(-1)
            Spacer(minLength: 8)
            if (isRecognition || hasSourceImage) && model.image != nil {
                Button("重新识别") {
                    model.recognize(thenTranslate: !isRecognition)
                }
                .buttonStyle(QuietButton()).disabled(model.isBusy)
            }
            if !isRecognition {
                Button {
                    model.copyText(model.translatedText, closeAfterCopy: true)
                } label: {
                    Label("复制译文", systemImage: "doc.on.doc")
                }
                .buttonStyle(QuietButton())
                .disabled(model.translatedText.isEmpty)
            }
            Button { model.requestTranslation() } label: {
                HStack(spacing: 10) {
                    Text(isRecognition ? "翻译文字" : model.translatedText.isEmpty ? "翻译" : "重新翻译")
                    Text("⌘↩").font(.system(size: 10)).opacity(0.75)
                }
            }
            .buttonStyle(AccentButton()).disabled(!model.canTranslate)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(Palette.barBg)
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            if model.isBusy { ProgressView().controlSize(.small) }
            if model.isBusy {
                Text(model.activity ?? "处理中…")
                    .font(.system(size: 11)).foregroundStyle(Palette.muted).lineLimit(2)
            }
            if model.isRecognizing {
                Button("停止识别") { model.cancelRecognition() }.buttonStyle(TextPanelButtonStyle())
            }
            if model.translationJob != nil {
                Button("停止翻译") { model.cancelTranslation() }.buttonStyle(TextPanelButtonStyle())
            }
        }
    }

    private var feedback: some View {
        HStack(spacing: 10) {
            Image(systemName: needsAISetup ? "key" : "exclamationmark.circle")
                .foregroundStyle(needsAISetup ? Palette.accent : Palette.danger)
            Text(needsAISetup
                 ? String(format: L("配置%@后即可翻译，也可以切换到谷歌翻译。"), model.translationProvider.title)
                 : model.errorMessage ?? "")
                .font(.system(size: 11)).foregroundStyle(Palette.ink)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            Spacer(minLength: 0)
            if needsAISetup {
                Button("去配置") { openTranslationSettings() }.buttonStyle(TextPanelButtonStyle())
            }
            Button {
                model.errorMessage = nil
                setupHintDismissed = true
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Palette.muted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
            .help("关闭提示")
            .accessibilityLabel("关闭提示")
        }
        .padding(12).background(Palette.accentSoft.opacity(0.65), in: RoundedRectangle(cornerRadius: 10))
    }

    private func openTranslationSettings() {
        UserDefaults.standard.set("translation", forKey: "settings.selectedPage")
        model.showWorkspace?()
    }
}

private struct TextPanelButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 11, weight: .medium)).foregroundStyle(Palette.ink)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(configuration.isPressed ? Palette.line : hovered ? Palette.controlHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(RoundedRectangle(cornerRadius: 6))
            .opacity(isEnabled ? 1 : 0.4).onHover { hovered = $0 }
    }
}

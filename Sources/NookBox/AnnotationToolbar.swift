import AppKit
import SwiftUI
import Translation

struct AnnotationToolbar: View {
    /// Transparent room kept above the bar for the hover label.
    static let hoverSpace: CGFloat = 30
    static let minimumWidth: CGFloat = 820

    @ObservedObject var model: AppModel
    var showsSelectionTools = true
    /// The on-screen selection bar hides the small drop-down arrows; its
    /// buttons still open their options, the arrows only added noise there.
    var showsChevrons = true
    var showsCompletion = true
    var onDragToolbar: ((CGPoint, NSEvent.Phase) -> Void)? = nil
    @StoredState private var showsRecordingOptions = false
    @StoredState private var showsScrollOptions = false
    @StoredState private var showsTranslateOptions = false
    @StoredState private var showsMoreTools = false
    @StoredState private var styleTool: MarkTool?
    @StoredState private var hoveredTitle: String?
    @StoredState private var hoveredShortcut: String?
    @StoredState private var hoverFrames: [String: CGRect] = [:]
    @StoredState private var feedbackWidth: CGFloat = 0
    @StoredState private var hoverChipWidth: CGFloat = 0
    /// Several toolbars can be alive at once (editor window and on-screen
    /// editor); only the one that started 原图翻译 runs its Apple session.
    @StoredState private var translationHostID = UUID()
    @StoredState private var imageTranslationConfiguration: TranslationSession.Configuration?
    private static let primaryMarkTools = MarkTool.toolbarOrder
    private static let markColors = [
        "F45C93", "F05A52", "F29A38", "F1CF45",
        "58B75B", "0C6EF3", "111111", "FFFFFF"
    ]

    var body: some View {
        HStack(spacing: 2) {
            if let onDragToolbar {
                ToolbarDragGrip(onDrag: onDragToolbar)
                    .padding(.leading, 2)
                    .padding(.trailing, 1)
            }
            if showsSelectionTools {
                action("移动选区", symbol: "cursorarrow", selected: model.tool == .pointer,
                       shortcut: "V / \(L("空格拖动"))") {
                    model.finishPendingToolbarEdits()
                    model.tool = .pointer
                    styleTool = nil
                    model.resetViewport()
                }
            }
            ForEach(Self.primaryMarkTools, id: \.self) { tool in
                markToolButton(tool)
            }
            moreToolsButton

            clusterDivider

            action("撤销", symbol: "arrow.uturn.backward", shortcut: "⌘Z") { model.undo() }
                .disabled(!model.canUndo)
            action("重做", symbol: "arrow.uturn.forward", shortcut: "⇧⌘Z") { model.redo() }
                .disabled(!model.canRedo)

            clusterDivider

            action(model.isRecognizing ? "取消文字识别" : "文字识别",
                   symbol: model.isRecognizing ? "stop.circle" : "text.viewfinder",
                   shortcut: model.isRecognizing ? nil : "O") {
                if model.isRecognizing { model.cancelRecognition() }
                else { model.recognizeInWindow() }
            }
            .disabled(model.isBusy && !model.isRecognizing)

            action("识别二维码", symbol: "qrcode.viewfinder") {
                model.recognizeQRCodes()
            }
            .disabled(model.isBusy)

            translateButton

            action("长截图", symbol: "rectangle.expand.vertical", showsChevron: true, shortcut: "S") {
                showsScrollOptions.toggle()
            }
            .disabled(model.isBusy && !model.isRecognizing)
            .popover(isPresented: $showsScrollOptions, arrowEdge: .top) {
                CaptureOptionsPanel(model: model, title: "长截图") {
                    CaptureOptionButton("自动滚动并拼接", detail: "自动向下滚动并连接画面", symbol: "arrow.down") {
                        showsScrollOptions = false
                        model.captureScrolling(.automatic)
                    }
                    CaptureOptionButton("跟随鼠标手动滚动", detail: "按自己的节奏滚动页面（支持长按 S）", symbol: "hand.point.up") {
                        showsScrollOptions = false
                        model.captureScrolling(.manual)
                    }
                }
            }

            action("录制", symbol: "video", showsChevron: true) {
                showsRecordingOptions.toggle()
            }
            .disabled(model.isBusy && !model.isRecognizing)
            .popover(isPresented: $showsRecordingOptions, arrowEdge: .top) {
                CaptureOptionsPanel(model: model, title: "录制") {
                    CaptureOptionButton("MP4 视频", detail: "30 帧/秒", symbol: "film") {
                        showsRecordingOptions = false
                        model.record(.video)
                    }
                    CaptureOptionButton("GIF 动图", detail: "10 帧/秒", symbol: "photo.on.rectangle.angled") {
                        showsRecordingOptions = false
                        model.record(.gif)
                    }
                }
            }

            clusterDivider

            action("打开剪贴板", symbol: "doc.on.clipboard") { model.showClipboard?() }
            action("钉住到桌面", symbol: "pin", shortcut: "T") {
                model.requestPin()
            }
            .disabled(model.isBusy)

            if showsCompletion, model.draftImage != nil {
                clusterDivider
                cancelButton("取消截图", shortcut: "Esc") {
                    model.discardDraft()
                }
                copyConfirmButton {
                    model.confirmDraft()
                }
            } else if showsCompletion {
                clusterDivider
                cancelButton("关闭截图", shortcut: "Esc") {
                    model.closeEditor()
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background { PorcelainBarBackground(cornerRadius: 10, shadowRadius: 12, shadowY: 4) }
        .overlay(alignment: .topLeading) { hoverChip }
        .coordinateSpace(name: "annotationToolbar")
        .fixedSize(horizontal: true, vertical: true)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .animation(.easeOut(duration: 0.12), value: hoveredTitle)
        .animation(.easeOut(duration: 0.12), value: model.imageTranslationFeedback)
        .animation(.easeOut(duration: 0.12), value: model.qrCodeFeedback)
        .onChange(of: model.tool) { _, tool in
            if Self.primaryMarkTools.contains(tool), tool != .picker, !model.isBusy {
                styleTool = tool
            } else if tool == .pointer || tool == .picker || model.isBusy {
                styleTool = nil
            }
        }
        .onChange(of: model.imageTranslationBatch?.id, initial: true) { _, _ in configureImageTranslation() }
        .translationTask(imageTranslationConfiguration) { session in
            guard let batch = model.imageTranslationBatch, batch.hostID == translationHostID else { return }
            do {
                let translations = try await AppleImageTranslation.translate(batch.items, with: session) { index, text in
                    await MainActor.run {
                        model.receiveImageTranslationSegment(batch.id, index: index, translation: text)
                    }
                }
                model.completeImageTranslationBatch(batch.id, translations: translations)
            } catch {
                model.failImageTranslationBatch(batch.id, error: error)
            }
        }
    }

    private func configureImageTranslation() {
        guard let batch = model.imageTranslationBatch, batch.hostID == translationHostID else {
            if imageTranslationConfiguration != nil { imageTranslationConfiguration = nil }
            return
        }
        let source = Locale.Language(identifier: batch.source)
        let target = Locale.Language(identifier: batch.target)
        if var configuration = imageTranslationConfiguration,
           configuration.source == source, configuration.target == target {
            configuration.invalidate()
            imageTranslationConfiguration = configuration
        } else {
            imageTranslationConfiguration = TranslationSession.Configuration(source: source, target: target)
        }
    }

    private func markToolButton(_ tool: MarkTool) -> some View {
        let hasPopover = tool != .picker
        let shortcut = Self.primaryMarkTools.firstIndex(of: tool).map { "\($0 + 1)" }
        return action(tool.title, symbol: tool.symbol, selected: model.tool == tool,
                      showsChevron: hasPopover, shortcut: shortcut) {
            chooseMarkTool(tool)
        }
        .disabled(model.isBusy)
        .popover(isPresented: stylePopoverBinding(for: tool), arrowEdge: .bottom) {
            toolStylePanel(tool)
        }
    }

    /// 翻译 offers 原图翻译 (the translation painted over the image) and the
    /// side-by-side text translation window.
    private var translateButton: some View {
        let translatingImage = model.isTranslatingImage
        let translatingText = model.translationJob != nil
        let showsTranslation = model.imageTranslation?.showsTranslation == true
        return toolbarButton(translatingImage || translatingText ? "取消翻译" : "翻译") {
            if translatingImage { model.cancelImageTranslation() }
            else if translatingText { model.cancelTranslation() }
            else { showsTranslateOptions.toggle() }
        } label: {
            if translatingImage {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 28, height: 28)
                    .contentShape(RoundedRectangle(cornerRadius: 6))
            } else {
                icon(translatingText ? "stop.circle" : "translate",
                     selected: showsTranslation,
                     showsChevron: !translatingText)
            }
        }
        .disabled(model.isBusy && !translatingImage && !translatingText)
        .popover(isPresented: $showsTranslateOptions, arrowEdge: .top) { translateOptions }
    }

    private var translateOptions: some View {
        CaptureOptionsPanel(model: model, title: "翻译") {
            if let result = model.imageTranslation {
                CaptureOptionButton(result.showsTranslation ? "显示原图" : "显示译文",
                                    detail: result.showsTranslation ? "查看翻译前的画面（按住空格可预览）" : "译文覆盖在原文位置",
                                    symbol: result.showsTranslation ? "photo" : "translate") {
                    showsTranslateOptions = false
                    model.setImageTranslationVisible(!result.showsTranslation)
                }
            } else {
                CaptureOptionButton("原图翻译", detail: "译文覆盖在原文位置", symbol: "translate") {
                    showsTranslateOptions = false
                    model.translateImageInPlace(hostID: translationHostID)
                }
            }
            CaptureOptionButton("文字翻译", detail: "左侧展示原图，右侧对照译文", symbol: "text.bubble") {
                showsTranslateOptions = false
                model.translateImage()
            }
        }
    }

    private func chooseMarkTool(_ tool: MarkTool) {
        model.finishPendingToolbarEdits()
        if tool == .picker {
            model.tool = .picker
            styleTool = nil
            return
        }
        if model.tool == tool {
            styleTool = styleTool == tool ? nil : tool
        } else {
            model.tool = tool
            styleTool = tool
        }
    }

    private func stylePopoverBinding(for tool: MarkTool) -> Binding<Bool> {
        Binding(
            get: { styleTool == tool && model.tool == tool && !model.isBusy },
            set: { show in
                if show {
                    styleTool = tool
                } else if styleTool == tool {
                    styleTool = nil
                }
            }
        )
    }

    private func toolStylePanel(_ tool: MarkTool) -> some View {
        HStack(spacing: 7) {
            if supportsColor(tool) {
                ForEach(Self.markColors, id: \.self) { hex in
                    colorSwatch(hex)
                }
                if !Self.markColors.contains(model.markColor.uppercased()) {
                    colorSwatch(model.markColor)
                }
            }
            if supportsShapeFill(tool) {
                if supportsColor(tool) { colorDivider }
                fillStyleToggle
            }
            if supportsStroke(tool) {
                if supportsColor(tool) || supportsShapeFill(tool) { colorDivider }
                lineWeightToggle
            }
            if tool == .number {
                colorDivider
                numberValueToggle
                numberSizeToggle
            }
            if tool == .arrow {
                colorDivider
                arrowHeadToggle
            }
            if tool == .text {
                colorDivider
                textControls
            }
            if tool == .mosaic {
                maskControls
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
    }

    private func colorSwatch(_ hex: String) -> some View {
        let normalized = hex.uppercased()
        let selected = model.markColor.uppercased() == normalized
        return Button {
            model.markColor = normalized
        } label: {
            Circle()
                .fill(Color(hex: normalized))
                .frame(width: 18, height: 18)
                .overlay(Circle().stroke(Palette.borderStrong, lineWidth: 0.8))
                .padding(3)
                .overlay(Circle().stroke(selected ? Palette.accent : .clear, lineWidth: 2))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(selected ? "当前标注颜色" : "使用此标注颜色")
        .accessibilityLabel(L(selected ? "当前标注颜色" : "标注颜色") + " \(normalized)")
    }

    private func supportsColor(_ tool: MarkTool) -> Bool { tool.usesColor }

    private func supportsShapeFill(_ tool: MarkTool) -> Bool {
        tool == .rectangle || tool == .ellipse
    }

    private func supportsStroke(_ tool: MarkTool) -> Bool { tool.usesStroke }

    private var fillStyleToggle: some View {
        HStack(spacing: 2) {
            compactChoice("空心", selected: !model.fillShapes) {
                model.fillShapes = false
            }
            compactChoice("实心", selected: model.fillShapes) {
                model.fillShapes = true
            }
        }
        .padding(2)
        .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line, lineWidth: 1))
    }

    private var lineWeightToggle: some View {
        pointSizeControl(
            points: $model.markLineWidthPoints,
            range: AnnotationSizeMetrics.lineWidthRange,
            label: "线条粗细",
            decreaseHelp: "减小线条粗细",
            increaseHelp: "增大线条粗细"
        )
    }

    private var numberValueToggle: some View {
        NumberValueControl(
            value: $model.nextNumberValue,
            range: AnnotationSizeMetrics.numberValueRange,
            label: "序号",
            decreaseHelp: "减小序号",
            increaseHelp: "增大序号",
            registerPendingCommit: { [model] field, commit in
                model.setPendingToolbarEdit(commit, for: field)
            }
        )
    }

    private var numberSizeToggle: some View {
        pointSizeControl(
            points: $model.numberSizePoints,
            range: AnnotationSizeMetrics.numberSizeRange,
            label: "序号大小",
            decreaseHelp: "减小序号大小",
            increaseHelp: "增大序号大小"
        )
    }

    private func pointSizeControl(points: Binding<Double>, range: ClosedRange<Double>,
                                  label: String, decreaseHelp: String,
                                  increaseHelp: String) -> some View {
        PointSizeControl(
            points: points,
            range: range,
            label: label,
            decreaseHelp: decreaseHelp,
            increaseHelp: increaseHelp,
            registerPendingCommit: { [model] field, commit in
                model.setPendingToolbarEdit(commit, for: field)
            }
        )
    }

    private var arrowHeadToggle: some View {
        HStack(spacing: 2) {
            compactChoice("单头", selected: !model.arrowDoubleHeaded) {
                model.arrowDoubleHeaded = false
            }
            compactChoice("双头", selected: model.arrowDoubleHeaded) {
                model.arrowDoubleHeaded = true
            }
        }
        .padding(2)
        .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line, lineWidth: 1))
    }

    private var textControls: some View {
        HStack(spacing: 5) {
            pointSizeControl(
                points: $model.textFontSize,
                range: AnnotationSizeMetrics.textSizeRange,
                label: "字号",
                decreaseHelp: "减小字号",
                increaseHelp: "增大字号"
            )

            HStack(spacing: 2) {
                ForEach(TextPresentation.allCases, id: \.self) { style in
                    compactChoice(style.title, selected: model.textPresentation == style) {
                        model.textPresentation = style
                    }
                }
            }
            .padding(2)
            .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line, lineWidth: 1))
        }
    }

    private var maskControls: some View {
        HStack(spacing: 5) {
            pointSizeControl(
                points: $model.maskSizePoints,
                range: AnnotationSizeMetrics.maskSizeRange,
                label: "马赛克颗粒",
                decreaseHelp: "减小马赛克颗粒",
                increaseHelp: "增大马赛克颗粒"
            )

            HStack(spacing: 2) {
                ForEach(MaskStyle.allCases, id: \.self) { style in
                    compactChoice(style.title, selected: model.maskStyle == style) {
                        model.maskStyle = style
                    }
                }
            }
            .padding(2)
            .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line, lineWidth: 1))
        }
    }

    private func compactChoice(_ title: String, selected: Bool,
                               perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Text(L(title))
                .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Palette.ink : Palette.secondaryInk)
                .frame(height: 24)
                .padding(.horizontal, 7)
                .background(selected ? Palette.segActiveBg : .clear,
                            in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .stroke(Palette.line, lineWidth: 1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L(title))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var colorDivider: some View {
        Rectangle()
            .fill(Palette.divider)
            .frame(width: 1, height: 18)
            .padding(.horizontal, 2)
    }

    private var moreToolsButton: some View {
        action("更多功能", symbol: "ellipsis", selected: showsMoreTools || moreToolsActive) {
            showsMoreTools.toggle()
        }
        .popover(isPresented: $showsMoreTools, arrowEdge: .top) {
            moreToolsPanel
        }
    }

    @ViewBuilder private var hoverChip: some View {
        if let message = model.imageTranslationFeedback,
           let frame = hoverFrames["翻译"] ?? hoverFrames["取消翻译"] {
            GeometryReader { proxy in
                chip(message)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { feedbackWidth = $0 }
                    .position(x: min(max(feedbackWidth / 2 + 4, frame.midX), proxy.size.width - feedbackWidth / 2 - 4),
                              y: frame.minY - 18)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
            }
        } else if let message = model.qrCodeFeedback,
                  let frame = hoverFrames["识别二维码"] {
            GeometryReader { proxy in
                chip(message)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { feedbackWidth = $0 }
                    .position(x: min(max(feedbackWidth / 2 + 4, frame.midX), proxy.size.width - feedbackWidth / 2 - 4),
                              y: frame.minY - 18)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
            }
        } else if let hoveredTitle, let frame = hoverFrames[hoveredTitle] {
            GeometryReader { proxy in
                chip(L(hoveredTitle), shortcut: hoveredShortcut)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { hoverChipWidth = $0 }
                    .position(x: min(max(hoverChipWidth / 2 + 4, frame.midX),
                                     max(hoverChipWidth / 2 + 4, proxy.size.width - hoverChipWidth / 2 - 4)),
                              y: frame.minY - 18)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .bottom)))
            }
        }
    }

    private func chip(_ text: String, shortcut: String? = nil) -> some View {
        // High-contrast dark pill guarantees crisp legibility over both pure
        // black and pure white captured regions in Light and Dark mode.
        HStack(spacing: 5) {
            Text(text)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Color.white)
            if let shortcut, !shortcut.isEmpty {
                Text(shortcut)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .padding(.horizontal, 4.5)
                    .padding(.vertical, 1.5)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.white.opacity(0.16))
                    )
            }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color(nsColor: NSColor(srgbRed: 0.09, green: 0.10, blue: 0.13, alpha: 0.92)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.28), radius: 6, y: 2)
    }

    private var clusterDivider: some View {
        Rectangle()
            .fill(Palette.divider)
            .frame(width: 1, height: 18)
            .padding(.horizontal, 3)
    }

    private var moreToolsActive: Bool {
        model.tool == .highlighter
    }

    private var moreToolsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("更多功能")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.ink)

            moreToolRow(.highlighter)

            Rectangle().fill(Palette.divider).frame(height: 1)

            HStack(spacing: 7) {
                Label("缩放", systemImage: "magnifyingglass")
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 0)
                Button { model.resetViewport() } label: {
                    Text("\(Int((model.zoomFactor * 100).rounded()))%")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.secondaryInk)
                        .frame(minWidth: 42, minHeight: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                .help("恢复适应窗口")
                zoomControl("minus", help: "缩小图片") {
                    model.zoomFactor = max(0.25, model.zoomFactor / 1.25)
                }
                .disabled(model.zoomFactor <= 0.25)
                zoomControl("plus", help: "放大图片") {
                    model.zoomFactor = min(8, model.zoomFactor * 1.25)
                }
                .disabled(model.zoomFactor >= 8)
            }
            .foregroundStyle(Palette.ink)
        }
        .padding(13)
        .frame(width: 280)
        .background(Palette.panel)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
    }

    private func moreToolRow(_ tool: MarkTool) -> some View {
        let active = model.tool == tool
        return Button {
            model.tool = tool
            showsMoreTools = false
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tool.symbol)
                    .foregroundStyle(active ? Palette.accent : Palette.secondaryInk)
                    .frame(width: 20)
                Text(tool.title)
                Spacer(minLength: 0)
                if active {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Palette.accent)
                }
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 10)
            .frame(height: 36)
            .background(active ? Palette.accentSoft : Palette.controlBg,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(active ? Palette.accent.opacity(0.35) : Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.isBusy)
    }

    private func zoomControl(_ symbol: String, help: String,
                             perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .bold))
                .frame(width: 26, height: 26)
                .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Palette.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L(help))
        .accessibilityLabel(L(help))
    }

    private func icon(_ symbol: String, selected: Bool = false, showsChevron: Bool = false) -> some View {
        let chevron = showsChevron && showsChevrons
        return HStack(spacing: 1.5) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: selected ? .semibold : .medium))
            if chevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 6.5, weight: .bold))
                    .foregroundStyle(selected ? Palette.accent : Palette.muted)
            }
        }
        .foregroundStyle(selected ? Palette.accent : Palette.ink)
        .padding(.horizontal, chevron ? 5.5 : 0)
        .frame(minWidth: 28, minHeight: 28)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                    .fill(Palette.accentSoft)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .stroke(Palette.accent.opacity(0.34), lineWidth: 1)
                    )
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
    }

    private func action(_ title: String, text: String, selected: Bool = false,
                        showsChevron: Bool = false, perform: @escaping () -> Void) -> some View {
        let chevron = showsChevron && showsChevrons
        return toolbarButton(title, perform: perform) {
            HStack(spacing: 1.5) {
                Text(text)
                    .font(.system(size: 14.5, weight: .semibold, design: .rounded))
                if chevron {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(selected ? Palette.accent : Palette.muted)
                }
            }
            .foregroundStyle(selected ? Palette.accent : Palette.ink)
            .padding(.horizontal, chevron ? 5.5 : 0)
            .frame(minWidth: 28, minHeight: 28)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(Palette.accentSoft)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .stroke(Palette.accent.opacity(0.34), lineWidth: 1)
                        )
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
    }

    private func action(_ title: String, symbol: String, selected: Bool = false,
                        showsChevron: Bool = false, shortcut: String? = nil,
                        perform: @escaping () -> Void) -> some View {
        toolbarButton(title, shortcut: shortcut, perform: perform) {
            icon(symbol, selected: selected, showsChevron: showsChevron)
        }
    }

    private func toolbarButton<Label: View>(_ title: String, shortcut: String? = nil,
                                            perform: @escaping () -> Void,
                                            @ViewBuilder label: () -> Label) -> some View {
        let helpText = shortcut.map { "\(L(title)) (\($0))" } ?? L(title)
        return Button(action: perform, label: label)
            .buttonStyle(ToolbarActionStyle())
            .help(helpText)
            .accessibilityLabel(L(title))
            .onHover { hovering in
                if hovering {
                    hoveredTitle = title
                    hoveredShortcut = shortcut
                } else if hoveredTitle == title {
                    hoveredTitle = nil
                    hoveredShortcut = nil
                }
            }
            .onGeometryChange(for: TitledFrame.self) {
                TitledFrame(title: title, frame: $0.frame(in: .named("annotationToolbar")))
            } action: { hoverFrames[$0.title] = $0.frame }
            .onChange(of: title) { old, new in
                if hoveredTitle == old {
                    hoveredTitle = new
                    hoveredShortcut = shortcut
                }
            }
    }

    private func cancelButton(_ title: String, shortcut: String? = nil,
                              perform: @escaping () -> Void) -> some View {
        toolbarButton(title, shortcut: shortcut, perform: perform) {
            Image(systemName: "xmark")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
    }

    private func copyConfirmButton(perform: @escaping () -> Void) -> some View {
        toolbarButton("复制到剪贴板", shortcut: "↵", perform: perform) {
            Image(systemName: "checkmark")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
        }
    }
}

/// 2x3 six-dot drag grip matching MSnip's floating toolbar handle.
private struct ToolbarDragGrip: View {
    let onDrag: (CGPoint, NSEvent.Phase) -> Void

    var body: some View {
        VStack(spacing: 3) {
            ForEach(0..<3, id: \.self) { _ in
                HStack(spacing: 3) {
                    Circle().fill(Palette.muted.opacity(0.65)).frame(width: 2.5, height: 2.5)
                    Circle().fill(Palette.muted.opacity(0.65)).frame(width: 2.5, height: 2.5)
                }
            }
        }
        .frame(width: 14, height: 28)
        .overlay { ToolbarDragCaptureView(onDrag: onDrag) }
        .accessibilityHidden(true)
    }
}

private struct ToolbarDragCaptureView: NSViewRepresentable {
    let onDrag: (CGPoint, NSEvent.Phase) -> Void

    func makeNSView(context: Context) -> ToolbarDragNSView {
        let view = ToolbarDragNSView()
        view.onDrag = onDrag
        return view
    }

    func updateNSView(_ nsView: ToolbarDragNSView, context: Context) {
        nsView.onDrag = onDrag
    }
}

final class ToolbarDragNSView: NSView {
    var onDrag: ((CGPoint, NSEvent.Phase) -> Void)?
    private var cursorTrackingArea: NSTrackingArea?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTrackingArea { removeTrackingArea(cursorTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        NSCursor.openHand.set()
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.openHand.set()
    }

    override func mouseDown(with event: NSEvent) {
        NSCursor.closedHand.set()
        onDrag?(event.locationInWindow, .began)
    }

    override func mouseDragged(with event: NSEvent) {
        onDrag?(event.locationInWindow, .changed)
    }

    override func mouseUp(with event: NSEvent) {
        onDrag?(event.locationInWindow, .ended)
        let local = convert(event.locationInWindow, from: nil)
        (bounds.contains(local) ? NSCursor.openHand : NSCursor.arrow).set()
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .openHand)
    }
}

private struct TitledFrame: Equatable {
    let title: String
    let frame: CGRect
}

private struct PointSizeControl: View {
    @Binding var points: Double
    let range: ClosedRange<Double>
    let label: String
    let decreaseHelp: String
    let increaseHelp: String
    /// Tells the model how to commit the value being typed (nil once it is
    /// committed or cancelled), so a click on the canvas can apply it to the
    /// selected mark before that click changes the selection.
    var registerPendingCommit: (UUID, (() -> Void)?) -> Void = { _, _ in }

    @StoredState private var fieldID = UUID()
    @StoredState private var draft = ""
    @StoredState private var hovering = false
    /// The value is plain text until clicked. A text field shown up front
    /// became the popover's first responder as soon as the popover opened,
    /// so Delete, the arrow keys and tool shortcuts edited the field instead
    /// of the selected mark.
    @StoredState private var isEditingValue = false
    @FocusState private var editing: Bool

    private var canDecrease: Bool { isEditingValue || points > range.lowerBound }
    private var canIncrease: Bool { isEditingValue || points < range.upperBound }

    var body: some View {
        HStack(spacing: 1) {
            stepperButton(
                symbol: "minus",
                help: decreaseHelp,
                enabled: canDecrease,
                delta: -AnnotationSizeMetrics.stepPoints
            )

            HStack(spacing: 2) {
                if isEditingValue {
                    TextField("", text: $draft)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.trailing)
                        .textFieldStyle(.plain)
                        .tint(Palette.accent)
                        .frame(width: 23, height: 24)
                        .focused($editing)
                        .onAppear { DispatchQueue.main.async { editing = true } }
                        .onSubmit { endEditing(commitDraft: true) }
                        .onExitCommand { endEditing(commitDraft: false) }
                        .onChange(of: editing) { _, focused in
                            if !focused { endEditing(commitDraft: true) }
                        }
                        // Closing the popover (for example by clicking the
                        // canvas) keeps what was typed. A value that was
                        // already committed or cancelled is not applied again.
                        .onDisappear { endEditing(commitDraft: true) }
                        .accessibilityLabel(L(label))
                } else {
                    Text(formatted(points))
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.ink)
                        .monospacedDigit()
                        .frame(width: 23, height: 24, alignment: .trailing)
                        .accessibilityLabel(L(label))
                        .accessibilityValue("\(formatted(points)) pt")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { beginEditing() }
                }

                Text("pt")
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)

                Image(systemName: "pencil")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(isEditingValue ? Palette.accent : Palette.muted)
                    .frame(width: 8)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 4)
            .frame(width: 58, height: 24)
            .background(isEditingValue ? Palette.accentSoft : (hovering ? Palette.controlHover : Palette.inputBg),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(isEditingValue ? Palette.accent : (hovering ? Palette.borderStrong : Palette.line),
                            lineWidth: isEditingValue ? 1.2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .gesture(TapGesture().onEnded { beginEditing() },
                     including: isEditingValue ? .subviews : .all)
            .onHover { hovering = $0 }
            .help(L(label) + " · \(formatted(range.lowerBound))–\(formatted(range.upperBound)) pt")

            stepperButton(
                symbol: "plus",
                help: increaseHelp,
                enabled: canIncrease,
                delta: AnnotationSizeMetrics.stepPoints
            )
        }
        .padding(2)
        .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line, lineWidth: 1))
    }

    private func stepperButton(symbol: String, help: String,
                               enabled: Bool, delta: Double) -> some View {
        Button {
            if isEditingValue { endEditing(commitDraft: true) }
            points = min(range.upperBound, max(range.lowerBound, points + delta))
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Palette.ink.opacity(enabled ? 0.9 : 0.3))
                .frame(width: 24, height: 24)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(L(help))
        .accessibilityLabel(L(help))
    }

    private func beginEditing() {
        guard !isEditingValue else { return }
        draft = formatted(points)
        isEditingValue = true
        registerPendingCommit(fieldID) { endEditing(commitDraft: true) }
    }

    private func endEditing(commitDraft: Bool) {
        guard isEditingValue else { return }
        registerPendingCommit(fieldID, nil)
        if commitDraft { commit() } else { draft = formatted(points) }
        isEditingValue = false
        editing = false
    }

    private func commit() {
        guard let value = AnnotationSizeMetrics.clampedPoints(from: draft, within: range) else {
            draft = formatted(points)
            return
        }
        if points != value { points = value }
        draft = formatted(points)
    }

    private func formatted(_ value: Double) -> String {
        "\(Int(value.rounded()))"
    }
}

/// Inline editable integer stepper (`#1`) for sequence number marks: edits
/// the selected badge immediately or sets the starting number for the next stamp.
private struct NumberValueControl: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let label: String
    let decreaseHelp: String
    let increaseHelp: String
    let registerPendingCommit: (UUID, (() -> Void)?) -> Void

    @StoredState private var fieldID = UUID()
    @StoredState private var isEditingValue = false
    @StoredState private var draft = ""
    @StoredState private var hovering = false
    @FocusState private var editing: Bool

    private var canDecrease: Bool { value > range.lowerBound }
    private var canIncrease: Bool { value < range.upperBound }

    var body: some View {
        HStack(spacing: 2) {
            stepperButton(symbol: "minus", help: decreaseHelp, enabled: canDecrease, delta: -1)

            HStack(spacing: 2) {
                Text("#")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(Palette.muted)
                    .accessibilityHidden(true)

                if isEditingValue {
                    TextField("", text: $draft)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.center)
                        .textFieldStyle(.plain)
                        .tint(Palette.accent)
                        .frame(width: 30, height: 24)
                        .focused($editing)
                        .onAppear { DispatchQueue.main.async { editing = true } }
                        .onSubmit { endEditing(commitDraft: true) }
                        .onExitCommand { endEditing(commitDraft: false) }
                        .onChange(of: editing) { _, focused in
                            if !focused { endEditing(commitDraft: true) }
                        }
                        .onDisappear { endEditing(commitDraft: true) }
                        .accessibilityLabel(L(label))
                } else {
                    Text("\(value)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(Palette.ink)
                        .monospacedDigit()
                        .frame(width: 30, height: 24, alignment: .center)
                        .accessibilityLabel(L(label))
                        .accessibilityValue("\(value)")
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { beginEditing() }
                }

                Image(systemName: "pencil")
                    .font(.system(size: 7.5, weight: .semibold))
                    .foregroundStyle(isEditingValue ? Palette.accent : Palette.muted)
                    .frame(width: 8)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 4)
            .frame(width: 62, height: 24)
            .background(isEditingValue ? Palette.accentSoft : (hovering ? Palette.controlHover : Palette.inputBg),
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(isEditingValue ? Palette.accent : (hovering ? Palette.borderStrong : Palette.line),
                            lineWidth: isEditingValue ? 1.2 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .gesture(TapGesture().onEnded { beginEditing() },
                     including: isEditingValue ? .subviews : .all)
            .onHover { hovering = $0 }
            .help(L("修改序号数字（选中已有编号可直接修改，或双击编号编辑）"))

            stepperButton(symbol: "plus", help: increaseHelp, enabled: canIncrease, delta: 1)
        }
        .padding(2)
        .background(Palette.sidebar, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line, lineWidth: 1))
    }

    private func stepperButton(symbol: String, help: String, enabled: Bool, delta: Int) -> some View {
        Button {
            if isEditingValue { endEditing(commitDraft: true) }
            value = min(range.upperBound, max(range.lowerBound, value + delta))
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(Palette.ink.opacity(enabled ? 0.9 : 0.3))
                .frame(width: 24, height: 24)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(L(help))
        .accessibilityLabel(L(help))
    }

    private func beginEditing() {
        guard !isEditingValue else { return }
        draft = "\(value)"
        isEditingValue = true
        registerPendingCommit(fieldID) { endEditing(commitDraft: true) }
    }

    private func endEditing(commitDraft: Bool) {
        guard isEditingValue else { return }
        registerPendingCommit(fieldID, nil)
        if commitDraft { commit() } else { draft = "\(value)" }
        isEditingValue = false
        editing = false
    }

    private func commit() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = Int(trimmed) else {
            draft = "\(value)"
            return
        }
        let clamped = min(range.upperBound, max(range.lowerBound, parsed))
        if value != clamped { value = clamped }
        draft = "\(value)"
    }
}

private struct CaptureOptionsPanel<Content: View>: View {
    @ObservedObject var model: AppModel
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L(title))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.leading, 2)
            content
        }
        .padding(12)
        .frame(width: 280)
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
    }
}

private struct CaptureOptionButton: View {
    let title: String
    let detail: String
    let symbol: String
    let perform: () -> Void

    init(_ title: String, detail: String, symbol: String, perform: @escaping () -> Void) {
        self.title = title
        self.detail = detail
        self.symbol = symbol
        self.perform = perform
    }

    var body: some View {
        Button(action: perform) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 28, height: 28)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L(title)).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(L(detail)).font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(CaptureOptionStyle())
        .accessibilityLabel(L(title)).accessibilityValue(L(detail))
    }
}

private struct CaptureOptionStyle: ButtonStyle {
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Palette.accentSoft :
                            (hovered ? Palette.controlHover : Palette.controlBg),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(hovered ? Palette.accent.opacity(0.32) : Palette.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .onHover { hovered = $0 }
    }
}

private struct ToolbarActionStyle: ButtonStyle {
    @Environment(\.isEnabled) var enabled
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Palette.line :
                            (hovered ? Palette.controlHover : .clear),
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .opacity(enabled ? 1 : 0.34)
            .animation(.easeOut(duration: 0.1), value: hovered)
            .onHover { hovered = $0 }
    }
}

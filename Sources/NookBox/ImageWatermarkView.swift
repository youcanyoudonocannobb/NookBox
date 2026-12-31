import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ImageWatermarkView: View {
    @ObservedObject var model: AppModel

    enum SubMode: String, CaseIterable, Identifiable {
        case remove
        case add

        var id: String { rawValue }
        var title: String {
            switch self {
            case .remove: return "去水印"
            case .add: return "加水印"
            }
        }
        var symbol: String {
            switch self {
            case .remove: return "eraser.line.dashed"
            case .add: return "drop.halffull"
            }
        }
    }

    enum MaskTool: String, CaseIterable, Identifiable {
        case brush
        case rect

        var id: String { rawValue }
        var title: String {
            switch self {
            case .brush: return "画笔涂抹"
            case .rect: return "框选区域"
            }
        }
        var symbol: String {
            switch self {
            case .brush: return "paintbrush.pointed"
            case .rect: return "rectangle.dashed"
            }
        }
    }

    enum ContentKind: String, CaseIterable, Identifiable {
        case text
        case logo

        var id: String { rawValue }
        var title: String {
            switch self {
            case .text: return "文字水印"
            case .logo: return "Logo 水印"
            }
        }
    }

    @StoredState private var subMode: SubMode = .remove
    @StoredState private var originalImage: NSImage?
    @StoredState private var workingImage: NSImage?
    @StoredState private var imageHistory: [NSImage] = []
    @StoredState private var sourceFileName: String?
    @StoredState private var isDropTargeted = false

    // Remove watermark state
    @StoredState private var removalMode: WatermarkRemovalMode = .smartAlpha
    @StoredState private var maskTool: MaskTool = .brush
    @StoredState private var brushPixelWidth: Double = 28
    @StoredState private var maskShapes: [WatermarkMaskShape] = []
    @StoredState private var draftBrushPoints: [CGPoint] = []
    @StoredState private var draftBrushNormalizedRadius: CGFloat = 0.025
    @StoredState private var draftRectStart: CGPoint?
    @StoredState private var draftRectCurrent: CGPoint?
    @StoredState private var isRemoving = false
    @StoredState private var comparingOriginal = false

    // Add watermark state
    @StoredState private var contentKind: ContentKind = .text
    @StoredState private var config = ImageWatermarkConfig()
    @StoredState private var logoImage: NSImage?
    @StoredState private var logoRevision = 0
    @StoredState private var watermarkedPreview: NSImage?
    @StoredState private var isRenderingWatermark = false

    // Feedback
    @StoredState private var statusMessage: String?
    @StoredState private var statusIsError = false
    @StoredState private var suggestInpaintRetry = false

    private static let colorPresets = ["FFFFFF", "111827", "E11D48", "0C6EF3", "16A34A", "F59E0B"]

    private var subModeOptions: [MSnipSegmentOption<SubMode>] {
        SubMode.allCases.map { MSnipSegmentOption(id: $0, title: $0.title, symbol: $0.symbol) }
    }

    private var removalModeOptions: [MSnipSegmentOption<WatermarkRemovalMode>] {
        [
            MSnipSegmentOption(id: .smartAlpha, title: "智能无损", symbol: "sparkles"),
            MSnipSegmentOption(id: .inpaint, title: "遮挡修补", symbol: "bandage")
        ]
    }

    private var maskToolOptions: [MSnipSegmentOption<MaskTool>] {
        MaskTool.allCases.map { MSnipSegmentOption(id: $0, title: $0.title, symbol: $0.symbol) }
    }

    private var contentKindOptions: [MSnipSegmentOption<ContentKind>] {
        ContentKind.allCases.map { MSnipSegmentOption(id: $0, title: $0.title) }
    }

    private var activeOutputImage: NSImage? {
        switch subMode {
        case .remove:
            return workingImage ?? originalImage
        case .add:
            return watermarkedPreview ?? workingImage ?? originalImage
        }
    }

    private var watermarkRenderKey: String {
        let hasImg = (workingImage ?? originalImage) != nil ? "1" : "0"
        let hasLogo = (contentKind == .logo && logoImage != nil) ? "1" : "0"
        return [
            subMode.rawValue,
            hasImg,
            String(imageHistory.count),
            contentKind.rawValue,
            hasLogo,
            String(logoRevision),
            config.text,
            String(format: "%.1f", config.fontSize),
            String(format: "%.2f", config.opacity),
            String(format: "%.1f", config.angleDegrees),
            String(format: "%.1f", config.tileSpacing),
            config.colorHex,
            config.placement.rawValue,
            String(format: "%.2f", config.logoScale)
        ].joined(separator: "\u{1F}")
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(Palette.line).frame(height: 1)
            if originalImage == nil {
                emptyDropZone
            } else {
                switch subMode {
                case .remove:
                    removeModeBody
                case .add:
                    addModeBody
                }
            }
            Rectangle().fill(Palette.line).frame(height: 1)
            statusBar
        }
        .background(Palette.background)
        .onDrop(of: [.fileURL, .image], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
        .task(id: watermarkRenderKey) {
            await refreshWatermarkPreview()
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            MSnipSegmentedControl(options: subModeOptions, selection: $subMode, compact: true)

            Button {
                chooseImage()
            } label: {
                Label(L("选择图片…"), systemImage: "photo.on.rectangle.angled")
            }
            .buttonStyle(ToolboxChipStyle())

            Button {
                pasteImage()
            } label: {
                Label(L("粘贴图片"), systemImage: "doc.on.clipboard")
            }
            .buttonStyle(ToolboxChipStyle())

            if originalImage != nil {
                Button {
                    resetToOriginal()
                } label: {
                    Label(L("重置原图"), systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(ToolboxChipStyle())
                .disabled(imageHistory.isEmpty && maskShapes.isEmpty)
            }

            Spacer(minLength: 8)

            Button {
                copyOutputImage()
            } label: {
                Label(L("复制图片"), systemImage: "doc.on.doc")
            }
            .buttonStyle(ToolboxChipStyle())
            .disabled(activeOutputImage == nil)

            Button {
                exportOutputImage()
            } label: {
                Label(L("导出图片…"), systemImage: "square.and.arrow.down")
            }
            .buttonStyle(ToolboxAccentStyle())
            .disabled(activeOutputImage == nil)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Palette.barBg)
    }

    // MARK: - Empty Drop Zone

    private var emptyDropZone: some View {
        VStack(spacing: 14) {
            Image(systemName: subMode == .remove ? "eraser.line.dashed" : "drop.halffull")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(Palette.accent)
                .frame(width: 64, height: 64)
                .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text(L("拖入图片到这里，或从本地 / 剪贴板选择图片"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.ink)

            Text(L("支持 PNG、JPG、WEBP、TIFF 等常见格式；可涂抹框选去水印，或添加文字与 Logo 水印"))
                .font(.system(size: 12))
                .foregroundStyle(Palette.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)

            HStack(spacing: 10) {
                Button {
                    chooseImage()
                } label: {
                    Label(L("选择图片…"), systemImage: "folder")
                }
                .buttonStyle(ToolboxAccentStyle())

                Button {
                    pickImageFromClipboard()
                } label: {
                    Label(L("从剪贴板选择图片"), systemImage: "doc.on.clipboard")
                }
                .buttonStyle(ToolboxSecondaryAccentStyle())
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(28)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    isDropTargeted ? Palette.accent : Palette.line,
                    style: StrokeStyle(lineWidth: isDropTargeted ? 2 : 1.2, dash: [6, 5])
                )
                .background(
                    (isDropTargeted ? Palette.accentSoft.opacity(0.45) : Palette.panel)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                )
                .padding(20)
        )
    }

    // MARK: - Remove Watermark Mode

    private var removeModeBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                MSnipSegmentedControl(options: removalModeOptions, selection: $removalMode, compact: true)
                    .fixedSize()
                    .help(L("智能无损：去除半透明文字/平铺水印并保留底层文字；遮挡修补：去除实心角标、Logo 等不透明水印"))

                MSnipSegmentedControl(options: maskToolOptions, selection: $maskTool, compact: true)
                    .fixedSize()

                if maskTool == .brush {
                    HStack(spacing: 5) {
                        Text(L("画笔大小"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .lineLimit(1)
                            .fixedSize()
                        Slider(value: $brushPixelWidth, in: 10...72, step: 2)
                            .frame(width: 82)
                        Text("\(Int(brushPixelWidth))px")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(minWidth: 32, alignment: .trailing)
                    }
                    .fixedSize()
                }

                Spacer(minLength: 6)

                Button {
                    runFullImageSmartRemove()
                } label: {
                    Label(L("全图无损去水印"), systemImage: "wand.and.stars")
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(ToolboxSecondaryAccentStyle())
                .disabled(isRemoving)
                .help(L("一键智能无损去除整张图片的半透明平铺水印，不破坏原图文字与细节"))

                Button {
                    undoMaskOrRemoval()
                } label: {
                    Label(L("撤销"), systemImage: "arrow.uturn.backward")
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(ToolboxChipStyle())
                .disabled(maskShapes.isEmpty && imageHistory.isEmpty)

                Button {
                    maskShapes.removeAll()
                    clearDraft()
                } label: {
                    Label(L("清空涂抹"), systemImage: "trash")
                        .lineLimit(1)
                        .fixedSize()
                }
                .buttonStyle(ToolboxChipStyle())
                .disabled(maskShapes.isEmpty)

                if !imageHistory.isEmpty {
                    Label(L("对比原图"), systemImage: "eye")
                        .lineLimit(1)
                        .fixedSize()
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(comparingOriginal ? Palette.accent : Palette.ink)
                        .padding(.horizontal, 9)
                        .frame(height: 27)
                        .background(
                            comparingOriginal ? Palette.accentSoft : Palette.controlBg,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(comparingOriginal ? Palette.accent.opacity(0.45) : Palette.line)
                        )
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in comparingOriginal = true }
                                .onEnded { _ in comparingOriginal = false }
                        )
                }

                Button {
                    runRemoveWatermark()
                } label: {
                    if isRemoving {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.small)
                            Text(L("处理中…")).lineLimit(1).fixedSize()
                        }
                    } else {
                        Label(L("开始去水印"), systemImage: "sparkles")
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .buttonStyle(ToolboxAccentStyle())
                .disabled(maskShapes.isEmpty || isRemoving)
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Palette.panel)

            Rectangle().fill(Palette.line).frame(height: 1)

            removeCanvas
        }
    }

    private var removeCanvas: some View {
        GeometryReader { geo in
            let displayedImage = (comparingOriginal ? originalImage : workingImage) ?? originalImage
            ZStack {
                checkerboardBackground
                if let image = displayedImage {
                    let fitted = fittedImageRect(imageSize: image.size, in: geo.size.insetBy(dx: 24, dy: 20))
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: fitted.width, height: fitted.height)
                            .position(x: fitted.midX, y: fitted.midY)
                            .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)

                        if !comparingOriginal {
                            Canvas { context, _ in
                                let minDim = max(1, min(fitted.width, fitted.height))
                                let fillColor = Color(red: 0.96, green: 0.25, blue: 0.36).opacity(0.42)
                                let strokeColor = Color(red: 0.96, green: 0.25, blue: 0.36).opacity(0.75)

                                func drawShape(_ shape: WatermarkMaskShape) {
                                    switch shape {
                                    case .rect(_, let norm):
                                        let r = CGRect(
                                            x: fitted.minX + norm.minX * fitted.width,
                                            y: fitted.minY + norm.minY * fitted.height,
                                            width: norm.width * fitted.width,
                                            height: norm.height * fitted.height
                                        )
                                        context.fill(Path(r), with: .color(fillColor))
                                        context.stroke(Path(r), with: .color(strokeColor), lineWidth: 1.2)
                                    case .brush(_, let points, let normRadius):
                                        guard !points.isEmpty else { return }
                                        let radius = max(3, normRadius * minDim)
                                        let mapped = points.map {
                                            CGPoint(
                                                x: fitted.minX + $0.x * fitted.width,
                                                y: fitted.minY + $0.y * fitted.height
                                            )
                                        }
                                        if mapped.count == 1 {
                                            let p = mapped[0]
                                            let dot = CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2)
                                            context.fill(Path(ellipseIn: dot), with: .color(fillColor))
                                        } else {
                                            var path = Path()
                                            path.move(to: mapped[0])
                                            for pt in mapped.dropFirst() { path.addLine(to: pt) }
                                            context.stroke(
                                                path,
                                                with: .color(fillColor),
                                                style: StrokeStyle(lineWidth: radius * 2, lineCap: .round, lineJoin: .round)
                                            )
                                        }
                                    }
                                }

                                for shape in maskShapes {
                                    drawShape(shape)
                                }
                                if !draftBrushPoints.isEmpty {
                                    drawShape(.brush(points: draftBrushPoints, normalizedRadius: draftBrushNormalizedRadius))
                                }
                                if let start = draftRectStart, let current = draftRectCurrent {
                                    let rect = normalizedRect(from: start, to: current)
                                    if rect.width > 0.002 && rect.height > 0.002 {
                                        drawShape(.rect(rect: rect))
                                    }
                                }
                            }
                            .allowsHitTesting(false)
                        }
                    }
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                guard !isRemoving, !comparingOriginal else { return }
                                guard fitted.width > 1, fitted.height > 1 else { return }
                                let norm = CGPoint(
                                    x: min(max((value.location.x - fitted.minX) / fitted.width, 0), 1),
                                    y: min(max((value.location.y - fitted.minY) / fitted.height, 0), 1)
                                )
                                switch maskTool {
                                case .brush:
                                    let minDim = max(1, min(fitted.width, fitted.height))
                                    draftBrushNormalizedRadius = (CGFloat(brushPixelWidth) * 0.5) / minDim
                                    if let last = draftBrushPoints.last {
                                        let dist = hypot(last.x - norm.x, last.y - norm.y)
                                        if dist >= 0.0025 {
                                            draftBrushPoints.append(norm)
                                        }
                                    } else {
                                        draftBrushPoints = [norm]
                                    }
                                case .rect:
                                    if draftRectStart == nil {
                                        draftRectStart = norm
                                    }
                                    draftRectCurrent = norm
                                }
                            }
                            .onEnded { _ in
                                guard !isRemoving, !comparingOriginal else {
                                    clearDraft()
                                    return
                                }
                                switch maskTool {
                                case .brush:
                                    if !draftBrushPoints.isEmpty {
                                        maskShapes.append(.brush(points: draftBrushPoints, normalizedRadius: draftBrushNormalizedRadius))
                                    }
                                case .rect:
                                    if let start = draftRectStart, let current = draftRectCurrent {
                                        let rect = normalizedRect(from: start, to: current)
                                        if rect.width > 0.004 && rect.height > 0.004 {
                                            maskShapes.append(.rect(rect: rect))
                                        }
                                    }
                                }
                                clearDraft()
                            }
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Add Watermark Mode

    private var addModeBody: some View {
        HStack(spacing: 0) {
            ZStack {
                checkerboardBackground
                if let preview = activeOutputImage {
                    Image(nsImage: preview)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(20)
                        .shadow(color: Color.black.opacity(0.14), radius: 10, y: 4)
                }
                if isRenderingWatermark {
                    ProgressView()
                        .controlSize(.small)
                        .padding(8)
                        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Rectangle().fill(Palette.line).frame(width: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sectionLabel("水印类型")
                    MSnipSegmentedControl(options: contentKindOptions, selection: $contentKind, compact: true)

                    if contentKind == .text {
                        sectionLabel("水印文字")
                        TextField(L("输入水印文字，例如：仅供审核使用"), text: $config.text)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12.5))

                        sectionLabel("文字颜色")
                        HStack(spacing: 8) {
                            ForEach(Self.colorPresets, id: \.self) { hex in
                                Button {
                                    config.colorHex = hex
                                } label: {
                                    Circle()
                                        .fill(color(fromHex: hex))
                                        .frame(width: 22, height: 22)
                                        .overlay(
                                            Circle().stroke(
                                                config.colorHex == hex ? Palette.accent : Palette.line,
                                                lineWidth: config.colorHex == hex ? 2.2 : 1
                                            )
                                        )
                                        .frame(width: 24, height: 24)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 12))
                            }
                        }

                        sliderRow(title: "字号", value: Binding(
                            get: { Double(config.fontSize) },
                            set: { config.fontSize = CGFloat($0) }
                        ), range: 14...96, step: 2, label: "\(Int(config.fontSize))pt")

                        sliderRow(title: "旋转角度", value: Binding(
                            get: { Double(config.angleDegrees) },
                            set: { config.angleDegrees = CGFloat($0) }
                        ), range: -60...60, step: 5, label: "\(Int(config.angleDegrees))°")
                    } else {
                        sectionLabel("Logo 图片")
                        HStack(spacing: 8) {
                            Button {
                                chooseLogoImage()
                            } label: {
                                Label(logoImage == nil ? L("选择 Logo…") : L("更换 Logo…"), systemImage: "photo")
                            }
                            .buttonStyle(ToolboxChipStyle())

                            if logoImage != nil {
                                Button {
                                    logoImage = nil
                                    logoRevision += 1
                                } label: {
                                    Image(systemName: "xmark")
                                }
                                .buttonStyle(ToolboxChipStyle(fixedWidth: 28))
                            }
                        }

                        sliderRow(title: "Logo 尺寸", value: Binding(
                            get: { Double(config.logoScale) * 100 },
                            set: { config.logoScale = CGFloat($0 / 100.0) }
                        ), range: 6...45, step: 1, label: "\(Int((config.logoScale * 100).rounded()))%")
                    }

                    Divider()

                    sectionLabel("水印位置")
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                        ForEach(ImageWatermarkPlacement.allCases) { placement in
                            Button {
                                config.placement = placement
                            } label: {
                                Text(placement.title)
                                    .font(.system(size: 11, weight: .medium))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.78)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(ToolboxChipStyle(active: config.placement == placement))
                        }
                    }

                    sliderRow(title: "透明度", value: Binding(
                        get: { Double(config.opacity) * 100 },
                        set: { config.opacity = CGFloat($0 / 100.0) }
                    ), range: 5...100, step: 1, label: "\(Int((config.opacity * 100).rounded()))%")

                    if config.placement == .tiled {
                        sliderRow(title: "平铺间距", value: Binding(
                            get: { Double(config.tileSpacing) },
                            set: { config.tileSpacing = CGFloat($0) }
                        ), range: 60...320, step: 10, label: "\(Int(config.tileSpacing))px")
                    }
                }
                .padding(14)
            }
            .frame(width: 268)
            .background(Palette.panel)
        }
    }

    // MARK: - Status Bar

    private var statusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: statusMessage == nil ? "photo" : statusIsError ? "exclamationmark.circle" : "checkmark.circle")
                .foregroundStyle(statusMessage == nil ? Palette.muted : statusIsError ? Palette.danger : Palette.accent)
            Text(statusMessage ?? (originalImage == nil ? L("等待导入图片") : (subMode == .remove ? L("用画笔涂抹或框选水印区域，再点击「开始去水印」") : L("调整右侧参数即可实时预览水印效果"))))
                .font(.system(size: 11))
                .foregroundStyle(statusIsError ? Palette.danger : Palette.muted)
                .lineLimit(1)
            if suggestInpaintRetry && subMode == .remove && !maskShapes.isEmpty && !isRemoving {
                Button {
                    removalMode = .inpaint
                    suggestInpaintRetry = false
                    runRemoveWatermark()
                } label: {
                    Text(L("改用遮挡修补重试"))
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(ToolboxSecondaryAccentStyle())
            }
            Spacer()
            if let img = activeOutputImage, let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) {
                Text("\(cg.width) × \(cg.height) px")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(Palette.barBg)
    }

    // MARK: - Helpers & Actions

    private var checkerboardBackground: some View {
        Palette.background.overlay(
            Canvas { ctx, size in
                let step: CGFloat = 14
                let tileColor = Color.primary.opacity(0.035)
                var row = 0
                var y: CGFloat = 0
                while y < size.height {
                    var col = row % 2
                    var x: CGFloat = CGFloat(col) * step
                    while x < size.width {
                        ctx.fill(Path(CGRect(x: x, y: y, width: step, height: step)), with: .color(tileColor))
                        x += step * 2
                        col += 2
                    }
                    y += step
                    row += 1
                }
            }
        )
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(L(title))
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(Palette.muted)
    }

    private func sliderRow(title: String, value: Binding<Double>, range: ClosedRange<Double>, step: Double, label: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L(title))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Palette.muted)
                Spacer()
                Text(label)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Palette.ink)
            }
            Slider(value: value, in: range, step: step)
        }
    }

    private func loadImage(_ image: NSImage, fileName: String?) {
        originalImage = image
        workingImage = image
        imageHistory.removeAll()
        maskShapes.removeAll()
        clearDraft()
        watermarkedPreview = nil
        sourceFileName = fileName
        setStatus(fileName.map { "\(L("已载入")) \($0)" } ?? L("已载入图片"))
    }

    private func chooseImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let img = NSImage(contentsOf: url) {
            loadImage(img, fileName: url.lastPathComponent)
        } else {
            setStatus(L("无法读取该图片文件"), error: true)
        }
    }

    private func chooseLogoImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url, let img = NSImage(contentsOf: url) else { return }
        logoImage = img
        logoRevision += 1
        setStatus("\(L("已选择 Logo"))：\(url.lastPathComponent)")
    }

    private func pickImageFromClipboard() {
        if let picker = model.pickClipboardImage {
            picker { image, fileName in
                loadImage(image, fileName: fileName)
            }
            return
        }
        pasteImage()
    }

    private func pasteImage() {
        let pb = NSPasteboard.general
        if let img = NSImage(pasteboard: pb) {
            loadImage(img, fileName: L("剪贴板图片"))
            return
        }
        if let urls = pb.readObjects(forClasses: [NSURL.self]) as? [URL],
           let first = urls.first,
           let img = NSImage(contentsOf: first) {
            loadImage(img, fileName: first.lastPathComponent)
            return
        }
        setStatus(L("剪贴板中没有可用图片"), error: true)
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                    let url: URL?
                    if let data = item as? Data {
                        url = URL(dataRepresentation: data, relativeTo: nil)
                    } else {
                        url = item as? URL
                    }
                    guard let url, let img = NSImage(contentsOf: url) else { return }
                    Task { @MainActor in
                        loadImage(img, fileName: url.lastPathComponent)
                    }
                }
                return true
            }
            if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let img = NSImage(data: data) else { return }
                    Task { @MainActor in
                        loadImage(img, fileName: nil)
                    }
                }
                return true
            }
        }
        return false
    }

    private func undoMaskOrRemoval() {
        if !maskShapes.isEmpty {
            maskShapes.removeLast()
        } else if let prev = imageHistory.popLast() {
            workingImage = prev
            setStatus(L("已撤销上一步去水印"))
        }
    }

    private func resetToOriginal() {
        guard let original = originalImage else { return }
        workingImage = original
        imageHistory.removeAll()
        maskShapes.removeAll()
        clearDraft()
        setStatus(L("已恢复原图"))
    }

    private static let maxHistorySteps = 8

    private func pushHistory(_ image: NSImage) {
        imageHistory.append(image)
        if imageHistory.count > Self.maxHistorySteps {
            imageHistory.removeFirst(imageHistory.count - Self.maxHistorySteps)
        }
    }

    private func clearDraft() {
        draftBrushPoints.removeAll()
        draftRectStart = nil
        draftRectCurrent = nil
    }

    private func runRemoveWatermark() {
        guard let source = workingImage ?? originalImage, !maskShapes.isEmpty else { return }
        let shapes = maskShapes
        let mode = removalMode
        isRemoving = true
        suggestInpaintRetry = false
        setStatus(L("正在去除水印…"))
        Task.detached(priority: .userInitiated) {
            let outcome = ImageWatermarkEngine.removeWatermarkWithOutcome(from: source, shapes: shapes, mode: mode)
            await MainActor.run {
                isRemoving = false
                guard (workingImage ?? originalImage) === source else { return }
                if let outcome {
                    if outcome.didRemove {
                        pushHistory(source)
                        workingImage = outcome.image
                        maskShapes.removeAll()
                        suggestInpaintRetry = false
                        setStatus(L("去水印完成，可继续涂抹精修或导出"))
                    } else {
                        suggestInpaintRetry = (mode == .smartAlpha)
                        setStatus(L("未识别到半透明水印，图片未改动；若为实心/不透明水印请切换「遮挡修补」"), error: true)
                    }
                } else {
                    setStatus(L("去水印处理失败"), error: true)
                }
            }
        }
    }

    private func runFullImageSmartRemove() {
        guard let source = workingImage ?? originalImage else { return }
        isRemoving = true
        setStatus(L("正在智能去除全图半透明水印…"))
        Task.detached(priority: .userInitiated) {
            let fullMask: [WatermarkMaskShape] = [.rect(rect: CGRect(x: 0, y: 0, width: 1, height: 1))]
            let outcome = ImageWatermarkEngine.removeWatermarkWithOutcome(from: source, shapes: fullMask, mode: .smartAlpha)
            await MainActor.run {
                isRemoving = false
                guard (workingImage ?? originalImage) === source else { return }
                if let outcome {
                    if outcome.didRemove {
                        pushHistory(source)
                        workingImage = outcome.image
                        maskShapes.removeAll()
                        clearDraft()
                        setStatus(L("全图智能去水印完成，可按住「对比原图」查看效果"))
                    } else {
                        setStatus(L("未识别到半透明水印，图片未改动，请框选水印后重试"), error: true)
                    }
                } else {
                    setStatus(L("去水印处理失败"), error: true)
                }
            }
        }
    }

    private func refreshWatermarkPreview() async {
        guard subMode == .add, let source = workingImage ?? originalImage else { return }
        let cfg = config
        let logo = (contentKind == .logo) ? logoImage : nil
        isRenderingWatermark = true
        defer { isRenderingWatermark = false }
        let rendered = await Task.detached(priority: .userInitiated) {
            ImageWatermarkEngine.applyWatermark(to: source, config: cfg, logoImage: logo)
        }.value
        guard !Task.isCancelled else { return }
        isRenderingWatermark = false
        watermarkedPreview = rendered
    }

    private func copyOutputImage() {
        guard let image = activeOutputImage, let png = pngData(from: image) else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(png, forType: .png)
        setStatus(L("已复制图片到剪贴板"))
    }

    private func exportOutputImage() {
        guard let image = activeOutputImage, let png = pngData(from: image) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let base = (sourceFileName as NSString?)?.deletingPathExtension ?? "image"
        let suffix = subMode == .remove ? "clean" : "watermarked"
        panel.nameFieldStringValue = "\(base)-\(suffix).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try png.write(to: url, options: .atomic)
            setStatus("\(L("已导出"))：\(url.lastPathComponent)")
        } catch {
            setStatus(error.localizedDescription, error: true)
        }
    }

    private func pngData(from image: NSImage) -> Data? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }

    private func setStatus(_ message: String, error: Bool = false) {
        statusMessage = message
        statusIsError = error
    }

    private func fittedImageRect(imageSize: NSSize, in bounds: CGSize) -> CGRect {
        let availW = max(1, bounds.width)
        let availH = max(1, bounds.height)
        let imgW = max(1, imageSize.width)
        let imgH = max(1, imageSize.height)
        let scale = min(availW / imgW, availH / imgH)
        let w = imgW * scale
        let h = imgH * scale
        return CGRect(
            x: (bounds.width - w) / 2 + 24,
            y: (bounds.height - h) / 2 + 20,
            width: w,
            height: h
        )
    }

    private func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(
            x: min(a.x, b.x),
            y: min(a.y, b.y),
            width: abs(a.x - b.x),
            height: abs(a.y - b.y)
        )
    }

    private func color(fromHex raw: String) -> Color {
        var value: UInt64 = 0
        guard Scanner(string: raw).scanHexInt64(&value) else { return .white }
        return Color(
            red: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0
        )
    }
}

private extension CGSize {
    func insetBy(dx: CGFloat, dy: CGFloat) -> CGSize {
        CGSize(width: max(1, width - dx * 2), height: max(1, height - dy * 2))
    }
}

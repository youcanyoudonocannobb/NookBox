import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PDFToolboxView: View {
    @ObservedObject var model: AppModel

    enum SubMode: String, CaseIterable, Identifiable {
        case convert
        case edit

        var id: String { rawValue }
        var title: String {
            switch self {
            case .convert: return "文件转 PDF"
            case .edit: return "修改 PDF"
            }
        }
        var symbol: String {
            switch self {
            case .convert: return "doc.badge.plus"
            case .edit: return "slider.horizontal.3"
            }
        }
    }

    enum InspectorSection: String, CaseIterable, Identifiable {
        case text
        case watermark
        case splitAndInfo

        var id: String { rawValue }
        var title: String {
            switch self {
            case .text: return "文字"
            case .watermark: return "水印"
            case .splitAndInfo: return "拆分/信息"
            }
        }
    }

    @StoredState private var subMode: SubMode = .convert

    // Convert state
    @StoredState private var convertItems: [PDFConversionItem] = []
    @StoredState private var pageSizePreset: PDFPageSizePreset = .a4Portrait
    @StoredState private var convertedDocument: PDFDocument?
    @StoredState private var convertRevision = 0
    @StoredState private var isConverting = false
    @StoredState private var isDropTargeted = false

    // Edit state
    @StoredState private var editDocument: PDFDocument?
    @StoredState private var editSourceURL: URL?
    @StoredState private var editRevision = 0
    @StoredState private var selectedPageIndex = 0
    @StoredState private var undoStack: [Data] = []
    @StoredState private var inspectorSection: InspectorSection = .text
    @StoredState private var zoomScale: CGFloat = 1.0
    @StoredState private var zoomRequestSerial = 0
    @StoredState private var autoFitSerial = 0

    // Text annotation controls
    @StoredState private var annotationText = ""
    @StoredState private var annotationFontSize: Double = 16
    @StoredState private var annotationColorHex = "111827"
    @StoredState private var annotationAnchor: PDFTextAnchor = .topLeft

    // Watermark controls
    @StoredState private var watermarkText = ""
    @StoredState private var watermarkOpacity: Double = 0.22
    @StoredState private var watermarkAllPages = true

    // Split & metadata controls
    @StoredState private var extractRangeText = ""
    @StoredState private var metaTitle = ""
    @StoredState private var metaAuthor = ""
    @StoredState private var metaSubject = ""

    // Status feedback
    @StoredState private var statusMessage: String?
    @StoredState private var statusIsError = false

    private static let colorPresets = ["111827", "E11D48", "0C6EF3", "16A34A", "D97706", "6B7280"]

    private var subModeOptions: [MSnipSegmentOption<SubMode>] {
        SubMode.allCases.map { MSnipSegmentOption(id: $0, title: $0.title, symbol: $0.symbol) }
    }

    private var pageSizeOptions: [MSnipSegmentOption<PDFPageSizePreset>] {
        PDFPageSizePreset.allCases.map { MSnipSegmentOption(id: $0, title: $0.title) }
    }

    private var inspectorOptions: [MSnipSegmentOption<InspectorSection>] {
        InspectorSection.allCases.map { MSnipSegmentOption(id: $0, title: $0.title) }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(Palette.line).frame(height: 1)
            switch subMode {
            case .convert:
                convertPane
            case .edit:
                editPane
            }
        }
        .background(Palette.background)
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleFileDrop(providers)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            MSnipSegmentedControl(options: subModeOptions, selection: $subMode, compact: true)

            Spacer(minLength: 8)

            if let statusMessage {
                HStack(spacing: 5) {
                    Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(statusMessage)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(statusIsError ? Palette.danger : Palette.success)
            }

            if subMode == .convert {
                if convertedDocument != nil {
                    Button {
                        sendConvertedToEditor()
                    } label: {
                        Label("去编辑", systemImage: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(QuietButton())

                    Button {
                        if let doc = convertedDocument {
                            savePDFWithPanel(doc, suggestedName: suggestedConvertedFileName())
                        }
                    } label: {
                        Label("保存 PDF", systemImage: "square.and.arrow.down")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(AccentButton())
                }
            } else {
                Button {
                    openPDFForEditing()
                } label: {
                    Label("打开 PDF", systemImage: "folder")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(QuietButton())

                if editDocument != nil {
                    Button {
                        mergeFilesIntoEditDocument()
                    } label: {
                        Label("合并文件", systemImage: "doc.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(QuietButton())

                    Button {
                        undoEdit()
                    } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(QuietButton())
                    .disabled(undoStack.isEmpty)
                    .help("撤销上一步修改")

                    if let url = editSourceURL {
                        Button {
                            saveEditedInPlace(to: url)
                        } label: {
                            Text("覆盖保存")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(QuietButton())
                    }

                    Button {
                        if let doc = editDocument {
                            let base = editSourceURL?.deletingPathExtension().lastPathComponent ?? "NookBox-Edited"
                            savePDFWithPanel(doc, suggestedName: "\(base)-edited.pdf")
                        }
                    } label: {
                        Label("导出 PDF", systemImage: "square.and.arrow.down")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(AccentButton())
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Palette.barBg)
    }

    // MARK: - Convert Pane

    private var convertPane: some View {
        HStack(spacing: 0) {
            // Left: source files & settings
            VStack(alignment: .leading, spacing: 10) {
                dropHeaderCard

                HStack(spacing: 8) {
                    Text("页面尺寸")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Palette.secondaryInk)
                    Spacer(minLength: 4)
                    MSnipSegmentedControl(options: pageSizeOptions, selection: $pageSizePreset, compact: true)
                }

                if convertItems.isEmpty {
                    VStack(spacing: 8) {
                        Spacer()
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 26, weight: .light))
                            .foregroundStyle(Palette.muted)
                        Text("支持图片（PNG/JPG/HEIC/WebP）、Word（.docx/.doc）、RTF、HTML、Markdown、纯文本及 PDF 合并")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isDropTargeted ? Palette.accent : Palette.line, lineWidth: isDropTargeted ? 1.5 : 1)
                    )
                } else {
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(Array(convertItems.enumerated()), id: \.element.id) { index, item in
                                convertFileRow(item: item, index: index)
                            }
                        }
                        .padding(8)
                    }
                    .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(isDropTargeted ? Palette.accent : Palette.line, lineWidth: isDropTargeted ? 1.5 : 1)
                    )
                }

                HStack(spacing: 8) {
                    if !convertItems.isEmpty {
                        Button("清空列表") {
                            convertItems.removeAll()
                            convertedDocument = nil
                            clearStatus()
                        }
                        .buttonStyle(QuietButton())
                    }
                    Spacer(minLength: 4)
                    Button {
                        runConversion()
                    } label: {
                        HStack(spacing: 5) {
                            if isConverting {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "wand.and.stars")
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            Text(isConverting ? "正在转换…" : "生成 PDF")
                                .font(.system(size: 12, weight: .semibold))
                        }
                    }
                    .buttonStyle(AccentButton())
                    .disabled(convertItems.isEmpty || isConverting)
                }
            }
            .padding(14)
            .frame(width: 370)

            Rectangle().fill(Palette.line).frame(width: 1)

            // Right: converted PDF preview
            VStack(spacing: 0) {
                if let doc = convertedDocument {
                    HStack {
                        Text("转换预览")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Palette.secondaryInk)
                        Spacer()
                        Text("共 \(doc.pageCount) 页")
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Palette.barBg)
                    Rectangle().fill(Palette.line).frame(height: 1)
                    PDFKitCanvasView(
                        document: doc,
                        revision: convertRevision,
                        selectedPageIndex: .constant(0),
                        zoomScale: 1.0,
                        zoomRequestSerial: 0,
                        autoFitSerial: convertRevision
                    )
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "doc.richtext")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(Palette.muted)
                        Text("转换完成后可在此预览，或一键转入编辑")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Palette.panel.opacity(0.6))
                }
            }
        }
    }

    private var dropHeaderCard: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.doc")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Palette.accent)
                .frame(width: 34, height: 34)
                .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("拖入文件或点击添加")
                    .font(.system(size: 12.5, weight: .semibold))
                Text("多文件将按列表顺序合并为一个 PDF")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
            }
            Spacer(minLength: 4)
            Button("添加文件…") {
                pickFilesToConvert()
            }
            .buttonStyle(QuietButton())
        }
        .padding(10)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(isDropTargeted ? Palette.accent : Palette.line, lineWidth: isDropTargeted ? 1.5 : 1)
        )
    }

    private func convertFileRow(item: PDFConversionItem, index: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: item.kind.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(item.kind == .unsupported ? Palette.danger : Palette.accent)
                .frame(width: 24, height: 24)
                .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.fileName)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(item.kind.badge + (item.fileExtension.isEmpty ? "" : " · \(item.fileExtension)"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(item.kind == .unsupported ? Palette.danger : Palette.muted)
            }
            Spacer(minLength: 4)
            Button {
                guard index > 0 else { return }
                convertItems.swapAt(index, index - 1)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .disabled(index == 0)
            .foregroundStyle(index == 0 ? Palette.muted.opacity(0.4) : Palette.secondaryInk)

            Button {
                guard index + 1 < convertItems.count else { return }
                convertItems.swapAt(index, index + 1)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .disabled(index + 1 >= convertItems.count)
            .foregroundStyle(index + 1 >= convertItems.count ? Palette.muted.opacity(0.4) : Palette.secondaryInk)

            Button {
                convertItems.remove(at: index)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: - Edit Pane

    private var editPane: some View {
        Group {
            if let doc = editDocument {
                HStack(spacing: 0) {
                    thumbnailRail(document: doc)
                    Rectangle().fill(Palette.line).frame(width: 1)
                    centerCanvas(document: doc)
                    Rectangle().fill(Palette.line).frame(width: 1)
                    editInspector(document: doc)
                }
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(Palette.accent)
                    Text("拖入 PDF 文件，或点击打开开始修改")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("支持页面重排、旋转、删除、合并其他 PDF/图片、添加文字批注、加水印、拆分页面与编辑文档属性")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Button {
                        openPDFForEditing()
                    } label: {
                        Label("选择 PDF 文件…", systemImage: "folder")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .buttonStyle(AccentButton())
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(isDropTargeted ? Palette.accentSoft.opacity(0.4) : Palette.background)
            }
        }
    }

    private func thumbnailRail(document: PDFDocument) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("页面 (\(document.pageCount))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Palette.barBg)
            Rectangle().fill(Palette.line).frame(height: 1)

            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(0..<document.pageCount, id: \.self) { index in
                        thumbnailCard(document: document, index: index)
                    }
                }
                .padding(8)
            }

            Rectangle().fill(Palette.line).frame(height: 1)
            HStack(spacing: 4) {
                miniPageButton("arrow.up", help: "上移当前页", disabled: selectedPageIndex <= 0) {
                    moveSelectedPage(delta: -1)
                }
                miniPageButton("arrow.down", help: "下移当前页", disabled: selectedPageIndex >= document.pageCount - 1) {
                    moveSelectedPage(delta: 1)
                }
                miniPageButton("rotate.left", help: "逆时针旋转 90°", disabled: false) {
                    rotateSelectedPage(deltaDegrees: -90)
                }
                miniPageButton("rotate.right", help: "顺时针旋转 90°", disabled: false) {
                    rotateSelectedPage(deltaDegrees: 90)
                }
                miniPageButton("trash", help: "删除当前页", disabled: document.pageCount <= 1, destructive: true) {
                    deleteSelectedPage()
                }
            }
            .padding(6)
            .background(Palette.barBg)
        }
        .frame(width: 140)
        .background(Palette.sidebar)
    }

    private func thumbnailCard(document: PDFDocument, index: Int) -> some View {
        let isSelected = index == selectedPageIndex
        let thumb = document.page(at: index)?.thumbnail(of: NSSize(width: 96, height: 126), for: .mediaBox)
        return Button {
            selectedPageIndex = index
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let thumb {
                        Image(nsImage: thumb)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 96, maxHeight: 112)
                    } else {
                        Rectangle()
                            .fill(Color.white)
                            .frame(width: 82, height: 106)
                    }
                }
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(isSelected ? Palette.accent : Palette.line, lineWidth: isSelected ? 2 : 1)
                )
                Text("第 \(index + 1) 页")
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Palette.accent : Palette.secondaryInk)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                isSelected ? Palette.accentSoft : Color.clear,
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .id("\(editRevision)-\(index)")
    }

    private func miniPageButton(
        _ symbol: String,
        help: String,
        disabled: Bool,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(disabled ? Palette.muted.opacity(0.4) : (destructive ? Palette.danger : Palette.ink))
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }

    private func centerCanvas(document: PDFDocument) -> some View {
        VStack(spacing: 0) {
            PDFKitCanvasView(
                document: document,
                revision: editRevision,
                selectedPageIndex: $selectedPageIndex,
                zoomScale: zoomScale,
                zoomRequestSerial: zoomRequestSerial,
                autoFitSerial: autoFitSerial
            )
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack(spacing: 8) {
                Text("第 \(min(selectedPageIndex + 1, document.pageCount)) / \(document.pageCount) 页")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.secondaryInk)
                Spacer()
                Button {
                    zoomScale = max(0.4, zoomScale - 0.15)
                    zoomRequestSerial += 1
                } label: {
                    Image(systemName: "minus.magnifyingglass")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.secondaryInk)

                Button {
                    zoomScale = 1.0
                    autoFitSerial += 1
                } label: {
                    Text("适应窗口")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                }
                .buttonStyle(.plain)

                Button {
                    zoomScale = min(3.0, zoomScale + 0.15)
                    zoomRequestSerial += 1
                } label: {
                    Image(systemName: "plus.magnifyingglass")
                        .font(.system(size: 11.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.secondaryInk)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Palette.barBg)
        }
    }

    private func editInspector(document: PDFDocument) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MSnipSegmentedControl(options: inspectorOptions, selection: $inspectorSection, compact: true)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch inspectorSection {
                    case .text:
                        textAnnotationControls
                    case .watermark:
                        watermarkControls
                    case .splitAndInfo:
                        splitAndMetadataControls(document: document)
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .padding(12)
        .frame(width: 248)
        .background(Palette.panel)
    }

    private var textAnnotationControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("向当前页添加文字批注")
                .font(.system(size: 12, weight: .semibold))

            TextField("输入要添加的文字…", text: $annotationText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(2...4)
                .font(.system(size: 12))

            HStack {
                Text("字号 \(Int(annotationFontSize)) pt")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.secondaryInk)
                Slider(value: $annotationFontSize, in: 10...48, step: 1)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("文字颜色")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.secondaryInk)
                HStack(spacing: 7) {
                    ForEach(Self.colorPresets, id: \.self) { hex in
                        Button {
                            annotationColorHex = hex
                        } label: {
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 20, height: 20)
                                .overlay(
                                    Circle()
                                        .stroke(annotationColorHex == hex ? Palette.accent : Palette.line,
                                                lineWidth: annotationColorHex == hex ? 2.2 : 1)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("放置位置")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.secondaryInk)
                Picker("位置", selection: $annotationAnchor) {
                    ForEach(PDFTextAnchor.allCases) { anchor in
                        Text(anchor.title).tag(anchor)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            Button {
                addTextToCurrentPage()
            } label: {
                Text("添加到第 \(selectedPageIndex + 1) 页")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccentButton())
            .disabled(annotationText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private var watermarkControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("添加文字水印")
                .font(.system(size: 12, weight: .semibold))

            TextField("例如：仅供内部参考", text: $watermarkText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12))

            HStack {
                Text("透明度 \(Int((watermarkOpacity * 100).rounded()))%")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.secondaryInk)
                Slider(value: $watermarkOpacity, in: 0.08...0.65, step: 0.02)
            }

            Toggle("应用到全部页面", isOn: $watermarkAllPages)
                .font(.system(size: 12))
                .toggleStyle(.checkbox)

            Button {
                applyWatermarkToDocument()
            } label: {
                Text("应用水印")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(AccentButton())
            .disabled(watermarkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func splitAndMetadataControls(document: PDFDocument) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("拆分 / 提取页面")
                    .font(.system(size: 12, weight: .semibold))
                TextField("页码范围，如 1-3, 5", text: $extractRangeText)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Button {
                    extractPagesWithPanel(from: document)
                } label: {
                    Text("提取为新 PDF…")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(QuietButton())
                .disabled(extractRangeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            Rectangle().fill(Palette.divider).frame(height: 1)

            VStack(alignment: .leading, spacing: 6) {
                Text("文档属性（元信息）")
                    .font(.system(size: 12, weight: .semibold))
                TextField("标题", text: $metaTitle)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                TextField("作者", text: $metaAuthor)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                TextField("主题", text: $metaSubject)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12))
                Button {
                    applyMetadataChanges()
                } label: {
                    Text("更新文档属性")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(QuietButton())
            }
        }
    }

    // MARK: - Actions

    private func setStatus(_ message: String, isError: Bool = false) {
        statusMessage = message
        statusIsError = isError
    }

    private func clearStatus() {
        statusMessage = nil
        statusIsError = false
    }

    private func handleFileDrop(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        Task { @MainActor in
            var urls: [URL] = []
            for provider in matching {
                if let url = await loadDroppedURL(provider) {
                    urls.append(url)
                }
            }
            guard !urls.isEmpty else { return }
            if subMode == .edit, urls.count == 1, urls[0].pathExtension.lowercased() == "pdf" {
                loadPDFForEditing(url: urls[0])
            } else if subMode == .edit, editDocument != nil {
                mergeURLsIntoEditDocument(urls)
            } else {
                subMode = .convert
                appendConvertURLs(urls)
            }
        }
        return true
    }

    private func loadDroppedURL(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    private func pickFilesToConvert() {
        let panel = NSOpenPanel()
        panel.title = L("选择要转换为 PDF 的文件")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = PDFToolbox.allowedConversionContentTypes
        guard panel.runModal() == .OK else { return }
        appendConvertURLs(panel.urls)
    }

    private func appendConvertURLs(_ urls: [URL]) {
        let existing = Set(convertItems.map(\.url))
        let newItems = urls.filter { !existing.contains($0) }.map { PDFConversionItem(url: $0) }
        convertItems.append(contentsOf: newItems)
        clearStatus()
    }

    private func runConversion() {
        let urls = convertItems.map(\.url)
        let preset = pageSizePreset
        isConverting = true
        clearStatus()
        Task { @MainActor in
            defer { isConverting = false }
            do {
                let doc = try PDFToolbox.convertFiles(urls, pageSize: preset)
                convertedDocument = doc
                convertRevision += 1
                setStatus("已生成 \(doc.pageCount) 页 PDF")
            } catch {
                setStatus(error.localizedDescription, isError: true)
            }
        }
    }

    private func suggestedConvertedFileName() -> String {
        if convertItems.count == 1 {
            return convertItems[0].url.deletingPathExtension().lastPathComponent + ".pdf"
        }
        return "NookBox-Converted.pdf"
    }

    private func sendConvertedToEditor() {
        guard let doc = convertedDocument, let data = doc.dataRepresentation(),
              let editable = PDFDocument(data: data) else { return }
        editDocument = editable
        editSourceURL = nil
        undoStack.removeAll()
        selectedPageIndex = 0
        syncMetadataFields(from: editable)
        editRevision += 1
        autoFitSerial += 1
        subMode = .edit
        setStatus("已转入 PDF 编辑（共 \(editable.pageCount) 页）")
    }

    private func openPDFForEditing() {
        let panel = NSOpenPanel()
        panel.title = L("选择要修改的 PDF 文件")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadPDFForEditing(url: url)
    }

    private func loadPDFForEditing(url: URL) {
        guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
            setStatus(PDFToolboxError.invalidPDF.localizedDescription, isError: true)
            return
        }
        editDocument = doc
        editSourceURL = url
        undoStack.removeAll()
        selectedPageIndex = 0
        syncMetadataFields(from: doc)
        editRevision += 1
        autoFitSerial += 1
        setStatus("已打开 \(url.lastPathComponent)（\(doc.pageCount) 页）")
    }

    private func pushUndoSnapshot() {
        guard let data = editDocument?.dataRepresentation() else { return }
        undoStack.append(data)
        if undoStack.count > 15 { undoStack.removeFirst() }
    }

    private func undoEdit() {
        guard let previous = undoStack.popLast(), let restored = PDFDocument(data: previous) else { return }
        editDocument = restored
        selectedPageIndex = min(selectedPageIndex, max(0, restored.pageCount - 1))
        syncMetadataFields(from: restored)
        editRevision += 1
        setStatus("已撤销上一步修改")
    }

    private func moveSelectedPage(delta: Int) {
        guard let doc = editDocument else { return }
        let target = selectedPageIndex + delta
        guard target >= 0, target < doc.pageCount else { return }
        pushUndoSnapshot()
        PDFToolbox.movePage(in: doc, from: selectedPageIndex, to: target)
        selectedPageIndex = target
        editRevision += 1
        setStatus("已移动到第 \(target + 1) 页")
    }

    private func rotateSelectedPage(deltaDegrees: Int) {
        guard let doc = editDocument else { return }
        pushUndoSnapshot()
        PDFToolbox.rotatePage(in: doc, at: selectedPageIndex, deltaDegrees: deltaDegrees)
        editRevision += 1
        setStatus("已旋转第 \(selectedPageIndex + 1) 页")
    }

    private func deleteSelectedPage() {
        guard let doc = editDocument else { return }
        pushUndoSnapshot()
        do {
            try PDFToolbox.deletePage(in: doc, at: selectedPageIndex)
            selectedPageIndex = min(selectedPageIndex, max(0, doc.pageCount - 1))
            editRevision += 1
            setStatus("已删除页面，剩余 \(doc.pageCount) 页")
        } catch {
            _ = undoStack.popLast()
            setStatus(error.localizedDescription, isError: true)
        }
    }

    private func mergeFilesIntoEditDocument() {
        let panel = NSOpenPanel()
        panel.title = L("选择要合并插入的 PDF 或图片/文档")
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = PDFToolbox.allowedConversionContentTypes
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        mergeURLsIntoEditDocument(panel.urls)
    }

    private func mergeURLsIntoEditDocument(_ urls: [URL]) {
        guard let doc = editDocument else { return }
        do {
            let incoming = try PDFToolbox.convertFiles(urls, pageSize: .a4Portrait)
            pushUndoSnapshot()
            PDFToolbox.appendDocument(incoming, to: doc, after: selectedPageIndex)
            editRevision += 1
            setStatus("已合并插入 \(incoming.pageCount) 页")
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    private func addTextToCurrentPage() {
        guard let doc = editDocument else { return }
        pushUndoSnapshot()
        let nsColor = NSColor(Color(hex: annotationColorHex))
        if PDFToolbox.addTextAnnotation(
            to: doc,
            pageIndex: selectedPageIndex,
            text: annotationText,
            fontSize: CGFloat(annotationFontSize),
            color: nsColor,
            anchor: annotationAnchor
        ) != nil {
            annotationText = ""
            editRevision += 1
            setStatus("已向第 \(selectedPageIndex + 1) 页添加文字")
        } else {
            _ = undoStack.popLast()
        }
    }

    private func applyWatermarkToDocument() {
        guard let doc = editDocument else { return }
        pushUndoSnapshot()
        let indices = watermarkAllPages ? Array(0..<doc.pageCount) : [selectedPageIndex]
        do {
            let updated = try PDFToolbox.applyWatermark(
                to: doc,
                text: watermarkText,
                opacity: CGFloat(watermarkOpacity),
                pageIndices: indices
            )
            editDocument = updated
            editRevision += 1
            setStatus(watermarkAllPages ? "已向全部 \(updated.pageCount) 页添加水印" : "已向第 \(selectedPageIndex + 1) 页添加水印")
        } catch {
            _ = undoStack.popLast()
            setStatus(error.localizedDescription, isError: true)
        }
    }

    private func extractPagesWithPanel(from document: PDFDocument) {
        do {
            let indices = try PDFToolbox.parsePageRanges(extractRangeText, totalPages: document.pageCount)
            let extracted = try PDFToolbox.extractPages(from: document, zeroBasedIndices: indices)
            let base = editSourceURL?.deletingPathExtension().lastPathComponent ?? "NookBox"
            savePDFWithPanel(extracted, suggestedName: "\(base)-pages.pdf")
        } catch {
            setStatus(error.localizedDescription, isError: true)
        }
    }

    private func syncMetadataFields(from document: PDFDocument) {
        let attrs = document.documentAttributes ?? [:]
        metaTitle = attrs[PDFDocumentAttribute.titleAttribute] as? String ?? ""
        metaAuthor = attrs[PDFDocumentAttribute.authorAttribute] as? String ?? ""
        metaSubject = attrs[PDFDocumentAttribute.subjectAttribute] as? String ?? ""
    }

    private func applyMetadataChanges() {
        guard let doc = editDocument else { return }
        pushUndoSnapshot()
        PDFToolbox.updateMetadata(of: doc, title: metaTitle, author: metaAuthor, subject: metaSubject)
        setStatus("已更新文档属性")
    }

    private func saveEditedInPlace(to url: URL) {
        guard let doc = editDocument else { return }
        if doc.write(to: url) {
            setStatus("已保存到 \(url.lastPathComponent)")
        } else {
            setStatus("保存失败，请尝试「导出 PDF」另存为新文件", isError: true)
        }
    }

    private func savePDFWithPanel(_ document: PDFDocument, suggestedName: String) {
        let panel = NSSavePanel()
        panel.title = L("保存 PDF")
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = suggestedName.hasSuffix(".pdf") ? suggestedName : "\(suggestedName).pdf"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if document.write(to: url) {
            setStatus("已导出：\(url.lastPathComponent)")
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            setStatus("导出 PDF 失败", isError: true)
        }
    }
}

private struct PDFKitCanvasView: NSViewRepresentable {
    let document: PDFDocument
    let revision: Int
    @Binding var selectedPageIndex: Int
    let zoomScale: CGFloat
    let zoomRequestSerial: Int
    let autoFitSerial: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(selectedPageIndex: $selectedPageIndex)
    }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = NSColor.windowBackgroundColor
        view.document = document
        context.coordinator.bind(to: view)
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let docChanged = view.document !== document || context.coordinator.lastRevision != revision
        if docChanged {
            context.coordinator.lastRevision = revision
            view.document = document
            view.layoutDocumentView()
        }

        if let targetPage = document.page(at: selectedPageIndex),
           view.currentPage !== targetPage,
           !context.coordinator.isUpdatingFromScroll {
            view.go(to: targetPage)
        }

        if context.coordinator.lastAutoFitSerial != autoFitSerial {
            context.coordinator.lastAutoFitSerial = autoFitSerial
            view.autoScales = true
        } else if context.coordinator.lastZoomSerial != zoomRequestSerial {
            context.coordinator.lastZoomSerial = zoomRequestSerial
            view.autoScales = false
            view.scaleFactor = zoomScale
        }
    }

    final class Coordinator: NSObject {
        var selectedPageIndex: Binding<Int>
        var lastRevision = -1
        var lastZoomSerial = 0
        var lastAutoFitSerial = 0
        var isUpdatingFromScroll = false
        private var observer: NSObjectProtocol?

        init(selectedPageIndex: Binding<Int>) {
            self.selectedPageIndex = selectedPageIndex
        }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        func bind(to pdfView: PDFView) {
            observer = NotificationCenter.default.addObserver(
                forName: .PDFViewPageChanged,
                object: pdfView,
                queue: .main
            ) { [weak self, weak pdfView] _ in
                guard let self, let pdfView,
                      let doc = pdfView.document,
                      let current = pdfView.currentPage else { return }
                let idx = doc.index(for: current)
                guard idx != NSNotFound, self.selectedPageIndex.wrappedValue != idx else { return }
                self.isUpdatingFromScroll = true
                self.selectedPageIndex.wrappedValue = idx
                DispatchQueue.main.async { self.isUpdatingFromScroll = false }
            }
        }
    }
}

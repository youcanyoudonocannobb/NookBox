import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Notification.Name {
    static let toolboxFindRequested = Notification.Name("NookBox.ToolboxFindRequested")
    static let toolboxFindNextRequested = Notification.Name("NookBox.ToolboxFindNextRequested")
    static let toolboxFindPrevRequested = Notification.Name("NookBox.ToolboxFindPrevRequested")
    static let toolboxEscapeRequested = Notification.Name("NookBox.ToolboxEscapeRequested")
}

final class ToolboxPanel: NSWindow {
    static func dismissColorPanelIfVisible() {
        guard NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible else { return }
        NSColorPanel.shared.close()
    }

    private static func isInsideColorWell(_ view: NSView?) -> Bool {
        var current = view
        while let candidate = current {
            if candidate is NSColorWell { return true }
            current = candidate.superview
        }
        return false
    }

    override func sendEvent(_ event: NSEvent) {
        if (event.type == .leftMouseDown || event.type == .rightMouseDown),
           NSColorPanel.sharedColorPanelExists,
           NSColorPanel.shared.isVisible {
            let hit = contentView?.hitTest(event.locationInWindow)
            if !Self.isInsideColorWell(hit) {
                Self.dismissColorPanelIfVisible()
            }
        }
        super.sendEvent(event)
    }

    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        let accepted = super.makeFirstResponder(responder)
        if accepted, let editor = firstResponder as? NSTextView {
            editor.usesFontPanel = false
            editor.isAutomaticQuoteSubstitutionEnabled = false
            editor.isAutomaticDashSubstitutionEnabled = false
            editor.isAutomaticTextReplacementEnabled = false
            editor.isAutomaticSpellingCorrectionEnabled = false
        }
        return accepted
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let chars = event.charactersIgnoringModifiers?.lowercased()
        let isF = chars == "f" || ((chars == nil || chars?.isEmpty == true) && event.keyCode == 3)
        let isG = chars == "g" || ((chars == nil || chars?.isEmpty == true) && event.keyCode == 5)
        if flags == .command, isF {
            NotificationCenter.default.post(name: .toolboxFindRequested, object: self)
            return true
        }
        if flags == .command, isG {
            NotificationCenter.default.post(name: .toolboxFindNextRequested, object: self)
            return true
        }
        if flags == [.command, .shift], isG {
            NotificationCenter.default.post(name: .toolboxFindPrevRequested, object: self)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if NSColorPanel.sharedColorPanelExists, NSColorPanel.shared.isVisible {
            Self.dismissColorPanelIfVisible()
            return
        }
        NotificationCenter.default.post(name: .toolboxEscapeRequested, object: self)
    }
}

struct ToolboxView: View {
    @ObservedObject var model: AppModel
    let onCopySuccess: () -> Void

    enum Tab: String, CaseIterable, Identifiable {
        case json
        case encoding
        case qrcode
        case pdf
        case watermark
        case codeConvert

        var id: String { rawValue }
        var title: String {
            switch self {
            case .json: return "JSON"
            case .encoding: return "编码"
            case .qrcode: return "二维码"
            case .pdf: return "PDF"
            case .watermark: return "图片水印"
            case .codeConvert: return "语言转换"
            }
        }
        var symbol: String {
            switch self {
            case .json: return "curlybraces"
            case .encoding: return "arrow.left.arrow.right"
            case .qrcode: return "qrcode"
            case .pdf: return "doc.richtext"
            case .watermark: return "drop.halffull"
            case .codeConvert: return "chevron.left.forwardslash.chevron.right"
            }
        }
    }

    enum JSONSubMode: String, CaseIterable, Identifiable {
        case editor
        case diff

        var id: String { rawValue }
        var title: String {
            switch self {
            case .editor: return "JSON 编辑"
            case .diff: return "代码/文本比对"
            }
        }
        var symbol: String {
            switch self {
            case .editor: return "curlybraces"
            case .diff: return "square.split.2x1"
            }
        }
    }

    @StoredState private var tab: Tab = .json
    @StoredState private var jsonSubMode: JSONSubMode = .editor
    @StoredState private var jsonText = ""
    @StoredState private var jsonStatus: String?
    @StoredState private var jsonStatusIsError = false
    @StoredState private var isRepairingJSON = false
    @StoredState private var diffLeft = ""
    @StoredState private var diffRight = ""
    @StoredState private var diffIgnoreWhitespace = false
    @StoredState private var diffStatus: String?
    @StoredState private var isSearchVisible = false
    @StoredState private var searchQuery = ""
    @StoredState private var searchMatchCase = false
    @StoredState private var searchMatches: [NSRange] = []
    @StoredState private var currentMatchIndex = 0
    @StoredState private var searchScrollSerial = 0
    @StoredState private var focusEditorSerial = 0
    @StoredState private var selectedEditorSnippet = ""
    @StoredState private var editorCursorLocation = 0
    @StoredState private var encodingMode: EncodingMode = .base64
    @StoredState private var encodingInput = ""
    @StoredState private var encodingOutput = ""
    @StoredState private var encodingError: String?
    @StoredState private var encodingStatus: String?
    @StoredState private var qrInput = ""
    @StoredState private var qrErrorCorrection: QRCodeGenerator.ErrorCorrection = .medium
    @StoredState private var qrModuleStyle: QRCodeGenerator.ModuleStyle = .square
    @StoredState private var qrEyeStyle: QRCodeGenerator.EyeStyle = .square
    @StoredState private var qrForegroundHex = "111827"
    @StoredState private var qrBackgroundHex = "FFFFFF"
    @StoredState private var qrQuietZone: QRCodeGenerator.QuietZone = .standard
    @StoredState private var qrExportSize: QRCodeGenerator.ExportSize = .medium
    @StoredState private var qrLogoImage: NSImage?
    @StoredState private var qrLogoPNGData: Data?
    @StoredState private var qrCaption = ""
    @StoredState private var qrPreviewImage: NSImage?
    @StoredState private var qrScanVerified: Bool?
    @StoredState private var qrStatus: String?
    @StoredState private var qrError: String?
    @FocusState private var searchInputFocused: Bool

    private var tabOptions: [MSnipSegmentOption<Tab>] {
        Tab.allCases.map { MSnipSegmentOption(id: $0, title: $0.title, symbol: $0.symbol) }
    }

    private var jsonSubModeOptions: [MSnipSegmentOption<JSONSubMode>] {
        JSONSubMode.allCases.map { MSnipSegmentOption(id: $0, title: $0.title, symbol: $0.symbol) }
    }

    private var encodingOptions: [MSnipSegmentOption<EncodingMode>] {
        EncodingMode.allCases.map {
            MSnipSegmentOption(id: $0, title: $0.title, localized: false)
        }
    }

    private var qrModuleOptions: [MSnipSegmentOption<QRCodeGenerator.ModuleStyle>] {
        QRCodeGenerator.ModuleStyle.allCases.map {
            MSnipSegmentOption(id: $0, title: $0.title)
        }
    }

    private var qrEyeOptions: [MSnipSegmentOption<QRCodeGenerator.EyeStyle>] {
        QRCodeGenerator.EyeStyle.allCases.map {
            MSnipSegmentOption(id: $0, title: $0.title)
        }
    }

    private var qrCorrectionOptions: [MSnipSegmentOption<QRCodeGenerator.ErrorCorrection>] {
        QRCodeGenerator.ErrorCorrection.allCases.map {
            MSnipSegmentOption(id: $0, title: $0.label, localized: false)
        }
    }

    private var qrQuietZoneOptions: [MSnipSegmentOption<QRCodeGenerator.QuietZone>] {
        QRCodeGenerator.QuietZone.allCases.map {
            MSnipSegmentOption(id: $0, title: $0.title)
        }
    }

    private var qrSizeOptions: [MSnipSegmentOption<QRCodeGenerator.ExportSize>] {
        QRCodeGenerator.ExportSize.allCases.map {
            MSnipSegmentOption(id: $0, title: $0.label, localized: false)
        }
    }

    private var qrRenderKey: String {
        [
            qrInput,
            qrErrorCorrection.rawValue,
            qrModuleStyle.rawValue,
            qrEyeStyle.rawValue,
            qrForegroundHex,
            qrBackgroundHex,
            String(qrQuietZone.rawValue),
            String(qrExportSize.rawValue),
            String(qrLogoPNGData?.count ?? 0),
            qrCaption
        ].joined(separator: "\u{1F}")
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Palette.line).frame(height: 1)
            switch tab {
            case .json: jsonPane
            case .encoding: encodingPane
            case .qrcode: qrCodePane
            case .pdf: PDFToolboxView(model: model)
            case .watermark: ImageWatermarkView(model: model)
            case .codeConvert: CodeConverterView(model: model, onCopySuccess: onCopySuccess)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 760, minHeight: 500)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .animation(nil, value: tab)
        .onChange(of: model.requestedToolboxTab, initial: true) { _, requested in
            guard let requested, let target = Tab(rawValue: requested) else { return }
            tab = target
            model.requestedToolboxTab = nil
        }
        .onChange(of: tab) { _, _ in
            ToolboxPanel.dismissColorPanelIfVisible()
        }
        .onDisappear {
            ToolboxPanel.dismissColorPanelIfVisible()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toolboxFindRequested)) { _ in
            openSearch()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toolboxFindNextRequested)) { _ in
            guard tab == .json else { return }
            if !isSearchVisible { openSearch() }
            else { stepSearchMatch(forward: true) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toolboxFindPrevRequested)) { _ in
            guard tab == .json else { return }
            if !isSearchVisible { openSearch() }
            else { stepSearchMatch(forward: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toolboxEscapeRequested)) { _ in
            if tab == .json && isSearchVisible {
                closeSearch()
            }
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            headerRow(showsButtonLabels: true)
            headerRow(showsButtonLabels: false)
        }
        .padding(.trailing, 18)
        .frame(height: 50)
        .background(Palette.barBg)
        .alignWindowTrafficLights(headerHeight: 50, leadingInset: 18)
    }

    private func headerRow(showsButtonLabels: Bool) -> some View {
        HStack(spacing: showsButtonLabels ? 10 : 8) {
            HStack(spacing: 8) {
                Image(systemName: "wrench.and.screwdriver")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 26, height: 26)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                Text("工具箱")
                    .font(.system(size: 14.5, weight: .bold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.leading, 86)

            Spacer(minLength: showsButtonLabels ? 14 : 8)

            MSnipSegmentedControl(options: tabOptions, selection: $tab, compact: true)

            MSnipThemeToggleButton(model: model, showsLabel: showsButtonLabels)
        }
    }

    // MARK: - JSON

    private var jsonPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                MSnipSegmentedControl(options: jsonSubModeOptions, selection: $jsonSubMode, compact: true)
                Spacer(minLength: 8)
                if jsonSubMode == .editor {
                    Button {
                        runAIRepairJSON()
                    } label: {
                        if isRepairingJSON {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.small)
                                Text(L("修复中…"))
                            }
                        } else {
                            Label(L("AI 修复 JSON"), systemImage: "sparkles")
                        }
                    }
                    .buttonStyle(ToolboxSecondaryAccentStyle())
                    .disabled(jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isRepairingJSON)
                    .help(L("使用已配置的 AI 自动修复缺少引号、尾随逗号、注释等 JSON 语法错误"))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            .background(Palette.barBg)
            Rectangle().fill(Palette.line).frame(height: 1)

            if jsonSubMode == .editor {
                toolbar
                Rectangle().fill(Palette.line).frame(height: 1)
                ZStack(alignment: .topTrailing) {
                JSONCodeEditor(
                    text: Binding(get: { jsonText }, set: { value in
                        jsonText = value
                        jsonStatus = nil
                        jsonStatusIsError = false
                    }),
                    appearanceMode: model.appearanceMode,
                    searchMatches: isSearchVisible ? searchMatches : [],
                    activeMatchIndex: isSearchVisible ? currentMatchIndex : nil,
                    scrollSerial: searchScrollSerial,
                    focusEditorSerial: focusEditorSerial,
                    onSelectionChange: { cursor, snippet in
                        editorCursorLocation = cursor
                        selectedEditorSnippet = snippet
                    }
                )
                .background(Palette.panel)
                .accessibilityLabel("JSON 输入")
                .overlay(alignment: .topLeading) {
                    if jsonText.isEmpty {
                        Text(L("粘贴 JSON 后点击格式化"))
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                            .padding(.leading, 64)
                            .padding(.top, 11)
                            .allowsHitTesting(false)
                    }
                }

                if isSearchVisible {
                    jsonSearchBar
                        .padding(.top, 10)
                        .padding(.trailing, 18)
                        .transition(.opacity)
                }
            }
                Rectangle().fill(Palette.line).frame(height: 1)
                statusBar
            } else {
                diffSubPane
            }
        }
        .onChange(of: jsonText) { _, _ in
            if isSearchVisible {
                recomputeSearchMatches(jumpToNearest: false)
            }
        }
        .onChange(of: searchQuery) { _, _ in
            recomputeSearchMatches(jumpToNearest: true)
        }
        .onChange(of: searchMatchCase) { _, _ in
            recomputeSearchMatches(jumpToNearest: true)
        }
        .task(id: jsonText) {
            let input = jsonText
            guard !input.isEmpty, jsonStatus == nil else { return }
            do { try await Task.sleep(for: .milliseconds(230)) } catch { return }
            let error = await Task.detached(priority: .utility) { () -> String? in
                do { _ = try JSONTool.parse(input); return nil }
                catch { return error.localizedDescription }
            }.value
            guard !Task.isCancelled, input == jsonText, jsonStatus == nil else { return }
            jsonStatusIsError = error != nil
            jsonStatus = error ?? L("JSON 有效")
        }
    }

    private var diffSubPane: some View {
        let summary = TextDiffTool.diff(
            left: diffLeft,
            right: diffRight,
            ignoreWhitespace: diffIgnoreWhitespace
        )
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    normalizeDiffJSON()
                } label: {
                    Label(L("格式化 JSON 后比对"), systemImage: "wand.and.stars")
                }
                .buttonStyle(ToolboxChipStyle())
                .disabled(diffLeft.isEmpty && diffRight.isEmpty)

                Button {
                    diffIgnoreWhitespace.toggle()
                } label: {
                    Label(L("忽略空白"), systemImage: diffIgnoreWhitespace ? "checkmark.square.fill" : "square")
                }
                .buttonStyle(ToolboxChipStyle(active: diffIgnoreWhitespace))

                Button {
                    let tmp = diffLeft
                    diffLeft = diffRight
                    diffRight = tmp
                    diffStatus = L("已交换左右内容")
                } label: {
                    Label(L("交换两侧"), systemImage: "arrow.left.arrow.right")
                }
                .buttonStyle(ToolboxChipStyle())
                .disabled(diffLeft.isEmpty && diffRight.isEmpty)

                Button {
                    diffLeft = ""
                    diffRight = ""
                    diffStatus = nil
                } label: {
                    Label(L("清空"), systemImage: "xmark")
                }
                .buttonStyle(ToolboxChipStyle())
                .disabled(diffLeft.isEmpty && diffRight.isEmpty)

                Spacer(minLength: 8)

                if !diffLeft.isEmpty || !diffRight.isEmpty {
                    HStack(spacing: 8) {
                        Text("+\(summary.addedCount)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.success)
                        Text("-\(summary.removedCount)")
                            .font(.system(size: 11, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.danger)
                        Text("\(L("相同")) \(summary.unchangedCount)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Palette.muted)
                    }
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 42)
            .background(Palette.panel)

            Rectangle().fill(Palette.line).frame(height: 1)

            VSplitView {
                HStack(spacing: 0) {
                    diffInputColumn(title: L("左侧原文（基准）"), text: $diffLeft)
                    Rectangle().fill(Palette.line).frame(width: 1)
                    diffInputColumn(title: L("右侧文本（对比）"), text: $diffRight)
                }
                .frame(minHeight: 150)

                VStack(spacing: 0) {
                    HStack {
                        Text(L("差异结果"))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                        Spacer()
                        if !diffLeft.isEmpty || !diffRight.isEmpty {
                            Text(summary.hasDifferences ? L("发现差异") : L("两侧完全一致"))
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(summary.hasDifferences ? Palette.accent : Palette.success)
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Palette.barBg)

                    Rectangle().fill(Palette.line).frame(height: 1)

                    if summary.lines.isEmpty {
                        VStack(spacing: 6) {
                            Text(L("在上方左右两栏粘贴代码、JSON 或文本即可实时逐行比对"))
                                .font(.system(size: 12))
                                .foregroundStyle(Palette.muted)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Palette.panel)
                    } else {
                        ScrollView([.vertical, .horizontal]) {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(summary.lines) { line in
                                    diffRow(line)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4)
                        }
                        .background(Palette.panel)
                    }
                }
                .frame(minHeight: 150)
            }

            Rectangle().fill(Palette.line).frame(height: 1)

            HStack(spacing: 8) {
                Image(systemName: summary.hasDifferences ? "arrow.left.arrow.right.circle" : "checkmark.circle")
                    .foregroundStyle(summary.hasDifferences ? Palette.accent : Palette.success)
                Text(diffStatus ?? (diffLeft.isEmpty && diffRight.isEmpty
                    ? L("支持 JSON、代码与任意纯文本逐行对比")
                    : (summary.hasDifferences
                        ? "\(L("新增")) \(summary.addedCount) \(L("行"))，\(L("删除")) \(summary.removedCount) \(L("行"))"
                        : L("两侧内容一致"))))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
                Spacer()
            }
            .padding(.horizontal, 16)
            .frame(height: 34)
            .background(Palette.barBg)
        }
    }

    private func diffInputColumn(title: String, text: Binding<String>) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                Spacer()
                Button {
                    if let str = NSPasteboard.general.string(forType: .string) {
                        text.wrappedValue = str
                        diffStatus = nil
                    }
                } label: {
                    Label(L("粘贴"), systemImage: "doc.on.clipboard")
                        .font(.system(size: 10.5))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.accent)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Palette.barBg)

            Rectangle().fill(Palette.line).frame(height: 1)

            TextEditor(text: text)
                .font(.system(size: 12, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Palette.panel)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func diffRow(_ line: TextDiffLine) -> some View {
        let bg: Color
        let sign: String
        let signColor: Color
        switch line.kind {
        case .unchanged:
            bg = .clear
            sign = " "
            signColor = Palette.muted
        case .added:
            bg = Palette.success.opacity(0.13)
            sign = "+"
            signColor = Palette.success
        case .removed:
            bg = Palette.danger.opacity(0.13)
            sign = "-"
            signColor = Palette.danger
        }

        return HStack(alignment: .top, spacing: 0) {
            Text(line.leftLineNumber.map(String.init) ?? "")
                .frame(width: 38, alignment: .trailing)
                .foregroundStyle(Palette.muted)
            Text(line.rightLineNumber.map(String.init) ?? "")
                .frame(width: 38, alignment: .trailing)
                .foregroundStyle(Palette.muted)
                .padding(.trailing, 8)
            Text(sign)
                .fontWeight(.bold)
                .foregroundStyle(signColor)
                .frame(width: 16, alignment: .center)
            Text(line.text.isEmpty ? " " : line.text)
                .foregroundStyle(Palette.ink)
                .textSelection(.enabled)
            Spacer(minLength: 16)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 2)
        .padding(.horizontal, 8)
        .background(bg)
    }

    private func normalizeDiffJSON() {
        var formattedCount = 0
        if !diffLeft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let formatted = try? JSONTool.reorder(diffLeft, ascending: true) {
            diffLeft = formatted
            formattedCount += 1
        }
        if !diffRight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let formatted = try? JSONTool.reorder(diffRight, ascending: true) {
            diffRight = formatted
            formattedCount += 1
        }
        diffStatus = formattedCount > 0
            ? L("已按字段升序格式化 JSON 并更新比对")
            : L("内容不是标准 JSON，已按纯文本逐行比对")
    }

    private func runAIRepairJSON() {
        let source = jsonText
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let cfg = model.aiConfiguration
        let key = model.aiAPIKey
        isRepairingJSON = true
        jsonStatusIsError = false
        jsonStatus = L("正在修复 JSON…")
        Task {
            do {
                let repaired = try await CodeConverterService.repairJSON(
                    source,
                    configuration: cfg,
                    apiKey: key
                )
                await MainActor.run {
                    isRepairingJSON = false
                    setJSON(repaired, status: "JSON 修复完成")
                }
            } catch {
                await MainActor.run {
                    isRepairingJSON = false
                    fail(error)
                }
            }
        }
    }

    private var toolbar: some View {
        // Text labels only fit the narrowest window in Chinese (797 pt of 820 pt),
        // so longer languages fall back to icons instead of being clipped.
        ViewThatFits(in: .horizontal) {
            toolbarRow(showsText: true)
            toolbarRow(showsText: false)
        }
        .frame(height: 44)
        .background(Palette.barBg)
    }

    private func toolbarRow(showsText: Bool) -> some View {
        HStack(spacing: 5) {
            toolButton("格式化", symbol: "wand.and.stars", showsText: showsText) { transform { try JSONTool.format($0) } }
            toolButton("压缩", symbol: "arrow.down.right.and.arrow.up.left", showsText: showsText) { transform { try JSONTool.minify($0) } }
            toolButton("字段升序", symbol: "arrow.up", label: "升序", showsText: showsText) {
                transform { try JSONTool.reorder($0, ascending: true) }
            }
            toolButton("字段降序", symbol: "arrow.down", label: "降序", showsText: showsText) {
                transform { try JSONTool.reorder($0, ascending: false) }
            }
            toolButton("转义", symbol: "chevron.left.forwardslash.chevron.right", showsText: showsText) {
                let escaped = JSONTool.escape(jsonText)
                setJSON(escaped, status: "已转义")
            }
            toolButton("去转义", symbol: "quote.closing", showsText: showsText) {
                do {
                    setJSON(try JSONTool.unescape(jsonText), status: "已去转义")
                } catch {
                    fail(error)
                }
            }
            toolButton("删除注释", symbol: "textformat", label: "去注释", showsText: showsText) {
                setJSON(JSONTool.stripComments(jsonText), status: "已删除注释")
            }
            Spacer(minLength: 8)
            toolButton("搜索", symbol: "magnifyingglass", showsText: showsText, active: isSearchVisible) {
                if isSearchVisible {
                    closeSearch()
                } else {
                    openSearch()
                }
            }

            toolButton("复制", symbol: "doc.on.doc", showsText: showsText) {
                copyAndClose(jsonText)
            }
            toolButton("清空", symbol: "xmark", showsText: showsText) {
                jsonText = ""
                jsonStatus = nil
                jsonStatusIsError = false
                searchMatches = []
                currentMatchIndex = 0
            }
            toolButton("下载", symbol: "square.and.arrow.down", showsText: showsText) { saveJSON() }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
    }

    private var jsonSearchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Palette.accent)

            TextField(L("搜索 JSON 内容…"), text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .frame(minWidth: 148, maxWidth: 190)
                .focused($searchInputFocused)
                .onSubmit {
                    let shift = NSEvent.modifierFlags.contains(.shift)
                    stepSearchMatch(forward: !shift)
                }
                .onKeyPress(.upArrow) {
                    stepSearchMatch(forward: false)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    stepSearchMatch(forward: true)
                    return .handled
                }
                .onExitCommand {
                    closeSearch()
                }

            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                    searchInputFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("清除搜索"))
            }

            Button {
                searchMatchCase.toggle()
            } label: {
                Text("Aa")
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(searchMatchCase ? Palette.accent : Palette.muted)
                    .frame(width: 24, height: 22)
                    .background(
                        searchMatchCase ? Palette.accentSoft : Palette.controlBg,
                        in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(searchMatchCase ? Palette.accent.opacity(0.45) : Palette.line)
                    }
            }
            .buttonStyle(.plain)
            .help(L("区分大小写"))

            Text(searchCountLabel)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(!searchQuery.isEmpty && searchMatches.isEmpty ? Palette.danger : Palette.muted)
                .frame(minWidth: 44, alignment: .center)

            Rectangle()
                .fill(Palette.line)
                .frame(width: 1, height: 16)

            Button {
                stepSearchMatch(forward: false)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(searchMatches.isEmpty ? Palette.muted.opacity(0.4) : Palette.ink)
            .disabled(searchMatches.isEmpty)
            .help("\(L("上一个")) (⇧↩ / ⇧⌘G)")

            Button {
                stepSearchMatch(forward: true)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(searchMatches.isEmpty ? Palette.muted.opacity(0.4) : Palette.ink)
            .disabled(searchMatches.isEmpty)
            .help("\(L("下一个")) (↩ / ⌘G)")

            Button {
                closeSearch()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Palette.muted)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(L("关闭搜索")) (Esc)")
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background { PorcelainBarBackground(cornerRadius: 9, shadowRadius: 10, shadowY: 4) }
    }

    private var searchCountLabel: String {
        guard !searchQuery.isEmpty else { return "0/0" }
        guard !searchMatches.isEmpty else { return L("无结果") }
        let safeIndex = min(max(currentMatchIndex, 0), searchMatches.count - 1)
        return "\(safeIndex + 1)/\(searchMatches.count)"
    }

    private func openSearch() {
        if tab != .json {
            tab = .json
        }
        if jsonSubMode != .editor {
            jsonSubMode = .editor
        }
        let candidate = selectedEditorSnippet.trimmingCharacters(in: .whitespacesAndNewlines)
        if !candidate.isEmpty, !candidate.contains("\n"), candidate.count <= 80 {
            searchQuery = candidate
        }
        isSearchVisible = true
        recomputeSearchMatches(jumpToNearest: true)
        searchInputFocused = false
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(30))
            searchInputFocused = true
            try? await Task.sleep(for: .milliseconds(15))
            if let fieldEditor = NSApp.keyWindow?.firstResponder as? NSTextView {
                fieldEditor.selectAll(nil)
            }
        }
    }

    private func closeSearch() {
        isSearchVisible = false
        searchInputFocused = false
        focusEditorSerial += 1
    }

    private func recomputeSearchMatches(jumpToNearest: Bool) {
        let matches = JSONSearchEngine.findMatches(
            in: jsonText,
            query: searchQuery,
            matchCase: searchMatchCase
        )
        searchMatches = matches
        guard !matches.isEmpty else {
            currentMatchIndex = 0
            return
        }
        if jumpToNearest {
            currentMatchIndex = JSONSearchEngine.initialMatchIndex(
                matches: matches,
                anchorLocation: editorCursorLocation
            )
            searchScrollSerial += 1
        } else if currentMatchIndex >= matches.count {
            currentMatchIndex = max(0, matches.count - 1)
        }
    }

    private func stepSearchMatch(forward: Bool) {
        guard !searchMatches.isEmpty else { return }
        currentMatchIndex = JSONSearchEngine.stepIndex(
            current: currentMatchIndex,
            count: searchMatches.count,
            forward: forward
        )
        searchScrollSerial += 1
    }

    private var statusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: jsonStatus == nil ? "ellipsis.circle" : jsonStatusIsError ? "exclamationmark.circle" : "checkmark.circle")
                .foregroundStyle(jsonStatus == nil ? Palette.muted : jsonStatusIsError ? Palette.danger : Palette.success)
            Text(jsonStatus ?? (jsonText.isEmpty ? L("等待输入") : "…"))
                .font(.system(size: 11))
                .foregroundStyle(jsonStatusIsError ? Palette.danger : Palette.muted)
            Spacer()
            Text("\(jsonText.count) \(L("字符"))")
                .font(.system(size: 10)).foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(Palette.barBg)
    }

    // MARK: - Encoding

    private func encodingToolbarRow(showsLabels: Bool) -> some View {
        HStack(spacing: showsLabels ? 8 : 6) {
            MSnipSegmentedControl(
                options: encodingOptions,
                selection: Binding(
                    get: { encodingMode },
                    set: { mode in
                        guard encodingMode != mode else { return }
                        encodingMode = mode
                        encodingOutput = ""
                        encodingError = nil
                        encodingStatus = nil
                    }
                ),
                compact: true
            )

            Spacer(minLength: 8)
            Button {
                runEncoding(decoding: false)
            } label: {
                if showsLabels {
                    Label(L("编码"), systemImage: "arrow.right")
                } else {
                    Image(systemName: "arrow.right")
                }
            }
            .buttonStyle(ToolboxAccentStyle())
            .disabled(encodingInput.isEmpty)
            .help(L("编码"))

            Button {
                runEncoding(decoding: true)
            } label: {
                if showsLabels {
                    Label(L("解码"), systemImage: "arrow.left")
                } else {
                    Image(systemName: "arrow.left")
                }
            }
            .buttonStyle(ToolboxSecondaryAccentStyle())
            .disabled(encodingInput.isEmpty)
            .help(L("解码"))

            Button {
                swapEncoding()
            } label: {
                if showsLabels {
                    Label(L("交换"), systemImage: "arrow.left.arrow.right")
                } else {
                    Image(systemName: "arrow.left.arrow.right")
                }
            }
            .buttonStyle(ToolboxChipStyle())
            .disabled(encodingOutput.isEmpty)
            .help(L("交换"))

            Button {
                clearEncoding()
            } label: {
                if showsLabels {
                    Label(L("清空"), systemImage: "xmark")
                } else {
                    Image(systemName: "xmark")
                }
            }
            .buttonStyle(ToolboxChipStyle())
            .disabled(encodingInput.isEmpty && encodingOutput.isEmpty)
            .help(L("清空"))
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
    }

    private var encodingPane: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                encodingToolbarRow(showsLabels: true)
                encodingToolbarRow(showsLabels: false)
            }
            .frame(height: 48)
            .background(Palette.barBg)

            Rectangle().fill(Palette.line).frame(height: 1)

            HStack(spacing: 0) {
                encodingInputColumn
                Rectangle().fill(Palette.line).frame(width: 1)
                encodingOutputColumn
            }
            .frame(maxHeight: .infinity)

            Rectangle().fill(Palette.line).frame(height: 1)
            HStack(spacing: 8) {
                if let encodingError {
                    Image(systemName: "exclamationmark.circle")
                        .foregroundStyle(Palette.danger)
                    Text(encodingError).font(.system(size: 11)).foregroundStyle(Palette.danger)
                } else if let encodingStatus {
                    Image(systemName: "checkmark.circle")
                        .foregroundStyle(Palette.success)
                    Text(encodingStatus).font(.system(size: 11)).foregroundStyle(Palette.muted)
                } else {
                    Text("所有转换都在本机完成").font(.system(size: 11)).foregroundStyle(Palette.muted)
                }
                Spacer()
                Button("复制结果") {
                    copyAndClose(encodingOutput)
                }
                .buttonStyle(AccentButton())
                .disabled(encodingOutput.isEmpty)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(Palette.barBg)
        }
    }

    // MARK: - QR Code Generator (CaoLiao-inspired)

    private var qrTrimmedInput: String {
        qrInput.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var qrOptions: QRCodeGenerator.Options {
        QRCodeGenerator.Options(
            content: qrTrimmedInput,
            errorCorrection: qrErrorCorrection,
            moduleStyle: qrModuleStyle,
            eyeStyle: qrEyeStyle,
            foregroundHex: qrForegroundHex,
            backgroundHex: qrBackgroundHex,
            quietZoneModules: qrQuietZone.rawValue,
            exportSize: qrExportSize.rawValue,
            logo: qrLogoImage?.cgImageValue,
            logoPNGData: qrLogoPNGData,
            logoScale: 0.21,
            caption: qrCaption
        )
    }

    private var qrCodePane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                qrControlsColumn
                Rectangle().fill(Palette.line).frame(width: 1)
                qrPreviewColumn
            }
            .frame(maxHeight: .infinity)

            Rectangle().fill(Palette.line).frame(height: 1)
            qrStatusBar
        }
        .task(id: qrRenderKey) {
            await regenerateQRCode()
        }
    }

    private var qrControlsColumn: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                qrContentSection
                qrStyleSection
                qrDecorationSection
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Palette.background)
    }

    private var qrContentSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("链接或文本")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                if QRCodeTools.link(for: qrTrimmedInput) != nil {
                    Text("网址")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.success)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Palette.success.opacity(0.12), in: Capsule())
                } else if let suggested = QRCodeGenerator.normalizedURLSuggestion(for: qrInput) {
                    Button {
                        qrInput = suggested
                    } label: {
                        Text("补全 https://")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Palette.accent)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Palette.accentSoft, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                Spacer(minLength: 6)
                Button {
                    if let pasted = NSPasteboard.general.string(forType: .string) {
                        qrInput = pasted
                        qrStatus = nil
                        qrError = nil
                    }
                } label: {
                    Label(L("粘贴"), systemImage: "doc.on.clipboard")
                }
                .buttonStyle(ToolboxChipStyle())
                Button {
                    qrInput = ""
                    qrPreviewImage = nil
                    qrScanVerified = nil
                    qrStatus = nil
                    qrError = nil
                } label: {
                    Label(L("清空"), systemImage: "xmark")
                }
                .buttonStyle(ToolboxChipStyle())
                .disabled(qrInput.isEmpty)
            }

            PlaceholderTextEditor(
                text: $qrInput,
                placeholder: L("输入网址（如 https://...）或任意文本，实时生成二维码"),
                font: .monospacedSystemFont(ofSize: 12, weight: .regular),
                accessibilityLabel: "二维码内容"
            )
            .frame(height: 82)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Palette.line, lineWidth: 1)
            )
        }
    }

    private var qrStyleSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("外观样式")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.ink)

            VStack(alignment: .leading, spacing: 10) {
                qrSettingRow("码点样式") {
                    MSnipSegmentedControl(options: qrModuleOptions, selection: $qrModuleStyle, compact: true)
                }
                qrSettingRow("码眼样式") {
                    MSnipSegmentedControl(options: qrEyeOptions, selection: $qrEyeStyle, compact: true)
                }
                qrSettingRow("容错率") {
                    MSnipSegmentedControl(options: qrCorrectionOptions, selection: $qrErrorCorrection, compact: true)
                }
                qrSettingRow("颜色配色") {
                    HStack(spacing: 6) {
                        ForEach(QRCodeGenerator.colorPresets) { preset in
                            let active = qrForegroundHex.caseInsensitiveCompare(preset.foregroundHex) == .orderedSame
                                && qrBackgroundHex.caseInsensitiveCompare(preset.backgroundHex) == .orderedSame
                            Button {
                                qrForegroundHex = preset.foregroundHex
                                qrBackgroundHex = preset.backgroundHex
                            } label: {
                                Circle()
                                    .fill(Color(nsColor: NSColor(hex: preset.foregroundHex)))
                                    .frame(width: 18, height: 18)
                                    .overlay(
                                        Circle()
                                            .stroke(active ? Palette.accent : Palette.line, lineWidth: active ? 2 : 1)
                                            .padding(-2.5)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help(L(preset.title))
                        }
                        Spacer(minLength: 4)
                        ColorPicker("", selection: qrHexBinding($qrForegroundHex), supportsOpacity: false)
                            .labelsHidden()
                            .help(L("前景色"))
                        ColorPicker("", selection: qrHexBinding($qrBackgroundHex), supportsOpacity: false)
                            .labelsHidden()
                            .help(L("背景色"))
                    }
                }
                qrSettingRow("留白边距") {
                    MSnipSegmentedControl(options: qrQuietZoneOptions, selection: $qrQuietZone, compact: true)
                }
                qrSettingRow("导出尺寸") {
                    MSnipSegmentedControl(options: qrSizeOptions, selection: $qrExportSize, compact: true)
                }
            }
            .padding(12)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Palette.line, lineWidth: 1)
            )
        }
    }

    private var qrDecorationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Logo 与标注")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.ink)

            VStack(alignment: .leading, spacing: 10) {
                qrSettingRow("中心 Logo") {
                    HStack(spacing: 8) {
                        if let logo = qrLogoImage {
                            Image(nsImage: logo)
                                .resizable()
                                .scaledToFill()
                                .frame(width: 24, height: 24)
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .stroke(Palette.line, lineWidth: 1)
                                )
                        }
                        Button {
                            chooseQRLogo()
                        } label: {
                            Label(L(qrLogoImage == nil ? "上传 Logo" : "更换 Logo"), systemImage: "photo")
                        }
                        .buttonStyle(ToolboxChipStyle())
                        if qrLogoImage != nil {
                            Button {
                                qrLogoImage = nil
                                qrLogoPNGData = nil
                            } label: {
                                Label(L("移除"), systemImage: "trash")
                            }
                            .buttonStyle(ToolboxChipStyle())
                        }
                        Spacer(minLength: 0)
                    }
                }
                qrSettingRow("底部文字") {
                    TextField(L("可选，如：扫码查看详情"), text: $qrCaption)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .stroke(Palette.line, lineWidth: 1)
                        )
                }
            }
            .padding(12)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(Palette.line, lineWidth: 1)
            )
        }
    }

    private var qrPreviewColumn: some View {
        let contrast = QRCodeGenerator.contrastRatio(foregroundHex: qrForegroundHex, backgroundHex: qrBackgroundHex)
        return VStack(spacing: 14) {
            Spacer(minLength: 8)

            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Palette.panel)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Palette.line, lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.06), radius: 10, x: 0, y: 4)

                if let preview = qrPreviewImage {
                    Image(nsImage: preview)
                        .resizable()
                        .interpolation(qrModuleStyle == .square && qrLogoImage == nil ? .none : .high)
                        .scaledToFit()
                        .padding(14)
                } else {
                    VStack(spacing: 10) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(Palette.muted.opacity(0.55))
                        Text("输入链接或文本即可生成")
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.muted)
                            .multilineTextAlignment(.center)
                    }
                    .padding(20)
                }
            }
            .frame(width: 236, height: qrCaption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 236 : 262)

            if qrPreviewImage != nil {
                qrScannabilityBadge(contrast: contrast)
            }

            VStack(spacing: 8) {
                Button {
                    copyQRImage()
                } label: {
                    Label(L("复制二维码图片"), systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(AccentButton())
                .disabled(qrPreviewImage == nil)

                HStack(spacing: 8) {
                    Button {
                        saveQRPNG()
                    } label: {
                        Label(L("保存 PNG"), systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ToolboxChipStyle())
                    .disabled(qrPreviewImage == nil)

                    Button {
                        saveQRSVG()
                    } label: {
                        Label(L("导出 SVG"), systemImage: "chevron.left.forwardslash.chevron.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ToolboxChipStyle())
                    .disabled(qrPreviewImage == nil)
                }
            }
            .frame(width: 236)

            Spacer(minLength: 8)
        }
        .frame(width: 282)
        .frame(maxHeight: .infinity)
        .background(Palette.sage.opacity(0.45))
    }

    @ViewBuilder
    private func qrScannabilityBadge(contrast: Double) -> some View {
        if contrast < 3.0 {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5))
                Text("对比度偏低，建议加深前景色")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(Color.orange)
        } else if qrScanVerified == true {
            HStack(spacing: 5) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 10.5))
                Text("已校验 · 可正常扫码")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(Palette.success)
        } else if qrScanVerified == false {
            HStack(spacing: 5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5))
                Text("建议调高容错率或简化样式")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(Color.orange)
        }
    }

    private var qrStatusBar: some View {
        HStack(spacing: 8) {
            if let qrError {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(Palette.danger)
                Text(qrError).font(.system(size: 11)).foregroundStyle(Palette.danger)
            } else if let qrStatus {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(Palette.success)
                Text(qrStatus).font(.system(size: 11)).foregroundStyle(Palette.muted)
            } else {
                Text("本地生成，支持 PNG 与矢量 SVG 导出")
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
            }
            Spacer()
            Text("\(qrTrimmedInput.count) \(L("字符"))")
                .font(.system(size: 10))
                .foregroundStyle(Palette.muted)
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .background(Palette.barBg)
    }

    private func qrSettingRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(L(label))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 66, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private func qrHexBinding(_ hex: Binding<String>) -> Binding<Color> {
        Binding(
            get: { Color(nsColor: NSColor(hex: hex.wrappedValue)) },
            set: { newColor in
                let ns = NSColor(newColor).usingColorSpace(.sRGB) ?? NSColor(newColor)
                let r = Int((ns.redComponent * 255).rounded())
                let g = Int((ns.greenComponent * 255).rounded())
                let b = Int((ns.blueComponent * 255).rounded())
                hex.wrappedValue = String(format: "%02X%02X%02X", max(0, min(255, r)), max(0, min(255, g)), max(0, min(255, b)))
            }
        )
    }

    private func regenerateQRCode() async {
        let trimmed = qrTrimmedInput
        guard !trimmed.isEmpty else {
            qrPreviewImage = nil
            qrScanVerified = nil
            qrError = nil
            return
        }
        let options = qrOptions
        let result: (image: CGImage?, verified: Bool) = await Task.detached(priority: .userInitiated) {
            guard let cg = QRCodeGenerator.render(options: options) else { return (nil, false) }
            let decoded = QRCodeTools.codes(in: cg)
            return (cg, decoded.contains(trimmed))
        }.value
        guard !Task.isCancelled else { return }
        if let cg = result.image {
            qrPreviewImage = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            qrScanVerified = result.verified
            qrError = nil
        } else {
            qrPreviewImage = nil
            qrScanVerified = nil
            qrError = L("内容过长或无法生成二维码")
        }
    }

    private func chooseQRLogo() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif, .webP]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let image = NSImage(contentsOf: url),
              let png = image.pngData else { return }
        qrLogoImage = image
        qrLogoPNGData = png
        // Automatically raise error correction so a center logo remains scannable.
        if qrErrorCorrection != .high {
            qrErrorCorrection = .high
        }
        qrStatus = L("已添加中心 Logo（容错率已调至 H）")
        qrError = nil
    }

    private func copyQRImage() {
        guard let image = QRCodeGenerator.renderNSImage(options: qrOptions) else {
            qrError = L("生成二维码失败")
            return
        }
        do {
            try model.publishImage(image)
            qrStatus = L("已复制二维码图片")
            qrError = nil
            onCopySuccess()
        } catch {
            qrError = error.localizedDescription
        }
    }

    private func saveQRPNG() {
        guard let image = QRCodeGenerator.renderNSImage(options: qrOptions),
              let data = image.pngData else {
            qrError = L("生成二维码失败")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "NookBox-QRCode.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            qrStatus = L("已保存 PNG 二维码")
            qrError = nil
        } catch {
            qrError = error.localizedDescription
        }
    }

    private func saveQRSVG() {
        guard let svg = QRCodeGenerator.svg(options: qrOptions) else {
            qrError = L("生成 SVG 失败")
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.svg]
        panel.nameFieldStringValue = "NookBox-QRCode.svg"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try svg.write(to: url, atomically: true, encoding: .utf8)
            qrStatus = L("已导出矢量 SVG 二维码")
            qrError = nil
        } catch {
            qrError = error.localizedDescription
        }
    }

    private var encodingInputColumn: some View {
        VStack(spacing: 0) {
            Text("输入")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .frame(height: 34)
            PlaceholderTextEditor(
                text: $encodingInput,
                placeholder: L("粘贴或输入要编码或解码的内容"),
                font: .monospacedSystemFont(ofSize: 12.5, weight: .regular),
                accessibilityLabel: "编码输入"
            )
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Palette.panel)
                .onChange(of: encodingInput) { _, _ in
                    encodingOutput = ""
                    encodingError = nil
                    encodingStatus = nil
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var encodingOutputColumn: some View {
        VStack(spacing: 0) {
            Text("结果")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(Palette.muted)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .frame(height: 34)
            ScrollView {
                Text(encodingOutput.isEmpty ? L("结果将在这里显示") : encodingOutput)
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(encodingOutput.isEmpty ? Palette.muted : Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.sage.opacity(0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func runEncoding(decoding: Bool) {
        encodingError = nil
        encodingStatus = nil
        do {
            encodingOutput = try EncodingTool.convert(encodingInput,
                                                      mode: encodingMode,
                                                      decoding: decoding)
            encodingStatus = L(decoding ? "已解码" : "已编码")
        } catch {
            encodingOutput = ""
            encodingError = error.localizedDescription
        }
    }

    private func swapEncoding() {
        guard !encodingOutput.isEmpty else { return }
        encodingInput = encodingOutput
        encodingOutput = ""
        encodingError = nil
        encodingStatus = nil
    }

    private func clearEncoding() {
        encodingInput = ""
        encodingOutput = ""
        encodingError = nil
        encodingStatus = nil
    }

    // MARK: - Helpers

    private func toolButton(
        _ title: String,
        symbol: String,
        label: String? = nil,
        showsText: Bool = true,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            if showsText {
                Label(L(label ?? title), systemImage: symbol)
                    .font(.system(size: 11.5, weight: .medium))
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
            }
        }
        .buttonStyle(ToolboxChipStyle(active: active, fixedWidth: showsText ? nil : 30))
        .help(title == "搜索" ? "\(L(title)) (⌘F)" : L(title))
        .accessibilityLabel(Text(L(title)))
        .disabled(jsonText.isEmpty && title != "清空")
    }

    private func transform(_ operation: (String) throws -> String) {
        do {
            let result = try operation(jsonText)
            setJSON(result, status: "转换完成")
        } catch {
            fail(error)
        }
    }

    private func setJSON(_ value: String, status: String) {
        jsonText = value
        jsonStatus = L(status)
        jsonStatusIsError = false
    }

    private func fail(_ error: Error) {
        jsonStatus = error.localizedDescription
        jsonStatusIsError = true
    }

    private func copyAndClose(_ text: String) {
        guard !text.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            let message = L("无法写入系统剪贴板，请重试。")
            if tab == .json {
                jsonStatus = message
                jsonStatusIsError = true
            } else {
                encodingError = message
            }
            return
        }
        onCopySuccess()
    }

    private func saveJSON() {
        guard !jsonText.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "NookBox.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try jsonText.write(to: url, atomically: true, encoding: .utf8)
            jsonStatus = L("已保存")
            jsonStatusIsError = false
        } catch {
            fail(error)
        }
    }
}

// MARK: - Native Syntax-Highlighted JSON Code Editor

enum JSONEditorPalette {
    static let editorBackground = Palette.dynamicNSColor(
        light: NSColor.white,
        dark: NSColor(srgbRed: 0.098, green: 0.114, blue: 0.141, alpha: 1.0)
    )

    static let defaultInk = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.122, green: 0.137, blue: 0.157, alpha: 1.0),
        dark: NSColor(srgbRed: 0.902, green: 0.929, blue: 0.953, alpha: 1.0)
    )

    static let gutterBackground = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.988, green: 0.991, blue: 0.996, alpha: 1.0),
        dark: NSColor(srgbRed: 0.086, green: 0.100, blue: 0.125, alpha: 1.0)
    )

    static let gutterSeparator = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.890, green: 0.910, blue: 0.937, alpha: 1.0),
        dark: NSColor(srgbRed: 0.176, green: 0.204, blue: 0.251, alpha: 1.0)
    )

    static let gutterNumber = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.137, green: 0.471, blue: 0.576, alpha: 1.0),
        dark: NSColor(srgbRed: 0.451, green: 0.506, blue: 0.596, alpha: 1.0)
    )

    static let gutterActiveNumber = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.059, green: 0.090, blue: 0.165, alpha: 1.0),
        dark: NSColor(srgbRed: 0.949, green: 0.965, blue: 0.988, alpha: 1.0)
    )

    static let gutterActiveFill = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.949, green: 0.965, blue: 0.988, alpha: 1.0),
        dark: NSColor(srgbRed: 0.153, green: 0.180, blue: 0.227, alpha: 1.0)
    )

    static let gutterActiveBorder = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.800, green: 0.839, blue: 0.898, alpha: 1.0),
        dark: NSColor(srgbRed: 0.255, green: 0.298, blue: 0.369, alpha: 1.0)
    )

    static let activeLineBackground = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.047, green: 0.431, blue: 0.953, alpha: 0.036),
        dark: NSColor(srgbRed: 0.345, green: 0.651, blue: 1.000, alpha: 0.065)
    )

    static let indentGuide = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.392, green: 0.455, blue: 0.545, alpha: 0.32),
        dark: NSColor(srgbRed: 0.580, green: 0.639, blue: 0.722, alpha: 0.24)
    )

    static let braceColor = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.086, green: 0.278, blue: 0.839, alpha: 1.0),
        dark: NSColor(srgbRed: 0.498, green: 0.729, blue: 1.000, alpha: 1.0)
    )

    static let keyColor = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.639, green: 0.082, blue: 0.082, alpha: 1.0),
        dark: NSColor(srgbRed: 1.000, green: 0.482, blue: 0.447, alpha: 1.0)
    )

    static let stringColor = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.016, green: 0.318, blue: 0.647, alpha: 1.0),
        dark: NSColor(srgbRed: 0.475, green: 0.753, blue: 1.000, alpha: 1.0)
    )

    static let numberColor = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.035, green: 0.525, blue: 0.345, alpha: 1.0),
        dark: NSColor(srgbRed: 0.337, green: 0.827, blue: 0.392, alpha: 1.0)
    )

    static let booleanColor = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.427, green: 0.157, blue: 0.851, alpha: 1.0),
        dark: NSColor(srgbRed: 0.824, green: 0.659, blue: 1.000, alpha: 1.0)
    )

    static let nullColor = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.486, green: 0.227, blue: 0.929, alpha: 1.0),
        dark: NSColor(srgbRed: 0.753, green: 0.518, blue: 0.988, alpha: 1.0)
    )

    static let commentColor = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.416, green: 0.451, blue: 0.490, alpha: 1.0),
        dark: NSColor(srgbRed: 0.545, green: 0.580, blue: 0.620, alpha: 1.0)
    )

    static let searchMatchBackground = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.992, green: 0.902, blue: 0.541, alpha: 0.85),
        dark: NSColor(srgbRed: 0.722, green: 0.502, blue: 0.059, alpha: 0.45)
    )

    static let searchActiveBackground = Palette.dynamicNSColor(
        light: NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 0.88),
        dark: NSColor(srgbRed: 0.961, green: 0.620, blue: 0.043, alpha: 0.88)
    )

    static let searchActiveForeground = NSColor(srgbRed: 0.059, green: 0.075, blue: 0.106, alpha: 1.0)

    static func color(for kind: JSONTokenKind) -> NSColor {
        switch kind {
        case .brace: return braceColor
        case .delimiter: return defaultInk
        case .key: return keyColor
        case .string: return stringColor
        case .number: return numberColor
        case .boolean: return booleanColor
        case .null: return nullColor
        case .comment: return commentColor
        }
    }
}

final class JSONCodeTextView: NSTextView {
    static let editorFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
    static let lineHeight: CGFloat = 21

    var indentUnitSpaces: Int = 2

    static var editorParagraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = lineHeight
        style.maximumLineHeight = lineHeight
        return style
    }

    override func insertTab(_ sender: Any?) {
        insertText(String(repeating: " ", count: indentUnitSpaces), replacementRange: selectedRange())
    }

    override func complete(_ sender: Any?) {
        NotificationCenter.default.post(name: .toolboxEscapeRequested, object: window)
    }

    override func changeColor(_ sender: Any?) {}
    override func changeAttributes(_ sender: Any?) {}

    override func cancelOperation(_ sender: Any?) {
        NotificationCenter.default.post(name: .toolboxEscapeRequested, object: window)
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard let layoutManager = layoutManager,
              let textContainer = textContainer else { return }

        let nsString = string as NSString
        let totalLength = nsString.length
        let origin = textContainerOrigin

        // 1. Subtle active-line band when there is no multi-char selection
        let sel = selectedRange()
        if sel.length == 0, totalLength > 0 {
            let clampedLoc = min(sel.location, totalLength)
            if clampedLoc == totalLength, nsString.character(at: totalLength - 1) == 0x0A {
                let extra = layoutManager.extraLineFragmentRect
                if !extra.isEmpty {
                    let band = NSRect(x: bounds.minX, y: origin.y + extra.minY, width: bounds.width, height: extra.height)
                    JSONEditorPalette.activeLineBackground.setFill()
                    band.fill()
                }
            } else {
                let charIndex = min(clampedLoc, max(totalLength - 1, 0))
                let lineRange = nsString.lineRange(for: NSRange(location: charIndex, length: 0))
                let glyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
                let blockRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
                let band = NSRect(x: bounds.minX, y: origin.y + blockRect.minY, width: bounds.width, height: max(blockRect.height, Self.lineHeight))
                JSONEditorPalette.activeLineBackground.setFill()
                band.fill()
            }
        }

        // 2. Crisp vertical indent guide lines inside { ... } and [ ... ]
        guard totalLength > 0 else { return }
        let spaceAdvance = (" " as NSString).size(withAttributes: [.font: Self.editorFont]).width
        let unitWidth = spaceAdvance * CGFloat(max(indentUnitSpaces, 2))
        guard unitWidth > 2 else { return }

        let visibleInContainer = rect.offsetBy(dx: -origin.x, dy: -origin.y)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleInContainer, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)

        JSONEditorPalette.indentGuide.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 1.0

        var lineStart = nsString.lineRange(for: NSRange(location: charRange.location, length: 0)).location
        let endLimit = NSMaxRange(charRange)
        let baseX = origin.x + textContainer.lineFragmentPadding

        while lineStart < endLimit && lineStart < totalLength {
            let lineRange = nsString.lineRange(for: NSRange(location: lineStart, length: 0))
            var leadingSpaces = 0
            var cursor = lineRange.location
            let lineMax = NSMaxRange(lineRange)
            while cursor < lineMax {
                let ch = nsString.character(at: cursor)
                if ch == 0x20 { leadingSpaces += 1; cursor += 1 }
                else if ch == 0x09 { leadingSpaces += indentUnitSpaces; cursor += 1 }
                else { break }
            }
            let guideCount = leadingSpaces / max(indentUnitSpaces, 2)
            if guideCount > 0 {
                let glyphIdx = layoutManager.glyphIndexForCharacter(at: lineRange.location)
                let fragRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIdx, effectiveRange: nil, withoutAdditionalLayout: true)
                for level in 0..<guideCount {
                    let x = (baseX + 3.0 + CGFloat(level) * unitWidth).rounded(.down) + 0.5
                    path.move(to: NSPoint(x: x, y: origin.y + fragRect.minY))
                    path.line(to: NSPoint(x: x, y: origin.y + fragRect.maxY))
                }
            }
            let nextStart = NSMaxRange(lineRange)
            if nextStart <= lineStart { break }
            lineStart = nextStart
        }
        path.stroke()
    }
}

final class JSONLineNumberRulerView: NSRulerView {
    weak var editorTextView: JSONCodeTextView?

    override var isFlipped: Bool { true }

    init(scrollView: NSScrollView, textView: JSONCodeTextView) {
        self.editorTextView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        self.clientView = textView
        self.ruleThickness = 48
    }

    required init(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        JSONEditorPalette.gutterBackground.setFill()
        bounds.fill()

        JSONEditorPalette.gutterSeparator.setFill()
        NSRect(x: bounds.maxX - 1, y: bounds.minY, width: 1, height: bounds.height).fill()

        guard let textView = editorTextView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else { return }

        let nsString = textView.string as NSString
        let totalLength = nsString.length
        let relativePoint = convert(NSPoint.zero, from: textView)
        let insetY = textView.textContainerOrigin.y

        let regularFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        let activeFont = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)

        if totalLength == 0 {
            drawLineNumber(
                1,
                y: relativePoint.y + insetY,
                height: JSONCodeTextView.lineHeight,
                active: true,
                regularFont: regularFont,
                activeFont: activeFont
            )
            return
        }

        let selectedLoc = min(textView.selectedRange().location, totalLength)
        let activeLineStart: Int
        let onTrailingEmptyLine = selectedLoc == totalLength && nsString.character(at: totalLength - 1) == 0x0A
        if onTrailingEmptyLine {
            activeLineStart = totalLength
        } else {
            activeLineStart = nsString.lineRange(for: NSRange(location: min(selectedLoc, totalLength - 1), length: 0)).location
        }

        let visibleRect = textView.visibleRect.offsetBy(
            dx: -textView.textContainerOrigin.x,
            dy: -textView.textContainerOrigin.y
        )
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let visibleCharRange = layoutManager.characterRange(forGlyphRange: visibleGlyphRange, actualGlyphRange: nil)

        // Count logical lines up to visibleCharRange.location
        var lineNumber = 1
        var scanIndex = 0
        let firstVisibleLineStart = nsString.lineRange(for: NSRange(location: visibleCharRange.location, length: 0)).location
        while scanIndex < firstVisibleLineStart {
            let r = nsString.lineRange(for: NSRange(location: scanIndex, length: 0))
            lineNumber += 1
            let next = NSMaxRange(r)
            if next <= scanIndex { break }
            scanIndex = next
        }

        var lineStart = firstVisibleLineStart
        let visibleEnd = NSMaxRange(visibleCharRange)
        while lineStart < totalLength && lineStart <= visibleEnd {
            let lineRange = nsString.lineRange(for: NSRange(location: lineStart, length: 0))
            if lineStart < totalLength {
                let glyphIndex = layoutManager.glyphIndexForCharacter(at: lineRange.location)
                let fragRect = layoutManager.lineFragmentRect(forGlyphAt: glyphIndex, effectiveRange: nil, withoutAdditionalLayout: true)
                let y = relativePoint.y + insetY + fragRect.minY
                let isActive = !onTrailingEmptyLine && lineRange.location == activeLineStart
                drawLineNumber(
                    lineNumber,
                    y: y,
                    height: fragRect.height,
                    active: isActive,
                    regularFont: regularFont,
                    activeFont: activeFont
                )
            }
            lineNumber += 1
            let next = NSMaxRange(lineRange)
            if next <= lineStart { break }
            lineStart = next
        }

        if nsString.character(at: totalLength - 1) == 0x0A {
            let extra = layoutManager.extraLineFragmentRect
            if !extra.isEmpty {
                let y = relativePoint.y + insetY + extra.minY
                if y <= bounds.maxY && y + extra.height >= bounds.minY {
                    drawLineNumber(
                        lineNumber,
                        y: y,
                        height: extra.height,
                        active: onTrailingEmptyLine,
                        regularFont: regularFont,
                        activeFont: activeFont
                    )
                }
            }
        }

        let neededThickness: CGFloat = lineNumber >= 10000 ? 60 : lineNumber >= 1000 ? 54 : 48
        if abs(ruleThickness - neededThickness) > 0.5 {
            ruleThickness = neededThickness
        }
    }

    private func drawLineNumber(_ number: Int,
                                y: CGFloat,
                                height: CGFloat,
                                active: Bool,
                                regularFont: NSFont,
                                activeFont: NSFont) {
        if active {
            let cellRect = NSRect(x: 2.5, y: y + 0.5, width: bounds.width - 6, height: max(height - 1, 18))
            let cellPath = NSBezierPath(roundedRect: cellRect, xRadius: 3, yRadius: 3)
            JSONEditorPalette.gutterActiveFill.setFill()
            cellPath.fill()
            JSONEditorPalette.gutterActiveBorder.setStroke()
            cellPath.lineWidth = 1
            cellPath.stroke()
        }

        let label = "\(number)" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: active ? activeFont : regularFont,
            .foregroundColor: active ? JSONEditorPalette.gutterActiveNumber : JSONEditorPalette.gutterNumber
        ]
        let size = label.size(withAttributes: attrs)
        let drawX = max(6, bounds.width - 13 - size.width)
        let drawY = y + (height - size.height) / 2
        label.draw(at: NSPoint(x: drawX, y: drawY), withAttributes: attrs)
    }
}

struct JSONCodeEditor: NSViewRepresentable {
    @Binding var text: String
    let appearanceMode: AppAppearanceMode
    let searchMatches: [NSRange]
    let activeMatchIndex: Int?
    let scrollSerial: Int
    let focusEditorSerial: Int
    let onSelectionChange: (_ cursorLocation: Int, _ selectedSnippet: String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        // The ruler is a direct subview of the scroll view, outside the clipping
        // clip view, so the scroll view itself has to clip.
        scrollView.clipsToBounds = true
        scrollView.appearance = appearanceMode.nsAppearance
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        scrollView.backgroundColor = JSONEditorPalette.editorBackground

        let contentSize = scrollView.contentSize
        let textStorage = NSTextStorage()
        let layoutManager = NSLayoutManager()
        textStorage.addLayoutManager(layoutManager)

        let textContainer = NSTextContainer(containerSize: NSSize(width: contentSize.width, height: .greatestFiniteMagnitude))
        textContainer.widthTracksTextView = true
        textContainer.lineFragmentPadding = 8
        layoutManager.addTextContainer(textContainer)

        let textView = JSONCodeTextView(frame: NSRect(origin: .zero, size: contentSize), textContainer: textContainer)
        textView.minSize = NSSize(width: 0, height: contentSize.height)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindBar = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.font = JSONCodeTextView.editorFont
        textView.defaultParagraphStyle = JSONCodeTextView.editorParagraphStyle
        textView.textColor = JSONEditorPalette.defaultInk
        textView.insertionPointColor = Palette.dynamicNSColor(
            light: NSColor(srgbRed: 0.047, green: 0.431, blue: 0.953, alpha: 1.0),
            dark: NSColor(srgbRed: 0.345, green: 0.651, blue: 1.000, alpha: 1.0)
        )
        textView.backgroundColor = JSONEditorPalette.editorBackground
        textView.drawsBackground = true
        textView.textContainerInset = NSSize(width: 8, height: 10)
        textView.typingAttributes = [
            .font: JSONCodeTextView.editorFont,
            .foregroundColor: JSONEditorPalette.defaultInk,
            .paragraphStyle: JSONCodeTextView.editorParagraphStyle
        ]
        textView.delegate = context.coordinator

        scrollView.documentView = textView

        let ruler = JSONLineNumberRulerView(scrollView: scrollView, textView: textView)
        scrollView.verticalRulerView = ruler
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true

        scrollView.contentView.postsBoundsChangedNotifications = true
        context.coordinator.attach(textView: textView, rulerView: ruler, clipView: scrollView.contentView)
        context.coordinator.setTextIfNeeded(text)
        context.coordinator.applyHighlights(matches: searchMatches, activeIndex: activeMatchIndex)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.parent = self
        if scrollView.appearance != appearanceMode.nsAppearance {
            scrollView.appearance = appearanceMode.nsAppearance
        }
        let textChanged = context.coordinator.setTextIfNeeded(text)
        let matchesChanged = context.coordinator.lastMatches != searchMatches ||
            context.coordinator.lastActiveIndex != activeMatchIndex ||
            context.coordinator.lastAppearance != appearanceMode

        if textChanged || matchesChanged {
            context.coordinator.lastAppearance = appearanceMode
            context.coordinator.applyHighlights(matches: searchMatches, activeIndex: activeMatchIndex)
        }

        if context.coordinator.lastScrollSerial != scrollSerial {
            context.coordinator.lastScrollSerial = scrollSerial
            context.coordinator.scrollToActiveMatch(matches: searchMatches, activeIndex: activeMatchIndex)
        }

        if context.coordinator.lastFocusEditorSerial != focusEditorSerial {
            context.coordinator.lastFocusEditorSerial = focusEditorSerial
            if let textView = context.coordinator.textView {
                textView.window?.makeFirstResponder(textView)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: JSONCodeEditor
        weak var textView: JSONCodeTextView?
        weak var rulerView: JSONLineNumberRulerView?
        var isUpdatingProgrammatically = false
        var lastMatches: [NSRange] = []
        var lastActiveIndex: Int?
        var lastAppearance: AppAppearanceMode = .system
        var lastScrollSerial: Int = 0
        var lastFocusEditorSerial: Int = 0
        private var highlightTask: Task<Void, Never>?

        init(parent: JSONCodeEditor) {
            self.parent = parent
            self.lastAppearance = parent.appearanceMode
            self.lastScrollSerial = parent.scrollSerial
            self.lastFocusEditorSerial = parent.focusEditorSerial
        }

        func attach(textView: JSONCodeTextView, rulerView: JSONLineNumberRulerView, clipView: NSClipView) {
            self.textView = textView
            self.rulerView = rulerView
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(clipBoundsDidChange(_:)),
                name: NSView.boundsDidChangeNotification,
                object: clipView
            )
        }

        @objc private func clipBoundsDidChange(_ notification: Notification) {
            rulerView?.needsDisplay = true
            textView?.needsDisplay = true
        }

        @discardableResult
        func setTextIfNeeded(_ newText: String) -> Bool {
            guard let textView, textView.string != newText else { return false }
            isUpdatingProgrammatically = true
            let previousSelected = textView.selectedRange()
            textView.string = newText
            if let storage = textView.textStorage, storage.length > 0 {
                storage.addAttributes([
                    .font: JSONCodeTextView.editorFont,
                    .foregroundColor: JSONEditorPalette.defaultInk,
                    .paragraphStyle: JSONCodeTextView.editorParagraphStyle
                ], range: NSRange(location: 0, length: storage.length))
            }
            let clampedLocation = min(previousSelected.location, (newText as NSString).length)
            textView.setSelectedRange(NSRange(location: clampedLocation, length: 0))
            textView.indentUnitSpaces = JSONSyntaxLexer.detectIndentUnit(in: newText)
            isUpdatingProgrammatically = false
            rulerView?.needsDisplay = true
            textView.needsDisplay = true
            return true
        }

        func textDidChange(_ notification: Notification) {
            guard !isUpdatingProgrammatically, let textView else { return }
            let updated = textView.string
            if let storage = textView.textStorage, storage.length > 0, !textView.hasMarkedText() {
                storage.addAttributes([
                    .font: JSONCodeTextView.editorFont,
                    .paragraphStyle: JSONCodeTextView.editorParagraphStyle
                ], range: NSRange(location: 0, length: storage.length))
            }
            textView.indentUnitSpaces = JSONSyntaxLexer.detectIndentUnit(in: updated)
            parent.text = updated
            rulerView?.needsDisplay = true
            textView.needsDisplay = true

            highlightTask?.cancel()
            if updated.utf16.count <= 120_000 {
                applyHighlights(matches: parent.searchMatches, activeIndex: parent.activeMatchIndex)
            } else {
                highlightTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .milliseconds(120))
                    guard let self, !Task.isCancelled else { return }
                    self.applyHighlights(matches: self.parent.searchMatches, activeIndex: self.parent.activeMatchIndex)
                }
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let textView else { return }
            rulerView?.needsDisplay = true
            textView.needsDisplay = true
            let sel = textView.selectedRange()
            let ns = textView.string as NSString
            let snippet: String
            if sel.length > 0, sel.length <= 120, NSMaxRange(sel) <= ns.length {
                snippet = ns.substring(with: sel)
            } else {
                snippet = ""
            }
            let cursorLoc = sel.location
            DispatchQueue.main.async { [weak self] in
                self?.parent.onSelectionChange(cursorLoc, snippet)
            }
        }

        func applyHighlights(matches: [NSRange], activeIndex: Int?) {
            lastMatches = matches
            lastActiveIndex = activeIndex
            guard let textView,
                  let layoutManager = textView.layoutManager else { return }
            let nsString = textView.string as NSString
            let fullLength = nsString.length
            let fullRange = NSRange(location: 0, length: fullLength)
            guard fullLength > 0 else {
                rulerView?.needsDisplay = true
                textView.needsDisplay = true
                return
            }

            layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: fullRange)
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: fullRange)

            // Syntax highlight tokens (skip huge > 500KB blobs to keep editing instant)
            if fullLength <= 500_000 {
                let tokens = JSONSyntaxLexer.tokenize(textView.string)
                for token in tokens where NSMaxRange(token.range) <= fullLength {
                    layoutManager.addTemporaryAttribute(
                        .foregroundColor,
                        value: JSONEditorPalette.color(for: token.kind),
                        forCharacterRange: token.range
                    )
                }
            }

            // Search match highlights
            for (idx, matchRange) in matches.enumerated() where NSMaxRange(matchRange) <= fullLength {
                let isCurrent = (idx == activeIndex)
                layoutManager.addTemporaryAttribute(
                    .backgroundColor,
                    value: isCurrent ? JSONEditorPalette.searchActiveBackground : JSONEditorPalette.searchMatchBackground,
                    forCharacterRange: matchRange
                )
                if isCurrent {
                    layoutManager.addTemporaryAttribute(
                        .foregroundColor,
                        value: JSONEditorPalette.searchActiveForeground,
                        forCharacterRange: matchRange
                    )
                }
            }

            rulerView?.needsDisplay = true
            textView.needsDisplay = true
        }

        func scrollToActiveMatch(matches: [NSRange], activeIndex: Int?) {
            guard let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer,
                  let activeIndex,
                  activeIndex >= 0,
                  activeIndex < matches.count else { return }
            let range = matches[activeIndex]
            let fullLength = (textView.string as NSString).length
            guard NSMaxRange(range) <= fullLength else { return }
            isUpdatingProgrammatically = true
            textView.setSelectedRange(NSRange(location: range.location, length: 0))
            isUpdatingProgrammatically = false
            rulerView?.needsDisplay = true
            textView.needsDisplay = true
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            let glyphRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: textContainer)
            let origin = textView.textContainerOrigin
            let targetRect = glyphRect
                .offsetBy(dx: origin.x, dy: origin.y)
                .insetBy(dx: 0, dy: -28)
                .intersection(textView.bounds)
            if !targetRect.isNull && !targetRect.isEmpty {
                textView.scrollToVisible(targetRect)
            } else {
                textView.scrollRangeToVisible(range)
            }
        }
    }
}

struct ToolboxChipStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var active = false
    var fixedWidth: CGFloat?
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(active ? Palette.accent : Palette.ink)
            .padding(.horizontal, fixedWidth == nil ? 8 : 0)
            .frame(width: fixedWidth, height: 27)
            .background(
                active ? Palette.accentSoft
                    : configuration.isPressed ? Palette.line
                    : hovered ? Palette.controlHover : Palette.controlBg,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(active ? Palette.accent.opacity(0.45) : Palette.line)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovered = $0 }
    }
}

struct ToolboxAccentStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background(configuration.isPressed ? Palette.accentDeep : Palette.accent,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
    }
}

struct ToolboxSecondaryAccentStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(Palette.accentDeep)
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background(configuration.isPressed ? Palette.accent.opacity(0.24)
                        : hovered ? Palette.accent.opacity(0.16)
                        : Palette.accentSoft,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(Palette.accent.opacity(0.45), lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovered = $0 }
    }
}

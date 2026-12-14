import AppKit
import SwiftUI

struct OCRWorkspaceView: View {
    @ObservedObject var model: AppModel
    @StoredState private var exportHint: String?

    private var mode: OCRMode { model.ocrMode }

    private var resultText: String {
        switch mode {
        case .text: return model.sourceText
        case .table: return model.ocrTable?.markdown ?? ""
        case .formula: return model.ocrFormula
        }
    }

    private var resultLineCount: Int {
        guard !resultText.isEmpty else { return 0 }
        return resultText.components(separatedBy: .newlines).count
    }

    private var modeOptions: [MSnipSegmentOption<OCRMode>] {
        OCRMode.allCases.map { item in
            let key: String
            switch item {
            case .text: key = "文字识别"
            case .table: key = "表格识别"
            case .formula: key = "公式识别"
            }
            return MSnipSegmentOption(id: item, title: key, symbol: item.symbol)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Palette.line).frame(height: 1)
            HStack(spacing: 10) {
                imagePanel
                resultPanel
            }
            .padding(12)
            .frame(maxHeight: .infinity)
            Rectangle().fill(Palette.line).frame(height: 1)
            footer
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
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
        HStack(spacing: showsButtonLabels ? 10 : 7) {
            HStack(spacing: 8) {
                Text("OCR 文字识别")
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .fixedSize()
                if let exportHint {
                    Text(LocalizedStringKey(exportHint))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.success)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(Palette.emeraldSoft, in: Capsule())
                        .lineLimit(1)
                } else if model.isBusy {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(model.activity ?? L("处理中…"))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.leading, 86)

            Spacer(minLength: showsButtonLabels ? 12 : 8)

            MSnipSegmentedControl(
                options: modeOptions,
                selection: Binding(get: { mode }, set: { model.switchOCRMode($0) }),
                compact: true
            )
            .disabled(model.isBusy)

            PanelPinToggleButton(
                isPinned: $model.editorPinned,
                height: 30,
                cornerRadius: 7.5,
                showsLabel: showsButtonLabels
            )

            MSnipThemeToggleButton(model: model, showsLabel: showsButtonLabels)
        }
    }

    private var imagePanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("截图").font(.system(size: 12, weight: .semibold))
                if let image = model.image {
                    Text(verbatim: "\(Int(image.size.width)) × \(Int(image.size.height))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                Button("选择图片") { model.importImage() }
                    .buttonStyle(OCRChipButtonStyle())
            }
            .padding(.horizontal, 14)
            .frame(height: 40)

            Rectangle().fill(Palette.divider).frame(height: 1)

            if let image = model.image {
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: image)
                        .resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .padding(14)
                }
                .background(Palette.inputBg)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "photo").font(.system(size: 26, weight: .light))
                        .foregroundStyle(Palette.accent.opacity(0.6))
                    Text("截图后可在这里查看原图").font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.inputBg)
            }
        }
        .frame(minWidth: 220, idealWidth: 340, maxWidth: .infinity)
        .background(Palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.line, lineWidth: 1))
    }

    private var resultPanel: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L(mode.title)).font(.system(size: 12, weight: .semibold))
                Spacer()
                if mode == .text {
                    Button {
                        model.mergeSourceLineBreaks()
                    } label: {
                        Label("合并断行", systemImage: "text.alignleft")
                    }
                    .buttonStyle(OCRChipButtonStyle())
                    .disabled(model.sourceText.isEmpty || model.isBusy)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 40)

            Rectangle().fill(Palette.divider).frame(height: 1)

            switch mode {
            case .text:
                textResult
            case .table:
                tableResult
            case .formula:
                formulaResult
            }
        }
        .frame(minWidth: 260, maxWidth: .infinity)
        .background(Palette.panel)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.line, lineWidth: 1))
    }

    private var textResult: some View {
        PlaceholderTextEditor(
            text: Binding(get: { model.sourceText }, set: { model.sourceEdited($0) }),
            placeholder: L(model.isRecognizing ? "正在识别文字…" : "识别结果会显示在这里"),
            font: .systemFont(ofSize: 13),
            lineSpacing: 5,
            accessibilityLabel: "识别文字"
        )
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    @ViewBuilder private var tableResult: some View {
        if let table = model.ocrTable, !table.isEmpty {
            ScrollView([.horizontal, .vertical]) {
                VStack(spacing: 0) {
                    ForEach(Array(table.rows.enumerated()), id: \.offset) { rowIndex, row in
                        HStack(spacing: 0) {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell)
                                    .font(.system(size: 12, weight: rowIndex == 0 ? .semibold : .regular))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(3)
                                    .frame(minWidth: 92, maxWidth: 260, alignment: .leading)
                                    .padding(.horizontal, 10).padding(.vertical, 8)
                                    .frame(maxHeight: .infinity, alignment: .topLeading)
                                    .background(rowIndex == 0 ? Palette.accentSoft.opacity(0.7) : Palette.panel)
                                    .overlay(Rectangle().stroke(Palette.line, lineWidth: 0.6))
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
            }
        } else {
            emptyResult(symbol: "tablecells", text: model.isBusy ? "正在识别表格结构…" : "识别结果会以表格形式显示")
        }
    }

    @ViewBuilder private var formulaResult: some View {
        if model.ocrFormula.isEmpty {
            emptyResult(symbol: "function", text: model.isBusy ? "正在识别公式…" : "识别结果会以 LaTeX 形式显示")
        } else {
            ScrollView {
                Text(model.ocrFormula)
                    .font(.system(size: 13, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
        }
    }

    private func emptyResult(symbol: String, text: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 26, weight: .light))
                .foregroundStyle(Palette.accent.opacity(0.6))
            Text(text).font(.system(size: 12)).foregroundStyle(Palette.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if !resultText.isEmpty {
                Text("\(resultLineCount) \(L("行")) · \(resultText.count) \(L("字符"))")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.muted)
            }
            Button { model.recognizeCurrentMode() } label: {
                Label("重新识别", systemImage: "arrow.clockwise")
            }
            .buttonStyle(QuietButton())
            .disabled(model.image == nil || model.isBusy)

            Button { model.clearDocument() } label: { Label("清空", systemImage: "xmark") }
                .buttonStyle(QuietButton())
                .disabled(model.image == nil)

            Spacer(minLength: 8)

            if model.image != nil {
                Button {
                    model.requestPin()
                } label: {
                    Label("贴原图到桌面", systemImage: "pin")
                }
                .buttonStyle(QuietButton())
                .disabled(model.isBusy)
            }

            switch mode {
            case .text:
                Button { model.copyText(model.sourceText, closeAfterCopy: true) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.doc")
                        Text("复制文字")
                        Text("⌘↩").font(.system(size: 10)).opacity(0.75)
                    }
                }
                .buttonStyle(AccentButton())
                .disabled(model.sourceText.isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            case .table:
                Button { exportCSV() } label: {
                    Label("导出 CSV", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(QuietButton())
                .disabled(model.ocrTable?.isEmpty != false)
                Button { model.copyText(model.ocrTable?.tsv ?? "", closeAfterCopy: true) } label: {
                    Label("复制表格", systemImage: "tablecells")
                }
                .buttonStyle(QuietButton())
                .disabled(model.ocrTable?.isEmpty != false)
                Button { model.copyText(model.ocrTable?.markdown ?? "", closeAfterCopy: true) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.doc")
                        Text("复制 Markdown")
                        Text("⌘↩").font(.system(size: 10)).opacity(0.75)
                    }
                }
                .buttonStyle(AccentButton())
                .disabled(model.ocrTable?.isEmpty != false)
                .keyboardShortcut(.return, modifiers: .command)
            case .formula:
                Button { model.copyText(model.ocrFormula, closeAfterCopy: true) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "doc.on.doc")
                        Text("复制 LaTeX")
                        Text("⌘↩").font(.system(size: 10)).opacity(0.75)
                    }
                }
                .buttonStyle(AccentButton())
                .disabled(model.ocrFormula.isEmpty)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
        .background(Palette.barBg)
        .onChange(of: mode) { _, _ in exportHint = nil }
    }

    private func exportCSV() {
        guard let table = model.ocrTable, !table.isEmpty else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "NookBox-表格.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try table.csv.write(to: url, atomically: true, encoding: .utf8)
            exportHint = "已导出 CSV"
        } catch {
            model.errorMessage = "导出失败：\(error.localizedDescription)"
        }
    }
}

private struct OCRWorkspaceChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
    }
}

private struct OCRChipButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @StoredState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(configuration.isPressed ? Palette.line : hovered ? Palette.controlHover : Palette.controlBg,
                        in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).stroke(Palette.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .opacity(isEnabled ? 1 : 0.4)
            .onHover { hovered = $0 }
    }
}

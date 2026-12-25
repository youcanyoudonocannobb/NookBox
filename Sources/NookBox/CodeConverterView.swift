import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct CodeConverterView: View {
    @ObservedObject var model: AppModel
    let onCopySuccess: () -> Void

    @StoredState private var sourceLanguage: CodeLanguage = .javascript
    @StoredState private var targetLanguage: CodeLanguage = .typescript
    @StoredState private var inputCode = ""
    @StoredState private var outputCode = ""
    @StoredState private var isConverting = false
    @StoredState private var statusMessage: String?
    @StoredState private var statusIsError = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Rectangle().fill(Palette.line).frame(height: 1)
            presetStrip
            Rectangle().fill(Palette.line).frame(height: 1)
            splitEditors
            Rectangle().fill(Palette.line).frame(height: 1)
            statusBar
        }
        .background(Palette.background)
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 8) {
            Picker("", selection: $sourceLanguage) {
                ForEach(CodeLanguage.allCases) { lang in
                    Text(lang.title).tag(lang)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .foregroundStyle(Palette.ink)
            .tint(Palette.accent)
            .frame(width: 118)

            Button {
                swapLanguages()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
            }
            .buttonStyle(ToolboxChipStyle(fixedWidth: 30))
            .help(L("交换源语言与目标语言"))

            Picker("", selection: $targetLanguage) {
                ForEach(CodeLanguage.allCases.filter { $0 != .json }) { lang in
                    Text(lang.title).tag(lang)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .foregroundStyle(Palette.ink)
            .tint(Palette.accent)
            .frame(width: 118)

            Spacer(minLength: 8)

            Button {
                pasteInput()
            } label: {
                Label(L("粘贴"), systemImage: "doc.on.clipboard")
            }
            .buttonStyle(ToolboxChipStyle())

            Button {
                inputCode = ""
                outputCode = ""
                statusMessage = nil
                statusIsError = false
            } label: {
                Label(L("清空"), systemImage: "xmark")
            }
            .buttonStyle(ToolboxChipStyle())
            .disabled(inputCode.isEmpty && outputCode.isEmpty)

            Button {
                runConvert()
            } label: {
                if isConverting {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small)
                        Text(L("转换中…"))
                    }
                } else {
                    Label(L("开始转换"), systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .buttonStyle(ToolboxAccentStyle())
            .disabled(inputCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isConverting)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Palette.barBg)
    }

    // MARK: - Presets

    private var presetStrip: some View {
        HorizontalWheelScrollView(showsIndicators: false) {
            HStack(spacing: 6) {
                Text(L("常用预设"))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .padding(.trailing, 2)

                ForEach(CodeConversionPreset.defaults) { preset in
                    let isActive = sourceLanguage == preset.source && targetLanguage == preset.target
                    Button {
                        sourceLanguage = preset.source
                        targetLanguage = preset.target
                    } label: {
                        Text(preset.label)
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                    }
                    .buttonStyle(ToolboxChipStyle(active: isActive))
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 38)
        }
        .background(Palette.panel)
    }

    // MARK: - Split Editors

    private var splitEditors: some View {
        HStack(spacing: 0) {
            editorColumn(
                title: "\(L("源语言")) · \(sourceLanguage.title)",
                text: $inputCode,
                placeholder: L("粘贴需要转换的代码，例如 JS 函数、Java 类或 JSON 数据…"),
                editable: true
            ) {
                EmptyView()
            }

            Rectangle().fill(Palette.line).frame(width: 1)

            editorColumn(
                title: "\(L("目标语言")) · \(targetLanguage.title)",
                text: $outputCode,
                placeholder: L("点击「开始转换」后将在此处显示结果"),
                editable: true
            ) {
                HStack(spacing: 6) {
                    Button {
                        copyOutput()
                    } label: {
                        Label(L("复制"), systemImage: "doc.on.doc")
                    }
                    .buttonStyle(ToolboxChipStyle())
                    .disabled(outputCode.isEmpty)

                    Button {
                        exportOutput()
                    } label: {
                        Label(L("导出"), systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(ToolboxChipStyle())
                    .disabled(outputCode.isEmpty)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func editorColumn<Actions: View>(
        title: String,
        text: Binding<String>,
        placeholder: String,
        editable: Bool,
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                Spacer()
                actions()
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Palette.barBg)

            Rectangle().fill(Palette.line).frame(height: 1)

            ZStack(alignment: .topLeading) {
                TextEditor(text: text)
                    .font(.system(size: 12.5, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(10)
                    .background(Palette.panel)
                    .disabled(!editable)

                if text.wrappedValue.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Status Bar

    private var statusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: statusMessage == nil ? "chevron.left.forwardslash.chevron.right" : statusIsError ? "exclamationmark.circle" : "checkmark.circle")
                .foregroundStyle(statusMessage == nil ? Palette.muted : statusIsError ? Palette.danger : Palette.success)
            Text(statusMessage ?? (sourceLanguage == .json
                ? L("JSON 转代码支持离线即时生成模型；其余语言互转将使用已配置的 AI 服务")
                : L("支持 JS ↔ TS、Java ↔ Go、Python、Swift、Kotlin、Rust、C# 等语言互转")))
                .font(.system(size: 11))
                .foregroundStyle(statusIsError ? Palette.danger : Palette.muted)
                .lineLimit(1)
            Spacer()
            if !outputCode.isEmpty {
                Text("\(outputCode.count) \(L("字符"))")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(Palette.barBg)
    }

    // MARK: - Actions

    private func swapLanguages() {
        if targetLanguage == .json { return }
        let prevSource = sourceLanguage
        sourceLanguage = targetLanguage
        if prevSource != .json {
            targetLanguage = prevSource
        }
        if !outputCode.isEmpty {
            let prevInput = inputCode
            inputCode = outputCode
            outputCode = prevInput
        }
    }

    private func pasteInput() {
        if let str = NSPasteboard.general.string(forType: .string) {
            inputCode = str
            statusMessage = nil
            statusIsError = false
        }
    }

    private func runConvert() {
        let code = inputCode
        let src = sourceLanguage
        let dst = targetLanguage
        let cfg = model.aiConfiguration
        let key = model.aiAPIKey
        isConverting = true
        statusIsError = false
        statusMessage = L("正在转换代码…")
        Task {
            do {
                let result = try await CodeConverterService.convert(
                    code: code,
                    from: src,
                    to: dst,
                    configuration: cfg,
                    apiKey: key
                )
                await MainActor.run {
                    outputCode = result.code
                    isConverting = false
                    statusIsError = false
                    statusMessage = result.usedAI
                        ? "\(L("转换完成（AI）"))：\(src.shortName) → \(dst.shortName)"
                        : "\(L("转换完成（本地离线模型生成）"))：\(src.shortName) → \(dst.shortName)"
                }
            } catch {
                await MainActor.run {
                    isConverting = false
                    statusIsError = true
                    statusMessage = error.localizedDescription
                }
            }
        }
    }

    private func copyOutput() {
        guard !outputCode.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(outputCode, forType: .string)
        statusIsError = false
        statusMessage = L("已复制转换结果")
        onCopySuccess()
    }

    private func exportOutput() {
        guard !outputCode.isEmpty else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "converted.\(targetLanguage.fileExtension)"
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try outputCode.write(to: url, atomically: true, encoding: .utf8)
            statusIsError = false
            statusMessage = "\(L("已导出"))：\(url.lastPathComponent)"
        } catch {
            statusIsError = true
            statusMessage = error.localizedDescription
        }
    }
}

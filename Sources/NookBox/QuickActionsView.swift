import SwiftUI

/// 快捷操作 panel: user-defined template actions plus the random test data
/// cards. Every card has an explicit 复制 button; 刷新 only regenerates.
struct QuickActionsView: View {
    @ObservedObject var model: AppModel
    let onCopyText: (String) -> Void
    let onClose: () -> Void
    private enum SheetRoute: Identifiable {
        case createAction
        case editAction(CustomQuickAction)
        case createVariable
        case editVariable(CustomQuickActionVariable)

        var id: String {
            switch self {
            case .createAction: return "createAction"
            case .editAction(let a): return "editAction.\(a.id.uuidString)"
            case .createVariable: return "createVariable"
            case .editVariable(let v): return "editVariable.\(v.id.uuidString)"
            }
        }
    }

    @StoredState private var generatedValues: [RandomDataType: String] = [:]
    @StoredState private var dataSearch = ""
    @StoredState private var caseInput = ""
    @StoredState private var customValues: [UUID: String] = [:]
    @StoredState private var variableSamples: [UUID: String] = [:]
    @StoredState private var copiedKey: String?
    @StoredState private var copyFeedbackTask: Task<Void, Never>?
    @StoredState private var activeSheet: SheetRoute?
    @FocusState private var dataSearchFocused: Bool
    @FocusState private var caseInputFocused: Bool

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    sectionTitle(L("自定义快捷操作"), detail: "用 ${变量} 拼模板，复制按钮直接取当前值")
                    Spacer(minLength: 12)
                    HStack(spacing: 8) {
                        Button {
                            activeSheet = .createAction
                        } label: {
                            Label(L("新建"), systemImage: "plus")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(Palette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
                    }
                }
                customActionsSection
                variablesSection
                caseConversionSection

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        sectionTitle(L("随机测试数据"), detail: L("复制当前值，或点刷新换一个"))
                        Spacer(minLength: 12)
                        dataSearchField.frame(width: 224)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        sectionTitle(L("随机测试数据"), detail: L("复制当前值，或点刷新换一个"))
                        dataSearchField
                    }
                }
                if filteredRandomTypes.isEmpty {
                    Text("没有匹配的数据类型")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.muted)
                        .frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    LazyVGrid(
                        columns: [
                            GridItem(.adaptive(minimum: 220, maximum: 380), spacing: 8)
                        ],
                        spacing: 8
                    ) {
                        ForEach(filteredRandomTypes) { type in
                            randomDataCard(type)
                        }
                    }
                }
            }
            .padding(18)
        }
        .frame(minWidth: 460, minHeight: 440)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .onAppear(perform: seedGeneratedValues)
        .onChange(of: model.customQuickActions) { _, _ in seedCustomValues() }
        .onChange(of: model.customQuickActionVariables) { _, _ in seedVariableSamples() }
        .onExitCommand(perform: onClose)
        .sheet(item: $activeSheet) { route in
            switch route {
            case .createAction:
                CustomQuickActionEditor(model: model, action: nil) { saved in
                    model.addCustomQuickAction(saved)
                    seedCustomValues()
                }
            case .editAction(let action):
                CustomQuickActionEditor(model: model, action: action) { saved in
                    model.updateCustomQuickAction(saved)
                    customValues[saved.id] = nil
                    seedCustomValues()
                }
            case .createVariable:
                CustomVariableEditor(variable: nil) { saved in
                    model.addCustomQuickActionVariable(saved)
                    seedVariableSamples()
                }
            case .editVariable(let variable):
                CustomVariableEditor(variable: variable) { saved in
                    model.updateCustomQuickActionVariable(saved)
                    customValues = [:]
                    variableSamples[saved.id] = saved.generate()
                    seedCustomValues()
                }
            }
        }
    }

    private var filteredRandomTypes: [RandomDataType] {
        let query = dataSearch
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !query.isEmpty else { return RandomDataType.allCases }
        return RandomDataType.allCases.filter { type in
            searchKeywords(for: type).contains { $0.localizedCaseInsensitiveContains(query) }
        }
    }

    private var dataSearchField: some View {
        InputBoxSurface(cornerRadius: 8, minHeight: 34, horizontalPadding: 10,
                        focused: dataSearchFocused, onTapFocus: { dataSearchFocused = true }) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(dataSearchFocused ? Palette.accent : Palette.muted)
                TextField("搜索数据类型，例如：姓名、邮箱、IP", text: $dataSearch)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5))
                    .focused($dataSearchFocused)
                if !dataSearch.isEmpty {
                    Button { dataSearch = ""; dataSearchFocused = true } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 22, height: 22)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
                    .accessibilityLabel("清除数据搜索")
                }
            }
        }
    }

    @ViewBuilder
    private var customActionsSection: some View {
        if model.customQuickActions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("还没有自定义快捷操作")
                    .font(.system(size: 11.5, weight: .medium))
                Text("例如：名称「测试账号」，快捷语「testuser」，内容「${姓名} ${手机号} ${邮箱}」。在启动台输入 testuser 回车即可复制。")
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Palette.panel, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Palette.line))
        } else {
            // Full-width rows: a template can hold several values on one line.
            VStack(spacing: 8) {
                ForEach(model.customQuickActions) { action in
                    customActionCard(action)
                }
            }
        }
    }

    @ViewBuilder
    private var variablesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                sectionTitle("自定义变量", detail: "在模板里用 ${名称} 引用，所有快捷操作通用")
                Spacer(minLength: 12)
                Button {
                    activeSheet = .createVariable
                } label: {
                    Label("新增变量", systemImage: "plus")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(Palette.line))
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
            }
            if model.customQuickActionVariables.isEmpty {
                Text("还没有自定义变量。例如：变量名「科室」，候选值「内科、外科、急诊科」，模板里写 ${科室}。")
                    .font(.system(size: 10))
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ],
                    spacing: 8
                ) {
                    ForEach(model.customQuickActionVariables) { variable in
                        variableCard(variable)
                    }
                }
            }
        }
    }

    private func variableCard(_ variable: CustomQuickActionVariable) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: variable.kind == .regex ? "asterisk" : "list.bullet")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 24, height: 24)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(variable.normalizedName)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Text(variable.kind.title)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 5)
                    .frame(height: 17)
                    .background(Palette.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Spacer(minLength: 4)
                iconButton("arrow.clockwise", help: L("重新生成")) {
                    variableSamples[variable.id] = variable.generate()
                }
                iconButton("pencil", help: L("编辑")) { activeSheet = .editVariable(variable) }
                iconButton("trash", help: L("删除")) {
                    model.removeCustomQuickActionVariable(id: variable.id)
                    variableSamples[variable.id] = nil
                    customValues = [:]
                    seedCustomValues()
                }
            }
            Text(variable.kind == .regex ? variable.normalizedPattern : variable.candidates.joined(separator: " · "))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(Palette.muted)
                .lineLimit(1)
                .truncationMode(.middle)
            Text(variableSamples[variable.id] ?? L("无法生成"))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line))
    }

    private func customActionCard(_ action: CustomQuickAction) -> some View {
        let value = customValues[action.id] ?? model.renderQuickActionTemplate(action.template)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: "wand.and.stars")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 24, height: 24)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(action.normalizedTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                if !action.normalizedKeyword.isEmpty {
                    Text(action.normalizedKeyword)
                        .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.accent)
                        .padding(.horizontal, 5)
                        .frame(height: 17)
                        .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                Spacer(minLength: 4)
                iconButton("pencil", help: L("编辑")) { activeSheet = .editAction(action) }
                iconButton("trash", help: L("删除")) {
                    model.removeCustomQuickAction(id: action.id)
                    customValues[action.id] = nil
                }
            }
            Text(value)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Palette.ink)
                .lineLimit(2)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            HStack(spacing: 6) {
                Text(action.normalizedTemplate)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                iconButton("arrow.clockwise", help: L("重新生成")) {
                    customValues[action.id] = model.renderQuickActionTemplate(action.template)
                }
                copyButton(value)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line))
    }

    private var caseConversionSection: some View {
        let trimmed = caseInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let conversions = TextCaseTransformer.allConversions(for: trimmed)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                sectionTitle(L("大小写转换"), detail: L("全大写 / 全小写 / 首字母与句首大写 / 反转，输入数字自动生成中文金额大写"))
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    Button {
                        if let pasted = NSPasteboard.general.string(forType: .string) {
                            caseInput = pasted
                        }
                    } label: {
                        Label(L("粘贴"), systemImage: "doc.on.clipboard")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 9)
                            .frame(height: 26)
                            .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).stroke(Palette.line))
                            .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6.5))

                    if !caseInput.isEmpty {
                        Button {
                            caseInput = ""
                        } label: {
                            Label(L("清空"), systemImage: "xmark")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(Palette.secondaryInk)
                                .padding(.horizontal, 9)
                                .frame(height: 26)
                                .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous).stroke(Palette.line))
                                .contentShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
                        }
                        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6.5))
                    }
                }
            }

            InputBoxSurface(cornerRadius: 8, minHeight: 36, horizontalPadding: 10,
                            focused: caseInputFocused, fillColor: Palette.panel,
                            onTapFocus: { caseInputFocused = true }) {
                HStack(spacing: 8) {
                    Image(systemName: "textformat")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(caseInputFocused ? Palette.accent : Palette.muted)
                    TextField(L("输入待转换文本或数字，例如：hello World 或 1234.56"), text: $caseInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .focused($caseInputFocused)
                }
            }

            if conversions.isEmpty {
                HStack(spacing: 6) {
                    ForEach([TextCaseStyle.uppercase, .lowercase, .titleCase, .sentenceCase, .swapCase, .chineseRMB]) { style in
                        Text("\(L(style.title)) · \(style.badge)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Palette.muted)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(Palette.panel, in: Capsule())
                            .overlay(Capsule().stroke(Palette.line, lineWidth: 0.75))
                    }
                }
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 220, maximum: 380), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(conversions) { item in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 6) {
                                Image(systemName: item.style.symbol)
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Palette.accent)
                                    .frame(width: 22, height: 22)
                                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                Text(L(item.style.title))
                                    .font(.system(size: 11, weight: .semibold))
                                Text(item.style.badge)
                                    .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Palette.muted)
                                    .padding(.horizontal, 5)
                                    .frame(height: 16)
                                    .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                Spacer(minLength: 4)
                                copyButton(item.value, key: "case.\(item.style.id)")
                            }
                            Text(item.value)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(2)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line))
                    }
                }
            }
        }
    }

    private func randomDataCard(_ type: RandomDataType) -> some View {
        let value = generatedValues[type]
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Image(systemName: type.symbol)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 24, height: 24)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(type.title)
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                iconButton("arrow.clockwise", help: "换一个\(type.title)") {
                    generatedValues[type] = RandomDataGenerator.generate(type)
                }
            }
            Text(value ?? "点击刷新生成")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(value == nil ? Palette.muted : Palette.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                copyButton(value ?? "")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line))
    }

    private func copyButton(_ value: String, key: String? = nil) -> some View {
        let feedbackKey = key ?? value
        let isCopied = copiedKey == feedbackKey && !value.isEmpty
        return Button {
            guard !value.isEmpty else { return }
            onCopyText(value)
            copiedKey = feedbackKey
            copyFeedbackTask?.cancel()
            copyFeedbackTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1400))
                guard !Task.isCancelled else { return }
                if copiedKey == feedbackKey { copiedKey = nil }
            }
        } label: {
            Label(isCopied ? L("已复制") : L("复制"), systemImage: isCopied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(value.isEmpty ? Palette.muted : .white)
                .padding(.horizontal, 10)
                .frame(height: 25)
                .background(value.isEmpty ? Palette.ink.opacity(0.06) : (isCopied ? Palette.accentDeep : Palette.accent),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
        .disabled(value.isEmpty)
        .help(L("复制当前值"))
        .accessibilityLabel(L("复制"))
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Palette.muted)
                .frame(width: 24, height: 24)
                .contentShape(Rectangle())
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
        .help(help)
        .accessibilityLabel(help)
    }

    private func sectionTitle(_ title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(L(title))
                .font(.system(size: 12, weight: .semibold))
            Text(L(detail))
                .font(.system(size: 9.5))
                .foregroundStyle(Palette.muted)
        }
    }

    private func searchKeywords(for type: RandomDataType) -> [String] {
        let extra: [String]
        switch type {
        case .name:
            extra = ["名字", "name", "randomname"]
        case .email:
            extra = ["邮件", "email", "mail", "randomemail"]
        case .address:
            extra = ["住址", "address", "location", "randomaddress"]
        case .phone:
            extra = ["手机", "电话", "phone", "mobile", "randomphone"]
        case .ipv4:
            extra = ["ip", "ip地址", "randomip"]
        case .identityCard:
            extra = ["身份证号", "idcard", "identitycard", "randomidcard"]
        case .bankCard:
            extra = ["银行卡号", "bank", "bankcard", "yhk", "随机银行卡"]
        case .company:
            extra = ["公司名", "企业", "company", "corp", "gs", "随机公司"]
        case .domain:
            extra = ["域名", "domain", "site", "website", "wz", "随机网址"]
        case .timestamp:
            extra = ["ts", "timestamp", "unix", "sjc", "随机时间戳"]
        case .uuid:
            extra = ["guid", "随机uuid"]
        case .password:
            extra = ["密码", "password", "pwd", "randompassword"]
        }
        return [type.title, type.keyword, type.rawValue] + extra
    }

    private func seedGeneratedValues() {
        for type in RandomDataType.allCases {
            generatedValues[type] = RandomDataGenerator.generate(type)
        }
        seedCustomValues()
        seedVariableSamples()
    }

    private func seedCustomValues() {
        for action in model.customQuickActions where customValues[action.id] == nil {
            customValues[action.id] = model.renderQuickActionTemplate(action.template)
        }
    }

    private func seedVariableSamples() {
        for variable in model.customQuickActionVariables where variableSamples[variable.id] == nil {
            if let sample = variable.generate() {
                variableSamples[variable.id] = sample
            }
        }
    }
}

/// Create or edit one custom quick action. Tapping a variable appends its
/// `${名称}` placeholder to the template.
struct CustomQuickActionEditor: View {
    private enum Field: Hashable { case title, keyword, template }

    @ObservedObject var model: AppModel
    let action: CustomQuickAction?
    let onSave: (CustomQuickAction) -> Void
    @Environment(\.dismiss) private var dismiss
    @StoredState private var title: String
    @StoredState private var keyword: String
    @StoredState private var template: String
    @StoredState private var previewText: String
    @FocusState private var focusedField: Field?

    init(model: AppModel, action: CustomQuickAction?,
         onSave: @escaping (CustomQuickAction) -> Void) {
        self.model = model
        self.action = action
        self.onSave = onSave
        let initialTemplate = action?.template ?? ""
        _title = StoredState(initialValue: action?.title ?? "")
        _keyword = StoredState(initialValue: action?.keyword ?? "")
        _template = StoredState(initialValue: initialTemplate)
        _previewText = StoredState(initialValue: initialTemplate.isEmpty ? "" : model.renderQuickActionTemplate(initialTemplate))
    }

    private var draft: CustomQuickAction {
        CustomQuickAction(id: action?.id ?? UUID(), title: title, keyword: keyword, template: template)
    }

    private var unknownVariables: [String] {
        model.unknownQuickActionVariables(in: template)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(action == nil ? "新建快捷操作" : "编辑快捷操作")
                .font(.system(size: 14, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("名称").font(.system(size: 10.5, weight: .semibold))
                InputBoxSurface(cornerRadius: 8, minHeight: 34, horizontalPadding: 10,
                                focused: focusedField == .title, onTapFocus: { focusedField = .title }) {
                    TextField("例如：测试账号", text: $title)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .focused($focusedField, equals: .title)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("快捷语（可选，启动台输入它即可触发）")
                    .font(.system(size: 10.5, weight: .semibold))
                InputBoxSurface(cornerRadius: 8, minHeight: 34, horizontalPadding: 10,
                                focused: focusedField == .keyword, onTapFocus: { focusedField = .keyword }) {
                    TextField("例如：testuser", text: $keyword)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .focused($focusedField, equals: .keyword)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("内容模板").font(.system(size: 10.5, weight: .semibold))
                InputBoxSurface(cornerRadius: 8, minHeight: 74, horizontalPadding: 10, verticalPadding: 9,
                                focused: focusedField == .template, onTapFocus: { focusedField = .template }) {
                    TextField("例如：${姓名} ${手机号} ${邮箱}", text: $template, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, design: .monospaced))
                        .lineLimit(3...6)
                        .focused($focusedField, equals: .template)
                }
                if !unknownVariables.isEmpty {
                    Text("未识别的变量：\(unknownVariables.joined(separator: "、"))")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.warning)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("点击插入变量").font(.system(size: 10.5, weight: .semibold))
                ScrollView(showsIndicators: false) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4),
                        spacing: 6
                    ) {
                        ForEach(model.customQuickActionVariables) { variable in
                            insertVariableButton(
                                name: variable.normalizedName,
                                symbol: variable.kind == .regex ? "asterisk" : "list.bullet",
                                detail: "自定义变量 · \(variable.kind.title)",
                                accented: true
                            )
                        }
                        ForEach(QuickActionVariable.all) { variable in
                            insertVariableButton(name: variable.name, symbol: variable.symbol,
                                                 detail: variable.detail, accented: false)
                        }
                    }
                }
                .frame(height: 132)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("预览").font(.system(size: 10.5, weight: .semibold))
                Text(template.isEmpty ? "输入模板后在这里预览" : previewText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(template.isEmpty ? Palette.muted : Palette.ink)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            }
            .onChange(of: template) { _, next in
                previewText = next.isEmpty ? "" : model.renderQuickActionTemplate(next)
            }

            HStack(spacing: 8) {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(QuietButton())
                Button("保存") {
                    onSave(draft)
                    dismiss()
                }
                .buttonStyle(AccentButton())
                .disabled(!draft.isValid)
            }
        }
        .padding(18)
        .frame(width: 460)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .onAppear {
            DispatchQueue.main.async { focusedField = .title }
        }
    }

    private func insertVariableButton(name: String, symbol: String,
                                      detail: String, accented: Bool) -> some View {
        Button {
            template += "${\(name)}"
            focusedField = .template
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9))
                Text(name)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(accented ? Palette.accent : Palette.ink)
            .frame(maxWidth: .infinity)
            .frame(height: 26)
            .background(accented ? Palette.accentSoft : Palette.controlBg,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(accented ? Palette.accent.opacity(0.35) : Palette.line))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
        .help(detail)
    }
}

/// Create or edit one user-defined variable: either a candidate list or a
/// regular expression the generator samples.
struct CustomVariableEditor: View {
    private enum Field: Hashable { case name, values, pattern }

    let variable: CustomQuickActionVariable?
    let onSave: (CustomQuickActionVariable) -> Void
    @Environment(\.dismiss) private var dismiss
    @StoredState private var name: String
    @StoredState private var kind: CustomQuickActionVariable.Kind
    @StoredState private var values: String
    @StoredState private var pattern: String
    @StoredState private var sampleText: String?
    @FocusState private var focusedField: Field?

    init(variable: CustomQuickActionVariable?,
         onSave: @escaping (CustomQuickActionVariable) -> Void) {
        self.variable = variable
        self.onSave = onSave
        let initialKind = variable?.kind ?? .list
        let initialValues = variable?.values ?? ""
        let initialPattern = variable?.pattern ?? ""
        _name = StoredState(initialValue: variable?.name ?? "")
        _kind = StoredState(initialValue: initialKind)
        _values = StoredState(initialValue: initialValues)
        _pattern = StoredState(initialValue: initialPattern)
        let initialDraft = CustomQuickActionVariable(
            id: variable?.id ?? UUID(),
            name: variable?.name ?? "",
            kind: initialKind,
            values: initialValues,
            pattern: initialPattern
        )
        _sampleText = StoredState(initialValue: initialDraft.generate())
    }

    private var draft: CustomQuickActionVariable {
        CustomQuickActionVariable(id: variable?.id ?? UUID(), name: name, kind: kind,
                                  values: values, pattern: pattern)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(variable == nil ? "新增变量" : "编辑变量")
                .font(.system(size: 14, weight: .semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("变量名").font(.system(size: 10.5, weight: .semibold))
                InputBoxSurface(cornerRadius: 8, minHeight: 34, horizontalPadding: 10,
                                focused: focusedField == .name, onTapFocus: { focusedField = .name }) {
                    TextField("例如：科室", text: $name)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                        .focused($focusedField, equals: .name)
                }
                if !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !draft.hasUsableName {
                    Text("变量名不能包含空格、{}、/ 或 $，最长 24 个字符")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.warning)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("生成方式").font(.system(size: 10.5, weight: .semibold))
                HStack(spacing: 4) {
                    ForEach(CustomQuickActionVariable.Kind.allCases, id: \.self) { item in
                        let selected = item == kind
                        Button {
                            kind = item
                            if focusedField == .values || focusedField == .pattern {
                                DispatchQueue.main.async {
                                    focusedField = item == .list ? .values : .pattern
                                }
                            }
                        } label: {
                            Text(item.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(selected ? .white : Palette.ink)
                                .frame(maxWidth: .infinity)
                                .frame(height: 28)
                                .background(selected ? Palette.ink : Color.clear,
                                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 7))
                    }
                }
                .padding(3)
                .background(Palette.panel, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Palette.line))
            }

            if kind == .list {
                VStack(alignment: .leading, spacing: 6) {
                    Text("候选值（每行一个，或用逗号分隔）")
                        .font(.system(size: 10.5, weight: .semibold))
                    InputBoxSurface(cornerRadius: 8, minHeight: 74, horizontalPadding: 10, verticalPadding: 9,
                                    focused: focusedField == .values, onTapFocus: { focusedField = .values }) {
                        TextField("内科\n外科\n急诊科", text: $values, axis: .vertical)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .lineLimit(3...8)
                            .focused($focusedField, equals: .values)
                    }
                    Text("共 \(draft.candidates.count) 个候选值")
                        .font(.system(size: 10))
                        .foregroundStyle(Palette.muted)
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text("正则表达式").font(.system(size: 10.5, weight: .semibold))
                    InputBoxSurface(cornerRadius: 8, minHeight: 34, horizontalPadding: 10,
                                    focused: focusedField == .pattern, onTapFocus: { focusedField = .pattern }) {
                        TextField(#"例如：ZY-[0-9]{4}"#, text: $pattern)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12, design: .monospaced))
                            .focused($focusedField, equals: .pattern)
                    }
                    if !draft.normalizedPattern.isEmpty, RegexSampleGenerator.generate(draft.normalizedPattern) == nil {
                        Text("这个正则暂不支持：仅支持字面量、字符类、分组、| 与 {n,m}、?、+、*")
                            .font(.system(size: 10))
                            .foregroundStyle(Palette.warning)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("预览").font(.system(size: 10.5, weight: .semibold))
                Text(sampleText ?? "填写后在这里预览")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(sampleText == nil ? Palette.muted : Palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                if draft.hasUsableName {
                    Text("在模板里写 \(draft.token)")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                }
            }
            .onChange(of: kind) { _, _ in sampleText = draft.generate() }
            .onChange(of: values) { _, _ in sampleText = draft.generate() }
            .onChange(of: pattern) { _, _ in sampleText = draft.generate() }

            HStack(spacing: 8) {
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(QuietButton())
                Button("保存") {
                    onSave(draft)
                    dismiss()
                }
                .buttonStyle(AccentButton())
                .disabled(!draft.isValid)
            }
        }
        .padding(18)
        .frame(width: 420)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .onAppear {
            DispatchQueue.main.async { focusedField = .name }
        }
    }
}

import AppKit
import SwiftUI

struct StandaloneIdentityStudioPluginView: View {
    let descriptor: NativePluginDescriptor
    @ObservedObject var model: AppModel
    @ObservedObject var session: PluginRuntimeSession
    let onTogglePin: (Bool) -> Void

    var body: some View {
        NativePluginWindowHostView(
            descriptor: descriptor,
            model: model,
            session: session,
            onTogglePin: onTogglePin
        ) {
            IdentityStudioView()
        }
    }
}

struct IdentityStudioView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case identity
        case company
        case address
        case validator

        var id: String { rawValue }

        var title: String {
            switch self {
            case .identity: return "身份证"
            case .company: return "公司企业"
            case .address: return "省市区地址"
            case .validator: return "号码校验"
            }
        }

        var symbol: String {
            switch self {
            case .identity: return "person.text.rectangle"
            case .company: return "building.2"
            case .address: return "map"
            case .validator: return "checkmark.shield"
            }
        }
    }

    @StoredState private var selectedTab: Tab = .identity
    @StoredState private var batchCount: Int = 5

    // Shared 省 / 市 / 区 selection (nil = random)
    @StoredState private var selectedProvinceCode: String? = "440000"
    @StoredState private var selectedCityCode: String? = "440300"
    @StoredState private var selectedDistrictCode: String? = "440305"

    enum BirthFilterMode: String, CaseIterable, Identifiable {
        case ageRange
        case exactDate

        var id: String { rawValue }

        var title: String {
            switch self {
            case .ageRange: return "年龄段"
            case .exactDate: return "指定生日"
            }
        }
    }

    private struct AgePreset: Identifiable {
        let id: String
        let title: String
        let min: Int
        let max: Int
    }

    private static let agePresets: [AgePreset] = [
        .init(id: "minor", title: "未成年", min: 6, max: 17),
        .init(id: "young", title: "18–30", min: 18, max: 30),
        .init(id: "prime", title: "22–48", min: 22, max: 48),
        .init(id: "mid", title: "30–60", min: 30, max: 60),
        .init(id: "senior", title: "60+", min: 60, max: 80),
    ]

    // Identity options
    @StoredState private var idGroup: IdentityDocumentGroup = .mainland
    @StoredState private var idKind: IdentityDocumentKind = .chinaMainlandID
    @StoredState private var idGender: IdentityGenderOption = .random
    @StoredState private var birthFilterMode: BirthFilterMode = .ageRange
    @StoredState private var idMinAge: Int = 22
    @StoredState private var idMaxAge: Int = 48
    @StoredState private var minAgeText: String = "22"
    @StoredState private var maxAgeText: String = "48"
    @StoredState private var exactBirthDate: Date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 1995, month: 6, day: 15)) ?? Date()
    @StoredState private var idFormatted: Bool = true
    @StoredState private var identityRecords: [GeneratedIdentityRecord] = []

    // Company options
    @StoredState private var companyIndustry: CompanyIndustry = .tech
    @StoredState private var companyRecords: [GeneratedCompanyRecord] = []

    // Address options
    @StoredState private var addressScene: AddressScene = .mixed
    @StoredState private var addressRecords: [GeneratedAddressRecord] = []

    // Validator state
    @StoredState private var validatorInput: String = ""
    @FocusState private var validatorFocused: Bool

    // Feedback
    @StoredState private var copiedHint: String?
    @StoredState private var copiedClearTask: Task<Void, Never>?

    private var availableProvinces: [ChinaProvince] {
        (selectedTab == .identity && idKind.usesMainlandRegionPicker)
            ? ChinaRegionDatabase.mainlandProvinces
            : ChinaRegionDatabase.provinces
    }

    private var currentProvince: ChinaProvince? {
        guard let code = selectedProvinceCode else { return nil }
        return availableProvinces.first(where: { $0.code == code })
    }

    private var availableCities: [ChinaCity] {
        currentProvince?.cities ?? []
    }

    private var currentCity: ChinaCity? {
        guard let code = selectedCityCode else { return nil }
        return availableCities.first(where: { $0.code == code })
    }

    private var availableDistricts: [ChinaDistrict] {
        currentCity?.districts ?? []
    }

    private var currentDistrict: ChinaDistrict? {
        guard let code = selectedDistrictCode else { return nil }
        return availableDistricts.first(where: { $0.code == code })
    }

    private var tabOptions: [MSnipSegmentOption<Tab>] {
        Tab.allCases.map { MSnipSegmentOption(id: $0, title: L($0.title), symbol: $0.symbol) }
    }

    private var groupOptions: [MSnipSegmentOption<IdentityDocumentGroup>] {
        IdentityDocumentGroup.allCases.map { MSnipSegmentOption(id: $0, title: L($0.title)) }
    }

    private var genderOptions: [MSnipSegmentOption<IdentityGenderOption>] {
        IdentityGenderOption.allCases.map { MSnipSegmentOption(id: $0, title: L($0.title)) }
    }

    private var batchOptions: [MSnipSegmentOption<Int>] {
        [1, 5, 10, 20].map { MSnipSegmentOption(id: $0, title: "\($0) \(L("条"))") }
    }

    private var addressSceneOptions: [MSnipSegmentOption<AddressScene>] {
        AddressScene.allCases.map { MSnipSegmentOption(id: $0, title: L($0.title)) }
    }

    private var birthModeOptions: [MSnipSegmentOption<BirthFilterMode>] {
        BirthFilterMode.allCases.map { MSnipSegmentOption(id: $0, title: L($0.title)) }
    }

    var body: some View {
        VStack(spacing: 0) {
            topToolbar
            Rectangle().fill(Palette.line).frame(height: 1)

            if selectedTab == .validator {
                validatorPane
            } else {
                VStack(spacing: 0) {
                    controlsStrip
                    Rectangle().fill(Palette.line).frame(height: 1)
                    resultsScrollPane
                }
            }

            Rectangle().fill(Palette.line).frame(height: 1)
            bottomStatusBar
        }
        .background(Palette.background)
        .onAppear {
            if identityRecords.isEmpty { regenerateCurrent() }
        }
        .onChange(of: selectedTab) { _, _ in
            ensureRegionMatchesScope()
            ensureCurrentTabHasData()
        }
        .onChange(of: idGroup) { _, newGroup in
            let kinds = IdentityDocumentKind.kinds(in: newGroup)
            if !kinds.contains(idKind), let first = kinds.first {
                idKind = first
            }
            ensureRegionMatchesScope()
            regenerateIdentities()
        }
        .onChange(of: idKind) { _, _ in
            ensureRegionMatchesScope()
            regenerateIdentities()
        }
        .onChange(of: idGender) { _, _ in regenerateIdentities() }
        .onChange(of: idFormatted) { _, _ in regenerateIdentities() }
        .onChange(of: batchCount) { _, _ in regenerateCurrent() }
        .onChange(of: companyIndustry) { _, _ in regenerateCompanies() }
        .onChange(of: addressScene) { _, _ in regenerateAddresses() }
    }

    // MARK: - Top Toolbar

    private var topToolbar: some View {
        HStack(spacing: 12) {
            MSnipSegmentedControl(options: tabOptions, selection: $selectedTab, compact: true)

            Spacer(minLength: 8)

            if selectedTab != .validator {
                MSnipSegmentedControl(options: batchOptions, selection: $batchCount, compact: true)

                Button {
                    regenerateCurrent()
                } label: {
                    Label(L("重新生成"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(AccentButton())
                .keyboardShortcut("r", modifiers: [.command])
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Palette.barBg)
    }

    // MARK: - Controls Strip

    private var controlsStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            if selectedTab == .identity {
                identityControls
            }

            if showsRegionPicker {
                regionCascadingRow
            }

            if selectedTab == .company {
                companyControls
            } else if selectedTab == .address {
                addressControls
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Palette.panel)
    }

    private var showsRegionPicker: Bool {
        switch selectedTab {
        case .company, .address:
            return true
        case .identity:
            return idKind == .chinaMainlandID || idKind == .chinaForeignPermanentID
        case .validator:
            return false
        }
    }

    private var identityControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                HStack(spacing: 8) {
                    Text(L("证件地区"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                    MSnipSegmentedControl(options: groupOptions, selection: $idGroup, compact: true)
                }

                if idGroup != .mainland {
                    HStack(spacing: 6) {
                        Text(L("证件类型"))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Palette.secondaryInk)
                        Picker("", selection: $idKind) {
                            ForEach(IdentityDocumentKind.kinds(in: idGroup)) { kind in
                                Text(L(kind.title)).tag(kind)
                            }
                        }
                        .labelsHidden()
                        .frame(minWidth: 210, maxWidth: 260)
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    Text(L("性别"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                    MSnipSegmentedControl(options: genderOptions, selection: $idGender, compact: true)
                }

                if supportsFormattingToggle {
                    Toggle(L("带分隔符"), isOn: $idFormatted)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                }
            }

            if supportsAgeControls {
                HStack(spacing: 10) {
                    MSnipSegmentedControl(options: birthModeOptions, selection: $birthFilterMode, compact: true)
                        .onChange(of: birthFilterMode) { _, _ in regenerateIdentities() }

                    if birthFilterMode == .ageRange {
                        HStack(spacing: 5) {
                            ageInputField(text: $minAgeText, onCommit: commitAgeRangeFromText)
                            Text(L("岁"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(Palette.secondaryInk)
                            Text("–")
                                .foregroundStyle(Palette.muted)
                            ageInputField(text: $maxAgeText, onCommit: commitAgeRangeFromText)
                            Text(L("岁"))
                                .font(.system(size: 11.5))
                                .foregroundStyle(Palette.secondaryInk)
                        }

                        HStack(spacing: 4) {
                            ForEach(Self.agePresets) { preset in
                                let active = idMinAge == preset.min && idMaxAge == preset.max
                                Button {
                                    applyAgePreset(preset)
                                } label: {
                                    Text(L(preset.title))
                                        .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                                        .foregroundStyle(active ? Palette.accent : Palette.secondaryInk)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 3.5)
                                        .background(active ? Palette.accentSoft : Palette.controlBg, in: Capsule())
                                        .overlay(
                                            Capsule().stroke(active ? Palette.accent.opacity(0.45) : Palette.line, lineWidth: 0.75)
                                        )
                                }
                                .buttonStyle(.plain)
                                .focusEffectDisabled()
                            }
                        }
                    } else {
                        DatePicker(
                            "",
                            selection: $exactBirthDate,
                            in: (Calendar(identifier: .gregorian).date(from: DateComponents(year: 1920, month: 1, day: 1)) ?? .distantPast)...Date(),
                            displayedComponents: .date
                        )
                        .labelsHidden()
                        .datePickerStyle(.field)
                        .frame(width: 120)
                        .onChange(of: exactBirthDate) { _, _ in regenerateIdentities() }
                    }

                    Spacer(minLength: 8)

                    Text(idKind.standardLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.success)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Palette.success.opacity(0.12), in: Capsule())
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.success)
                    Text(L("校验标准"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                    Text(idKind.standardLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Palette.success)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(Palette.success.opacity(0.12), in: Capsule())
                    Spacer()
                }
            }
        }
    }

    private var supportsFormattingToggle: Bool {
        switch idKind {
        case .hongKongID, .macauID, .usSSN, .japanMyNumber, .koreaRRN, .ukNINO, .germanyTaxID, .malaysiaMyKad:
            return true
        default:
            return false
        }
    }

    private var supportsAgeControls: Bool {
        switch idKind {
        case .chinaMainlandID, .hongKongResidencePermit, .macauResidencePermit, .taiwanResidencePermit,
             .chinaForeignPermanentID, .singaporeNRIC, .koreaRRN, .malaysiaMyKad:
            return true
        default:
            return false
        }
    }

    private var regionCascadingRow: some View {
        HStack(spacing: 10) {
            Text(L(idKind == .chinaForeignPermanentID && selectedTab == .identity ? "受理省份" : "省市区"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 52, alignment: .leading)

            // Province picker
            Picker("", selection: Binding<String>(
                get: { selectedProvinceCode ?? "__RANDOM__" },
                set: { newValue in
                    if newValue == "__RANDOM__" {
                        selectedProvinceCode = nil
                        selectedCityCode = nil
                        selectedDistrictCode = nil
                    } else {
                        selectedProvinceCode = newValue
                        let firstCity = availableProvinces.first(where: { $0.code == newValue })?.cities.first
                        selectedCityCode = firstCity?.code
                        selectedDistrictCode = firstCity?.districts.first?.code
                    }
                    regenerateCurrent()
                }
            )) {
                Text(L("随机省份")).tag("__RANDOM__")
                ForEach(availableProvinces) { prov in
                    Text(prov.name).tag(prov.code)
                }
            }
            .labelsHidden()
            .frame(width: 148)

            if !(idKind == .chinaForeignPermanentID && selectedTab == .identity) {
                // City picker
                Picker("", selection: Binding<String>(
                    get: { selectedCityCode ?? "__RANDOM__" },
                    set: { newValue in
                        if newValue == "__RANDOM__" {
                            selectedCityCode = nil
                            selectedDistrictCode = nil
                        } else {
                            selectedCityCode = newValue
                            selectedDistrictCode = availableCities.first(where: { $0.code == newValue })?.districts.first?.code
                        }
                        regenerateCurrent()
                    }
                )) {
                    Text(L("随机城市")).tag("__RANDOM__")
                    ForEach(availableCities) { city in
                        Text(city.name).tag(city.code)
                    }
                }
                .labelsHidden()
                .frame(width: 132)
                .disabled(currentProvince == nil)

                // District picker
                Picker("", selection: Binding<String>(
                    get: { selectedDistrictCode ?? "__RANDOM__" },
                    set: { newValue in
                        selectedDistrictCode = (newValue == "__RANDOM__") ? nil : newValue
                        regenerateCurrent()
                    }
                )) {
                    Text(L("随机区县")).tag("__RANDOM__")
                    ForEach(availableDistricts) { dist in
                        Text(dist.name).tag(dist.code)
                    }
                }
                .labelsHidden()
                .frame(width: 132)
                .disabled(currentCity == nil)
            }

            Spacer(minLength: 6)

            if let dist = currentDistrict, let city = currentCity {
                HStack(spacing: 6) {
                    Text("\(L("区划")) \(dist.code)")
                    Text("·")
                    Text("\(L("邮编")) \(dist.postalCode)")
                    Text("·")
                    Text("\(L("区号")) \(city.areaCode)")
                }
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Palette.controlBg, in: Capsule())
                .overlay(Capsule().stroke(Palette.line, lineWidth: 0.75))
            } else {
                Text(L("按当前选择随机分配真实区县码"))
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.muted)
            }
        }
    }

    private var companyControls: some View {
        HStack(spacing: 12) {
            Text(L("所属行业"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 52, alignment: .leading)

            Picker("", selection: $companyIndustry) {
                ForEach(CompanyIndustry.allCases) { ind in
                    Text(L(ind.title)).tag(ind)
                }
            }
            .labelsHidden()
            .frame(width: 148)

            Spacer(minLength: 6)

            Text("GB 32100-2015 · MOD-31")
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.success)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Palette.success.opacity(0.12), in: Capsule())
        }
    }

    private var addressControls: some View {
        HStack(spacing: 12) {
            Text(L("地址类型"))
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 52, alignment: .leading)

            MSnipSegmentedControl(options: addressSceneOptions, selection: $addressScene, compact: true)
            Spacer()
        }
    }

    // MARK: - Results List

    private var resultsScrollPane: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                switch selectedTab {
                case .identity:
                    ForEach(identityRecords) { record in
                        identityResultCard(record)
                    }
                case .company:
                    ForEach(companyRecords) { record in
                        companyResultCard(record)
                    }
                case .address:
                    ForEach(addressRecords) { record in
                        addressResultCard(record)
                    }
                case .validator:
                    EmptyView()
                }
            }
            .padding(14)
        }
        .scrollIndicators(.automatic)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func identityResultCard(_ record: GeneratedIdentityRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Text(record.number)
                    .font(.system(size: 17, weight: .bold, design: .monospaced))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)

                HStack(spacing: 4) {
                    Image(systemName: record.verified ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                    Text(record.verified ? L("校验通过") : L("校验异常"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(record.verified ? Palette.success : Palette.danger)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background((record.verified ? Palette.success : Palette.danger).opacity(0.12), in: Capsule())

                Spacer(minLength: 6)

                Button {
                    validatorInput = record.number
                    selectedTab = .validator
                } label: {
                    Label(L("去校验"), systemImage: "checkmark.shield")
                }
                .buttonStyle(ToolboxChipStyle())

                Button {
                    copyToPasteboard(record.number, label: L("已复制证件号"))
                } label: {
                    Label(L("复制"), systemImage: "doc.on.doc")
                }
                .buttonStyle(ToolboxChipStyle())
            }

            HStack(spacing: 8) {
                metaPill(symbol: "mappin.and.ellipse", text: record.regionLabel)
                if let birth = record.birthDate {
                    metaPill(symbol: "calendar", text: birth)
                }
                if let gender = record.genderLabel {
                    metaPill(symbol: "person", text: gender + (record.age.map { " · \($0)\(L("岁"))" } ?? ""))
                }
                if let note = record.extraNote {
                    metaPill(symbol: "info.circle", text: note)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(13)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Palette.line, lineWidth: 1)
        )
    }

    private func companyResultCard(_ record: GeneratedCompanyRecord) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                Text(record.name)
                    .font(.system(size: 14.5, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)

                HStack(spacing: 4) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 10))
                    Text(L("信用代码已验"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .foregroundStyle(Palette.success)
                .padding(.horizontal, 7)
                .padding(.vertical, 2.5)
                .background(Palette.success.opacity(0.12), in: Capsule())

                Spacer(minLength: 6)

                Button {
                    copyToPasteboard(record.name, label: L("已复制公司名称"))
                } label: {
                    Label(L("复制名称"), systemImage: "doc.on.doc")
                }
                .buttonStyle(ToolboxChipStyle())

                Button {
                    copyToPasteboard(record.uscc, label: L("已复制信用代码"))
                } label: {
                    Label(L("复制税号"), systemImage: "number")
                }
                .buttonStyle(ToolboxChipStyle())

                Button {
                    copyToPasteboard(record.formattedText, label: L("已复制完整企业信息"))
                } label: {
                    Label(L("复制整条"), systemImage: "square.on.square")
                }
                .buttonStyle(ToolboxChipStyle())
            }

            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 6) {
                copyableFieldRow(label: "统一社会信用代码", value: record.uscc, monospaced: true)
                copyableFieldRow(label: "法定代表人", value: "\(record.legalRepresentative) · \(record.registeredCapital)", monospaced: false)
                copyableFieldRow(label: "联系电话", value: record.phone, monospaced: true)
                copyableFieldRow(label: "对公账户", value: record.bankAccount, monospaced: true)
            }

            copyableFieldRow(label: "注册地址", value: record.registeredAddress, monospaced: false)
        }
        .padding(13)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Palette.line, lineWidth: 1)
        )
    }

    private func addressResultCard(_ record: GeneratedAddressRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Text(record.fullAddress)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .textSelection(.enabled)

                Spacer(minLength: 6)

                Button {
                    copyToPasteboard(record.fullAddress, label: L("已复制完整地址"))
                } label: {
                    Label(L("复制地址"), systemImage: "doc.on.doc")
                }
                .buttonStyle(ToolboxChipStyle())

                Button {
                    copyToPasteboard(record.shippingText, label: L("已复制收件信息"))
                } label: {
                    Label(L("复制收件人+地址"), systemImage: "shippingbox")
                }
                .buttonStyle(ToolboxChipStyle())
            }

            HStack(spacing: 8) {
                metaPill(symbol: "number", text: "\(L("区划")) \(record.region.district.code)")
                metaPill(symbol: "envelope", text: "\(L("邮编")) \(record.postalCode)")
                metaPill(symbol: "phone", text: "\(L("区号")) \(record.phoneAreaCode)")
                metaPill(symbol: "person", text: "\(record.recipient) · \(record.mobile)")
                Spacer(minLength: 0)
            }
        }
        .padding(13)
        .background(Palette.panel, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Palette.line, lineWidth: 1)
        )
    }

    private func copyableFieldRow(label: String, value: String, monospaced: Bool) -> some View {
        Button {
            copyToPasteboard(value, label: "\(L("已复制")) \(L(label))")
        } label: {
            HStack(spacing: 6) {
                Text(L(label))
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Palette.muted)
                Text(value)
                    .font(.system(size: 11.5, weight: .medium, design: monospaced ? .monospaced : .default))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Palette.muted.opacity(0.65))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Palette.controlBg.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
    }

    private func metaPill(symbol: String, text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9.5))
                .foregroundStyle(Palette.muted)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Palette.controlBg, in: Capsule())
    }

    // MARK: - Built-in Live Validator Tab

    private var validatorPane: some View {
        let report = IdentityDataEngine.validateAny(validatorInput)
        return VStack(alignment: .leading, spacing: 14) {
            Text(L("实时证件与统一社会信用代码校验器"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Palette.ink)

            Text(L("支持自动识别并校验：中国大陆 18 位身份证、港澳台身份证及居住证、外国人永居五星卡、美/新/日/韩/英/德/马海外证件，以及 18 位统一社会信用代码。"))
                .font(.system(size: 12))
                .foregroundStyle(Palette.secondaryInk)

            HStack(spacing: 8) {
                InputBoxSurface(cornerRadius: 9, minHeight: 38, horizontalPadding: 12,
                                focused: validatorFocused, fillColor: Palette.panel,
                                onTapFocus: { validatorFocused = true }) {
                    TextField(L("输入或粘贴待校验的证件号 / 统一社会信用代码…"), text: $validatorInput)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14, weight: .medium, design: .monospaced))
                        .focused($validatorFocused)
                }

                Button {
                    if let text = NSPasteboard.general.string(forType: .string) {
                        validatorInput = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                } label: {
                    Label(L("粘贴"), systemImage: "doc.on.clipboard")
                }
                .buttonStyle(ToolboxChipStyle())

                Button {
                    validatorInput = ""
                } label: {
                    Label(L("清空"), systemImage: "xmark")
                }
                .buttonStyle(ToolboxChipStyle())
                .disabled(validatorInput.isEmpty)
            }

            if !validatorInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: report.isValid ? "checkmark.seal.fill" : "xmark.octagon.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(report.isValid ? Palette.success : Palette.danger)
                        Text(report.summary)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(report.isValid ? Palette.success : Palette.danger)
                    }

                    if !report.details.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            ForEach(report.details, id: \.self) { line in
                                Text("• \(line)")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(Palette.ink)
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    (report.isValid ? Palette.success : Palette.danger).opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke((report.isValid ? Palette.success : Palette.danger).opacity(0.3), lineWidth: 1)
                )
            }

            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Bottom Status Bar

    private var bottomStatusBar: some View {
        HStack(spacing: 10) {
            if let copiedHint {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.success)
                Text(copiedHint)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(Palette.success)
            } else {
                Text(L("仅用于软件开发与表单校验测试，所有数据均在本地按官方算法实时生成"))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.muted)
            }

            Spacer()

            if selectedTab != .validator {
                Button {
                    copyAllPlainText()
                } label: {
                    Label(L("复制全部文本"), systemImage: "doc.on.doc")
                }
                .buttonStyle(ToolboxChipStyle())

                Button {
                    copyAllJSON()
                } label: {
                    Label(L("复制 JSON"), systemImage: "curlybraces")
                }
                .buttonStyle(ToolboxChipStyle())
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 38)
        .background(Palette.barBg)
    }

    // MARK: - Helpers

    private func ensureRegionMatchesScope() {
        if let code = selectedProvinceCode,
           !availableProvinces.contains(where: { $0.code == code }) {
            selectedProvinceCode = nil
            selectedCityCode = nil
            selectedDistrictCode = nil
        }
    }

    private func ensureCurrentTabHasData() {
        switch selectedTab {
        case .identity:
            if identityRecords.isEmpty { regenerateIdentities() }
        case .company:
            if companyRecords.isEmpty { regenerateCompanies() }
        case .address:
            if addressRecords.isEmpty { regenerateAddresses() }
        case .validator:
            break
        }
    }

    private func regenerateCurrent() {
        switch selectedTab {
        case .identity: regenerateIdentities()
        case .company: regenerateCompanies()
        case .address: regenerateAddresses()
        case .validator: break
        }
    }

    private func ageInputField(text: Binding<String>, onCommit: @escaping () -> Void) -> some View {
        TextField("", text: text)
            .textFieldStyle(.plain)
            .font(.system(size: 12, weight: .medium, design: .monospaced))
            .multilineTextAlignment(.center)
            .frame(width: 40, height: 24)
            .background(Palette.background, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Palette.line, lineWidth: 1)
            )
            .onSubmit(onCommit)
            .onChange(of: text.wrappedValue) { _, newValue in
                let filtered = String(newValue.filter(\.isNumber).prefix(2))
                if filtered != newValue {
                    text.wrappedValue = filtered
                    return
                }
                if let parsedMin = Int(minAgeText), let parsedMax = Int(maxAgeText),
                   (1...99).contains(parsedMin), (1...99).contains(parsedMax), parsedMin <= parsedMax {
                    idMinAge = parsedMin
                    idMaxAge = parsedMax
                    regenerateIdentities()
                }
            }
    }

    private func applyAgePreset(_ preset: AgePreset) {
        idMinAge = preset.min
        idMaxAge = preset.max
        minAgeText = "\(preset.min)"
        maxAgeText = "\(preset.max)"
        regenerateIdentities()
    }

    private func commitAgeRangeFromText() {
        let rawMin = max(1, min(99, Int(minAgeText) ?? idMinAge))
        let rawMax = max(1, min(99, Int(maxAgeText) ?? idMaxAge))
        let lo = min(rawMin, rawMax)
        let hi = max(rawMin, rawMax)
        idMinAge = lo
        idMaxAge = hi
        minAgeText = "\(lo)"
        maxAgeText = "\(hi)"
        regenerateIdentities()
    }

    private func regenerateIdentities() {
        identityRecords = IdentityDataEngine.generateIdentities(
            kind: idKind,
            provinceCode: selectedProvinceCode,
            cityCode: selectedCityCode,
            districtCode: selectedDistrictCode,
            gender: idGender,
            minAge: idMinAge,
            maxAge: idMaxAge,
            fixedBirthDate: birthFilterMode == .exactDate ? exactBirthDate : nil,
            formatted: idFormatted,
            count: batchCount
        )
    }

    private func regenerateCompanies() {
        companyRecords = IdentityDataEngine.generateCompanies(
            provinceCode: selectedProvinceCode,
            cityCode: selectedCityCode,
            districtCode: selectedDistrictCode,
            industry: companyIndustry,
            count: batchCount
        )
    }

    private func regenerateAddresses() {
        addressRecords = IdentityDataEngine.generateAddresses(
            provinceCode: selectedProvinceCode,
            cityCode: selectedCityCode,
            districtCode: selectedDistrictCode,
            scene: addressScene,
            count: batchCount
        )
    }

    private func copyAllPlainText() {
        let text: String
        switch selectedTab {
        case .identity:
            text = identityRecords.map(\.number).joined(separator: "\n")
        case .company:
            text = companyRecords.map(\.formattedText).joined(separator: "\n\n")
        case .address:
            text = addressRecords.map(\.fullAddress).joined(separator: "\n")
        case .validator:
            return
        }
        copyToPasteboard(text, label: L("已复制全部结果"))
    }

    private func copyAllJSON() {
        let json: String
        switch selectedTab {
        case .identity:
            json = IdentityDataEngine.encodeJSON(identityRecords.map(\.jsonDictionary))
        case .company:
            json = IdentityDataEngine.encodeJSON(companyRecords.map(\.jsonDictionary))
        case .address:
            json = IdentityDataEngine.encodeJSON(addressRecords.map(\.jsonDictionary))
        case .validator:
            return
        }
        copyToPasteboard(json, label: L("已复制 JSON"))
    }

    private func copyToPasteboard(_ text: String, label: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        copiedClearTask?.cancel()
        copiedHint = label
        copiedClearTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1800))
            guard !Task.isCancelled else { return }
            copiedHint = nil
        }
    }
}

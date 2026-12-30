import Foundation

enum VariableNamingStyle: String, Codable, CaseIterable, Hashable, Identifiable {
    case lowerCamel
    case upperCamel
    case snakeCase
    case kebabCase
    case constantCase

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lowerCamel: return "小驼峰"
        case .upperCamel: return "大驼峰"
        case .snakeCase: return "下划线"
        case .kebabCase: return "短横线"
        case .constantCase: return "常量"
        }
    }

    var shortcut: String {
        switch self {
        case .lowerCamel: return "xt"
        case .upperCamel: return "dt"
        case .snakeCase: return "snake"
        case .kebabCase: return "kebab"
        case .constantCase: return "const"
        }
    }

    static func fromCommand(_ value: String) -> Self? {
        let command = value.lowercased()
        switch command {
        case "xt", "lt", "lc", "lowercamel", "camel", "小驼峰":
            return .lowerCamel
        case "dt", "uc", "uppercamel", "pascal", "大驼峰":
            return .upperCamel
        case "snake", "snakecase", "xh", "xhx", "_", "下划线":
            return .snakeCase
        case "kebab", "kebabcase", "hx", "dhx", "-", "短横线":
            return .kebabCase
        case "const", "constant", "cl", "upper", "uppercase", "常量":
            return .constantCase
        default:
            return nil
        }
    }

    fileprivate func apply(to words: [String]) -> String {
        guard !words.isEmpty else { return "" }
        let lower = words.map { $0.lowercased() }
        switch self {
        case .lowerCamel:
            return lower.enumerated().map { index, word in
                index == 0 ? word : word.capitalizingFirstLetter
            }.joined()
        case .upperCamel:
            return lower.map(\.capitalizingFirstLetter).joined()
        case .snakeCase:
            return lower.joined(separator: "_")
        case .kebabCase:
            return lower.joined(separator: "-")
        case .constantCase:
            return lower.map { $0.uppercased() }.joined(separator: "_")
        }
    }
}

struct VariableNameConversion: Equatable {
    let value: String
    let style: VariableNamingStyle
    let usedCommand: Bool
}

enum ChineseEnglishGlossary {
    private static let terms: [(String, String)] = [
        ("购物车", "cart"), ("管理员", "administrator"), ("身份证", "identity card"),
        ("用户名", "username"), ("用户名称", "user name"), ("用户", "user"),
        ("名称", "name"), ("名字", "name"), ("登录", "login"), ("注册", "register"),
        ("页面", "page"), ("界面", "interface"), ("手机号码", "phone number"),
        ("手机号", "phone"), ("手机", "phone"), ("电话", "telephone"), ("邮箱", "email"),
        ("邮件", "mail"), ("地址", "address"), ("密码", "password"), ("验证码", "verification code"),
        ("订单", "order"), ("列表", "list"), ("详情", "detail"), ("创建", "create"),
        ("新增", "add"), ("更新", "update"), ("编辑", "edit"), ("删除", "delete"),
        ("查询", "query"), ("搜索", "search"), ("筛选", "filter"), ("排序", "sort"),
        ("数据", "data"), ("数据库", "database"), ("接口", "api"), ("服务端", "server"),
        ("客户端", "client"), ("服务", "service"), ("图片", "image"), ("文件", "file"),
        ("上传", "upload"), ("下载", "download"), ("时间", "time"), ("日期", "date"),
        ("状态", "status"), ("类型", "type"), ("配置", "configuration"), ("设置", "settings"),
        ("角色", "role"), ("权限", "permission"), ("文章", "article"), ("标题", "title"),
        ("内容", "content"), ("消息", "message"), ("通知", "notification"), ("评论", "comment"),
        ("支付", "payment"), ("金额", "amount"), ("价格", "price"), ("商品", "product"),
        ("库存", "inventory"), ("公司", "company"), ("部门", "department"), ("员工", "employee"),
        ("学生", "student"), ("老师", "teacher"), ("账号", "account"), ("账户", "account"),
        ("输入", "input"), ("输出", "output"), ("结果", "result"), ("错误", "error"),
        ("成功", "success"), ("失败", "failure"), ("加载", "loading"), ("刷新", "refresh"),
        ("确认", "confirm"), ("取消", "cancel"), ("首页", "home"), ("个人中心", "profile"),
        ("功能", "function"), ("模块", "module"), ("系统", "system"), ("的", " ")
    ].sorted { $0.0.count > $1.0.count }

    static func translate(_ input: String) -> String? {
        guard containsChinese(input) else { return input }
        var translated = input
        for (chinese, english) in terms {
            translated = translated.replacingOccurrences(of: chinese, with: " \(english) ")
        }
        guard !containsChinese(translated) else { return nil }
        let normalized = translated
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }

    static func containsChinese(_ input: String) -> Bool {
        input.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value) ||
                (0x4E00...0x9FFF).contains(scalar.value) ||
                (0xF900...0xFAFF).contains(scalar.value)
        }
    }
}

enum VariableNameTransformer {
    static func convert(_ input: String,
                        defaultStyle: VariableNamingStyle) -> VariableNameConversion {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return VariableNameConversion(value: "", style: defaultStyle, usedCommand: false)
        }
        let parts = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        if let command = parts.first.map(String.init),
           let style = VariableNamingStyle.fromCommand(command),
           parts.count == 2 {
            let value = style.apply(to: words(from: String(parts[1])))
            return VariableNameConversion(value: value, style: style, usedCommand: true)
        }
        return VariableNameConversion(
            value: defaultStyle.apply(to: words(from: trimmed)),
            style: defaultStyle,
            usedCommand: false
        )
    }

    static func words(from input: String) -> [String] {
        let latin = ChineseEnglishGlossary.translate(input)
            ?? input.applyingTransform(.toLatin, reverse: false)
            ?? input
        let folded = latin.folding(
            options: [.diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        let pattern = #"[A-Z]+(?=[A-Z][a-z]|[0-9]|$)|[A-Z]?[a-z]+|[A-Z]+|[0-9]+"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(folded.startIndex..<folded.endIndex, in: folded)
        return expression.matches(in: folded, range: range).compactMap { match in
            Range(match.range, in: folded).map { String(folded[$0]).lowercased() }
        }
    }

    static func convertEnglish(_ input: String,
                               style: VariableNamingStyle) -> String {
        style.apply(to: words(from: input))
    }
}

enum QuickLauncherCommand: Hashable, Identifiable {
    case variable(VariableNamingStyle)
    case random(RandomDataType)

    var id: String {
        switch self {
        case .variable(let style): return "variable.\(style.rawValue)"
        case .random(let type): return "random.\(type.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .variable(let style): return style.title
        case .random(let type): return "随机\(type.title)"
        }
    }

    var trigger: String {
        switch self {
        case .variable(let style): return style.shortcut
        case .random(let type):
            switch type {
            case .name: return "name"
            case .email: return "email"
            case .address: return "address"
            case .phone: return "phone"
            case .ipv4: return "ip"
            case .identityCard: return "idcard"
            case .uuid: return "uuid"
            case .password: return "password"
            case .bankCard: return "bank"
            case .company: return "company"
            case .domain: return "domain"
            case .timestamp: return "ts"
            }
        }
    }

    var aliases: [String] {
        switch self {
        case .variable(.lowerCamel): return ["xt", "lt", "lc", "camel", "小驼峰"]
        case .variable(.upperCamel): return ["dt", "uc", "pascal", "大驼峰"]
        case .variable(.snakeCase): return ["snake", "xh", "xhx", "下划线"]
        case .variable(.kebabCase): return ["kebab", "hx", "dhx", "短横线"]
        case .variable(.constantCase): return ["const", "cl", "常量"]
        case .random(.name): return ["name", "xm", "姓名", "名字"]
        case .random(.email): return ["email", "mail", "邮箱"]
        case .random(.address): return ["address", "dz", "地址", "住址"]
        case .random(.phone): return ["phone", "mobile", "sjh", "手机", "手机号"]
        case .random(.ipv4): return ["ip", "ipv4", "ip地址"]
        case .random(.identityCard): return ["idcard", "identitycard", "sfz", "身份证"]
        case .random(.uuid): return ["uuid", "guid"]
        case .random(.password): return ["password", "pwd", "mm", "密码"]
        case .random(.bankCard): return ["bank", "bankcard", "yhk", "银行卡", "银行卡号"]
        case .random(.company): return ["company", "corp", "gs", "公司", "公司名", "企业"]
        case .random(.domain): return ["domain", "site", "website", "wz", "ym", "网址", "域名"]
        case .random(.timestamp): return ["ts", "timestamp", "unix", "sjc", "时间戳"]
        }
    }

    var symbol: String {
        switch self {
        case .variable(.lowerCamel): return "characters.lowercase"
        case .variable(.upperCamel): return "characters.uppercase"
        case .variable(.snakeCase): return "underline"
        case .variable(.kebabCase): return "minus"
        case .variable(.constantCase): return "capslock.fill"
        case .random(let type): return type.symbol
        }
    }

    var detail: String {
        switch self {
        case .variable:
            return "中文先译成英文，再转换为变量名"
        case .random(let type):
            return "生成一个\(type.title)测试值"
        }
    }

    var example: String {
        switch self {
        case .variable(.lowerCamel): return "xt 用户登录 → userLogin"
        case .variable(.upperCamel): return "dt 用户登录 → UserLogin"
        case .variable(.snakeCase): return "snake 用户登录 → user_login"
        case .variable(.kebabCase): return "kebab 用户登录 → user-login"
        case .variable(.constantCase): return "const 用户登录 → USER_LOGIN"
        case .random(let type): return "\(trigger) → \(type.title)"
        }
    }

    static let all: [QuickLauncherCommand] = VariableNamingStyle.allCases.map(Self.variable) +
        RandomDataType.allCases.map(Self.random)

    static func matching(_ token: String) -> Self? {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !value.isEmpty else { return nil }
        return all.first { command in
            command.aliases.contains { $0.lowercased() == value }
        }
    }

    static func isAllRandomKeyword(_ token: String) -> Bool {
        let value = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["random", "mock", "faker", "sj", "随机", "随机数据", "假数据", "测试数据"].contains(value)
    }
}

struct QuickLauncherInvocation: Equatable {
    let command: QuickLauncherCommand
    let argument: String
}

enum QuickLauncherParser {
    static func invocation(from rawInput: String) -> QuickLauncherInvocation? {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }

        let parts = input.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        if let first = parts.first,
           let command = QuickLauncherCommand.matching(String(first)) {
            let argument = parts.count == 2
                ? String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
                : ""
            return QuickLauncherInvocation(command: command, argument: argument)
        }

        // `xt用户登录`: a naming command glued to Chinese text without a space.
        // Random data keywords stay exact so plain searches never trigger them.
        let aliases = QuickLauncherCommand.all
            .filter { if case .variable = $0 { return true } else { return false } }
            .flatMap { command in command.aliases.map { ($0.lowercased(), command) } }
            .sorted { $0.0.count > $1.0.count }
        for (alias, command) in aliases {
            guard input.lowercased().hasPrefix(alias) else { continue }
            let remainder = String(input.dropFirst(alias.count))
            guard ChineseEnglishGlossary.containsChinese(remainder) else { continue }
            return QuickLauncherInvocation(
                command: command,
                argument: remainder.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        if let type = RandomDataType.fromKeyword(input) {
            return QuickLauncherInvocation(command: .random(type), argument: "")
        }
        return nil
    }
}

enum RandomDataType: String, CaseIterable, Hashable, Identifiable {
    case name
    case email
    case address
    case phone
    case ipv4
    case identityCard
    case bankCard
    case company
    case domain
    case timestamp
    case uuid
    case password

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: return "姓名"
        case .email: return "邮箱"
        case .address: return "地址"
        case .phone: return "手机号"
        case .ipv4: return "IPv4"
        case .identityCard: return "身份证"
        case .bankCard: return "银行卡号"
        case .company: return "公司名称"
        case .domain: return "网址域名"
        case .timestamp: return "时间戳"
        case .uuid: return "UUID"
        case .password: return "强密码"
        }
    }

    var symbol: String {
        switch self {
        case .name: return "person.text.rectangle"
        case .email: return "at"
        case .address: return "mappin.and.ellipse"
        case .phone: return "iphone"
        case .ipv4: return "network"
        case .identityCard: return "person.badge.key"
        case .bankCard: return "creditcard"
        case .company: return "building.2"
        case .domain: return "globe"
        case .timestamp: return "clock"
        case .uuid: return "number"
        case .password: return "key.horizontal"
        }
    }

    static func fromKeyword(_ value: String) -> Self? {
        let keyword = value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: " ", with: "")
        switch keyword {
        case "姓名", "名字", "name", "randomname", "随机姓名":
            return .name
        case "邮箱", "邮件", "email", "mail", "randomemail", "随机邮箱":
            return .email
        case "地址", "住址", "address", "location", "randomaddress", "随机地址":
            return .address
        case "手机号", "手机", "电话", "phone", "mobile", "randomphone", "随机手机号":
            return .phone
        case "ip", "ipv4", "ip地址", "randomip", "随机ip":
            return .ipv4
        case "身份证", "身份证号", "idcard", "identitycard", "randomidcard", "随机身份证":
            return .identityCard
        case "银行卡", "银行卡号", "bank", "bankcard", "yhk", "随机银行卡":
            return .bankCard
        case "公司", "公司名", "公司名称", "企业", "company", "corp", "随机公司":
            return .company
        case "网址", "域名", "网址域名", "domain", "site", "website", "随机网址":
            return .domain
        case "时间戳", "ts", "timestamp", "unix", "随机时间戳":
            return .timestamp
        case "uuid", "guid", "随机uuid":
            return .uuid
        case "密码", "强密码", "password", "pwd", "randompassword", "随机密码":
            return .password
        default:
            return nil
        }
    }

    var keyword: String {
        switch self {
        case .name: return "姓名"
        case .email: return "邮箱"
        case .address: return "地址"
        case .phone: return "手机号"
        case .ipv4: return "IP"
        case .identityCard: return "身份证"
        case .bankCard: return "银行卡"
        case .company: return "公司"
        case .domain: return "网址"
        case .timestamp: return "时间戳"
        case .uuid: return "UUID"
        case .password: return "密码"
        }
    }
}

/// A variable the user can drop into a custom quick action template, in the
/// style of the uTools "随机生成虚假数据" plugin: `${姓名}`, `${手机号}` or a
/// `${/regex/}` pattern that renders one random matching string.
struct QuickActionVariable: Hashable, Identifiable {
    let name: String
    let detail: String
    let symbol: String
    let generate: () -> String

    var id: String { name }
    var token: String { "${\(name)}" }

    static func == (lhs: QuickActionVariable, rhs: QuickActionVariable) -> Bool { lhs.name == rhs.name }
    func hash(into hasher: inout Hasher) { hasher.combine(name) }

    /// Every variable resolves through the same random data generator, so a
    /// template can mix any combination of them in one line.
    static let all: [QuickActionVariable] = [
        .init(name: "姓名", detail: "中文姓名", symbol: "person.text.rectangle") { RandomDataGenerator.generate(.name) },
        .init(name: "手机号", detail: "11 位手机号", symbol: "iphone") { RandomDataGenerator.generate(.phone) },
        .init(name: "邮箱", detail: "示例邮箱", symbol: "at") { RandomDataGenerator.generate(.email) },
        .init(name: "地址", detail: "省市区街道门牌", symbol: "mappin.and.ellipse") { RandomDataGenerator.generate(.address) },
        .init(name: "身份证号", detail: "校验位正确的身份证", symbol: "person.badge.key") { RandomDataGenerator.generate(.identityCard) },
        .init(name: "银行卡号", detail: "通过 Luhn 校验", symbol: "creditcard") { RandomDataGenerator.generate(.bankCard) },
        .init(name: "公司名称", detail: "完整企业名称", symbol: "building.2") { RandomDataGenerator.generate(.company) },
        .init(name: "网址", detail: "示例 https 地址", symbol: "globe") { RandomDataGenerator.generate(.domain) },
        .init(name: "域名", detail: "裸域名", symbol: "link") { RandomDataGenerator.bareDomain() },
        .init(name: "IPv4", detail: "文档保留网段", symbol: "network") { RandomDataGenerator.generate(.ipv4) },
        .init(name: "UUID", detail: "小写 UUID", symbol: "number") { RandomDataGenerator.generate(.uuid) },
        .init(name: "时间戳", detail: "Unix 秒", symbol: "clock") { RandomDataGenerator.generate(.timestamp) },
        .init(name: "日期", detail: "yyyy-MM-dd", symbol: "calendar") { RandomDataGenerator.formattedDate("yyyy-MM-dd") },
        .init(name: "日期时间", detail: "yyyy-MM-dd HH:mm:ss", symbol: "calendar.badge.clock") { RandomDataGenerator.formattedDate("yyyy-MM-dd HH:mm:ss") },
        .init(name: "车牌号", detail: "普通民用牌照", symbol: "car") { RandomDataGenerator.licensePlate() },
        .init(name: "MAC地址", detail: "本地管理地址", symbol: "cable.connector") { RandomDataGenerator.macAddress() },
        .init(name: "强密码", detail: "16 位混合字符", symbol: "key.horizontal") { RandomDataGenerator.generate(.password) },
        .init(name: "数字", detail: "6 位数字", symbol: "number.square") { RandomDataGenerator.digits(6) },
        .init(name: "文本", detail: "8 位随机字母", symbol: "textformat.abc") { RandomDataGenerator.letters(8) },
        .init(name: "颜色", detail: "#RRGGBB", symbol: "paintpalette") { RandomDataGenerator.hexColor() },
        .init(name: "省", detail: "省级行政区", symbol: "map") { RandomDataGenerator.province() },
        .init(name: "市", detail: "地级市", symbol: "building.columns") { RandomDataGenerator.city() }
    ]

    static func named(_ name: String) -> QuickActionVariable? {
        all.first { $0.name == name }
    }
}

/// A variable the user defines themselves: a name plus either a list of values
/// to pick from or a regular expression to sample.
struct CustomQuickActionVariable: Codable, Hashable, Identifiable {
    enum Kind: String, Codable, CaseIterable {
        case list
        case regex

        var title: String {
            switch self {
            case .list: return "候选列表"
            case .regex: return "正则"
            }
        }
    }

    var id: UUID
    var name: String
    var kind: Kind
    /// Newline or comma separated candidates for `.list`.
    var values: String
    /// Pattern for `.regex`.
    var pattern: String

    init(id: UUID = UUID(), name: String, kind: Kind = .list, values: String = "", pattern: String = "") {
        self.id = id
        self.name = name
        self.kind = kind
        self.values = values
        self.pattern = pattern
    }

    private enum CodingKeys: String, CodingKey { case id, name, kind, values, pattern }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .list
        values = try container.decodeIfPresent(String.self, forKey: .values) ?? ""
        pattern = try container.decodeIfPresent(String.self, forKey: .pattern) ?? ""
    }

    var normalizedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var token: String { "${\(normalizedName)}" }

    /// Candidates split on newlines and commas, blank entries removed.
    var candidates: [String] {
        values
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "，", with: "\n")
            .replacingOccurrences(of: ",", with: "\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var normalizedPattern: String { pattern.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// A name must stay a single `${…}` token, so braces, slashes and `$` are out.
    var hasUsableName: Bool {
        let value = normalizedName
        return !value.isEmpty && value.count <= 24 &&
            !value.contains(where: { $0 == "{" || $0 == "}" || $0 == "/" || $0 == "$" || $0.isWhitespace })
    }

    var isValid: Bool {
        guard hasUsableName else { return false }
        switch kind {
        case .list: return !candidates.isEmpty
        case .regex: return RegexSampleGenerator.generate(normalizedPattern) != nil
        }
    }

    func generate() -> String? {
        switch kind {
        case .list: return candidates.randomElement()
        case .regex: return RegexSampleGenerator.generate(normalizedPattern)
        }
    }
}

/// A user-defined quick action: a name, the launcher keyword that triggers it,
/// and a template rendered with fresh random values every time.
struct CustomQuickAction: Codable, Hashable, Identifiable {
    var id: UUID
    var title: String
    var keyword: String
    var template: String

    init(id: UUID = UUID(), title: String, keyword: String, template: String) {
        self.id = id
        self.title = title
        self.keyword = keyword
        self.template = template
    }

    private enum CodingKeys: String, CodingKey { case id, title, keyword, template }

    /// Backups written before custom actions existed may omit any field.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        keyword = try container.decodeIfPresent(String.self, forKey: .keyword) ?? ""
        template = try container.decodeIfPresent(String.self, forKey: .template) ?? ""
    }

    /// Trimmed, non-empty identity used by every UI and validation path.
    var normalizedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalizedKeyword: String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
    var normalizedTemplate: String { template.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isValid: Bool { !normalizedTitle.isEmpty && !normalizedTemplate.isEmpty }
}

enum QuickActionTemplate {
    static let maximumLength = 400

    /// Names of the `${变量}` placeholders used by a template.
    static func variableNames(in template: String) -> [String] {
        tokens(in: template).compactMap { token in
            guard case .variable(let name) = token else { return nil }
            return name
        }
    }

    /// Placeholders that cannot be resolved; the renderer keeps them verbatim
    /// so the user sees exactly what needs fixing.
    static func unknownVariables(in template: String,
                                 variables: [CustomQuickActionVariable] = []) -> [String] {
        variableNames(in: template).filter { name in
            !variables.contains { $0.normalizedName == name } && QuickActionVariable.named(name) == nil
        }
    }

    static func render(_ template: String,
                       variables: [CustomQuickActionVariable] = []) -> String {
        var output = ""
        for token in tokens(in: template) {
            switch token {
            case .text(let text): output += text
            case .variable(let name):
                if let custom = variables.first(where: { $0.normalizedName == name }) {
                    output += custom.generate() ?? "${\(name)}"
                } else {
                    output += QuickActionVariable.named(name)?.generate() ?? "${\(name)}"
                }
            case .regex(let pattern):
                output += RandomDataGenerator.matching(pattern) ?? "${\(pattern)}"
            }
        }
        return output
    }

    private enum Token {
        case text(String)
        case variable(String)
        case regex(String)
    }

    /// `${姓名}` and `${/^1[3-9]\d{9}$/}` are placeholders; `$${` escapes one.
    private static func tokens(in template: String) -> [Token] {
        var tokens: [Token] = []
        var text = ""
        var index = template.startIndex
        while index < template.endIndex {
            guard template[index] == "$" else {
                text.append(template[index])
                index = template.index(after: index)
                continue
            }
            let next = template.index(after: index)
            // `$$` writes one literal `$`, so `$${姓名}` stays unrendered.
            if next < template.endIndex, template[next] == "$" {
                text.append(template[index])
                index = template.index(after: next)
                continue
            }
            guard next < template.endIndex, template[next] == "{" else {
                text.append(template[index])
                index = next
                continue
            }
            let body = template[template.index(after: next)...]
            // A `${/regex/}` body may itself contain `{n}` quantifiers, so the
            // placeholder ends at the first `/}` and not at the first `}`.
            let regexClose = body.hasPrefix("/") ? body.range(of: "/}") : nil
            let nameEnd = body.firstIndex(of: "}")
            guard regexClose != nil || nameEnd != nil else {
                text.append(contentsOf: template[index...])
                index = template.endIndex
                break
            }
            if !text.isEmpty {
                tokens.append(.text(text))
                text = ""
            }
            if let regexClose {
                let inner = String(body[body.index(after: body.startIndex)..<regexClose.lowerBound])
                if !inner.isEmpty { tokens.append(.regex(inner)) }
                index = regexClose.upperBound
                continue
            }
            if let nameEnd {
                let name = String(body[body.startIndex..<nameEnd])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { tokens.append(.variable(name)) }
                index = template.index(after: nameEnd)
            }
        }
        if !text.isEmpty { tokens.append(.text(text)) }
        return tokens
    }
}

enum RandomDataGenerator {
    private static let surnames = [
        "赵", "钱", "孙", "李", "周", "吴", "郑", "王", "冯", "陈",
        "褚", "卫", "蒋", "沈", "韩", "杨", "朱", "秦", "许", "何"
    ]
    private static let givenNames = [
        "子涵", "雨桐", "浩然", "思远", "若溪", "嘉宁", "晨曦", "宇航",
        "诗语", "景行", "安然", "知夏", "明轩", "清越", "星野", "书言"
    ]
    private static let emailPrefixes = [
        "alex", "sam", "river", "north", "lumi", "mika", "cloud", "stone",
        "echo", "juniper", "maple", "moon", "pixel", "sunny"
    ]
    private static let emailDomains = ["example.com", "example.org", "example.net"]
    private static let locations = [
        ("北京市", "朝阳区"), ("北京市", "海淀区"), ("上海市", "浦东新区"),
        ("广东省", "广州市天河区"), ("广东省", "深圳市南山区"),
        ("浙江省", "杭州市西湖区"), ("四川省", "成都市武侯区"),
        ("湖北省", "武汉市洪山区"), ("江苏省", "南京市鼓楼区")
    ]
    private static let streets = [
        "云杉路", "星河街", "青禾路", "望江路", "知春街", "松岚路",
        "梧桐街", "海棠路", "清泉街", "远山大道"
    ]
    private static let phonePrefixes = [
        "130", "131", "132", "135", "136", "137", "138", "139",
        "150", "151", "152", "155", "156", "157", "158", "159",
        "166", "173", "175", "176", "177", "178", "180", "181",
        "182", "185", "186", "187", "188", "189", "199"
    ]
    private static let documentationNetworks = ["192.0.2", "198.51.100", "203.0.113"]
    private static let identityRegions = ["110101", "310101", "330106", "440106", "510107"]
    private static let bankPrefixes = ["622202", "622848", "621700", "622588", "621483"]
    private static let companyCities = ["北京市", "上海市", "深圳市", "杭州市", "成都市", "广州市", "苏州市"]
    private static let companyBrands = ["星河云智", "青禾数科", "远山万物", "松岚未来", "澄海织光", "知春极客", "海棠灵犀", "云杉工坊"]
    private static let companyTypes = ["科技有限公司", "信息技术有限公司", "数字科技有限公司", "软件技术有限公司"]
    private static let domainSubdomains = ["api", "app", "docs", "console", "studio", "portal", "cdn"]

    static func generate(_ type: RandomDataType) -> String {
        var generator = SystemRandomNumberGenerator()
        return generate(type, using: &generator)
    }

    static func generate<R: RandomNumberGenerator>(_ type: RandomDataType,
                                                   using generator: inout R) -> String {
        switch type {
        case .name:
            return pick(surnames, using: &generator) + pick(givenNames, using: &generator)
        case .email:
            let prefix = pick(emailPrefixes, using: &generator)
            let number = Int.random(in: 10...9999, using: &generator)
            return "\(prefix)\(number)@\(pick(emailDomains, using: &generator))"
        case .address:
            let location = pick(locations, using: &generator)
            let street = pick(streets, using: &generator)
            let number = Int.random(in: 1...399, using: &generator)
            let building = Int.random(in: 1...18, using: &generator)
            let room = Int.random(in: 101...2308, using: &generator)
            return "\(location.0)\(location.1)\(street)\(number)号\(building)号楼\(room)室"
        case .phone:
            return pick(phonePrefixes, using: &generator) +
                String(format: "%08d", Int.random(in: 0...99_999_999, using: &generator))
        case .ipv4:
            return "\(pick(documentationNetworks, using: &generator)).\(Int.random(in: 1...254, using: &generator))"
        case .identityCard:
            let body = identityBody(using: &generator)
            return body + identityChecksum(for: body)
        case .bankCard:
            let prefix = pick(bankPrefixes, using: &generator)
            let middle = String(format: "%09d", Int.random(in: 0...999_999_999, using: &generator))
            let partial = prefix + middle
            return partial + luhnCheckDigit(for: partial)
        case .company:
            return pick(companyCities, using: &generator) +
                pick(companyBrands, using: &generator) +
                pick(companyTypes, using: &generator)
        case .domain:
            let sub = pick(domainSubdomains, using: &generator)
            let host = pick(emailPrefixes, using: &generator)
            return "https://\(sub).\(host)-\(Int.random(in: 10...99, using: &generator)).example.com"
        case .timestamp:
            let base = Int(Date().timeIntervalSince1970)
            return String(base)
        case .uuid:
            return UUID().uuidString.lowercased()
        case .password:
            return password(using: &generator)
        }
    }

    static func isLuhnValidBankCard(_ value: String) -> Bool {
        let digits = value.compactMap(\.wholeNumberValue)
        guard digits.count == value.count, (16...19).contains(digits.count) else { return false }
        let payload = String(value.dropLast())
        return luhnCheckDigit(for: payload) == String(value.suffix(1))
    }

    static func isChecksumValidIdentityCard(_ value: String) -> Bool {
        let normalized = value.uppercased()
        guard normalized.count == 18 else { return false }
        let body = String(normalized.prefix(17))
        guard body.allSatisfy(\.isNumber) else { return false }
        return identityChecksum(for: body) == String(normalized.suffix(1))
    }

    private static func identityBody<R: RandomNumberGenerator>(using generator: inout R) -> String {
        let year = Int.random(in: 1970...2005, using: &generator)
        let month = Int.random(in: 1...12, using: &generator)
        let day = Int.random(in: 1...28, using: &generator)
        let sequence = Int.random(in: 1...999, using: &generator)
        return pick(identityRegions, using: &generator) +
            String(format: "%04d%02d%02d%03d", year, month, day, sequence)
    }

    private static func identityChecksum(for body: String) -> String {
        let weights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2]
        let checks = ["1", "0", "X", "9", "8", "7", "6", "5", "4", "3", "2"]
        let total = zip(body.compactMap(\.wholeNumberValue), weights)
            .reduce(0) { $0 + $1.0 * $1.1 }
        return checks[total % 11]
    }

    private static func luhnCheckDigit(for partialDigits: String) -> String {
        var sum = 0
        for (offset, char) in partialDigits.reversed().enumerated() {
            guard var digit = char.wholeNumberValue else { return "0" }
            if offset % 2 == 0 {
                digit *= 2
                if digit > 9 { digit -= 9 }
            }
            sum += digit
        }
        let check = (10 - (sum % 10)) % 10
        return String(check)
    }

    private static func password<R: RandomNumberGenerator>(using generator: inout R) -> String {
        let lower = Array("abcdefghijkmnopqrstuvwxyz")
        let upper = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        let digits = Array("23456789")
        let symbols = Array("!@#$%&*+-=?")
        let all = lower + upper + digits + symbols
        var characters = [
            pick(lower, using: &generator), pick(upper, using: &generator),
            pick(digits, using: &generator), pick(symbols, using: &generator)
        ]
        while characters.count < 16 {
            characters.append(pick(all, using: &generator))
        }
        characters.shuffle(using: &generator)
        return String(characters)
    }

    private static func pick<Element, R: RandomNumberGenerator>(
        _ values: [Element],
        using generator: inout R
    ) -> Element {
        values[Int.random(in: values.indices, using: &generator)]
    }

    static func bareDomain() -> String {
        let host = emailPrefixes.randomElement() ?? "example"
        return "\(host)-\(Int.random(in: 10...99)).example.com"
    }

    static func formattedDate(_ format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter.string(from: Date())
    }

    static func digits(_ count: Int) -> String {
        String((0..<max(1, count)).map { _ in Character(String(Int.random(in: 0...9))) })
    }

    static func letters(_ count: Int) -> String {
        let alphabet = Array("abcdefghijkmnpqrstuvwxyz")
        return String((0..<max(1, count)).compactMap { _ in alphabet.randomElement() })
    }

    static func hexColor() -> String {
        let value = Int.random(in: 0...0xFF_FFFF)
        return String(format: "#%06X", value)
    }

    static func province() -> String {
        locations.randomElement()?.0 ?? "北京市"
    }

    static func city() -> String {
        let names = ["北京市", "上海市", "广州市", "深圳市", "杭州市", "成都市", "南京市", "武汉市", "苏州市", "西安市"]
        return names.randomElement() ?? "北京市"
    }

    static func licensePlate() -> String {
        let provinces = ["京", "沪", "粤", "浙", "川", "苏", "鄂", "陕"]
        let letters = Array("ABCDEFGHJKLMNPQRSTUVWXYZ")
        let tail = String((0..<5).compactMap { _ in
            Bool.random() ? letters.randomElement() : Character(String(Int.random(in: 0...9)))
        })
        return "\(provinces.randomElement() ?? "京")\(letters.randomElement() ?? "A")·\(tail)"
    }

    static func macAddress() -> String {
        (0..<6).map { _ in String(format: "%02X", Int.random(in: 0...255)) }.joined(separator: ":")
    }

    /// One random string matching a regular expression, built by generating
    /// from the pattern's own structure. Returns nil for patterns this simple
    /// generator cannot expand, so callers can keep the placeholder visible.
    static func matching(_ pattern: String) -> String? {
        RegexSampleGenerator.generate(pattern)
    }
}

/// Expands a small, well-defined subset of regular expressions into one random
/// matching string: literals, `.`, character classes, groups, alternation,
/// `{n}`, `{n,m}`, `?`, `+` and `*`. Anything else (anchors, back references,
/// look-around) yields nil instead of a wrong value.
enum RegexSampleGenerator {
    private indirect enum Node {
        case literal(Character)
        case any
        case set([Character])
        case sequence([Node])
        case choice([Node])
        case repeated(Node, min: Int, max: Int)
    }

    static func generate(_ pattern: String) -> String? {
        // Leading `^` and trailing `$` only anchor the match; a sample string
        // is generated from the pattern body either way.
        var body = Array(pattern)
        if body.first == "^" { body.removeFirst() }
        if body.last == "$" { body.removeLast() }
        var parser = Parser(body)
        guard let node = parser.parseChoice(), parser.isAtEnd else { return nil }
        return render(node)
    }

    private static func render(_ node: Node) -> String {
        switch node {
        case .literal(let character): return String(character)
        case .any: return String("abcdefghijkmnpqrstuvwxyz0123456789".randomElement() ?? "a")
        case .set(let candidates): return String(candidates.randomElement() ?? "a")
        case .sequence(let nodes): return nodes.map(render).joined()
        case .choice(let nodes): return render(nodes.randomElement() ?? .sequence([]))
        case .repeated(let node, let min, let max):
            let count = Int.random(in: min...max)
            return (0..<count).map { _ in render(node) }.joined()
        }
    }

    private struct Parser {
        private let characters: [Character]
        private var index = 0

        init(_ characters: [Character]) { self.characters = characters }

        var isAtEnd: Bool { index >= characters.count }
        private var current: Character? { isAtEnd ? nil : characters[index] }

        mutating func parseChoice() -> Node? {
            var options: [Node] = []
            guard let first = parseSequence() else { return nil }
            options.append(first)
            while current == "|" {
                index += 1
                guard let next = parseSequence() else { return nil }
                options.append(next)
            }
            return options.count == 1 ? options[0] : .choice(options)
        }

        private mutating func parseSequence() -> Node? {
            var nodes: [Node] = []
            while let character = current, character != ")", character != "|" {
                guard let atom = parseAtom() else { return nil }
                nodes.append(parseQuantifier(for: atom))
            }
            return .sequence(nodes)
        }

        private mutating func parseAtom() -> Node? {
            guard let character = current else { return nil }
            switch character {
            case "(":
                index += 1
                // Only plain groups are supported; anything else is rejected.
                if current == "?" { return nil }
                guard let inner = parseChoice(), current == ")" else { return nil }
                index += 1
                return inner
            case "[":
                index += 1
                var members: Set<Character> = []
                var negated = false
                if current == "^" { negated = true; index += 1 }
                var found = false
                while let item = current, item != "]" {
                    if let next = characters[safe: index + 1], next == "-",
                       let upper = characters[safe: index + 2], upper != "]" {
                        guard let lowerScalar = item.unicodeScalars.first?.value,
                              let upperScalar = upper.unicodeScalars.first?.value,
                              lowerScalar <= upperScalar, upperScalar - lowerScalar <= 512 else { return nil }
                        for value in lowerScalar...upperScalar {
                            guard let scalar = Unicode.Scalar(value) else { return nil }
                            members.insert(Character(scalar))
                        }
                        index += 3
                    } else {
                        members.insert(item)
                        index += 1
                    }
                    found = true
                }
                guard found, current == "]" else { return nil }
                index += 1
                let candidates = negated
                    ? Array("abcdefghijkmnpqrstuvwxyz0123456789".filter { !members.contains($0) })
                    : Array(members)
                return candidates.isEmpty ? nil : .set(candidates)
            case ".":
                index += 1
                return .any
            case "\\":
                index += 1
                guard let escaped = current else { return nil }
                index += 1
                switch escaped {
                case "d": return .set(Array("0123456789"))
                case "w": return .set(Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"))
                case "s": return .set(Array(" "))
                default: return .literal(escaped)
                }
            case "^", "$":
                return nil
            default:
                index += 1
                return .literal(character)
            }
        }

        private mutating func parseQuantifier(for node: Node) -> Node {
            switch current {
            case "?":
                index += 1
                return .repeated(node, min: 0, max: 1)
            case "+":
                index += 1
                return .repeated(node, min: 1, max: 4)
            case "*":
                index += 1
                return .repeated(node, min: 0, max: 4)
            case "{":
                let start = index
                index += 1
                var digits = ""
                while let character = current, character.isNumber {
                    digits.append(character)
                    index += 1
                }
                guard let lower = Int(digits) else { index = start; return node }
                var upper = lower
                if current == "," {
                    index += 1
                    var upperDigits = ""
                    while let character = current, character.isNumber {
                        upperDigits.append(character)
                        index += 1
                    }
                    upper = Int(upperDigits) ?? lower
                }
                guard current == "}", lower <= upper, upper <= 64 else { index = start; return node }
                index += 1
                return .repeated(node, min: min(lower, 64), max: min(upper, 64))
            default:
                return node
            }
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private extension String {
    var capitalizingFirstLetter: String {
        guard let first else { return self }
        return first.uppercased() + dropFirst()
    }
}

enum QuickLauncherTranslation {
    /// Resolves the translation provider used for launcher variable naming.
    /// Respects Google / Youdao / Baidu / Tencent / AI / Apple settings and
    /// falls back to Google if a keyed provider lacks credentials so macOS
    /// never prompts to download Apple's offline language packs unexpectedly.
    static func effectiveProvider(
        configured: TranslationProvider,
        aiConfigured: Bool,
        aiHasCredentials: Bool,
        youdaoReady: Bool = false,
        baiduReady: Bool = false,
        tencentReady: Bool = false
    ) -> TranslationProvider {
        switch configured {
        case .google:
            return .google
        case .youdao:
            return youdaoReady ? .youdao : .google
        case .baidu:
            return baiduReady ? .baidu : .google
        case .tencent:
            return tencentReady ? .tencent : .google
        case .ai:
            return (aiConfigured && aiHasCredentials) ? .ai : .google
        case .apple:
            return .apple
        }
    }
}

// MARK: - Text Case & Chinese Financial Uppercase Converter

enum TextCaseStyle: String, CaseIterable, Hashable, Identifiable, Sendable {
    case uppercase
    case lowercase
    case titleCase
    case sentenceCase
    case swapCase
    case chineseRMB

    var id: String { rawValue }

    var title: String {
        switch self {
        case .uppercase: return "全大写"
        case .lowercase: return "全小写"
        case .titleCase: return "首字母大写"
        case .sentenceCase: return "句首大写"
        case .swapCase: return "大小写反转"
        case .chineseRMB: return "中文金额大写"
        }
    }

    var badge: String {
        switch self {
        case .uppercase: return "UPPER"
        case .lowercase: return "lower"
        case .titleCase: return "Title"
        case .sentenceCase: return "Sentence"
        case .swapCase: return "sWAP"
        case .chineseRMB: return "RMB"
        }
    }

    var symbol: String {
        switch self {
        case .uppercase: return "textformat.size.larger"
        case .lowercase: return "textformat.size.smaller"
        case .titleCase: return "textformat.abc"
        case .sentenceCase: return "textformat"
        case .swapCase: return "arrow.up.arrow.down"
        case .chineseRMB: return "yensign.circle"
        }
    }
}

struct TextCaseConversionItem: Equatable, Identifiable, Sendable {
    let style: TextCaseStyle
    let value: String
    var id: String { style.id }
}

enum TextCaseTransformer {
    static func convert(_ input: String, style: TextCaseStyle) -> String? {
        guard !input.isEmpty else { return nil }
        switch style {
        case .uppercase:
            return input.uppercased()
        case .lowercase:
            return input.lowercased()
        case .titleCase:
            return toTitleCase(input)
        case .sentenceCase:
            return toSentenceCase(input)
        case .swapCase:
            return toSwapCase(input)
        case .chineseRMB:
            return toChineseRMB(input)
        }
    }

    static func allConversions(for input: String, preferred: TextCaseStyle? = nil) -> [TextCaseConversionItem] {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var styles: [TextCaseStyle] = []
        if toChineseRMB(trimmed) != nil {
            styles.append(.chineseRMB)
        }
        styles += [.uppercase, .lowercase, .titleCase, .sentenceCase, .swapCase]

        if let preferred, let idx = styles.firstIndex(of: preferred) {
            styles.remove(at: idx)
            styles.insert(preferred, at: 0)
        }

        return styles.compactMap { style in
            guard let value = convert(input, style: style), !value.isEmpty else { return nil }
            return TextCaseConversionItem(style: style, value: value)
        }
    }

    /// Parses inline launcher queries like `dx hello world`, `xx HELLO`, `case hello`, `金额大写 1234.56`.
    static func parseInlineCommand(_ rawQuery: String) -> (preferred: TextCaseStyle?, input: String)? {
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(maxSplits: 1, whereSeparator: \.isWhitespace)
        guard parts.count == 2 else { return nil }
        let token = String(parts[0]).lowercased()
        let body = String(parts[1]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }

        switch token {
        case "dx", "大写", "转大写", "全大写":
            return (.uppercase, body)
        case "xx", "lower", "lowercase", "小写", "转小写", "全小写":
            return (.lowercase, body)
        case "title", "首字母大写":
            return (.titleCase, body)
        case "sentence", "句首大写":
            return (.sentenceCase, body)
        case "swap", "反转大小写", "大小写反转":
            return (.swapCase, body)
        case "rmb", "金额大写", "大写金额":
            return (.chineseRMB, body)
        case "case", "dxx", "大小写", "大小写转换":
            return (nil, body)
        default:
            return nil
        }
    }

    private static func toTitleCase(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        var startOfWord = true
        for ch in input {
            if ch.isLetter {
                result += startOfWord ? ch.uppercased() : ch.lowercased()
                startOfWord = false
            } else if ch.isNumber {
                result.append(ch)
                startOfWord = false
            } else {
                result.append(ch)
                startOfWord = true
            }
        }
        return result
    }

    private static func toSentenceCase(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        var expectCapital = true
        for ch in input {
            if ch.isLetter {
                result += expectCapital ? ch.uppercased() : ch.lowercased()
                expectCapital = false
            } else {
                result.append(ch)
                if ".!?。！？\n\r".contains(ch) {
                    expectCapital = true
                }
            }
        }
        return result
    }

    private static func toSwapCase(_ input: String) -> String {
        var result = ""
        result.reserveCapacity(input.count)
        for ch in input {
            let s = String(ch)
            let upper = s.uppercased()
            let lower = s.lowercased()
            if s == upper && s != lower {
                result += lower
            } else if s == lower && s != upper {
                result += upper
            } else {
                result += s
            }
        }
        return result
    }

    /// Converts a numeric string (e.g. `1234.56`, `10000`, `¥1,200.5`) to Chinese financial RMB uppercase.
    static func toChineseRMB(_ raw: String) -> String? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "￥", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return nil }

        let isNegative = cleaned.hasPrefix("-")
        if isNegative {
            cleaned.removeFirst()
        } else if cleaned.hasPrefix("+") {
            cleaned.removeFirst()
        }
        guard !cleaned.isEmpty else { return nil }

        let parts = cleaned.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let intPartStr = String(parts[0])
        let fracPartStr = parts.count == 2 ? String(parts[1]) : ""
        let isASCIIDigit: (Character) -> Bool = { $0.isASCII && $0.isNumber }
        guard !intPartStr.isEmpty, intPartStr.allSatisfy(isASCIIDigit),
              fracPartStr.allSatisfy(isASCIIDigit), fracPartStr.count <= 2 else {
            return nil
        }

        // Normalize leading zeros and guard max supported range (< 10^12 = 1 trillion).
        let trimmedInt = intPartStr.drop(while: { $0 == "0" })
        guard trimmedInt.count <= 12 else { return nil }
        let intDigits = trimmedInt.isEmpty ? [0] : trimmedInt.compactMap(\.wholeNumberValue)
        guard !intDigits.isEmpty, intDigits.allSatisfy({ (0...9).contains($0) }) else { return nil }

        let jiao = fracPartStr.count >= 1 ? (Array(fracPartStr)[0].wholeNumberValue ?? 0) : 0
        let fen = fracPartStr.count >= 2 ? (Array(fracPartStr)[1].wholeNumberValue ?? 0) : 0
        guard (0...9).contains(jiao), (0...9).contains(fen) else { return nil }

        let cnDigits = ["零", "壹", "贰", "叁", "肆", "伍", "陆", "柒", "捌", "玖"]
        let smallUnits = ["", "拾", "佰", "仟"]
        let bigUnits = ["", "万", "亿"]

        if intDigits == [0] && jiao == 0 && fen == 0 {
            return "零元整"
        }

        var intResult = ""
        if intDigits != [0] {
            // Split into 4-digit groups from right to left.
            var groups: [[Int]] = []
            var idx = intDigits.count
            while idx > 0 {
                let start = max(0, idx - 4)
                groups.insert(Array(intDigits[start..<idx]), at: 0)
                idx = start
            }

            var pendingZero = false
            for (gIndex, group) in groups.enumerated() {
                let unitPos = groups.count - 1 - gIndex
                let groupHasNonZero = group.contains { $0 != 0 }
                if !groupHasNonZero {
                    if !intResult.isEmpty { pendingZero = true }
                    continue
                }
                if pendingZero || (!intResult.isEmpty && group.count == 4 && group[0] == 0) {
                    intResult += "零"
                    pendingZero = false
                }
                var groupStr = ""
                var zeroInGroup = false
                for (dIdx, d) in group.enumerated() {
                    let pos = group.count - 1 - dIdx
                    if d == 0 {
                        if !groupStr.isEmpty { zeroInGroup = true }
                    } else {
                        if zeroInGroup {
                            groupStr += "零"
                            zeroInGroup = false
                        }
                        groupStr += cnDigits[d] + smallUnits[pos]
                    }
                }
                intResult += groupStr + bigUnits[unitPos]
            }
            intResult += "元"
        }

        var fracResult = ""
        if jiao == 0 && fen == 0 {
            fracResult = "整"
        } else {
            if jiao > 0 {
                fracResult += cnDigits[jiao] + "角"
            } else if !intResult.isEmpty && fen > 0 {
                fracResult += "零"
            }
            if fen > 0 {
                fracResult += cnDigits[fen] + "分"
            }
        }

        let prefix = isNegative ? "负" : ""
        return prefix + intResult + fracResult
    }
}

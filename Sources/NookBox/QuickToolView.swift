import AppKit
import SwiftUI
import Translation

enum LauncherActiveMode: Equatable, Hashable {
    case variable(VariableNamingStyle)
    case codec(EncodingMode)
    case randomAll
    case color
    case timestamp
    case textCase(preferred: TextCaseStyle? = nil)
    case files
    case web

    var id: String {
        switch self {
        case .variable(let style): return "mode.var.\(style.rawValue)"
        case .codec(let mode): return "mode.codec.\(mode.rawValue)"
        case .randomAll: return "mode.randomAll"
        case .color: return "mode.color"
        case .timestamp: return "mode.timestamp"
        case .textCase(let preferred):
            return preferred.map { "mode.textCase.\($0.rawValue)" } ?? "mode.textCase"
        case .files: return "mode.files"
        case .web: return "mode.web"
        }
    }

    var title: String {
        switch self {
        case .variable(let style): return L(style.title)
        case .codec(let mode): return mode.title
        case .randomAll: return L("随机数据")
        case .color: return L("颜色转换")
        case .timestamp: return L("时间戳")
        case .textCase(let preferred): return preferred.map { L($0.title) } ?? L("大小写转换")
        case .files: return L("文件搜索")
        case .web: return L("快速网址")
        }
    }

    var badge: String {
        switch self {
        case .variable(let style): return style.shortcut
        case .codec(.base64): return "b64"
        case .codec(.url): return "url"
        case .codec(.unicode): return "uni"
        case .codec(.hex): return "hex"
        case .randomAll: return "random"
        case .color: return "color"
        case .timestamp: return "ts"
        case .textCase(.uppercase): return "dx"
        case .textCase(.lowercase): return "xx"
        case .textCase(.titleCase): return "title"
        case .textCase(.sentenceCase): return "sent"
        case .textCase(.swapCase): return "swap"
        case .textCase(.chineseRMB): return "rmb"
        case .textCase(nil): return "case"
        case .files: return "file"
        case .web: return "web"
        }
    }

    var symbol: String {
        switch self {
        case .variable(let style): return QuickLauncherCommand.variable(style).symbol
        case .codec: return "chevron.left.forwardslash.chevron.right"
        case .randomAll: return "dice"
        case .color: return "paintpalette"
        case .timestamp: return "clock"
        case .textCase: return "textformat"
        case .files: return "doc.text.magnifyingglass"
        case .web: return "globe"
        }
    }

    var detail: String {
        switch self {
        case .variable:
            return L("中文先译成英文，同时生成 5 种变量命名并支持 ⌘1~⌘5 复制")
        case .codec(.base64):
            return L("输入文本或 Base64，自动编码与解码")
        case .codec(.url):
            return L("输入文本或 URL 编码，自动转换")
        case .codec(.unicode):
            return L("输入文本或 \\uXXXX，自动转换 Unicode")
        case .codec(.hex):
            return L("输入文本或十六进制编码，自动转换")
        case .randomAll:
            return L("查看全部 12 种假数据生成器（姓名、身份证、银行卡、时间戳等）")
        case .color:
            return L("输入 #HEX、rgb() 或 hsl() 即时互转色值")
        case .timestamp:
            return L("输入时间戳或日期（如 2026-12-12 18:00:00）即时互转")
        case .textCase:
            return L("全大写 / 全小写 / 首字母大写 / 句首大写 / 反转 / 中文金额大写（留空自动读取剪贴板）")
        case .files:
            return L("使用本机索引快速检索文件名并打开")
        case .web:
            return L("浏览常用网址收藏，或直接输入域名在浏览器中打开")
        }
    }

    var placeholder: String {
        switch self {
        case .variable:
            return L("输入中文或英文词组，回车复制变量名")
        case .codec(.base64):
            return L("输入文本或 Base64，自动编码与解码")
        case .codec(.url):
            return L("输入文本或 URL 编码，自动转换")
        case .codec(.unicode):
            return L("输入文本或 \\uXXXX，自动转换 Unicode")
        case .codec(.hex):
            return L("输入文本或十六进制编码，自动转换")
        case .randomAll:
            return L("筛选数据类型，或按 ⌘R 刷新全部")
        case .color:
            return L("输入色值，例如 #0C6EF3 或 rgb(12, 110, 243)")
        case .timestamp:
            return L("留空取当前时间，或输入时间戳 / yyyy-MM-dd HH:mm:ss")
        case .textCase:
            return L("留空转换剪贴板内容，或输入任意文本 / 数字金额…")
        case .files:
            return L("输入文件名关键词搜索本机文件…")
        case .web:
            return L("搜索常用网址，或输入 github.com / localhost:3000 打开…")
        }
    }

    var accentColor: Color {
        switch self {
        case .variable: return Palette.accent
        case .codec: return Color(nsColor: NSColor(srgbRed: 0.49, green: 0.32, blue: 0.94, alpha: 1))
        case .randomAll: return Palette.success
        case .color: return Color(nsColor: NSColor(srgbRed: 0.94, green: 0.45, blue: 0.14, alpha: 1))
        case .timestamp: return Color(nsColor: NSColor(srgbRed: 0.08, green: 0.62, blue: 0.68, alpha: 1))
        case .textCase: return Color(nsColor: NSColor(srgbRed: 0.38, green: 0.40, blue: 0.95, alpha: 1))
        case .files: return Color(nsColor: NSColor(srgbRed: 0.25, green: 0.50, blue: 0.88, alpha: 1))
        case .web: return Color(nsColor: NSColor(srgbRed: 0.12, green: 0.58, blue: 0.95, alpha: 1))
        }
    }

    static func fromSpaceTrigger(_ rawToken: String) -> Self? {
        let lower = rawToken.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        if let style = VariableNamingStyle.fromCommand(lower) {
            return .variable(style)
        }
        switch lower {
        case "b64", "base64":
            return .codec(.base64)
        case "url", "urlencode":
            return .codec(.url)
        case "unicode", "uni":
            return .codec(.unicode)
        case "hex":
            return .codec(.hex)
        case "color", "rgb", "hsl", "ys", "颜色", "色值":
            return .color
        case "ts", "time", "timestamp", "sjc", "时间戳":
            return .timestamp
        case "case", "dxx", "大小写", "大小写转换":
            return .textCase()
        case "dx", "upper", "uppercase", "大写", "转大写":
            return .textCase(preferred: .uppercase)
        case "xx", "lower", "lowercase", "小写", "转小写":
            return .textCase(preferred: .lowercase)
        case "title", "首字母大写":
            return .textCase(preferred: .titleCase)
        case "swap", "反转大小写":
            return .textCase(preferred: .swapCase)
        case "rmb", "金额大写", "大写金额":
            return .textCase(preferred: .chineseRMB)
        case "file", "find", "wj", "文件", "找文件":
            return .files
        case "web", "site", "bm", "bookmark", "书签", "常用网址", "打开网址", "网址直达":
            return .web
        default:
            if QuickLauncherCommand.isAllRandomKeyword(lower) {
                return .randomAll
            }
            return nil
        }
    }

    /// Modes discoverable as direct tag-entry cards during normal search.
    static func matchingEntryModes(_ rawQuery: String) -> [Self] {
        let lower = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return [] }
        let candidates: [(Self, [String])] = [
            (.codec(.base64), ["b64", "base64"]),
            (.codec(.url), ["url", "urlencode"]),
            (.codec(.unicode), ["unicode", "uni"]),
            (.codec(.hex), ["hex"]),
            (.color, ["color", "rgb", "hsl", "ys", "颜色", "色值", "颜色转换"]),
            (.timestamp, ["ts", "time", "timestamp", "sjc", "时间戳"]),
            (.textCase(), ["case", "dxx", "dx", "xx", "lower", "lowercase", "title", "swap", "rmb", "大小写", "大小写转换", "大写", "小写", "转大写", "转小写", "金额大写", "大写金额"]),
            (.files, ["file", "find", "wj", "文件", "文件搜索"]),
            (.web, ["web", "site", "bm", "bookmark", "书签", "常用网址", "打开网址", "网址直达", "快速网址"]),
            (.randomAll, ["random", "mock", "faker", "sj", "随机", "随机数据", "假数据", "测试数据"])
        ]
        var scored: [(Self, Int)] = []
        for (mode, keywords) in candidates {
            if keywords.contains(lower) {
                scored.append((mode, 0))
            } else if lower.count >= 2, keywords.contains(where: { $0.hasPrefix(lower) }) {
                scored.append((mode, 1))
            } else if lower.count >= 2, mode.title.lowercased().contains(lower) {
                scored.append((mode, 2))
            }
        }
        return scored.sorted { $0.1 < $1.1 }.map(\.0)
    }
}

enum LauncherBuiltinAction: String, CaseIterable, Identifiable {
    case toolbox
    case markdownEditor
    case qrGenerator
    case pdfTools
    case imageWatermark
    case codeConverter
    case colorPicker
    case regionCapture
    case ocrCapture
    case captureTranslate
    case scrollCapture
    case recordMP4
    case recordGIF
    case clipboard
    case quickActions
    case plugins
    case textTranslate
    case settings

    var id: String { rawValue }

    /// Native plugin corresponding to this legacy launcher action, if any.
    var linkedNativePluginID: NativePluginID? {
        switch self {
        case .markdownEditor: return .markdown
        case .qrGenerator: return .qrcode
        case .pdfTools: return .pdf
        case .imageWatermark: return .watermark
        case .codeConverter: return .codeConvert
        case .colorPicker: return .colorPicker
        case .clipboard: return .clipboard
        case .quickActions: return .quickActions
        case .textTranslate: return .textTranslation
        default: return nil
        }
    }

    var title: String {
        switch self {
        case .toolbox: return L("工具箱")
        case .markdownEditor: return L("Markdown 编辑与查看")
        case .qrGenerator: return L("二维码生成")
        case .pdfTools: return L("PDF 工具")
        case .imageWatermark: return L("图片去水印 / 加水印")
        case .codeConverter: return L("代码语言转换")
        case .colorPicker: return L("屏幕取色")
        case .regionCapture: return L("区域截图")
        case .ocrCapture: return L("截图识别文字")
        case .captureTranslate: return L("截图并翻译")
        case .scrollCapture: return L("长截图")
        case .recordMP4: return L("录制 MP4 视频")
        case .recordGIF: return L("录制 GIF 动图")
        case .clipboard: return L("剪贴板历史")
        case .quickActions: return L("快捷操作")
        case .plugins: return L("插件中心")
        case .textTranslate: return L("文字翻译")
        case .settings: return L("偏好设置")
        }
    }

    var detail: String {
        switch self {
        case .toolbox: return L("JSON、Markdown、Base64、URL 与编码转换")
        case .markdownEditor: return L("分栏实时预览、格式工具栏、大纲目录与 HTML/PDF 导出")
        case .qrGenerator: return L("输入链接或文本，自定义样式生成二维码")
        case .pdfTools: return L("文件转 PDF（图片/Word/Markdown/文本）与修改 PDF 页面/批注/水印")
        case .imageWatermark: return L("涂抹或框选去除图片水印，或添加文字与 Logo 水印")
        case .codeConverter: return L("JS ↔ TS、Java ↔ Go、Python、Swift 等编程语言互转")
        case .colorPicker: return L("在屏幕任意位置吸取颜色，自动复制 HEX 色值到剪贴板")
        case .regionCapture: return L("框选屏幕区域进行标注、OCR 或原图翻译")
        case .ocrCapture: return L("框选屏幕区域直接识别提取文字")
        case .captureTranslate: return L("框选屏幕文字并直接翻译")
        case .scrollCapture: return L("滚动页面拼接生成完整长图")
        case .recordMP4: return L("框选区域录制高清 MP4 视频")
        case .recordGIF: return L("框选区域录制轻量 GIF 动图")
        case .clipboard: return L("搜索并粘贴最近的剪贴板记录")
        case .quickActions: return L("管理自定义快捷操作与测试数据")
        case .plugins: return L("搜索、下载安装与导入扩展插件，并可在启动台单独窗口打开")
        case .textTranslate: return L("打开双栏文本翻译窗口")
        case .settings: return L("配置快捷键、翻译服务与右键增强")
        }
    }

    var symbol: String {
        switch self {
        case .toolbox: return "wrench.and.screwdriver"
        case .markdownEditor: return "doc.plaintext"
        case .qrGenerator: return "qrcode"
        case .pdfTools: return "doc.richtext"
        case .imageWatermark: return "drop.halffull"
        case .codeConverter: return "chevron.left.forwardslash.chevron.right"
        case .colorPicker: return "eyedropper"
        case .regionCapture: return "viewfinder"
        case .ocrCapture: return "text.viewfinder"
        case .captureTranslate: return "character.bubble"
        case .scrollCapture: return "arrow.up.and.down.viewfinder"
        case .recordMP4: return "record.circle"
        case .recordGIF: return "sparkles.rectangle.stack"
        case .clipboard: return "doc.on.clipboard"
        case .quickActions: return "bolt.fill"
        case .plugins: return "puzzlepiece.extension"
        case .textTranslate: return "globe"
        case .settings: return "gearshape"
        }
    }

    var keywords: [String] {
        switch self {
        case .toolbox:
            return ["json", "工具箱", "编码", "解码", "diff", "比对", "文本比对", "代码比对", "toolbox", "gjx"]
        case .markdownEditor:
            return ["md", "markdown", "md查看", "md编辑", "markdown编辑器", "文档查看", "文档编写"]
        case .qrGenerator:
            return ["qr", "qrcode", "二维码", "生成二维码", "链接转二维码", "ewm", "草料"]
        case .pdfTools:
            return ["pdf", "转pdf", "文件转pdf", "编辑pdf", "修改pdf", "合并pdf", "pdf工具"]
        case .imageWatermark:
            return ["watermark", "水印", "去水印", "加水印", "图片去水印", "图片加水印", "qsy", "jsy"]
        case .codeConverter:
            return ["语言转换", "代码转换", "js转ts", "ts转js", "java转go", "go转java", "js2ts", "java2go", "convert"]
        case .colorPicker:
            return ["color", "pick", "picker", "eyedropper", "取色", "吸色", "屏幕取色", "页面取色", "qs"]
        case .regionCapture:
            return ["截图", "区域截图", "screenshot", "capture", "ss", "jt"]
        case .ocrCapture:
            return ["截图识别文字", "识别文字", "文字识别", "识字", "ocr", "szt", "wzsb"]
        case .captureTranslate:
            return ["截图翻译", "截图并翻译", "翻译截图", "jtfy"]
        case .scrollCapture:
            return ["长截图", "滚动截图", "scrollcapture", "cjt"]
        case .recordMP4:
            return ["录屏", "录制视频", "录制mp4", "record", "mp4", "lp"]
        case .recordGIF:
            return ["gif", "录制gif", "动图", "dtlz"]
        case .clipboard:
            return ["剪贴板", "剪切板", "剪贴板历史", "clipboard", "cb", "jtb"]
        case .quickActions:
            return ["快捷操作", "测试数据", "quickactions", "kjcz"]
        case .plugins:
            return ["plugin", "plugins", "插件", "插件中心", "插件市场", "导入插件", "cj"]
        case .textTranslate:
            return ["文字翻译", "文本翻译", "翻译", "translate", "fy"]
        case .settings:
            return ["偏好设置", "设置", "preferences", "settings", "sz"]
        }
    }

    static func matching(_ rawQuery: String) -> [Self] {
        let lower = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return [] }
        let scored = allCases.compactMap { action -> (Self, Int)? in
            if action.keywords.contains(lower) || action.title.lowercased() == lower {
                return (action, 0)
            }
            if action.keywords.contains(where: { $0.hasPrefix(lower) }) ||
                action.title.lowercased().hasPrefix(lower) {
                return (action, 1)
            }
            if lower.count >= 2,
               (action.keywords.contains(where: { $0.contains(lower) }) ||
                action.title.lowercased().contains(lower)) {
                return (action, 2)
            }
            return nil
        }
        return scored.sorted { $0.1 < $1.1 }.map(\.0)
    }
}

/// Merged launcher: opens local apps and files, and keeps the quick-input
/// commands (variable naming, random test data and user-defined quick actions).
struct QuickToolView: View {
    @ObservedObject var model: AppModel
    /// Copies the value, then pastes it at the caret of the app the launcher
    /// was opened from. Falls back to a plain copy when there is no text field.
    let onInsert: (String) -> String?
    /// Closes the launcher. `restoreFocus` is false when the launcher handed
    /// off focus to another window or launched an external app/file/folder.
    let onClose: (_ restoreFocus: Bool) -> Void
    let onHeightChange: (CGFloat) -> Void

    @StoredState private var query = ""
    @StoredState private var activeMode: LauncherActiveMode?
    @StoredState private var selectedIndex = 0
    @StoredState private var generatedValues: [RandomDataType: String] = [:]
    @StoredState private var customValues: [UUID: String] = [:]
    @StoredState private var errorMessage: String?
    @StoredState private var translatedChinese = ""
    @StoredState private var translatedEnglish = ""
    @StoredState private var requestedChinese = ""
    @StoredState private var isTranslatingChinese = false
    @StoredState private var translationError: String?
    @StoredState private var translationSerial = 0
    @StoredState private var translationConfiguration: TranslationSession.Configuration?
    @StoredState private var translationTask: Task<Void, Never>?
    @StoredState private var translationTimeoutTask: Task<Void, Never>?
    @StoredState private var fileEntries: [LauncherEntry] = []
    @StoredState private var fileEntriesQuery = ""
    @StoredState private var fileSearchTask: Task<Void, Never>?
    @StoredState private var codecPreview: (request: LauncherCodecRequest, encoded: String, decoded: Result<String, Error>)?
    @StoredState private var reportedHeight: CGFloat = QuickToolView.collapsedHeight
    @StoredState private var shrinkTask: Task<Void, Never>?
    @StateObject private var index = LauncherIndex.shared
    @ObservedObject private var pluginManager = PluginManager.shared
    @FocusState private var inputFocused: Bool

    static let panelWidth: CGFloat = 640
    static let collapsedHeight: CGFloat = 66
    private let rowHeight: CGFloat = 46
    private let rowSpacing: CGFloat = 3
    private let maxVisibleRows = 8
    private let maximumCommandResults = 4
    private let maximumEntries = 5

    private enum Row: Identifiable {
        case command(QuickLauncherCommand)
        case custom(CustomQuickAction)
        case modeEntry(LauncherActiveMode)
        case entry(LauncherEntry)
        case nativePlugin(NativePluginDescriptor)
        case plugin(InstalledPlugin)
        case systemSetting(SystemSettingEntry)
        case builtin(LauncherBuiltinAction)
        case system(SystemPowerAction)
        case codec(decoding: Bool)
        case color(LauncherColorPreview, LauncherColorPreview.Item)
        case timestamp(title: String, detail: String, value: String)
        case textCase(item: TextCaseConversionItem, fromClipboard: Bool)
        case localIP(LocalIPAddress)
        case openURL(URL)
        case bookmark(QuickURLBookmark)
        case saveBookmark(URL)

        var id: String {
            switch self {
            case .command(let command): return command.id
            case .custom(let action): return "custom.\(action.id.uuidString)"
            case .modeEntry(let mode): return mode.id
            case .entry(let entry): return entry.id
            case .nativePlugin(let descriptor): return "native.\(descriptor.id)"
            case .plugin(let plugin): return "plugin.\(plugin.id)"
            case .systemSetting(let entry): return "syssetting.\(entry.id)"
            case .builtin(let action): return "builtin.\(action.id)"
            case .system(let action): return "system.\(action.id)"
            case .codec(let decoding): return decoding ? "codec.decode" : "codec.encode"
            case .color(_, let item): return "color.\(item.id)"
            case .timestamp(let title, _, _): return "ts.\(title)"
            case .textCase(let item, _): return "case.\(item.id)"
            case .localIP(let item): return "localip.\(item.id)"
            case .openURL(let url): return "openurl.\(url.absoluteString)"
            case .bookmark(let item): return "bookmark.\(item.id.uuidString)"
            case .saveBookmark(let url): return "savebm.\(url.absoluteString)"
            }
        }
    }

    private var effectiveCodecRequest: LauncherCodecRequest? {
        if case .codec(let mode) = activeMode {
            let prefix: String
            switch mode {
            case .base64: prefix = "b64"
            case .url: prefix = "url"
            case .unicode: prefix = "unicode"
            case .hex: prefix = "hex"
            }
            return LauncherCodecRequest("\(prefix) \(query)")
        }
        return LauncherCodecRequest(query)
    }

    private var invocation: QuickLauncherInvocation? {
        switch activeMode {
        case .variable(let style):
            return QuickLauncherInvocation(command: .variable(style), argument: trimmedQuery)
        case .codec, .randomAll, .color, .timestamp, .textCase, .files, .web:
            return nil
        case nil:
            return QuickLauncherParser.invocation(from: query)
        }
    }

    /// Custom actions whose keyword or title matches the current query.
    private var matchingCustomActions: [CustomQuickAction] {
        let value = trimmedQuery.lowercased()
        guard !value.isEmpty, activeMode == nil else { return [] }
        return model.customQuickActions.filter { action in
            action.normalizedKeyword == value ||
                action.normalizedTitle.lowercased().contains(value) ||
                (!action.normalizedKeyword.isEmpty && action.normalizedKeyword.contains(value))
        }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matchingCommands: [QuickLauncherCommand] {
        let value = trimmedQuery.lowercased()
        guard !value.isEmpty else { return [] }
        let token = value.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? value
        let scored = QuickLauncherCommand.all.compactMap { command -> (QuickLauncherCommand, Int)? in
            if command.aliases.contains(where: { $0.lowercased() == value }) { return (command, 0) }
            if command.trigger.lowercased() == token { return (command, 1) }
            if command.aliases.contains(where: { $0.lowercased().hasPrefix(token) }) { return (command, 2) }
            if command.title.lowercased().contains(value) { return (command, 3) }
            if token.count >= 2, command.aliases.contains(where: { $0.lowercased().contains(token) }) { return (command, 4) }
            return nil
        }
        return scored.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private var rows: [Row] {
        // 1. Sub-input active Tag modes (focused, zero irrelevant app clutter)
        if let activeMode {
            switch activeMode {
            case .variable(let primary):
                let others = VariableNamingStyle.allCases.filter { $0 != primary }
                return ([primary] + others).map { .command(.variable($0)) }
            case .codec:
                if let request = effectiveCodecRequest {
                    return request.input.isEmpty
                        ? [.codec(decoding: false)]
                        : [.codec(decoding: false), .codec(decoding: true)]
                }
                return []
            case .randomAll:
                let filter = trimmedQuery.lowercased()
                let types = RandomDataType.allCases.filter { type in
                    guard !filter.isEmpty else { return true }
                    let cmd = QuickLauncherCommand.random(type)
                    return type.title.lowercased().contains(filter) ||
                        cmd.trigger.lowercased().contains(filter) ||
                        cmd.aliases.contains { $0.lowercased().contains(filter) }
                }
                return types.map { .command(.random($0)) }
            case .color:
                guard !trimmedQuery.isEmpty else { return [] }
                let normalized = (!trimmedQuery.hasPrefix("#") && !trimmedQuery.contains("(") &&
                                  (trimmedQuery.count == 3 || trimmedQuery.count == 6 || trimmedQuery.count == 8))
                    ? "#\(trimmedQuery)" : trimmedQuery
                if let color = LauncherColorPreview.parse(normalized) {
                    return color.items.map { .color(color, $0) }
                }
                return []
            case .timestamp:
                let preview = trimmedQuery.isEmpty
                    ? LauncherTimestampPreview.current()
                    : LauncherTimestampPreview.parseFlexible(trimmedQuery)
                guard let ts = preview else { return [] }
                return [
                    .timestamp(title: L("本地时间"), detail: "yyyy-MM-dd HH:mm:ss", value: ts.localDateTime),
                    .timestamp(title: "ISO 8601 (UTC)", detail: L("标准国际时间"), value: ts.iso8601UTC),
                    .timestamp(title: L("Unix 时间戳（秒）"), detail: L("10 位时间戳"), value: ts.unixSeconds),
                    .timestamp(title: L("Unix 时间戳（毫秒）"), detail: L("13 位时间戳"), value: ts.unixMilliseconds)
                ]
            case .textCase(let preferred):
                let clipboardText: String? = {
                    guard trimmedQuery.isEmpty,
                          let raw = NSPasteboard.general.string(forType: .string)?
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                          !raw.isEmpty, raw.count <= 500 else { return nil }
                    return raw
                }()
                let source = !trimmedQuery.isEmpty ? trimmedQuery : (clipboardText ?? "")
                guard !source.isEmpty else { return [] }
                let fromClipboard = trimmedQuery.isEmpty
                return TextCaseTransformer.allConversions(for: source, preferred: preferred).map {
                    .textCase(item: $0, fromClipboard: fromClipboard)
                }
            case .files:
                if trimmedQuery.isEmpty {
                    return index.recentLocalFiles(limit: maxVisibleRows).map(Row.entry)
                }
                return mergedLocalFiles(limit: maxVisibleRows, allowSingleCharacter: true, excludeApps: false).map(Row.entry)
            case .web:
                var items: [Row] = []
                if let url = LauncherURLHelper.parse(trimmedQuery) {
                    items.append(.openURL(url))
                    let alreadySaved = model.quickURLBookmarks.contains {
                        $0.urlString.lowercased() == url.absoluteString.lowercased()
                    }
                    if !alreadySaved {
                        items.append(.saveBookmark(url))
                    }
                }
                items += model.matchingQuickURLBookmarks(trimmedQuery).prefix(maxVisibleRows).map(Row.bookmark)
                return items
            }
        }

        if trimmedQuery.isEmpty {
            return []
        }

        // 2. Direct codec commands (`b64 ...`, `url ...`, `unicode ...`, `hex ...`)
        if let request = effectiveCodecRequest {
            return request.input.isEmpty ? [.codec(decoding: false)] : [.codec(decoding: false), .codec(decoding: true)]
        }

        // 2b. Inline case conversion commands (`dx ...`, `xx ...`, `case ...`, `大小写 ...`, `金额大写 ...`)
        if let inlineCase = TextCaseTransformer.parseInlineCommand(trimmedQuery) {
            return TextCaseTransformer.allConversions(for: inlineCase.input, preferred: inlineCase.preferred).map {
                .textCase(item: $0, fromClipboard: false)
            }
        }

        // 3. Instant color converter (`#0C6EF3`, `rgb(...)`, `hsl(...)`)
        if let color = LauncherColorPreview.parse(trimmedQuery) {
            return color.items.map { .color(color, $0) }
        }

        // 4. Instant pasted Unix timestamp converter (10 or 13 digits)
        if let ts = LauncherTimestampPreview.parse(trimmedQuery) {
            let altUnitTitle = trimmedQuery.count == 13 ? L("Unix 时间戳（秒）") : L("Unix 时间戳（毫秒）")
            let altUnitValue = trimmedQuery.count == 13 ? ts.unixSeconds : ts.unixMilliseconds
            return [
                .timestamp(title: L("本地时间"), detail: "yyyy-MM-dd HH:mm:ss", value: ts.localDateTime),
                .timestamp(title: "ISO 8601 (UTC)", detail: L("标准国际时间"), value: ts.iso8601UTC),
                .timestamp(title: altUnitTitle, detail: L("转换时间精度"), value: altUnitValue)
            ]
        }

        // 5. File system path navigation (`/Users/...`, `~/...`)
        if trimmedQuery.hasPrefix("/") || trimmedQuery.hasPrefix("~/") || trimmedQuery == "~" {
            let path = (trimmedQuery as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: path)
            var isDirectory: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            let detail: String
            if exists {
                detail = isDirectory.boolValue ? L("文件夹 · 回车打开") : L("文件 · 回车在访达中显示")
            } else {
                detail = L("路径不存在 · 回车打开上级文件夹")
            }
            return [.entry(LauncherEntry(kind: .path, title: path,
                                         subtitle: detail, url: url))]
        }

        // 5b. Direct website URL / domain / localhost opener (`github.com`, `https://...`, `localhost:3000`)
        if let url = LauncherURLHelper.parse(trimmedQuery) {
            var webRows: [Row] = [.openURL(url)]
            let matchingBookmarks = model.matchingQuickURLBookmarks(trimmedQuery)
            let alreadySaved = model.quickURLBookmarks.contains {
                $0.urlString.lowercased() == url.absoluteString.lowercased()
            }
            if !alreadySaved {
                webRows.append(.saveBookmark(url))
            }
            webRows += matchingBookmarks.prefix(3).map(Row.bookmark)
            return webRows
        }

        // 6. All-random keyword (`random`, `随机数据`, `假数据`)
        if QuickLauncherCommand.isAllRandomKeyword(trimmedQuery) {
            let matchingApps = index.matchingApplications(trimmedQuery, limit: 3, allowFuzzy: false)
                .filter { $0.searchTerms.contains(trimmedQuery.lowercased()) }
                .map(Row.entry)
            return matchingApps + RandomDataType.allCases.map { .command(.random($0)) }
        }

        // 7. Exact custom action keyword (`testuser`) wins over everything below.
        if pluginManager.isNativeEnabled(.quickActions),
           let action = model.customQuickAction(matching: trimmedQuery) {
            return [.custom(action)]
        }

        // 8. Local machine addresses (`ip`) before the random sample generator.
        if LocalNetworkInfo.matchesQuery(trimmedQuery) {
            let addresses = LocalNetworkInfo.addresses()
            return addresses.isEmpty ? [.command(.random(.ipv4))] : addresses.map(Row.localIP)
        }

        // 9. Exact command invocation (e.g. `xt`, `dt`, `xh`, `ts`, `name`, or glued `xt用户登录`)
        if let invocation {
            if case .variable(let primary) = invocation.command, !invocation.argument.isEmpty {
                let others = VariableNamingStyle.allCases.filter { $0 != primary }
                return ([primary] + others).map { .command(.variable($0)) }
            }
            var combined: [Row] = [.command(invocation.command)]
            if case .random(.timestamp) = invocation.command {
                combined.append(.modeEntry(.timestamp))
            }
            if pluginManager.isNativeEnabled(.quickActions) {
                combined += matchingCustomActions.map(Row.custom)
            }
            combined += pluginManager.matchingEnabledNativePlugins(trimmedQuery, limit: 3).map(Row.nativePlugin)
            combined += pluginManager.matchingInstalledPlugins(trimmedQuery, limit: 3).map(Row.plugin)
            combined += index.matchingApplications(trimmedQuery, limit: 3, allowFuzzy: false).map(Row.entry)
            return combined
        }

        let lower = trimmedQuery.lowercased()
        if lower == "json" {
            if pluginManager.isNativeEnabled(.json),
               let desc = pluginManager.nativeDescriptor(for: .json) {
                return [.nativePlugin(desc)]
            }
        }
        if lower == "工具箱" || lower == "toolbox" {
            return [.builtin(.toolbox)]
        }

        let nativePluginMatches = pluginManager.matchingEnabledNativePlugins(trimmedQuery, limit: 6)
        let matchedNativeIDs = Set(nativePluginMatches.map(\.nativeID))
        let builtins = LauncherBuiltinAction.matching(trimmedQuery).filter { action in
            if action == .toolbox && pluginManager.enabledToolboxTabRawValues.isEmpty {
                return false
            }
            if let linked = action.linkedNativePluginID {
                if !pluginManager.isNativeEnabled(linked) { return false }
                if matchedNativeIDs.contains(linked) { return false }
            }
            return true
        }
        let exactPlugins = builtins.contains(.plugins) && LauncherBuiltinAction.plugins.keywords.contains(lower)
        let pluginMatches = pluginManager.matchingInstalledPlugins(trimmedQuery, limit: 6)
        let systemMatches = SystemPowerAction.matches(for: trimmedQuery)
        let highPrioritySystem = systemMatches.filter(\.isHighPriority)
        let otherSystem = systemMatches.filter { !$0.isHighPriority }
        let settingMatches = index.matchingSystemSettings(trimmedQuery, limit: maximumEntries)
        let highPrioritySettings = settingMatches.filter(\.isHighPriority)
        let otherSettings = settingMatches.filter { !$0.isHighPriority }

        var result: [Row] = []
        if exactPlugins {
            result.append(.builtin(.plugins))
        }
        // Promote exact-keyword native plugin matches right to the top.
        let promotedNatives = nativePluginMatches.filter { desc in
            desc.manifest.matchScore(for: trimmedQuery) == 0
        }
        let otherNatives = nativePluginMatches.filter { desc in
            desc.manifest.matchScore(for: trimmedQuery) != 0
        }
        let appMatches = index.matchingApplications(trimmedQuery, limit: maximumEntries)
        let exactApps = appMatches.filter { app in
            app.title.lowercased() == lower || app.searchTerms.contains(lower)
        }
        let exactAppIDs = Set(exactApps.map(\.id))
        let prefixApps = appMatches.filter { app in
            !exactAppIDs.contains(app.id) && lower.count >= 2 &&
                (app.title.lowercased().hasPrefix(lower) || app.searchTerms.contains(where: { $0.hasPrefix(lower) }))
        }
        let strongAppIDs = exactAppIDs.union(prefixApps.map(\.id))
        let otherApps = appMatches.filter { !strongAppIDs.contains($0.id) }

        result += promotedNatives.map(Row.nativePlugin)
        result += pluginMatches.map(Row.plugin)
        if pluginManager.isNativeEnabled(.quickActions) {
            result += matchingCustomActions.map(Row.custom)
        }
        result += exactApps.map(Row.entry)
        result += otherNatives.map(Row.nativePlugin)
        result += model.matchingQuickURLBookmarks(trimmedQuery).prefix(4).map(Row.bookmark)
        result += highPrioritySystem.prefix(4).map { .system($0.action) }
        let entryModes = LauncherActiveMode.matchingEntryModes(trimmedQuery)
        result += entryModes.prefix(2).map(Row.modeEntry)
        result += prefixApps.map(Row.entry)
        result += highPrioritySettings.prefix(4).map { .systemSetting($0.entry) }
        result += otherApps.map(Row.entry)
        result += otherSystem.prefix(2).map { .system($0.action) }
        result += otherSettings.prefix(4).map { .systemSetting($0.entry) }
        let remainingBuiltins = exactPlugins
            ? builtins.filter { $0 != .plugins }
            : builtins
        result += remainingBuiltins.prefix(2).map(Row.builtin)
        let appPaths = Set(appMatches.map(\.url.path))
        let localFileMatches = mergedLocalFiles(limit: maximumEntries, allowSingleCharacter: false, excludeApps: true)
            .filter { !appPaths.contains($0.url.path) }
        result += localFileMatches.map(Row.entry)
        result += matchingCommands.prefix(maximumCommandResults).map(Row.command)
        return result
    }

    private var selectedRow: Row? {
        guard !rows.isEmpty else { return nil }
        return rows[min(max(selectedIndex, 0), rows.count - 1)]
    }

    /// Combines instant matches from the cached user-folder index with async
    /// Spotlight + directory search results, avoiding stale-query flicker.
    private func mergedLocalFiles(limit: Int, allowSingleCharacter: Bool, excludeApps: Bool) -> [LauncherEntry] {
        let query = trimmedQuery
        let instant = index.matchingLocalFiles(query, limit: limit, allowSingleCharacter: allowSingleCharacter)
        let asyncHits = fileEntriesQuery == query ? fileEntries : []
        let appPaths = excludeApps ? Set(index.applications.map(\.url.path)) : []
        var seen = Set<String>()
        var merged: [LauncherEntry] = []
        merged.reserveCapacity(limit)
        let ordered = asyncHits.isEmpty ? instant : (asyncHits + instant)
        for entry in ordered {
            let path = entry.url.path
            if excludeApps && appPaths.contains(path) { continue }
            if seen.insert(path).inserted {
                merged.append(entry)
                if merged.count >= limit { break }
            }
        }
        return merged
    }

    private func output(for command: QuickLauncherCommand) -> String {
        switch command {
        case .random(let type):
            return generatedValues[type] ?? ""
        case .variable:
            return variableName(for: command) ?? ""
        }
    }

    /// The argument typed after a variable command (`xt 用户登录` or inside Tag mode).
    private func argument(for command: QuickLauncherCommand) -> String {
        if case .variable = activeMode, case .variable = command {
            return trimmedQuery
        }
        guard let invocation else { return "" }
        if case .variable = invocation.command, case .variable = command {
            return invocation.argument
        }
        guard invocation.command == command else { return "" }
        return invocation.argument
    }

    /// Resolves the variable name for a style, translating Chinese first when
    /// the built-in glossary cannot cover the phrase.
    private func variableName(for command: QuickLauncherCommand) -> String? {
        guard case .variable(let style) = command else { return nil }
        let value = argument(for: command).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        guard ChineseEnglishGlossary.containsChinese(value) else {
            return VariableNameTransformer.convertEnglish(value, style: style)
        }
        guard translatedChinese == value, !translatedEnglish.isEmpty else { return nil }
        return VariableNameTransformer.convertEnglish(translatedEnglish, style: style)
    }

    /// Read-only in the view body; values are seeded by `seedCustomValues()`.
    private func output(for action: CustomQuickAction) -> String {
        customValues[action.id] ?? model.renderQuickActionTemplate(action.template)
    }

    private var hasFooterContent: Bool {
        errorMessage != nil || translationError != nil || isTranslatingChinese
    }

    private var visibleRowCount: Int {
        min(rows.count, maxVisibleRows)
    }

    private var resultsPanelHeight: CGFloat {
        guard !rows.isEmpty else { return 0 }
        let rowsHeight = CGFloat(visibleRowCount) * rowHeight
        let spacing = CGFloat(max(visibleRowCount - 1, 0)) * rowSpacing
        return 12 + rowsHeight + spacing + (hasFooterContent ? 25 : 0)
    }

    private var preferredHeight: CGFloat {
        rows.isEmpty ? Self.collapsedHeight : Self.collapsedHeight + 6 + resultsPanelHeight
    }

    var body: some View {
        VStack(spacing: 6) {
            searchBar
            if !rows.isEmpty {
                resultsPanel
            }
        }
        .padding(6)
        .frame(width: Self.panelWidth, height: preferredHeight, alignment: .top)
        .background(Color.clear)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(model.appearanceMode.preferredColorScheme)
        .onExitCommand {
            if activeMode != nil {
                exitMode()
            } else {
                onClose(true)
            }
        }
        .background {
            QuickTranslationBridge(
                request: requestedChinese,
                configuration: translationConfiguration,
                onResult: finishTranslation
            )
            .id(translationSerial)
        }
        .background(
            QuickToolKeyMonitorBridge { event in
                handleLocalKeyEvent(event)
            }
        )
        .onAppear {
            seedGeneratedValues()
            index.loadIfNeeded()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                inputFocused = true
            }
        }
        .onChange(of: query) { _, newValue in
            if activeMode == nil,
               newValue.hasSuffix(" "),
               !newValue.hasPrefix(" ") {
                let candidate = String(newValue.dropLast())
                if !candidate.contains(where: \.isWhitespace),
                   let triggered = LauncherActiveMode.fromSpaceTrigger(candidate) {
                    enterMode(triggered)
                    return
                }
            }
            refreshQueryEffects()
        }
        .onChange(of: activeMode) { _, _ in
            refreshQueryEffects()
        }
        .task(id: effectiveCodecRequest) {
            codecPreview = nil
            guard let request = effectiveCodecRequest, !request.input.isEmpty else { return }
            let result: (encoded: String, decoded: Result<String, Error>)
            if request.input.utf8.count <= 4096 {
                result = request.preview()
            } else {
                do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
                result = await Task.detached(priority: .userInitiated) { request.preview() }.value
            }
            guard !Task.isCancelled, effectiveCodecRequest == request else { return }
            codecPreview = (request, result.encoded, result.decoded)
        }
        .onChange(of: preferredHeight, initial: true) { _, height in
            reportPanelHeight(height)
        }
        .onDisappear {
            translationTask?.cancel()
            translationTimeoutTask?.cancel()
            fileSearchTask?.cancel()
            shrinkTask?.cancel()
        }
    }

    private func refreshQueryEffects() {
        selectedIndex = 0
        errorMessage = nil
        let effective = effectiveCodecRequest == nil ? invocation : nil
        updateTranslation(for: effective)
        seedRandomValueIfNeeded(for: effective?.command)
        seedCustomValues()
        scheduleFileSearch()
    }

    private func enterMode(_ mode: LauncherActiveMode) {
        activeMode = mode
        if !query.isEmpty {
            query = ""
        } else {
            selectedIndex = 0
            errorMessage = nil
        }
        if case .randomAll = mode {
            seedGeneratedValues()
        }
        if case .files = mode {
            index.refreshLocalFilesIfNeeded()
        }
        inputFocused = true
    }

    private func exitMode() {
        guard activeMode != nil else { return }
        activeMode = nil
        selectedIndex = 0
        errorMessage = nil
        inputFocused = true
    }

    private func handleLocalKeyEvent(_ event: NSEvent) -> Bool {
        guard let window = event.window,
              window.isKeyWindow,
              window is QuickToolPanel else {
            return false
        }
        if let textView = window.firstResponder as? NSTextView, textView.hasMarkedText() {
            return false
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // Esc exits an active Tag mode first; pressing Esc again closes the launcher.
        if event.keyCode == 53, flags.isEmpty {
            if activeMode != nil {
                exitMode()
            } else {
                onClose(true)
            }
            return true
        }

        // Backspace on empty sub-input exits the uTools-style command pill cleanly.
        if event.keyCode == 51, flags.isEmpty, query.isEmpty, activeMode != nil {
            exitMode()
            return true
        }

        // Tab enters sub-input pill mode for commands/codecs, or cycles rows.
        if event.keyCode == 48, flags.isEmpty {
            if tryEnterSubInputFromSelection() {
                return true
            }
            if !rows.isEmpty {
                selectedIndex = (selectedDisplayIndex + 1) % rows.count
                return true
            }
        }

        // ⌘↩ reveals the selected local file, folder, or app in Finder.
        if (event.keyCode == 36 || event.keyCode == 76), flags == .command,
           case .entry(let entry)? = selectedRow,
           entry.kind == .file || entry.kind == .folder || entry.kind == .application {
            if let error = LauncherAction.revealInFinder(entry) {
                errorMessage = error
            } else {
                onClose(false)
            }
            return true
        }

        // ⌘1 .. ⌘9 quick-selects and triggers row 1..9 just like uTools.
        if flags == .command, let chars = event.charactersIgnoringModifiers, chars.count == 1 {
            if let number = Int(chars), (1...9).contains(number) {
                let targetIndex = number - 1
                if targetIndex < rows.count {
                    selectedIndex = targetIndex
                    activateSelection()
                    return true
                }
            }
            if chars.lowercased() == "r", hasRegenerableRowVisible {
                regenerateRandomValues()
                return true
            }
        }

        return false
    }

    /// ⌘R refreshes every random value on screen, including custom actions.
    private var hasRegenerableRowVisible: Bool {
        if case .randomAll = activeMode { return true }
        return rows.contains { row in
            switch row {
            case .command(.random), .custom: return true
            default: return false
            }
        }
    }

    private func regenerateRandomValues() {
        for type in RandomDataType.allCases {
            generatedValues[type] = RandomDataGenerator.generate(type)
        }
        for action in model.customQuickActions {
            customValues[action.id] = model.renderQuickActionTemplate(action.template)
        }
    }

    private func tryEnterSubInputFromSelection() -> Bool {
        guard let selectedRow else { return false }
        switch selectedRow {
        case .command(.variable(let style)):
            if activeMode == nil, argument(for: .variable(style)).isEmpty {
                enterMode(.variable(style))
                return true
            }
            return false
        case .codec:
            if activeMode == nil, let request = effectiveCodecRequest, request.input.isEmpty {
                enterMode(.codec(request.mode))
                return true
            }
            return false
        case .modeEntry(let mode):
            enterMode(mode)
            return true
        default:
            return false
        }
    }

    /// Grow right away but let the panel settle before shrinking, so results
    /// arriving in several batches no longer make the launcher jump up and down.
    private func reportPanelHeight(_ height: CGFloat) {
        if height >= reportedHeight {
            shrinkTask?.cancel()
            shrinkTask = nil
            guard height > reportedHeight else { return }
            reportedHeight = height
            onHeightChange(height)
            return
        }
        if height <= Self.collapsedHeight {
            shrinkTask?.cancel()
            shrinkTask = nil
            reportedHeight = height
            onHeightChange(height)
            return
        }
        shrinkTask?.cancel()
        shrinkTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, height < reportedHeight else { return }
            reportedHeight = height
            onHeightChange(height)
        }
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            if let activeMode {
                activeModePill(activeMode)
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Palette.accent, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            TextField(
                activeMode?.placeholder ?? L("搜索应用、系统设置、文件，或输入快捷语 / #HEX"),
                text: $query
            )
                .textFieldStyle(.plain)
                .font(.system(size: 15, weight: .medium))
                .focused($inputFocused)
                .onSubmit { activateSelection() }
                .onKeyPress(.upArrow) {
                    moveSelection(-1)
                    return .handled
                }
                .onKeyPress(.downArrow) {
                    moveSelection(1)
                    return .handled
                }

            if hasRegenerableRowVisible {
                Button {
                    regenerateRandomValues()
                    inputFocused = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10, weight: .semibold))
                        Text("⌘R")
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    }
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 7)
                    .frame(height: 24)
                    .background(Palette.controlBg, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Palette.line))
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
                .help(L("重新生成随机数据 (⌘R)"))
            }

            if !query.isEmpty {
                Button {
                    query = ""
                    inputFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.muted)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 6))
                .accessibilityLabel("清除输入")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 54)
        .background {
            PorcelainBarBackground(cornerRadius: 12, shadowRadius: 14, shadowY: 5)
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .onTapGesture { inputFocused = true }
        }
    }

    private func activeModePill(_ mode: LauncherActiveMode) -> some View {
        let tint = mode.accentColor
        return HStack(spacing: 6) {
            Image(systemName: mode.symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 21, height: 21)
                .background(tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))

            Text(mode.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)

            Text(mode.badge)
                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(tint)
                .padding(.horizontal, 5)
                .frame(height: 17)
                .background(Palette.panel.opacity(0.95), in: RoundedRectangle(cornerRadius: 4.5, style: .continuous))

            Button {
                exitMode()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 16, height: 16)
                    .background(Palette.ink.opacity(0.06), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("退出当前指令"))
        }
        .padding(.leading, 5)
        .padding(.trailing, 6)
        .frame(height: 32)
        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .stroke(tint.opacity(0.42), lineWidth: 1)
        }
        .fixedSize()
    }

    private var resultsPanel: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(spacing: rowSpacing) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            rowView(row, index: index)
                                .id(row.id)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(height: CGFloat(visibleRowCount) * rowHeight +
                       CGFloat(max(visibleRowCount - 1, 0)) * rowSpacing)
                .onChange(of: selectedDisplayIndex) { _, target in
                    guard target < rows.count else { return }
                    withAnimation(.easeOut(duration: 0.12)) {
                        proxy.scrollTo(rows[target].id, anchor: .center)
                    }
                }
            }

            resultsFooter
        }
        .padding(6)
        .background { PorcelainBarBackground(cornerRadius: 11, shadowRadius: 14, shadowY: 5) }
    }

    @ViewBuilder
    private var resultsFooter: some View {
        if hasFooterContent {
            HStack(spacing: 8) {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Palette.danger).lineLimit(1)
                } else if let translationError {
                    Text(translationError).foregroundStyle(Palette.danger).lineLimit(1)
                } else if isTranslatingChinese {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(L("翻译中"))
                    }
                    .foregroundStyle(Palette.muted)
                }
                Spacer(minLength: 4)
            }
            .font(.system(size: 9))
            .padding(.horizontal, 4)
            .frame(height: 25)
            .overlay(alignment: .top) {
                Rectangle().fill(Palette.line).frame(height: 1)
            }
        }
    }

    @ViewBuilder private func rowView(_ row: Row, index rowIndex: Int) -> some View {
        switch row {
        case .command(let command):
            commandRow(command, index: rowIndex)
        case .custom(let action):
            actionCardRow(
                index: rowIndex,
                symbol: "wand.and.stars",
                title: action.normalizedTitle,
                badge: action.normalizedKeyword.isEmpty ? nil : action.normalizedKeyword,
                detail: output(for: action),
                trailingText: nil,
                actionLabel: L("复制")
            )
        case .modeEntry(let mode):
            actionCardRow(
                index: rowIndex,
                symbol: mode.symbol,
                title: mode.title,
                badge: mode.badge,
                detail: mode.detail,
                trailingText: nil,
                actionLabel: L("进入")
            )
        case .entry(let entry):
            entryRow(entry, index: rowIndex)
        case .nativePlugin(let descriptor):
            actionCardRow(
                index: rowIndex,
                symbol: descriptor.manifest.symbol,
                title: descriptor.manifest.localizedName,
                badge: L("原生插件"),
                detail: descriptor.manifest.localizedDescription,
                trailingText: nil,
                actionLabel: L(descriptor.openButtonTitleKey)
            )
        case .plugin(let plugin):
            actionCardRow(
                index: rowIndex,
                symbol: plugin.manifest.symbol,
                title: plugin.manifest.localizedName,
                badge: L("Web 插件"),
                detail: plugin.manifest.localizedDescription.isEmpty ? plugin.manifest.id : plugin.manifest.localizedDescription,
                trailingText: nil,
                actionLabel: L("打开")
            )
        case .systemSetting(let entry):
            systemSettingRow(entry, index: rowIndex)
        case .builtin(let action):
            actionCardRow(
                index: rowIndex,
                symbol: action.symbol,
                title: action.title,
                badge: nil,
                detail: action.detail,
                trailingText: nil,
                actionLabel: action == .colorPicker ? L("取色") : L("打开")
            )
        case .system(let action):
            actionCardRow(
                index: rowIndex,
                symbol: action.symbol,
                title: action.title,
                badge: action.badge,
                detail: action.detail,
                trailingText: nil,
                actionLabel: action.requiresConfirmation ? L("确认执行") : L("执行"),
                isDestructive: action.isDestructive
            )
        case .codec(let decoding):
            if let request = effectiveCodecRequest {
                if request.input.isEmpty {
                    let codecMode = LauncherActiveMode.codec(request.mode)
                    let example: String = switch request.mode {
                    case .base64: "b64 5L2g5aW9 → 你好"
                    case .url: "url Hello%20World → Hello World"
                    case .unicode: "uni \\u4f60\\u597d → 你好"
                    case .hex: "hex 68656c6c6f → hello"
                    }
                    actionCardRow(
                        index: rowIndex,
                        symbol: "chevron.left.forwardslash.chevron.right",
                        title: request.mode.title,
                        badge: codecMode.badge,
                        detail: example,
                        trailingText: nil,
                        actionLabel: L("进入")
                    )
                } else {
                    let result = codecResult(for: request, decoding: decoding)
                    let title = request.mode.title + " · " + L(decoding ? "解码" : "编码")
                    switch result {
                    case .success(let text):
                        actionCardRow(
                            index: rowIndex,
                            symbol: "chevron.left.forwardslash.chevron.right",
                            title: title,
                            badge: nil,
                            detail: String(text.prefix(180)),
                            trailingText: nil,
                            actionLabel: L("复制")
                        )
                    case .failure(let error):
                        actionCardRow(
                            index: rowIndex,
                            symbol: "exclamationmark.triangle",
                            title: title,
                            badge: nil,
                            detail: error.localizedDescription,
                            trailingText: nil,
                            actionLabel: ""
                        ).disabled(true)
                    case nil:
                        actionCardRow(
                            index: rowIndex,
                            symbol: "ellipsis",
                            title: title,
                            badge: nil,
                            detail: "…",
                            trailingText: nil,
                            actionLabel: ""
                        ).disabled(true)
                    }
                }
            }
        case .color(let color, let item):
            colorRow(color: color, item: item, index: rowIndex)
        case .timestamp(let title, let detail, let value):
            actionCardRow(
                index: rowIndex,
                symbol: "clock",
                title: title,
                badge: nil,
                detail: detail,
                trailingText: value,
                actionLabel: L("复制")
            )
        case .textCase(let item, let fromClipboard):
            actionCardRow(
                index: rowIndex,
                symbol: item.style.symbol,
                title: L(item.style.title),
                badge: item.style.badge,
                detail: fromClipboard ? L("来自当前剪贴板") : item.value,
                trailingText: fromClipboard ? item.value : nil,
                actionLabel: L("复制")
            )
        case .localIP(let item):
            actionCardRow(
                index: rowIndex,
                symbol: "network",
                title: L("本机 IP"),
                badge: item.interface,
                detail: L(item.kind.titleKey),
                trailingText: item.address,
                actionLabel: L("复制")
            )
        case .openURL(let url):
            actionCardRow(
                index: rowIndex,
                symbol: "globe",
                title: L("打开网页"),
                badge: LauncherURLHelper.displayHost(for: url),
                detail: url.absoluteString,
                trailingText: nil,
                actionLabel: L("打开")
            )
        case .bookmark(let bookmark):
            actionCardRow(
                index: rowIndex,
                symbol: "bookmark.fill",
                title: bookmark.title,
                badge: bookmark.keyword.isEmpty ? nil : bookmark.keyword,
                detail: bookmark.urlString,
                trailingText: nil,
                actionLabel: L("打开")
            )
        case .saveBookmark(let url):
            actionCardRow(
                index: rowIndex,
                symbol: "bookmark.badge.plus",
                title: L("收藏到常用网址"),
                badge: LauncherURLHelper.displayHost(for: url),
                detail: url.absoluteString,
                trailingText: nil,
                actionLabel: L("收藏")
            )
        }
    }

    private func codecResult(for request: LauncherCodecRequest, decoding: Bool) -> Result<String, Error>? {
        guard let preview = codecPreview, preview.request == request else { return nil }
        return decoding ? preview.decoded : .success(preview.encoded)
    }

    private func colorRow(color: LauncherColorPreview,
                          item: LauncherColorPreview.Item,
                          index rowIndex: Int) -> some View {
        let selected = rowIndex == selectedDisplayIndex
        return Button {
            selectedIndex = rowIndex
            activateSelection()
        } label: {
            HStack(spacing: 11) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color(.sRGB,
                                red: color.redFraction,
                                green: color.greenFraction,
                                blue: color.blueFraction,
                                opacity: color.alpha))
                    .frame(width: 28, height: 28)
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Palette.ink.opacity(0.18), lineWidth: 1)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(L("颜色转换"))
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(item.label)
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(selected ? Palette.accent : Palette.muted)
                            .padding(.horizontal, 5)
                            .frame(height: 17)
                            .background(selected ? Palette.panel : Palette.background,
                                        in: RoundedRectangle(cornerRadius: 4))
                    }
                    Text(L("点击或按回车复制该格式色值"))
                        .font(.system(size: 9.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                Text(item.value)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(selected ? Palette.ink : Palette.muted)
                    .lineLimit(1)

                shortcutAccessory(rowIndex: rowIndex, selected: selected, showReturn: true)
            }
            .modifier(LauncherRowChrome(selected: selected, height: rowHeight))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { selectedIndex = rowIndex }
        }
        .accessibilityLabel("\(item.label) \(item.value)")
    }

    private func actionCardRow(index rowIndex: Int,
                               symbol: String,
                               title: String,
                               badge: String?,
                               detail: String,
                               trailingText: String?,
                               actionLabel: String,
                               isDestructive: Bool = false) -> some View {
        let selected = rowIndex == selectedDisplayIndex
        let iconTint = isDestructive ? Palette.danger : Palette.accent
        let iconSoftBackground = isDestructive ? Palette.danger.opacity(0.14) : Palette.accentSoft
        return Button {
            selectedIndex = rowIndex
            activateSelection()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(selected ? .white : iconTint)
                    .frame(width: 28, height: 28)
                    .background(selected ? iconTint : iconSoftBackground,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        highlightedText(title, matching: activeMode == nil ? trimmedQuery : "")
                            .font(.system(size: 11.5, weight: .semibold))
                        if let badge {
                            Text(badge)
                                .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(selected ? Palette.accent : Palette.muted)
                                .padding(.horizontal, 5)
                                .frame(height: 17)
                                .background(selected ? Palette.panel : Palette.background,
                                            in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    Text(verbatim: detail)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let trailingText {
                    Text(trailingText)
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(selected ? Palette.ink : Palette.muted)
                        .lineLimit(1)
                } else if !actionLabel.isEmpty {
                    Text(actionLabel)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(selected ? Palette.ink : Palette.muted)
                }
                shortcutAccessory(rowIndex: rowIndex, selected: selected, showReturn: !actionLabel.isEmpty)
            }
            .modifier(LauncherRowChrome(selected: selected, height: rowHeight))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { selectedIndex = rowIndex }
        }
        .accessibilityLabel([title, detail, trailingText ?? actionLabel].joined(separator: " "))
    }

    private func entryRow(_ entry: LauncherEntry, index rowIndex: Int) -> some View {
        let selected = rowIndex == selectedDisplayIndex
        let highlightNeedle = (activeMode == nil || activeMode == .files) ? trimmedQuery : ""
        return Button {
            selectedIndex = rowIndex
            activateSelection()
        } label: {
            HStack(spacing: 11) {
                Image(nsImage: LauncherAction.icon(for: entry))
                    .resizable().scaledToFit()
                    .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    highlightedText(entry.title, matching: highlightNeedle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Text(entry.subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if entry.kind == .file || entry.kind == .folder {
                    Button {
                        if let error = LauncherAction.revealInFinder(entry) {
                            errorMessage = error
                        } else {
                            onClose(false)
                        }
                    } label: {
                        Image(systemName: "folder")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 22, height: 22)
                            .background(Palette.background.opacity(0.85),
                                        in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                    .help(L("在访达中显示 (⌘↩)"))
                    .accessibilityLabel(L("在访达中显示 (⌘↩)"))
                }
                Text(L(entry.kind.title))
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Palette.muted)
                    .padding(.horizontal, 5)
                    .frame(height: 17)
                    .background(Palette.background, in: RoundedRectangle(cornerRadius: 4))
                shortcutAccessory(rowIndex: rowIndex, selected: selected, showReturn: true)
            }
            .modifier(LauncherRowChrome(selected: selected, height: rowHeight))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { selectedIndex = rowIndex }
        }
        .accessibilityLabel("\(entry.title)，\(entry.kind.title)")
    }

    private func systemSettingRow(_ entry: SystemSettingEntry, index rowIndex: Int) -> some View {
        let selected = rowIndex == selectedDisplayIndex
        let tint = Color(hex: entry.tintHex)
        let highlightNeedle = activeMode == nil ? trimmedQuery : ""
        return Button {
            selectedIndex = rowIndex
            activateSelection()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: entry.symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(tint, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .stroke(Color.white.opacity(selected ? 0.45 : 0.16), lineWidth: 1)
                    }
                VStack(alignment: .leading, spacing: 2) {
                    highlightedText(entry.displayTitle, matching: highlightNeedle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    Text(entry.displaySubtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(L("系统设置"))
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(selected ? Palette.accent : Palette.muted)
                    .padding(.horizontal, 5)
                    .frame(height: 17)
                    .background(selected ? Palette.panel : Palette.background,
                                in: RoundedRectangle(cornerRadius: 4))
                shortcutAccessory(rowIndex: rowIndex, selected: selected, showReturn: true)
            }
            .modifier(LauncherRowChrome(selected: selected, height: rowHeight))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { selectedIndex = rowIndex }
        }
        .accessibilityLabel("\(entry.displayTitle)，\(entry.displaySubtitle)")
    }

    private var selectedDisplayIndex: Int {
        min(max(selectedIndex, 0), max(rows.count - 1, 0))
    }

    private func commandRow(_ command: QuickLauncherCommand, index rowIndex: Int) -> some View {
        let selected = rowIndex == selectedDisplayIndex
        let preview = preview(for: command)
        return Button {
            selectedIndex = rowIndex
            activateSelection()
        } label: {
            HStack(spacing: 11) {
                Image(systemName: command.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(selected ? .white : Palette.accent)
                    .frame(width: 28, height: 28)
                    .background(selected ? Palette.accent : Palette.accentSoft,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        highlightedText(L(command.title), matching: activeMode == nil ? trimmedQuery : "")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(command.trigger)
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(selected ? Palette.accent : Palette.muted)
                            .padding(.horizontal, 5)
                            .frame(height: 17)
                            .background(selected ? Palette.panel : Palette.background,
                                        in: RoundedRectangle(cornerRadius: 4))
                    }
                    Text(commandSubtitle(for: command))
                        .font(.system(size: 9.5))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if let preview {
                    Text(preview)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(selected ? Palette.ink : Palette.muted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .frame(maxWidth: 240, alignment: .trailing)
                } else if isTranslatingChinese, selected {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(L("翻译中")).font(.system(size: 9.5))
                    }
                    .foregroundStyle(Palette.muted)
                } else if case .variable = command, argument(for: command).isEmpty {
                    Text(command.example)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                        .lineLimit(1)
                } else {
                    Text("…")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Palette.muted)
                }

                if case .random(let type) = command {
                    Button {
                        generatedValues[type] = RandomDataGenerator.generate(type)
                        inputFocused = true
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Palette.muted)
                            .frame(width: 20, height: 20)
                            .background(Palette.background.opacity(0.8), in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(RoundedRectangle(cornerRadius: 5))
                    }
                    .buttonStyle(FullHitPlainButtonStyle(cornerRadius: 5))
                    .help(L("换一个"))
                }

                shortcutAccessory(rowIndex: rowIndex, selected: selected, showReturn: true)
            }
            .modifier(LauncherRowChrome(selected: selected, height: rowHeight))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering { selectedIndex = rowIndex }
        }
        .accessibilityLabel("\(command.title)，快捷语 \(command.trigger)")
    }

    private func commandSubtitle(for command: QuickLauncherCommand) -> String {
        switch command {
        case .variable:
            return L(command.detail)
        case .random:
            return L(command.detail)
        }
    }

    @ViewBuilder
    private func shortcutAccessory(rowIndex: Int, selected: Bool, showReturn: Bool) -> some View {
        HStack(spacing: 4) {
            if rowIndex < 9 {
                Text("⌘\(rowIndex + 1)")
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(selected ? Palette.accent : Palette.muted.opacity(0.75))
                    .padding(.horizontal, 4)
                    .frame(height: 18)
                    .background(selected ? Palette.panel : Palette.background.opacity(0.7),
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            if showReturn {
                Image(systemName: "return")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(Palette.muted.opacity(selected ? 1 : 0.45))
                    .frame(width: 20, height: 20)
                    .background(selected ? Palette.panel : Color.clear,
                                in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
    }

    private func highlightedText(_ source: String, matching needle: String) -> Text {
        let trimmed = needle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let range = source.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) else {
            return Text(source)
        }
        let prefix = String(source[..<range.lowerBound])
        let match = String(source[range])
        let suffix = String(source[range.upperBound...])
        return Text(prefix) + Text(match).foregroundColor(Palette.accent) + Text(suffix)
    }

    private func preview(for command: QuickLauncherCommand) -> String? {
        switch command {
        case .random(let type):
            return generatedValues[type]
        case .variable:
            return variableName(for: command)
        }
    }

    private func activateSelection() {
        guard let selectedRow else { return }
        switch selectedRow {
        case .entry(let entry):
            if LauncherAction.isCurrentApplication(entry) {
                onClose(false)
                model.showWorkspace?()
            } else if let error = LauncherAction.open(entry) {
                errorMessage = error
            } else {
                // Hand off focus to the newly opened app/file/folder instead
                // of reactivating the previous app behind it.
                onClose(false)
            }
        case .nativePlugin(let descriptor):
            if descriptor.nativeID == .colorPicker {
                onClose(true)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(70))
                    model.openPluginByID?(NativePluginID.colorPicker.rawValue)
                }
            } else {
                onClose(false)
                model.openPluginByID?(descriptor.id)
            }
        case .plugin(let plugin):
            onClose(false)
            model.openPluginByID?(plugin.id)
        case .systemSetting(let entry):
            if let error = SystemSettingsOpener.open(entry) {
                errorMessage = error
            } else {
                onClose(false)
            }
        case .command(let command):
            // A bare variable command (`xt`, `dt`, `xh`...) enters Tag mode instead of copying.
            if case .variable(let style) = command, argument(for: command).isEmpty {
                if activeMode == nil {
                    enterMode(.variable(style))
                } else {
                    inputFocused = true
                }
                return
            }
            copyCommand(command)
        case .custom(let action):
            let value = output(for: action)
            guard !value.isEmpty else { return }
            finishInsert(value)
        case .modeEntry(let mode):
            enterMode(mode)
        case .builtin(let action):
            runBuiltin(action)
        case .system(let action):
            runSystemAction(action)
        case .codec(let decoding):
            guard let request = effectiveCodecRequest else { return }
            if request.input.isEmpty {
                enterMode(.codec(request.mode))
            } else if case .success(let value)? = codecResult(for: request, decoding: decoding) {
                finishInsert(value)
            }
        case .color(_, let item):
            finishInsert(item.value)
        case .timestamp(_, _, let value):
            finishInsert(value)
        case .textCase(let item, _):
            finishInsert(item.value)
        case .localIP(let item):
            finishInsert(item.address)
        case .openURL(let url):
            NSWorkspace.shared.open(url)
            onClose(false)
        case .bookmark(let bookmark):
            guard let url = bookmark.url else { return }
            NSWorkspace.shared.open(url)
            onClose(false)
        case .saveBookmark(let url):
            let host = LauncherURLHelper.displayHost(for: url)
            if model.addQuickURLBookmark(title: host, keyword: "", urlString: url.absoluteString) {
                errorMessage = nil
                enterMode(.web)
                query = ""
            }
        }
    }

    private func runBuiltin(_ action: LauncherBuiltinAction) {
        switch action {
        case .toolbox:
            model.showToolbox?()
            onClose(false)
        case .markdownEditor:
            model.openPluginByID?(NativePluginID.markdown.rawValue)
            onClose(false)
        case .qrGenerator:
            model.openPluginByID?(NativePluginID.qrcode.rawValue)
            onClose(false)
        case .pdfTools:
            model.openPluginByID?(NativePluginID.pdf.rawValue)
            onClose(false)
        case .imageWatermark:
            model.openPluginByID?(NativePluginID.watermark.rawValue)
            onClose(false)
        case .codeConverter:
            model.openPluginByID?(NativePluginID.codeConvert.rawValue)
            onClose(false)
        case .colorPicker:
            onClose(true)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(70))
                model.pickScreenColor?()
            }
        case .clipboard:
            model.showClipboard?()
            onClose(false)
        case .quickActions:
            model.showQuickActions?()
            onClose(false)
        case .plugins:
            onClose(false)
            model.showPlugins?()
        case .textTranslate:
            onClose(false)
            model.startTextTranslation()
        case .settings:
            onClose(false)
            model.openPreferences?()
        case .regionCapture:
            onClose(true)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(70))
                model.capture(translate: false)
            }
        case .ocrCapture:
            onClose(true)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(70))
                model.captureForOCR()
            }
        case .captureTranslate:
            onClose(true)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(70))
                model.capture(translate: true)
            }
        case .scrollCapture:
            onClose(true)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(70))
                model.captureScrolling(.automatic)
            }
        case .recordMP4:
            onClose(true)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(70))
                model.record(.video)
            }
        case .recordGIF:
            onClose(true)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(70))
                model.record(.gif)
            }
        }
    }

    private func runSystemAction(_ action: SystemPowerAction) {
        onClose(false)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(70))
            SystemPowerExecutor.perform(action)
        }
    }

    private func copyCommand(_ command: QuickLauncherCommand) {
        let value = output(for: command)
        guard !value.isEmpty else { return }
        finishInsert(value)
    }

    private func finishInsert(_ value: String) {
        if let error = onInsert(value) {
            errorMessage = error
            return
        }
        errorMessage = nil
    }

    private func moveSelection(_ delta: Int) {
        guard !rows.isEmpty else { return }
        selectedIndex = min(max(selectedIndex + delta, 0), rows.count - 1)
        if case .command(let command)? = selectedRow {
            seedRandomValueIfNeeded(for: command)
        }
    }

    private func scheduleFileSearch() {
        fileSearchTask?.cancel()
        let value = trimmedQuery
        let lower = value.lowercased()
        let isFileMode = activeMode == .files
        let searchLimit = isFileMode ? 10 : 5
        // Keep the previous file results until the debounced search returns so
        // the panel does not collapse and re-expand on every keystroke.
        guard (activeMode == nil || isFileMode),
              LauncherIndex.shouldSearchFiles(for: value, allowSingleCharacter: isFileMode),
              isFileMode || (
                effectiveCodecRequest == nil &&
                LauncherColorPreview.parse(value) == nil &&
                LauncherTimestampPreview.parse(value) == nil &&
                !LocalNetworkInfo.matchesQuery(value) &&
                !QuickLauncherCommand.isAllRandomKeyword(value) &&
                invocation == nil &&
                !value.hasPrefix("/") && !value.hasPrefix("~/") && value != "~" &&
                lower != "json" && lower != "工具箱"
              ) else {
            fileEntries = []
            fileEntriesQuery = ""
            return
        }
        fileSearchTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(isFileMode ? 120 : 180))
            guard !Task.isCancelled else { return }
            let found = await LauncherIndex.searchFiles(value, limit: searchLimit,
                                                        allowSingleCharacter: isFileMode)
            guard !Task.isCancelled, trimmedQuery == value else { return }
            fileEntriesQuery = value
            fileEntries = isFileMode ? found : found.filter { entry in
                !index.applications.contains(where: { $0.url.path == entry.url.path })
            }
        }
    }

    private func seedGeneratedValues() {
        for type in RandomDataType.allCases where generatedValues[type] == nil {
            generatedValues[type] = RandomDataGenerator.generate(type)
        }
        seedCustomValues()
    }

    private func seedCustomValues() {
        for action in model.customQuickActions where customValues[action.id] == nil {
            customValues[action.id] = model.renderQuickActionTemplate(action.template)
        }
    }

    private func seedRandomValueIfNeeded(for command: QuickLauncherCommand?) {
        guard case .random(let type) = command else { return }
        if generatedValues[type] == nil {
            generatedValues[type] = RandomDataGenerator.generate(type)
        }
    }

    /// Chinese arguments go through the built-in offline glossary first and
    /// fall back to the user's configured translation provider (Google / AI /
    /// Apple) so Apple's language-pack download dialog never pops up unless
    /// Apple Translation is explicitly selected.
    private func updateTranslation(for invocation: QuickLauncherInvocation?) {
        translationSerial += 1
        let serial = translationSerial
        translationTask?.cancel()
        translationTask = nil
        translationTimeoutTask?.cancel()
        guard let invocation, case .variable = invocation.command else {
            clearTranslation()
            return
        }
        let value = invocation.argument.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ChineseEnglishGlossary.containsChinese(value) else {
            clearTranslation()
            return
        }
        if let translated = ChineseEnglishGlossary.translate(value) {
            requestedChinese = value
            translatedChinese = value
            translatedEnglish = translated
            isTranslatingChinese = false
            translationError = nil
            translationConfiguration = nil
            return
        }

        requestedChinese = value
        translatedChinese = ""
        translatedEnglish = ""
        translationError = nil
        isTranslatingChinese = true
        translationConfiguration = nil

        let aiConfig = model.aiConfiguration
        let aiKey = model.aiAPIKey
        let hasAICredentials = aiConfig.allowsEmptyAPIKey ||
            !aiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let provider = QuickLauncherTranslation.effectiveProvider(
            configured: model.translationProvider,
            aiConfigured: aiConfig.isConfigured,
            aiHasCredentials: hasAICredentials,
            youdaoReady: model.youdaoReady,
            baiduReady: model.baiduReady,
            tencentReady: model.tencentReady
        )
        let googleService = model.googleTranslationService
        let youdaoService = model.youdaoTranslationService
        let baiduService = model.baiduTranslationService
        let tencentService = model.tencentTranslationService
        let youdaoCreds = model.youdaoCredentials
        let baiduCreds = model.baiduCredentials
        let tencentCreds = model.tencentCredentials

        translationTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(260))
            guard !Task.isCancelled, serial == translationSerial, requestedChinese == value else { return }
            switch provider {
            case .google:
                do {
                    let result = try await googleService.translate(
                        text: value,
                        source: "zh-Hans",
                        target: "en"
                    )
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    finishTranslation(request: value, english: result, error: nil)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    finishTranslation(request: value, english: nil, error: error.localizedDescription)
                }
            case .youdao:
                do {
                    let result = try await youdaoService.translate(text: value, source: "zh-Hans", target: "en", credentials: youdaoCreds)
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    finishTranslation(request: value, english: result, error: nil)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    finishTranslation(request: value, english: nil, error: error.localizedDescription)
                }
            case .baidu:
                do {
                    let result = try await baiduService.translate(text: value, source: "zh-Hans", target: "en", credentials: baiduCreds)
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    finishTranslation(request: value, english: result, error: nil)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    finishTranslation(request: value, english: nil, error: error.localizedDescription)
                }
            case .tencent:
                do {
                    let result = try await tencentService.translate(text: value, source: "zh-Hans", target: "en", credentials: tencentCreds)
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    finishTranslation(request: value, english: result, error: nil)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    finishTranslation(request: value, english: nil, error: error.localizedDescription)
                }
            case .ai:
                do {
                    let result = try await AITranslationService().translateWithProtocolFallback(
                        text: value,
                        source: "zh-Hans",
                        target: "en",
                        configuration: aiConfig,
                        apiKey: aiKey
                    )
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    model.applyDetectedAIAPI(result.api)
                    finishTranslation(request: value, english: result.text, error: nil)
                } catch is CancellationError {
                    return
                } catch {
                    guard !Task.isCancelled, serial == translationSerial else { return }
                    finishTranslation(request: value, english: nil, error: error.localizedDescription)
                }
            case .apple:
                let source = Locale.Language(identifier: "zh-Hans")
                let target = Locale.Language(identifier: "en")
                var configuration = TranslationSession.Configuration(source: source, target: target)
                // Invalidate so SwiftUI starts a fresh task for each new phrase.
                configuration.invalidate()
                translationConfiguration = configuration
                translationTimeoutTask = Task { @MainActor in
                    do { try await Task.sleep(for: .seconds(20)) } catch { return }
                    guard serial == translationSerial, isTranslatingChinese else { return }
                    isTranslatingChinese = false
                    translationError = L("中文翻译超时，请重新输入或稍后重试。")
                }
            }
        }
    }

    private func clearTranslation() {
        translationTask?.cancel()
        translationTask = nil
        translationTimeoutTask?.cancel()
        translationTimeoutTask = nil
        requestedChinese = ""
        translatedChinese = ""
        translatedEnglish = ""
        isTranslatingChinese = false
        translationError = nil
        translationConfiguration = nil
    }

    private func finishTranslation(request: String, english: String?, error: String?) {
        guard request == requestedChinese else { return }
        translationTimeoutTask?.cancel()
        translationTimeoutTask = nil
        isTranslatingChinese = false
        if let english {
            translatedChinese = request
            translatedEnglish = english
            translationError = nil
        } else {
            translationError = L("中文翻译失败：") + (error ?? L("未知错误"))
        }
    }

}

private struct QuickTranslationBridge: View {
    let request: String
    let configuration: TranslationSession.Configuration?
    let onResult: (String, String?, String?) -> Void

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(configuration) { session in
                guard !request.isEmpty else { return }
                do {
                    let response = try await session.translate(request)
                    await MainActor.run {
                        onResult(request, response.targetText, nil)
                    }
                } catch {
                    await MainActor.run {
                        onResult(request, nil, error.localizedDescription)
                    }
                }
            }
    }
}

private struct LauncherRowChrome: ViewModifier {
    let selected: Bool
    let height: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(.leading, 12)
            .padding(.trailing, 10)
            .frame(height: height)
            .background(
                selected ? Palette.accentSoft.opacity(0.85) : Palette.panel.opacity(0.72),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(selected ? Palette.accent.opacity(0.38) : Palette.line.opacity(0.85))
            }
            .overlay(alignment: .leading) {
                if selected {
                    Capsule(style: .continuous)
                        .fill(Palette.accent)
                        .frame(width: 3, height: 20)
                        .padding(.leading, 4)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

/// Spotlight / uTools-style floating launcher panel: lets the user grab anywhere
/// on the launcher bar (including empty space in the search field) to drag the
/// window smoothly, while preserving native click-focus, button taps, and text
/// selection over typed characters.
/// Leak-proof local key-down event monitor bridge for `QuickToolView`.
/// Keeps the monitor outside SwiftUI `@State` storage so synchronous panel
/// teardown (`contentView = nil`) always removes the monitor via `dismantleNSView`
/// / `deinit` without forming a strong retain cycle.
private struct QuickToolKeyMonitorBridge: NSViewRepresentable {
    let handler: (NSEvent) -> Bool

    final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    final class Coordinator {
        var handler: ((NSEvent) -> Bool)?
        private var monitor: Any?

        func install() {
            guard monitor == nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let handler = self.handler else { return event }
                return handler(event) ? nil : event
            }
        }

        func remove() {
            handler = nil
            if let monitor {
                NSEvent.removeMonitor(monitor)
                self.monitor = nil
            }
        }

        deinit {
            if let monitor {
                NSEvent.removeMonitor(monitor)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PassthroughView {
        context.coordinator.handler = handler
        context.coordinator.install()
        return PassthroughView()
    }

    func updateNSView(_ nsView: PassthroughView, context: Context) {
        context.coordinator.handler = handler
    }

    static func dismantleNSView(_ nsView: PassthroughView, coordinator: Coordinator) {
        coordinator.remove()
    }
}

final class QuickToolPanel: NSPanel {
    var onEscape: (() -> Void)?
    var onUserDragged: ((CGRect) -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }

    override func sendEvent(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        guard event.type == .leftMouseDown,
              event.clickCount == 1,
              flags.intersection([.command, .control, .option]).isEmpty,
              !isPointOverTypedText(event) else {
            super.sendEvent(event)
            return
        }

        let startGlobal = ManualWindowDrag.globalLocation(of: event)
        var drag = ManualWindowDrag()
        var didStartDrag = false
        defer {
            if didStartDrag {
                drag.end()
                NSCursor.pop()
            }
        }

        while let next = nextEvent(
            matching: [.leftMouseDragged, .leftMouseUp],
            until: .distantFuture,
            inMode: .eventTracking,
            dequeue: true
        ) {
            switch next.type {
            case .leftMouseDragged:
                let currentGlobal = ManualWindowDrag.globalLocation(of: next)
                let distance = hypot(currentGlobal.x - startGlobal.x, currentGlobal.y - startGlobal.y)
                if !didStartDrag && distance >= 3.5 {
                    didStartDrag = true
                    drag.begin(event, window: self)
                    NSCursor.closedHand.push()
                }
                if didStartDrag {
                    drag.drag(next, window: self, useVisibleFrame: true)
                    onUserDragged?(frame)
                }
            case .leftMouseUp:
                if didStartDrag {
                    onUserDragged?(frame)
                } else {
                    NSApp.postEvent(next, atStart: true)
                    super.sendEvent(event)
                }
                return
            default:
                break
            }
        }
    }

    private func isPointOverTypedText(_ event: NSEvent) -> Bool {
        guard let content = contentView else { return false }
        let pointInContent = content.convert(event.locationInWindow, from: nil)
        guard let hit = content.hitTest(pointInContent) else { return false }
        if let textView = hit as? NSTextView {
            guard !textView.string.isEmpty,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer else {
                return false
            }
            layoutManager.ensureLayout(for: textContainer)
            let used = layoutManager.usedRect(for: textContainer)
            let local = textView.convert(event.locationInWindow, from: nil)
            let origin = textView.textContainerOrigin
            return local.x >= origin.x - 4 && local.x <= origin.x + used.maxX + 8
        }
        if let textField = hit as? NSTextField, textField.isEditable {
            guard !textField.stringValue.isEmpty else { return false }
            let font = textField.font ?? NSFont.systemFont(ofSize: 15, weight: .medium)
            let textWidth = (textField.stringValue as NSString).size(withAttributes: [.font: font]).width
            let local = textField.convert(event.locationInWindow, from: nil)
            return local.x <= textWidth + 12
        }
        return false
    }
}

import AppKit
import Foundation
import SwiftUI

enum PluginCategory: String, Codable, CaseIterable, Identifiable {
    case developer
    case productivity
    case text
    case design
    case system
    case utilities

    var id: String { rawValue }

    var title: String {
        switch self {
        case .developer: return L("开发工具")
        case .productivity: return L("效率工具")
        case .text: return L("文本处理")
        case .design: return L("设计与媒体")
        case .system: return L("系统与桌面")
        case .utilities: return L("实用计算")
        }
    }

    var symbol: String {
        switch self {
        case .developer: return "chevron.left.forwardslash.chevron.right"
        case .productivity: return "bolt.fill"
        case .text: return "text.alignleft"
        case .design: return "paintbrush.pointed"
        case .system: return "desktopcomputer"
        case .utilities: return "function"
        }
    }
}

enum PluginRuntimeKind: String, Codable, Equatable {
    case native
    case web

    var badgeTitle: String {
        switch self {
        case .native: return L("内置原生")
        case .web: return L("Web 扩展")
        }
    }
}

enum PluginRuntimeFilter: String, CaseIterable, Identifiable {
    case all
    case native
    case web

    var id: String { rawValue }
}

enum PluginSourceKind: String, Codable {
    case nativeBuiltin
    case store
    case localImport
    case remoteURL

    var badgeTitle: String {
        switch self {
        case .nativeBuiltin: return L("内置原生")
        case .store: return L("内置商店")
        case .localImport: return L("本地导入")
        case .remoteURL: return L("在线下载")
        }
    }
}

/// First-party native macOS plugins registered into NookBox's unified plugin system.
/// Toolbox plugins open in dedicated standalone windows; system & desktop plugins
/// bidirectionally control their underlying background controllers and UI entrypoints.
enum NativePluginID: String, Codable, CaseIterable, Identifiable, Hashable {
    case json = "dev.nookbox.native.json"
    case markdown = "dev.nookbox.native.markdown"
    case encoding = "dev.nookbox.native.encoding"
    case qrcode = "dev.nookbox.native.qrcode"
    case pdf = "dev.nookbox.native.pdf"
    case watermark = "dev.nookbox.native.watermark"
    case codeConvert = "dev.nookbox.native.code-convert"
    case identityGenerator = "dev.nookbox.native.identity-generator"
    case clipboard = "dev.nookbox.native.clipboard"
    case quickActions = "dev.nookbox.native.quick-actions"
    case textTranslation = "dev.nookbox.native.text-translation"
    case colorPicker = "dev.nookbox.native.color-picker"
    case systemMonitor = "dev.nookbox.native.system-monitor"
    case dockPreview = "dev.nookbox.native.dock-preview"
    case menuBarCollapse = "dev.nookbox.native.menubar-collapse"
    case desktopOrganizer = "dev.nookbox.native.desktop-organizer"

    var id: String { rawValue }

    var toolboxTabRawValue: String? {
        switch self {
        case .json: return "json"
        case .markdown: return "markdown"
        case .encoding: return "encoding"
        case .qrcode: return "qrcode"
        case .pdf: return "pdf"
        case .watermark: return "watermark"
        case .codeConvert: return "codeConvert"
        default: return nil
        }
    }

    static func fromToolboxTabRawValue(_ raw: String) -> NativePluginID? {
        switch raw {
        case "json": return .json
        case "markdown": return .markdown
        case "encoding": return .encoding
        case "qrcode": return .qrcode
        case "pdf": return .pdf
        case "watermark": return .watermark
        case "codeConvert": return .codeConvert
        default: return nil
        }
    }

    static let toolboxPluginIDs: [NativePluginID] = [
        .json, .markdown, .encoding, .qrcode, .pdf, .watermark, .codeConvert
    ]
}

struct NativePluginDescriptor: Identifiable, Equatable {
    let nativeID: NativePluginID
    let manifest: PluginManifest
    let defaultEnabled: Bool
    let isBackgroundService: Bool
    let hasSettingsLink: Bool
    let openButtonTitleKey: String
    let openButtonSymbol: String

    var id: String { nativeID.rawValue }
}

enum NativePluginCatalog {
    static let items: [NativePluginDescriptor] = [
        // MARK: Toolbox 7 standalone plugins
        NativePluginDescriptor(
            nativeID: .json,
            manifest: PluginManifest(
                id: NativePluginID.json.rawValue,
                name: "JSON 与文本比对",
                nameEn: "JSON & Diff Studio",
                version: "1.0.0",
                author: "Trove",
                category: .developer,
                description: "JSON 格式化、压缩、AI 智能修复，以及双栏/三栏代码与文本差异比对",
                descriptionEn: "JSON formatter, minifier, AI repair, and 2-way / 3-way side-by-side text diff",
                symbol: "curlybraces",
                accentHex: "#2563EB",
                keywords: ["json", "diff", "比对", "格式化", "文本比对", "代码比对", "js"],
                entry: "native://json",
                windowWidth: 980,
                windowHeight: 650,
                minWidth: 740,
                minHeight: 480
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .markdown,
            manifest: PluginManifest(
                id: NativePluginID.markdown.rawValue,
                name: "Markdown 编辑器",
                nameEn: "Markdown Studio",
                version: "1.0.0",
                author: "Trove",
                category: .text,
                description: "分栏实时预览、格式工具栏、文档大纲目录，支持读写本地 .md 与导出 HTML/PDF",
                descriptionEn: "Split live preview, formatting toolbar, document outline, local .md editing, and HTML/PDF export",
                symbol: "doc.plaintext",
                accentHex: "#0EA5E9",
                keywords: ["md", "markdown", "md编辑", "md查看", "文档编辑", "文档查看"],
                entry: "native://markdown",
                windowWidth: 1000,
                windowHeight: 660,
                minWidth: 740,
                minHeight: 480
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .encoding,
            manifest: PluginManifest(
                id: NativePluginID.encoding.rawValue,
                name: "编解码转换",
                nameEn: "Codec Converter",
                version: "1.0.0",
                author: "Trove",
                category: .developer,
                description: "Base64、URL、Unicode 与十六进制（Hex）双向编解码，一键互转与复制",
                descriptionEn: "Two-way Base64, URL, Unicode, and Hex encoding & decoding with instant copy",
                symbol: "arrow.left.arrow.right",
                accentHex: "#6366F1",
                keywords: ["encode", "decode", "base64", "url", "unicode", "hex", "编码", "解码", "编解码", "bm"],
                entry: "native://encoding",
                windowWidth: 880,
                windowHeight: 580,
                minWidth: 680,
                minHeight: 440
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .qrcode,
            manifest: PluginManifest(
                id: NativePluginID.qrcode.rawValue,
                name: "二维码生成器",
                nameEn: "QR Code Studio",
                version: "1.0.0",
                author: "Trove",
                category: .design,
                description: "自定义码点样式、配色、Logo、底部配文与纠错级别，内置扫码验证与高清 PNG 导出",
                descriptionEn: "Custom QR styles, colors, center logo, caption, built-in scan verification, and PNG export",
                symbol: "qrcode",
                accentHex: "#059669",
                keywords: ["qr", "qrcode", "二维码", "生成二维码", "链接转二维码", "ewm"],
                entry: "native://qrcode",
                windowWidth: 940,
                windowHeight: 640,
                minWidth: 720,
                minHeight: 480
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .pdf,
            manifest: PluginManifest(
                id: NativePluginID.pdf.rawValue,
                name: "PDF 转换与编辑",
                nameEn: "PDF Studio",
                version: "1.0.0",
                author: "Trove",
                category: .text,
                description: "图片/Word/Markdown 转 PDF，支持可视化修改 PDF 文字、图片、批注、水印与页面拆分",
                descriptionEn: "Convert images/docs to PDF and visually edit PDF text, images, annotations, watermarks, and pages",
                symbol: "doc.richtext",
                accentHex: "#DC2626",
                keywords: ["pdf", "文档转pdf", "修改pdf", "pdf编辑", "pdf合并", "pdf拆分"],
                entry: "native://pdf",
                windowWidth: 1040,
                windowHeight: 700,
                minWidth: 780,
                minHeight: 520
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .watermark,
            manifest: PluginManifest(
                id: NativePluginID.watermark.rawValue,
                name: "图片水印与去水印",
                nameEn: "Image Watermark",
                version: "1.0.0",
                author: "Trove",
                category: .design,
                description: "框选或涂抹智能去除图片水印，或自定义文字/Logo 平铺水印并无损导出",
                descriptionEn: "Remove watermarks by brush/selection or apply custom tiled text and logo watermarks",
                symbol: "drop.halffull",
                accentHex: "#D97706",
                keywords: ["watermark", "水印", "去水印", "加水印", "图片水印", "qsy"],
                entry: "native://watermark",
                windowWidth: 980,
                windowHeight: 660,
                minWidth: 740,
                minHeight: 480
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .codeConvert,
            manifest: PluginManifest(
                id: NativePluginID.codeConvert.rawValue,
                name: "代码语言转换",
                nameEn: "Code Converter",
                version: "1.0.0",
                author: "Trove",
                category: .developer,
                description: "JavaScript、TypeScript、Python、Swift、Go、Java、JSON 等多语言代码互转与常用预设",
                descriptionEn: "Convert code between JS, TS, Python, Swift, Go, Java, JSON, and more with built-in presets",
                symbol: "chevron.left.forwardslash.chevron.right",
                accentHex: "#7C3AED",
                keywords: ["code", "convert", "语言转换", "代码转换", "转ts", "转python", "转swift", "dmzh"],
                entry: "native://code-convert",
                windowWidth: 960,
                windowHeight: 620,
                minWidth: 720,
                minHeight: 460
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .identityGenerator,
            manifest: PluginManifest(
                id: NativePluginID.identityGenerator.rawValue,
                name: "身份·企业·地址生成器",
                nameEn: "Identity, Company & Address Studio",
                version: "1.0.0",
                author: "Trove",
                category: .developer,
                description: "按省市区联动生成大陆/港澳台/海外合规身份证、统一社会信用代码与企业地址，内置全标准实时校验器",
                descriptionEn: "Region-linked generator for Mainland/HK/MO/TW/International IDs, Chinese company USCC codes & addresses with built-in official checksum validator",
                symbol: "person.text.rectangle",
                accentHex: "#0D9488",
                keywords: ["身份证", "公司", "企业", "地址", "省市区", "港澳台", "国外身份证", "海外", "统一社会信用代码", "税号", "五星卡", "sfz", "gs", "dz", "id", "hkid", "twid", "ssn", "nric", "identity", "company", "address"],
                entry: "native://identity-generator",
                windowWidth: 940,
                windowHeight: 650,
                minWidth: 780,
                minHeight: 520
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),

        // MARK: Productivity, Translation & Capture native plugins
        NativePluginDescriptor(
            nativeID: .clipboard,
            manifest: PluginManifest(
                id: NativePluginID.clipboard.rawValue,
                name: "剪贴板历史",
                nameEn: "Clipboard History",
                version: "1.0.0",
                author: "Trove",
                category: .productivity,
                description: "自动记录文字、图片、GIF、视频与文件复制历史，支持置顶、搜索预览与一键回填",
                descriptionEn: "Track text, image, GIF, video, and file copies with pinning, search preview, and quick paste",
                symbol: "list.clipboard",
                accentHex: "#0C6EF3",
                keywords: ["clipboard", "paste", "history", "剪贴板", "粘贴板", "复制历史", "jtb"],
                entry: "native://clipboard",
                windowWidth: 520,
                windowHeight: 620,
                minWidth: 420,
                minHeight: 440
            ),
            defaultEnabled: true,
            isBackgroundService: true,
            hasSettingsLink: true,
            openButtonTitleKey: "打开面板",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .quickActions,
            manifest: PluginManifest(
                id: NativePluginID.quickActions.rawValue,
                name: "快捷操作模板",
                nameEn: "Quick Actions",
                version: "1.0.0",
                author: "Trove",
                category: .productivity,
                description: "用 ${变量} 编排常用片段与指令模板，在启动台输入快捷语即可填充并复制",
                descriptionEn: "Build reusable ${variable} snippets and command templates triggered directly from Launcher",
                symbol: "bolt.square",
                accentHex: "#F59E0B",
                keywords: ["snippet", "quick", "template", "快捷操作", "模板", "快捷语", "kjcz"],
                entry: "native://quick-actions",
                windowWidth: 780,
                windowHeight: 560,
                minWidth: 620,
                minHeight: 420
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .textTranslation,
            manifest: PluginManifest(
                id: NativePluginID.textTranslation.rawValue,
                name: "文字翻译",
                nameEn: "Text Translation",
                version: "1.0.0",
                author: "Trove",
                category: .text,
                description: "独立双语翻译窗口，支持 Google、在线词典、云端与本地 AI 大模型引擎",
                descriptionEn: "Standalone bilingual translator supporting Google, online engines, cloud LLMs, and local AI",
                symbol: "character.bubble",
                accentHex: "#0891B2",
                keywords: ["translate", "translation", "文字翻译", "翻译", "中英互译", "fy"],
                entry: "native://text-translation",
                windowWidth: 820,
                windowHeight: 540,
                minWidth: 640,
                minHeight: 420
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: true,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .colorPicker,
            manifest: PluginManifest(
                id: NativePluginID.colorPicker.rawValue,
                name: "屏幕取色器",
                nameEn: "Screen Color Picker",
                version: "1.0.0",
                author: "Trove",
                category: .design,
                description: "像素级放大镜全局取色，自动复制 HEX / RGB / HSL 色值",
                descriptionEn: "Pixel-accurate screen magnifier color picker with instant HEX / RGB / HSL copy",
                symbol: "eyedropper.halffull",
                accentHex: "#EC4899",
                keywords: ["color", "eyedropper", "hex", "rgb", "取色", "吸管", "屏幕取色", "qs"],
                entry: "native://color-picker",
                windowWidth: 420,
                windowHeight: 320
            ),
            defaultEnabled: true,
            isBackgroundService: false,
            hasSettingsLink: false,
            openButtonTitleKey: "立即取色",
            openButtonSymbol: "eyedropper.halffull"
        ),

        // MARK: System & Desktop native service plugins
        NativePluginDescriptor(
            nativeID: .systemMonitor,
            manifest: PluginManifest(
                id: NativePluginID.systemMonitor.rawValue,
                name: "系统监测与进程管理",
                nameEn: "System Monitor",
                version: "1.0.0",
                author: "Trove",
                category: .system,
                description: "实时监控 CPU/内存/GPU/温控/功耗/风扇、进程管理、保持唤醒、应用卸载与磁盘清理",
                descriptionEn: "Live CPU/Memory/GPU/thermals/fan monitoring, process manager, keep-awake, app uninstaller, and cleanup",
                symbol: "cpu",
                accentHex: "#10B981",
                keywords: ["system", "monitor", "cpu", "memory", "process", "系统监测", "进程", "内存", "清理", "风扇", "xtjc"],
                entry: "native://system-monitor",
                windowWidth: 960,
                windowHeight: 660,
                minWidth: 780,
                minHeight: 540
            ),
            defaultEnabled: true,
            isBackgroundService: true,
            hasSettingsLink: true,
            openButtonTitleKey: "独立打开",
            openButtonSymbol: "macwindow.badge.plus"
        ),
        NativePluginDescriptor(
            nativeID: .dockPreview,
            manifest: PluginManifest(
                id: NativePluginID.dockPreview.rawValue,
                name: "程序坞窗口预览",
                nameEn: "Dock Window Preview",
                version: "1.0.0",
                author: "Trove",
                category: .system,
                description: "鼠标悬停 Dock 图标时预览该应用全部窗口缩略图，支持快捷切换、最小化与关闭",
                descriptionEn: "Hover Dock icons to preview live window thumbnails with quick switch, minimize, and close controls",
                symbol: "dock.rectangle",
                accentHex: "#3B82F6",
                keywords: ["dock", "preview", "window", "程序坞", "窗口预览", "dock预览", "cqw"],
                entry: "native://dock-preview",
                windowWidth: 680,
                windowHeight: 460
            ),
            defaultEnabled: false,
            isBackgroundService: true,
            hasSettingsLink: true,
            openButtonTitleKey: "配置",
            openButtonSymbol: "slider.horizontal.3"
        ),
        NativePluginDescriptor(
            nativeID: .menuBarCollapse,
            manifest: PluginManifest(
                id: NativePluginID.menuBarCollapse.rawValue,
                name: "菜单栏图标收纳",
                nameEn: "Menu Bar Collapse",
                version: "1.0.0",
                author: "Trove",
                category: .system,
                description: "一键折叠隐藏多余菜单栏状态图标，支持定时自动收起，保持顶部清爽",
                descriptionEn: "Collapse clutter in the macOS menu bar with one click or timed auto-hide",
                symbol: "menubar.arrow.up.rectangle",
                accentHex: "#64748B",
                keywords: ["menubar", "collapse", "hide", "菜单栏", "收纳", "隐藏图标", "cdl"],
                entry: "native://menubar-collapse",
                windowWidth: 680,
                windowHeight: 460
            ),
            defaultEnabled: false,
            isBackgroundService: true,
            hasSettingsLink: true,
            openButtonTitleKey: "切换收起",
            openButtonSymbol: "menubar.arrow.up.rectangle"
        ),
        NativePluginDescriptor(
            nativeID: .desktopOrganizer,
            manifest: PluginManifest(
                id: NativePluginID.desktopOrganizer.rawValue,
                name: "桌面整理与浮板",
                nameEn: "Desktop Organizer",
                version: "1.0.0",
                author: "Trove",
                category: .system,
                description: "一键归类桌面文件、映射常用文件夹到悬浮整理板，并支持一键隐藏桌面图标",
                descriptionEn: "Auto-categorize desktop files, pin folder workspaces to a floating board, and toggle desktop icons",
                symbol: "rectangle.3.group",
                accentHex: "#8B5CF6",
                keywords: ["desktop", "organizer", "files", "桌面整理", "整理桌面", "隐藏桌面图标", "zmzl"],
                entry: "native://desktop-organizer",
                windowWidth: 680,
                windowHeight: 500
            ),
            defaultEnabled: false,
            isBackgroundService: true,
            hasSettingsLink: true,
            openButtonTitleKey: "打开浮板",
            openButtonSymbol: "macwindow.badge.plus"
        )
    ]

    static func descriptor(for id: NativePluginID) -> NativePluginDescriptor? {
        items.first { $0.nativeID == id }
    }
}

struct PluginManifest: Codable, Equatable, Hashable {
    let id: String
    let name: String
    let nameEn: String?
    let version: String
    let author: String
    let category: PluginCategory
    let description: String
    let descriptionEn: String?
    let symbol: String
    let accentHex: String?
    let keywords: [String]
    let entry: String
    let windowWidth: Double?
    let windowHeight: Double?
    let minWidth: Double?
    let minHeight: Double?

    init(
        id: String,
        name: String,
        nameEn: String? = nil,
        version: String = "1.0.0",
        author: String = "Community",
        category: PluginCategory = .utilities,
        description: String = "",
        descriptionEn: String? = nil,
        symbol: String = "puzzlepiece.extension",
        accentHex: String? = nil,
        keywords: [String] = [],
        entry: String = "index.html",
        windowWidth: Double? = 780,
        windowHeight: Double? = 560,
        minWidth: Double? = 480,
        minHeight: Double? = 360
    ) {
        self.id = id
        self.name = name
        self.nameEn = nameEn
        self.version = version
        self.author = author
        self.category = category
        self.description = description
        self.descriptionEn = descriptionEn
        self.symbol = symbol
        self.accentHex = accentHex
        self.keywords = keywords
        self.entry = entry
        self.windowWidth = windowWidth
        self.windowHeight = windowHeight
        self.minWidth = minWidth
        self.minHeight = minHeight
    }

    enum CodingKeys: String, CodingKey {
        case id, name, nameEn, version, author, category, description, descriptionEn
        case symbol, accentHex, keywords, entry, windowWidth, windowHeight, minWidth, minHeight
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedName = try container.decodeIfPresent(String.self, forKey: .name)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = (decodedName?.isEmpty == false) ? decodedName! : "Untitled Plugin"
        let decodedID = try container.decodeIfPresent(String.self, forKey: .id)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = (decodedID?.isEmpty == false) ? decodedID! : PluginManager.sanitizedID(from: fallbackName)
        self.name = fallbackName
        self.nameEn = try container.decodeIfPresent(String.self, forKey: .nameEn)
        self.version = try container.decodeIfPresent(String.self, forKey: .version) ?? "1.0.0"
        self.author = try container.decodeIfPresent(String.self, forKey: .author) ?? "Community"
        if let rawCategory = try container.decodeIfPresent(String.self, forKey: .category),
           let parsed = PluginCategory(rawValue: rawCategory.lowercased()) {
            self.category = parsed
        } else {
            self.category = .utilities
        }
        self.description = try container.decodeIfPresent(String.self, forKey: .description) ?? ""
        self.descriptionEn = try container.decodeIfPresent(String.self, forKey: .descriptionEn)
        let sym = try container.decodeIfPresent(String.self, forKey: .symbol)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.symbol = (sym?.isEmpty == false) ? sym! : "puzzlepiece.extension"
        self.accentHex = try container.decodeIfPresent(String.self, forKey: .accentHex)
        self.keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
        let entryRaw = try container.decodeIfPresent(String.self, forKey: .entry)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        self.entry = (entryRaw?.isEmpty == false) ? entryRaw! : "index.html"
        self.windowWidth = try container.decodeIfPresent(Double.self, forKey: .windowWidth)
        self.windowHeight = try container.decodeIfPresent(Double.self, forKey: .windowHeight)
        self.minWidth = try container.decodeIfPresent(Double.self, forKey: .minWidth)
        self.minHeight = try container.decodeIfPresent(Double.self, forKey: .minHeight)
    }

    var localizedName: String {
        if AppLanguage.stored.resolved != .simplifiedChinese,
           let nameEn, !nameEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nameEn
        }
        return name
    }

    var localizedDescription: String {
        if AppLanguage.stored.resolved != .simplifiedChinese,
           let descriptionEn, !descriptionEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return descriptionEn
        }
        return description
    }

    var preferredWindowSize: NSSize {
        let w = min(max(CGFloat(windowWidth ?? 780), 420), 1400)
        let h = min(max(CGFloat(windowHeight ?? 560), 320), 1000)
        return NSSize(width: w, height: h)
    }

    var minimumWindowSize: NSSize {
        let w = min(max(CGFloat(minWidth ?? 480), 360), preferredWindowSize.width)
        let h = min(max(CGFloat(minHeight ?? 360), 280), preferredWindowSize.height)
        return NSSize(width: w, height: h)
    }

    var accentNSColor: NSColor {
        if let accentHex, let color = AppAccentColor.nsColor(fromHex: accentHex) {
            return color
        }
        return AppAccentColor.stored.lightNSColor
    }

    var accentColor: Color {
        Color(nsColor: accentNSColor)
    }

    var searchTerms: [String] {
        var raw: [String] = [
            name,
            name.replacingOccurrences(of: " ", with: ""),
            id,
            author,
            category.rawValue,
            category.title,
            description
        ]
        if let nameEn, !nameEn.isEmpty {
            raw.append(nameEn)
            raw.append(nameEn.replacingOccurrences(of: " ", with: ""))
        }
        if let descriptionEn, !descriptionEn.isEmpty {
            raw.append(descriptionEn)
        }
        raw.append(contentsOf: keywords)
        let pinyin = name.applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? ""
        if !pinyin.isEmpty {
            let compact = pinyin.replacingOccurrences(of: " ", with: "")
            let initials = pinyin.split(whereSeparator: \.isWhitespace)
                .compactMap { $0.first.map(String.init) }
                .joined()
            raw.append(compact)
            raw.append(initials)
        }
        return raw.map { $0.lowercased() }.filter { !$0.isEmpty }
    }

    func matchScore(for rawQuery: String) -> Int? {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return 0 }
        let terms = searchTerms
        let primaryNames = [name.lowercased(), (nameEn ?? "").lowercased()].filter { !$0.isEmpty }
        if primaryNames.contains(query) || keywords.contains(where: { $0.lowercased() == query }) {
            return 0
        }
        if primaryNames.contains(where: { $0.hasPrefix(query) }) ||
            keywords.contains(where: { $0.lowercased().hasPrefix(query) }) {
            return 1
        }
        if terms.contains(where: { $0 == query }) {
            return 2
        }
        if terms.contains(where: { $0.hasPrefix(query) }) {
            return 3
        }
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        if tokens.count > 1, tokens.allSatisfy({ token in terms.contains(where: { $0.contains(token) }) }) {
            return 4
        }
        if terms.contains(where: { $0.contains(query) }) {
            return 5
        }
        return nil
    }
}

private struct PluginInstallMeta: Codable {
    let installedAt: Date
    let source: PluginSourceKind
    let sourceURLString: String?
}

struct InstalledPlugin: Identifiable, Equatable {
    let manifest: PluginManifest
    let directoryURL: URL
    let installedAt: Date
    let source: PluginSourceKind
    let sourceURLString: String?

    var id: String { manifest.id }

    var entryURL: URL {
        directoryURL.appendingPathComponent(manifest.entry)
    }

    var storageURL: URL {
        directoryURL.appendingPathComponent("storage.json")
    }
}

struct PluginCatalogItem: Identifiable {
    let manifest: PluginManifest
    let htmlProvider: () -> String

    var id: String { manifest.id }
}

struct PluginDisplayItem: Identifiable {
    let manifest: PluginManifest
    let runtime: PluginRuntimeKind
    let installed: InstalledPlugin?
    let catalogItem: PluginCatalogItem?
    let nativeDescriptor: NativePluginDescriptor?
    let isNativeEnabled: Bool

    init(
        manifest: PluginManifest,
        installed: InstalledPlugin?,
        catalogItem: PluginCatalogItem?
    ) {
        self.manifest = manifest
        self.runtime = .web
        self.installed = installed
        self.catalogItem = catalogItem
        self.nativeDescriptor = nil
        self.isNativeEnabled = false
    }

    init(nativeDescriptor: NativePluginDescriptor, isEnabled: Bool) {
        self.manifest = nativeDescriptor.manifest
        self.runtime = .native
        self.installed = nil
        self.catalogItem = nil
        self.nativeDescriptor = nativeDescriptor
        self.isNativeEnabled = isEnabled
    }

    var id: String { manifest.id }
    var isInstalled: Bool { runtime == .native ? isNativeEnabled : (installed != nil) }
    var isActive: Bool { isInstalled }
    var source: PluginSourceKind {
        runtime == .native ? .nativeBuiltin : (installed?.source ?? .store)
    }
}

enum PluginError: LocalizedError {
    case invalidURL
    case downloadFailed(String)
    case fileTooLarge
    case archiveExtractionFailed
    case missingEntryFile(String)
    case invalidManifest(String)
    case unsafeEntryPath
    case ioFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return L("插件链接无效，请输入 http:// 或 https:// 地址。")
        case .downloadFailed(let detail):
            return "\(L("下载插件失败："))\(detail)"
        case .fileTooLarge:
            return L("插件包超过 25 MB 上限，无法安装。")
        case .archiveExtractionFailed:
            return L("无法解压插件压缩包，请确认是有效的 .nookplugin 或 .zip 文件。")
        case .missingEntryFile(let name):
            return "\(L("插件缺少入口文件："))\(name)"
        case .invalidManifest(let detail):
            return "\(L("plugin.json 格式无效："))\(detail)"
        case .unsafeEntryPath:
            return L("插件入口路径不安全，已阻止加载。")
        case .ioFailed(let detail):
            return "\(L("写入插件目录失败："))\(detail)"
        }
    }
}

@MainActor
final class PluginManager: ObservableObject {
    static let shared = PluginManager()

    private static let disabledDefaultOnKey = "nookbox.plugins.native.disabledDefaultOn.v1"
    private static let enabledDefaultOffKey = "nookbox.plugins.native.enabledDefaultOff.v1"

    @Published private(set) var installedPlugins: [InstalledPlugin] = []
    @Published private(set) var enabledNativeIDs: Set<NativePluginID> = []
    @Published private(set) var installingIDs: Set<String> = []
    @Published var isDownloadingRemote = false
    @Published var statusMessage: String?
    @Published var errorMessage: String?

    /// Invoked whenever a Web plugin is uninstalled so AppDelegate can close its window.
    var onPluginUninstalled: ((String) -> Void)?
    /// Invoked whenever a Native plugin is enabled or disabled from the Plugin Center.
    var onNativePluginToggled: ((NativePluginID, Bool) -> Void)?

    let nativePlugins: [NativePluginDescriptor]
    let catalog: [PluginCatalogItem]
    let pluginsRootURL: URL
    let installedDirectoryURL: URL
    private let preferences: UserDefaults

    private static let maxDownloadBytes = 25 * 1024 * 1024

    init(
        rootURL: URL? = nil,
        catalog: [PluginCatalogItem] = PluginCatalog.items,
        nativePlugins: [NativePluginDescriptor] = NativePluginCatalog.items,
        preferences: UserDefaults = .standard
    ) {
        let base = rootURL ?? AppIdentity.supportDirectoryURL.appendingPathComponent("Plugins", isDirectory: true)
        self.pluginsRootURL = base
        self.installedDirectoryURL = base.appendingPathComponent("installed", isDirectory: true)
        self.catalog = catalog
        self.nativePlugins = nativePlugins
        self.preferences = preferences
        try? FileManager.default.createDirectory(at: installedDirectoryURL, withIntermediateDirectories: true)
        self.enabledNativeIDs = Self.loadEnabledNativeIDs(from: preferences, descriptors: nativePlugins)
        reloadInstalledPlugins()
    }

    private static func loadEnabledNativeIDs(
        from preferences: UserDefaults,
        descriptors: [NativePluginDescriptor]
    ) -> Set<NativePluginID> {
        let disabledDefaultOn = Set(preferences.stringArray(forKey: disabledDefaultOnKey) ?? [])
        let enabledDefaultOff = Set(preferences.stringArray(forKey: enabledDefaultOffKey) ?? [])
        var result = Set<NativePluginID>()
        for descriptor in descriptors {
            if descriptor.defaultEnabled {
                if !disabledDefaultOn.contains(descriptor.id) {
                    result.insert(descriptor.nativeID)
                }
            } else {
                if enabledDefaultOff.contains(descriptor.id) {
                    result.insert(descriptor.nativeID)
                }
            }
        }
        return result
    }

    private func persistEnabledNativeIDs() {
        var disabledDefaultOn: [String] = []
        var enabledDefaultOff: [String] = []
        for descriptor in nativePlugins {
            let isOn = enabledNativeIDs.contains(descriptor.nativeID)
            if descriptor.defaultEnabled && !isOn {
                disabledDefaultOn.append(descriptor.id)
            } else if !descriptor.defaultEnabled && isOn {
                enabledDefaultOff.append(descriptor.id)
            }
        }
        preferences.set(disabledDefaultOn.sorted(), forKey: Self.disabledDefaultOnKey)
        preferences.set(enabledDefaultOff.sorted(), forKey: Self.enabledDefaultOffKey)
    }

    func isNativeEnabled(_ id: NativePluginID) -> Bool {
        enabledNativeIDs.contains(id)
    }

    func nativeDescriptor(for id: NativePluginID) -> NativePluginDescriptor? {
        nativePlugins.first { $0.nativeID == id }
    }

    var enabledNativeCount: Int {
        enabledNativeIDs.count
    }

    var activePluginCount: Int {
        enabledNativeIDs.count + installedPlugins.count
    }

    var enabledToolboxTabRawValues: [String] {
        NativePluginID.toolboxPluginIDs.compactMap { id in
            isNativeEnabled(id) ? id.toolboxTabRawValue : nil
        }
    }

    /// Toggles a built-in native plugin, persists state, and notifies AppDelegate
    /// so live services and windows stay synchronized.
    func setNativeEnabled(_ id: NativePluginID, enabled: Bool) {
        let currentlyEnabled = enabledNativeIDs.contains(id)
        guard currentlyEnabled != enabled else { return }
        if enabled {
            enabledNativeIDs.insert(id)
        } else {
            enabledNativeIDs.remove(id)
        }
        persistEnabledNativeIDs()
        if let name = nativeDescriptor(for: id)?.manifest.localizedName {
            statusMessage = enabled
                ? "\(L("已启用原生插件："))\(name)"
                : "\(L("已停用原生插件："))\(name)"
        }
        onNativePluginToggled?(id, enabled)
    }

    /// Updates PluginManager's mirror of an externally controlled toggle (e.g. from SettingsView)
    /// without firing `onNativePluginToggled` back in a loop.
    func syncExternalNativeState(_ id: NativePluginID, enabled: Bool) {
        let currentlyEnabled = enabledNativeIDs.contains(id)
        guard currentlyEnabled != enabled else { return }
        if enabled {
            enabledNativeIDs.insert(id)
        } else {
            enabledNativeIDs.remove(id)
        }
        persistEnabledNativeIDs()
    }

    func matchingEnabledNativePlugins(_ query: String, limit: Int = 6) -> [NativePluginDescriptor] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let scored = nativePlugins.compactMap { descriptor -> (NativePluginDescriptor, Int)? in
            guard isNativeEnabled(descriptor.nativeID),
                  let score = descriptor.manifest.matchScore(for: trimmed) else { return nil }
            return (descriptor, score)
        }
        return scored.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            return lhs.0.manifest.localizedName.localizedStandardCompare(rhs.0.manifest.localizedName) == .orderedAscending
        }
        .prefix(limit)
        .map(\.0)
    }

    nonisolated static func sanitizedID(from raw: String) -> String {
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_"))
        let cleaned = lowered.unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(cleaned)
            .replacingOccurrences(of: "..", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: ".-_"))
        if collapsed.isEmpty {
            return "plugin-\(UUID().uuidString.prefix(8).lowercased())"
        }
        return String(collapsed.prefix(80))
    }

    func reloadInstalledPlugins() {
        let fm = FileManager.default
        try? fm.createDirectory(at: installedDirectoryURL, withIntermediateDirectories: true)
        guard let children = try? fm.contentsOfDirectory(
            at: installedDirectoryURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            installedPlugins = []
            return
        }
        let decoder = JSONDecoder()
        var loaded: [InstalledPlugin] = []
        for dir in children {
            let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            let manifestURL = dir.appendingPathComponent("plugin.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(PluginManifest.self, from: data),
                  let entryURL = Self.validatedEntryURL(manifest.entry, in: dir),
                  fm.fileExists(atPath: entryURL.path) else { continue }
            let metaURL = dir.appendingPathComponent(".nookbox-meta.json")
            let meta = (try? Data(contentsOf: metaURL)).flatMap { try? decoder.decode(PluginInstallMeta.self, from: $0) }
            var effectiveManifest = manifest
            // Keep installed built-in store plugins synced with bundled PluginCatalog updates
            // while preserving the user's storage.json and original installedAt timestamp.
            if meta?.source == .store,
               let catalogItem = catalog.first(where: { $0.id == manifest.id }),
               let syncedEntryURL = Self.validatedEntryURL(catalogItem.manifest.entry, in: dir) {
                let desiredHTML = Data(catalogItem.htmlProvider().utf8)
                let desiredManifestData = try? Self.prettyJSONEncoder().encode(catalogItem.manifest)
                let currentHTML = try? Data(contentsOf: syncedEntryURL)
                if currentHTML != desiredHTML {
                    try? fm.createDirectory(at: syncedEntryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? desiredHTML.write(to: syncedEntryURL, options: .atomic)
                }
                if let desiredManifestData, desiredManifestData != data {
                    try? desiredManifestData.write(to: manifestURL, options: .atomic)
                    effectiveManifest = catalogItem.manifest
                }
            }
            let fallbackDate = (try? dir.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
            loaded.append(InstalledPlugin(
                manifest: effectiveManifest,
                directoryURL: dir,
                installedAt: meta?.installedAt ?? fallbackDate,
                source: meta?.source ?? .localImport,
                sourceURLString: meta?.sourceURLString
            ))
        }
        installedPlugins = loaded.sorted { lhs, rhs in
            lhs.installedAt > rhs.installedAt
        }
    }

    func installedPlugin(id: String) -> InstalledPlugin? {
        installedPlugins.first { $0.id == id }
    }

    func isInstalled(_ id: String) -> Bool {
        installedPlugins.contains { $0.id == id }
    }

    func displayItems(
        query: String,
        category: PluginCategory?,
        installedOnly: Bool,
        runtimeFilter: PluginRuntimeFilter = .all
    ) -> [PluginDisplayItem] {
        var webByID: [String: PluginDisplayItem] = [:]
        for item in catalog {
            webByID[item.id] = PluginDisplayItem(
                manifest: item.manifest,
                installed: installedPlugin(id: item.id),
                catalogItem: item
            )
        }
        for installed in installedPlugins {
            if let existing = webByID[installed.id] {
                webByID[installed.id] = PluginDisplayItem(
                    manifest: installed.manifest,
                    installed: installed,
                    catalogItem: existing.catalogItem
                )
            } else {
                webByID[installed.id] = PluginDisplayItem(
                    manifest: installed.manifest,
                    installed: installed,
                    catalogItem: nil
                )
            }
        }

        // Order: user-imported Web plugins -> built-in Native plugins -> Web store catalog.
        var ordered: [PluginDisplayItem] = []
        var seen = Set<String>()
        if runtimeFilter != .native {
            for installed in installedPlugins where !catalog.contains(where: { $0.id == installed.id }) {
                if let item = webByID[installed.id], seen.insert(item.id).inserted {
                    ordered.append(item)
                }
            }
        }
        if runtimeFilter != .web {
            for descriptor in nativePlugins {
                if seen.insert(descriptor.id).inserted {
                    ordered.append(PluginDisplayItem(
                        nativeDescriptor: descriptor,
                        isEnabled: isNativeEnabled(descriptor.nativeID)
                    ))
                }
            }
        }
        if runtimeFilter != .native {
            for item in catalog {
                if let merged = webByID[item.id], seen.insert(merged.id).inserted {
                    ordered.append(merged)
                }
            }
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = ordered.compactMap { item -> (PluginDisplayItem, Int)? in
            if installedOnly && !item.isInstalled { return nil }
            if let category, item.manifest.category != category { return nil }
            if trimmed.isEmpty { return (item, 0) }
            guard let score = item.manifest.matchScore(for: trimmed) else { return nil }
            return (item, score)
        }

        if trimmed.isEmpty {
            return filtered.map(\.0)
        }
        return filtered.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            if lhs.0.isInstalled != rhs.0.isInstalled { return lhs.0.isInstalled }
            return lhs.0.manifest.localizedName.localizedStandardCompare(rhs.0.manifest.localizedName) == .orderedAscending
        }.map(\.0)
    }

    func matchingInstalledPlugins(_ query: String, limit: Int = 6) -> [InstalledPlugin] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let scored = installedPlugins.compactMap { plugin -> (InstalledPlugin, Int)? in
            guard let score = plugin.manifest.matchScore(for: trimmed) else { return nil }
            return (plugin, score)
        }
        return scored.sorted { lhs, rhs in
            if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
            return lhs.0.manifest.localizedName.localizedStandardCompare(rhs.0.manifest.localizedName) == .orderedAscending
        }
        .prefix(limit)
        .map(\.0)
    }

    @discardableResult
    func installCatalogItem(_ item: PluginCatalogItem) throws -> InstalledPlugin {
        installingIDs.insert(item.id)
        defer { installingIDs.remove(item.id) }
        errorMessage = nil

        let dirName = Self.sanitizedID(from: item.id)
        let targetDir = installedDirectoryURL.appendingPathComponent(dirName, isDirectory: true)
        let fm = FileManager.default
        let stagingDir = installedDirectoryURL.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stagingDir) }

        do {
            try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
            let manifestData = try Self.prettyJSONEncoder().encode(item.manifest)
            try manifestData.write(to: stagingDir.appendingPathComponent("plugin.json"), options: .atomic)
            let html = item.htmlProvider()
            guard let htmlData = html.data(using: .utf8) else {
                throw PluginError.ioFailed("UTF-8 encoding failed")
            }
            let entryURL = stagingDir.appendingPathComponent(item.manifest.entry)
            try fm.createDirectory(at: entryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try htmlData.write(to: entryURL, options: .atomic)
            let meta = PluginInstallMeta(installedAt: Date(), source: .store, sourceURLString: nil)
            try Self.prettyJSONEncoder().encode(meta).write(
                to: stagingDir.appendingPathComponent(".nookbox-meta.json"),
                options: .atomic
            )
            // Preserve existing user storage if reinstalling/updating.
            let existingStorage = targetDir.appendingPathComponent("storage.json")
            if fm.fileExists(atPath: existingStorage.path) {
                try? fm.copyItem(at: existingStorage, to: stagingDir.appendingPathComponent("storage.json"))
            }
            if fm.fileExists(atPath: targetDir.path) {
                try fm.removeItem(at: targetDir)
            }
            try fm.moveItem(at: stagingDir, to: targetDir)
        } catch let error as PluginError {
            errorMessage = error.localizedDescription
            throw error
        } catch {
            let wrapped = PluginError.ioFailed(error.localizedDescription)
            errorMessage = wrapped.localizedDescription
            throw wrapped
        }

        reloadInstalledPlugins()
        guard let installed = installedPlugin(id: item.id) else {
            let err = PluginError.ioFailed("Installed plugin could not be loaded.")
            errorMessage = err.localizedDescription
            throw err
        }
        statusMessage = "\(L("已安装插件："))\(installed.manifest.localizedName)"
        return installed
    }

    /// Imports a local `.nookplugin`, `.zip`, plugin folder, or standalone `.html` file.
    @discardableResult
    func importPlugin(
        from sourceURL: URL,
        sourceKind: PluginSourceKind = .localImport,
        sourceURLString: String? = nil
    ) throws -> InstalledPlugin {
        errorMessage = nil
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("nookbox-plugin-import-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempRoot) }

        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceURL.path, isDirectory: &isDir) else {
            let err = PluginError.ioFailed(sourceURL.lastPathComponent)
            errorMessage = err.localizedDescription
            throw err
        }

        let payloadFolder: URL
        let ext = sourceURL.pathExtension.lowercased()
        if isDir.boolValue {
            payloadFolder = sourceURL
        } else if ext == "zip" || ext == "nookplugin" {
            let extractDir = tempRoot.appendingPathComponent("extracted", isDirectory: true)
            try fm.createDirectory(at: extractDir, withIntermediateDirectories: true)
            try Self.unzip(sourceURL, to: extractDir)
            payloadFolder = Self.locatePluginRoot(in: extractDir) ?? extractDir
        } else if ext == "html" || ext == "htm" {
            let wrapDir = tempRoot.appendingPathComponent("wrapped", isDirectory: true)
            try fm.createDirectory(at: wrapDir, withIntermediateDirectories: true)
            let stem = sourceURL.deletingPathExtension().lastPathComponent
            let cleanName = stem.isEmpty ? "HTML Plugin" : stem
            let manifest = PluginManifest(
                id: "local.\(Self.sanitizedID(from: cleanName))",
                name: cleanName,
                nameEn: cleanName,
                version: "1.0.0",
                author: NSUserName(),
                category: .utilities,
                description: L("从本地 HTML 文件导入的独立工具插件"),
                descriptionEn: "Standalone HTML tool imported locally",
                symbol: "doc.richtext",
                accentHex: "#2563EB",
                keywords: [cleanName.lowercased(), "html", "local"],
                entry: "index.html"
            )
            try Self.prettyJSONEncoder().encode(manifest).write(
                to: wrapDir.appendingPathComponent("plugin.json"),
                options: .atomic
            )
            try fm.copyItem(at: sourceURL, to: wrapDir.appendingPathComponent("index.html"))
            payloadFolder = wrapDir
        } else {
            let err = PluginError.invalidManifest(L("请选择 .nookplugin、.zip、.html 文件或插件文件夹。"))
            errorMessage = err.localizedDescription
            throw err
        }

        let manifest: PluginManifest
        let manifestURL = payloadFolder.appendingPathComponent("plugin.json")
        if fm.fileExists(atPath: manifestURL.path) {
            do {
                let data = try Data(contentsOf: manifestURL)
                manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
            } catch {
                let err = PluginError.invalidManifest(error.localizedDescription)
                errorMessage = err.localizedDescription
                throw err
            }
        } else if fm.fileExists(atPath: payloadFolder.appendingPathComponent("index.html").path) {
            let folderName = payloadFolder.lastPathComponent
            let cleanName = folderName.isEmpty || folderName == "extracted" ? "Custom Plugin" : folderName
            manifest = PluginManifest(
                id: "local.\(Self.sanitizedID(from: cleanName))",
                name: cleanName,
                nameEn: cleanName,
                version: "1.0.0",
                author: NSUserName(),
                category: .utilities,
                description: L("自定义导入插件"),
                descriptionEn: "Custom imported plugin",
                symbol: "puzzlepiece.extension",
                keywords: [cleanName.lowercased()],
                entry: "index.html"
            )
        } else {
            let err = PluginError.missingEntryFile("plugin.json / index.html")
            errorMessage = err.localizedDescription
            throw err
        }

        guard let entryURL = Self.validatedEntryURL(manifest.entry, in: payloadFolder) else {
            let err = PluginError.unsafeEntryPath
            errorMessage = err.localizedDescription
            throw err
        }
        guard fm.fileExists(atPath: entryURL.path) else {
            let err = PluginError.missingEntryFile(manifest.entry)
            errorMessage = err.localizedDescription
            throw err
        }

        let dirName = Self.sanitizedID(from: manifest.id)
        let targetDir = installedDirectoryURL.appendingPathComponent(dirName, isDirectory: true)
        let stagingDir = installedDirectoryURL.appendingPathComponent(".staging-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: stagingDir) }

        do {
            try fm.copyItem(at: payloadFolder, to: stagingDir)
            // Always persist normalized plugin.json and metadata.
            try Self.prettyJSONEncoder().encode(manifest).write(
                to: stagingDir.appendingPathComponent("plugin.json"),
                options: .atomic
            )
            let meta = PluginInstallMeta(
                installedAt: Date(),
                source: sourceKind,
                sourceURLString: sourceURLString
            )
            try Self.prettyJSONEncoder().encode(meta).write(
                to: stagingDir.appendingPathComponent(".nookbox-meta.json"),
                options: .atomic
            )
            let existingStorage = targetDir.appendingPathComponent("storage.json")
            if fm.fileExists(atPath: existingStorage.path),
               !fm.fileExists(atPath: stagingDir.appendingPathComponent("storage.json").path) {
                try? fm.copyItem(at: existingStorage, to: stagingDir.appendingPathComponent("storage.json"))
            }
            if fm.fileExists(atPath: targetDir.path) {
                try fm.removeItem(at: targetDir)
            }
            try fm.moveItem(at: stagingDir, to: targetDir)
        } catch {
            let wrapped = PluginError.ioFailed(error.localizedDescription)
            errorMessage = wrapped.localizedDescription
            throw wrapped
        }

        reloadInstalledPlugins()
        guard let installed = installedPlugin(id: manifest.id) else {
            let err = PluginError.ioFailed("Failed to reload imported plugin.")
            errorMessage = err.localizedDescription
            throw err
        }
        statusMessage = "\(L("已导入插件："))\(installed.manifest.localizedName)"
        return installed
    }

    /// Downloads a plugin package (`.nookplugin` / `.zip` / `.html` / remote `plugin.json`)
    /// from an HTTP/HTTPS URL and installs it locally.
    @discardableResult
    func downloadAndInstall(from rawURLString: String) async throws -> InstalledPlugin {
        let trimmed = rawURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            let err = PluginError.invalidURL
            errorMessage = err.localizedDescription
            throw err
        }
        isDownloadingRemote = true
        errorMessage = nil
        defer { isDownloadingRemote = false }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)
        request.setValue("Trove-PluginManager/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            let err = PluginError.downloadFailed(error.localizedDescription)
            errorMessage = err.localizedDescription
            throw err
        }
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            let err = PluginError.downloadFailed("HTTP \(http.statusCode)")
            errorMessage = err.localizedDescription
            throw err
        }
        guard data.count <= Self.maxDownloadBytes else {
            let err = PluginError.fileTooLarge
            errorMessage = err.localizedDescription
            throw err
        }

        let fm = FileManager.default
        let tempDir = fm.temporaryDirectory.appendingPathComponent("nookbox-plugin-dl-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tempDir) }

        let ext = url.pathExtension.lowercased()
        let contentType = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")?.lowercased() ?? ""

        // Remote plugin.json manifest: also download its referenced entry HTML.
        if ext == "json" || contentType.contains("application/json") {
            let manifest: PluginManifest
            do {
                manifest = try JSONDecoder().decode(PluginManifest.self, from: data)
            } catch {
                let err = PluginError.invalidManifest(error.localizedDescription)
                errorMessage = err.localizedDescription
                throw err
            }
            let pkgDir = tempDir.appendingPathComponent("pkg", isDirectory: true)
            try fm.createDirectory(at: pkgDir, withIntermediateDirectories: true)
            guard let localEntry = Self.validatedEntryURL(manifest.entry, in: pkgDir) else {
                let err = PluginError.unsafeEntryPath
                errorMessage = err.localizedDescription
                throw err
            }
            let baseURL = url.deletingLastPathComponent()
            guard let entryRemoteURL = URL(string: manifest.entry, relativeTo: baseURL)?.absoluteURL,
                  let entryScheme = entryRemoteURL.scheme?.lowercased(),
                  entryScheme == "http" || entryScheme == "https" else {
                let err = PluginError.unsafeEntryPath
                errorMessage = err.localizedDescription
                throw err
            }
            let (entryData, entryResponse) = try await URLSession.shared.data(from: entryRemoteURL)
            guard let http = entryResponse as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                let code = (entryResponse as? HTTPURLResponse)?.statusCode ?? 0
                let err = PluginError.downloadFailed("Entry HTTP \(code)")
                errorMessage = err.localizedDescription
                throw err
            }
            guard entryData.count <= Self.maxDownloadBytes else {
                let err = PluginError.fileTooLarge
                errorMessage = err.localizedDescription
                throw err
            }
            try Self.prettyJSONEncoder().encode(manifest).write(to: pkgDir.appendingPathComponent("plugin.json"))
            try fm.createDirectory(at: localEntry.deletingLastPathComponent(), withIntermediateDirectories: true)
            try entryData.write(to: localEntry, options: .atomic)
            return try importPlugin(from: pkgDir, sourceKind: .remoteURL, sourceURLString: trimmed)
        }

        let filename: String
        if ext == "zip" || ext == "nookplugin" || contentType.contains("zip") {
            filename = url.lastPathComponent.isEmpty ? "plugin.nookplugin" : url.lastPathComponent
        } else if ext == "html" || ext == "htm" || contentType.contains("text/html") {
            let base = url.deletingPathExtension().lastPathComponent
            filename = (base.isEmpty ? "RemotePlugin" : base) + ".html"
        } else {
            // Inspect magic bytes for PK zip signature.
            let isZip = data.count >= 4 && data[0] == 0x50 && data[1] == 0x4B
            filename = isZip ? "plugin.nookplugin" : "RemotePlugin.html"
        }
        let downloadedFile = tempDir.appendingPathComponent(filename)
        try data.write(to: downloadedFile, options: .atomic)
        return try importPlugin(from: downloadedFile, sourceKind: .remoteURL, sourceURLString: trimmed)
    }

    func uninstall(pluginID: String) {
        guard let plugin = installedPlugin(id: pluginID) else { return }
        onPluginUninstalled?(pluginID)
        try? FileManager.default.removeItem(at: plugin.directoryURL)
        reloadInstalledPlugins()
        statusMessage = "\(L("已卸载插件："))\(plugin.manifest.localizedName)"
    }

    func exportPlugin(_ plugin: InstalledPlugin, to destinationURL: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", plugin.directoryURL.path, destinationURL.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw PluginError.ioFailed("ditto exited with status \(process.terminationStatus)")
        }
    }

    @discardableResult
    func createStarterPlugin() throws -> InstalledPlugin {
        let suffix = String(UUID().uuidString.prefix(4)).lowercased()
        let manifest = PluginManifest(
            id: "local.starter-\(suffix)",
            name: "我的示例插件 (\(suffix))",
            nameEn: "My Starter Plugin (\(suffix))",
            version: "1.0.0",
            author: NSUserName(),
            category: .developer,
            description: "可直接在访达中编辑 index.html 与 plugin.json，支持 window.nookbox 剪贴板与持久化存储 API",
            descriptionEn: "Edit index.html and plugin.json directly in Finder with full window.nookbox clipboard & storage APIs",
            symbol: "sparkles",
            accentHex: "#0C6EF3",
            keywords: ["starter", "demo", "示例", "模板", "自定义"],
            entry: "index.html",
            windowWidth: 680,
            windowHeight: 500
        )
        let starterItem = PluginCatalogItem(manifest: manifest) {
            PluginCatalog.starterTemplateHTML(title: manifest.name)
        }
        let dirName = Self.sanitizedID(from: manifest.id)
        let targetDir = installedDirectoryURL.appendingPathComponent(dirName, isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)
        try Self.prettyJSONEncoder().encode(manifest).write(
            to: targetDir.appendingPathComponent("plugin.json"),
            options: .atomic
        )
        try starterItem.htmlProvider().data(using: .utf8)!.write(
            to: targetDir.appendingPathComponent("index.html"),
            options: .atomic
        )
        let meta = PluginInstallMeta(installedAt: Date(), source: .localImport, sourceURLString: nil)
        try Self.prettyJSONEncoder().encode(meta).write(
            to: targetDir.appendingPathComponent(".nookbox-meta.json"),
            options: .atomic
        )
        reloadInstalledPlugins()
        guard let installed = installedPlugin(id: manifest.id) else {
            throw PluginError.ioFailed("Failed to load starter plugin")
        }
        statusMessage = "\(L("已创建示例插件："))\(installed.manifest.localizedName)"
        return installed
    }

    // MARK: - Per-plugin key/value storage

    func readStorage(for pluginID: String) -> [String: String] {
        guard let plugin = installedPlugin(id: pluginID),
              let data = try? Data(contentsOf: plugin.storageURL),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }

    func setStorageValue(_ value: String?, forKey key: String, pluginID: String) {
        guard let plugin = installedPlugin(id: pluginID) else { return }
        var dict = readStorage(for: pluginID)
        if let value {
            dict[key] = value
        } else {
            dict.removeValue(forKey: key)
        }
        if let encoded = try? JSONEncoder().encode(dict) {
            try? encoded.write(to: plugin.storageURL, options: .atomic)
        }
    }

    // MARK: - Helpers

    nonisolated static func validatedEntryURL(_ entry: String, in directory: URL) -> URL? {
        let trimmed = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("/"),
              !trimmed.contains(".."),
              !trimmed.contains(":"),
              !trimmed.contains("\\") else { return nil }
        let root = directory.standardizedFileURL.resolvingSymlinksInPath()
        let resolved = root.appendingPathComponent(trimmed).standardizedFileURL.resolvingSymlinksInPath()
        guard resolved.path.hasPrefix(root.path + "/") else { return nil }
        return resolved
    }

    private nonisolated static func prettyJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    private nonisolated static func unzip(_ archiveURL: URL, to destination: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archiveURL.path, destination.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw PluginError.archiveExtractionFailed
        }
    }

    private nonisolated static func locatePluginRoot(in extractedDir: URL) -> URL? {
        let fm = FileManager.default
        if fm.fileExists(atPath: extractedDir.appendingPathComponent("plugin.json").path) ||
            fm.fileExists(atPath: extractedDir.appendingPathComponent("index.html").path) {
            return extractedDir
        }
        guard let children = try? fm.contentsOfDirectory(
            at: extractedDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return nil }
        let dirs = children.filter { url in
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            return isDir && url.lastPathComponent != "__MACOSX"
        }
        for dir in dirs {
            if fm.fileExists(atPath: dir.appendingPathComponent("plugin.json").path) ||
                fm.fileExists(atPath: dir.appendingPathComponent("index.html").path) {
                return dir
            }
        }
        return nil
    }
}

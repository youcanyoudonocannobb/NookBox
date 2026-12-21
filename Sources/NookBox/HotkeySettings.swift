import AppKit
import Carbon

struct HotkeySettings: Codable, Equatable {
    var key: String
    var option = true
    var shift = true
    var control = false
    var command = false

    var isValid: Bool {
        Self.keyCodes[key.uppercased()] != nil && (option || shift || control || command)
    }

    var keyCode: UInt32 {
        Self.keyCodes[key.uppercased()] ?? Self.keyCodes["S"]!
    }

    var carbonModifiers: UInt32 {
        var value = 0
        if option { value |= optionKey }
        if shift { value |= shiftKey }
        if control { value |= controlKey }
        if command { value |= cmdKey }
        return UInt32(value)
    }

    var symbol: String {
        var parts: [String] = []
        if control { parts.append("⌃") }
        if option { parts.append("⌥") }
        if shift { parts.append("⇧") }
        if command { parts.append("⌘") }
        return parts.joined() + key.uppercased()
    }

    var cocoaModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if option { flags.insert(.option) }
        if shift { flags.insert(.shift) }
        if control { flags.insert(.control) }
        if command { flags.insert(.command) }
        return flags
    }

    /// The key equivalent AppKit needs to draw this shortcut natively in a
    /// menu. Named keys use the control characters or function-key code points
    /// that NSMenuItem expects instead of their display names.
    var menuKeyEquivalent: String {
        func functionKey(_ value: Int) -> String {
            UnicodeScalar(UInt32(value)).map { String(Character($0)) } ?? ""
        }
        switch key.uppercased() {
        case "SPACE": return " "
        case "↩": return "\r"
        case "⇥": return "\t"
        case "⌫": return "\u{8}"
        case "ESC": return "\u{1b}"
        case "⌦": return functionKey(NSDeleteFunctionKey)
        case "←": return functionKey(NSLeftArrowFunctionKey)
        case "→": return functionKey(NSRightArrowFunctionKey)
        case "↓": return functionKey(NSDownArrowFunctionKey)
        case "↑": return functionKey(NSUpArrowFunctionKey)
        case "↖": return functionKey(NSHomeFunctionKey)
        case "↘": return functionKey(NSEndFunctionKey)
        case "⇞": return functionKey(NSPageUpFunctionKey)
        case "⇟": return functionKey(NSPageDownFunctionKey)
        case let name where name.count > 1 && name.hasPrefix("F"):
            guard let number = Int(name.dropFirst()), (1...35).contains(number) else { return "" }
            return functionKey(NSF1FunctionKey + number - 1)
        default:
            return key.count == 1 ? key.lowercased() : ""
        }
    }

    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X",
        8: "C", 9: "V", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R",
        16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6",
        23: "5", 24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0",
        30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P", 36: "↩",
        37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space",
        50: "`", 51: "⌫", 53: "Esc", 79: "F18", 80: "F19",
        96: "F5", 97: "F6", 98: "F7", 99: "F3",
        100: "F8", 101: "F9", 103: "F11", 105: "F13", 106: "F16",
        107: "F14", 109: "F10", 111: "F12", 113: "F15", 115: "↖",
        116: "⇞", 117: "⌦", 118: "F4", 119: "↘", 120: "F2",
        121: "⇟", 122: "F1", 123: "←", 124: "→", 125: "↓", 126: "↑"
    ]
    private static let keyCodes: [String: UInt32] = Dictionary(
        uniqueKeysWithValues: keyNames.map { (String($0.value).uppercased(), UInt32($0.key)) }
    )
    /// Non-typing keys that are safe to capture with Shift alone while a
    /// shortcut text field is focused (unlike Shift+letter or Shift+=, which
    /// are needed to type manual notation such as "Option+Shift+S").
    private static let shiftOnlyCapturableKeyCodes: Set<UInt16> = [
        49, // Space
        53, // Esc
        79, 80, 96, 97, 98, 99, 100, 101, 103, 105, 106, 107, 109, 111, 113, 118, 120, 122 // F1-F19
    ]
    private static let inputKeyAliases: [String: String] = [
        "空格": "SPACE",
        "空格键": "SPACE",
        "spacebar": "SPACE",
        "␣": "SPACE",
        "回车": "↩",
        "enter": "↩",
        "return": "↩",
        "tab": "⇥",
        "制表符": "⇥",
        "escape": "ESC",
        "退格": "⌫",
        "backspace": "⌫",
        "delete": "⌫"
    ]

    /// Returns whether a live keyDown inside a shortcut recorder field should
    /// be captured as a hotkey rather than passed through for manual typing.
    static func shouldCaptureLiveKeyEvent(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        let flags = modifiers.intersection([.command, .option, .control, .shift])
        if flags.contains(.option) || flags.contains(.control) || flags.contains(.command) {
            return true
        }
        return flags == .shift && shiftOnlyCapturableKeyCodes.contains(keyCode)
    }

    static func fromKeyEvent(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> HotkeySettings? {
        let flags = modifiers.intersection([.command, .option, .control, .shift])
        guard !flags.isEmpty, let key = keyNames[keyCode] else { return nil }
        return HotkeySettings(
            key: key,
            option: flags.contains(.option),
            shift: flags.contains(.shift),
            control: flags.contains(.control),
            command: flags.contains(.command)
        )
    }

    static func parseInput(_ input: String) -> HotkeySettings? {
        let normalized = input
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !normalized.isEmpty else { return nil }

        let tokens = Set(normalized
            .split(whereSeparator: { "+＋-—– \u{3000}".contains($0) })
            .map(String.init))
        let control = normalized.contains("⌃") || normalized.contains("control") ||
            tokens.contains("ctrl")
        let option = normalized.contains("⌥") || normalized.contains("option") ||
            normalized.contains("alt") || tokens.contains("opt")
        let shift = normalized.contains("⇧") || normalized.contains("shift")
        let command = normalized.contains("⌘") || normalized.contains("command") ||
            tokens.contains("cmd")
        guard control || option || shift || command else { return nil }

        var remaining = normalized
        for removable in ["control", "ctrl", "option", "opt", "alt", "shift",
                          "command", "cmd", "⌃", "⌥", "⇧", "⌘", "+", "＋", "-", "—", "–", " ", "\u{3000}"] {
            remaining = remaining.replacingOccurrences(of: removable, with: "")
        }
        let key = inputKeyAliases[remaining] ?? remaining.uppercased()
        guard let code = keyCodes[key], let canonicalKey = keyNames[UInt16(code)] else { return nil }
        return HotkeySettings(key: canonicalKey, option: option, shift: shift, control: control, command: command)
    }
}

enum HotkeyCategory: String, CaseIterable {
    case capture
    case translation
    case tools
    case system

    var title: String {
        switch self {
        case .capture: return "截图与录屏"
        case .translation: return "识别与翻译"
        case .tools: return "效率工具"
        case .system: return "系统与桌面"
        }
    }
}

/// All additional app features that users can optionally bind to global shortcuts.
/// Adding a new case here automatically makes it discoverable and searchable in
/// Settings → Shortcuts → Add Shortcut.
enum CustomHotkeyAction: String, CaseIterable, Codable, Identifiable, Hashable {
    case scrollAutomatic
    case scrollManual
    case recordVideo
    case recordGIF
    case importImage
    case pasteImage
    case textTranslation
    case quickActions
    case toolbox
    case screenColorPicker
    case pdfTools
    case qrGenerator
    case imageWatermark
    case codeConverter
    case toggleMenuBarCollapse
    case toggleDockPreview
    case toggleDesktopOrganizer
    case organizeDesktopNow
    case toggleDesktopIcons
    case preferences
    case checkForUpdates

    var id: String { rawValue }

    var hotkeyID: UInt32 {
        switch self {
        case .scrollAutomatic: return 101
        case .scrollManual: return 102
        case .recordVideo: return 103
        case .recordGIF: return 104
        case .importImage: return 105
        case .pasteImage: return 106
        case .textTranslation: return 107
        case .quickActions: return 108
        case .toolbox: return 109
        case .preferences: return 110
        case .checkForUpdates: return 111
        case .screenColorPicker: return 112
        case .pdfTools: return 113
        case .qrGenerator: return 114
        case .imageWatermark: return 115
        case .codeConverter: return 116
        case .toggleMenuBarCollapse: return 117
        case .toggleDockPreview: return 118
        case .toggleDesktopOrganizer: return 119
        case .organizeDesktopNow: return 120
        case .toggleDesktopIcons: return 121
        }
    }

    var title: String {
        switch self {
        case .scrollAutomatic: return "自动长截图"
        case .scrollManual: return "手动长截图"
        case .recordVideo: return "录制 MP4 视频"
        case .recordGIF: return "录制 GIF 动图"
        case .importImage: return "导入图片"
        case .pasteImage: return "粘贴图片"
        case .textTranslation: return "文字翻译"
        case .quickActions: return "快捷操作"
        case .toolbox: return "工具箱"
        case .screenColorPicker: return "屏幕取色"
        case .pdfTools: return "PDF 工具"
        case .qrGenerator: return "二维码生成"
        case .imageWatermark: return "图片水印"
        case .codeConverter: return "代码语言转换"
        case .toggleMenuBarCollapse: return "收起/展开菜单栏图标"
        case .toggleDockPreview: return "开关程序坞窗口预览"
        case .toggleDesktopOrganizer: return "显示/隐藏桌面整理"
        case .organizeDesktopNow: return "一键整理桌面"
        case .toggleDesktopIcons: return "显示/隐藏桌面图标"
        case .preferences: return "偏好设置"
        case .checkForUpdates: return "检查更新"
        }
    }

    var symbol: String {
        switch self {
        case .scrollAutomatic: return "rectangle.expand.vertical"
        case .scrollManual: return "hand.point.up"
        case .recordVideo: return "record.circle"
        case .recordGIF: return "photo.on.rectangle.angled"
        case .importImage: return "photo.badge.plus"
        case .pasteImage: return "doc.on.clipboard.fill"
        case .textTranslation: return "text.bubble"
        case .quickActions: return "bolt"
        case .toolbox: return "wrench.and.screwdriver"
        case .screenColorPicker: return "eyedropper"
        case .pdfTools: return "doc.richtext"
        case .qrGenerator: return "qrcode"
        case .imageWatermark: return "drop.halffull"
        case .codeConverter: return "chevron.left.forwardslash.chevron.right"
        case .toggleMenuBarCollapse: return "menubar.arrow.up.rectangle"
        case .toggleDockPreview: return "dock.rectangle"
        case .toggleDesktopOrganizer: return "rectangle.grid.2x2"
        case .organizeDesktopNow: return "sparkles"
        case .toggleDesktopIcons: return "eye.slash"
        case .preferences: return "gearshape"
        case .checkForUpdates: return "arrow.triangle.2.circlepath"
        }
    }

    var category: HotkeyCategory {
        switch self {
        case .scrollAutomatic, .scrollManual, .recordVideo, .recordGIF, .importImage, .pasteImage:
            return .capture
        case .textTranslation:
            return .translation
        case .quickActions, .toolbox, .screenColorPicker, .pdfTools, .qrGenerator, .imageWatermark, .codeConverter:
            return .tools
        case .toggleMenuBarCollapse, .toggleDockPreview, .toggleDesktopOrganizer, .organizeDesktopNow, .toggleDesktopIcons, .preferences, .checkForUpdates:
            return .system
        }
    }

    var preferredDefaultKey: String {
        switch self {
        case .scrollAutomatic: return "L"
        case .scrollManual: return "M"
        case .recordVideo: return "R"
        case .recordGIF: return "G"
        case .importImage: return "I"
        case .pasteImage: return "P"
        case .textTranslation: return "E"
        case .quickActions: return "K"
        case .toolbox: return "B"
        case .screenColorPicker: return "C"
        case .pdfTools: return "D"
        case .qrGenerator: return "Q"
        case .imageWatermark: return "W"
        case .codeConverter: return "J"
        case .toggleMenuBarCollapse: return "H"
        case .toggleDockPreview: return "Y"
        case .toggleDesktopOrganizer: return "F"
        case .organizeDesktopNow: return "N"
        case .toggleDesktopIcons: return "X"
        case .preferences: return ","
        case .checkForUpdates: return "U"
        }
    }

    /// Extra search terms for Settings → Shortcuts → Add Shortcut.
    var searchKeywords: [String] {
        switch self {
        case .scrollAutomatic: return ["长截图", "自动", "scroll", "stitch"]
        case .scrollManual: return ["长截图", "手动", "scroll"]
        case .recordVideo: return ["录屏", "录制", "mp4", "video", "record"]
        case .recordGIF: return ["录屏", "动图", "gif", "record"]
        case .importImage: return ["导入", "图片", "import", "image"]
        case .pasteImage: return ["粘贴", "图片", "paste"]
        case .textTranslation: return ["翻译", "文字", "translate"]
        case .quickActions: return ["快捷", "模板", "action"]
        case .toolbox: return ["工具", "json", "base64", "toolbox"]
        case .screenColorPicker: return ["取色", "吸管", "颜色", "color", "picker", "hex"]
        case .pdfTools: return ["pdf", "文档", "转换", "合并", "拆分"]
        case .qrGenerator: return ["二维码", "qr", "qrcode"]
        case .imageWatermark: return ["水印", "去水印", "加水印", "watermark"]
        case .codeConverter: return ["代码", "转换", "ts", "js", "go", "python", "code"]
        case .toggleMenuBarCollapse: return ["菜单栏", "收缩", "收起", "展开", "折叠", "menubar", "collapse", "ibar"]
        case .toggleDockPreview: return ["程序坞", "dock", "预览", "缩略图", "idock", "preview"]
        case .toggleDesktopOrganizer: return ["桌面", "整理", "分区", "deskx", "desktop", "organizer"]
        case .organizeDesktopNow: return ["桌面", "一键", "归档", "整理", "organize", "archive"]
        case .toggleDesktopIcons: return ["桌面", "图标", "隐藏", "显示", "desktop", "icons", "hide"]
        case .preferences: return ["设置", "偏好", "preferences", "settings"]
        case .checkForUpdates: return ["更新", "版本", "update"]
        }
    }

    static func matching(_ rawQuery: String, in actions: [CustomHotkeyAction]) -> [CustomHotkeyAction] {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return actions }
        return actions.filter { action in
            action.title.lowercased().contains(query)
                || L(action.title).lowercased().contains(query)
                || action.rawValue.lowercased().contains(query)
                || action.category.title.lowercased().contains(query)
                || L(action.category.title).lowercased().contains(query)
                || action.searchKeywords.contains(where: { $0.lowercased().contains(query) })
        }
    }
}

extension Notification.Name {
    static let nookboxCancelHotkeyRecording = Notification.Name("dev.nookbox.cancelHotkeyRecording")
}

/// Tracks active hotkey recorder fields by stable token so focus transitions
/// between sibling fields or missed `onDisappear` callbacks cannot leave global
/// shortcuts permanently unregistered.
struct HotkeyCaptureState {
    private var activeTokens: Set<UUID> = []

    var isCapturing: Bool { !activeTokens.isEmpty }

    /// Returns `true` when global hotkeys must be paused (`false -> true`).
    mutating func begin(_ token: UUID) -> Bool {
        let wasCapturing = isCapturing
        activeTokens.insert(token)
        return !wasCapturing && isCapturing
    }

    /// Returns `true` when global hotkeys must be restored (`true -> false`).
    mutating func end(_ token: UUID) -> Bool {
        guard activeTokens.remove(token) != nil else { return false }
        return !isCapturing
    }

    /// Clears every active recorder token. Returns `true` if global hotkeys were paused.
    mutating func resetAll() -> Bool {
        let wasCapturing = isCapturing
        activeTokens.removeAll()
        return wasCapturing
    }
}

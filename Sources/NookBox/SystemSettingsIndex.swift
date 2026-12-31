import AppKit
import Foundation

/// A searchable macOS System Settings pane or deep-linked settings section
/// surfaced directly in the NookBox Launcher.
struct SystemSettingEntry: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let category: String
    let urlString: String
    let symbol: String
    let tintHex: String
    let searchTerms: [String]
    let prefPaneURL: URL?

    var displayTitle: String {
        prefPaneURL == nil ? L(title) : title
    }

    var displaySubtitle: String {
        if prefPaneURL != nil {
            return "\(L("系统设置")) · \(L("扩展面板"))"
        }
        let localizedCategory = L(category)
        return localizedCategory == displayTitle
            ? L("系统设置")
            : "\(L("系统设置")) · \(localizedCategory)"
    }

    init(
        id: String,
        title: String,
        category: String,
        urlString: String,
        symbol: String,
        tintHex: String,
        searchTerms: [String],
        prefPaneURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.category = category
        self.urlString = urlString
        self.symbol = symbol
        self.tintHex = tintHex
        self.searchTerms = searchTerms
        self.prefPaneURL = prefPaneURL
    }
}

struct SystemSettingMatch: Equatable, Sendable {
    let entry: SystemSettingEntry
    let priority: Int
    let isHighPriority: Bool
}

/// Curated macOS System Settings panes + key Privacy/Security deep links,
/// supplemented with dynamically discovered third-party `.prefPane` bundles.
enum SystemSettingsCatalog {
    private static let browsePrefixes: [String] = [
        "系统设置", "系统偏好设置", "system settings", "system preferences", "settings", "prefs", "设置", "sys"
    ]

    /// Built-in macOS System Settings panes and deep-linked sections.
    static let builtInEntries: [SystemSettingEntry] = [
        // MARK: Network & Connectivity
        make(
            id: "wifi",
            title: "Wi-Fi",
            category: "网络与无线",
            url: "x-apple.systempreferences:com.apple.wifi-settings-extension",
            symbol: "wifi",
            tint: "0A84FF",
            terms: ["wifi", "wi-fi", "wlan", "wireless", "hotspot", "无线网络", "无线局域网", "热点", "网络连接", "wuxian", "wxwl"]
        ),
        make(
            id: "bluetooth",
            title: "蓝牙",
            category: "网络与无线",
            url: "x-apple.systempreferences:com.apple.BluetoothSettings",
            symbol: "dot.radiowaves.left.and.right",
            tint: "0A84FF",
            terms: ["bluetooth", "bt", "airpods", "headphone", "蓝牙", "蓝牙耳机", "蓝牙设备", "耳机", "lanya", "ly"]
        ),
        make(
            id: "network",
            title: "网络",
            category: "网络与无线",
            url: "x-apple.systempreferences:com.apple.Network-Settings.extension",
            symbol: "network",
            tint: "0A84FF",
            terms: ["network", "ethernet", "proxy", "dns", "tcp", "ipv4", "ipv6", "网络", "以太网", "有线网络", "代理", "网络代理", "代理服务器", "wangluo", "wl", "daili"]
        ),
        make(
            id: "vpn",
            title: "VPN",
            category: "网络与无线",
            url: "x-apple.systempreferences:com.apple.NetworkExtensionSettingsUI.NESettingsUIExtension",
            symbol: "lock.shield",
            tint: "0A84FF",
            terms: ["vpn", "virtual private network", "虚拟专用网", "代理"]
        ),
        make(
            id: "battery",
            title: "电池",
            category: "电源与能耗",
            url: "x-apple.systempreferences:com.apple.Battery-Settings.extension",
            symbol: "battery.100",
            tint: "30D158",
            terms: ["battery", "power", "energy", "low power mode", "charging", "电池", "电池健康", "低电量模式", "续航", "充电", "电源管理", "能耗", "dianchi", "dc"]
        ),

        // MARK: General & Sub-panes
        make(
            id: "general",
            title: "通用",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.systempreferences.GeneralSettings",
            symbol: "gearshape.fill",
            tint: "8E8E93",
            terms: ["general", "通用", "系统通用", "tongyong", "ty"]
        ),
        make(
            id: "about",
            title: "关于本机",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.SystemProfiler.AboutExtension",
            symbol: "laptopcomputer",
            tint: "8E8E93",
            terms: ["about", "about this mac", "serial number", "chip", "memory", "macos version", "hardware", "关于本机", "本机信息", "序列号", "芯片", "内存", "系统版本", "电脑配置", "硬件信息", "guanyubenji", "gybj", "xuliehao"]
        ),
        make(
            id: "softwareUpdate",
            title: "软件更新",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.Software-Update-Settings.extension",
            symbol: "arrow.triangle.2.circlepath",
            tint: "8E8E93",
            terms: ["software update", "macos update", "upgrade", "beta", "软件更新", "系统更新", "系统升级", "自动更新", "ruanjiangengxin", "rjgx", "xitonggengxin"]
        ),
        make(
            id: "storage",
            title: "储存空间",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.settings.Storage",
            symbol: "internaldrive",
            tint: "8E8E93",
            terms: ["storage", "disk space", "ssd", "capacity", "储存空间", "存储空间", "磁盘空间", "硬盘空间", "存储管理", "清理空间", "chucunkongjian", "cckj", "cipankongjian"]
        ),
        make(
            id: "airdropHandoff",
            title: "隔空投送与接力",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.AirDrop-Handoff-Settings.extension",
            symbol: "airplayaudio",
            tint: "0A84FF",
            terms: ["airdrop", "handoff", "continuity", "airplay", "universal clipboard", "隔空投送", "接力", "连续互通", "隔空播放", "通用剪贴板", "gkts", "gekongtousong", "jieli"]
        ),
        make(
            id: "loginItems",
            title: "登录项与扩展",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
            symbol: "person.badge.key",
            tint: "8E8E93",
            terms: ["login items", "startup", "launch at login", "background", "extensions", "登录项", "登录项与扩展", "开机自启", "自启动", "开机启动", "启动项", "后台运行", "denglxiang", "dlx", "kjzq", "kaijiziqi"]
        ),
        make(
            id: "languageRegion",
            title: "语言与地区",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.Localization-Settings.extension",
            symbol: "globe",
            tint: "0A84FF",
            terms: ["language", "region", "locale", "temperature", "measurement", "语言与地区", "系统语言", "地区", "区域设置", "日历格式", "温度单位", "yuyanyudiqu", "yydq", "xitongyuyan"]
        ),
        make(
            id: "dateTime",
            title: "日期与时间",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.Date-Time-Settings.extension",
            symbol: "clock.fill",
            tint: "0A84FF",
            terms: ["date", "time", "timezone", "clock", "24-hour", "ntp", "日期与时间", "时区", "时间设置", "自动设置时间", "24小时制", "riqiyushijian", "rqysj", "shiqu"]
        ),
        make(
            id: "sharing",
            title: "共享",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.Sharing-Settings.extension",
            symbol: "folder.badge.person.crop",
            tint: "0A84FF",
            terms: ["sharing", "remote login", "ssh", "screen sharing", "file sharing", "smb", "hostname", "共享", "远程登录", "屏幕共享", "文件共享", "远程管理", "本机主机名", "gongxiang", "gx", "yuanchengdenglu"]
        ),
        make(
            id: "timeMachine",
            title: "时间机器",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension",
            symbol: "clock.arrow.circlepath",
            tint: "30D158",
            terms: ["time machine", "backup", "restore", "时间机器", "备份", "磁盘备份", "shijianjiqi", "sjjq", "beifen"]
        ),
        make(
            id: "transferReset",
            title: "传输或还原",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.Transfer-Reset-Settings.extension",
            symbol: "arrow.counterclockwise",
            tint: "8E8E93",
            terms: ["transfer", "reset", "erase", "factory reset", "migration", "传输或还原", "抹掉所有内容和设置", "重置电脑", "恢复出厂设置", "迁移助理", "chuanshu", "huanyuan", "chongzhi"]
        ),
        make(
            id: "startupDisk",
            title: "启动磁盘",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.Startup-Disk-Settings.extension",
            symbol: "externaldrive.fill",
            tint: "8E8E93",
            terms: ["startup disk", "boot", "volume", "启动磁盘", "启动宗卷", "qidongcipan", "qdcp"]
        ),
        make(
            id: "deviceManagement",
            title: "设备管理与描述文件",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.Profiles-Settings.extension",
            symbol: "doc.badge.gearshape",
            tint: "8E8E93",
            terms: ["device management", "profiles", "mdm", "configuration profile", "certificate", "设备管理", "描述文件", "配置文件", "企业证书", "shebeiguanli", "miaoshuwenjian", "mswj"]
        ),
        make(
            id: "appleCare",
            title: "AppleCare 与保修",
            category: "通用",
            url: "x-apple.systempreferences:com.apple.Coverage-Settings.extension",
            symbol: "checkmark.shield",
            tint: "FF3B30",
            terms: ["applecare", "warranty", "coverage", "保修", "保障状态", "质保", "baoxiu"]
        ),

        // MARK: Appearance, Display & Desktop
        make(
            id: "appearance",
            title: "外观",
            category: "外观与显示",
            url: "x-apple.systempreferences:com.apple.Appearance-Settings.extension",
            symbol: "paintbrush.fill",
            tint: "AF52DE",
            terms: ["appearance", "dark mode", "light mode", "theme", "accent color", "highlight color", "scrollbar", "外观", "深色模式", "暗黑模式", "浅色模式", "夜间模式", "主题色", "强调色", "高亮颜色", "滚动条", "waiguan", "wg", "shensemoshi", "anheimoshi"]
        ),
        make(
            id: "accessibility",
            title: "辅助功能",
            category: "外观与显示",
            url: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension",
            symbol: "accessibility",
            tint: "0A84FF",
            terms: ["accessibility", "voiceover", "zoom", "reduce motion", "pointer size", "contrast", "辅助功能", "无障碍", "旁白", "缩放", "减弱动态效果", "指针大小", "语音控制", "fuzhugongneng", "wuzhangai", "fzgn", "wza"]
        ),
        make(
            id: "controlCenter",
            title: "控制中心与菜单栏",
            category: "外观与显示",
            url: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension",
            symbol: "switch.2",
            tint: "8E8E93",
            terms: ["control center", "menu bar", "battery percentage", "clock", "控制中心", "菜单栏", "电池百分比", "自动隐藏菜单栏", "状态栏", "kongzhizhongxin", "caidanlan", "kzzx", "cdl"]
        ),
        make(
            id: "desktopDock",
            title: "桌面与程序坞",
            category: "外观与显示",
            url: "x-apple.systempreferences:com.apple.Desktop-Settings.extension",
            symbol: "dock.rectangle",
            tint: "0A84FF",
            terms: ["desktop", "dock", "hot corners", "stage manager", "mission control", "window tiling", "widgets", "桌面与程序坞", "程序坞", "触发角", "台前调度", "调度中心", "窗口平铺", "小组件", "自动隐藏程序坞", "默认浏览器", "zhuomian", "chengxuwu", "zm", "cxw", "cfj"]
        ),
        make(
            id: "displays",
            title: "显示器",
            category: "外观与显示",
            url: "x-apple.systempreferences:com.apple.Displays-Settings.extension",
            symbol: "display",
            tint: "0A84FF",
            terms: ["display", "displays", "monitor", "screen", "resolution", "refresh rate", "brightness", "night shift", "true tone", "hdr", "arrangement", "显示器", "分辨率", "刷新率", "亮度", "夜览", "原彩显示", "外接显示器", "屏幕缩放", "显示器排列", "主显示器", "xianshiqi", "xsq", "fenbianlv", "fbl", "shuaxinlv", "yelan"]
        ),
        make(
            id: "wallpaper",
            title: "墙纸",
            category: "外观与显示",
            url: "x-apple.systempreferences:com.apple.Wallpaper-Settings.extension",
            symbol: "photo.on.rectangle",
            tint: "32ADE6",
            terms: ["wallpaper", "background", "desktop picture", "screen saver", "墙纸", "壁纸", "桌面壁纸", "桌面背景", "屏保设置", "qiangzhi", "bizhi", "qz", "bz"]
        ),
        make(
            id: "spotlight",
            title: "聚焦",
            category: "外观与显示",
            url: "x-apple.systempreferences:com.apple.Spotlight-Settings.extension",
            symbol: "magnifyingglass",
            tint: "8E8E93",
            terms: ["spotlight", "search", "index", "聚焦", "聚焦搜索", "搜索索引", "搜索隐私", "jujiao", "jj"]
        ),
        make(
            id: "siri",
            title: "Siri",
            category: "外观与显示",
            url: "x-apple.systempreferences:com.apple.Siri-Settings.extension",
            symbol: "sparkles",
            tint: "AF52DE",
            terms: ["siri", "apple intelligence", "voice assistant", "语音助手", "智能助手"]
        ),

        // MARK: Notifications, Sound, Focus & Screen Time
        make(
            id: "notifications",
            title: "通知",
            category: "通知与声音",
            url: "x-apple.systempreferences:com.apple.Notifications-Settings.extension",
            symbol: "bell.badge.fill",
            tint: "FF3B30",
            terms: ["notifications", "alerts", "banners", "badges", "通知", "通知中心", "横幅", "消息推送", "提醒", "tongzhi", "tz"]
        ),
        make(
            id: "sound",
            title: "声音",
            category: "通知与声音",
            url: "x-apple.systempreferences:com.apple.Sound-Settings.extension",
            symbol: "speaker.wave.3.fill",
            tint: "FF2D55",
            terms: ["sound", "audio", "volume", "speaker", "microphone", "input", "output", "alert sound", "声音", "声效", "音量", "扬声器", "麦克风", "提示音", "输出设备", "输入设备", "音频", "shengyin", "sy", "yinliang"]
        ),
        make(
            id: "focus",
            title: "专注模式",
            category: "通知与声音",
            url: "x-apple.systempreferences:com.apple.Focus-Settings.extension",
            symbol: "moon.fill",
            tint: "5856D6",
            terms: ["focus", "do not disturb", "dnd", "专注模式", "勿扰模式", "请勿打扰", "免打扰", "zhuanzhu", "wurao", "zz", "wr"]
        ),
        make(
            id: "screenTime",
            title: "屏幕使用时间",
            category: "通知与声音",
            url: "x-apple.systempreferences:com.apple.Screen-Time-Settings.extension",
            symbol: "hourglass",
            tint: "5856D6",
            terms: ["screen time", "app limits", "downtime", "屏幕使用时间", "屏幕时间", "停用时间", "应用限额", "pingmushijian", "pmsj"]
        ),

        // MARK: Security, Privacy & Accounts
        make(
            id: "lockScreen",
            title: "锁定屏幕",
            category: "隐私与安全",
            url: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension",
            symbol: "lock.fill",
            tint: "1C1C1E",
            terms: ["lock screen", "screen saver timeout", "turn display off", "require password", "锁定屏幕", "锁屏设置", "自动息屏", "自动锁屏", "关闭显示器时间", "密码要求", "suodingpingmu", "sdpm", "suopingshezhi"]
        ),
        make(
            id: "privacySecurity",
            title: "隐私与安全性",
            category: "隐私与安全",
            url: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension",
            symbol: "hand.raised.fill",
            tint: "0A84FF",
            terms: ["privacy", "security", "permissions", "gatekeeper", "allow apps", "隐私与安全性", "隐私与安全", "隐私", "安全性", "权限管理", "应用权限", "任何来源", "yinsi", "anquan", "ys", "aq", "quanxian"]
        ),
        make(
            id: "privacyScreenRecording",
            title: "录屏与系统录音权限",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
            symbol: "record.circle",
            tint: "0A84FF",
            terms: ["screen recording", "screen capture permission", "录屏权限", "截屏权限", "屏幕录制", "屏幕录制权限", "录屏与系统录音", "lupingquanxian", "lpqx"]
        ),
        make(
            id: "privacyAccessibility",
            title: "辅助功能权限",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            symbol: "figure.arms.open",
            tint: "0A84FF",
            terms: ["accessibility permission", "辅助功能权限", "辅助权限", "无障碍权限", "fuzhugongnengquanxian"]
        ),
        make(
            id: "privacyAutomation",
            title: "自动化权限",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation",
            symbol: "gearshape.2.fill",
            tint: "0A84FF",
            terms: ["automation permission", "applescript", "自动化权限", "自动化", "zidonghuaquanxian"]
        ),
        make(
            id: "privacyFullDiskAccess",
            title: "完全磁盘访问权限",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles",
            symbol: "internaldrive.fill",
            tint: "0A84FF",
            terms: ["full disk access", "disk permission", "完全磁盘访问权限", "完全磁盘访问", "磁盘访问权限", "cipanfangwen"]
        ),
        make(
            id: "privacyLocation",
            title: "定位服务",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices",
            symbol: "location.fill",
            tint: "0A84FF",
            terms: ["location services", "gps", "location permission", "定位服务", "位置权限", "定位权限", "dingwei", "dw"]
        ),
        make(
            id: "privacyCamera",
            title: "摄像头权限",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera",
            symbol: "camera.fill",
            tint: "0A84FF",
            terms: ["camera permission", "webcam", "摄像头权限", "相机权限", "摄像头", "shexiangtou", "xiangjiquanxian"]
        ),
        make(
            id: "privacyMicrophone",
            title: "麦克风权限",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone",
            symbol: "mic.fill",
            tint: "FF9500",
            terms: ["microphone permission", "mic permission", "麦克风权限", "录音权限", "maikefengquanxian"]
        ),
        make(
            id: "privacyInputMonitoring",
            title: "输入监控权限",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent",
            symbol: "keyboard.badge.eye",
            tint: "0A84FF",
            terms: ["input monitoring", "keystroke", "输入监控", "输入监控权限", "键盘监控", "shurujiankong"]
        ),
        make(
            id: "privacyFilesAndFolders",
            title: "文件和文件夹权限",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders",
            symbol: "folder.fill",
            tint: "0A84FF",
            terms: ["files and folders", "folder permission", "文件和文件夹", "文件和文件夹权限", "文件夹权限", "wenjianjiaquanxian"]
        ),
        make(
            id: "firewall",
            title: "防火墙",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?Firewall",
            symbol: "flame.fill",
            tint: "FF9500",
            terms: ["firewall", "network firewall", "防火墙", "网络防火墙", "fanghuoqiang", "fhq"]
        ),
        make(
            id: "fileVault",
            title: "文件保险箱",
            category: "隐私与安全性",
            url: "x-apple.systempreferences:com.apple.preference.security?FDE",
            symbol: "lock.doc.fill",
            tint: "30D158",
            terms: ["filevault", "disk encryption", "文件保险箱", "磁盘加密", "硬盘加密", "wenjianbaoxianxiang"]
        ),
        make(
            id: "touchIDPassword",
            title: "触控 ID 与密码",
            category: "隐私与安全",
            url: "x-apple.systempreferences:com.apple.Touch-ID-Settings.extension",
            symbol: "touchid",
            tint: "FF2D55",
            terms: ["touch id", "fingerprint", "password", "apple watch unlock", "触控id与密码", "触控id", "指纹", "指纹解锁", "登录密码", "修改密码", "密码", "chukongid", "zhiwen", "mima", "zw", "mm"]
        ),
        make(
            id: "usersGroups",
            title: "用户与群组",
            category: "账户",
            url: "x-apple.systempreferences:com.apple.Users-Groups-Settings.extension",
            symbol: "person.2.fill",
            tint: "0A84FF",
            terms: ["users", "groups", "account", "admin", "auto login", "guest user", "用户与群组", "用户", "群组", "账户", "管理员", "自动登录", "客人用户", "yonghuyuqunzu", "yh"]
        ),
        make(
            id: "appleAccount",
            title: "Apple 账户",
            category: "账户",
            url: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings",
            symbol: "person.crop.circle.fill",
            tint: "0A84FF",
            terms: ["apple account", "apple id", "appleid", "media and purchases", "apple账户", "苹果账号", "苹果账户", "pingguozhanghao"]
        ),
        make(
            id: "icloud",
            title: "iCloud",
            category: "账户",
            url: "x-apple.systempreferences:com.apple.systempreferences.AppleIDSettings:icloud",
            symbol: "icloud.fill",
            tint: "32ADE6",
            terms: ["icloud", "icloud drive", "find my", "云盘", "icloud云盘", "云同步", "查找我的mac"]
        ),
        make(
            id: "familySharing",
            title: "家人共享",
            category: "账户",
            url: "x-apple.systempreferences:com.apple.Family-Settings.extension",
            symbol: "figure.2.and.child.holdinghands",
            tint: "30D158",
            terms: ["family", "family sharing", "家人共享", "家庭共享", "jiarengongxiang", "jrgx"]
        ),
        make(
            id: "internetAccounts",
            title: "互联网账户",
            category: "账户",
            url: "x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension",
            symbol: "at",
            tint: "0A84FF",
            terms: ["internet accounts", "mail account", "calendar account", "google account", "互联网账户", "邮箱账户", "邮件账户", "日历账户", "hulianwangzhanghu"]
        ),
        make(
            id: "wallet",
            title: "钱包与 Apple Pay",
            category: "账户",
            url: "x-apple.systempreferences:com.apple.WalletSettingsExtension",
            symbol: "creditcard.fill",
            tint: "1C1C1E",
            terms: ["wallet", "apple pay", "credit card", "钱包与apple pay", "钱包", "银行卡", "qianbao", "qb"]
        ),
        make(
            id: "gameCenter",
            title: "Game Center",
            category: "账户",
            url: "x-apple.systempreferences:com.apple.Game-Center-Settings.extension",
            symbol: "gamecontroller.fill",
            tint: "AF52DE",
            terms: ["game center", "gamecenter", "游戏中心", "youxizhongxin"]
        ),

        // MARK: Input & Peripherals
        make(
            id: "keyboard",
            title: "键盘",
            category: "输入设备",
            url: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
            symbol: "keyboard.fill",
            tint: "8E8E93",
            terms: ["keyboard", "shortcuts", "input source", "dictation", "text replacement", "modifier keys", "key repeat", "键盘", "快捷键", "键盘快捷键", "输入法", "输入源", "文本替换", "听写", "修饰键", "按键重复", "jianpan", "jp", "shurufa", "srf", "kuaijiejian"]
        ),
        make(
            id: "trackpad",
            title: "触控板",
            category: "输入设备",
            url: "x-apple.systempreferences:com.apple.Trackpad-Settings.extension",
            symbol: "rectangle.and.hand.point.up.left.filled",
            tint: "8E8E93",
            terms: ["trackpad", "gestures", "tap to click", "natural scrolling", "force click", "触控板", "触摸板", "手势", "轻点来点按", "滚动方向", "自然滚动", "三指拖移", "chukongban", "ckb"]
        ),
        make(
            id: "mouse",
            title: "鼠标",
            category: "输入设备",
            url: "x-apple.systempreferences:com.apple.Mouse-Settings.extension",
            symbol: "computermouse.fill",
            tint: "8E8E93",
            terms: ["mouse", "scroll", "tracking speed", "secondary click", "鼠标", "滚轮", "跟踪速度", "右键", "辅助点按", "鼠标速度", "shubiao", "sb"]
        ),
        make(
            id: "printersScanners",
            title: "打印机与扫描仪",
            category: "外设",
            url: "x-apple.systempreferences:com.apple.Print-Scan-Settings.extension",
            symbol: "printer.fill",
            tint: "8E8E93",
            terms: ["printer", "printers", "scanner", "scanners", "print", "打印机与扫描仪", "打印机", "扫描仪", "打印", "dayinji", "dyj"]
        ),
        make(
            id: "gameControllers",
            title: "游戏控制器",
            category: "外设",
            url: "x-apple.systempreferences:com.apple.Game-Controller-Settings.extension",
            symbol: "gamecontroller.fill",
            tint: "8E8E93",
            terms: ["game controller", "game controllers", "gamepad", "joystick", "xbox", "dualsense", "游戏控制器", "手柄", "游戏手柄", "youxikongzhiqi", "shoubing"]
        )
    ]

    /// Discovers third-party `.prefPane` bundles installed in `/Library/PreferencePanes`
    /// and `~/Library/PreferencePanes` so custom panes are searchable alongside
    /// macOS's built-in System Settings panes.
    nonisolated static func scanThirdPartyPreferencePanes(
        directories: [URL]? = nil
    ) -> [SystemSettingEntry] {
        let roots = directories ?? [
            URL(fileURLWithPath: "/Library/PreferencePanes", isDirectory: true),
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/PreferencePanes", isDirectory: true)
        ]
        var seen = Set<String>()
        var results: [SystemSettingEntry] = []
        for directory in roots {
            guard let children = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in children where url.pathExtension.lowercased() == "prefpane" {
                autoreleasepool {
                    let standardized = url.resolvingSymlinksInPath().standardizedFileURL
                    guard seen.insert(standardized.path).inserted else { return }
                    let infoDict = NSDictionary(contentsOf: standardized.appendingPathComponent("Contents/Info.plist")) as? [String: Any]
                    let fileStem = standardized.deletingPathExtension().lastPathComponent
                    let displayName = (try? standardized.resourceValues(forKeys: [.localizedNameKey]).localizedName)
                        ?? (infoDict?["CFBundleDisplayName"] as? String)
                        ?? (infoDict?["NSPrefPaneIconLabel"] as? String)
                        ?? (infoDict?["CFBundleName"] as? String)
                        ?? fileStem
                    let cleanTitle = displayName.replacingOccurrences(of: "\n", with: " ")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleanTitle.isEmpty else { return }
                    let terms = buildTerms(title: cleanTitle, extra: [fileStem, "prefpane", "偏好设置"])
                    results.append(SystemSettingEntry(
                        id: "prefpane.\(standardized.path)",
                        title: cleanTitle,
                        category: "扩展面板",
                        urlString: standardized.absoluteString,
                        symbol: "gearshape.fill",
                        tintHex: "8E8E93",
                        searchTerms: terms,
                        prefPaneURL: standardized
                    ))
                }
            }
        }
        return results.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    nonisolated static func allEntries(extraPreferencePanes: [SystemSettingEntry] = []) -> [SystemSettingEntry] {
        guard !extraPreferencePanes.isEmpty else { return builtInEntries }
        return builtInEntries + extraPreferencePanes
    }

    /// Searches macOS System Settings panes and deep-linked sections.
    /// Supports Chinese, English, Pinyin, initials, multi-token queries,
    /// and explicit prefixes like `"系统设置 蓝牙"` or `"settings wifi"`.
    nonisolated static func matches(
        for rawQuery: String,
        in entries: [SystemSettingEntry] = builtInEntries,
        limit: Int = 6
    ) -> [SystemSettingMatch] {
        guard limit > 0 else { return [] }
        let trimmed = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let lower = trimmed.lowercased()

        // Explicit browse query: "系统设置" / "system settings" / "系统设置 蓝牙" / "settings wifi"
        if let stripped = stripBrowsePrefix(from: lower) {
            if stripped.isEmpty {
                return entries.prefix(limit).map {
                    SystemSettingMatch(entry: $0, priority: 2, isHighPriority: false)
                }
            }
            return scoreEntries(entries, query: stripped, forcedSettingsScope: true, limit: limit)
        }

        // Avoid hijacking single ASCII letter app searches ("s" -> Safari, "c" -> Chrome).
        let compact = lower.filter { !$0.isWhitespace }
        if compact.count == 1 && compact.allSatisfy(\.isASCII) {
            return []
        }

        return scoreEntries(entries, query: lower, forcedSettingsScope: false, limit: limit)
    }

    private nonisolated static func stripBrowsePrefix(from lower: String) -> String? {
        for prefix in browsePrefixes {
            if lower == prefix {
                return ""
            }
            if lower.hasPrefix(prefix + " ") {
                return String(lower.dropFirst(prefix.count))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private nonisolated static func scoreEntries(
        _ entries: [SystemSettingEntry],
        query lower: String,
        forcedSettingsScope: Bool,
        limit: Int
    ) -> [SystemSettingMatch] {
        let compact = lower.filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return [] }
        let tokens = lower.split(whereSeparator: \.isWhitespace).map(String.init)
        let enableFuzzy = compact.count >= 4 && tokens.count == 1 && compact.allSatisfy(\.isASCII)

        var scored: [(entry: SystemSettingEntry, priority: Int, index: Int)] = []
        for (index, entry) in entries.enumerated() {
            let titleLower = entry.title.lowercased()
            let titleCompact = titleLower.filter { !$0.isWhitespace }
            let displayLower = entry.displayTitle.lowercased()
            let displayCompact = displayLower.filter { !$0.isWhitespace }
            let terms = entry.searchTerms

            let priority: Int?
            if titleLower == lower || titleCompact == compact ||
                displayLower == lower || displayCompact == compact ||
                terms.contains(lower) || terms.contains(compact) {
                priority = 0
            } else if titleLower.hasPrefix(lower) || titleCompact.hasPrefix(compact) ||
                        displayLower.hasPrefix(lower) || displayCompact.hasPrefix(compact) ||
                        terms.contains(where: { $0.hasPrefix(lower) || $0.hasPrefix(compact) }) {
                priority = 1
            } else if tokens.count > 1,
                      tokens.allSatisfy({ token in
                          titleLower.contains(token) ||
                          displayLower.contains(token) ||
                          entry.category.lowercased().contains(token) ||
                          terms.contains(where: { $0.contains(token) })
                      }) {
                priority = 2
            } else if compact.count >= 2,
                      (titleLower.contains(lower) || titleCompact.contains(compact) ||
                       displayLower.contains(lower) || displayCompact.contains(compact) ||
                       terms.contains(where: { $0.contains(lower) || $0.contains(compact) })) {
                priority = 3
            } else if enableFuzzy,
                      terms.contains(where: { $0.count >= compact.count && fuzzyContains($0, needle: compact) }) {
                priority = 4
            } else {
                priority = nil
            }

            if let priority {
                scored.append((entry, priority, index))
            }
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
                return lhs.index < rhs.index
            }
            .prefix(limit)
            .map { item in
                let isHigh = item.priority == 0 || (forcedSettingsScope && item.priority <= 2)
                return SystemSettingMatch(
                    entry: item.entry,
                    priority: item.priority,
                    isHighPriority: isHigh
                )
            }
    }

    private nonisolated static func make(
        id: String,
        title: String,
        category: String,
        url: String,
        symbol: String,
        tint: String,
        terms: [String]
    ) -> SystemSettingEntry {
        let allTerms = buildTerms(
            title: title,
            extra: [category] + terms
        )
        return SystemSettingEntry(
            id: "sys.\(id)",
            title: title,
            category: category,
            urlString: url,
            symbol: symbol,
            tintHex: tint,
            searchTerms: allTerms
        )
    }

    private nonisolated static func buildTerms(title: String, extra: [String]) -> [String] {
        var raw = [title, title.replacingOccurrences(of: " ", with: "")] + extra
        let pinyin = title.applyingTransform(.mandarinToLatin, reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false) ?? ""
        if !pinyin.isEmpty {
            let compact = pinyin.replacingOccurrences(of: " ", with: "").lowercased()
            let initials = pinyin.split(whereSeparator: \.isWhitespace)
                .compactMap { $0.first.map(String.init) }
                .joined()
                .lowercased()
            if !compact.isEmpty { raw.append(compact) }
            if !initials.isEmpty { raw.append(initials) }
        }
        var seen = Set<String>()
        var result: [String] = []
        for item in raw {
            let cleaned = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !cleaned.isEmpty, seen.insert(cleaned).inserted else { continue }
            result.append(cleaned)
        }
        return result
    }

    private nonisolated static func fuzzyContains(_ haystack: String, needle: String) -> Bool {
        guard !needle.isEmpty else { return true }
        var index = needle.startIndex
        for character in haystack {
            if character == needle[index] {
                index = needle.index(after: index)
                if index == needle.endIndex { return true }
            }
        }
        return false
    }
}

@MainActor
enum SystemSettingsOpener {
    static func open(_ entry: SystemSettingEntry) -> String? {
        if let prefPaneURL = entry.prefPaneURL {
            guard FileManager.default.fileExists(atPath: prefPaneURL.path) else {
                return "\(L("无法打开")) \(entry.title)"
            }
            yieldActivationToSystemSettings()
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            NSWorkspace.shared.open(prefPaneURL, configuration: config) { app, error in
                Task { @MainActor in
                    if let app {
                        if app.isHidden { app.unhide() }
                        if !app.isActive { app.activate() }
                    } else if error != nil {
                        _ = NSWorkspace.shared.open(prefPaneURL)
                    }
                }
            }
            return nil
        }

        guard let url = URL(string: entry.urlString) else {
            return "\(L("无法打开")) \(entry.title)"
        }
        yieldActivationToSystemSettings()
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(url, configuration: config) { app, error in
            Task { @MainActor in
                if let app {
                    if app.isHidden { app.unhide() }
                    if !app.isActive { app.activate() }
                } else if error != nil {
                    _ = NSWorkspace.shared.open(url)
                }
            }
        }
        return nil
    }

    private static func yieldActivationToSystemSettings() {
        guard let settingsApp = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.systempreferences")
            .first(where: { !$0.isTerminated }) else { return }
        NSApp?.yieldActivation(to: settingsApp)
        if settingsApp.isHidden { settingsApp.unhide() }
    }
}

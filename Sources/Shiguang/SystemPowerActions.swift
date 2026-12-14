import AppKit
import ApplicationServices
import CoreServices
import Darwin

/// System power and session commands surfaced directly in the launcher
/// (Sleep, Lock Screen, Turn Off Display, Shut Down, Restart, Log Out, etc.).
enum SystemPowerAction: String, CaseIterable, Identifiable, Sendable {
    case sleep
    case lockScreen
    case sleepDisplay
    case shutDown
    case restart
    case logOut
    case screenSaver
    case emptyTrash

    struct Match: Equatable, Sendable {
        let action: SystemPowerAction
        let priority: Int
        let isHighPriority: Bool
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sleep: return L("睡眠")
        case .lockScreen: return L("锁屏")
        case .sleepDisplay: return L("息屏")
        case .shutDown: return L("关机")
        case .restart: return L("重启")
        case .logOut: return L("退出登录")
        case .screenSaver: return L("屏幕保护")
        case .emptyTrash: return L("清空废纸篓")
        }
    }

    var detail: String {
        switch self {
        case .sleep: return L("立即让电脑进入睡眠状态")
        case .lockScreen: return L("立即锁定当前屏幕")
        case .sleepDisplay: return L("关闭显示器进入节能状态")
        case .shutDown: return L("关闭所有应用并关闭电脑电源")
        case .restart: return L("关闭所有应用并重新启动电脑")
        case .logOut: return L("注销当前用户并返回登录界面")
        case .screenSaver: return L("立即启动系统屏幕保护程序")
        case .emptyTrash: return L("永久删除废纸篓中的所有文件")
        }
    }

    var badge: String {
        switch self {
        case .sleep: return "sleep"
        case .lockScreen: return "lock"
        case .sleepDisplay: return "display"
        case .shutDown: return "shutdown"
        case .restart: return "restart"
        case .logOut: return "logout"
        case .screenSaver: return "saver"
        case .emptyTrash: return "trash"
        }
    }

    var symbol: String {
        switch self {
        case .sleep: return "moon.zzz.fill"
        case .lockScreen: return "lock.fill"
        case .sleepDisplay: return "display"
        case .shutDown: return "power"
        case .restart: return "arrow.clockwise.circle"
        case .logOut: return "rectangle.portrait.and.arrow.right"
        case .screenSaver: return "sparkles.tv"
        case .emptyTrash: return "trash"
        }
    }

    var requiresConfirmation: Bool {
        switch self {
        case .sleep, .lockScreen, .sleepDisplay, .screenSaver:
            return false
        case .shutDown, .restart, .logOut, .emptyTrash:
            return true
        }
    }

    var isDestructive: Bool {
        requiresConfirmation
    }

    var confirmationTitle: String {
        switch self {
        case .shutDown: return L("确定要关机吗？")
        case .restart: return L("确定要重启电脑吗？")
        case .logOut: return L("确定要退出当前登录吗？")
        case .emptyTrash: return L("确定要清空废纸篓吗？")
        case .sleep, .lockScreen, .sleepDisplay, .screenSaver:
            return title
        }
    }

    var confirmationMessage: String {
        switch self {
        case .shutDown:
            return L("系统将关闭所有应用并关闭电脑电源，请确认未保存的文件已保存。")
        case .restart:
            return L("系统将关闭所有应用并重新启动电脑，请确认未保存的文件已保存。")
        case .logOut:
            return L("系统将关闭当前账户的所有应用并返回登录界面。")
        case .emptyTrash:
            return L("废纸篓中的所有项目将被永久删除，且无法撤销。")
        case .sleep, .lockScreen, .sleepDisplay, .screenSaver:
            return detail
        }
    }

    var confirmButtonTitle: String {
        switch self {
        case .shutDown: return L("关机")
        case .restart: return L("重启")
        case .logOut: return L("退出登录")
        case .emptyTrash: return L("清空废纸篓")
        case .sleep, .lockScreen, .sleepDisplay, .screenSaver:
            return L("执行")
        }
    }

    /// Keep `xm` free for RandomDataType.name (`姓名`); use `sm` / `shuimian` / `xiumian` here.
    var keywords: [String] {
        switch self {
        case .sleep:
            return ["sleep", "suspend", "睡眠", "休眠", "电脑睡眠", "电源", "sm", "shuimian", "xiumian"]
        case .lockScreen:
            return ["lock", "lockscreen", "锁屏", "锁定屏幕", "锁定", "sp", "suoping"]
        case .sleepDisplay:
            return ["displaysleep", "screenoff", "息屏", "熄屏", "黑屏", "关闭显示器", "关闭屏幕", "xp", "xiping"]
        case .shutDown:
            return ["shutdown", "poweroff", "power", "halt", "关机", "关闭电脑", "电源", "gj", "guanji"]
        case .restart:
            return ["restart", "reboot", "重启", "重新启动", "重启电脑", "电源", "cq", "chongqi"]
        case .logOut:
            return ["logout", "signout", "注销", "退出登录", "登出", "zx", "zhuxiao", "tcdl"]
        case .screenSaver:
            return ["screensaver", "屏保", "屏幕保护", "pb", "pingbao"]
        case .emptyTrash:
            return ["trash", "emptytrash", "废纸篓", "清空废纸篓", "清空垃圾桶", "垃圾桶", "fzl", "qkfzl"]
        }
    }

    static func matches(for rawQuery: String) -> [Match] {
        let lower = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let compact = lower.filter { !$0.isWhitespace }
        guard !compact.isEmpty else { return [] }
        // Avoid hijacking single-letter app searches like "s" (Safari) or "c" (Chrome).
        if compact.count == 1 && compact.allSatisfy(\.isASCII) {
            return []
        }
        let isNonASCII = !compact.allSatisfy(\.isASCII)

        var scored: [Match] = []
        for action in allCases {
            let titleLower = action.title.lowercased()
            let titleCompact = titleLower.filter { !$0.isWhitespace }
            if action.keywords.contains(compact) || action.keywords.contains(lower) ||
                titleLower == lower || titleCompact == compact {
                scored.append(Match(action: action, priority: 0, isHighPriority: true))
            } else if titleLower.hasPrefix(lower) || titleCompact.hasPrefix(compact) {
                scored.append(Match(action: action, priority: 1, isHighPriority: isNonASCII))
            } else if action.keywords.contains(where: { $0.hasPrefix(compact) }) {
                scored.append(Match(action: action, priority: 2, isHighPriority: isNonASCII))
            } else if compact.count >= 2 &&
                        (action.keywords.contains(where: { $0.contains(compact) }) ||
                         titleLower.contains(lower) || titleCompact.contains(compact)) {
                scored.append(Match(action: action, priority: 3, isHighPriority: false))
            }
        }
        return scored.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority < rhs.priority }
            return (allCases.firstIndex(of: lhs.action) ?? 0) < (allCases.firstIndex(of: rhs.action) ?? 0)
        }
    }

    static func matching(_ rawQuery: String) -> [SystemPowerAction] {
        matches(for: rawQuery).map(\.action)
    }
}

enum SystemPowerExecutionResult: Equatable, Sendable {
    case succeeded
    case permissionDenied(target: String)
    case failed(message: String)
}

enum SystemPowerExecutor {
    @MainActor
    static func perform(_ action: SystemPowerAction) {
        if action.requiresConfirmation {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = action.confirmationTitle
            alert.informativeText = action.confirmationMessage
            alert.addButton(withTitle: L("取消"))
            let confirmButton = alert.addButton(withTitle: action.confirmButtonTitle)
            confirmButton.hasDestructiveAction = action.isDestructive
            NSApp.activate(ignoringOtherApps: true)
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }

        switch action {
        case .lockScreen:
            if lockScreenImmediately() { return }
            runDetached(action) { runProcess("/usr/bin/pmset", arguments: ["displaysleepnow"]) }
        case .screenSaver:
            launchScreenSaver()
        case .sleep:
            runDetached(action) {
                let pmset = runProcess("/usr/bin/pmset", arguments: ["sleepnow"])
                if pmset == .succeeded { return .succeeded }
                return sendLoginWindowEvent(
                    AEEventID(kAESleep),
                    fallbackScript: "tell application \"System Events\" to sleep"
                )
            }
        case .sleepDisplay:
            runDetached(action) { runProcess("/usr/bin/pmset", arguments: ["displaysleepnow"]) }
        case .shutDown:
            runDetached(action) {
                sendLoginWindowEvent(
                    AEEventID(kAEShutDown),
                    fallbackScript: "tell application \"System Events\" to shut down"
                )
            }
        case .restart:
            runDetached(action) {
                sendLoginWindowEvent(
                    AEEventID(kAERestart),
                    fallbackScript: "tell application \"System Events\" to restart"
                )
            }
        case .logOut:
            runDetached(action) {
                sendLoginWindowEvent(
                    AEEventID(kAEReallyLogOut),
                    fallbackScript: "tell application \"System Events\" to log out"
                )
            }
        case .emptyTrash:
            runDetached(action) {
                runAppleScript(
                    "tell application \"Finder\" to empty trash",
                    targetBundleID: "com.apple.finder",
                    targetDisplayName: "Finder"
                )
            }
        }
    }

    @MainActor
    private static func runDetached(_ action: SystemPowerAction,
                                    work: @escaping @Sendable () -> SystemPowerExecutionResult) {
        Task.detached(priority: .userInitiated) {
            let result = work()
            await MainActor.run {
                presentIfNeeded(result, for: action)
            }
        }
    }

    @MainActor
    private static func presentIfNeeded(_ result: SystemPowerExecutionResult, for action: SystemPowerAction) {
        switch result {
        case .succeeded:
            return
        case .permissionDenied(let target):
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("需要自动化权限")
            alert.informativeText = String(
                format: L("执行「%@」需要允许 NookBox 控制「%@」。请在「系统设置 > 隐私与安全性 > 自动化」中开启后重试。"),
                action.title,
                target
            )
            alert.addButton(withTitle: L("打开自动化设置"))
            alert.addButton(withTitle: L("取消"))
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                NSWorkspace.shared.open(url)
            }
        case .failed(let message):
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("系统操作失败")
            alert.informativeText = message
            alert.addButton(withTitle: L("知道了"))
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    private static func lockScreenImmediately() -> Bool {
        typealias LockFunction = @convention(c) () -> Void
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY) else {
            return false
        }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "SACLockScreenImmediate") else {
            return false
        }
        let lock = unsafeBitCast(symbol, to: LockFunction.self)
        lock()
        return true
    }

    @MainActor
    private static func launchScreenSaver() {
        let url = URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, error in
            guard let error else { return }
            Task { @MainActor in
                presentIfNeeded(.failed(message: error.localizedDescription), for: .screenSaver)
            }
        }
    }

    private static func runProcess(_ executablePath: String, arguments: [String]) -> SystemPowerExecutionResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        let stderrPipe = Pipe()
        process.standardError = stderrPipe
        process.standardOutput = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus == 0 {
                return .succeeded
            }
            let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let detail = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return .failed(message: detail.isEmpty ? L("系统指令执行失败。") : detail)
        } catch {
            return .failed(message: error.localizedDescription)
        }
    }

    private static func sendLoginWindowEvent(_ eventID: AEEventID,
                                             fallbackScript: String) -> SystemPowerExecutionResult {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.loginwindow")
        if let targetDesc = target.aeDesc {
            let permission = AEDeterminePermissionToAutomateTarget(
                targetDesc,
                AEEventClass(kCoreEventClass),
                eventID,
                true
            )
            if permission == OSStatus(errAEEventNotPermitted) {
                return .permissionDenied(target: "loginwindow")
            }
            if permission == noErr {
                let event = NSAppleEventDescriptor.appleEvent(
                    withEventClass: AEEventClass(kCoreEventClass),
                    eventID: eventID,
                    targetDescriptor: target,
                    returnID: AEReturnID(kAutoGenerateReturnID),
                    transactionID: AETransactionID(kAnyTransactionID)
                )
                if let eventDesc = event.aeDesc {
                    var reply = AppleEvent()
                    let status = AESendMessage(eventDesc, &reply, AESendMode(kAENoReply), 5000)
                    if reply.descriptorType != typeNull {
                        AEDisposeDesc(&reply)
                    }
                    if status == noErr || status == OSStatus(errAETimeout) {
                        return .succeeded
                    }
                    if status == OSStatus(errAEEventNotPermitted) {
                        return .permissionDenied(target: "loginwindow")
                    }
                }
            }
        }
        return runAppleScript(
            fallbackScript,
            targetBundleID: "com.apple.systemevents",
            targetDisplayName: "System Events"
        )
    }

    private static func runAppleScript(_ source: String,
                                       targetBundleID: String,
                                       targetDisplayName: String) -> SystemPowerExecutionResult {
        let target = NSAppleEventDescriptor(bundleIdentifier: targetBundleID)
        if let targetDesc = target.aeDesc {
            let permission = AEDeterminePermissionToAutomateTarget(
                targetDesc,
                AEEventClass(typeWildCard),
                AEEventID(typeWildCard),
                true
            )
            if permission == OSStatus(errAEEventNotPermitted) {
                return .permissionDenied(target: targetDisplayName)
            }
        }
        guard let script = NSAppleScript(source: source) else {
            return .failed(message: L("无法创建系统指令。"))
        }
        var errorInfo: NSDictionary?
        script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = (errorInfo[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            if code == Int(errAEEventNotPermitted) {
                return .permissionDenied(target: targetDisplayName)
            }
            let detail = (errorInfo[NSAppleScript.errorMessage] as? String)
                ?? (errorInfo[NSAppleScript.errorBriefMessage] as? String)
                ?? L("系统拒绝了此操作。")
            return .failed(message: detail)
        }
        return .succeeded
    }
}

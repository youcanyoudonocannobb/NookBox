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

struct SystemPowerFeedback: Equatable, Sendable {
    enum Tone: Equatable, Sendable {
        case success
        case info
        case warning
    }

    let title: String
    let detail: String?
    let tone: Tone
}

enum SystemPowerExecutionResult: Equatable, Sendable {
    case succeeded
    case alreadyEmpty
    case canceled
    case permissionDenied(target: String)
    case failed(message: String)
}

enum TrashInspectionResult: Equatable, Sendable {
    case count(Int)
    case permissionDenied(target: String)
    case canceled
    case failed(message: String)
}

enum SystemPowerExecutor {
    /// Non-blocking toast feedback hook wired by AppDelegate so status/error notices
    /// never enter `NSAlert.runModal()` and never freeze global hotkeys or screenshots.
    @MainActor
    static var onFeedback: ((SystemPowerFeedback) -> Void)?

    @MainActor
    private static var isInspectingOrEmptyingTrash = false

    @MainActor
    static func perform(_ action: SystemPowerAction) {
        if action == .emptyTrash {
            performEmptyTrash()
            return
        }

        if action.requiresConfirmation {
            SystemActionDialogController.shared.show(
                title: action.confirmationTitle,
                message: action.confirmationMessage,
                primaryTitle: action.confirmButtonTitle,
                secondaryTitle: L("取消"),
                isDestructive: action.isDestructive
            ) {
                executeConfirmed(action)
            }
            return
        }

        executeConfirmed(action)
    }

    @MainActor
    private static func performEmptyTrash() {
        guard !isInspectingOrEmptyingTrash else { return }
        isInspectingOrEmptyingTrash = true

        Task.detached(priority: .userInitiated) {
            let inspection = inspectTrashItemCount()
            await MainActor.run {
                isInspectingOrEmptyingTrash = false
                switch inspection {
                case .count(0):
                    deliverFeedback(SystemPowerFeedback(
                        title: L("废纸篓已经是空的"),
                        detail: L("无需清空。"),
                        tone: .info
                    ))
                case .count(let count):
                    let message = String(
                        format: L("废纸篓中共有 %d 个项目，将被永久删除且无法撤销。"),
                        count
                    )
                    SystemActionDialogController.shared.show(
                        title: SystemPowerAction.emptyTrash.confirmationTitle,
                        message: message,
                        primaryTitle: SystemPowerAction.emptyTrash.confirmButtonTitle,
                        secondaryTitle: L("取消"),
                        isDestructive: true
                    ) {
                        isInspectingOrEmptyingTrash = true
                        runDetached(.emptyTrash) {
                            emptyTrashWithSafetyCheck()
                        } onComplete: {
                            isInspectingOrEmptyingTrash = false
                        }
                    }
                case .canceled:
                    return
                case .permissionDenied(let target):
                    presentIfNeeded(.permissionDenied(target: target), for: .emptyTrash)
                case .failed(let message):
                    presentIfNeeded(.failed(message: message), for: .emptyTrash)
                }
            }
        }
    }

    @MainActor
    private static func executeConfirmed(_ action: SystemPowerAction) {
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
            runDetached(action) { emptyTrashWithSafetyCheck() }
        }
    }

    @MainActor
    private static func runDetached(_ action: SystemPowerAction,
                                    work: @escaping @Sendable () -> SystemPowerExecutionResult,
                                    onComplete: (@MainActor () -> Void)? = nil) {
        Task.detached(priority: .userInitiated) {
            let result = work()
            await MainActor.run {
                onComplete?()
                presentIfNeeded(result, for: action)
            }
        }
    }

    @MainActor
    private static func deliverFeedback(_ feedback: SystemPowerFeedback) {
        if let onFeedback {
            onFeedback(feedback)
        } else {
            SystemActionDialogController.shared.show(
                title: feedback.title,
                message: feedback.detail ?? "",
                primaryTitle: L("知道了"),
                secondaryTitle: nil,
                isDestructive: false,
                onConfirm: {}
            )
        }
    }

    @MainActor
    private static func presentIfNeeded(_ result: SystemPowerExecutionResult, for action: SystemPowerAction) {
        switch result {
        case .succeeded:
            if action == .emptyTrash {
                deliverFeedback(SystemPowerFeedback(
                    title: L("已清空废纸篓"),
                    detail: nil,
                    tone: .success
                ))
            }
            return
        case .alreadyEmpty:
            deliverFeedback(SystemPowerFeedback(
                title: L("废纸篓已经是空的"),
                detail: L("无需清空。"),
                tone: .info
            ))
        case .canceled:
            return
        case .permissionDenied(let target):
            let message = String(
                format: L("执行「%@」需要允许 Trove 控制「%@」。请在「系统设置 > 隐私与安全性 > 自动化」中开启后重试。"),
                action.title,
                target
            )
            SystemActionDialogController.shared.show(
                title: L("需要自动化权限"),
                message: message,
                primaryTitle: L("打开自动化设置"),
                secondaryTitle: L("取消"),
                isDestructive: false
            ) {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                    NSWorkspace.shared.open(url)
                }
            }
        case .failed(let message):
            deliverFeedback(SystemPowerFeedback(
                title: action == .emptyTrash ? L("清空废纸篓未完成") : L("系统操作失败"),
                detail: message,
                tone: .warning
            ))
        }
    }

    /// Inspects how many items are currently in Finder's Trash (across all mounted volumes).
    static func inspectTrashItemCount() -> TrashInspectionResult {
        if let denied = checkAutomationPermission(targetBundleID: "com.apple.finder", targetDisplayName: "Finder") {
            return .permissionDenied(target: denied)
        }
        guard let script = NSAppleScript(source: "tell application \"Finder\" to count of items of trash") else {
            return .failed(message: L("无法创建系统指令。"))
        }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = (errorInfo[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            if code == Int(errAEEventNotPermitted) {
                return .permissionDenied(target: "Finder")
            }
            if code == -128 {
                return .canceled
            }
            let detail = (errorInfo[NSAppleScript.errorMessage] as? String)
                ?? (errorInfo[NSAppleScript.errorBriefMessage] as? String)
                ?? L("无法读取废纸篓状态。")
            return .failed(message: detail)
        }
        return .count(max(0, Int(descriptor.int32Value)))
    }

    /// Empties Trash via Finder while avoiding Finder's spurious `-10000` error when Trash is empty.
    static func emptyTrashWithSafetyCheck() -> SystemPowerExecutionResult {
        if let denied = checkAutomationPermission(targetBundleID: "com.apple.finder", targetDisplayName: "Finder") {
            return .permissionDenied(target: denied)
        }
        let source = """
        tell application "Finder"
            if (count of items of trash) is 0 then
                return 0
            end if
            empty trash
            return 1
        end tell
        """
        guard let script = NSAppleScript(source: source) else {
            return .failed(message: L("无法创建系统指令。"))
        }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = (errorInfo[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            if code == Int(errAEEventNotPermitted) {
                return .permissionDenied(target: "Finder")
            }
            if code == -128 {
                return .canceled
            }
            // If Finder threw an error (e.g. -10000 "operation could not be completed")
            // when the trash is actually empty now, report it cleanly as already empty.
            if case .count(0) = inspectTrashItemCount() {
                return .alreadyEmpty
            }
            return .failed(message: L("部分文件可能正在使用或被锁定，请在访达中查看。"))
        }
        return descriptor.int32Value == 0 ? .alreadyEmpty : .succeeded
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

    private static func checkAutomationPermission(targetBundleID: String,
                                                  targetDisplayName: String) -> String? {
        let target = NSAppleEventDescriptor(bundleIdentifier: targetBundleID)
        if let targetDesc = target.aeDesc {
            let permission = AEDeterminePermissionToAutomateTarget(
                targetDesc,
                AEEventClass(typeWildCard),
                AEEventID(typeWildCard),
                true
            )
            if permission == OSStatus(errAEEventNotPermitted) {
                return targetDisplayName
            }
        }
        return nil
    }

    private static func runAppleScript(_ source: String,
                                       targetBundleID: String,
                                       targetDisplayName: String) -> SystemPowerExecutionResult {
        if let denied = checkAutomationPermission(targetBundleID: targetBundleID, targetDisplayName: targetDisplayName) {
            return .permissionDenied(target: denied)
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
            if code == -128 {
                return .canceled
            }
            let detail = (errorInfo[NSAppleScript.errorMessage] as? String)
                ?? (errorInfo[NSAppleScript.errorBriefMessage] as? String)
                ?? L("系统拒绝了此操作。")
            return .failed(message: detail)
        }
        return .succeeded
    }
}

/// Non-modal floating confirmation/permission dialog that never runs `NSApp.runModal`,
/// keeping global hotkeys (screenshots, launcher, clipboard) and menu bar responsive.
@MainActor
private final class SystemActionDialogController: NSObject, NSWindowDelegate {
    static let shared = SystemActionDialogController()

    private var panel: NSPanel?
    private var confirmHandler: (() -> Void)?

    func show(title: String,
              message: String,
              primaryTitle: String,
              secondaryTitle: String?,
              isDestructive: Bool,
              onConfirm: @escaping () -> Void) {
        dismiss()
        confirmHandler = onConfirm

        let width: CGFloat = 320
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 200),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.isReleasedWhenClosed = false
        panel.delegate = self

        let content = NSVisualEffectView()
        content.material = .popover
        content.blendingMode = .behindWindow
        content.state = .active
        content.translatesAutoresizingMaskIntoConstraints = false

        let iconView = NSImageView()
        iconView.image = NSApp.applicationIconImage
        iconView.imageScaling = .scaleProportionallyUpOrDown
        iconView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 56),
            iconView.heightAnchor.constraint(equalToConstant: 56),
        ])

        let titleField = NSTextField(labelWithString: title)
        titleField.font = .systemFont(ofSize: 15, weight: .bold)
        titleField.alignment = .center
        titleField.lineBreakMode = .byWordWrapping
        titleField.maximumNumberOfLines = 2
        titleField.preferredMaxLayoutWidth = width - 44

        let messageField = NSTextField(wrappingLabelWithString: message)
        messageField.font = .systemFont(ofSize: 12.5)
        messageField.textColor = .secondaryLabelColor
        messageField.alignment = .center
        messageField.preferredMaxLayoutWidth = width - 44

        let primaryButton = NSButton(title: primaryTitle, target: self, action: #selector(confirmClicked))
        primaryButton.bezelStyle = .rounded
        primaryButton.controlSize = .large
        primaryButton.keyEquivalent = "\r"
        if isDestructive {
            primaryButton.hasDestructiveAction = true
            primaryButton.bezelColor = .systemRed
        }

        let buttonsRow = NSStackView()
        buttonsRow.orientation = .horizontal
        buttonsRow.distribution = .fillEqually
        buttonsRow.spacing = 10
        buttonsRow.translatesAutoresizingMaskIntoConstraints = false

        if let secondaryTitle {
            let cancelButton = NSButton(title: secondaryTitle, target: self, action: #selector(cancelClicked))
            cancelButton.bezelStyle = .rounded
            cancelButton.controlSize = .large
            cancelButton.keyEquivalent = "\u{1b}"
            buttonsRow.addArrangedSubview(cancelButton)
        } else {
            primaryButton.keyEquivalent = "\u{1b}"
        }
        buttonsRow.addArrangedSubview(primaryButton)

        let stack = NSStackView(views: [iconView, titleField])
        if !message.isEmpty {
            stack.addArrangedSubview(messageField)
        }
        stack.addArrangedSubview(buttonsRow)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.setCustomSpacing(14, after: iconView)
        stack.setCustomSpacing(18, after: message.isEmpty ? titleField : messageField)
        stack.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(stack)
        panel.contentView = content

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 22),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -22),
            buttonsRow.widthAnchor.constraint(equalTo: stack.widthAnchor),
        ])

        content.layoutSubtreeIfNeeded()
        let fitted = content.fittingSize
        panel.setContentSize(NSSize(width: width, height: max(180, fitted.height)))

        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let x = (visible.midX - panel.frame.width / 2).rounded()
            let y = (visible.midY - panel.frame.height / 2 + 40).rounded()
            panel.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            panel.center()
        }

        self.panel = panel
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    @objc private func confirmClicked() {
        let handler = confirmHandler
        dismiss()
        handler?()
    }

    @objc private func cancelClicked() {
        dismiss()
    }

    func windowWillClose(_ notification: Notification) {
        confirmHandler = nil
        panel = nil
    }

    private func dismiss() {
        let existing = panel
        panel = nil
        confirmHandler = nil
        existing?.delegate = nil
        existing?.orderOut(nil)
        existing?.contentView = nil
    }
}

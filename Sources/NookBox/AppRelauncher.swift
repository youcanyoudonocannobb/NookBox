import AppKit

enum RelaunchFailure: LocalizedError {
    case invalidBundle
    case terminationTimeout

    var errorDescription: String? {
        switch self {
        case .invalidBundle: return "找不到当前应用的可执行文件，请从原来的应用位置重新打开。"
        case .terminationTimeout: return "旧进程尚未退出，已停止重启。请完全退出 Trove 后重新打开。"
        }
    }
}

enum AppRelauncher {
    static let helperFlag = "--nookbox-relaunch-after-exit"
    static let silentHelperFlag = "--nookbox-silent-relaunch-after-exit"
    static let silentRelaunchFlag = "--silent-memory-reset"
    static let updateHelperFlag = "--nookbox-install-update"

    struct UpdateTarget: Equatable {
        let pid: Int32
        let targetBundleURL: URL
        let stagedBundleURL: URL
        let stagingRootURL: URL
    }

    static func arguments(parentPID: Int32, bundleURL: URL) -> [String] {
        [helperFlag, String(parentPID), bundleURL.path]
    }

    static func silentArguments(parentPID: Int32, bundleURL: URL) -> [String] {
        [silentHelperFlag, String(parentPID), bundleURL.path]
    }

    static func updateArguments(parentPID: Int32, targetBundleURL: URL,
                                stagedBundleURL: URL, stagingRootURL: URL) -> [String] {
        [updateHelperFlag, String(parentPID), targetBundleURL.path, stagedBundleURL.path, stagingRootURL.path]
    }

    static func target(from arguments: [String]) -> (pid: Int32, url: URL)? {
        guard arguments.count == 4, arguments[1] == helperFlag,
              let pid = Int32(arguments[2]), pid > 0, arguments[3].hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: arguments[3]).standardizedFileURL
        guard url.pathExtension == "app" else { return nil }
        return (pid, url)
    }

    static func silentTarget(from arguments: [String]) -> (pid: Int32, url: URL)? {
        guard arguments.count == 4, arguments[1] == silentHelperFlag,
              let pid = Int32(arguments[2]), pid > 0, arguments[3].hasPrefix("/") else { return nil }
        let url = URL(fileURLWithPath: arguments[3]).standardizedFileURL
        guard url.pathExtension == "app" else { return nil }
        return (pid, url)
    }

    static func updateTarget(from arguments: [String]) -> UpdateTarget? {
        guard arguments.count == 6, arguments[1] == updateHelperFlag,
              let pid = Int32(arguments[2]), pid > 0,
              arguments[3].hasPrefix("/"),
              arguments[4].hasPrefix("/"),
              arguments[5].hasPrefix("/") else { return nil }
        let targetURL = URL(fileURLWithPath: arguments[3]).standardizedFileURL
        let stagedURL = URL(fileURLWithPath: arguments[4]).standardizedFileURL
        let stagingRootURL = URL(fileURLWithPath: arguments[5]).standardizedFileURL
        guard targetURL.pathExtension == "app", stagedURL.pathExtension == "app" else { return nil }
        return UpdateTarget(
            pid: pid,
            targetBundleURL: targetURL,
            stagedBundleURL: stagedURL,
            stagingRootURL: stagingRootURL
        )
    }

    static func start(bundleURL: URL, parentPID: Int32) throws {
        guard bundleURL.pathExtension == "app", let executable = Bundle(url: bundleURL)?.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw RelaunchFailure.invalidBundle
        }
        // Start an independent helper before terminating this process. No shell parses the path.
        let helper = Process()
        helper.executableURL = executable
        helper.arguments = arguments(parentPID: parentPID, bundleURL: bundleURL)
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
    }

    /// Launches a non-activating background relaunch helper for idle memory resets
    /// so focus never leaves the user's current foreground application.
    static func startSilent(bundleURL: URL, parentPID: Int32) throws {
        guard bundleURL.pathExtension == "app", let executable = Bundle(url: bundleURL)?.executableURL,
              FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw RelaunchFailure.invalidBundle
        }
        let helper = Process()
        helper.executableURL = executable
        helper.arguments = silentArguments(parentPID: parentPID, bundleURL: bundleURL)
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
    }

    /// Copies the current executable into the staging directory and launches it
    /// so it can safely replace `targetBundleURL` after `parentPID` exits,
    /// regardless of whether the target bundle is replaced on disk.
    static func startUpdateInstall(helperExecutableURL: URL, targetBundleURL: URL,
                                   stagedBundleURL: URL, stagingRootURL: URL,
                                   parentPID: Int32) throws {
        guard targetBundleURL.pathExtension == "app", stagedBundleURL.pathExtension == "app",
              FileManager.default.isExecutableFile(atPath: helperExecutableURL.path) else {
            throw RelaunchFailure.invalidBundle
        }
        let helperCopy = stagingRootURL.appendingPathComponent("NookBoxUpdater")
        try? FileManager.default.removeItem(at: helperCopy)
        try FileManager.default.copyItem(at: helperExecutableURL, to: helperCopy)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helperCopy.path)

        let helper = Process()
        helper.executableURL = helperCopy
        helper.arguments = updateArguments(
            parentPID: parentPID,
            targetBundleURL: targetBundleURL,
            stagedBundleURL: stagedBundleURL,
            stagingRootURL: stagingRootURL
        )
        helper.standardInput = FileHandle.nullDevice
        helper.standardOutput = FileHandle.nullDevice
        helper.standardError = FileHandle.nullDevice
        try helper.run()
    }

    /// Atomically swaps `targetBundleURL` with `stagedBundleURL`, keeping a
    /// same-volume backup until replacement succeeds and rolling back on failure.
    static func replaceBundle(at targetBundleURL: URL, with stagedBundleURL: URL) throws {
        let fm = FileManager.default
        let parentDir = targetBundleURL.deletingLastPathComponent()
        let backupURL = parentDir.appendingPathComponent(".NookBox-update-backup-\(UUID().uuidString).app")

        var movedOriginal = false
        if fm.fileExists(atPath: targetBundleURL.path) {
            try fm.moveItem(at: targetBundleURL, to: backupURL)
            movedOriginal = true
        }
        do {
            do {
                try fm.moveItem(at: stagedBundleURL, to: targetBundleURL)
            } catch {
                // Cross-volume staging (e.g. /var/folders -> external drive): fall back to ditto.
                let ditto = Process()
                ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                ditto.arguments = [stagedBundleURL.path, targetBundleURL.path]
                ditto.standardOutput = FileHandle.nullDevice
                ditto.standardError = FileHandle.nullDevice
                try ditto.run()
                ditto.waitUntilExit()
                guard ditto.terminationStatus == 0 else {
                    throw error
                }
            }
            if movedOriginal {
                try? fm.removeItem(at: backupURL)
            }
        } catch {
            try? fm.removeItem(at: targetBundleURL)
            if movedOriginal {
                try? fm.moveItem(at: backupURL, to: targetBundleURL)
            }
            throw error
        }
    }

    @MainActor
    static func runHelperIfNeeded() -> Bool {
        if let update = updateTarget(from: ProcessInfo.processInfo.arguments) {
            runUpdateHelper(update)
            return true
        }
        if let silent = silentTarget(from: ProcessInfo.processInfo.arguments) {
            runSilentHelper(silent)
            return true
        }
        guard let target = target(from: ProcessInfo.processInfo.arguments) else { return false }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                for attempt in 0..<200 {
                    if NSRunningApplication(processIdentifier: target.pid)?.isTerminated != false { break }
                    if attempt == 199 { throw RelaunchFailure.terminationTimeout }
                    try await Task.sleep(for: .milliseconds(100))
                }
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                configuration.allowsRunningApplicationSubstitution = false
                configuration.activates = true
                _ = try await NSWorkspace.shared.openApplication(at: target.url, configuration: configuration)
            } catch {
                app.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "重启 Trove 失败"
                alert.informativeText = "\(error.localizedDescription)\n应用位置：\(target.url.path)"
                alert.addButton(withTitle: "知道了")
                alert.runModal()
            }
            app.terminate(nil)
        }
        app.run()
        return true
    }

    @MainActor
    private static func runSilentHelper(_ target: (pid: Int32, url: URL)) {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            for attempt in 0..<600 {
                let deadBySignal = (kill(target.pid, 0) != 0 && errno == ESRCH)
                if deadBySignal || NSRunningApplication(processIdentifier: target.pid)?.isTerminated != false {
                    break
                }
                if attempt == 599 {
                    app.terminate(nil)
                    return
                }
                try? await Task.sleep(for: .milliseconds(15))
            }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.allowsRunningApplicationSubstitution = false
            configuration.activates = false
            configuration.addsToRecentItems = false
            configuration.arguments = [silentRelaunchFlag]
            _ = try? await NSWorkspace.shared.openApplication(at: target.url, configuration: configuration)
            app.terminate(nil)
        }
        app.run()
    }

    @MainActor
    private static func runUpdateHelper(_ update: UpdateTarget) {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                for attempt in 0..<250 {
                    if NSRunningApplication(processIdentifier: update.pid)?.isTerminated != false { break }
                    if attempt == 249 { throw RelaunchFailure.terminationTimeout }
                    try await Task.sleep(for: .milliseconds(100))
                }
                try await Task.detached(priority: .userInitiated) {
                    try replaceBundle(at: update.targetBundleURL, with: update.stagedBundleURL)
                    try? FileManager.default.removeItem(at: update.stagingRootURL)
                }.value
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                configuration.allowsRunningApplicationSubstitution = false
                configuration.activates = true
                _ = try await NSWorkspace.shared.openApplication(at: update.targetBundleURL, configuration: configuration)
            } catch {
                app.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "更新 Trove 失败"
                alert.informativeText = "\(error.localizedDescription)\n应用位置：\(update.targetBundleURL.path)\n旧版本与所有配置均已保留。"
                alert.addButton(withTitle: "知道了")
                alert.runModal()
            }
            app.terminate(nil)
        }
        app.run()
    }
}

import AppKit
import AudioToolbox
import Carbon
import CoreAudio
import CoreWLAN
import Darwin
import Foundation
import IOBluetooth
import IOKit
import IOKit.ps

enum SystemSensorKind: String, Sendable {
    case cpu
    case gpu
    case soc
    case ssd
    case other

    var titleKey: String {
        switch self {
        case .cpu: return "CPU 传感器"
        case .gpu: return "GPU 传感器"
        case .soc: return "SoC 传感器"
        case .ssd: return "SSD 传感器"
        case .other: return "温度传感器"
        }
    }
}

struct SystemSensorReading: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let kind: SystemSensorKind
    let celsius: Double
}

struct SystemBatteryInfo: Equatable, Sendable {
    var hasBattery: Bool = false
    var percent: Int = 0
    var isCharging: Bool = false
    var isOnAC: Bool = true
    var cycleCount: Int?
    var healthPercent: Int?
    var maxCapacityMAh: Int?
    var designCapacityMAh: Int?
    var temperatureC: Double?
    var powerSourceName: String = ""

    static func read() -> SystemBatteryInfo {
        var info = SystemBatteryInfo()

        if let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
           let sources = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                guard let desc = IOPSGetPowerSourceDescription(snapshot, source)?.takeUnretainedValue() as? [String: Any] else {
                    continue
                }
                if let type = desc[kIOPSTypeKey] as? String, type == kIOPSInternalBatteryType {
                    info.hasBattery = true
                    let current = desc[kIOPSCurrentCapacityKey] as? Int ?? 0
                    let maxCap = desc[kIOPSMaxCapacityKey] as? Int ?? 100
                    info.percent = maxCap > 0 ? min(100, max(0, Int((Double(current) * 100.0 / Double(maxCap)).rounded()))) : 0
                    info.isCharging = desc[kIOPSIsChargingKey] as? Bool ?? false
                    let state = desc[kIOPSPowerSourceStateKey] as? String ?? ""
                    info.isOnAC = state == kIOPSACPowerValue
                    info.powerSourceName = info.isOnAC ? L("电源适配器") : L("电池")
                    break
                }
            }
        }
        if !info.hasBattery {
            info.isOnAC = true
            info.powerSourceName = L("电源适配器")
            return info
        }

        // Read cycle count, design capacity, max capacity, and battery temp from AppleSmartBattery.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            var propsRef: Unmanaged<CFMutableDictionary>?
            if IORegistryEntryCreateCFProperties(service, &propsRef, kCFAllocatorDefault, 0) == KERN_SUCCESS,
               let dict = propsRef?.takeRetainedValue() as? [String: Any] {
                if let cycles = dict["CycleCount"] as? Int {
                    info.cycleCount = cycles
                }
                let rawMax = (dict["AppleRawMaxCapacity"] as? Int) ?? (dict["MaxCapacity"] as? Int)
                let design = dict["DesignCapacity"] as? Int
                info.maxCapacityMAh = rawMax
                info.designCapacityMAh = design
                if let rawMax, let design, design > 0, rawMax > 100 {
                    info.healthPercent = min(100, max(1, Int((Double(rawMax) * 100.0 / Double(design)).rounded())))
                }
                if let tempRaw = dict["Temperature"] as? Double, tempRaw > 1000 {
                    // AppleSmartBattery stores temperature in centi-Kelvin.
                    let celsius = tempRaw / 100.0 - 273.15
                    if celsius > 0 && celsius < 100 {
                        info.temperatureC = celsius
                    }
                }
            }
        }
        return info
    }
}

/// Controls macOS menu bar auto-hide and clamshell lid-close sleep prevention.
enum SystemDisplayControls {
    static func isMenuBarAutoHidden() -> Bool {
        if let dict = CFPreferencesCopyAppValue("_HIHideMenuBar" as CFString, kCFPreferencesAnyApplication) {
            if let num = dict as? NSNumber {
                return num.boolValue
            }
        }
        return false
    }

    static func toggleMenuBarAutoHide() -> Bool {
        toggleMenuBarAutoHideResult().0
    }

    static func runAppleScriptViaProcess(_ source: String) -> (exitCode: Int32, stderr: String) {
        let proc = Process()
        let errPipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        proc.arguments = ["-e", source]
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = errPipe
        do {
            try proc.run()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            let errText = String(decoding: errData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (proc.terminationStatus, errText)
        } catch {
            return (-1, error.localizedDescription)
        }
    }

    static func toggleMenuBarAutoHideResult() -> (Bool, String?) {
        let script = """
        tell application "System Events"
            tell dock preferences
                set autohide menu bar to not autohide menu bar
            end tell
        end tell
        """
        let result = runAppleScriptViaProcess(script)
        if result.exitCode != 0 {
            if result.stderr.contains("-128") { return (false, nil) }
            if result.stderr.contains("-1743") {
                return (false, L("需要允许控制「System Events」的自动化权限"))
            }
            return (false, L("无法切换菜单栏自动隐藏"))
        }
        return (true, nil)
    }

    /// Translates an AppleScript error dictionary into a concise user-facing notice,
    /// returning `nil` when there is no error or when the user explicitly canceled (`-128`).
    static func appleScriptFailureMessage(_ errorInfo: NSDictionary?, fallback: String) -> String? {
        guard let errorInfo else { return nil }
        let code = (errorInfo[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? 0
        if code == -128 { return nil }
        if code == -1743 {
            return L("需要允许控制「System Events」的自动化权限")
        }
        return fallback
    }

    static func isLidSleepDisabled() -> Bool {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["-g"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        let data: Data
        do {
            try proc.run()
            data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
        } catch {
            return false
        }
        guard let output = String(data: data, encoding: .utf8) else { return false }
        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("SleepDisabled") {
                return trimmed.hasSuffix("1")
            }
        }
        return false
    }

    static func setLidSleepDisabled(_ disable: Bool) -> (Bool, String?) {
        let value = disable ? "1" : "0"
        let cmd = "/usr/bin/pmset -a disablesleep \(value)"
        let script = "do shell script \"\(cmd)\" with administrator privileges"
        let result = runAppleScriptViaProcess(script)
        if result.exitCode != 0 {
            if result.stderr.contains("-128") || result.stderr.localizedCaseInsensitiveContains("User canceled") {
                return (false, L("已取消管理员授权"))
            }
            return (false, result.stderr.isEmpty ? L("无法修改合盖休眠设置") : result.stderr)
        }
        return (true, nil)
    }
}

enum SystemCleanupCategory: String, CaseIterable, Identifiable, Sendable {
    case caches
    case logs
    case temp

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .caches: return "用户缓存"
        case .logs: return "应用日志"
        case .temp: return "临时文件"
        }
    }

    var detailKey: String {
        switch self {
        case .caches: return "非系统核心的 ~/Library/Caches 过期缓存文件"
        case .logs: return "超过 24 小时的 ~/Library/Logs 日志文件"
        case .temp: return "超过 1 小时的进程临时目录文件"
        }
    }

    var symbol: String {
        switch self {
        case .caches: return "externaldrive.fill.badge.minus"
        case .logs: return "doc.text"
        case .temp: return "clock.arrow.circlepath"
        }
    }
}

struct DiskFolderEntry: Identifiable, Equatable, Sendable {
    let url: URL
    let name: String
    let sizeBytes: UInt64
    var id: String { url.path }
}

enum DiskAnalyzer {
    static func scanHomeFolders() -> [DiskFolderEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let targets: [(String, String)] = [
            ("Downloads", L("下载")),
            ("Desktop", L("桌面")),
            ("Documents", L("文稿")),
            ("Library/Caches", L("用户缓存")),
            ("Library/Application Support", L("应用支持数据")),
            ("Library/Logs", L("应用日志")),
            ("Movies", L("影片")),
            ("Pictures", L("图片")),
            ("Music", L("音乐"))
        ]

        var results: [DiskFolderEntry] = []
        for (relative, label) in targets {
            let url = home.appendingPathComponent(relative, isDirectory: true)
            guard fm.fileExists(atPath: url.path) else { continue }
            let size = directorySize(url: url, fileLimit: 40_000)
            if size > 0 {
                results.append(DiskFolderEntry(url: url, name: label, sizeBytes: size))
            }
        }
        MemoryReclaimer.relieveAllMallocZones()
        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private static func directorySize(url: URL, fileLimit: Int) -> UInt64 {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        let keySet = Set(keys)
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: UInt64 = 0
        var seen = 0
        while let fileURL = autoreleasepool(invoking: { enumerator.nextObject() as? URL }) {
            seen += 1
            if seen > fileLimit { break }
            autoreleasepool {
                guard let values = try? fileURL.resourceValues(forKeys: keySet),
                      values.isRegularFile == true else { return }
                let bytes = values.totalFileAllocatedSize ?? values.fileSize ?? 0
                if bytes > 0 { total &+= UInt64(bytes) }
            }
        }
        return total
    }
}

struct InstalledAppEntry: Identifiable, Equatable, Sendable {
    let url: URL
    let name: String
    let bundleID: String
    let version: String
    let appSizeBytes: UInt64
    let relatedURLs: [URL]
    let relatedSizeBytes: UInt64
    var id: String { url.path }
    var totalSizeBytes: UInt64 { appSizeBytes &+ relatedSizeBytes }
}

enum AppUninstaller {
    static func scanInstalledApps() -> [InstalledAppEntry] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let roots: [URL] = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            home.appendingPathComponent("Applications", isDirectory: true)
        ]
        let supportRoot = home.appendingPathComponent("Library/Application Support", isDirectory: true)
        let cachesRoot = home.appendingPathComponent("Library/Caches", isDirectory: true)
        let logsRoot = home.appendingPathComponent("Library/Logs", isDirectory: true)
        let prefsRoot = home.appendingPathComponent("Library/Preferences", isDirectory: true)

        var seenPaths = Set<String>()
        var results: [InstalledAppEntry] = []

        for root in roots {
            guard let entries = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for url in entries where url.pathExtension.lowercased() == "app" {
                let path = url.standardizedFileURL.path
                guard seenPaths.insert(path).inserted else { continue }
                let infoPlist = url.appendingPathComponent("Contents/Info.plist")
                let info = NSDictionary(contentsOf: infoPlist) as? [String: Any]
                let bundleID = (info?["CFBundleIdentifier"] as? String) ?? ""
                // Skip Apple system apps and NookBox itself.
                if bundleID.hasPrefix("com.apple.") || bundleID == "dev.nookbox.screenshot" { continue }
                let name = (info?["CFBundleDisplayName"] as? String)
                    ?? (info?["CFBundleName"] as? String)
                    ?? url.deletingPathExtension().lastPathComponent
                let version = (info?["CFBundleShortVersionString"] as? String) ?? "—"

                var related: [URL] = []
                let candidateNames = Set([bundleID, name].filter {
                    !$0.isEmpty && !$0.contains("/") && !$0.contains("..") && $0 != "."
                })
                for candidate in candidateNames {
                    for dir in [supportRoot, cachesRoot, logsRoot] {
                        let parentPath = dir.standardizedFileURL.path
                        let target = dir.appendingPathComponent(candidate).standardizedFileURL
                        guard target.deletingLastPathComponent().path == parentPath else { continue }
                        if fm.fileExists(atPath: target.path), !related.contains(target) {
                            related.append(target)
                        }
                    }
                }
                if !bundleID.isEmpty, !bundleID.contains("/"), !bundleID.contains(".."), bundleID != "." {
                    let plist = prefsRoot.appendingPathComponent("\(bundleID).plist").standardizedFileURL
                    if plist.deletingLastPathComponent().path == prefsRoot.standardizedFileURL.path,
                       fm.fileExists(atPath: plist.path) {
                        related.append(plist)
                    }
                }

                let appSize = shallowOrBoundedSize(url: url, fileLimit: 4_000)
                let relSize = related.reduce(UInt64(0)) { $0 &+ shallowOrBoundedSize(url: $1, fileLimit: 1_500) }
                results.append(InstalledAppEntry(
                    url: url,
                    name: name,
                    bundleID: bundleID,
                    version: version,
                    appSizeBytes: appSize,
                    relatedURLs: related,
                    relatedSizeBytes: relSize
                ))
            }
        }
        MemoryReclaimer.relieveAllMallocZones()
        return results.sorted { $0.totalSizeBytes > $1.totalSizeBytes }
    }

    static func moveToTrash(_ app: InstalledAppEntry, includeRelated: Bool) -> (removedCount: Int, failedCount: Int) {
        let fm = FileManager.default
        var targets = [app.url]
        if includeRelated { targets.append(contentsOf: app.relatedURLs) }
        var removed = 0, failed = 0
        for target in targets where fm.fileExists(atPath: target.path) {
            do {
                try fm.trashItem(at: target, resultingItemURL: nil)
                removed += 1
            } catch {
                failed += 1
            }
        }
        return (removed, failed)
    }

    private static func shallowOrBoundedSize(url: URL, fileLimit: Int) -> UInt64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        let keySet = Set(keys)
        if !isDir.boolValue {
            let v = try? url.resourceValues(forKeys: keySet)
            return UInt64(max(0, v?.totalFileAllocatedSize ?? v?.fileSize ?? 0))
        }
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return 0 }
        var total: UInt64 = 0
        var seen = 0
        while let fileURL = autoreleasepool(invoking: { enumerator.nextObject() as? URL }) {
            seen += 1
            if seen > fileLimit { break }
            autoreleasepool {
                guard let v = try? fileURL.resourceValues(forKeys: keySet),
                      v.isRegularFile == true else { return }
                let bytes = v.totalFileAllocatedSize ?? v.fileSize ?? 0
                if bytes > 0 { total &+= UInt64(bytes) }
            }
        }
        return total
    }
}

// MARK: - Process Monitor

enum SystemProcessSortField: String, CaseIterable, Identifiable, Sendable {
    case memory
    case cpu
    case pid
    case name

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .memory: return "内存"
        case .cpu: return "CPU"
        case .pid: return "PID"
        case .name: return "名称"
        }
    }

    var defaultAscending: Bool {
        switch self {
        case .memory, .cpu: return false
        case .pid, .name: return true
        }
    }
}

struct SystemProcessEntry: Identifiable, Equatable, Sendable {
    let pid: Int32
    let ppid: Int32
    let user: String
    let name: String
    let executablePath: String
    let bundleID: String?
    let cpuPercent: Double
    let memoryBytes: UInt64
    let rssBytes: UInt64
    let state: String
    let elapsedTime: String
    let isCurrentProcess: Bool

    var id: Int32 { pid }

    var isSystemProtected: Bool {
        pid <= 1 || isCurrentProcess
    }

    var stateDescriptionKey: String {
        guard let first = state.first else { return "未知" }
        switch first {
        case "R": return "运行中"
        case "S": return "休眠"
        case "I": return "空闲"
        case "U": return "不可中断等待"
        case "T": return "已暂停"
        case "Z": return "僵尸进程"
        default: return state
        }
    }
}

struct SystemProcessDetail: Identifiable, Equatable, Sendable {
    let entry: SystemProcessEntry
    let commandLine: String
    let parentName: String?
    let bundleURLPath: String?
    let launchDate: Date?

    var id: Int32 { entry.pid }
}

struct RunningAppSnapshot: Sendable {
    let localizedName: String?
    let bundleIdentifier: String?
    let bundlePath: String?
    let launchDate: Date?
}

enum SystemProcessMonitor {
    static func captureRunningAppSnapshots() -> [Int32: RunningAppSnapshot] {
        var map: [Int32: RunningAppSnapshot] = [:]
        for app in NSWorkspace.shared.runningApplications {
            let pid = app.processIdentifier
            guard pid > 0 else { continue }
            map[pid] = RunningAppSnapshot(
                localizedName: app.localizedName,
                bundleIdentifier: app.bundleIdentifier,
                bundlePath: app.bundleURL?.path,
                launchDate: app.launchDate
            )
        }
        return map
    }

    static func snapshotProcesses(runningApps: [Int32: RunningAppSnapshot]) -> [SystemProcessEntry] {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-axo", "pid=,ppid=,user=,%cpu=,rss=,state=,etime=,comm="]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return []
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return [] }
        return parsePSOutput(
            output,
            runningApps: runningApps,
            currentPID: ProcessInfo.processInfo.processIdentifier,
            usePhysicalFootprint: true
        )
    }

    static func parsePSOutput(
        _ output: String,
        runningApps: [Int32: RunningAppSnapshot] = [:],
        currentPID: Int32 = ProcessInfo.processInfo.processIdentifier,
        usePhysicalFootprint: Bool = false
    ) -> [SystemProcessEntry] {
        var results: [SystemProcessEntry] = []
        results.reserveCapacity(256)

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            guard !trimmed.isEmpty else { continue }
            // Split first 7 whitespace-delimited tokens; remainder is `comm` (may contain spaces).
            var tokens: [Substring] = []
            tokens.reserveCapacity(7)
            var idx = trimmed.startIndex
            while tokens.count < 7 && idx < trimmed.endIndex {
                while idx < trimmed.endIndex && trimmed[idx].isWhitespace {
                    idx = trimmed.index(after: idx)
                }
                let start = idx
                while idx < trimmed.endIndex && !trimmed[idx].isWhitespace {
                    idx = trimmed.index(after: idx)
                }
                if start < idx {
                    tokens.append(trimmed[start..<idx])
                }
            }
            guard tokens.count == 7 else { continue }
            while idx < trimmed.endIndex && trimmed[idx].isWhitespace {
                idx = trimmed.index(after: idx)
            }
            let comm = String(trimmed[idx...]).trimmingCharacters(in: .whitespaces)
            guard !comm.isEmpty,
                  let pid = Int32(tokens[0]), pid > 0,
                  let ppid = Int32(tokens[1]) else { continue }

            let user = String(tokens[2])
            let cpu = Double(tokens[3]) ?? 0
            let rssKiB = UInt64(tokens[4]) ?? 0
            let rssBytes = rssKiB &* 1024
            let state = String(tokens[5])
            let etime = String(tokens[6])

            let appMeta = runningApps[pid]
            let fallbackName = URL(fileURLWithPath: comm).lastPathComponent
            let displayName: String
            if let localized = appMeta?.localizedName, !localized.isEmpty {
                displayName = localized
            } else {
                displayName = fallbackName.isEmpty ? comm : fallbackName
            }

            var memBytes = rssBytes
            if usePhysicalFootprint, let footprint = physicalFootprintBytes(pid: pid), footprint > 0 {
                memBytes = footprint
            }

            results.append(SystemProcessEntry(
                pid: pid,
                ppid: ppid,
                user: user,
                name: displayName,
                executablePath: comm,
                bundleID: appMeta?.bundleIdentifier,
                cpuPercent: max(0, cpu),
                memoryBytes: memBytes,
                rssBytes: rssBytes,
                state: state,
                elapsedTime: etime,
                isCurrentProcess: pid == currentPID
            ))
        }
        return results
    }

    static func physicalFootprintBytes(pid: Int32) -> UInt64? {
        var rusage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &rusage) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { rebound in
                proc_pid_rusage(pid, RUSAGE_INFO_V4, rebound)
            }
        }
        guard result == 0 else { return nil }
        return rusage.ri_phys_footprint
    }

    static func filter(_ processes: [SystemProcessEntry], query: String) -> [SystemProcessEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return processes }
        return processes.filter { item in
            item.name.lowercased().contains(q)
                || String(item.pid).contains(q)
                || item.user.lowercased().contains(q)
                || item.executablePath.lowercased().contains(q)
                || (item.bundleID?.lowercased().contains(q) ?? false)
        }
    }

    static func sort(
        _ processes: [SystemProcessEntry],
        by field: SystemProcessSortField,
        ascending: Bool
    ) -> [SystemProcessEntry] {
        processes.sorted { lhs, rhs in
            let ordered: Bool
            switch field {
            case .memory:
                if lhs.memoryBytes != rhs.memoryBytes {
                    ordered = ascending ? (lhs.memoryBytes < rhs.memoryBytes) : (lhs.memoryBytes > rhs.memoryBytes)
                } else {
                    ordered = lhs.pid < rhs.pid
                }
            case .cpu:
                if abs(lhs.cpuPercent - rhs.cpuPercent) > 0.001 {
                    ordered = ascending ? (lhs.cpuPercent < rhs.cpuPercent) : (lhs.cpuPercent > rhs.cpuPercent)
                } else {
                    ordered = lhs.memoryBytes > rhs.memoryBytes
                }
            case .pid:
                ordered = ascending ? (lhs.pid < rhs.pid) : (lhs.pid > rhs.pid)
            case .name:
                let cmp = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
                if cmp != .orderedSame {
                    ordered = ascending ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
                } else {
                    ordered = lhs.pid < rhs.pid
                }
            }
            return ordered
        }
    }

    static func loadDetail(
        for entry: SystemProcessEntry,
        allProcesses: [SystemProcessEntry],
        runningApps: [Int32: RunningAppSnapshot]
    ) -> SystemProcessDetail {
        let cmdLine = readCommandLine(pid: entry.pid) ?? entry.executablePath
        let parentName = allProcesses.first(where: { $0.pid == entry.ppid })?.name
        let appMeta = runningApps[entry.pid]
        return SystemProcessDetail(
            entry: entry,
            commandLine: cmdLine,
            parentName: parentName,
            bundleURLPath: appMeta?.bundlePath,
            launchDate: appMeta?.launchDate
        )
    }

    private static func readCommandLine(pid: Int32) -> String? {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/bin/ps")
        proc.arguments = ["-p", String(pid), "-o", "args="]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (text?.isEmpty == false) ? text : nil
    }

    /// Terminates (`SIGTERM` / `NSRunningApplication.terminate`) or force-kills (`SIGKILL`) a process.
    @MainActor
    static func terminate(entry: SystemProcessEntry, force: Bool) -> (ok: Bool, message: String) {
        guard !entry.isSystemProtected else {
            return (false, L("系统核心进程或 Trove 自身受保护，无法直接结束。"))
        }
        if let app = NSRunningApplication(processIdentifier: entry.pid) {
            let triggered = force ? app.forceTerminate() : app.terminate()
            if triggered {
                return (
                    true,
                    String(
                        format: force ? L("已强制结束进程「%@」(PID %d)") : L("已发送终止信号至「%@」(PID %d)"),
                        entry.name,
                        entry.pid
                    )
                )
            }
        }
        let signal: Int32 = force ? SIGKILL : SIGTERM
        if Darwin.kill(entry.pid, signal) == 0 {
            return (
                true,
                String(
                    format: force ? L("已强制结束进程「%@」(PID %d)") : L("已发送终止信号至「%@」(PID %d)"),
                    entry.name,
                    entry.pid
                )
            )
        }
        let errCode = errno
        if errCode == EPERM {
            return (false, String(format: L("权限不足，无法结束「%@」(PID %d)（可能需要管理员权限）"), entry.name, entry.pid))
        }
        if errCode == ESRCH {
            return (true, String(format: L("进程「%@」(PID %d) 已退出"), entry.name, entry.pid))
        }
        let reason = String(cString: strerror(errCode))
        return (false, String(format: L("结束进程失败：%@"), reason))
    }
}

// MARK: - Quick System Controls (Wi-Fi / Bluetooth / Audio / Input Source)

enum SystemSettingsDeepLinks {
    static let battery = "x-apple.systempreferences:com.apple.Battery-Settings.extension"
    static let wifi = "x-apple.systempreferences:com.apple.wifi-settings-extension"
    static let bluetooth = "x-apple.systempreferences:com.apple.BluetoothSettings"
    static let sound = "x-apple.systempreferences:com.apple.Sound-Settings.extension"
    static let keyboard = "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"

    @MainActor
    static func open(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}

struct SystemWiFiSnapshot: Equatable, Sendable {
    var isAvailable: Bool = false
    var isPoweredOn: Bool = false
    var isConnected: Bool = false
    var interfaceName: String?
    var ssid: String?
    var rssi: Int = 0
}

enum SystemWiFiControls {
    static func read() -> SystemWiFiSnapshot {
        guard let iface = CWWiFiClient.shared().interface() else {
            return SystemWiFiSnapshot()
        }
        let power = iface.powerOn()
        let ssid = iface.ssid()?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rssi = iface.rssiValue()
        let connected = power && (iface.wlanChannel() != nil || rssi != 0 || (ssid?.isEmpty == false))
        return SystemWiFiSnapshot(
            isAvailable: true,
            isPoweredOn: power,
            isConnected: connected,
            interfaceName: iface.interfaceName,
            ssid: (ssid?.isEmpty == false) ? ssid : nil,
            rssi: connected ? rssi : 0
        )
    }

    static func setPower(_ enabled: Bool) -> Bool {
        guard let iface = CWWiFiClient.shared().interface() else { return false }
        do {
            try iface.setPower(enabled)
            return true
        } catch {
            guard let bsd = iface.interfaceName else { return false }
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
            proc.arguments = ["-setairportpower", bsd, enabled ? "on" : "off"]
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do {
                try proc.run()
                proc.waitUntilExit()
                return proc.terminationStatus == 0
            } catch {
                return false
            }
        }
    }
}

struct SystemBluetoothDevice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let isConnected: Bool
}

struct SystemBluetoothSnapshot: Equatable, Sendable {
    var isAvailable: Bool = false
    var isPoweredOn: Bool = false
    var pairedDevices: [SystemBluetoothDevice] = []

    var connectedDevices: [SystemBluetoothDevice] {
        pairedDevices.filter(\.isConnected)
    }
}

enum SystemBluetoothControls {
    private typealias GetPowerFn = @convention(c) () -> Int32
    private typealias SetPowerFn = @convention(c) (Int32) -> Void

    private static let symbols: (get: GetPowerFn?, set: SetPowerFn?) = {
        guard let handle = dlopen("/System/Library/Frameworks/IOBluetooth.framework/IOBluetooth", RTLD_LAZY) else {
            return (nil, nil)
        }
        let getPtr = dlsym(handle, "IOBluetoothPreferenceGetControllerPowerState")
        let setPtr = dlsym(handle, "IOBluetoothPreferenceSetControllerPowerState")
        let getFn = getPtr.map { unsafeBitCast($0, to: GetPowerFn.self) }
        let setFn = setPtr.map { unsafeBitCast($0, to: SetPowerFn.self) }
        return (getFn, setFn)
    }()

    static func read() -> SystemBluetoothSnapshot {
        let controller = IOBluetoothHostController.default()
        let powered: Bool
        if let getFn = symbols.get {
            powered = getFn() != 0
        } else if let controller {
            powered = controller.powerState == kBluetoothHCIPowerStateON
        } else {
            return SystemBluetoothSnapshot()
        }

        let available = controller != nil || symbols.get != nil
        let rawDevices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        var seen = Set<String>()
        var devices: [SystemBluetoothDevice] = []
        for dev in rawDevices {
            guard let address = dev.addressString, !address.isEmpty,
                  seen.insert(address).inserted else { continue }
            let name = (dev.name?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? address
            devices.append(SystemBluetoothDevice(
                id: address,
                name: name,
                isConnected: powered && dev.isConnected()
            ))
        }
        devices.sort { lhs, rhs in
            if lhs.isConnected != rhs.isConnected { return lhs.isConnected }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
        return SystemBluetoothSnapshot(
            isAvailable: available,
            isPoweredOn: powered,
            pairedDevices: Array(devices.prefix(12))
        )
    }

    static func setPower(_ enabled: Bool) -> Bool {
        guard let setFn = symbols.set else { return false }
        setFn(enabled ? 1 : 0)
        return true
    }

    static func toggleDeviceConnection(address: String) -> Bool {
        let rawDevices = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice]) ?? []
        guard let device = rawDevices.first(where: { $0.addressString == address }) else {
            return false
        }
        if device.isConnected() {
            return device.closeConnection() == kIOReturnSuccess
        } else {
            return device.openConnection() == kIOReturnSuccess
        }
    }
}

struct SystemAudioOutputDevice: Identifiable, Equatable, Sendable {
    let id: AudioObjectID
    let name: String
    let isDefault: Bool
}

struct SystemAudioSnapshot: Equatable, Sendable {
    var volume: Double = 0
    var isMuted: Bool = false
    var canControlVolume: Bool = false
    var defaultDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
    var defaultDeviceName: String = ""
    var outputDevices: [SystemAudioOutputDevice] = []

    var effectivePercent: Int {
        if isMuted { return 0 }
        return Int((min(max(volume, 0), 1) * 100).rounded())
    }
}

enum SystemAudioControls {
    static func read() -> SystemAudioSnapshot {
        let defaultID = defaultOutputDeviceID()
        let devices = listOutputDevices(defaultID: defaultID)
        let defaultName = devices.first(where: { $0.id == defaultID })?.name ?? ""
        guard defaultID != AudioObjectID(kAudioObjectUnknown) else {
            return SystemAudioSnapshot(outputDevices: devices)
        }
        let vol = readVolume(for: defaultID)
        let muted = readMuted(for: defaultID)
        return SystemAudioSnapshot(
            volume: vol ?? 0,
            isMuted: muted,
            canControlVolume: vol != nil,
            defaultDeviceID: defaultID,
            defaultDeviceName: defaultName,
            outputDevices: devices
        )
    }

    static func setVolume(_ newVolume: Double) -> Bool {
        let deviceID = defaultOutputDeviceID()
        guard deviceID != AudioObjectID(kAudioObjectUnknown) else { return false }
        var clamped = Float32(min(max(newVolume, 0), 1))
        let size = UInt32(MemoryLayout<Float32>.size)

        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &virtualAddr),
           AudioObjectSetPropertyData(deviceID, &virtualAddr, 0, nil, size, &clamped) == noErr {
            if clamped > 0.001 {
                _ = setMuted(false, deviceID: deviceID)
            }
            return true
        }

        var wrote = false
        for element: UInt32 in [0, 1, 2] {
            var scalarAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            if AudioObjectHasProperty(deviceID, &scalarAddr),
               AudioObjectSetPropertyData(deviceID, &scalarAddr, 0, nil, size, &clamped) == noErr {
                wrote = true
            }
        }
        if wrote && clamped > 0.001 {
            _ = setMuted(false, deviceID: deviceID)
        }
        return wrote
    }

    static func setMuted(_ muted: Bool, deviceID explicitID: AudioObjectID? = nil) -> Bool {
        let deviceID = explicitID ?? defaultOutputDeviceID()
        guard deviceID != AudioObjectID(kAudioObjectUnknown) else { return false }
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &muteAddr) else { return false }
        return AudioObjectSetPropertyData(deviceID, &muteAddr, 0, nil, size, &value) == noErr
    }

    static func setDefaultOutputDevice(_ deviceID: AudioObjectID) -> Bool {
        var mutableID = deviceID
        let size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        return AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, size, &mutableID) == noErr
    }

    private static func defaultOutputDeviceID() -> AudioObjectID {
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : AudioObjectID(kAudioObjectUnknown)
    }

    private static func readVolume(for deviceID: AudioObjectID) -> Double? {
        var vol: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        var virtualAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &virtualAddr),
           AudioObjectGetPropertyData(deviceID, &virtualAddr, 0, nil, &size, &vol) == noErr {
            return Double(min(max(vol, 0), 1))
        }
        for element: UInt32 in [0, 1] {
            var scalarAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            if AudioObjectHasProperty(deviceID, &scalarAddr),
               AudioObjectGetPropertyData(deviceID, &scalarAddr, 0, nil, &size, &vol) == noErr {
                return Double(min(max(vol, 0), 1))
            }
        }
        return nil
    }

    private static func readMuted(for deviceID: AudioObjectID) -> Bool {
        var mute: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &muteAddr),
              AudioObjectGetPropertyData(deviceID, &muteAddr, 0, nil, &size, &mute) == noErr else {
            return false
        }
        return mute != 0
    }

    private static func listOutputDevices(defaultID: AudioObjectID) -> [SystemAudioOutputDevice] {
        var propSize: UInt32 = 0
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &propSize) == noErr,
              propSize > 0 else {
            return []
        }
        let count = Int(propSize) / MemoryLayout<AudioObjectID>.size
        var ids = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &propSize, &ids) == noErr else {
            return []
        }
        var results: [SystemAudioOutputDevice] = []
        for id in ids {
            var streamSize: UInt32 = 0
            var streamAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyStreams,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyDataSize(id, &streamAddr, 0, nil, &streamSize) == noErr,
                  streamSize > 0 else { continue }
            var nameRef: Unmanaged<CFString>?
            var nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var nameAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceNameCFString,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            guard AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nameSize, &nameRef) == noErr,
                  let name = nameRef?.takeRetainedValue() as String?,
                  !name.isEmpty else { continue }
            results.append(SystemAudioOutputDevice(id: id, name: name, isDefault: id == defaultID))
        }
        return results
    }
}

struct SystemInputSourceItem: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let isSelected: Bool
}

struct SystemInputSourceSnapshot: Equatable, Sendable {
    var currentID: String = ""
    var currentName: String = ""
    var sources: [SystemInputSourceItem] = []
}

@MainActor
enum SystemInputSourceControls {
    static func read() -> SystemInputSourceSnapshot {
        let currentSource = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        let currentID = currentSource.flatMap { stringProperty($0, key: kTISPropertyInputSourceID) } ?? ""
        let currentName = currentSource.flatMap { stringProperty($0, key: kTISPropertyLocalizedName) } ?? ""

        let filter: [String: Any] = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as String,
            kTISPropertyInputSourceIsSelectCapable as String: true,
            kTISPropertyInputSourceIsEnabled as String: true
        ]
        var items: [SystemInputSourceItem] = []
        var seen = Set<String>()
        if let rawList = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource] {
            for src in rawList {
                guard let id = stringProperty(src, key: kTISPropertyInputSourceID),
                      !id.isEmpty,
                      seen.insert(id).inserted else { continue }
                let name = stringProperty(src, key: kTISPropertyLocalizedName) ?? id
                items.append(SystemInputSourceItem(id: id, name: name, isSelected: id == currentID))
            }
        }
        return SystemInputSourceSnapshot(
            currentID: currentID,
            currentName: currentName.isEmpty ? (items.first?.name ?? "") : currentName,
            sources: items
        )
    }

    @discardableResult
    static func select(id: String) -> Bool {
        let filter: [String: Any] = [
            kTISPropertyInputSourceID as String: id
        ]
        guard let list = TISCreateInputSourceList(filter as CFDictionary, false)?.takeRetainedValue() as? [TISInputSource],
              let target = list.first else {
            return false
        }
        return TISSelectInputSource(target) == noErr
    }

    @discardableResult
    static func cycleNext() -> Bool {
        let snapshot = read()
        guard snapshot.sources.count > 1 else { return false }
        let idx = snapshot.sources.firstIndex(where: { $0.id == snapshot.currentID }) ?? -1
        let next = snapshot.sources[(idx + 1) % snapshot.sources.count]
        return select(id: next.id)
    }

    private static func stringProperty(_ source: TISInputSource, key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }
}

struct SystemQuickControlsSnapshot: Equatable, Sendable {
    var wifi = SystemWiFiSnapshot()
    var bluetooth = SystemBluetoothSnapshot()
    var audio = SystemAudioSnapshot()
    var inputSource = SystemInputSourceSnapshot()
}

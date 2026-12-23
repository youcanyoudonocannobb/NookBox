import AppKit
import Darwin
import Foundation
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
        let script = """
        tell application "System Events"
            tell dock preferences
                set autohide menu bar to not autohide menu bar
            end tell
        end tell
        """
        var errorInfo: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&errorInfo)
        return errorInfo == nil
    }

    static func isLidSleepDisabled() -> Bool {
        let proc = Process()
        let pipe = Pipe()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        proc.arguments = ["-g"]
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        do {
            try proc.run()
            proc.waitUntilExit()
        } catch {
            return false
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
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
        var errorInfo: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&errorInfo)
        if let errorInfo {
            let code = (errorInfo[NSAppleScript.errorNumber] as? Int) ?? 0
            if code == -128 {
                return (false, L("已取消管理员授权"))
            }
            let msg = (errorInfo[NSAppleScript.errorMessage] as? String) ?? L("无法修改合盖休眠设置")
            return (false, msg)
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
        return results.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    private static func directorySize(url: URL, fileLimit: Int) -> UInt64 {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileSizeKey]
        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: UInt64 = 0
        var seen = 0
        for case let fileURL as URL in enumerator {
            seen += 1
            if seen > fileLimit { break }
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            let bytes = values.totalFileAllocatedSize ?? values.fileSize ?? 0
            if bytes > 0 { total &+= UInt64(bytes) }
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
                let candidateNames = Set([bundleID, name].filter { !$0.isEmpty })
                for candidate in candidateNames {
                    for dir in [supportRoot, cachesRoot, logsRoot] {
                        let target = dir.appendingPathComponent(candidate)
                        if fm.fileExists(atPath: target.path), !related.contains(target) {
                            related.append(target)
                        }
                    }
                }
                if !bundleID.isEmpty {
                    let plist = prefsRoot.appendingPathComponent("\(bundleID).plist")
                    if fm.fileExists(atPath: plist.path) { related.append(plist) }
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
        if !isDir.boolValue {
            let v = try? url.resourceValues(forKeys: Set(keys))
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
        for case let fileURL as URL in enumerator {
            seen += 1
            if seen > fileLimit { break }
            guard let v = try? fileURL.resourceValues(forKeys: Set(keys)),
                  v.isRegularFile == true else { continue }
            let bytes = v.totalFileAllocatedSize ?? v.fileSize ?? 0
            if bytes > 0 { total &+= UInt64(bytes) }
        }
        return total
    }
}

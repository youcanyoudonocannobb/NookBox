import AppKit
import Combine
import CoreAudio
import Darwin
import Foundation
import IOKit
import IOKit.pwr_mgt
import Metal

struct SystemFanReading: Identifiable, Equatable, Sendable {
    let id: Int
    let name: String
    let rpm: Double
    let minRPM: Double?
    let maxRPM: Double?
}

enum SystemThermalStatus: Equatable, Sendable {
    case normal
    case warm
    case hot

    var titleKey: String {
        switch self {
        case .normal: return "温控正常"
        case .warm: return "温控偏高"
        case .hot: return "温度较高"
        }
    }

    var badgeNSColor: NSColor {
        switch self {
        case .normal:
            let choice = AppAccentColor.stored
            return NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? choice.darkNSColor
                    : choice.lightNSColor
            }
        case .warm:
            return NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.98, green: 0.75, blue: 0.14, alpha: 1) // #FBBF24
                    : NSColor(srgbRed: 0.60, green: 0.30, blue: 0.00, alpha: 1) // #9A4D00
            }
        case .hot:
            return NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                    ? NSColor(srgbRed: 1.00, green: 0.42, blue: 0.42, alpha: 1) // #FF6B6B
                    : NSColor(srgbRed: 0.71, green: 0.14, blue: 0.09, alpha: 1) // #B42318
            }
        }
    }
}

enum KeepAwakeDuration: String, CaseIterable, Identifiable, Sendable {
    case minutes30
    case hour1
    case hours2
    case indefinite

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .minutes30: return "30 分钟"
        case .hour1: return "1 小时"
        case .hours2: return "2 小时"
        case .indefinite: return "一直保持"
        }
    }

    var seconds: TimeInterval? {
        switch self {
        case .minutes30: return 30 * 60
        case .hour1: return 60 * 60
        case .hours2: return 2 * 60 * 60
        case .indefinite: return nil
        }
    }
}

struct SystemStatusBanner: Equatable, Sendable {
    enum Tone: Equatable, Sendable {
        case success
        case info
        case warning
    }

    let message: String
    let tone: Tone
}

enum MenuBarStatsFormat: String, CaseIterable, Identifiable, Sendable {
    case off
    case cpuAndTemp
    case cpuAndMemory
    case network
    case compactAll

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .off: return "关闭显示"
        case .cpuAndTemp: return "CPU + 温度"
        case .cpuAndMemory: return "CPU + 内存"
        case .network: return "实时网速"
        case .compactAll: return "精简全览"
        }
    }
}

struct SystemStatusSnapshot: Equatable, Sendable {
    var hostName: String = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
    var cpuCoreCount: Int = ProcessInfo.processInfo.processorCount
    var cpuUsage: Double = 0
    var memoryUsage: Double = 0
    var memoryUsedBytes: UInt64 = 0
    var memoryTotalBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    var memoryActiveBytes: UInt64 = 0
    var memoryWiredBytes: UInt64 = 0
    var memoryCompressedBytes: UInt64 = 0
    var memoryCachedBytes: UInt64 = 0
    var memoryFreeBytes: UInt64 = 0
    var swapUsedBytes: UInt64 = 0
    var swapTotalBytes: UInt64 = 0
    var loadAverage: [Double] = [0, 0, 0]
    var diskUsage: Double = 0
    var diskUsedBytes: UInt64 = 0
    var diskTotalBytes: UInt64 = 0
    var diskFreeBytes: UInt64 = 0
    var cpuTemperature: Double?
    var gpuTemperature: Double?
    var ssdTemperature: Double?
    var gpuName: String?
    var sensors: [SystemSensorReading] = []
    var battery = SystemBatteryInfo()
    var fans: [SystemFanReading] = []
    var uploadBytesPerSec: Double = 0
    var downloadBytesPerSec: Double = 0
    var localIP: String?
    var uptime: TimeInterval = ProcessInfo.processInfo.systemUptime
    var thermalStateRaw: Int = ProcessInfo.processInfo.thermalState.rawValue
    var isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled
    var sampledAt: Date = Date()

    var thermalStatus: SystemThermalStatus {
        let peakTemp = max(cpuTemperature ?? 0, gpuTemperature ?? 0)
        if thermalStateRaw >= ProcessInfo.ThermalState.serious.rawValue || peakTemp >= 85 {
            return .hot
        }
        if thermalStateRaw >= ProcessInfo.ThermalState.fair.rawValue || peakTemp >= 70 {
            return .warm
        }
        return .normal
    }

    var menuBarStatsText: String {
        menuBarText(format: .cpuAndTemp)
    }

    func menuBarText(format: MenuBarStatsFormat) -> String {
        let cpuPct = Int((cpuUsage * 100).rounded())
        let memPct = Int((memoryUsage * 100).rounded())
        switch format {
        case .off:
            return ""
        case .cpuAndTemp:
            if let temp = cpuTemperature {
                return "\(cpuPct)% \(Int(temp.rounded()))°"
            }
            return "\(cpuPct)% · \(memPct)%"
        case .cpuAndMemory:
            return "C:\(cpuPct)% M:\(memPct)%"
        case .network:
            return "↑\(Self.compactRate(uploadBytesPerSec)) ↓\(Self.compactRate(downloadBytesPerSec))"
        case .compactAll:
            let tempPart = cpuTemperature.map { " \(Int($0.rounded()))°" } ?? ""
            return "\(cpuPct)%\(tempPart) · \(memPct)%"
        }
    }

    private static func compactRate(_ bps: Double) -> String {
        let v = max(0, bps.isFinite ? bps : 0)
        if v < 1024 { return "\(Int(v))B" }
        if v < 1024 * 1024 { return "\(Int((v / 1024).rounded()))K" }
        return String(format: "%.1fM", v / (1024 * 1024))
    }

    static func formattedPercent(_ value: Double) -> String {
        let clamped = min(max(value.isFinite ? value : 0, 0), 1)
        return "\(Int((clamped * 100).rounded()))%"
    }

    static func formattedTemperature(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        return String(format: "%.1f °C", value)
    }

    static func formattedBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        return formatter.string(fromByteCount: Int64(clamping: bytes))
    }

    static func formattedMemoryBytes(_ bytes: UInt64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB, .useTB]
        formatter.countStyle = .memory
        formatter.includesUnit = true
        return formatter.string(fromByteCount: Int64(clamping: bytes))
    }

    static func formattedByteRate(_ bytesPerSec: Double) -> String {
        let value = max(0, bytesPerSec.isFinite ? bytesPerSec : 0)
        if value < 1024 {
            return String(format: "%.0f B/s", value)
        } else if value < 1024 * 1024 {
            return String(format: "%.1f KB/s", value / 1024)
        } else if value < 1024 * 1024 * 1024 {
            return String(format: "%.1f MB/s", value / (1024 * 1024))
        } else {
            return String(format: "%.2f GB/s", value / (1024 * 1024 * 1024))
        }
    }

    static func formattedUptime(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds))
        let days = total / 86_400
        let hours = (total % 86_400) / 3_600
        let minutes = (total % 3_600) / 60
        let chinese = AppLanguage.stored.resolved == .simplifiedChinese
        if days > 0 {
            return chinese ? "\(days)天 \(hours)小时" : "\(days)d \(hours)h"
        }
        if hours > 0 {
            return chinese ? "\(hours)小时 \(minutes)分" : "\(hours)h \(minutes)m"
        }
        return chinese ? "\(max(1, minutes))分钟" : "\(max(1, minutes))m"
    }

    /// Locale-independent OS version (e.g. "27.2.1 (26B131)") so English UI
    /// never mixes in a system-language "Version/Build" label.
    static func formattedOSVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let number = version.patchVersion > 0
            ? "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
            : "\(version.majorVersion).\(version.minorVersion)"
        guard let build = osBuildNumber() else { return number }
        return "\(number) (\(build))"
    }

    private static func osBuildNumber() -> String? {
        var size = 0
        guard sysctlbyname("kern.osversion", nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.osversion", &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    static func formattedCountdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(ceil(seconds)))
        let h = total / 3_600
        let m = (total % 3_600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    static func formattedRPM(_ rpm: Double) -> String {
        let rounded = max(0, Int(rpm.rounded()))
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        return "\(formatter.string(from: NSNumber(value: rounded)) ?? "\(rounded)") RPM"
    }
}

/// Safe user-space cache & log scanner/cleaner (no sudo, never touches user docs or Trash).
struct SystemCleanupCandidate: Sendable {
    let url: URL
    let sizeBytes: UInt64
}

struct SystemCleanupReport: Equatable, Sendable {
    let itemCount: Int
    let totalBytes: UInt64
}

enum SystemCleanupScanner {
    private static let protectedCachePrefixes: [String] = [
        "com.apple.",
        "CloudKit",
        "FamilyCircle",
        "GeoServices",
        "Metadata",
        "PassKit",
        "Biome",
        "Wallpaper",
        "Safari"
    ]

    static func isProtectedCacheName(_ name: String) -> Bool {
        if name.isEmpty || name.hasPrefix(".") { return true }
        return protectedCachePrefixes.contains { name.hasPrefix($0) }
    }

    static func scanCandidates() -> [SystemCleanupCandidate] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let now = Date()
        let cacheAgeThreshold: TimeInterval = 10 * 60 // avoid files written moments ago
        let logAgeThreshold: TimeInterval = 24 * 60 * 60
        let ownTempAgeThreshold: TimeInterval = 60 * 60
        let keys: [URLResourceKey] = [.isRegularFileKey, .isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        var results: [SystemCleanupCandidate] = []

        // 1. User logs older than 24h
        let logsURL = home.appendingPathComponent("Library/Logs", isDirectory: true)
        collectFiles(
            under: logsURL,
            maxAge: logAgeThreshold,
            now: now,
            keys: keys,
            skipTopLevel: { $0.hasPrefix(".") || $0 == "DiagnosticReports" },
            into: &results
        )

        // 2. Non-Apple user caches (files not modified in the last 10 min)
        let cachesURL = home.appendingPathComponent("Library/Caches", isDirectory: true)
        if let topEntries = try? fm.contentsOfDirectory(at: cachesURL, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for entry in topEntries {
                let name = entry.lastPathComponent
                if isProtectedCacheName(name) { continue }
                collectFiles(
                    under: entry,
                    maxAge: cacheAgeThreshold,
                    now: now,
                    keys: keys,
                    skipTopLevel: { _ in false },
                    into: &results
                )
            }
        }

        // 3. Process temp directory stale files
        let tempURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        collectFiles(
            under: tempURL,
            maxAge: ownTempAgeThreshold,
            now: now,
            keys: keys,
            skipTopLevel: { $0.hasPrefix(".") },
            into: &results
        )

        return results
    }

    static func scanSummary() -> SystemCleanupReport {
        let candidates = scanCandidates()
        let total = candidates.reduce(UInt64(0)) { $0 &+ $1.sizeBytes }
        return SystemCleanupReport(itemCount: candidates.count, totalBytes: total)
    }

    static func cleanSafeItems() -> SystemCleanupReport {
        let fm = FileManager.default
        let candidates = scanCandidates()
        var removedCount = 0
        var freedBytes: UInt64 = 0
        for item in candidates {
            do {
                try fm.removeItem(at: item.url)
                removedCount += 1
                freedBytes &+= item.sizeBytes
            } catch {
                continue
            }
        }
        return SystemCleanupReport(itemCount: removedCount, totalBytes: freedBytes)
    }

    private static func collectFiles(
        under root: URL,
        maxAge: TimeInterval,
        now: Date,
        keys: [URLResourceKey],
        skipTopLevel: (String) -> Bool,
        into results: inout [SystemCleanupCandidate]
    ) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return }

        let rootComponents = root.standardizedFileURL.pathComponents.count
        for case let fileURL as URL in enumerator {
            let comps = fileURL.standardizedFileURL.pathComponents
            if comps.count == rootComponents + 1 && skipTopLevel(fileURL.lastPathComponent) {
                enumerator.skipDescendants()
                continue
            }
            guard let values = try? fileURL.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            if let modified = values.contentModificationDate,
               now.timeIntervalSince(modified) < maxAge {
                continue
            }
            let size = UInt64(max(0, values.fileSize ?? 0))
            guard size > 0 else { continue }
            results.append(SystemCleanupCandidate(url: fileURL, sizeBytes: size))
        }
    }
}

/// Reads real macOS hardware metrics on both Apple Silicon and Intel Macs
/// without requiring root privileges or private compile-time headers.
final class SystemHardwareSensors: @unchecked Sendable {
    private let lock = NSLock()
    private let sampleLock = NSLock()
    private var prevCPUTicks: (user: UInt64, system: UInt64, idle: UInt64, nice: UInt64)?
    private var prevNetBytes: (inBytes: UInt64, outBytes: UInt64, time: TimeInterval)?
    private var cachedHostName: String
    private var cachedGPUName: String?

    // Dynamic IOHIDEventSystemClient handles for Apple Silicon thermal sensors.
    // All Create/Copy functions follow CoreFoundation's Create Rule (+1 retained),
    // so they MUST return `Unmanaged` and be balanced with `takeRetainedValue()`.
    private typealias HIDCreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias HIDSetMatchingFn = @convention(c) (CFTypeRef, CFDictionary) -> Void
    private typealias HIDCopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias HIDCopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias HIDCopyEventFn = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias HIDGetFloatFn = @convention(c) (CFTypeRef, Int32) -> Double

    private let hidClient: CFTypeRef?
    private let hidCopyServices: HIDCopyServicesFn?
    private let hidCopyProperty: HIDCopyPropertyFn?
    private let hidCopyEvent: HIDCopyEventFn?
    private let hidGetFloat: HIDGetFloatFn?

    init() {
        cachedHostName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        cachedGPUName = MTLCreateSystemDefaultDevice()?.name

        if let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
           let pCreate = dlsym(handle, "IOHIDEventSystemClientCreate"),
           let pMatch = dlsym(handle, "IOHIDEventSystemClientSetMatching"),
           let pServices = dlsym(handle, "IOHIDEventSystemClientCopyServices"),
           let pProp = dlsym(handle, "IOHIDServiceClientCopyProperty"),
           let pEvent = dlsym(handle, "IOHIDServiceClientCopyEvent"),
           let pFloat = dlsym(handle, "IOHIDEventGetFloatValue") {
            let create = unsafeBitCast(pCreate, to: HIDCreateFn.self)
            let setMatch = unsafeBitCast(pMatch, to: HIDSetMatchingFn.self)
            let client = create(kCFAllocatorDefault)?.takeRetainedValue()
            if let client {
                let matching: [String: Any] = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5]
                setMatch(client, matching as CFDictionary)
            }
            hidClient = client
            hidCopyServices = unsafeBitCast(pServices, to: HIDCopyServicesFn.self)
            hidCopyProperty = unsafeBitCast(pProp, to: HIDCopyPropertyFn.self)
            hidCopyEvent = unsafeBitCast(pEvent, to: HIDCopyEventFn.self)
            hidGetFloat = unsafeBitCast(pFloat, to: HIDGetFloatFn.self)
        } else {
            hidClient = nil
            hidCopyServices = nil
            hidCopyProperty = nil
            hidCopyEvent = nil
            hidGetFloat = nil
        }
    }

    func sample() -> SystemStatusSnapshot {
        sampleLock.lock()
        defer { sampleLock.unlock() }
        let cpu = readCPUUsage()
        let mem = readMemory()
        let swap = readSwapUsage()
        let loadAvg = readLoadAverage()
        let disk = readDisk()
        let net = readNetworkRates()
        let smc = readSMC()
        let hidTemps = readHIDTemperatures()
        let battery = SystemBatteryInfo.read()

        let cpuTemp = hidTemps.cpu ?? smc.cpuTemp
        let gpuTemp = hidTemps.gpu ?? smc.gpuTemp
        let ssdTemp = hidTemps.ssd

        let localIP = LocalNetworkInfo.addresses(maxAge: 5).first?.address

        return SystemStatusSnapshot(
            hostName: cachedHostName,
            cpuCoreCount: ProcessInfo.processInfo.processorCount,
            cpuUsage: cpu,
            memoryUsage: mem.ratio,
            memoryUsedBytes: mem.used,
            memoryTotalBytes: mem.total,
            memoryActiveBytes: mem.active,
            memoryWiredBytes: mem.wired,
            memoryCompressedBytes: mem.compressed,
            memoryCachedBytes: mem.cached,
            memoryFreeBytes: mem.free,
            swapUsedBytes: swap.used,
            swapTotalBytes: swap.total,
            loadAverage: loadAvg,
            diskUsage: disk.ratio,
            diskUsedBytes: disk.used,
            diskTotalBytes: disk.total,
            diskFreeBytes: disk.free,
            cpuTemperature: cpuTemp,
            gpuTemperature: gpuTemp,
            ssdTemperature: ssdTemp,
            gpuName: cachedGPUName,
            sensors: hidTemps.readings,
            battery: battery,
            fans: smc.fans,
            uploadBytesPerSec: net.up,
            downloadBytesPerSec: net.down,
            localIP: localIP,
            uptime: ProcessInfo.processInfo.systemUptime,
            thermalStateRaw: ProcessInfo.processInfo.thermalState.rawValue,
            isLowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            sampledAt: Date()
        )
    }

    private func readCPUUsage() -> Double {
        var numCPUs: natural_t = 0
        var cpuInfo: processor_info_array_t?
        var numCPUInfo: mach_msg_type_number_t = 0
        let kr = host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPUs, &cpuInfo, &numCPUInfo)
        guard kr == KERN_SUCCESS, let info = cpuInfo else { return 0 }
        defer {
            let size = vm_size_t(numCPUInfo) * vm_size_t(MemoryLayout<integer_t>.stride)
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), size)
        }

        var user: UInt64 = 0, system: UInt64 = 0, idle: UInt64 = 0, nice: UInt64 = 0
        let stride = Int(CPU_STATE_MAX)
        for cpu in 0..<Int(numCPUs) {
            let base = cpu * stride
            user &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]))
            system &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]))
            idle &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]))
            nice &+= UInt64(UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)]))
        }

        lock.lock()
        let prev = prevCPUTicks
        prevCPUTicks = (user, system, idle, nice)
        lock.unlock()

        if let prev {
            let du = user &- prev.user
            let ds = system &- prev.system
            let di = idle &- prev.idle
            let dn = nice &- prev.nice
            let total = du &+ ds &+ di &+ dn
            guard total > 0 else { return 0 }
            return min(1, max(0, Double(du &+ ds &+ dn) / Double(total)))
        } else {
            let total = user &+ system &+ idle &+ nice
            guard total > 0 else { return 0 }
            return min(1, max(0, Double(user &+ system &+ nice) / Double(total)))
        }
    }

    func readMemory() -> (ratio: Double, used: UInt64, total: UInt64, active: UInt64, wired: UInt64, compressed: UInt64, cached: UInt64, free: UInt64) {
        let total = ProcessInfo.processInfo.physicalMemory
        var vmStats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &vmStats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS, total > 0 else { return (0, 0, total, 0, 0, 0, 0, total) }
        var pageSize: vm_size_t = 0
        host_page_size(mach_host_self(), &pageSize)
        let ps = UInt64(pageSize > 0 ? pageSize : 4096)
        let active = UInt64(vmStats.active_count) &* ps
        let wired = UInt64(vmStats.wire_count) &* ps
        let compressed = UInt64(vmStats.compressor_page_count) &* ps
        let cached = (UInt64(vmStats.external_page_count) &+ UInt64(vmStats.purgeable_count)) &* ps
        let free = UInt64(vmStats.free_count) &* ps
        let used = min(total, active &+ wired &+ compressed)
        return (Double(used) / Double(total), used, total, active, wired, compressed, cached, free)
    }

    private func readSwapUsage() -> (used: UInt64, total: UInt64) {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.stride
        guard sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 else { return (0, 0) }
        return (UInt64(swap.xsu_used), UInt64(swap.xsu_total))
    }

    private func readLoadAverage() -> [Double] {
        var loads = [Double](repeating: 0, count: 3)
        let count = getloadavg(&loads, 3)
        return count == 3 ? loads : [0, 0, 0]
    }

    private func readDisk() -> (ratio: Double, used: UInt64, total: UInt64, free: UInt64) {
        let url = URL(fileURLWithPath: "/", isDirectory: true)
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        guard let values = try? url.resourceValues(forKeys: keys),
              let totalInt = values.volumeTotalCapacity, totalInt > 0 else {
            return (0, 0, 0, 0)
        }
        let total = UInt64(totalInt)
        let free: UInt64
        if let important = values.volumeAvailableCapacityForImportantUsage, important >= 0 {
            free = min(total, UInt64(important))
        } else if let raw = values.volumeAvailableCapacity, raw >= 0 {
            free = min(total, UInt64(raw))
        } else {
            free = 0
        }
        let used = total >= free ? total - free : 0
        return (Double(used) / Double(total), used, total, free)
    }

    private func readNetworkRates() -> (up: Double, down: Double) {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return (0, 0) }
        defer { freeifaddrs(first) }

        var inBytes: UInt64 = 0
        var outBytes: UInt64 = 0
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            let iface = current.pointee
            ptr = iface.ifa_next
            guard let addr = iface.ifa_addr, addr.pointee.sa_family == UInt8(AF_LINK),
                  let rawData = iface.ifa_data else { continue }
            let name = String(cString: iface.ifa_name)
            if name.hasPrefix("lo") || name.hasPrefix("awdl") || name.hasPrefix("llw") { continue }
            let flags = Int32(iface.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0 else { continue }
            let data = rawData.assumingMemoryBound(to: if_data.self).pointee
            inBytes &+= UInt64(data.ifi_ibytes)
            outBytes &+= UInt64(data.ifi_obytes)
        }

        let now = ProcessInfo.processInfo.systemUptime
        lock.lock()
        let prev = prevNetBytes
        prevNetBytes = (inBytes, outBytes, now)
        lock.unlock()

        guard let prev, now > prev.time else { return (0, 0) }
        let dt = now - prev.time
        guard dt >= 0.2 else { return (0, 0) }
        let down = inBytes >= prev.inBytes ? Double(inBytes - prev.inBytes) / dt : 0
        let up = outBytes >= prev.outBytes ? Double(outBytes - prev.outBytes) / dt : 0
        return (up, down)
    }

    private func readHIDTemperatures() -> (cpu: Double?, gpu: Double?, ssd: Double?, readings: [SystemSensorReading]) {
        guard let hidClient,
              let copyServices = hidCopyServices,
              let copyProp = hidCopyProperty,
              let copyEvent = hidCopyEvent,
              let getFloat = hidGetFloat,
              let services = copyServices(hidClient)?.takeRetainedValue() as? [CFTypeRef] else {
            return (nil, nil, nil, [])
        }
        var cpuTemps: [Double] = []
        var socTemps: [Double] = []
        var gpuTemps: [Double] = []
        var ssdTemps: [Double] = []
        var readings: [SystemSensorReading] = []

        for (index, service) in services.enumerated() {
            guard let name = copyProp(service, "Product" as CFString)?.takeRetainedValue() as? String,
                  let event = copyEvent(service, 15, 0, 0)?.takeRetainedValue() else { continue }
            let temp = getFloat(event, 15 << 16)
            guard temp > 5, temp < 125 else { continue }
            let lower = name.lowercased()
            let kind: SystemSensorKind
            if lower.contains("tdie") || lower.contains("cpu") {
                cpuTemps.append(temp)
                kind = .cpu
            } else if lower.contains("soc die") || lower.contains("pmgr soc") {
                socTemps.append(temp)
                kind = .soc
            } else if lower.contains("gpu") {
                gpuTemps.append(temp)
                kind = .gpu
            } else if lower.contains("nand") || lower.contains("ssd") {
                ssdTemps.append(temp)
                kind = .ssd
            } else {
                kind = .other
            }
            readings.append(SystemSensorReading(id: "\(name)-\(index)", name: name, kind: kind, celsius: temp))
        }

        let sortedReadings = readings.sorted { lhs, rhs in
            if lhs.kind != rhs.kind {
                let order: [SystemSensorKind] = [.cpu, .gpu, .soc, .ssd, .other]
                return (order.firstIndex(of: lhs.kind) ?? 9) < (order.firstIndex(of: rhs.kind) ?? 9)
            }
            return lhs.celsius > rhs.celsius
        }
        let cpu: Double? = !cpuTemps.isEmpty
            ? cpuTemps.reduce(0, +) / Double(cpuTemps.count)
            : (!socTemps.isEmpty ? socTemps.reduce(0, +) / Double(socTemps.count) : nil)
        let gpu: Double? = !gpuTemps.isEmpty ? gpuTemps.reduce(0, +) / Double(gpuTemps.count) : nil
        let ssd: Double? = !ssdTemps.isEmpty ? ssdTemps.max() : nil
        return (cpu, gpu, ssd, sortedReadings)
    }

    private func readSMC() -> (fans: [SystemFanReading], cpuTemp: Double?, gpuTemp: Double?) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return ([], nil, nil) }
        defer { IOObjectRelease(service) }
        var conn: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == kIOReturnSuccess else {
            return ([], nil, nil)
        }
        defer { IOServiceClose(conn) }

        var fans: [SystemFanReading] = []
        if let fanCount = readSMCValue(conn, key: "FNum").flatMap({ decodeSMCNumber($0) }) {
            let count = max(0, min(8, Int(fanCount.rounded())))
            for index in 0..<count {
                let rpm = readSMCValue(conn, key: "F\(index)Ac").flatMap { decodeSMCNumber($0) } ?? 0
                let minRPM = readSMCValue(conn, key: "F\(index)Mn").flatMap { decodeSMCNumber($0) }
                let maxRPM = readSMCValue(conn, key: "F\(index)Mx").flatMap { decodeSMCNumber($0) }
                let name = count == 1 ? L("主风扇") : "\(L("风扇")) \(index + 1)"
                fans.append(SystemFanReading(id: index, name: name, rpm: max(0, rpm), minRPM: minRPM, maxRPM: maxRPM))
            }
        }

        // Intel SMC key fallbacks (Apple Silicon uses HID sensors above).
        var cpuTemp: Double?
        for key in ["TC0P", "TC0D", "TC0E", "TC0F", "TCXC"] {
            if let value = readSMCValue(conn, key: key).flatMap({ decodeSMCNumber($0) }),
               value > 5, value < 125 {
                cpuTemp = value
                break
            }
        }
        var gpuTemp: Double?
        for key in ["TG0P", "TG0D", "TG0E", "TG0F"] {
            if let value = readSMCValue(conn, key: key).flatMap({ decodeSMCNumber($0) }),
               value > 5, value < 125 {
                gpuTemp = value
                break
            }
        }
        return (fans, cpuTemp, gpuTemp)
    }

    /// Uses a raw 80-byte buffer matching Apple's C `SMCKeyData_t` layout so
    /// Swift struct padding can never cause `kIOReturnBadArgument`.
    private func readSMCValue(_ conn: io_connect_t, key: String) -> (type: String, bytes: [UInt8])? {
        guard key.utf8.count == 4 else { return nil }
        var input = [UInt8](repeating: 0, count: 80)
        var output = [UInt8](repeating: 0, count: 80)

        let fourCC = key.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        func putU32(_ buf: inout [UInt8], _ off: Int, _ v: UInt32) {
            buf[off] = UInt8(v & 0xff)
            buf[off + 1] = UInt8((v >> 8) & 0xff)
            buf[off + 2] = UInt8((v >> 16) & 0xff)
            buf[off + 3] = UInt8((v >> 24) & 0xff)
        }
        func getU32(_ buf: [UInt8], _ off: Int) -> UInt32 {
            UInt32(buf[off])
                | (UInt32(buf[off + 1]) << 8)
                | (UInt32(buf[off + 2]) << 16)
                | (UInt32(buf[off + 3]) << 24)
        }

        putU32(&input, 0, fourCC)
        input[42] = 9 // kSMCGetKeyInfo
        var outSize = 80
        guard IOConnectCallStructMethod(conn, 2, &input, 80, &output, &outSize) == kIOReturnSuccess,
              output[40] == 0 else {
            return nil
        }

        let dataSize = getU32(output, 28)
        let dataType = getU32(output, 32)
        guard dataSize > 0, dataSize <= 32 else { return nil }

        putU32(&input, 28, dataSize)
        input[42] = 5 // kSMCReadKey
        outSize = 80
        guard IOConnectCallStructMethod(conn, 2, &input, 80, &output, &outSize) == kIOReturnSuccess,
              output[40] == 0 else {
            return nil
        }

        let typeBytes: [UInt8] = [
            UInt8((dataType >> 24) & 0xff),
            UInt8((dataType >> 16) & 0xff),
            UInt8((dataType >> 8) & 0xff),
            UInt8(dataType & 0xff)
        ]
        guard let typeStr = String(bytes: typeBytes, encoding: .ascii) else { return nil }
        return (typeStr, Array(output[48..<min(80, 48 + Int(dataSize))]))
    }

    private func decodeSMCNumber(_ value: (type: String, bytes: [UInt8])) -> Double? {
        switch value.type {
        case "flt " where value.bytes.count == 4:
            let f = value.bytes.withUnsafeBytes { $0.load(as: Float.self) }
            return f.isFinite ? Double(f) : nil
        case "sp78" where value.bytes.count == 2:
            let raw = Int16(bitPattern: (UInt16(value.bytes[0]) << 8) | UInt16(value.bytes[1]))
            return Double(raw) / 256.0
        case "fpe2" where value.bytes.count == 2:
            let raw = (UInt16(value.bytes[0]) << 8) | UInt16(value.bytes[1])
            return Double(raw) / 4.0
        case "ui8 " where value.bytes.count == 1:
            return Double(value.bytes[0])
        case "ui16" where value.bytes.count == 2:
            return Double((UInt16(value.bytes[0]) << 8) | UInt16(value.bytes[1]))
        default:
            return nil
        }
    }
}

@MainActor
final class SystemStatusController: ObservableObject {
    @Published private(set) var snapshot = SystemStatusSnapshot()
    @Published private(set) var reclaimableReport: SystemCleanupReport?
    @Published private(set) var isScanningCleanup = false
    @Published private(set) var isCleaning = false
    @Published private(set) var isOptimizingMemory = false
    @Published private(set) var statusBanner: SystemStatusBanner?
    @Published var selectedKeepAwakeDuration: KeepAwakeDuration = .hour1
    @Published private(set) var isKeepAwakeActive = false
    @Published private(set) var keepAwakeRemainingSeconds: TimeInterval?
    @Published private(set) var isDarkMode: Bool = false
    @Published private(set) var desktopIconsHidden: Bool = false
    @Published private(set) var isDockAutoHidden: Bool = false
    @Published private(set) var isMenuBarAutoHidden: Bool = false
    @Published private(set) var isLidSleepDisabled: Bool = false
    @Published private(set) var isUpdatingLidSleep: Bool = false
    @Published private(set) var cpuHistory: [Double] = []
    @Published private(set) var copiedLocalIP: Bool = false
    @Published var autoReleaseMemoryEnabled: Bool = false {
        didSet {
            if autoReleaseMemoryEnabled {
                startMonitoring(reason: "autoReleaseMemory")
            } else {
                stopMonitoring(reason: "autoReleaseMemory")
            }
        }
    }
    @Published var autoReleaseMemoryThreshold: Int = 85
    @Published var selectedFanMode: FanControlMode = .automatic
    @Published var appliedFanMode: FanControlMode = .automatic
    @Published var customFanRPM: Double = 2_400
    @Published private(set) var isApplyingFanMode: Bool = false
    @Published private(set) var fanControlBanner: SystemStatusBanner?
    @Published private(set) var quickControls = SystemQuickControlsSnapshot()
    @Published private(set) var isUpdatingWiFi: Bool = false
    @Published private(set) var isUpdatingBluetooth: Bool = false

    private let sensors = SystemHardwareSensors()
    private var monitorReasons = Set<String>()
    private var isSampling = false
    private var sampleTimer: Timer?
    private var keepAwakeTimer: Timer?
    private var keepAwakeEndDate: Date?
    private var sleepAssertionID: IOPMAssertionID = 0
    private var lastScanAt: Date = .distantPast
    private var lastAutoReleaseAt: Date = .distantPast
    private var lastVolumeEditAt: Date = .distantPast

    init() {
        syncAppearanceAndDesktopState()
    }

    func startMonitoring(reason: String) {
        monitorReasons.insert(reason)
        syncAppearanceAndDesktopState()
        if sampleTimer == nil {
            refreshNow()
            let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.sampleOnce()
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            sampleTimer = timer
        }
        if reason == "popover" && Date().timeIntervalSince(lastScanAt) > 60 {
            scanCleanup()
        }
    }

    func stopMonitoring(reason: String) {
        monitorReasons.remove(reason)
        if monitorReasons.isEmpty {
            sampleTimer?.invalidate()
            sampleTimer = nil
        }
    }

    func refreshNow() {
        sampleOnce(forceQuickControls: true)
        syncAppearanceAndDesktopState()
        if !isScanningCleanup && !isCleaning {
            scanCleanup()
        }
    }

    private var needsQuickControlsPolling: Bool {
        monitorReasons.contains("popover") || monitorReasons.contains(where: { $0.hasPrefix("systemTab") })
    }

    func sampleOnce(forceQuickControls: Bool = false) {
        guard !isSampling else { return }
        isSampling = true
        let sensors = self.sensors
        let pollQuickControls = forceQuickControls || needsQuickControlsPolling
        let inputSource = pollQuickControls ? SystemInputSourceControls.read() : nil
        let keepRecentVolume = Date().timeIntervalSince(lastVolumeEditAt) < 0.8
        Task.detached(priority: .utility) {
            let next = sensors.sample()
            let wifi = pollQuickControls ? SystemWiFiControls.read() : nil
            let bt = pollQuickControls ? SystemBluetoothControls.read() : nil
            let audio = pollQuickControls ? SystemAudioControls.read() : nil
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isSampling = false
                self.snapshot = next
                self.cpuHistory.append(next.cpuUsage)
                if self.cpuHistory.count > 30 {
                    self.cpuHistory.removeFirst(self.cpuHistory.count - 30)
                }
                if pollQuickControls, let wifi, let bt, let audio, let inputSource {
                    var updatedControls = SystemQuickControlsSnapshot(
                        wifi: wifi,
                        bluetooth: bt,
                        audio: audio,
                        inputSource: inputSource
                    )
                    if keepRecentVolume {
                        updatedControls.audio.volume = self.quickControls.audio.volume
                        updatedControls.audio.isMuted = self.quickControls.audio.isMuted
                    }
                    self.quickControls = updatedControls
                }
                self.checkAutoReleaseMemoryIfNeeded(next)
            }
        }
    }

    func refreshQuickControls() {
        let inputSource = SystemInputSourceControls.read()
        let keepRecentVolume = Date().timeIntervalSince(lastVolumeEditAt) < 0.8
        Task.detached(priority: .userInitiated) {
            let wifi = SystemWiFiControls.read()
            let bt = SystemBluetoothControls.read()
            let audio = SystemAudioControls.read()
            await MainActor.run { [weak self] in
                guard let self else { return }
                var updated = SystemQuickControlsSnapshot(
                    wifi: wifi,
                    bluetooth: bt,
                    audio: audio,
                    inputSource: inputSource
                )
                if keepRecentVolume {
                    updated.audio.volume = self.quickControls.audio.volume
                    updated.audio.isMuted = self.quickControls.audio.isMuted
                }
                self.quickControls = updated
            }
        }
    }

    // MARK: - Device & Connectivity Quick Controls

    func setOutputVolume(_ volume: Double) {
        let clamped = min(max(volume, 0), 1)
        lastVolumeEditAt = Date()
        quickControls.audio.volume = clamped
        if clamped > 0.001 {
            quickControls.audio.isMuted = false
        }
        _ = SystemAudioControls.setVolume(clamped)
    }

    func toggleOutputMute() {
        let target = !quickControls.audio.isMuted
        lastVolumeEditAt = Date()
        quickControls.audio.isMuted = target
        _ = SystemAudioControls.setMuted(target)
    }

    func selectAudioOutputDevice(_ deviceID: AudioObjectID) {
        if SystemAudioControls.setDefaultOutputDevice(deviceID) {
            lastVolumeEditAt = .distantPast
            refreshQuickControls()
        }
    }

    func toggleWiFi() {
        guard !isUpdatingWiFi else { return }
        let target = !quickControls.wifi.isPoweredOn
        isUpdatingWiFi = true
        Task.detached(priority: .userInitiated) {
            let ok = SystemWiFiControls.setPower(target)
            try? await Task.sleep(for: .milliseconds(450))
            let wifi = SystemWiFiControls.read()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isUpdatingWiFi = false
                self.quickControls.wifi = wifi
                if !ok {
                    self.showBanner(L("无法切换 Wi-Fi 状态，请在系统设置中调整"), tone: .warning)
                }
            }
        }
    }

    func toggleBluetooth() {
        guard !isUpdatingBluetooth else { return }
        let target = !quickControls.bluetooth.isPoweredOn
        isUpdatingBluetooth = true
        Task.detached(priority: .userInitiated) {
            let ok = SystemBluetoothControls.setPower(target)
            try? await Task.sleep(for: .milliseconds(700))
            let bt = SystemBluetoothControls.read()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isUpdatingBluetooth = false
                self.quickControls.bluetooth = bt
                if !ok || bt.isPoweredOn != target {
                    self.showBanner(L("无法直接切换蓝牙，正在打开系统蓝牙设置"), tone: .info)
                    SystemSettingsDeepLinks.open(SystemSettingsDeepLinks.bluetooth)
                }
            }
        }
    }

    func restartBluetooth() {
        guard !isUpdatingBluetooth else { return }
        isUpdatingBluetooth = true
        Task.detached(priority: .userInitiated) {
            let offOK = SystemBluetoothControls.setPower(false)
            try? await Task.sleep(for: .milliseconds(700))
            let onOK = SystemBluetoothControls.setPower(true)
            try? await Task.sleep(for: .milliseconds(900))
            let bt = SystemBluetoothControls.read()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isUpdatingBluetooth = false
                self.quickControls.bluetooth = bt
                if offOK && onOK && bt.isPoweredOn {
                    self.showBanner(L("已重启蓝牙服务"), tone: .success)
                } else {
                    self.showBanner(L("无法直接重启蓝牙，请在系统设置中操作"), tone: .warning)
                }
            }
        }
    }

    func toggleBluetoothDevice(_ address: String) {
        guard !isUpdatingBluetooth else { return }
        isUpdatingBluetooth = true
        Task.detached(priority: .userInitiated) {
            _ = SystemBluetoothControls.toggleDeviceConnection(address: address)
            try? await Task.sleep(for: .milliseconds(600))
            let bt = SystemBluetoothControls.read()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isUpdatingBluetooth = false
                self.quickControls.bluetooth = bt
            }
        }
    }

    func selectInputSource(_ id: String) {
        _ = SystemInputSourceControls.select(id: id)
        quickControls.inputSource = SystemInputSourceControls.read()
    }

    func cycleInputSource() {
        _ = SystemInputSourceControls.cycleNext()
        quickControls.inputSource = SystemInputSourceControls.read()
    }

    func openSystemSettings(_ urlString: String) {
        SystemSettingsDeepLinks.open(urlString)
    }

    private func checkAutoReleaseMemoryIfNeeded(_ snap: SystemStatusSnapshot) {
        guard autoReleaseMemoryEnabled,
              !isOptimizingMemory,
              Date().timeIntervalSince(lastAutoReleaseAt) > 60 else { return }
        let percent = Int((snap.memoryUsage * 100).rounded())
        if percent >= autoReleaseMemoryThreshold {
            lastAutoReleaseAt = Date()
            optimizeMemory(automatic: true)
        }
    }

    func scanCleanup() {
        guard !isScanningCleanup, !isCleaning else { return }
        isScanningCleanup = true
        Task.detached(priority: .utility) {
            let report = SystemCleanupScanner.scanSummary()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.reclaimableReport = report
                self.lastScanAt = Date()
                self.isScanningCleanup = false
            }
        }
    }

    func cleanNow() {
        guard !isCleaning else { return }
        isCleaning = true
        Task.detached(priority: .userInitiated) {
            let report = SystemCleanupScanner.cleanSafeItems()
            let remaining = SystemCleanupScanner.scanSummary()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isCleaning = false
                self.reclaimableReport = remaining
                self.lastScanAt = Date()
                if report.itemCount > 0 {
                    let sizeText = SystemStatusSnapshot.formattedBytes(report.totalBytes)
                    self.statusBanner = SystemStatusBanner(
                        message: String(format: L("已清理 %d 项，释放约 %@"), report.itemCount, sizeText),
                        tone: .success
                    )
                } else {
                    self.statusBanner = SystemStatusBanner(
                        message: L("系统已经很整洁，暂无可清理项目"),
                        tone: .info
                    )
                }
                self.sampleOnce()
            }
        }
    }

    func optimizeMemory(automatic: Bool = false) {
        guard !isOptimizingMemory else { return }
        isOptimizingMemory = true
        let before = sensors.readMemory().used
        let sensors = self.sensors
        Task.detached(priority: .userInitiated) {
            URLCache.shared.removeAllCachedResponses()
            _ = malloc_zone_pressure_relief(nil, 0)
            try? await Task.sleep(for: .milliseconds(350))
            let after = sensors.readMemory().used
            let nextSnapshot = sensors.sample()
            let freed = before > after ? before - after : 0
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.snapshot = nextSnapshot
                self.isOptimizingMemory = false
                if freed >= 1024 * 1024 {
                    let prefix = automatic ? L("已自动优化内存，释放约 %@") : L("内存已优化，释放约 %@")
                    self.statusBanner = SystemStatusBanner(
                        message: String(format: prefix, SystemStatusSnapshot.formattedMemoryBytes(freed)),
                        tone: .success
                    )
                } else if !automatic {
                    self.statusBanner = SystemStatusBanner(
                        message: L("内存压力已释放，当前状态良好"),
                        tone: .info
                    )
                }
            }
        }
    }

    func showBanner(_ message: String, tone: SystemStatusBanner.Tone = .info) {
        statusBanner = SystemStatusBanner(message: message, tone: tone)
    }

    func copyLocalIP() {
        guard let ip = snapshot.localIP, !ip.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(ip, forType: .string)
        copiedLocalIP = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            self?.copiedLocalIP = false
        }
    }

    func toggleDockAutoHide() {
        let script = """
        tell application "System Events"
            tell dock preferences
                set autohide to not autohide
            end tell
        end tell
        """
        Task.detached(priority: .userInitiated) {
            var errorInfo: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&errorInfo)
            let warning = SystemDisplayControls.appleScriptFailureMessage(
                errorInfo,
                fallback: L("无法切换 Dock 自动隐藏")
            )
            try? await Task.sleep(for: .milliseconds(200))
            await MainActor.run { [weak self] in
                self?.syncAppearanceAndDesktopState()
                if let warning {
                    self?.showBanner(warning, tone: .warning)
                }
            }
        }
    }

    func dismissBanner() {
        statusBanner = nil
    }

    func toggleKeepAwake() {
        if isKeepAwakeActive {
            stopKeepAwake()
        } else {
            startKeepAwake(duration: selectedKeepAwakeDuration)
        }
    }

    func startKeepAwake(duration: KeepAwakeDuration) {
        selectedKeepAwakeDuration = duration
        releaseSleepAssertion()

        var assertionID: IOPMAssertionID = 0
        let reason = "Trove Keep Awake" as CFString
        let result = IOPMAssertionCreateWithName(
            kIOPMAssertionTypeNoDisplaySleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            reason,
            &assertionID
        )
        guard result == kIOReturnSuccess else {
            statusBanner = SystemStatusBanner(message: L("无法启用保持唤醒"), tone: .warning)
            return
        }
        sleepAssertionID = assertionID
        isKeepAwakeActive = true

        keepAwakeTimer?.invalidate()
        keepAwakeTimer = nil

        if let seconds = duration.seconds {
            let end = Date().addingTimeInterval(seconds)
            keepAwakeEndDate = end
            keepAwakeRemainingSeconds = seconds
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let end = self.keepAwakeEndDate else { return }
                    let remaining = end.timeIntervalSinceNow
                    if remaining <= 0 {
                        self.stopKeepAwake()
                    } else {
                        self.keepAwakeRemainingSeconds = remaining
                    }
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            keepAwakeTimer = timer
        } else {
            keepAwakeEndDate = nil
            keepAwakeRemainingSeconds = nil
        }
    }

    func stopKeepAwake() {
        keepAwakeTimer?.invalidate()
        keepAwakeTimer = nil
        keepAwakeEndDate = nil
        keepAwakeRemainingSeconds = nil
        isKeepAwakeActive = false
        releaseSleepAssertion()
    }

    func toggleDarkMode() {
        let script = """
        tell application "System Events"
            tell appearance preferences
                set dark mode to not dark mode
            end tell
        end tell
        """
        Task.detached(priority: .userInitiated) {
            var errorInfo: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&errorInfo)
            let warning = SystemDisplayControls.appleScriptFailureMessage(
                errorInfo,
                fallback: L("无法切换深色/浅色模式")
            )
            try? await Task.sleep(for: .milliseconds(150))
            await MainActor.run { [weak self] in
                self?.syncAppearanceAndDesktopState()
                if let warning {
                    self?.showBanner(warning, tone: .warning)
                }
            }
        }
    }

    func toggleMenuBarAutoHide() {
        Task.detached(priority: .userInitiated) {
            let (ok, warning) = SystemDisplayControls.toggleMenuBarAutoHideResult()
            try? await Task.sleep(for: .milliseconds(200))
            let actual = SystemDisplayControls.isMenuBarAutoHidden()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isMenuBarAutoHidden = actual
                if !ok, let warning {
                    self.showBanner(warning, tone: .warning)
                }
            }
        }
    }

    func toggleLidSleepDisabled() {
        guard !isUpdatingLidSleep else { return }
        let target = !isLidSleepDisabled
        isUpdatingLidSleep = true
        Task.detached(priority: .userInitiated) {
            let res = SystemDisplayControls.setLidSleepDisabled(target)
            let actual = SystemDisplayControls.isLidSleepDisabled()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isUpdatingLidSleep = false
                self.isLidSleepDisabled = actual
                if res.0 {
                    self.showBanner(
                        L(actual ? "已开启合盖不休眠（注意散热与电量）" : "已恢复合盖自动休眠"),
                        tone: .success
                    )
                } else if let msg = res.1 {
                    self.showBanner(msg, tone: .warning)
                }
            }
        }
    }

    func applyFanMode() {
        guard !isApplyingFanMode else { return }
        let mode = selectedFanMode
        let customRPM = customFanRPM
        let fans = snapshot.fans
        isApplyingFanMode = true
        fanControlBanner = nil
        Task { @MainActor [weak self] in
            let result = await FanControlClient.apply(mode: mode, customRPM: customRPM, fans: fans)
            guard let self else { return }
            self.isApplyingFanMode = false
            if result.succeeded {
                self.appliedFanMode = mode
                self.fanControlBanner = SystemStatusBanner(message: result.message, tone: .success)
                self.sampleOnce()
            } else {
                self.fanControlBanner = SystemStatusBanner(message: result.message, tone: .warning)
            }
        }
    }

    func dismissFanControlBanner() {
        fanControlBanner = nil
    }

    func syncAppearanceAndDesktopState() {
        isDarkMode = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        if let showDesktop = UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "CreateDesktop") as? Bool {
            desktopIconsHidden = !showDesktop
        } else {
            desktopIconsHidden = false
        }
        isDockAutoHidden = UserDefaults(suiteName: "com.apple.dock")?.bool(forKey: "autohide") ?? false
        isMenuBarAutoHidden = SystemDisplayControls.isMenuBarAutoHidden()
        Task.detached(priority: .utility) {
            let lidSleepDisabled = SystemDisplayControls.isLidSleepDisabled()
            await MainActor.run { [weak self] in
                self?.isLidSleepDisabled = lidSleepDisabled
            }
        }
    }

    func shutdown() {
        stopKeepAwake()
        sampleTimer?.invalidate()
        sampleTimer = nil
        monitorReasons.removeAll()
    }

    private func releaseSleepAssertion() {
        if sleepAssertionID != 0 {
            IOPMAssertionRelease(sleepAssertionID)
            sleepAssertionID = 0
        }
    }
}

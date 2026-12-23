import AppKit
import Darwin
import Foundation
import IOKit

enum FanControlMode: String, CaseIterable, Identifiable, Sendable {
    case automatic
    case quiet
    case balanced
    case performance
    case custom

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .automatic: return "自动"
        case .quiet: return "静音"
        case .balanced: return "均衡"
        case .performance: return "强劲"
        case .custom: return "自定"
        }
    }

    func targetRPM(customRPM: Double, minRPM: Double, maxRPM: Double) -> Double {
        let low = minRPM > 0 ? minRPM : 1_200
        let high = maxRPM > low ? maxRPM : 6_000
        let fraction: Double
        switch self {
        case .quiet: fraction = 0.18
        case .balanced: fraction = 0.48
        case .performance: fraction = 0.82
        case .custom, .automatic:
            return min(high, max(low, customRPM))
        }
        return low + (high - low) * fraction
    }
}

struct FanControlResult: Equatable, Sendable {
    let succeeded: Bool
    let message: String
}

/// Pure AppleSMC fan read/write helper modeled after WonderBox's `WonderSMC.c`
/// and `FanController.swift`. Uses a raw 80-byte buffer matching C `SMCKeyData_t`
/// layout so Swift struct padding can never cause `kIOReturnBadArgument`.
enum FanControlHelper {
    static let cliFlag = "--nookbox-fan-control"

    /// Runs privileged SMC write commands when invoked as a root helper process
    /// via `osascript ... with administrator privileges`.
    static func runIfNeeded(arguments: [String] = CommandLine.arguments) -> Bool {
        guard let idx = arguments.firstIndex(of: cliFlag) else { return false }
        let args = Array(arguments[(idx + 1)...])
        guard let command = args.first else {
            fputs("Missing fan control command\n", stderr)
            exit(1)
        }
        let result: (Bool, String)
        switch command {
        case "set-auto":
            result = setAutomaticMode()
        case "set-rpm":
            guard args.count >= 2, let rpm = Double(args[1]), rpm.isFinite, rpm >= 0 else {
                fputs("Invalid target RPM\n", stderr)
                exit(1)
            }
            result = setTargetRPM(rpm)
        default:
            fputs("Unknown command: \(command)\n", stderr)
            exit(1)
        }
        if result.0 {
            print(result.1)
            exit(0)
        } else {
            fputs(result.1 + "\n", stderr)
            exit(1)
        }
    }

    // MARK: - Privileged AppleSMC Operations

    private static func openSMC() -> (io_object_t, io_connect_t)? {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        var conn: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &conn) == kIOReturnSuccess else {
            IOObjectRelease(service)
            return nil
        }
        return (service, conn)
    }

    private static func putU32(_ buf: inout [UInt8], _ off: Int, _ v: UInt32) {
        buf[off] = UInt8(v & 0xff)
        buf[off + 1] = UInt8((v >> 8) & 0xff)
        buf[off + 2] = UInt8((v >> 16) & 0xff)
        buf[off + 3] = UInt8((v >> 24) & 0xff)
    }

    private static func getU32(_ buf: [UInt8], _ off: Int) -> UInt32 {
        UInt32(buf[off])
            | (UInt32(buf[off + 1]) << 8)
            | (UInt32(buf[off + 2]) << 16)
            | (UInt32(buf[off + 3]) << 24)
    }

    private static func fourCC(_ key: String) -> UInt32 {
        key.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    private struct SMCKeyValue {
        var type: UInt32
        var size: Int
        var bytes: [UInt8]
    }

    private static func smcRead(_ conn: io_connect_t, key: String) -> SMCKeyValue? {
        guard key.utf8.count == 4 else { return nil }
        var input = [UInt8](repeating: 0, count: 80)
        var output = [UInt8](repeating: 0, count: 80)
        putU32(&input, 0, fourCC(key))
        input[42] = 9 // kSMCGetKeyInfo
        var outSize = 80
        guard IOConnectCallStructMethod(conn, 2, &input, 80, &output, &outSize) == kIOReturnSuccess,
              output[40] == 0 else { return nil }
        let dataSize = Int(getU32(output, 28))
        let dataType = getU32(output, 32)
        guard dataSize > 0, dataSize <= 32 else { return nil }

        putU32(&input, 28, UInt32(dataSize))
        input[42] = 5 // kSMCReadKey
        outSize = 80
        guard IOConnectCallStructMethod(conn, 2, &input, 80, &output, &outSize) == kIOReturnSuccess,
              output[40] == 0 else { return nil }
        return SMCKeyValue(type: dataType, size: dataSize, bytes: Array(output[48..<(48 + dataSize)]))
    }

    private static func smcWrite(_ conn: io_connect_t, key: String, bytes: [UInt8]) -> kern_return_t {
        guard key.utf8.count == 4 else { return kIOReturnBadArgument }
        var input = [UInt8](repeating: 0, count: 80)
        var output = [UInt8](repeating: 0, count: 80)
        putU32(&input, 0, fourCC(key))
        input[42] = 9 // kSMCGetKeyInfo
        var outSize = 80
        let infoRes = IOConnectCallStructMethod(conn, 2, &input, 80, &output, &outSize)
        guard infoRes == kIOReturnSuccess, output[40] == 0 else {
            return infoRes != kIOReturnSuccess ? infoRes : kIOReturnError
        }
        let dataSize = Int(getU32(output, 28))
        putU32(&input, 28, UInt32(dataSize))
        input[42] = 6 // kSMCWriteBytes
        let count = min(32, min(dataSize, bytes.count))
        for i in 0..<count {
            input[48 + i] = bytes[i]
        }
        output = [UInt8](repeating: 0, count: 80)
        outSize = 80
        let writeRes = IOConnectCallStructMethod(conn, 2, &input, 80, &output, &outSize)
        guard writeRes == kIOReturnSuccess, output[40] == 0 else {
            return writeRes != kIOReturnSuccess ? writeRes : kIOReturnNotPrivileged
        }
        return kIOReturnSuccess
    }

    private static func smcWriteWithRetry(_ conn: io_connect_t, key: String, bytes: [UInt8], attempts: Int, delayMicros: useconds_t) -> kern_return_t {
        var result: kern_return_t = kIOReturnError
        for attempt in 0..<attempts {
            result = smcWrite(conn, key: key, bytes: bytes)
            if result == kIOReturnSuccess { return result }
            if attempt + 1 < attempts { usleep(delayMicros) }
        }
        return result
    }

    private static func decodeNumber(_ val: SMCKeyValue) -> Double? {
        let fpe2 = fourCC("fpe2")
        let flt = fourCC("flt ")
        let ui8 = fourCC("ui8 ")
        let ui16 = fourCC("ui16")
        if val.type == fpe2, val.size >= 2 {
            let raw = (UInt16(val.bytes[0]) << 8) | UInt16(val.bytes[1])
            return Double(raw) / 4.0
        }
        if val.type == flt, val.size >= 4 {
            let f = val.bytes.withUnsafeBytes { $0.load(as: Float.self) }
            return f.isFinite ? Double(f) : nil
        }
        if val.type == ui8, val.size >= 1 {
            return Double(val.bytes[0])
        }
        if val.type == ui16, val.size >= 2 {
            return Double((UInt16(val.bytes[0]) << 8) | UInt16(val.bytes[1]))
        }
        return nil
    }

    private static func encodeNumber(_ val: SMCKeyValue, number: Double) -> [UInt8]? {
        var out = val.bytes
        let fpe2 = fourCC("fpe2")
        let flt = fourCC("flt ")
        let ui16 = fourCC("ui16")
        if val.type == fpe2, out.count >= 2 {
            let clamped = max(0, min(16_383.75, number))
            let raw = UInt16((clamped * 4.0).rounded())
            out[0] = UInt8(raw >> 8)
            out[1] = UInt8(raw & 0xff)
            return out
        }
        if val.type == flt, out.count >= 4 {
            var f = Float(number)
            withUnsafeBytes(of: &f) { raw in
                for i in 0..<4 { out[i] = raw[i] }
            }
            return out
        }
        if val.type == ui16, out.count >= 2 {
            let raw = UInt16(max(0, min(65_535, number)).rounded())
            out[0] = UInt8(raw >> 8)
            out[1] = UInt8(raw & 0xff)
            return out
        }
        return nil
    }

    private static func fanCount(_ conn: io_connect_t) -> Int {
        if let val = smcRead(conn, key: "FNum"), let n = decodeNumber(val) {
            let count = Int(n.rounded())
            if (1...8).contains(count) { return count }
        }
        var found = 0
        for i in 0..<8 {
            if smcRead(conn, key: "F\(i)Ac") != nil { found = i + 1 }
        }
        return found
    }

    private static func readFanModeKey(_ conn: io_connect_t, index: Int) -> (key: String, value: SMCKeyValue)? {
        #if arch(arm64)
        let lower = "F\(index)md"
        if let v = smcRead(conn, key: lower) { return (lower, v) }
        #endif
        let upper = "F\(index)Md"
        if let v = smcRead(conn, key: upper) { return (upper, v) }
        return nil
    }

    private static func setFanModeDirect(_ conn: io_connect_t, index: Int, manual: Bool, attempts: Int = 10) -> Bool {
        guard let found = readFanModeKey(conn, index: index), !found.value.bytes.isEmpty else {
            return false
        }
        var bytes = found.value.bytes
        bytes[0] = manual ? 1 : 0
        return smcWriteWithRetry(conn, key: found.key, bytes: bytes, attempts: attempts, delayMicros: 100_000) == kIOReturnSuccess
    }

    private static func unlockFan(_ conn: io_connect_t, index: Int) -> (Bool, String?) {
        #if arch(arm64)
        guard let found = readFanModeKey(conn, index: index) else {
            return (false, "未找到风扇 \(index + 1) 的模式键")
        }
        let modeKey = found.key
        var modeVal = found.value
        if modeVal.bytes[0] == 1 { return (true, nil) }
        modeVal.bytes[0] = 1
        if smcWrite(conn, key: modeKey, bytes: modeVal.bytes) == kIOReturnSuccess {
            return (true, nil)
        }
        // Newer Apple Silicon Macs require enabling Ftst before thermalmonitord hands off control.
        guard var testMode = smcRead(conn, key: "Ftst"), !testMode.bytes.isEmpty else {
            return (false, "系统受保护且未找到 Ftst 解锁键（\(modeKey)）")
        }
        if testMode.bytes[0] != 1 {
            testMode.bytes[0] = 1
            guard smcWriteWithRetry(conn, key: "Ftst", bytes: testMode.bytes, attempts: 60, delayMicros: 50_000) == kIOReturnSuccess else {
                return (false, "写入 Ftst 解锁键失败")
            }
            usleep(2_000_000)
        }
        guard smcWriteWithRetry(conn, key: modeKey, bytes: modeVal.bytes, attempts: 60, delayMicros: 100_000) == kIOReturnSuccess else {
            return (false, "已开启 Ftst，但写入 \(modeKey) 仍失败")
        }
        return (true, nil)
        #else
        if var mask = smcRead(conn, key: "FS! "), mask.bytes.count >= 2 {
            var bits = (UInt16(mask.bytes[0]) << 8) | UInt16(mask.bytes[1])
            bits |= UInt16(1 << index)
            mask.bytes[0] = UInt8(bits >> 8)
            mask.bytes[1] = UInt8(bits & 0xff)
            if smcWrite(conn, key: "FS! ", bytes: mask.bytes) == kIOReturnSuccess {
                return (true, nil)
            }
        }
        return setFanModeDirect(conn, index: index, manual: true, attempts: 3)
            ? (true, nil)
            : (false, "切换风扇 \(index + 1) 为手动模式失败")
        #endif
    }

    private static func setAutomaticMode() -> (Bool, String) {
        guard let (service, conn) = openSMC() else {
            return (false, "无法连接 Apple SMC")
        }
        defer { IOServiceClose(conn); IOObjectRelease(service) }
        let count = fanCount(conn)
        guard count > 0 else { return (false, "未检测到受控风扇") }

        var anyFailed = false
        for i in 0..<count {
            #if arch(arm64)
            if !setFanModeDirect(conn, index: i, manual: false, attempts: 15) {
                anyFailed = true
            }
            let targetKey = "F\(i)Tg"
            if let target = smcRead(conn, key: targetKey),
               let encoded = encodeNumber(target, number: 0) {
                _ = smcWriteWithRetry(conn, key: targetKey, bytes: encoded, attempts: 15, delayMicros: 100_000)
            }
            #else
            if var mask = smcRead(conn, key: "FS! "), mask.bytes.count >= 2 {
                var bits = (UInt16(mask.bytes[0]) << 8) | UInt16(mask.bytes[1])
                bits &= ~UInt16(1 << i)
                mask.bytes[0] = UInt8(bits >> 8)
                mask.bytes[1] = UInt8(bits & 0xff)
                if smcWrite(conn, key: "FS! ", bytes: mask.bytes) != kIOReturnSuccess {
                    if !setFanModeDirect(conn, index: i, manual: false, attempts: 3) { anyFailed = true }
                }
            } else if !setFanModeDirect(conn, index: i, manual: false, attempts: 3) {
                anyFailed = true
            }
            #endif
        }

        #if arch(arm64)
        if var testMode = smcRead(conn, key: "Ftst"), !testMode.bytes.isEmpty, testMode.bytes[0] != 0 {
            testMode.bytes[0] = 0
            if smcWriteWithRetry(conn, key: "Ftst", bytes: testMode.bytes, attempts: 20, delayMicros: 100_000) != kIOReturnSuccess {
                return (false, "恢复 Ftst 自动温控失败")
            }
            usleep(400_000)
            return (true, "已恢复系统自动温控")
        }
        #endif
        return anyFailed
            ? (false, "部分风扇未能恢复自动控制")
            : (true, "已恢复系统自动温控")
    }

    private static func setTargetRPM(_ requestedRPM: Double) -> (Bool, String) {
        guard let (service, conn) = openSMC() else {
            return (false, "无法连接 Apple SMC")
        }
        defer { IOServiceClose(conn); IOObjectRelease(service) }
        let count = fanCount(conn)
        guard count > 0 else { return (false, "未检测到受控风扇") }

        var appliedRPM: Int = Int(requestedRPM.rounded())
        for i in 0..<count {
            let unlock = unlockFan(conn, index: i)
            if !unlock.0 {
                return (false, unlock.1 ?? "解锁风扇失败")
            }
            let minRPM = smcRead(conn, key: "F\(i)Mn").flatMap(decodeNumber) ?? 1_000
            let maxRPM = smcRead(conn, key: "F\(i)Mx").flatMap(decodeNumber) ?? 6_000
            let clamped = min(maxRPM, max(minRPM, requestedRPM))
            appliedRPM = Int(clamped.rounded())
            let targetKey = "F\(i)Tg"
            guard let target = smcRead(conn, key: targetKey),
                  let encoded = encodeNumber(target, number: clamped) else {
                return (false, "读取风扇目标键 \(targetKey) 失败")
            }
            guard smcWriteWithRetry(conn, key: targetKey, bytes: encoded, attempts: 15, delayMicros: 100_000) == kIOReturnSuccess else {
                return (false, "写入风扇目标转速 \(targetKey) 失败")
            }
        }
        return (true, "已将风扇目标转速设为 \(appliedRPM) RPM")
    }
}

/// High-level client used by the UI to apply fan modes with standard macOS
/// administrator authorization (`osascript ... with administrator privileges`).
enum FanControlClient {
    static func apply(mode: FanControlMode, customRPM: Double, fans: [SystemFanReading]) async -> FanControlResult {
        guard !fans.isEmpty else {
            return FanControlResult(succeeded: false, message: L("当前 Mac 没有可用的 SMC 风扇控制"))
        }
        guard let executablePath = Bundle.main.executablePath else {
            return FanControlResult(succeeded: false, message: L("无法定位应用执行文件"))
        }

        let commandArgs: String
        if mode == .automatic {
            commandArgs = "\(FanControlHelper.cliFlag) set-auto"
        } else {
            let minRPM = fans.compactMap(\.minRPM).filter { $0 > 0 }.max() ?? 1_200
            let maxRPM = fans.compactMap(\.maxRPM).filter { $0 > minRPM }.min() ?? 6_000
            let target = Int(mode.targetRPM(customRPM: customRPM, minRPM: minRPM, maxRPM: maxRPM).rounded())
            commandArgs = "\(FanControlHelper.cliFlag) set-rpm \(target)"
        }

        let shellEscape: (String) -> String = { s in
            "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        let shellCmd = "\(shellEscape(executablePath)) \(commandArgs)"
        let appleScriptSource = "do shell script \"\(shellCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"

        return await Task.detached(priority: .userInitiated) {
            var errorInfo: NSDictionary?
            let script = NSAppleScript(source: appleScriptSource)
            let output = script?.executeAndReturnError(&errorInfo)
            if let errorInfo {
                let code = (errorInfo[NSAppleScript.errorNumber] as? Int) ?? 0
                if code == -128 {
                    return FanControlResult(succeeded: false, message: L("已取消管理员授权"))
                }
                let msg = (errorInfo[NSAppleScript.errorMessage] as? String) ?? L("风扇模式应用失败")
                return FanControlResult(succeeded: false, message: msg)
            }
            let text = output?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let fallback = mode == .automatic ? L("已恢复系统自动温控") : L("风扇模式已应用")
            return FanControlResult(succeeded: true, message: text.isEmpty ? fallback : text)
        }.value
    }
}

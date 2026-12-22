import CoreGraphics
import Foundation

enum ScrollWindowPolicy {
    static func permits(bundleID: String?, layer: Int, alpha: Double = 1) -> Bool {
        let systemOverlays: Set<String> = [
            "com.apple.dock", "com.apple.windowmanager", "com.apple.windowserver",
            "com.apple.systemuiserver", "com.apple.controlcenter", "com.apple.notificationcenterui"
        ]
        return layer >= 0 && layer < Int(CGWindowLevelForKey(.statusWindow)) && alpha > 0.01 &&
            !systemOverlays.contains(bundleID?.lowercased() ?? "")
    }
}

/// Identifies remote desktop and virtualization clients whose captured frames
/// arrive over a lossy, higher-latency video/tile stream (H.264, AVC, RemoteFX,
/// VNC) and whose scroll input works best with discrete wheel ticks.
enum ScrollRemoteAppPolicy {
    private static let knownBundleIDs: Set<String> = [
        // Microsoft Windows App / Remote Desktop
        "com.microsoft.rdc.macos",
        "com.microsoft.rdc.osx.beta",
        "com.microsoft.rdc.macos.beta",
        "com.microsoft.windowsapp",
        // macOS Screen Sharing / VNC
        "com.apple.screensharing",
        "com.realvnc.vncviewer",
        // Popular remote desktop tools
        "com.youqu.todesk.mac",
        "com.youqu.todesk",
        "com.todesk.mac",
        "com.netease.uuremote",
        "com.oray.sunlogin.macclient",
        "com.carriez.rustdesk",
        "com.philandro.anydesk",
        "com.teamviewer.teamviewer",
        "com.parsec.mac",
        "tv.parsec.www",
        "com.p5sys.jump.mac.viewer",
        "com.p5sys.jump.mac.viewer.web",
        "com.splashtop.stb",
        "com.splashtop.business",
        "com.moonlight-stream.moonlight",
        // Enterprise VDI & virtualization
        "com.vmware.horizon",
        "com.omnissa.horizon.client.mac",
        "com.vmware.fusion",
        "com.citrix.receiver.icaviewer.mac",
        "com.citrix.receiver.nomas",
        "com.parallels.desktop.console",
        "com.utmapp.utm",
        "com.lemonmojo.royaltsx.app",
        "com.freerdp.macfreerdp",
        "org.freerdp.mac"
    ]

    static func isRemoteDesktop(bundleID: String?, appName: String? = nil) -> Bool {
        if let id = bundleID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !id.isEmpty {
            if knownBundleIDs.contains(id) { return true }
            if id.hasPrefix("com.microsoft.rdc.") || id.contains(".remotedesktop") { return true }
        }
        if let name = appName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !name.isEmpty {
            if name == "windows app" || name.contains("microsoft remote desktop") || name.contains("远程桌面") {
                return true
            }
        }
        return false
    }
}

/// Adaptive timing and distance thresholds tuned for local vs remote desktop capture.
struct ScrollCaptureTiming: Equatable {
    let isRemoteDesktop: Bool
    let postScrollInitialWaitMS: Int
    let waitForChangeTimeoutMS: Int
    let waitForChangePollMS: Int
    let settlePollMS: Int
    let settleMaxPolls: Int
    let settleDistance: Double
    let unchangedLimit: Int
    let autoStepPixels: Int
    let autoNotches: Int
    let recoveryNotchesCap: Int

    static let local = ScrollCaptureTiming(
        isRemoteDesktop: false,
        postScrollInitialWaitMS: 350,
        waitForChangeTimeoutMS: 0,
        waitForChangePollMS: 0,
        settlePollMS: 130,
        settleMaxPolls: 12,
        settleDistance: 1.3,
        unchangedLimit: 3,
        autoStepPixels: 240,
        autoNotches: 2,
        recoveryNotchesCap: 2
    )

    static let remoteDesktop = ScrollCaptureTiming(
        isRemoteDesktop: true,
        postScrollInitialWaitMS: 220,
        waitForChangeTimeoutMS: 1100,
        waitForChangePollMS: 90,
        settlePollMS: 140,
        settleMaxPolls: 14,
        settleDistance: 2.6,
        unchangedLimit: 4,
        autoStepPixels: 180,
        autoNotches: 2,
        recoveryNotchesCap: 2
    )

    static func forApp(isRemoteDesktop: Bool) -> Self {
        isRemoteDesktop ? .remoteDesktop : .local
    }
}

enum ScrollStitchError: LocalizedError {
    case invalidImage, changedSize, limit, noImage, noProgress, targetUnavailable
    var errorDescription: String? {
        switch self {
        case .invalidImage: return "无法读取长截图画面。"
        case .changedSize: return "截图区域尺寸已变化，请重新开始长截图。"
        case .limit: return "已达到长截图尺寸上限，已保留当前内容。"
        case .noImage: return "还没有可用的截图画面。"
        case .noProgress: return "尚未拼接到新的内容。请框选窗口里的滚动正文，缓慢向下滚动，避开固定工具栏后重试。"
        case .targetUnavailable: return "没有找到选区下的滚动窗口。请先打开需要截取的窗口，再框选正文区域。"
        }
    }
}

enum ScrollAppendResult: Equatable {
    case first, appended(Int), unchanged, backwards, noOverlap
}

struct ScrollCaptureGapRecovery {
    let stepPixels: Int
    let maximumSteps: Int
    private(set) var steps = 0

    init(viewportHeight: CGFloat, maximumSteps: Int = 12) {
        stepPixels = max(24, min(80, Int(viewportHeight * 0.08)))
        self.maximumSteps = maximumSteps
    }

    var isActive: Bool { steps > 0 }

    mutating func nextScroll() -> Int? {
        guard steps < maximumSteps else { return nil }
        steps += 1
        return min(stepPixels * 4, stepPixels * steps)
    }

    mutating func reset() { steps = 0 }
}

/// Bounded FIFO queue for high-frequency scroll capture frames.
/// When frames arrive faster than the stitcher can process them during a rapid
/// flick, decimation thins the interior so both the oldest bridge frame and the
/// latest frame are preserved instead of creating an overlap gap.
struct ScrollFrameBuffer<Frame> {
    let capacity: Int
    private var items: [Frame] = []

    init(capacity: Int = 12) {
        self.capacity = max(2, capacity)
    }

    var count: Int { items.count }
    var isEmpty: Bool { items.isEmpty }

    mutating func push(_ frame: Frame) {
        if items.count >= capacity {
            items.remove(at: items.count / 2)
        }
        items.append(frame)
    }

    mutating func pop() -> Frame? {
        guard !items.isEmpty else { return nil }
        return items.removeFirst()
    }

    mutating func drainAll() -> [Frame] {
        defer { items.removeAll(keepingCapacity: true) }
        return items
    }

    mutating func clear() {
        items.removeAll(keepingCapacity: true)
    }
}

struct ScrollMatchResult: Equatable {
    let shift: Int
    let bottomMargin: Int
}

struct ScrollFrameSample {
    let width = 256
    let height: Int
    let pixels: [UInt8]
    let contrast: [Int]
    let background: [Int]
    let dominantBackground: Int

    init(_ image: CGImage) throws {
        height = image.height
        guard height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue),
              let data = context.data else { throw ScrollStitchError.invalidImage }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height))
        pixels = bytes
        var contrastValues = [Int](repeating: 0, count: height)
        var backgrounds = [Int](repeating: 255, count: height)
        var histogram = [Int](repeating: 0, count: 256)
        for row in 0..<height {
            var minValue = 255, maxValue = 0, total = 0
            for column in stride(from: 2, to: width - 2, by: 2) {
                let value = Int(bytes[row * width + column])
                minValue = min(minValue, value)
                maxValue = max(maxValue, value)
                total += value
            }
            contrastValues[row] = maxValue - minValue
            let rowBg = total / ((width - 4) / 2) > (minValue + maxValue) / 2 ? maxValue : minValue
            backgrounds[row] = rowBg
            histogram[min(255, max(0, rowBg))] += 1
        }
        contrast = contrastValues
        background = backgrounds
        var bestBg = 255, bestCount = -1
        for value in 0..<256 where histogram[value] > bestCount {
            bestCount = histogram[value]
            bestBg = value
        }
        dominantBackground = bestBg
    }

    func distance(to other: Self) -> Double {
        guard height == other.height else { return .infinity }
        var error = 0, count = 0
        for row in stride(from: 0, to: height, by: max(1, height / 400)) {
            for column in stride(from: 2, to: width - 2, by: 2) {
                let lhs = Int(pixels[row * width + column]), rhs = Int(other.pixels[row * width + column])
                if abs(background[row] - other.background[row]) < 10 &&
                   abs(lhs - background[row]) < 10 &&
                   abs(rhs - other.background[row]) < 10 { continue }
                error += abs(lhs - rhs)
                count += 1
            }
        }
        return Double(error) / Double(max(1, count))
    }

    func displacement(to next: Self, remoteDesktop: Bool = false) -> Int? {
        displacementMatch(to: next, remoteDesktop: remoteDesktop)?.shift
    }

    func displacementMatch(to next: Self, remoteDesktop: Bool = false) -> ScrollMatchResult? {
        guard height == next.height else { return nil }
        // Pass 1: strict full-width match (preserves exact pixel accuracy and
        // edge-only line numbers).
        if let exact = matchDisplacement(to: next, maxColumn: width - 2, rowThreshold: 4,
                                         maxRunnerUpRatio: 0.8, minimumTextured: 8) {
            return exact
        }
        // Pass 2: during mouse/trackpad scrolling, macOS fades in an overlay
        // scrollbar along the right edge and browsers/Electron may shift glyphs
        // by subpixel offsets. Retry excluding the rightmost ~8% scrollbar strip
        // with slightly relaxed per-row tolerance and stricter uniqueness.
        guard width > 40 else { return nil }
        if let relaxed = matchDisplacement(to: next, maxColumn: width - 20, rowThreshold: 6.5,
                                           maxRunnerUpRatio: 0.72, minimumTextured: 10) {
            return relaxed
        }
        // Pass 2.5: if a thin flickering bottom border/shadow, a fixed top
        // header, or a stationary cursor breaks the bottom-anchored trailing
        // run, search for the longest contiguous run anywhere inside the
        // non-fixed overlap and return its unmatched bottom margin so the
        // stitcher keeps static/flashing borders out of the middle.
        if let interior = matchLongestRunDisplacement(to: next, maxColumn: width - 20,
                                                      rowThreshold: 6.5,
                                                      maxRunnerUpRatio: 0.72,
                                                      minimumTextured: 10) {
            return interior
        }
        // Pass 3 (remote desktop only): Windows App / RDP / VNC / ToDesk stream
        // lossy H.264/AVC/ClearCodec frames with chroma ringing, baked-in remote
        // cursors, blinking carets, wider Windows scrollbars, and often a fixed
        // toolbar/tab header inside the capture box. Exclude fixed header and
        // footer, keep row comparisons untrimmed so unique left-edge line
        // numbers still count, and score by overall overlap match ratio with
        // early exit.
        guard remoteDesktop else { return nil }
        let remoteMaxColumn = max(20, width - 26)
        return matchRemoteDisplacement(to: next, maxColumn: remoteMaxColumn,
                                       rowThreshold: 14.0, minimumMatchRatio: 0.90,
                                       minimumTextured: 12)
    }

    /// Detects a clean 1-pixel scroll step (in either direction) so slow
    /// trackpad deceleration does not flash a spurious `.noOverlap` warning
    /// or emit noisy 1px strips.
    func isSinglePixelShift(to next: Self) -> Bool {
        guard height == next.height, height >= 60 else { return false }
        let maxColumn = width > 40 ? width - 20 : width - 2
        let header = fixedHeader(comparedTo: next, maxColumn: maxColumn)
        let footer = fixedFooter(comparedTo: next, maxColumn: maxColumn)
        let endRow = height - 1 - footer
        let overlap = endRow - header
        guard overlap >= 40 else { return false }

        func matches(downward: Bool) -> Bool {
            var matched = 0, textured = 0
            for row in header..<endRow {
                let oldRow = downward ? row + 1 : row
                let newRow = downward ? row : row + 1
                var error = 0, count = 0
                for column in stride(from: 2, to: maxColumn, by: 2) {
                    let lhs = Int(pixels[oldRow * width + column])
                    let rhs = Int(next.pixels[newRow * width + column])
                    if abs(background[oldRow] - next.background[newRow]) < 10 &&
                   abs(lhs - background[oldRow]) < 10 &&
                   abs(rhs - next.background[newRow]) < 10 { continue }
                    error += min(100, abs(lhs - rhs))
                    count += 1
                }
                if count == 0 || Double(error) / Double(count) < 6.5 {
                    matched += 1
                    if contrast[oldRow] >= 10 || next.contrast[newRow] >= 10 { textured += 1 }
                }
            }
            return textured >= 8 && Double(matched) / Double(overlap) >= 0.90
        }

        return matches(downward: true) || matches(downward: false)
    }

    private func matchLongestRunDisplacement(to next: Self, maxColumn: Int, rowThreshold: Double,
                                             maxRunnerUpRatio: Double, minimumTextured: Int) -> ScrollMatchResult? {
        let maximum = height * 90 / 100
        guard maximum >= 4 else { return nil }
        let header = fixedHeader(comparedTo: next, maxColumn: maxColumn)
        let footer = fixedFooter(comparedTo: next, maxColumn: maxColumn)
        let minimumRun = max(44, min(height / 7, 120))

        func rowError(oldRow: Int, newRow: Int) -> Double {
            var error = 0, count = 0
            for column in stride(from: 2, to: maxColumn, by: 2) {
                let lhs = Int(pixels[oldRow * width + column])
                let rhs = Int(next.pixels[newRow * width + column])
                if abs(background[oldRow] - next.background[newRow]) < 10 &&
                   abs(lhs - background[oldRow]) < 10 &&
                   abs(rhs - next.background[newRow]) < 10 { continue }
                error += min(100, abs(lhs - rhs))
                count += 1
            }
            return count > 0 ? Double(error) / Double(count) : 0
        }

        var best: (shift: Int, rows: Int, textured: Int, runEnd: Int)?
        var runnerUp = 0
        for shift in 2...maximum {
            let startRow = header
            let endRow = height - shift - footer
            let overlap = endRow - startRow
            guard overlap >= minimumRun else { continue }
            var currentRun = 0, currentTextured = 0, gaps = 0
            var bestRun = 0, bestTextured = 0, bestRunEnd = startRow
            for row in startRow..<endRow {
                let oldRow = shift + row
                if oldRow < 0 || oldRow >= height { continue }
                if rowError(oldRow: oldRow, newRow: row) < rowThreshold {
                    currentRun += 1
                    gaps = 0
                    if contrast[oldRow] >= 10 || next.contrast[row] >= 10 { currentTextured += 1 }
                    if currentRun > bestRun {
                        bestRun = currentRun
                        bestTextured = currentTextured
                        bestRunEnd = row + 1
                    }
                } else {
                    gaps += 1
                    if gaps > 2 {
                        currentRun = 0
                        currentTextured = 0
                    }
                }
            }
            guard bestRun >= minimumRun, bestTextured >= minimumTextured else { continue }
            if let current = best {
                if bestRun > current.rows {
                    if abs(shift - current.shift) > 8 { runnerUp = max(runnerUp, current.rows) }
                    best = (shift, bestRun, bestTextured, bestRunEnd)
                } else if abs(shift - current.shift) > 8 {
                    runnerUp = max(runnerUp, bestRun)
                }
            } else {
                best = (shift, bestRun, bestTextured, bestRunEnd)
            }
        }
        guard let best else { return nil }
        if runnerUp > 0 && Double(runnerUp) > Double(best.rows) * maxRunnerUpRatio { return nil }
        let unmatchedBottom = max(0, height - (best.shift + best.runEnd))
        let effectiveFooter = unmatchedBottom < height / 5 ? max(footer, unmatchedBottom) : footer
        return ScrollMatchResult(shift: best.shift, bottomMargin: effectiveFooter)
    }

    private func matchRemoteDisplacement(to next: Self, maxColumn: Int, rowThreshold: Double,
                                         minimumMatchRatio: Double, minimumTextured: Int) -> ScrollMatchResult? {
        let maximum = height * 90 / 100
        guard maximum >= 4 else { return nil }
        let minimumRun = max(48, min(height / 7, 130))
        let header = fixedHeader(comparedTo: next, maxColumn: maxColumn, remoteDesktop: true)
        let footer = fixedFooter(comparedTo: next, maxColumn: maxColumn, remoteDesktop: true)

        func rowError(oldRow: Int, newRow: Int) -> Double {
            var error = 0, count = 0
            for column in stride(from: 2, to: maxColumn, by: 2) {
                let lhs = Int(pixels[oldRow * width + column])
                let rhs = Int(next.pixels[newRow * width + column])
                if abs(background[oldRow] - next.background[newRow]) < 12 &&
                   abs(lhs - background[oldRow]) < 12 &&
                   abs(rhs - next.background[newRow]) < 12 { continue }
                error += min(100, abs(lhs - rhs))
                count += 1
            }
            return count > 0 ? Double(error) / Double(count) : 0
        }

        var best: (shift: Int, ratio: Double, matched: Int, textured: Int, lastMatchedRow: Int)?
        var runnerUp: (ratio: Double, matched: Int)?
        for shift in 2...maximum {
            let startRow = header
            let endRow = height - shift - footer
            let overlap = endRow - startRow
            guard overlap >= minimumRun else { continue }
            let maxBad = overlap - Int(ceil(Double(overlap) * minimumMatchRatio))
            var matched = 0, bad = 0, textured = 0, lastMatchedRow = -1
            var aborted = false
            for row in startRow..<endRow {
                let oldRow = shift + row
                if oldRow < 0 || oldRow >= height {
                    bad += 1
                    if bad > maxBad { aborted = true; break }
                    continue
                }
                if rowError(oldRow: oldRow, newRow: row) < rowThreshold {
                    matched += 1
                    lastMatchedRow = row
                    if contrast[oldRow] >= 10 || next.contrast[row] >= 10 { textured += 1 }
                } else {
                    bad += 1
                    if bad > maxBad {
                        aborted = true
                        break
                    }
                }
            }
            guard !aborted, textured >= minimumTextured else { continue }
            let ratio = Double(matched) / Double(overlap)
            if let current = best {
                // Among shifts that clear `minimumMatchRatio`, prefer the one with
                // substantially more matched rows (a shorter periodic tail carries
                // far less unique evidence than the full overlap).
                let isBetter = matched > current.matched + 16 ||
                    (abs(matched - current.matched) <= 16 && ratio > current.ratio)
                if isBetter {
                    if abs(shift - current.shift) > 8 {
                        if let existing = runnerUp {
                            if current.matched > existing.matched { runnerUp = (current.ratio, current.matched) }
                        } else {
                            runnerUp = (current.ratio, current.matched)
                        }
                    }
                    best = (shift, ratio, matched, textured, lastMatchedRow)
                } else if abs(shift - current.shift) > 8 {
                    if let existing = runnerUp {
                        if matched > existing.matched { runnerUp = (ratio, matched) }
                    } else {
                        runnerUp = (ratio, matched)
                    }
                }
            } else {
                best = (shift, ratio, matched, textured, lastMatchedRow)
            }
        }
        guard let best else { return nil }
        if let runnerUp,
           runnerUp.ratio >= best.ratio - 0.03,
           Double(runnerUp.matched) >= Double(best.matched) * 0.70 {
            return nil
        }
        let unmatchedBottom = best.lastMatchedRow >= 0 ? max(0, height - (best.shift + best.lastMatchedRow + 1)) : footer
        let effectiveFooter = unmatchedBottom < height / 5 ? max(footer, unmatchedBottom) : footer
        return ScrollMatchResult(shift: best.shift, bottomMargin: effectiveFooter)
    }

    private func matchDisplacement(to next: Self, maxColumn: Int, rowThreshold: Double,
                                   maxRunnerUpRatio: Double, minimumTextured: Int) -> ScrollMatchResult? {
        let maximum = height * 90 / 100
        guard maximum >= 4 else { return nil }
        let minimumRun = max(40, min(height / 8, 120))
        // Pinned headers, footers, and flat static viewport borders (such as
        // Chrome DevTools mobile device gutters) retrace themselves in every
        // frame, so they must not be read as scrolling overlap.
        let header = fixedHeader(comparedTo: next, maxColumn: maxColumn)
        let footer = fixedFooter(comparedTo: next, maxColumn: maxColumn)

        func rowError(oldRow: Int, newRow: Int) -> Double {
            var error = 0, count = 0
            for column in stride(from: 2, to: maxColumn, by: 2) {
                let lhs = Int(pixels[oldRow * width + column])
                let rhs = Int(next.pixels[newRow * width + column])
                if abs(background[oldRow] - next.background[newRow]) < 10 &&
                   abs(lhs - background[oldRow]) < 10 &&
                   abs(rhs - next.background[newRow]) < 10 { continue }
                error += min(100, abs(lhs - rhs))
                count += 1
            }
            // Featureless rows carry no signal, so treat them as matching and rely on `textured`.
            // Any real difference, even a couple of glyph pixels, must not be diluted away.
            return count > 0 ? Double(error) / Double(count) : 0
        }

        // For a downward scroll the new frame's top rows retrace the old frame's bottom rows.
        // Walking back from the bottom keeps this linear for mismatching shifts and immune to
        // periodic page backgrounds that made the previous mean-error search jump a whole band.
        func trailingRun(_ shift: Int) -> (rows: Int, textured: Int, lastMatchedRow: Int) {
            let endRow = height - shift - footer
            let overlap = endRow - header
            guard overlap >= minimumRun else { return (0, 0, -1) }
            var rows = 0, textured = 0, gaps = 0, lastMatchedRow = -1
            var row = endRow - 1
            while row >= header {
                if rowError(oldRow: shift + row, newRow: row) < rowThreshold {
                    if lastMatchedRow < 0 { lastMatchedRow = row }
                    rows += 1
                    gaps = 0
                    if contrast[shift + row] >= 10 || next.contrast[row] >= 10 { textured += 1 }
                } else {
                    gaps += 1
                    if gaps > 2 { break }
                }
                row -= 1
            }
            return (rows, textured, lastMatchedRow)
        }

        var best: (shift: Int, rows: Int, textured: Int, lastMatchedRow: Int)?
        var runnerUp = 0
        for shift in 2...maximum {
            let run = trailingRun(shift)
            guard run.rows >= minimumRun, run.textured >= minimumTextured else { continue }
            if let current = best {
                if run.rows > current.rows {
                    if abs(shift - current.shift) > 8 { runnerUp = max(runnerUp, current.rows) }
                    best = (shift, run.rows, run.textured, run.lastMatchedRow)
                } else if abs(shift - current.shift) > 8 {
                    runnerUp = max(runnerUp, run.rows)
                }
            } else {
                best = (shift, run.rows, run.textured, run.lastMatchedRow)
            }
        }
        guard let best else { return nil }
        // A second equally long overlap means the content repeats and any pick could drop rows.
        if runnerUp > 0 && Double(runnerUp) > Double(best.rows) * maxRunnerUpRatio { return nil }
        let unmatchedBottom = best.lastMatchedRow >= 0 ? max(0, height - (best.shift + best.lastMatchedRow + 1)) : footer
        let effectiveFooter = unmatchedBottom < height / 5 ? max(footer, unmatchedBottom) : footer
        return ScrollMatchResult(shift: best.shift, bottomMargin: effectiveFooter)
    }

    private func isDistinctStaticRow(_ row: Int) -> Bool {
        contrast[row] >= 8 || abs(background[row] - dominantBackground) >= 6
    }

    func fixedFooter(comparedTo next: Self, maxColumn: Int? = nil, remoteDesktop: Bool = false) -> Int {
        let limit = maxColumn ?? (width - 2)
        let sampledColumns = max(1, (limit - 2) / 2)
        var rows = 0, textured = 0, lastDistinct = 0
        let maxRows = height / 5
        guard maxRows > 0 else { return 0 }
        for row in stride(from: height - 1, through: height - maxRows, by: -1) {
            if !remoteDesktop {
                let error = stride(from: 2, to: limit, by: 2).reduce(0) {
                    $0 + abs(Int(pixels[row * width + $1]) - Int(next.pixels[row * width + $1]))
                }
                if error > sampledColumns { break }
            } else {
                // Under RDP/H.264 compression, a static footer still fluctuates by
                // a few gray levels and may contain a blinking clock/status icon.
                var matching = 0
                var error = 0
                var count = 0
                for column in stride(from: 2, to: limit, by: 2) {
                    let diff = min(100, abs(Int(pixels[row * width + column]) - Int(next.pixels[row * width + column])))
                    if diff <= 14 { matching += 1 }
                    error += diff
                    count += 1
                }
                let matchRatio = Double(matching) / Double(max(1, count))
                let meanError = Double(error) / Double(max(1, count))
                if matchRatio < 0.90 && meanError > 6.0 { break }
            }
            rows += 1
            if contrast[row] > 20 { textured += 1 }
            if isDistinctStaticRow(row) { lastDistinct = rows }
        }
        guard rows < maxRows else { return 0 }
        // Accept textured fixed footers AND thin/flat static borders or gutters
        // (such as a 6px Chrome DevTools frame border or solid safe-area bar),
        // without mistakenly locking onto pure scrolling page background gaps.
        if rows >= 8 && textured >= 4 { return rows }
        return lastDistinct
    }

    func fixedHeader(comparedTo next: Self, maxColumn: Int? = nil, remoteDesktop: Bool = false) -> Int {
        let limit = maxColumn ?? (width - 2)
        let sampledColumns = max(1, (limit - 2) / 2)
        var rows = 0, textured = 0, lastDistinct = 0
        let upperBound = min(height / 4, height - 1)
        guard upperBound > 0 else { return 0 }
        for row in 0..<upperBound {
            if !remoteDesktop {
                let error = stride(from: 2, to: limit, by: 2).reduce(0) {
                    $0 + abs(Int(pixels[row * width + $1]) - Int(next.pixels[row * width + $1]))
                }
                if error > sampledColumns { break }
            } else {
                var matching = 0
                var error = 0
                var count = 0
                for column in stride(from: 2, to: limit, by: 2) {
                    let diff = min(100, abs(Int(pixels[row * width + column]) - Int(next.pixels[row * width + column])))
                    if diff <= 14 { matching += 1 }
                    error += diff
                    count += 1
                }
                let matchRatio = Double(matching) / Double(max(1, count))
                let meanError = Double(error) / Double(max(1, count))
                if matchRatio < 0.90 && meanError > 6.0 { break }
            }
            rows += 1
            if contrast[row] > 20 { textured += 1 }
            if isDistinctStaticRow(row) { lastDistinct = rows }
        }
        guard rows < height / 4 else { return 0 }
        if rows >= 8 && textured >= 4 { return rows }
        return lastDistinct
    }
}

struct ScrollStitcher {
    var maximumPixels = 32_000_000
    var maximumHeight = 30_000
    var remoteDesktopMode = false
    private(set) var width = 0
    private(set) var height = 0
    private(set) var frameCount = 0
    private var strips: [CGImage] = []
    private var lastFrame: CGImage?
    private var lastSample: ScrollFrameSample?
    private var footerHeight = 0
    private var footer: CGImage?

    mutating func append(_ image: CGImage) throws -> ScrollAppendResult {
        guard image.width > 0, image.height > 0 else { throw ScrollStitchError.invalidImage }
        let sample = try ScrollFrameSample(image)
        guard let previous = lastSample, let lastFrame else {
            guard image.height <= maximumHeight, image.width * image.height <= maximumPixels else {
                throw ScrollStitchError.limit
            }
            width = image.width
            height = image.height
            frameCount = 1
            strips = [image]
            self.lastFrame = image
            lastSample = sample
            return .first
        }
        guard image.width == width, image.height == lastFrame.height else { throw ScrollStitchError.changedSize }
        let unchangedThreshold = remoteDesktopMode ? 2.2 : 0.8
        if previous.distance(to: sample) < unchangedThreshold { return .unchanged }
        guard let match = previous.displacementMatch(to: sample, remoteDesktop: remoteDesktopMode) else {
            // Do not let the relaxed remote-desktop Pass 3 matcher fabricate a
            // `.backwards` hit on a short periodic tail of a disjoint frame;
            // returning `.noOverlap` lets gap recovery step back cleanly.
            if sample.displacement(to: previous, remoteDesktop: false) != nil { return .backwards }
            if previous.isSinglePixelShift(to: sample) { return .unchanged }
            return .noOverlap
        }
        let shift = match.shift
        guard shift > 0 else { return .backwards }
        guard height + shift <= maximumHeight, width * (height + shift) <= maximumPixels else {
            throw ScrollStitchError.limit
        }
        let oldFooter = footerHeight
        let maxFooter = max(0, min(image.height / 5 - 1, image.height - shift - 1))
        let newFooter = max(0, min(maxFooter, match.bottomMargin))
        let start = image.height - max(oldFooter, newFooter) - shift
        guard start >= 0 else { return .noOverlap }
        if newFooter > oldFooter {
            // Trim newly discovered static/flashing bottom margin rows from the
            // tail of `strips` so they stay in the floating footer instead of
            // being stamped between frames.
            try trimTail(rows: newFooter - oldFooter)
            strips.append(try copyRows(image, start: image.height - newFooter - shift, count: shift))
        } else {
            // When the trailing margin shrinks (e.g. scrolling past a white gap
            // or transient bottom decoration), commit the freed rows straight
            // from the new frame so zero document rows are lost or duplicated.
            let commit = oldFooter - newFooter
            strips.append(try copyRows(image, start: image.height - oldFooter - shift, count: shift + commit))
        }
        footerHeight = newFooter
        if newFooter > 0 {
            footer = try copyRows(image, start: image.height - newFooter, count: newFooter)
        } else {
            footer = nil
        }
        height += shift
        frameCount += 1
        self.lastFrame = image
        lastSample = sample
        return .appended(shift)
    }

    private mutating func trimTail(rows: Int) throws {
        var remaining = rows
        while remaining > 0, let last = strips.popLast() {
            if last.height <= remaining {
                remaining -= last.height
            } else {
                strips.append(try copyRows(last, start: 0, count: last.height - remaining))
                remaining = 0
            }
        }
    }

    func result() throws -> CGImage {
        guard width > 0, height > 0,
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ScrollStitchError.noImage
        }
        var top = 0
        for strip in strips + (footer.map { [$0] } ?? []) {
            context.draw(strip, in: CGRect(x: 0, y: height - top - strip.height, width: width, height: strip.height))
            top += strip.height
        }
        guard top == height, let image = context.makeImage() else { throw ScrollStitchError.invalidImage }
        return image
    }

    /// Renders a scaled preview directly from the stitched strips without
    /// allocating a full-resolution composite image during active scrolling.
    func preview(width previewWidth: Int = 232) throws -> CGImage {
        guard width > 0, height > 0, previewWidth > 0 else { throw ScrollStitchError.noImage }
        let scale = Double(previewWidth) / Double(width)
        let previewHeight = max(1, Int(Double(height) * scale))
        guard let context = CGContext(data: nil, width: previewWidth, height: previewHeight, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ScrollStitchError.invalidImage
        }
        context.interpolationQuality = .medium
        var top = 0
        var previousYBottom = previewHeight
        let allStrips = strips + (footer.map { [$0] } ?? [])
        for (index, strip) in allStrips.enumerated() {
            let nextTop = top + strip.height
            let rawBottom = index == allStrips.count - 1
                ? 0
                : max(0, min(previousYBottom, Int((Double(previewHeight) - Double(nextTop) * scale).rounded())))
            if previousYBottom > rawBottom {
                context.draw(strip, in: CGRect(x: 0, y: rawBottom, width: previewWidth, height: previousYBottom - rawBottom))
                previousYBottom = rawBottom
            }
            top = nextTop
        }
        guard top == height, let image = context.makeImage() else { throw ScrollStitchError.invalidImage }
        return image
    }

    private func copyRows(_ image: CGImage, start: Int, count: Int) throws -> CGImage {
        guard let cropped = image.cropping(to: CGRect(x: 0, y: start, width: image.width, height: count)),
              let context = CGContext(data: nil, width: image.width, height: count, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw ScrollStitchError.invalidImage
        }
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: image.width, height: count))
        guard let result = context.makeImage() else { throw ScrollStitchError.invalidImage }
        return result
    }
}

actor ScrollCaptureAssembler {
    private var stitcher = ScrollStitcher()

    func setRemoteDesktopMode(_ enabled: Bool) {
        stitcher.remoteDesktopMode = enabled
    }

    func append(_ image: CGImage) throws -> (ScrollAppendResult, Int, Int, Int) {
        let result = try stitcher.append(image)
        return (result, stitcher.width, stitcher.height, stitcher.frameCount)
    }

    func preview(width: Int = 232) throws -> CGImage {
        try stitcher.preview(width: width)
    }

    func result() throws -> CGImage {
        guard stitcher.frameCount > 1 else { throw ScrollStitchError.noProgress }
        return try stitcher.result()
    }
}

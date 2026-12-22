import AppKit
import Carbon
import CoreText

private struct CheckFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private func require(_ value: @autoclosure () -> Bool, _ message: String) throws {
    if !value() { throw CheckFailure(message: message) }
}

@main
struct ScrollCaptureChecks {
    static func document(width: Int = 240, height: Int = 2400) -> CGImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let value = (row / 3 &* 1664525 &+ column / 5 &* 1013904223) ^ (row &* 104729 &+ column &* 31)
                let offset = (row * width + column) * 4
                bytes[offset] = UInt8(truncatingIfNeeded: value >> 6)
                bytes[offset + 1] = UInt8(truncatingIfNeeded: value >> 9)
                bytes[offset + 2] = UInt8(truncatingIfNeeded: value >> 13)
            }
        }
        let provider = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    static func frame(_ document: CGImage, offset: Int, height: Int = 400) -> CGImage {
        document.cropping(to: CGRect(x: 0, y: offset, width: document.width, height: height))!
    }

    static func pixels(_ image: CGImage) -> Data {
        let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: context.data!, count: image.width * image.height * 4)
    }

    static func exactComposition() throws {
        let source = document()
        var stitcher = ScrollStitcher()
        for offset in [0, 73, 181, 330, 459] {
            let result = try stitcher.append(frame(source, offset: offset))
            if offset > 0 { try require(result != .noOverlap, "Valid overlapping frames rejected at \(offset)") }
        }
        let result = try stitcher.result()
        try require(result.height == 859 && result.width == source.width, "Append only new rows")
        try require(pixels(result) == pixels(frame(source, offset: 0, height: 859)),
                    "Stitched output must exactly match source pixels without missing or duplicated rows")
    }

    static func duplicateAndReverse() throws {
        let source = document()
        var stitcher = ScrollStitcher()
        _ = try stitcher.append(frame(source, offset: 0))
        _ = try stitcher.append(frame(source, offset: 150))
        let duplicate = try stitcher.append(frame(source, offset: 150))
        try require(duplicate == .unchanged && stitcher.height == 550, "Bottom of page must not append duplicates")
        let reverse = try stitcher.append(frame(source, offset: 80))
        try require(reverse == .backwards && stitcher.height == 550, "Scrolling upward must not corrupt the image")
        _ = try stitcher.append(frame(source, offset: 230))
        let output = try stitcher.result()
        try require(pixels(output) == pixels(frame(source, offset: 0, height: 630)), "Resume after backtracking")
    }

    static func gapAndRecovery() throws {
        let source = document()
        var stitcher = ScrollStitcher()
        _ = try stitcher.append(frame(source, offset: 0))
        let gap = try stitcher.append(frame(source, offset: 800))
        try require(gap == .noOverlap && stitcher.height == 400, "Reject pages without overlap")
        _ = try stitcher.append(frame(source, offset: 150))
        try require(stitcher.height == 550, "Keep the last matched frame for manual recovery")
    }

    @MainActor static func oversizedScrollFindsOverlapByScrollingBack() throws {
        let source = document()
        var stitcher = ScrollStitcher()
        _ = try stitcher.append(frame(source, offset: 0))
        var offset = 900
        var recovery = ScrollCaptureGapRecovery(viewportHeight: 400)
        var found = false
        for _ in 0..<12 {
            let result = try stitcher.append(frame(source, offset: offset))
            if result == .backwards || result == .unchanged ||
                (offset < 400 && result != .noOverlap) {
                found = true
                break
            }
            try require(result == .noOverlap,
                        "An unmatched frame must not be stitched (offset \(offset), \(result))")
            let amount = try { () throws -> Int in
                guard let value = recovery.nextScroll() else { throw CheckFailure(message: "Recovery stopped too early") }
                return value
            }()
            offset = max(0, offset - amount)
        }
        try require(found && recovery.isActive, "Small reverse steps must rediscover the last matched frame")
        recovery.reset()
        let resumed = try stitcher.append(frame(source, offset: offset + 80))
        try require(resumed == .appended(80), "Capture must resume forward from the recovered position")
        let output = try stitcher.result()
        try require(pixels(output) == pixels(frame(source, offset: 0, height: offset + 480)),
                    "Recovery must not duplicate or omit document rows")
    }

    @MainActor static func gapRecoveryHasBoundedSteps() throws {
        var recovery = ScrollCaptureGapRecovery(viewportHeight: 1000, maximumSteps: 6)
        var amounts: [Int] = []
        while let amount = recovery.nextScroll() { amounts.append(amount) }
        try require(amounts == [80, 160, 240, 320, 320, 320],
                    "Recovery must start gently and cap its reverse step")
        try require(!recovery.isActive || recovery.nextScroll() == nil,
                    "Recovery must stop after a bounded number of attempts")
    }

    static func allNoOverlapStillReturnsCurrentFrame() throws {
        let source = document()
        var stitcher = ScrollStitcher()
        _ = try stitcher.append(frame(source, offset: 0))
        let result = try stitcher.append(frame(source, offset: 800))
        try require(result == .noOverlap, "Disjoint frames must be reported without corrupting output")
    }

    static func fixedFooter() throws {
        let source = document()
        let decoration = frame(document(width: source.width, height: 24), offset: 0, height: 24)
        func decorated(_ image: CGImage) -> CGImage {
            let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            context.draw(decoration, in: CGRect(x: 0, y: 0, width: image.width, height: 24))
            return context.makeImage()!
        }
        var stitcher = ScrollStitcher()
        _ = try stitcher.append(decorated(frame(source, offset: 0)))
        _ = try stitcher.append(decorated(frame(source, offset: 130)))
        _ = try stitcher.append(decorated(frame(source, offset: 260)))
        let output = try stitcher.result()
        try require(pixels(output) == pixels(decorated(frame(source, offset: 0, height: 660))),
                    "A fixed footer must appear once, at the final bottom")
    }

    static func limitsAndResize() throws {
        let source = document()
        var stitcher = ScrollStitcher(maximumPixels: 240 * 500, maximumHeight: 500)
        _ = try stitcher.append(frame(source, offset: 0))
        var limited = false
        do { _ = try stitcher.append(frame(source, offset: 200)) } catch ScrollStitchError.limit { limited = true }
        try require(limited && stitcher.height == 400, "Memory limit must preserve partial output")
        var resized = false
        do { _ = try stitcher.append(frame(source, offset: 0, height: 300)) } catch ScrollStitchError.changedSize { resized = true }
        try require(resized, "Display resize must not stitch incompatible frames")
    }

    static func textDocument(edgeOnly: Bool = false) -> CGImage {
        let width = 800, height = 3600
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for row in 0..<90 {
            let string = edgeOnly ? String(format: "%03d", row) :
                String(format: "%03d | %06d | Capture every unique row exactly once.", row, row * row)
            let text = NSAttributedString(string: string, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 18, weight: .regular),
                .foregroundColor: NSColor.black
            ])
            context.textPosition = CGPoint(x: 6, y: height - 30 - row * 40)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        return context.makeImage()!
    }

    static func sparseText() throws {
        for edgeOnly in [false, true] {
            let source = textDocument(edgeOnly: edgeOnly)
            var stitcher = ScrollStitcher()
            var previous = 0
            for offset in [0, 97, 211, 389, 543] {
                let result = try stitcher.append(frame(source, offset: offset, height: 600))
                try require(result == (offset == 0 ? .first : .appended(offset - previous)),
                            "Sparse text must match the actual displacement, including line numbers at the left edge: \(result)")
                previous = offset
            }
            let output = try stitcher.result()
            try require(pixels(output) == pixels(frame(source, offset: 0, height: 1143)),
                        "Repeated text lines must not lose or duplicate rows")
        }
    }

    // Mirrors a Retina capture of a text window: 2x glyphs, alternating row bands and
    // unique line numbers at the left edge, which used to fool the matcher into a
    // periodic alignment and silently drop a band of rows.
    static func retinaTextDocument() -> CGImage {
        let width = 1040, height = 9000, rowHeight = 81
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for row in 0..<(height / rowHeight) {
            if row % 2 == 1 {
                context.setFillColor(CGColor(gray: 0.965, alpha: 1))
                context.fill(CGRect(x: 0, y: height - (row + 1) * rowHeight, width: width, height: rowHeight))
            }
            let string = String(format: "%03d | %06d | Capture each unique row exactly once.", row, row * row)
            let text = NSAttributedString(string: string, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 36, weight: .regular),
                .foregroundColor: NSColor.black
            ])
            context.textPosition = CGPoint(x: 10, y: height - 60 - row * rowHeight)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        return context.makeImage()!
    }

    static func retinaTextKeepsRowsAndRejectsLostOverlap() throws {
        let source = retinaTextDocument()
        var stitcher = ScrollStitcher()
        for (index, offset) in [0, 300, 600, 900].enumerated() {
            let result = try stitcher.append(frame(source, offset: offset, height: 890))
            if index == 0 { try require(result == .first, "First frame must start the stitch") }
            else { try require(result == .appended(300), "Retina text must match a 300px scroll, got \(result)") }
        }
        let output = try stitcher.result()
        try require(pixels(output) == pixels(frame(source, offset: 0, height: 1790)),
                    "A stitched Retina text page must keep every row in order")
        for offset in [1650, 1700, 1750] {
            var lost = ScrollStitcher()
            _ = try lost.append(frame(source, offset: 0, height: 890))
            let result = try lost.append(frame(source, offset: offset, height: 890))
            try require(result == .noOverlap && lost.height == 890,
                        "A scroll that loses all overlap must be rejected instead of shifting by a page period (offset \(offset), got \(result))")
        }
    }

    static func accumulatedPreviewAndNoProgress() async throws {
        let source = textDocument()
        let assembler = ScrollCaptureAssembler()
        _ = try await assembler.append(frame(source, offset: 0, height: 600))
        var rejected = false
        do { _ = try await assembler.result() }
        catch ScrollStitchError.noProgress { rejected = true }
        try require(rejected, "A single frame must not be reported as a successful long screenshot")
        _ = try await assembler.append(frame(source, offset: 211, height: 600))
        let preview = try await assembler.preview(width: 200)
        let full = try await assembler.result()
        try require(full.height == 811 && preview.height == 202,
                    "Preview must contain the accumulated long image rather than the latest frame")
        let previewPixels = [UInt8](pixels(preview))
        try require(stride(from: 3, to: previewPixels.count, by: 4).allSatisfy { previewPixels[$0] == 255 } &&
                    stride(from: 0, to: previewPixels.count, by: 4).contains { previewPixels[$0] < 180 },
                    "Accumulated preview must have visible, opaque text pixels")
    }

    static func systemOverlaysCannotBeCaptureTargets() throws {
        for bundle in ["com.apple.dock", "com.apple.WindowManager", "com.apple.systemuiserver"] {
            try require(!ScrollWindowPolicy.permits(bundleID: bundle, layer: 0),
                        "Transparent system overlays must not replace the intended scrolling window")
        }
        try require(ScrollWindowPolicy.permits(bundleID: "com.apple.TextEdit", layer: 0) &&
                    ScrollWindowPolicy.permits(bundleID: "local.nookbox.scrollfixture", layer: 3),
                    "Normal and floating document windows must be capturable")
        try require(!ScrollWindowPolicy.permits(bundleID: "local.cursor", layer: 0, alpha: 0) &&
                    !ScrollWindowPolicy.permits(bundleID: "local.menu", layer: 101),
                    "Invisible windows and menus must not become capture targets")
    }

    /// Every scroll step must be a complete trackpad-style gesture: a bare
    /// wheel event without phases is ignored by many scroll views.
    static func scrollStepsArePhasedGestures() throws {
        let location = CGPoint(x: 640, y: 480)
        for amount in [-240, -73, 40, 80, -1, 1] {
            let deltas = ScrollGesture.deltas(for: amount)
            try require(deltas.reduce(0, +) == amount, "Step deltas must add up to \(amount)")
            try require(deltas.allSatisfy { $0 != 0 && ($0 < 0) == (amount < 0) },
                        "Step deltas must keep the direction of the step")
            try require(deltas.allSatisfy { abs($0) <= ScrollGesture.chunk },
                        "A step must be split into small deltas for smooth scrolling")
            try require(ScrollGesture.deltas(for: 0).isEmpty && ScrollGesture.events(amount: 0, at: location).isEmpty,
                        "An empty step must not post anything")
            let events = ScrollGesture.events(amount: amount, at: location)
            let phases = events.map { $0.getIntegerValueField(.scrollWheelEventScrollPhase) }
            try require(events.count == deltas.count + 2,
                        "Each step must include began(0), one changed per delta, and ended(0)")
            try require(phases.first == Int64(CGScrollPhase.began.rawValue) &&
                        phases.last == Int64(CGScrollPhase.ended.rawValue) &&
                        !phases.dropFirst().dropLast().isEmpty &&
                        phases.dropFirst().dropLast().allSatisfy { $0 == Int64(CGScrollPhase.changed.rawValue) },
                        "Each step must run began, one or more changed, and ended")
            try require(events.first?.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 0 &&
                        events.last?.getIntegerValueField(.scrollWheelEventPointDeltaAxis1) == 0,
                        "Began and ended boundary events must carry zero displacement")
            let moved = events.dropFirst().dropLast().reduce(0) { $0 + Int($1.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)) }
            try require(moved == amount, "The changed events must move exactly \(amount) points")
            try require(events.allSatisfy { $0.getIntegerValueField(.scrollWheelEventIsContinuous) == 1 &&
                                            $0.location == location &&
                                            $0.flags.isEmpty },
                        "Every event must be a precise, continuous, modifier-free event at the captured area")
        }
        try require(ScrollGesture.deltas(for: -240).count == 6, "A full step stays cheap")
    }

    /// When a scroll step produces no movement, the fallback must switch to
    /// the alternate delivery path on the very first retry and remember the
    /// path that worked once movement resumes.
    static func scrollDeliveryFallbackAlternatesAndResets() throws {
        var fallback = ScrollDeliveryFallback()
        try require(fallback.path == .hid, "Automatic scroll must start on the HID tap")
        try require(fallback.shouldRetryAfterNoMovement() && fallback.path == .pid,
                    "The first unchanged step must switch immediately to pid delivery")
        try require(fallback.shouldRetryAfterNoMovement() && fallback.path == .hid,
                    "A second unchanged step must alternate back to HID")
        try require(fallback.shouldRetryAfterNoMovement() && fallback.path == .pid,
                    "A third unchanged step must alternate to pid")
        try require(!fallback.shouldRetryAfterNoMovement(),
                    "Retries must stop once both delivery paths have been retried")

        fallback.recordProgress()
        try require(fallback.path == .pid && fallback.retries == 0,
                    "Progress must reset retry count while keeping the working delivery path")
        try require(fallback.shouldRetryAfterNoMovement() && fallback.path == .hid,
                    "After progress on pid, the next unchanged step must switch immediately to HID")
    }

    /// Fast mouse-wheel/trackpad scrolling triggers macOS's overlay scrollbar
    /// along the right edge (which moves downward while page content moves up)
    /// and can jump up to ~88% of the viewport height. The stitcher must still
    /// find the exact displacement without losing overlap.
    static func fastScrollWithOverlayScrollbarAndLargeJump() throws {
        let source = retinaTextDocument()
        let viewportHeight = 1000
        func withMovingScrollbar(_ image: CGImage, thumbTop: Int) -> CGImage {
            let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            ctx.setFillColor(CGColor(gray: 0.35, alpha: 0.85))
            // Overlay scrollbar on the right edge (drawn in CG bottom-left coordinates).
            let barHeight = 220
            ctx.fill(CGRect(x: image.width - 28, y: image.height - thumbTop - barHeight, width: 16, height: barHeight))
            return ctx.makeImage()!
        }

        var stitcher = ScrollStitcher()
        let offsets = [0, 320, 1180, 1980] // includes an 860px (86%) fast jump
        for (index, offset) in offsets.enumerated() {
            let raw = frame(source, offset: offset, height: viewportHeight)
            let decorated = withMovingScrollbar(raw, thumbTop: 40 + index * 180)
            let result = try stitcher.append(decorated)
            if index == 0 {
                try require(result == .first, "First frame must start the stitch")
            } else {
                let expected = offset - offsets[index - 1]
                try require(result == .appended(expected),
                            "Fast scroll with overlay scrollbar must match displacement \(expected), got \(result)")
            }
        }
        try require(stitcher.height == 2980, "Total stitched height must reflect every fast scroll jump")
    }

    /// When a rapid scroll burst fills the stream buffer, interior decimation
    /// must preserve both the earliest bridge frame and the latest frame in
    /// order so the stitcher never jumps across an unbridged gap.
    static func frameBufferPreservesBridgeWhenSaturated() throws {
        var buffer = ScrollFrameBuffer<Int>(capacity: 6)
        for frame in 0..<12 { buffer.push(frame) }
        try require(buffer.count == 6, "Buffer must enforce its bounded capacity")
        let drained = buffer.drainAll()
        try require(buffer.isEmpty, "drainAll must empty the buffer")
        try require(drained.first == 0 && drained.last == 11,
                    "Buffer must keep both the oldest bridge frame and the newest frame, got \(drained)")
        try require(zip(drained, drained.dropFirst()).allSatisfy { $0 < $1 },
                    "Decimated frames must stay strictly ordered, got \(drained)")
    }

    static func remoteDesktopPolicyAndEvents() throws {
        for bundle in [
            "com.microsoft.rdc.macos",
            "com.microsoft.rdc.osx.beta",
            "com.youqu.todesk.mac",
            "com.netease.uuremote",
            "com.apple.screensharing",
            "com.parsec.mac",
            "com.carriez.rustdesk"
        ] {
            try require(ScrollRemoteAppPolicy.isRemoteDesktop(bundleID: bundle),
                        "Expected \(bundle) to be recognized as a remote desktop client")
        }
        try require(ScrollRemoteAppPolicy.isRemoteDesktop(bundleID: "com.example.unknown", appName: "Windows App"),
                    "App name fallback should recognize Windows App")
        for localBundle in ["com.apple.Safari", "com.google.Chrome", "com.apple.TextEdit", "com.microsoft.VSCode"] {
            try require(!ScrollRemoteAppPolicy.isRemoteDesktop(bundleID: localBundle),
                        "Local app \(localBundle) must not be misclassified as remote desktop")
        }

        let location = CGPoint(x: 640, y: 480)
        try require(ScrollGesture.notches(forPixels: 0) == 0, "Zero pixels must map to zero notches")
        try require(ScrollGesture.notches(forPixels: -180) == -2, "Auto remote step should map to -2 notches")
        try require(ScrollGesture.notches(forPixels: 80, maximumNotches: 2) == 1, "Small recovery step should map to +1 notch")
        try require(ScrollGesture.discreteEvents(notches: 0, at: location).isEmpty, "Zero notches must post no events")
        let down = ScrollGesture.discreteEvents(notches: -2, at: location)
        try require(down.count == 2, "Discrete -2 notches must produce 2 single-tick events")
        try require(down.allSatisfy {
            $0.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 &&
            $0.getIntegerValueField(.scrollWheelEventScrollPhase) == 0 &&
            $0.getIntegerValueField(.scrollWheelEventDeltaAxis1) == -1 &&
            $0.location == location &&
            $0.flags.isEmpty
        }, "Discrete wheel events must be non-continuous, phase-less line ticks")

        var remoteFallback = ScrollDeliveryFallback(remoteDesktop: true)
        try require(remoteFallback.path == .hid && remoteFallback.mode == .discreteLine,
                    "Remote desktop scroll must start with HID discrete line ticks")
        try require(remoteFallback.shouldRetryAfterNoMovement() &&
                    remoteFallback.path == .hid && remoteFallback.mode == .continuousPixel,
                    "First remote retry should try HID continuous pixel mode")
        try require(remoteFallback.shouldRetryAfterNoMovement() &&
                    remoteFallback.path == .pid && remoteFallback.mode == .discreteLine,
                    "Second remote retry should try PID discrete line mode")
        try require(remoteFallback.shouldRetryAfterNoMovement() &&
                    remoteFallback.path == .pid && remoteFallback.mode == .continuousPixel,
                    "Third remote retry should try PID continuous pixel mode")
        try require(!remoteFallback.shouldRetryAfterNoMovement(),
                    "Remote retry budget must terminate cleanly")
        remoteFallback.recordProgress()
        try require(remoteFallback.path == .pid && remoteFallback.mode == .continuousPixel && remoteFallback.retries == 0,
                    "Progress must remember the working remote delivery path and mode")
    }

    /// Simulates Windows App / RDP H.264 compression noise, chroma ringing,
    /// a baked-in remote mouse cursor, a moving scrollbar, and a flickering
    /// fixed status bar footer.
    static func remoteDesktopLossyCodecAndCursor() throws {
        let source = retinaTextDocument()
        let viewportHeight = 1000
        let footer = frame(document(width: source.width, height: 28), offset: 0, height: 28)

        func applyRemoteArtifacts(_ raw: CGImage, stepIndex: Int, noiseSeed: Int? = nil) -> CGImage {
            let seed = noiseSeed ?? stepIndex
            let w = raw.width, h = raw.height
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(raw, in: CGRect(x: 0, y: 0, width: w, height: h))
            // Fixed footer (status bar) at the bottom.
            ctx.draw(footer, in: CGRect(x: 0, y: 0, width: w, height: 28))
            // Moving remote scrollbar thumb on the right edge.
            ctx.setFillColor(CGColor(gray: 0.45, alpha: 0.9))
            ctx.fill(CGRect(x: w - 34, y: h - 220 - stepIndex * 140, width: 22, height: 180))
            // Baked-in remote mouse cursor sitting at a fixed screen spot over text.
            ctx.setFillColor(CGColor(gray: 0.05, alpha: 1))
            ctx.fill(CGRect(x: 420, y: h - 520, width: 18, height: 26))

            guard let data = ctx.data else { return ctx.makeImage()! }
            let buf = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
            // Deterministic lossy codec shimmer (±7..±11 around glyphs & mild ±3 on flats).
            for y in 0..<h {
                let rowBias = ((y &* 2654435761 &+ seed &* 97) % 13) - 6
                for x in 0..<w {
                    let i = (y * w + x) * 4
                    let luma = Int(buf[i])
                    let delta: Int
                    if luma < 220 {
                        // Text/edge ringing: stronger per-frame difference.
                        delta = (((x &* 17 &+ y &* 31 &+ seed &* 19) % 21) - 10)
                    } else {
                        // Mild flat-area quantization noise.
                        delta = (rowBias / 3)
                    }
                    let v = UInt8(max(0, min(255, luma + delta)))
                    buf[i] = v
                    buf[i + 1] = v
                    buf[i + 2] = v
                }
            }
            return ctx.makeImage()!
        }

        var remoteStitcher = ScrollStitcher()
        remoteStitcher.remoteDesktopMode = true
        let offsets = [0, 260, 560, 860]
        for (index, offset) in offsets.enumerated() {
            let noisy = applyRemoteArtifacts(frame(source, offset: offset, height: viewportHeight), stepIndex: index)
            let result = try remoteStitcher.append(noisy)
            if index == 0 {
                try require(result == .first, "First remote frame must start the stitch")
            } else {
                let expected = offset - offsets[index - 1]
                try require(result == .appended(expected),
                            "Remote desktop lossy frame at offset \(offset) must match exact shift \(expected), got \(result)")
            }
        }
        try require(remoteStitcher.height == 1860,
                    "Remote desktop stitch height must match total scroll with fixed footer appearing once, got \(remoteStitcher.height)")

        // Static frame with pure codec shimmer must be treated as unchanged, not noOverlap.
        let staticFrame = applyRemoteArtifacts(frame(source, offset: 860, height: viewportHeight), stepIndex: 3, noiseSeed: 99)
        let unchanged = try remoteStitcher.append(staticFrame)
        try require(unchanged == .unchanged,
                    "Static remote frame with codec shimmer must be unchanged, got \(unchanged)")

        // Disjoint frames on periodic Retina text must still be rejected in remote mode.
        for badOffset in [1650, 1700, 1750] {
            var disjoint = ScrollStitcher()
            disjoint.remoteDesktopMode = true
            _ = try disjoint.append(applyRemoteArtifacts(frame(source, offset: 0, height: 890), stepIndex: 0))
            let lost = try disjoint.append(applyRemoteArtifacts(frame(source, offset: badOffset, height: 890), stepIndex: 1))
            try require(lost == .noOverlap && disjoint.height == 890,
                        "Remote mode must still reject disjoint periodic frames at \(badOffset), got \(lost)")
        }
    }

    /// Simulates a slow manual scroll where the user accidentally included a
    /// thin 5px static bottom border/shadow (too small for `fixedFooter`) and
    /// a pinned 100px top header inside the selection. Previously the
    /// bottom-anchored `trailingRun` aborted at row 3 and reported `.noOverlap`
    /// even for tiny slow scrolls.
    static func slowScrollWithFixedHeaderAndThinBottomBorder() throws {
        let source = retinaTextDocument()
        let viewportHeight = 1000
        let headerHeight = 110
        let header = frame(document(width: source.width, height: headerHeight), offset: 0, height: headerHeight)

        func decorate(_ raw: CGImage, borderGray: CGFloat) -> CGImage {
            let w = raw.width, h = raw.height
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(raw, in: CGRect(x: 0, y: 0, width: w, height: h))
            // Fixed header at top (CG y is bottom-up).
            ctx.draw(header, in: CGRect(x: 0, y: h - headerHeight, width: w, height: headerHeight))
            // Thin 5px bottom border/shadow that fluctuates slightly across frames.
            ctx.setFillColor(CGColor(gray: borderGray, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: 5))
            return ctx.makeImage()!
        }

        // Local mode: verify pixel-exact stitching AND that the flashing 5px border
        // appears ONLY once at the final bottom (never stamped between frames).
        var local = ScrollStitcher()
        let offsets = [0, 48, 120, 210]
        for (index, offset) in offsets.enumerated() {
            let decorated = decorate(frame(source, offset: offset, height: viewportHeight),
                                     borderGray: index % 2 == 0 ? 0.25 : 0.72)
            let result = try local.append(decorated)
            if index == 0 {
                try require(result == .first, "First frame must start the stitch")
            } else {
                let expected = offset - offsets[index - 1]
                try require(result == .appended(expected),
                            "Slow local scroll with header+border must match \(expected), got \(result)")
            }
        }
        let localOutput = try local.result()
        let expectedLocal = decorate(frame(source, offset: 0, height: viewportHeight + 210), borderGray: 0.72)
        try require(pixels(localOutput) == pixels(expectedLocal),
                    "Flashing thin bottom border must appear only once at the bottom without eating scrolling rows")

        // Remote desktop mode with fixed header (> 10% of selection!) + thin border + codec noise
        var remote = ScrollStitcher()
        remote.remoteDesktopMode = true
        for (index, offset) in offsets.enumerated() {
            let base = decorate(frame(source, offset: offset, height: viewportHeight),
                                borderGray: index % 2 == 0 ? 0.2 : 0.8)
            let w = base.width, h = base.height
            let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))
            let buf = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
            for y in 0..<h {
                for x in 0..<w {
                    let i = (y * w + x) * 4
                    let luma = Int(buf[i])
                    let delta = luma < 220 ? (((x &* 13 &+ y &* 29 &+ index &* 17) % 17) - 8) : 0
                    let v = UInt8(max(0, min(255, luma + delta)))
                    buf[i] = v; buf[i + 1] = v; buf[i + 2] = v
                }
            }
            let result = try remote.append(ctx.makeImage()!)
            if index == 0 {
                try require(result == .first, "First remote frame must start the stitch")
            } else {
                let expected = offset - offsets[index - 1]
                try require(result == .appended(expected),
                            "Slow remote scroll with fixed header (>10%) must match \(expected), got \(result)")
            }
        }
    }

    /// Mirrors the real-world Chrome DevTools mobile capture reported by the user:
    /// 393px wide white form page with flat left/right gray-blue gutters, a fixed
    /// top header, a 1px gray bottom border + 6px flat gray-blue bottom gutter
    /// (zero horizontal texture), and slow scrolling steps including shifts
    /// smaller than the bottom gutter height.
    static func chromeDevToolsFlatBottomGutterAppearsOnlyOnce() throws {
        let width = 393, totalHeight = 2400, viewportHeight = 680
        let sideGutter = 8, headerHeight = 48, topGutter = 4, bottomBorder = 1, bottomGutter = 6
        let fullCtx = CGContext(data: nil, width: width, height: totalHeight, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        fullCtx.setFillColor(CGColor(red: 227/255, green: 228/255, blue: 237/255, alpha: 1))
        fullCtx.fill(CGRect(x: 0, y: 0, width: width, height: totalHeight))
        fullCtx.setFillColor(CGColor(gray: 1, alpha: 1))
        fullCtx.fill(CGRect(x: sideGutter, y: 0, width: width - sideGutter * 2, height: totalHeight))
        for row in 0..<(totalHeight / 42) {
            let line = NSAttributedString(string: String(format: "Item %02d  电话: 1564215%04d  地址: 郑州市", row, row * 37),
                                          attributes: [
                                            .font: NSFont.systemFont(ofSize: 15, weight: .regular),
                                            .foregroundColor: NSColor(white: 0.15, alpha: 1)
                                          ])
            fullCtx.textPosition = CGPoint(x: sideGutter + 16, y: totalHeight - 28 - row * 42)
            CTLineDraw(CTLineCreateWithAttributedString(line), fullCtx)
            fullCtx.setFillColor(CGColor(red: 215/255, green: 220/255, blue: 230/255, alpha: 1))
            fullCtx.fill(CGRect(x: sideGutter + 16, y: totalHeight - 36 - row * 42, width: width - (sideGutter + 16) * 2, height: 1))
        }
        let source = fullCtx.makeImage()!

        func decorateFrame(_ raw: CGImage) -> CGImage {
            let h = raw.height
            let ctx = CGContext(data: nil, width: width, height: h, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(raw, in: CGRect(x: 0, y: 0, width: width, height: h))
            // Fixed top header + 4px top DevTools gutter (CG y is bottom-up).
            ctx.setFillColor(CGColor(gray: 1, alpha: 1))
            ctx.fill(CGRect(x: sideGutter, y: h - topGutter - headerHeight, width: width - sideGutter * 2, height: headerHeight))
            let title = NSAttributedString(string: "合同详情", attributes: [
                .font: NSFont.systemFont(ofSize: 17, weight: .semibold),
                .foregroundColor: NSColor.black
            ])
            ctx.textPosition = CGPoint(x: width / 2 - 34, y: h - topGutter - 30)
            CTLineDraw(CTLineCreateWithAttributedString(title), ctx)
            ctx.setFillColor(CGColor(red: 227/255, green: 228/255, blue: 237/255, alpha: 1))
            ctx.fill(CGRect(x: 0, y: h - topGutter, width: width, height: topGutter))
            // 1px frame border + 6px flat gray-blue bottom gutter.
            ctx.setFillColor(CGColor(red: 220/255, green: 220/255, blue: 225/255, alpha: 1))
            ctx.fill(CGRect(x: 0, y: bottomGutter, width: width, height: bottomBorder))
            ctx.setFillColor(CGColor(red: 227/255, green: 228/255, blue: 237/255, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: bottomGutter))
            return ctx.makeImage()!
        }

        // Includes tiny shifts (3, 4, 5, 6) smaller than the 7px bottom border+gutter!
        let offsets = [0, 60, 120, 138, 142, 145, 150, 156, 200, 265, 269, 274, 340, 410]
        var stitcher = ScrollStitcher()
        for (index, offset) in offsets.enumerated() {
            let result = try stitcher.append(decorateFrame(frame(source, offset: offset, height: viewportHeight)))
            if index == 0 {
                try require(result == .first, "First frame must start the stitch")
            } else {
                let expected = offset - offsets[index - 1]
                try require(result == .appended(expected),
                            "DevTools slow scroll at offset \(offset) must match \(expected), got \(result)")
            }
        }
        let output = try stitcher.result()
        let finalOffset = offsets.last!
        let expectedOutput = decorateFrame(frame(source, offset: 0, height: viewportHeight + finalOffset))
        try require(pixels(output) == pixels(expectedOutput),
                    "Chrome DevTools flat bottom gutter must appear only once at the final bottom with zero seams or lost text")
    }

    static func singlePixelSlowScrollDoesNotReportNoOverlap() throws {
        let source = retinaTextDocument()
        var stitcher = ScrollStitcher()
        _ = try stitcher.append(frame(source, offset: 0, height: 800))
        let tiny = try stitcher.append(frame(source, offset: 1, height: 800))
        try require(tiny == .unchanged,
                    "A 1px slow scroll step must wait (.unchanged) instead of flashing .noOverlap, got \(tiny)")
        let next = try stitcher.append(frame(source, offset: 6, height: 800))
        try require(next == .appended(6), "Resuming past 1px must stitch the full displacement cleanly, got \(next)")
        let output = try stitcher.result()
        try require(pixels(output) == pixels(frame(source, offset: 0, height: 806)),
                    "1px deceleration + resume must preserve every pixel")
    }

    static func flatSolidFooterAndWhiteGap() throws {
        let width = 400, totalHeight = 1600, viewportHeight = 600
        let fullCtx = CGContext(data: nil, width: width, height: totalHeight, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        fullCtx.setFillColor(CGColor(gray: 1, alpha: 1))
        fullCtx.fill(CGRect(x: 0, y: 0, width: width, height: totalHeight))
        for row in 0..<20 {
            if row == 12 || row == 13 { continue } // leave a pure white scrolling gap
            let line = NSAttributedString(string: String(format: "Row %02d  flat-footer regression check %04d", row, row * 19),
                                          attributes: [
                                            .font: NSFont.monospacedSystemFont(ofSize: 16, weight: .regular),
                                            .foregroundColor: NSColor.black
                                          ])
            fullCtx.textPosition = CGPoint(x: 16, y: totalHeight - 36 - row * 50)
            CTLineDraw(CTLineCreateWithAttributedString(line), fullCtx)
        }
        let source = fullCtx.makeImage()!
        func withFlatFooter(_ raw: CGImage) -> CGImage {
            let ctx = CGContext(data: nil, width: width, height: raw.height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(raw, in: CGRect(x: 0, y: 0, width: width, height: raw.height))
            // Completely flat 36px solid light-gray footer (zero texture).
            ctx.setFillColor(CGColor(gray: 0.92, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: 36))
            return ctx.makeImage()!
        }

        var stitcher = ScrollStitcher()
        let offsets = [0, 80, 190, 310, 420]
        for (index, offset) in offsets.enumerated() {
            let result = try stitcher.append(withFlatFooter(frame(source, offset: offset, height: viewportHeight)))
            if index == 0 { try require(result == .first, "First frame must start the stitch") }
            else {
                let expected = offset - offsets[index - 1]
                try require(result == .appended(expected),
                            "Flat solid footer must match \(expected), got \(result)")
            }
        }
        let output = try stitcher.result()
        let expected = withFlatFooter(frame(source, offset: 0, height: viewportHeight + offsets.last!))
        try require(pixels(output) == pixels(expected),
                    "Flat solid footer must appear once and scrolling white gaps must stay intact")
    }

    @MainActor static func holdToScroll() throws {
        let key = ScrollCaptureHoldKey()
        let s = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(kVK_ANSI_S), keyDown: true)!
        s.flags = []
        try require(key.consume(.keyDown, s) && key.holdingS, "Press S to start scrolling")
        try require(key.consume(.keyUp, s) && !key.holdingS, "Release S to stop scrolling")
        _ = key.consume(.keyDown, s)
        key.checkFocus(false)
        s.setIntegerValueField(.keyboardEventAutorepeat, value: 1)
        try require(key.consume(.keyDown, s) && !key.holdingS, "Repeat must not resume after losing focus")
        s.setIntegerValueField(.keyboardEventAutorepeat, value: 0)
        s.flags = .maskCommand
        try require(!key.consume(.keyDown, s) && !key.holdingS, "Pass Command-S through")
        s.flags = []
        _ = key.consume(.keyDown, s)
        key.remove()
        try require(!key.holdingS && !key.available, "Finishing a capture releases the key")
    }

    static func main() async {
        let checks: [(String, () async throws -> Void)] = [
            ("hold_S_release_focus_and_command_shortcuts", holdToScroll),
            ("exact_overlap_and_lossless_pixel_composition", exactComposition),
            ("duplicate_end_and_backward_scroll_recovery", duplicateAndReverse),
            ("missing_overlap_is_rejected_and_recoverable", gapAndRecovery),
            ("oversized_scroll_finds_overlap_by_scrolling_back", oversizedScrollFindsOverlapByScrollingBack),
            ("gap_recovery_has_bounded_steps", gapRecoveryHasBoundedSteps),
            ("all_no_overlap_still_returns_current_frame", allNoOverlapStillReturnsCurrentFrame),
            ("fixed_footer_appears_only_once", fixedFooter),
            ("size_and_memory_limits_preserve_partial_capture", limitsAndResize),
            ("sparse_repeated_text_and_edge_line_numbers", sparseText),
            ("retina_text_keeps_rows_and_rejects_lost_overlap", retinaTextKeepsRowsAndRejectsLostOverlap),
            ("accumulated_preview_and_no_progress_error", accumulatedPreviewAndNoProgress),
            ("scroll_steps_are_phased_gestures", scrollStepsArePhasedGestures),
            ("scroll_delivery_fallback_alternates_and_resets", scrollDeliveryFallbackAlternatesAndResets),
            ("fast_scroll_with_overlay_scrollbar_and_large_jump", fastScrollWithOverlayScrollbarAndLargeJump),
            ("frame_buffer_preserves_bridge_when_saturated", frameBufferPreservesBridgeWhenSaturated),
            ("remote_desktop_policy_and_discrete_events", remoteDesktopPolicyAndEvents),
            ("remote_desktop_lossy_codec_and_cursor", remoteDesktopLossyCodecAndCursor),
            ("slow_scroll_with_fixed_header_and_thin_bottom_border", slowScrollWithFixedHeaderAndThinBottomBorder),
            ("chrome_devtools_flat_bottom_gutter_appears_only_once", chromeDevToolsFlatBottomGutterAppearsOnlyOnce),
            ("single_pixel_slow_scroll_does_not_report_no_overlap", singlePixelSlowScrollDoesNotReportNoOverlap),
            ("flat_solid_footer_and_white_gap", flatSolidFooterAndWhiteGap),
            ("dock_stage_manager_and_invisible_windows_are_excluded", systemOverlaysCannotBeCaptureTargets)
        ]
        var failures = 0
        for (name, run) in checks {
            do { try await run(); print("PASS \(name)") }
            catch { failures += 1; print("FAIL \(name): \(error.localizedDescription)") }
        }
        print("\(checks.count - failures)/\(checks.count) scroll capture checks passed")
        exit(failures == 0 ? 0 : 1)
    }
}

import AppKit
import Combine
import ScreenCaptureKit
import SwiftUI

struct ScrollCaptureTarget {
    let windowID: CGWindowID
    let processID: pid_t
    let bounds: CGRect

    static func at(_ point: CGPoint, covering region: CGRect,
                   excludingWindowIDs: Set<CGWindowID> = []) -> Self? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var best: (layer: Int, target: Self)?
        for window in windows {
            guard let layer = window[kCGWindowLayer as String] as? Int,
                  let process = window[kCGWindowOwnerPID as String] as? Int32,
                  let number = window[kCGWindowNumber as String] as? UInt32,
                  !excludingWindowIDs.contains(number),
                  process != ownPID || layer == 0,
                  ScrollWindowPolicy.permits(bundleID: NSRunningApplication(processIdentifier: process)?.bundleIdentifier,
                                             layer: layer, alpha: window[kCGWindowAlpha as String] as? Double ?? 1),
                  let value = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: value),
                  bounds.contains(point),
                  bounds.intersection(region).width * bounds.intersection(region).height >= region.width * region.height * 0.6
            else { continue }
            // List order is not reliable once floating panels are involved: a layer 0 window
            // behind the selection could otherwise win over the floating window on top of it.
            if let best, layer <= best.layer { continue }
            best = (layer, Self(windowID: number, processID: process, bounds: bounds))
        }
        return best?.target
    }
}

@MainActor
final class ScrollCaptureController: ObservableObject {
    let mode: ScrollCaptureMode
    @Published private(set) var status = "正在准备画面…"
    @Published private(set) var dimensions = ""
    @Published private(set) var frames = 0
    @Published private(set) var paused = false
    @Published private(set) var finishing = false
    @Published private(set) var preview: NSImage?
    @Published private(set) var sourceApplication = ""
    var onComplete: ((NSImage) -> Void)?
    var onCancel: (() -> Void)?
    var onError: ((Error) -> Void)?
    private var task: Task<Void, Never>?
    private var assembler = ScrollCaptureAssembler()
    private var cancelled = false
    private var finishRequested = false
    private var filter: SCContentFilter?
    private var configuration: SCStreamConfiguration?
    private var windowCrop = CGRect.zero
    private var outputSize = CGSize.zero
    private var scrollPoint = CGPoint.zero
    private var clampedToWindow = false
    private var lastCandidate: ScrollFrameSample?
    private let holdKey = ScrollCaptureHoldKey()

    init(mode: ScrollCaptureMode) { self.mode = mode }

    func start(screen: NSScreen, local: CGRect, global: CGRect,
               excludingWindowIDs: Set<CGWindowID> = []) {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let cursor = CGPoint(x: global.midX, y: primaryTop - global.midY)
        let captureBounds = CGRect(x: global.minX, y: primaryTop - global.maxY, width: global.width, height: global.height)
        let target = ScrollCaptureTarget.at(cursor, covering: captureBounds, excludingWindowIDs: excludingWindowIDs)
        if mode == .manual, let target { holdKey.install(for: target.processID) }
        task = Task {
            defer { holdKey.remove() }
            do {
                guard local.width >= 80, local.height >= 120 else { throw CaptureFailure.invalidSelection }
                guard let target else { throw ScrollStitchError.targetUnavailable }
                // A selection may straddle windows; keep the part that actually belongs to the
                // scrolling window instead of failing with a confusing "not on this display" error.
                let visibleBounds = captureBounds.intersection(target.bounds)
                guard !visibleBounds.isNull,
                      visibleBounds.width >= captureBounds.width * 0.5,
                      visibleBounds.height >= captureBounds.height * 0.5 else {
                    throw CaptureFailure.selectionSpansWindows
                }
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
                try Task.checkCancellation()
                guard let window = content.windows.first(where: { $0.windowID == target.windowID }) else {
                    throw ScrollStitchError.targetUnavailable
                }
                sourceApplication = window.owningApplication?.applicationName ?? "选中的窗口"
                // Capture the target window independently so floating controls and app switching cannot interrupt stitching.
                let filter = SCContentFilter(desktopIndependentWindow: window)
                let scale = CGFloat(filter.pointPixelScale)
                let size = window.frame.size
                let crop = visibleBounds.offsetBy(dx: -target.bounds.minX, dy: -target.bounds.minY)
                guard crop.minX >= -1, crop.minY >= -1, crop.maxX <= size.width + 1,
                      crop.maxY <= size.height + 1 else { throw CaptureFailure.selectionSpansWindows }
                let config = SCStreamConfiguration()
                config.width = Int(size.width * scale)
                config.height = Int(size.height * scale)
                config.ignoreShadowsSingleWindow = true
                config.showsCursor = false
                config.capturesAudio = false
                clampedToWindow = visibleBounds != captureBounds
                outputSize = visibleBounds.size
                scrollPoint = CGPoint(x: visibleBounds.midX, y: visibleBounds.midY)
                windowCrop = CGRect(x: crop.minX * scale, y: crop.minY * scale,
                                    width: crop.width * scale, height: crop.height * scale).integral
                self.filter = filter
                self.configuration = config
                NSRunningApplication(processIdentifier: target.processID)?.activate(options: [])
                try await Task.sleep(for: .milliseconds(250))
                let first = try await capture()
                preview = NSImage(cgImage: first, size: outputSize)
                _ = try await accept(first)
                lastCandidate = try ScrollFrameSample(first)
                let started = Date()
                var unchangedSteps = 0
                var gapRecovery = ScrollCaptureGapRecovery(viewportHeight: local.height)
                var recoveringGap = false

                // The controller is main-actor; read the point here so the
                // nested functions do not touch isolated state.
                let scrollLocation = scrollPoint
                var delivery = ScrollDeliveryFallback()
                var needsPointerPlacement = mode == .automatic
                var wasPaused = false
                func post(_ event: CGEvent, to target: ScrollCaptureTarget) {
                    switch delivery.path {
                    case .hid: event.post(tap: .cghidEventTap)
                    case .pid: event.postToPid(target.processID)
                    }
                }
                // One scroll step, delivered as a short trackpad-style gesture:
                // a bare wheel event without phases is ignored by many scroll
                // views, and Electron apps drop events posted to their pid.
                func scroll(_ amount: Int, to target: ScrollCaptureTarget) async throws {
                    let events = ScrollGesture.events(amount: amount, at: scrollLocation)
                    guard !events.isEmpty else { throw ScrollStitchError.invalidImage }
                    for (index, event) in events.enumerated() {
                        post(event, to: target)
                        if index < events.count - 1 {
                            try await Task.sleep(for: .milliseconds(ScrollGesture.spacingMilliseconds))
                        }
                    }
                }

                while !finishRequested {
                    try Task.checkCancellation()
                    if Date().timeIntervalSince(started) > 300 {
                        status = "已达到 5 分钟，正在生成长图"
                        break
                    }
                    let targetIsFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processID
                    holdKey.checkFocus(targetIsFront)
                    let heldScroll = mode == .manual && holdKey.holdingS
                    let shouldRecover = recoveringGap && (mode == .automatic || heldScroll)
                    if shouldRecover {
                        guard targetIsFront else {
                            status = "请切回选中的窗口，将继续找回接点"
                            try await Task.sleep(for: .milliseconds(250))
                            continue
                        }
                        guard CGPreflightPostEventAccess() else {
                            recoveringGap = false
                            gapRecovery.reset()
                            if heldScroll {
                                holdKey.stopUntilNextPress()
                                status = "请向上滚回一点再继续"
                            } else {
                                paused = true
                                status = "自动回滚权限不可用，可结束保存或改用手动长截图"
                            }
                            continue
                        }
                        guard let amount = gapRecovery.nextScroll() else {
                            recoveringGap = false
                            gapRecovery.reset()
                            if mode == .automatic {
                                paused = true
                                status = "仍未找到接点，请向上滚动后点击继续，或完成保存"
                            } else {
                                holdKey.stopUntilNextPress()
                                status = "请向上滚回一点，再按住 S 继续"
                            }
                            continue
                        }
                        status = "滚动过快，正在小步回滚找回接点"
                        try await scroll(amount, to: target)
                        try await Task.sleep(for: .milliseconds(350))
                    } else if mode == .automatic || heldScroll {
                        if paused {
                            wasPaused = true
                            try await Task.sleep(for: .milliseconds(150))
                            continue
                        }
                        if wasPaused {
                            wasPaused = false
                            if mode == .automatic { needsPointerPlacement = true }
                        }
                        guard targetIsFront else {
                            status = "请切回选中的窗口，自动滚动将继续"
                            try await Task.sleep(for: .milliseconds(250))
                            continue
                        }
                        guard CGPreflightPostEventAccess() else {
                            if heldScroll {
                                holdKey.remove()
                                status = "向下缓慢滚动，完成后点击完成"
                            } else {
                                paused = true
                                status = "自动滚动权限不可用，可结束保存或改用手动长截图"
                            }
                            continue
                        }
                        if needsPointerPlacement {
                            needsPointerPlacement = false
                            ScrollGesture.movePointerInto(visibleBounds, target: scrollLocation)
                        }
                        try await scroll(-Int(min(240, local.height * 0.25)), to: target)
                        try await Task.sleep(for: .milliseconds(350))
                    } else {
                        try await Task.sleep(for: .milliseconds(160))
                    }
                    if finishRequested { break }
                    let frame = try await capture()
                    let sample = try ScrollFrameSample(frame)
                    if mode == .manual || recoveringGap {
                        let result = try await accept(frame)
                        switch result {
                        case .appended, .unchanged, .backwards:
                            if recoveringGap {
                                recoveringGap = false
                                gapRecovery.reset()
                                unchangedSteps = 0
                                status = mode == .automatic ? "已找回接点，继续自动滚动" :
                                    "已找回接点，继续向下滚动"
                            }
                        case .noOverlap:
                            recoveringGap = true
                        case .first:
                            break
                        }
                        self.lastCandidate = sample
                        continue
                    }
                    if let lastCandidate, sample.distance(to: lastCandidate) > 1.3 {
                        self.lastCandidate = sample
                        var stable = false
                        for _ in 0..<12 {
                            try await Task.sleep(for: .milliseconds(130))
                            let next = try await capture()
                            let nextSample = try ScrollFrameSample(next)
                            if let candidate = self.lastCandidate, candidate.distance(to: nextSample) < 1.3 {
                                let result = try await accept(next)
                                if result == .noOverlap { recoveringGap = true }
                                unchangedSteps = result == .unchanged ? unchangedSteps + 1 : 0
                                stable = true
                                break
                            }
                            self.lastCandidate = nextSample
                        }
                        if !stable {
                            paused = true
                            status = "画面仍在变化，暂停后点击继续"
                        }
                    } else {
                        self.lastCandidate = sample
                        let result = try await accept(frame)
                        if result == .noOverlap { recoveringGap = true }
                        unchangedSteps = result == .unchanged ? unchangedSteps + 1 : 0
                    }
                    // A step that changed nothing was either dropped by the app
                    // or the page is at its end. Immediately try the alternate
                    // event path before reporting the bottom, so an ignored
                    // path does not end the capture early.
                    if unchangedSteps == 0 {
                        delivery.recordProgress()
                    } else if mode == .automatic, !recoveringGap, targetIsFront, CGPreflightPostEventAccess(),
                              delivery.shouldRetryAfterNoMovement() {
                        status = "页面没有滚动，正在重试…"
                    } else if mode == .automatic && unchangedSteps >= 3 {
                        status = "已到达页面底部"
                        break
                    }
                }
                try Task.checkCancellation()
                if finishRequested {
                    var previous = try await capture()
                    for _ in 0..<8 {
                        try await Task.sleep(for: .milliseconds(130))
                        let final = try await capture()
                        if try ScrollFrameSample(previous).distance(to: ScrollFrameSample(final)) < 1.3 {
                            _ = try await accept(final)
                            break
                        }
                        previous = final
                    }
                }
                finishing = true
                let image = try await assembler.result()
                try Task.checkCancellation()
                self.task = nil
                let resultSize = CGSize(width: outputSize.width,
                                        height: CGFloat(image.height) * outputSize.width / CGFloat(image.width))
                onComplete?(NSImage(cgImage: image, size: resultSize))
            } catch is CancellationError {
                return
            } catch ScrollStitchError.limit {
                do {
                    let image = try await assembler.result()
                    guard !cancelled else { return }
                    self.task = nil
                    onComplete?(NSImage(cgImage: image, size: .zero))
                } catch {
                    guard !cancelled else { return }
                    self.task = nil
                    onError?(error)
                }
            } catch {
                guard !cancelled else { return }
                self.task = nil
                onError?(error)
            }
        }
    }

    func finish() {
        guard !finishing else { return }
        finishing = true
        finishRequested = true
        holdKey.remove()
        status = "正在生成长图…"
    }

    func cancel() {
        guard !cancelled else { return }
        cancelled = true
        holdKey.remove()
        task?.cancel()
        task = nil
        onCancel?()
    }

    func togglePause() {
        guard mode == .automatic, !finishing else { return }
        paused.toggle()
        status = paused ? "已暂停，可以调整页面后继续" : "正在自动滚动…"
    }

    private func capture() async throws -> CGImage {
        guard let filter, let configuration else { throw ScrollStitchError.noImage }
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        try Task.checkCancellation()
        guard let cropped = image.cropping(to: windowCrop) else { throw ScrollStitchError.invalidImage }
        return cropped
    }

    private func accept(_ frame: CGImage) async throws -> ScrollAppendResult {
        let (result, width, height, count) = try await assembler.append(frame)
        try Task.checkCancellation()
        dimensions = "\(width) × \(height)"
        // Drawing the accumulated preview costs more as the page grows, so it is
        // throttled while scrolling and always refreshed once at the end.
        if count > frames { needsPreviewRefresh = true }
        if result == .first || (needsPreviewRefresh &&
            (finishing || Date().timeIntervalSince(lastPreviewAt) > 0.35)) {
            let thumbnail = try await assembler.preview()
            try Task.checkCancellation()
            preview = NSImage(cgImage: thumbnail, size: CGSize(width: thumbnail.width, height: thumbnail.height))
            needsPreviewRefresh = false
            lastPreviewAt = Date()
        }
        frames = count
        switch result {
        case .first, .appended:
            if mode == .automatic {
                status = clampedToWindow ? "选区超出窗口，已按窗口内区域自动拼接" : "正在自动滚动拼接"
            } else {
                status = holdKey.available ? L("按住 S 向下滚动，松开暂停，也可使用滚轮") :
                    clampedToWindow ? "选区超出窗口，已按窗口内区域拼接 · 向下滚动，完成后点击完成" :
                    "向下缓慢滚动，完成后点击完成"
            }
        case .unchanged: break
        case .backwards: status = "正在回看已截内容，向下滚动可继续"
        case .noOverlap:
            status = mode == .automatic || holdKey.holdingS ?
                "滚动过快，准备小步回滚找回接点" : "滚动过快或画面变化，请向上滚回一点再继续"
        }
        return result
    }

    private var lastPreviewAt = Date.distantPast
    private var needsPreviewRefresh = true
}

final class ScrollCapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

struct ScrollCaptureStatusView: View {
    @ObservedObject var capture: ScrollCaptureController

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "rectangle.expand.vertical")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(width: 24, height: 24)
                    .background(Palette.accentSoft, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text(capture.mode.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Spacer()
                Text("\(capture.frames) 帧")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Palette.accent)
                    .padding(.horizontal, 6)
                    .frame(height: 20)
                    .background(Palette.accentSoft, in: Capsule())
                Button { capture.cancel() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Palette.danger)
                        .frame(width: 24, height: 24)
                        .background(Palette.controlBg, in: Circle())
                        .overlay(Circle().stroke(Palette.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("取消长截图 (Esc)")
                .accessibilityLabel("取消长截图")
            }
            if !capture.sourceApplication.isEmpty {
                Text(capture.sourceApplication)
                    .font(.system(size: 10.5))
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }
            previewView.frame(maxHeight: .infinity)
            HStack {
                Spacer()
                Text(capture.dimensions)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(Palette.secondaryInk)
                Spacer()
            }
            Text(capture.status)
                .font(.system(size: 11))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(2)
                .frame(minHeight: 30, alignment: .topLeading)
            HStack(spacing: 8) {
                if capture.mode == .automatic {
                    Button(capture.paused ? "继续" : "暂停") { capture.togglePause() }
                        .buttonStyle(QuietButton())
                        .disabled(capture.finishing)
                }
                Spacer()
                Button { capture.finish() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .bold))
                        Text("完成拼接")
                    }
                }
                .buttonStyle(AccentButton())
                .disabled(capture.frames < 2 || capture.finishing)
                .accessibilityLabel("完成长图拼接")
            }
        }
        .padding(12)
        .foregroundStyle(Palette.ink)
        .tint(Palette.accent)
        .preferredColorScheme(AppAppearanceMode.stored.preferredColorScheme)
        .background { PorcelainBarBackground(cornerRadius: 12, shadowRadius: 12, shadowY: 4) }
    }

    private var previewView: some View {
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                VStack(spacing: 0) {
                    if let image = capture.preview {
                        Image(nsImage: image).resizable()
                            .frame(width: 232, height: max(1, 232 * image.size.height / max(1, image.size.width)))
                            .accessibilityLabel("已拼接的完整长图预览")
                    } else {
                        Text("等待画面")
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.muted)
                            .padding(30)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
            }.onChange(of: capture.frames) { _, _ in reader.scrollTo("bottom", anchor: .bottom) }
                .background(Palette.inputBg)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Palette.line, lineWidth: 1))
            }
    }
}

struct ScrollCaptureRegionBorderView: View {
    var body: some View {
        ZStack {
            Rectangle()
                .stroke(Color(nsColor: ScrollCaptureChrome.borderNSColor), lineWidth: 2)
                .padding(1)
            Rectangle()
                .stroke(Color.white.opacity(0.35), lineWidth: 0.5)
                .padding(2.25)
        }
    }
}

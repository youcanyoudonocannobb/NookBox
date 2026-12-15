import AppKit
import Carbon
import QuartzCore
import SwiftUI
import Translation

@MainActor
final class SelectionCaptureController: NSObject {
    var onComplete: (NSImage, NSRect) -> Void
    var onCancel: () -> Void
    var onError: (Error) -> Void
    var onRegionSelected: ((NSScreen, NSRect, NSRect) -> Void)?
    var onScreenSelected: ((NSImage, NSScreen, NSRect) -> Void)?
    var targetApplication: NSRunningApplication?
    /// Recently hidden NookBox windows (such as an existing editor/overlay)
    /// excluded from the frozen snapshot so they never ghost into a new capture.
    var initiallyExcludedWindowIDs: Set<CGWindowID> = []
    /// Visible NookBox floating panels (Launcher, Selection Translation, pinned
    /// windows/images) that should remain hover-selectable during region snap.
    var capturableOwnFloatingWindowIDs: Set<CGWindowID> = []
    /// Optional instruction badge. Empty by default: like CleanShot X and
    /// Snipaste, the overlay shows only the selection and its size.
    var prompt = ""
    private var windows: [NSWindow] = []
    private var frozenSnapshots: [CGRect: NSImage] = [:]
    private var activatedAppForSelection = false
    private var cursorPushed = false
    private var startPoint: NSPoint?
    private var currentPoint: NSPoint?
    private var activeScreen: NSScreen?
    private var hoveredRect: CGRect?
    private var hoveredScreen = CGRect.zero
    private var windowCandidates: [CGRect] = []
    private var captureTask: Task<Void, Never>?
    private var captureWatchdog: Task<Void, Never>?
    private var preparationTask: Task<Void, Never>?
    private var prefetchTask: Task<(CGRect, NSImage?), Never>?
    private var escapeHotKey: EventHotKeyRef?
    var isActive: Bool { !windows.isEmpty || captureTask != nil || preparationTask != nil }

    init(onComplete: @escaping (NSImage, NSRect) -> Void, onCancel: @escaping () -> Void,
         onError: @escaping (Error) -> Void) {
        self.onComplete = onComplete
        self.onCancel = onCancel
        self.onError = onError
    }

    func begin() {
        cancel()
        let keyID = EventHotKeyID(signature: OSType(0x53484747), id: 7)
        RegisterEventHotKey(53, 0, keyID, GetApplicationEventTarget(), 0, &escapeHotKey)

        let shouldFreeze = CaptureSelectionGeometry.shouldFreezeScreenForSelection(
            hasRegionCallback: onRegionSelected != nil
        )
        let externalTarget: NSRunningApplication? = {
            guard let targetApplication, !targetApplication.isTerminated,
                  targetApplication.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
                return nil
            }
            return targetApplication
        }()
        let needsFocusSettle = externalTarget.map { !$0.isActive } ?? false

        if shouldFreeze || needsFocusSettle {
            preparationTask = Task { @MainActor in
                if let externalTarget, needsFocusSettle {
                    do { try await settleFocus(on: externalTarget) } catch { return }
                }
                guard !Task.isCancelled else { return }
                let screens = NSScreen.screens
                guard !screens.isEmpty else {
                    cancel()
                    onError(CaptureFailure.displayUnavailable)
                    return
                }
                cacheWindowCandidates()
                let externalPopupOpen = hasExternalPopupMenu()
                var snapshots: [CGRect: NSImage] = [:]
                if shouldFreeze {
                    let excluded = initiallyExcludedWindowIDs.union(ownSystemChromeWindowIDs())
                    do {
                        snapshots = try await ScreenCaptureService.captureDisplays(
                            screens, excludingWindowIDs: excluded
                        )
                    } catch is CancellationError {
                        return
                    } catch {
                        guard !Task.isCancelled else { return }
                        if ScreenCaptureService.isPermissionError(error) {
                            cancel()
                            onError(error)
                            return
                        }
                    }
                }
                guard !Task.isCancelled else { return }
                preparationTask = nil
                presentSelection(
                    frozenSnapshots: snapshots,
                    hasExternalPopupMenu: externalPopupOpen,
                    windowCandidatesPreloaded: true
                )
            }
        } else {
            presentSelection(
                frozenSnapshots: [:],
                hasExternalPopupMenu: hasExternalPopupMenu(),
                windowCandidatesPreloaded: false
            )
        }
    }

    private func presentSelection(
        frozenSnapshots: [CGRect: NSImage],
        hasExternalPopupMenu: Bool,
        windowCandidatesPreloaded: Bool
    ) {
        startPoint = nil
        currentPoint = nil
        activeScreen = nil
        hoveredRect = nil
        hoveredScreen = .zero
        self.frozenSnapshots = frozenSnapshots
        if !windowCandidatesPreloaded {
            cacheWindowCandidates()
        }
        guard !NSScreen.screens.isEmpty else {
            cancel()
            onError(CaptureFailure.displayUnavailable)
            return
        }
        let shouldActivate = CaptureSelectionGeometry.shouldActivateAppForSelection(
            hasFrozenSnapshots: !frozenSnapshots.isEmpty,
            targetApplicationIsNil: targetApplication == nil,
            hasExternalPopupMenu: hasExternalPopupMenu
        )
        let styleMask: NSWindow.StyleMask = shouldActivate
            ? [.borderless]
            : [.borderless, .nonactivatingPanel]

        for screen in NSScreen.screens {
            let frozen = frozenSnapshots[screen.frame]
            let view = SelectionView(frame: NSRect(origin: .zero, size: screen.frame.size))
            view.controller = self
            view.screenFrame = screen.frame
            view.backingScale = screen.backingScaleFactor
            view.frozenSnapshot = frozen
            let window = SelectionWindow(contentRect: screen.frame,
                                         styleMask: styleMask, backing: .buffered, defer: false)
            window.contentView = view
            window.backgroundColor = frozen != nil ? .black : .clear
            window.isOpaque = frozen != nil
            window.level = .screenSaver
            window.ignoresMouseEvents = false
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.hidesOnDeactivate = false
            window.animationBehavior = .none
            window.hasShadow = false
            window.isMovable = false
            window.setFrame(screen.frame, display: false)
            if frozen != nil {
                window.displayIfNeeded()
            }
            // Order the frozen screenSaver-level overlay front before activating
            // so background NookBox windows (e.g. Settings) never flash on top.
            window.orderFrontRegardless()
            window.makeFirstResponder(view)
            windows.append(window)
        }
        let mouse = NSEvent.mouseLocation
        let keyWindow = windows.first { $0.frame.contains(mouse) } ?? windows.first
        if shouldActivate {
            CATransaction.flush()
            activatedAppForSelection = true
            NSApp.activate(ignoringOtherApps: true)
        }
        if let keyWindow {
            if shouldActivate {
                keyWindow.makeKeyAndOrderFront(nil)
                keyWindow.orderFrontRegardless()
            } else {
                keyWindow.orderFrontRegardless()
                keyWindow.makeKey()
            }
            if let view = keyWindow.contentView as? SelectionView {
                keyWindow.makeFirstResponder(view)
                let localMouse = NSPoint(x: mouse.x - view.screenFrame.minX,
                                         y: mouse.y - view.screenFrame.minY)
                hover(at: localMouse, screenFrame: view.screenFrame)
            }
            if shouldActivate {
                // An external app tearing down a modal NSMenu loop can delay
                // key-window transfer by one runloop turn; re-assert cleanly.
                DispatchQueue.main.async { [weak self, weak keyWindow] in
                    guard let self, let keyWindow,
                          self.windows.contains(where: { $0 === keyWindow }),
                          !keyWindow.isKeyWindow else { return }
                    NSApp.activate(ignoringOtherApps: true)
                    keyWindow.makeKeyAndOrderFront(nil)
                    NSCursor.crosshair.set()
                }
            }
        }
        if !cursorPushed {
            NSCursor.crosshair.push()
            cursorPushed = true
        }
        NSCursor.crosshair.set()
    }

    func cancel() {
        let oldWindows = detachWindowsForHandoff()
        for window in oldWindows { window.orderOut(nil) }
    }

    /// Resets selection state and returns the overlay windows still on screen
    /// so the caller can keep the frozen cover visible until the editor window
    /// has drawn and ordered front (zero-gap handoff).
    private func detachWindowsForHandoff() -> [NSWindow] {
        preparationTask?.cancel()
        preparationTask = nil
        captureTask?.cancel()
        captureTask = nil
        captureWatchdog?.cancel()
        captureWatchdog = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        if let escapeHotKey { UnregisterEventHotKey(escapeHotKey) }
        escapeHotKey = nil
        frozenSnapshots.removeAll(keepingCapacity: false)
        activatedAppForSelection = false
        if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
        guard !windows.isEmpty else {
            windowCandidates.removeAll(keepingCapacity: false)
            return []
        }
        let detached = windows
        windows.removeAll()
        startPoint = nil
        currentPoint = nil
        activeScreen = nil
        hoveredRect = nil
        hoveredScreen = .zero
        windowCandidates.removeAll(keepingCapacity: false)
        return detached
    }

    func cancelByUser() {
        let shouldRestoreTarget = activatedAppForSelection
        if shouldRestoreTarget,
           let targetApplication, !targetApplication.isTerminated,
           targetApplication.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            NSApp.yieldActivation(to: targetApplication)
            targetApplication.activate(options: [])
        }
        cancel()
        onCancel()
    }

    fileprivate func mouseDown(at point: NSPoint, screenFrame: NSRect) {
        hover(at: point, screenFrame: screenFrame)
        startPoint = point
        currentPoint = point
        activeScreen = NSScreen.screens.first { $0.frame == screenFrame }
        startSnapshotPrefetch(for: activeScreen)
        // A new drag invalidates hover holes on the other displays too.
        refresh()
    }

    fileprivate func mouseDragged(to point: NSPoint) {
        currentPoint = point
        refresh(screenFrame: activeScreen?.frame)
    }

    fileprivate func mouseUp() {
        guard let start = startPoint, let current = currentPoint, let screen = activeScreen else {
            cancelByUser(); return
        }
        var local = NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                           width: abs(current.x - start.x), height: abs(current.y - start.y))
            .intersection(NSRect(origin: .zero, size: screen.frame.size))
        if local.width <= 4, local.height <= 4, hoveredScreen == screen.frame, let hoveredRect { local = hoveredRect }
        let excluded = Set(windows.map { CGWindowID($0.windowNumber) }).union(initiallyExcludedWindowIDs)
        guard !local.isNull, local.width > 4, local.height > 4 else {
            cancelByUser()
            return
        }
        let global = NSRect(x: screen.frame.minX + local.minX,
                            y: screen.frame.minY + local.minY,
                            width: local.width, height: local.height)
        if let frozenSnapshot = frozenSnapshots[screen.frame] {
            if let onScreenSelected {
                let handoffWindows = detachWindowsForHandoff()
                onScreenSelected(frozenSnapshot, screen, global)
                for window in handoffWindows { window.orderOut(nil) }
                return
            }
            cancel()
            if let image = CaptureSelectionGeometry.crop(
                frozenSnapshot, rect: local, displaySize: screen.frame.size
            ) {
                onComplete(image, global)
            } else {
                onError(CaptureFailure.invalidSelection)
            }
            return
        }
        let prefetched = prefetchTask
        prefetchTask = nil
        cancel()
        let captureRequest = CaptureRequest(screen: screen, local: local, global: global, excluded: excluded)
        captureWatchdog = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(20)) } catch { return }
            guard captureTask != nil else { return }
            captureTask?.cancel()
            captureTask = nil
            onError(CaptureFailure.timedOut)
        }
        captureTask = Task { @MainActor in
            defer {
                captureWatchdog?.cancel()
                captureWatchdog = nil
            }
            do {
                // Returning focus after dismissing the panel also restores Stage Manager's target window.
                if let targetApplication, !targetApplication.isTerminated {
                    try await settleFocus(on: targetApplication)
                } else { try await Task.sleep(for: .milliseconds(50)) }
                try Task.checkCancellation()
                if let prefetched {
                    let (prefetchedFrame, snapshot) = await prefetched.value
                    if prefetchedFrame == screen.frame, let snapshot {
                        if let onScreenSelected {
                            captureTask = nil
                            onScreenSelected(snapshot, screen, global)
                            return
                        }
                        if let image = CaptureSelectionGeometry.crop(
                            snapshot, rect: local, displaySize: screen.frame.size
                        ) {
                            captureTask = nil
                            onComplete(image, global)
                            return
                        }
                    }
                }
                if let onRegionSelected {
                    captureTask = nil
                    onRegionSelected(screen, local, global)
                    return
                }
                if let onScreenSelected {
                    let snapshot = try await ScreenCaptureService.capture(screen: captureRequest.screen,
                        selection: CGRect(origin: .zero, size: captureRequest.screen.frame.size),
                        excludingWindowIDs: captureRequest.excluded)
                    captureTask = nil
                    onScreenSelected(snapshot, captureRequest.screen, captureRequest.global)
                    return
                }
                let image = try await ScreenCaptureService.capture(screen: captureRequest.screen,
                    selection: captureRequest.local, excludingWindowIDs: captureRequest.excluded)
                captureTask = nil
                onComplete(image, captureRequest.global)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                captureTask = nil
                onError(error)
            }
        }
    }

    private func startSnapshotPrefetch(for screen: NSScreen?) {
        guard onRegionSelected == nil, prefetchTask == nil, let screen,
              frozenSnapshots[screen.frame] == nil else { return }
        let screenFrame = screen.frame
        let excluded = Set(windows.map { CGWindowID($0.windowNumber) }).union(initiallyExcludedWindowIDs)
        prefetchTask = Task { @MainActor in
            do {
                let image = try await ScreenCaptureService.capture(
                    screen: screen,
                    selection: CGRect(origin: .zero, size: screenFrame.size),
                    excludingWindowIDs: excluded
                )
                return (screenFrame, image)
            } catch {
                return (screenFrame, nil)
            }
        }
    }

    private func settleFocus(on application: NSRunningApplication) async throws {
        application.activate(options: [])
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .milliseconds(160))
        while !application.isActive, clock.now < deadline {
            try await Task.sleep(for: .milliseconds(8))
        }
        // Give Stage Manager/WindowServer one short pass to restore the app's
        // visible window before ScreenCaptureKit reads the display.
        try await Task.sleep(for: .milliseconds(40))
    }

    fileprivate func refresh(screenFrame: CGRect? = nil) {
        let views = windows.compactMap { $0.contentView as? SelectionView }
        if let screenFrame {
            views.filter { $0.screenFrame == screenFrame }.forEach { $0.needsDisplay = true }
        } else {
            views.forEach { $0.needsDisplay = true }
        }
    }

    fileprivate func hover(at point: NSPoint, screenFrame: CGRect) {
        guard startPoint == nil else { return }
        let global = CGPoint(x: screenFrame.minX + point.x, y: screenFrame.minY + point.y)
        let previousScreen = hoveredScreen
        hoveredRect = windowCandidates.lazy.compactMap { rect in
            guard rect.contains(global) else { return nil }
            let clipped = rect.intersection(screenFrame)
            guard !clipped.isNull, clipped.width >= 8, clipped.height >= 8 else { return nil }
            return clipped.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
        }.first
        hoveredScreen = screenFrame
        if previousScreen != screenFrame {
            refresh(screenFrame: previousScreen)
        }
        refresh(screenFrame: screenFrame)
    }

    private func cacheWindowCandidates() {
        windowCandidates.removeAll(keepingCapacity: true)
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = Set(self.windows.map { CGWindowID($0.windowNumber) }).union(initiallyExcludedWindowIDs)
        windowCandidates = windows.compactMap { item in
            guard let layer = item[kCGWindowLayer as String] as? Int,
                  let pid = item[kCGWindowOwnerPID as String] as? Int32,
                  let owner = item[kCGWindowOwnerName as String] as? String,
                  let number = item[kCGWindowNumber as String] as? UInt32,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                      layer: layer,
                      alpha: item[kCGWindowAlpha as String] as? Double ?? 1,
                      ownerPID: pid,
                      ownPID: ownPID,
                      ownerName: owner,
                      windowNumber: number,
                      excludedWindowIDs: excluded,
                      capturableOwnFloatingWindowIDs: capturableOwnFloatingWindowIDs,
                      bounds: rect
                  ) else { return nil }
            return CGRect(
                x: rect.minX, y: primaryTop - rect.maxY,
                width: rect.width, height: rect.height
            )
        }
    }

    /// Excludes NookBox's own status bar / pop-up menu chrome (layer >= 25)
    /// from frozen snapshots while keeping its normal Settings/Toolbox windows
    /// and external apps' right-click menus visible.
    private func ownSystemChromeWindowIDs() -> Set<CGWindowID> {
        guard let items = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly], kCGNullWindowID
        ) as? [[String: Any]] else { return [] }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        var ids = Set<CGWindowID>()
        for item in items {
            guard let pid = item[kCGWindowOwnerPID as String] as? Int32, pid == ownPID,
                  let layer = item[kCGWindowLayer as String] as? Int, layer >= statusLayer,
                  let number = item[kCGWindowNumber as String] as? UInt32 else { continue }
            ids.insert(number)
        }
        return ids
    }

    private func hasExternalPopupMenu() -> Bool {
        guard let items = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return false }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let popupLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        return items.contains { item in
            guard let pid = item[kCGWindowOwnerPID as String] as? Int32, pid != ownPID,
                  let layer = item[kCGWindowLayer as String] as? Int, layer == popupLayer else {
                return false
            }
            let alpha = item[kCGWindowAlpha as String] as? Double ?? 1
            return alpha > 0.01
        }
    }

    fileprivate func selection(in view: SelectionView) -> NSRect? {
        if startPoint == nil, view.screenFrame == hoveredScreen { return hoveredRect }
        guard let start = startPoint, let current = currentPoint,
              view.screenFrame == activeScreen?.frame else { return nil }
        let raw = NSRect(x: min(start.x, current.x), y: min(start.y, current.y),
                         width: abs(current.x - start.x), height: abs(current.y - start.y))
            .intersection(view.bounds)
        guard raw.width > 0, raw.height > 0 else { return raw }
        let s = max(1, view.backingScale)
        let minX = (raw.minX * s).rounded() / s
        let minY = (raw.minY * s).rounded() / s
        let maxX = (raw.maxX * s).rounded() / s
        let maxY = (raw.maxY * s).rounded() / s
        return NSRect(x: minX, y: minY, width: max(0, maxX - minX), height: max(0, maxY - minY))
    }
}

private struct CaptureRequest {
    let screen: NSScreen
    let local: CGRect
    let global: CGRect
    let excluded: Set<CGWindowID>
}

final class SelectionWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { !styleMask.contains(.nonactivatingPanel) }

    override func cancelOperation(_ sender: Any?) {
        guard let view = contentView as? SelectionView else { return }
        view.controller?.cancelByUser()
    }
}

final class SelectionView: NSView {
    var controller: SelectionCaptureController?
    var screenFrame = CGRect.zero
    var backingScale: CGFloat = 1 {
        didSet { snapshotLayer.contentsScale = max(1, backingScale) }
    }
    var frozenSnapshot: NSImage? {
        didSet { updateSnapshotLayer() }
    }
    private let snapshotLayer = CALayer()
    private let chromeOverlay = SelectionChromeOverlayView()

    override var needsDisplay: Bool {
        didSet {
            if needsDisplay {
                chromeOverlay.needsDisplay = true
            }
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        snapshotLayer.contentsGravity = .resize
        snapshotLayer.zPosition = -10
        layer?.addSublayer(snapshotLayer)
        chromeOverlay.owner = self
        chromeOverlay.frame = bounds
        chromeOverlay.autoresizingMask = [.width, .height]
        addSubview(chromeOverlay)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        snapshotLayer.frame = bounds
        chromeOverlay.frame = bounds
        CATransaction.commit()
    }

    private func updateSnapshotLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        snapshotLayer.frame = bounds
        snapshotLayer.contentsScale = max(1, backingScale)
        snapshotLayer.contents = frozenSnapshot?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        CATransaction.commit()
    }

    override var acceptsFirstResponder: Bool { true }
    // The overlay is a nonactivating panel: without this the first click is swallowed
    // whenever the underlying app still owns key focus, which feels like a freeze.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.crosshair.set()
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        controller?.hover(at: convert(event.locationInWindow, from: nil), screenFrame: screenFrame)
    }

    fileprivate func drawChrome(in rectBounds: NSRect) {
        let mask = NSBezierPath(rect: rectBounds)
        if let rect = controller?.selection(in: self) {
            mask.appendRect(rect)
            mask.windingRule = .evenOdd
        }
        SelectionChrome.mask.setFill()
        mask.fill()
        let prompt = (controller?.prompt ?? "") as NSString
        if prompt.length > 0 {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold), .foregroundColor: NSColor.white
            ]
            let size = prompt.size(withAttributes: attributes)
            let badge = CGRect(x: (rectBounds.width - size.width) / 2 - 15, y: rectBounds.height - 78,
                               width: size.width + 30, height: 34)
            NSColor(srgbRed: 0.082, green: 0.094, blue: 0.118, alpha: 0.92).setFill()
            NSBezierPath(roundedRect: badge, xRadius: 17, yRadius: 17).fill()
            NSColor.white.withAlphaComponent(0.15).setStroke()
            let promptBorder = NSBezierPath(roundedRect: badge, xRadius: 17, yRadius: 17)
            promptBorder.lineWidth = 0.8
            promptBorder.stroke()
            prompt.draw(at: CGPoint(x: badge.minX + 15, y: badge.minY + (badge.height - size.height) / 2),
                        withAttributes: attributes)
        }
        if let rect = controller?.selection(in: self) {
            if let context = NSGraphicsContext.current?.cgContext {
                SelectionChrome.draw(in: rect, context: context)
            }

            // Real-time dimensions badge
            if rect.width > 20 && rect.height > 15 {
                let text = "\(Int((rect.width * backingScale).rounded())) × \(Int((rect.height * backingScale).rounded())) px" as NSString
                let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor.white
                ]
                let textSize = text.size(withAttributes: attrs)
                let badgeY = rect.minY >= textSize.height + 10 ? rect.minY - textSize.height - 8 : rect.maxY + 6
                let badgeRect = NSRect(x: rect.minX, y: max(4, badgeY),
                                       width: textSize.width + 14, height: textSize.height + 7)
                NSColor(srgbRed: 0.082, green: 0.094, blue: 0.118, alpha: 0.92).setFill()
                NSBezierPath(roundedRect: badgeRect, xRadius: 6, yRadius: 6).fill()
                NSColor.white.withAlphaComponent(0.15).setStroke()
                let badgeBorder = NSBezierPath(roundedRect: badgeRect, xRadius: 6, yRadius: 6)
                badgeBorder.lineWidth = 0.8
                badgeBorder.stroke()
                text.draw(at: NSPoint(x: badgeRect.minX + 7,
                                      y: badgeRect.minY + (badgeRect.height - textSize.height) / 2),
                          withAttributes: attrs)
            }
        }
    }

    private final class SelectionChromeOverlayView: NSView {
        weak var owner: SelectionView?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            owner?.drawChrome(in: bounds)
        }
    }

    override func mouseDown(with event: NSEvent) {
        controller?.mouseDown(at: convert(event.locationInWindow, from: nil), screenFrame: screenFrame)
    }

    override func mouseDragged(with event: NSEvent) {
        controller?.mouseDragged(to: convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        controller?.mouseDragged(to: convert(event.locationInWindow, from: nil))
        controller?.mouseUp()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            controller?.cancelByUser()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        controller?.cancelByUser()
    }
}


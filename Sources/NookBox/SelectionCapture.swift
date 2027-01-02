import AppKit
import Carbon
import os
import QuartzCore
import SwiftUI
import Translation

private let captureLogger = Logger(subsystem: "dev.nookbox.screenshot", category: "capture")

@MainActor
final class SelectionCaptureController: NSObject {
    var onComplete: (NSImage, NSRect) -> Void
    var onCancel: () -> Void
    var onError: (Error) -> Void
    var onRegionSelected: ((NSScreen, NSRect, NSRect) -> Void)?
    /// Passes `(frozenDisplaySnapshot, screen, globalRect, isolatedWindowImage)`.
    /// When the user single-clicks a snapped window, `isolatedWindowImage` is
    /// captured via `SCContentFilter(desktopIndependentWindow:)` with transparent
    /// rounded corners and no desktop/shadow corner residue.
    var onScreenSelected: ((NSImage, NSScreen, NSRect, NSImage?) -> Void)?
    var targetApplication: NSRunningApplication?
    /// True only when NookBox just hid its own active editor/overlay window and
    /// needs WindowServer to restore the underlying app before freezing; avoids
    /// a false 200ms activation stall when triggering capture from Desktop/MenuBar.
    var shouldRestoreExternalFocusBeforeFreeze = false
    /// Recently hidden NookBox windows (such as an existing editor/overlay)
    /// excluded from the frozen snapshot so they never ghost into a new capture.
    var initiallyExcludedWindowIDs: Set<CGWindowID> = []
    /// Visible NookBox floating panels (Launcher, Selection Translation, pinned
    /// windows/images) that should remain hover-selectable during region snap.
    var capturableOwnFloatingWindowIDs: Set<CGWindowID> = []
    /// Optional instruction badge. Empty by default: like CleanShot X and
    /// Kitty Tools, the overlay shows the selection, loupe, and compact hints.
    var prompt = ""
    private var transientHint = ""
    private var transientHintTask: Task<Void, Never>?
    private var windows: [NSWindow] = []
    private var frozenSnapshots: [CGRect: NSImage] = [:]
    private var activatedAppForSelection = false
    private var cursorPushed = false
    private var startPoint: NSPoint?
    private var currentPoint: NSPoint?
    private var lastDragPoint: NSPoint?
    private var activeScreen: NSScreen?
    private var activeModifiers: NSEvent.ModifierFlags = []
    private var isSpaceDown = false
    private var cursorPoint: NSPoint?
    private var cursorScreen = CGRect.zero
    private struct HoverCandidate {
        let rect: CGRect
        let label: String?
        let windowID: CGWindowID?
        let windowRect: CGRect?
    }

    private var hoveredRect: CGRect?
    private var hoveredOwnerName: String?
    private var hoveredWindowID: CGWindowID?
    private var hoveredWindowRect: CGRect?
    private var hoveredScreen = CGRect.zero
    private var hoverStack: [HoverCandidate] = []
    private var hoverStackIndex = 0
    private var lastElementQueryPoint: CGPoint?
    private var lastElementQueryAt: ContinuousClock.Instant?
    /// Default to calm whole-window snapping (zero main-thread AX IPC lag and
    /// no frantic jumping over tiny buttons/text); users can opt in via Tab.
    private var elementSnapEnabled = false
    private var windowCandidates: [SelectionWindowCandidate] = []
    private var primaryScreenTop: CGFloat = 0
    private var captureTask: Task<Void, Never>?
    private var captureWatchdog: Task<Void, Never>?
    private var preparationTask: Task<Void, Never>?
    private var preparationWatchdog: Task<Void, Never>?
    private var prefetchTask: Task<(CGRect, NSImage?), Never>?
    private var escapeHotKey: EventHotKeyRef?
    var isActive: Bool { !windows.isEmpty || captureTask != nil || preparationTask != nil }

    fileprivate var isDraggingSelection: Bool { startPoint != nil }
    fileprivate var isElementSnapActive: Bool { elementSnapEnabled && SelectionElementResolver.isAvailable }
    fileprivate var displayPrompt: String { prompt.isEmpty ? transientHint : prompt }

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
        let needsFocusSettle = shouldRestoreExternalFocusBeforeFreeze && (externalTarget.map { !$0.isActive } ?? false)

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
                let windowScan = inspectOnScreenWindows()
                var snapshots: [CGRect: NSImage] = [:]
                if shouldFreeze {
                    let excluded = initiallyExcludedWindowIDs.union(windowScan.ownChromeWindowIDs)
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
                preparationWatchdog?.cancel()
                preparationWatchdog = nil
                preparationTask = nil
                presentSelection(
                    frozenSnapshots: snapshots,
                    hasExternalPopupMenu: windowScan.hasExternalPopupMenu,
                    windowCandidatesPreloaded: true
                )
            }
            // ScreenCaptureKit can stall while cold-starting `replayd`. Fall back
            // quickly (0.9s instead of 2.5s) to live selection so the shortcut
            // never feels frozen.
            preparationWatchdog = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(900)) } catch { return }
                guard let self, self.preparationTask != nil else { return }
                captureLogger.error("Selection freeze timed out; falling back to live overlay")
                self.preparationTask?.cancel()
                self.preparationTask = nil
                self.preparationWatchdog = nil
                let fallbackScan = self.inspectOnScreenWindows()
                self.presentSelection(
                    frozenSnapshots: [:],
                    hasExternalPopupMenu: fallbackScan.hasExternalPopupMenu,
                    windowCandidatesPreloaded: true
                )
            }
        } else {
            let scan = inspectOnScreenWindows()
            presentSelection(
                frozenSnapshots: [:],
                hasExternalPopupMenu: scan.hasExternalPopupMenu,
                windowCandidatesPreloaded: true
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
        lastDragPoint = nil
        activeScreen = nil
        activeModifiers = NSEvent.modifierFlags
        isSpaceDown = false
        cursorPoint = nil
        cursorScreen = .zero
        hoveredRect = nil
        hoveredOwnerName = nil
        hoveredWindowID = nil
        hoveredWindowRect = nil
        hoveredScreen = .zero
        hoverStack.removeAll(keepingCapacity: false)
        hoverStackIndex = 0
        lastElementQueryPoint = nil
        lastElementQueryAt = nil
        elementSnapEnabled = false
        transientHintTask?.cancel()
        transientHintTask = nil
        transientHint = ""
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
            window.backgroundColor = .clear
            window.isOpaque = false
            window.level = .screenSaver
            window.ignoresMouseEvents = false
            window.acceptsMouseMovedEvents = true
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.hidesOnDeactivate = false
            window.animationBehavior = .none
            window.hasShadow = false
            window.isMovable = false
            window.setFrame(screen.frame, display: false)
            view.layoutSubtreeIfNeeded()
            view.refreshChrome()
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
        NSCursor.arrow.set()
        guard !oldWindows.isEmpty else { return }
        for window in oldWindows {
            window.alphaValue = 0
            window.orderOut(nil)
        }
        CATransaction.flush()
        DispatchQueue.main.async {
            for window in oldWindows {
                window.contentView = nil
            }
        }
    }

    /// Resets selection state and returns the overlay windows still on screen
    /// so the caller can keep the frozen cover visible until the editor window
    /// has drawn and ordered front (zero-gap handoff).
    private func detachWindowsForHandoff() -> [NSWindow] {
        preparationTask?.cancel()
        preparationTask = nil
        preparationWatchdog?.cancel()
        preparationWatchdog = nil
        captureTask?.cancel()
        captureTask = nil
        captureWatchdog?.cancel()
        captureWatchdog = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        transientHintTask?.cancel()
        transientHintTask = nil
        transientHint = ""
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
        lastDragPoint = nil
        activeScreen = nil
        activeModifiers = []
        isSpaceDown = false
        cursorPoint = nil
        cursorScreen = .zero
        hoveredRect = nil
        hoveredOwnerName = nil
        hoveredWindowID = nil
        hoveredWindowRect = nil
        hoveredScreen = .zero
        hoverStack.removeAll(keepingCapacity: false)
        hoverStackIndex = 0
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

    fileprivate func mouseDown(at point: NSPoint, screenFrame: NSRect, modifiers: NSEvent.ModifierFlags) {
        guard captureTask == nil else { return }
        hover(at: point, screenFrame: screenFrame)
        startPoint = point
        currentPoint = point
        lastDragPoint = point
        cursorPoint = point
        cursorScreen = screenFrame
        activeModifiers = modifiers
        isSpaceDown = false
        activeScreen = NSScreen.screens.first { $0.frame == screenFrame }
        startSnapshotPrefetch(for: activeScreen)
        // A new drag invalidates hover holes on the other displays too.
        refresh()
    }

    fileprivate func mouseDragged(to point: NSPoint, modifiers: NSEvent.ModifierFlags) {
        guard captureTask == nil else { return }
        activeModifiers = modifiers
        guard let screen = activeScreen else { return }
        let bounds = CGRect(origin: .zero, size: screen.frame.size)
        let spaceHeld = isSpaceDown || CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_Space))
        if spaceHeld, let start = startPoint, let current = currentPoint, let last = lastDragPoint {
            let delta = CGSize(width: point.x - last.x, height: point.y - last.y)
            let moved = CaptureSelectionGeometry.translatedDrag(
                start: start,
                current: current,
                by: delta,
                bounds: bounds,
                fromCenter: modifiers.contains(.option),
                lockSquare: modifiers.contains(.shift)
            )
            startPoint = moved.start
            currentPoint = moved.current
        } else {
            currentPoint = point
        }
        lastDragPoint = point
        cursorPoint = point
        cursorScreen = screen.frame
        refresh(screenFrame: screen.frame)
    }

    fileprivate func mouseUp() {
        guard captureTask == nil else { return }
        guard let start = startPoint, let current = currentPoint, let screen = activeScreen else {
            cancelByUser(); return
        }
        let bounds = NSRect(origin: .zero, size: screen.frame.size)
        var local = CaptureSelectionGeometry.dragSelectionRect(
            from: start,
            to: current,
            bounds: bounds,
            lockSquare: activeModifiers.contains(.shift),
            fromCenter: activeModifiers.contains(.option)
        )
        if local.width > 0, local.height > 0 {
            local = CaptureSelectionGeometry.pixelAligned(
                local, scale: screen.backingScaleFactor,
                bounds: bounds
            )
        }
        var snappedWindowID: CGWindowID?
        var snappedWindowRect: CGRect?
        if local.width <= 4, local.height <= 4, hoveredScreen == screen.frame, let hoveredRect {
            local = hoveredRect
            snappedWindowID = hoveredWindowID
            snappedWindowRect = hoveredWindowRect
        }
        completeSelection(
            local: local,
            on: screen,
            snappedWindowID: snappedWindowID,
            snappedWindowRect: snappedWindowRect
        )
    }

    fileprivate func flagsChanged(modifiers: NSEvent.ModifierFlags) {
        activeModifiers = modifiers
        if let screenFrame = activeScreen?.frame {
            refresh(screenFrame: screenFrame)
        }
    }

    fileprivate func setSpaceHeld(_ held: Bool) {
        guard isSpaceDown != held else { return }
        isSpaceDown = held
        if let screenFrame = activeScreen?.frame {
            refresh(screenFrame: screenFrame)
        }
    }

    fileprivate func handleKeyDown(_ event: NSEvent, in view: SelectionView) -> Bool {
        if event.keyCode == 53 {
            cancelByUser()
            return true
        }
        guard captureTask == nil else { return true }
        if event.keyCode == 49 { // Space
            if startPoint != nil {
                setSpaceHeld(true)
                return true
            }
            return false
        }
        if event.keyCode == 48 { // Tab
            guard startPoint == nil else { return false }
            if SelectionElementResolver.isAvailable {
                elementSnapEnabled.toggle()
                lastElementQueryPoint = nil
                showTransientHint(
                    elementSnapEnabled
                        ? L("局部框选 · 按 Tab 切回窗口框选")
                        : L("窗口框选 · 按 Tab 切换局部框选")
                )
                if let point = cursorPoint, cursorScreen == view.screenFrame {
                    hover(at: point, screenFrame: view.screenFrame, forceElementQuery: true)
                } else {
                    refresh(screenFrame: view.screenFrame)
                }
            } else if hoverStack.count > 1 {
                stepHoverStack(delta: 1, screenFrame: view.screenFrame)
                showTransientHint(
                    String(
                        format: L("窗口层级 %d/%d · 授权辅助功能可局部框选"),
                        hoverStackIndex + 1,
                        hoverStack.count
                    )
                )
            } else {
                showTransientHint(L("需要辅助功能权限才能启用局部框选"))
            }
            return true
        }

        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

        // ⌘A or F: capture full active display immediately
        if startPoint == nil && ((mods == .command && key == "a") || (mods.isEmpty && key == "f")) {
            if let screen = NSScreen.screens.first(where: { $0.frame == view.screenFrame }) {
                completeSelection(local: CGRect(origin: .zero, size: screen.frame.size), on: screen)
                return true
            }
        }

        // D: recall previous captured region on this display
        if startPoint == nil && mods.isEmpty && key == "d" {
            if let screen = NSScreen.screens.first(where: { $0.frame == view.screenFrame }),
               let local = SelectionRegionMemory.localRect(on: screen.frame, savedRect: SelectionRegionMemory.load()) {
                completeSelection(local: local, on: screen)
                return true
            }
        }

        // Arrow keys before drag: pixel-precise cursor nudge
        if startPoint == nil && mods.subtracting(.shift).isEmpty {
            let step: CGFloat = mods.contains(.shift) ? 10 : 1
            var dx: CGFloat = 0, dy: CGFloat = 0
            switch event.keyCode {
            case 123: dx = -step
            case 124: dx = step
            case 125: dy = -step
            case 126: dy = step
            default: break
            }
            if dx != 0 || dy != 0 {
                nudgeCursor(dx: dx, dy: dy, in: view)
                return true
            }
        }
        return false
    }

    fileprivate func handleScrollWheel(deltaY: CGFloat, screenFrame: CGRect) {
        guard startPoint == nil, hoverStack.count > 1, abs(deltaY) >= 0.5 else { return }
        stepHoverStack(delta: deltaY > 0 ? -1 : 1, screenFrame: screenFrame)
    }

    private func stepHoverStack(delta: Int, screenFrame: CGRect) {
        guard !hoverStack.isEmpty else { return }
        let count = hoverStack.count
        hoverStackIndex = (hoverStackIndex + delta % count + count) % count
        let item = hoverStack[hoverStackIndex]
        hoveredRect = item.rect
        hoveredOwnerName = item.label
        hoveredWindowID = item.windowID
        hoveredWindowRect = item.windowRect
        hoveredScreen = screenFrame
        refresh(screenFrame: screenFrame)
    }

    private func nudgeCursor(dx: CGFloat, dy: CGFloat, in view: SelectionView) {
        let base = cursorPoint ?? CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let nextLocal = CGPoint(
            x: min(max(0, base.x + dx), max(0, view.bounds.width - 1)),
            y: min(max(0, base.y + dy), max(0, view.bounds.height - 1))
        )
        let globalAppKit = CGPoint(x: view.screenFrame.minX + nextLocal.x,
                                   y: view.screenFrame.minY + nextLocal.y)
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? primaryScreenTop
        if primaryTop > 0 {
            let cgPoint = CGPoint(x: globalAppKit.x, y: primaryTop - globalAppKit.y)
            CGWarpMouseCursorPosition(cgPoint)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        hover(at: nextLocal, screenFrame: view.screenFrame)
    }

    private func completeSelection(
        local rawLocal: NSRect,
        on screen: NSScreen,
        snappedWindowID: CGWindowID? = nil,
        snappedWindowRect: CGRect? = nil
    ) {
        let local = rawLocal.intersection(NSRect(origin: .zero, size: screen.frame.size))
        let excluded = Set(windows.map { CGWindowID($0.windowNumber) }).union(initiallyExcludedWindowIDs)
        guard !local.isNull, local.width > 4, local.height > 4 else {
            cancelByUser()
            return
        }
        let global = NSRect(x: screen.frame.minX + local.minX,
                            y: screen.frame.minY + local.minY,
                            width: local.width, height: local.height)
        SelectionRegionMemory.save(global)
        if let frozenSnapshot = frozenSnapshots[screen.frame] {
            let finishFrozen: (NSImage?) -> Void = { [weak self] isolatedWindowImage in
                guard let self else { return }
                if let onScreenSelected = self.onScreenSelected {
                    let handoffWindows = self.detachWindowsForHandoff()
                    onScreenSelected(frozenSnapshot, screen, global, isolatedWindowImage)
                    for window in handoffWindows {
                        window.alphaValue = 0
                        window.orderOut(nil)
                    }
                    CATransaction.flush()
                    DispatchQueue.main.async {
                        for window in handoffWindows {
                            window.contentView = nil
                        }
                    }
                    return
                }
                self.cancel()
                if let image = isolatedWindowImage ?? CaptureSelectionGeometry.crop(
                    frozenSnapshot, rect: local, displaySize: screen.frame.size
                ) {
                    self.onComplete(image, global)
                } else {
                    self.onError(CaptureFailure.invalidSelection)
                }
            }
            guard let windowID = snappedWindowID, let windowRect = snappedWindowRect else {
                finishFrozen(nil)
                return
            }
            // Capture the snapped window independently while keeping the frozen
            // cover up so corners stay transparently rounded with zero flicker.
            // Fall back to the display crop if ScreenCaptureKit stalls or fails.
            let scale = screen.backingScaleFactor
            captureWatchdog = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
                guard let self, self.captureTask != nil else { return }
                captureLogger.error("Single-window capture timed out; falling back to frozen crop")
                finishFrozen(nil)
            }
            captureTask = Task { @MainActor [weak self] in
                let isolated: NSImage?
                do {
                    isolated = try await ScreenCaptureService.captureWindow(
                        windowID: windowID,
                        windowRect: windowRect,
                        clippedGlobalRect: global,
                        fallbackScale: scale
                    )
                } catch is CancellationError {
                    return
                } catch {
                    isolated = nil
                }
                guard let self, !Task.isCancelled, self.captureTask != nil else { return }
                finishFrozen(isolated)
            }
            return
        }
        let prefetched = prefetchTask
        prefetchTask = nil
        cancel()
        let captureRequest = CaptureRequest(screen: screen, local: local, global: global, excluded: excluded)
        captureWatchdog = Task { @MainActor in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            guard captureTask != nil else { return }
            captureLogger.error("Selection capture timed out after 10s")
            captureTask?.cancel()
            prefetched?.cancel()
            captureTask = nil
            onError(CaptureFailure.timedOut)
        }
        captureTask = Task { @MainActor in
            defer {
                captureWatchdog?.cancel()
                captureWatchdog = nil
                prefetched?.cancel()
            }
            do {
                // Returning focus after dismissing the panel also restores Stage Manager's target window.
                if let targetApplication, !targetApplication.isTerminated {
                    try await settleFocus(on: targetApplication)
                } else { try await Task.sleep(for: .milliseconds(50)) }
                try Task.checkCancellation()
                let isolatedWindowImage: NSImage?
                if let windowID = snappedWindowID, let windowRect = snappedWindowRect {
                    isolatedWindowImage = try? await ScreenCaptureService.captureWindow(
                        windowID: windowID,
                        windowRect: windowRect,
                        clippedGlobalRect: global,
                        fallbackScale: screen.backingScaleFactor
                    )
                    try Task.checkCancellation()
                } else {
                    isolatedWindowImage = nil
                }
                if let prefetched {
                    let (prefetchedFrame, snapshot) = await prefetched.value
                    try Task.checkCancellation()
                    if prefetchedFrame == screen.frame, let snapshot {
                        if let onScreenSelected {
                            captureTask = nil
                            onScreenSelected(snapshot, screen, global, isolatedWindowImage)
                            return
                        }
                        if let image = isolatedWindowImage ?? CaptureSelectionGeometry.crop(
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
                    try Task.checkCancellation()
                    captureTask = nil
                    onScreenSelected(snapshot, captureRequest.screen, captureRequest.global, isolatedWindowImage)
                    return
                }
                if let isolatedWindowImage {
                    captureTask = nil
                    onComplete(isolatedWindowImage, captureRequest.global)
                    return
                }
                let image = try await ScreenCaptureService.capture(screen: captureRequest.screen,
                    selection: captureRequest.local, excludingWindowIDs: captureRequest.excluded)
                try Task.checkCancellation()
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

    private func showTransientHint(_ text: String) {
        transientHintTask?.cancel()
        transientHint = text
        refresh()
        transientHintTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(1600)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.transientHint = ""
            self.refresh()
        }
    }

    fileprivate func refresh(screenFrame: CGRect? = nil) {
        let views = windows.compactMap { $0.contentView as? SelectionView }
        let targets = screenFrame.map { frame in views.filter { $0.screenFrame == frame } } ?? views
        for view in targets { view.refreshChrome() }
    }

    fileprivate func hover(at point: NSPoint, screenFrame: CGRect, forceElementQuery: Bool = false) {
        let previousCursorScreen = cursorScreen
        cursorPoint = point
        cursorScreen = screenFrame
        guard startPoint == nil else {
            if previousCursorScreen != screenFrame { refresh(screenFrame: previousCursorScreen) }
            refresh(screenFrame: screenFrame)
            return
        }
        let global = CGPoint(x: screenFrame.minX + point.x, y: screenFrame.minY + point.y)
        let previousScreen = hoveredScreen

        let matchingWindows: [(candidate: SelectionWindowCandidate, localRect: CGRect)] = windowCandidates.compactMap { candidate in
            guard candidate.rect.contains(global) else { return nil }
            let clipped = candidate.rect.intersection(screenFrame)
            guard !clipped.isNull, clipped.width >= 8, clipped.height >= 8 else { return nil }
            let local = clipped.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
            return (candidate, local)
        }

        var stack: [HoverCandidate] = []
        if isElementSnapActive, let topWindow = matchingWindows.first {
            let now = ContinuousClock.now
            let movedEnough: Bool = {
                guard let last = lastElementQueryPoint else { return true }
                return hypot(global.x - last.x, global.y - last.y) >= 3
            }()
            let cooledDown: Bool = {
                guard let lastAt = lastElementQueryAt else { return true }
                return lastAt.duration(to: now) >= .milliseconds(60)
            }()
            if forceElementQuery || (movedEnough && cooledDown) {
                lastElementQueryPoint = global
                lastElementQueryAt = now
                let elements = SelectionElementResolver.elementRects(
                    atAppKitPoint: global,
                    primaryTop: primaryScreenTop,
                    in: topWindow.candidate,
                    screenFrame: screenFrame
                )
                for rect in elements {
                    stack.append(HoverCandidate(
                        rect: rect,
                        label: topWindow.candidate.ownerName,
                        windowID: nil,
                        windowRect: nil
                    ))
                }
            } else if !hoverStack.isEmpty, hoveredScreen == screenFrame {
                // Keep existing element candidates between throttled queries to prevent jitter.
                for item in hoverStack where item.rect.contains(point) {
                    if !matchingWindows.contains(where: { $0.localRect == item.rect }) {
                        stack.append(item)
                    }
                }
            }
        }
        for match in matchingWindows {
            if !stack.contains(where: { $0.rect == match.localRect }) {
                stack.append(HoverCandidate(
                    rect: match.localRect,
                    label: match.candidate.ownerName,
                    windowID: match.candidate.windowNumber,
                    windowRect: match.candidate.rect
                ))
            }
        }

        hoverStack = stack
        hoverStackIndex = 0
        hoveredRect = stack.first?.rect
        hoveredOwnerName = stack.first?.label
        hoveredWindowID = stack.first?.windowID
        hoveredWindowRect = stack.first?.windowRect
        hoveredScreen = screenFrame
        if previousScreen != screenFrame {
            refresh(screenFrame: previousScreen)
        }
        if previousCursorScreen != screenFrame && previousCursorScreen != previousScreen {
            refresh(screenFrame: previousCursorScreen)
        }
        refresh(screenFrame: screenFrame)
    }

    /// Single-pass `CGWindowListCopyWindowInfo` scan that populates window-snap
    /// candidates, detects external pop-up menus, and collects NookBox's own
    /// status/menu chrome window IDs in one WindowServer Mach RPC instead of three.
    @discardableResult
    private func inspectOnScreenWindows() -> (hasExternalPopupMenu: Bool, ownChromeWindowIDs: Set<CGWindowID>) {
        windowCandidates.removeAll(keepingCapacity: true)
        guard let items = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly], kCGNullWindowID
        ) as? [[String: Any]] else {
            return (false, [])
        }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        primaryScreenTop = primaryTop
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excluded = Set(self.windows.map { CGWindowID($0.windowNumber) }).union(initiallyExcludedWindowIDs)
        let statusLayer = Int(CGWindowLevelForKey(.statusWindow))
        let popupLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let desktopMinLayer = Int(CGWindowLevelForKey(.desktopWindow))
        let normalLayer = Int(CGWindowLevelForKey(.normalWindow))

        var externalPopup = false
        var ownChromeIDs = Set<CGWindowID>()

        for item in items {
            guard let layer = item[kCGWindowLayer as String] as? Int,
                  let pid = item[kCGWindowOwnerPID as String] as? Int32,
                  let number = item[kCGWindowNumber as String] as? UInt32 else {
                continue
            }
            let alpha = item[kCGWindowAlpha as String] as? Double ?? 1

            if pid == ownPID, layer >= statusLayer, !capturableOwnFloatingWindowIDs.contains(number) {
                ownChromeIDs.insert(number)
            }
            // Exclude desktop wallpaper/icon layers (< normalWindow) matching `.excludeDesktopElements`.
            if layer < normalLayer && layer >= desktopMinLayer {
                continue
            }
            if pid != ownPID, layer == popupLayer, alpha > 0.01 {
                externalPopup = true
            }
            guard let owner = item[kCGWindowOwnerName as String] as? String,
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                      layer: layer,
                      alpha: alpha,
                      ownerPID: pid,
                      ownPID: ownPID,
                      ownerName: owner,
                      windowNumber: number,
                      excludedWindowIDs: excluded,
                      capturableOwnFloatingWindowIDs: capturableOwnFloatingWindowIDs,
                      bounds: rect
                  ) else {
                continue
            }
            windowCandidates.append(
                SelectionWindowCandidate(
                    rect: CGRect(
                        x: rect.minX, y: primaryTop - rect.maxY,
                        width: rect.width, height: rect.height
                    ),
                    pid: pid,
                    ownerName: owner,
                    windowNumber: number
                )
            )
        }
        return (externalPopup, ownChromeIDs)
    }

    private func cacheWindowCandidates() {
        _ = inspectOnScreenWindows()
    }

    fileprivate func selection(in view: SelectionView) -> NSRect? {
        if startPoint == nil, view.screenFrame == hoveredScreen { return hoveredRect }
        guard let start = startPoint, let current = currentPoint,
              view.screenFrame == activeScreen?.frame else { return nil }
        return CaptureSelectionGeometry.dragSelectionRect(
            from: start,
            to: current,
            bounds: view.bounds,
            lockSquare: activeModifiers.contains(.shift),
            fromCenter: activeModifiers.contains(.option)
        )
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
    weak var controller: SelectionCaptureController?
    var screenFrame = CGRect.zero
    var backingScale: CGFloat = 1 {
        didSet {
            snapshotLayer.contentsScale = max(1, backingScale)
            badgeLayer.contentsScale = max(1, backingScale)
            promptLayer.contentsScale = max(1, backingScale)
            refreshChrome()
        }
    }
    var frozenSnapshot: NSImage? {
        didSet {
            updateSnapshotLayer()
        }
    }
    private let snapshotLayer = CALayer()
    private let shadeLayer = CAShapeLayer()
    private let outerBorderLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let badgeBackground = CALayer()
    private let badgeLayer = CATextLayer()
    private let promptBackground = CALayer()
    private let promptLayer = CATextLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        snapshotLayer.contentsGravity = .resize
        layer?.addSublayer(snapshotLayer)

        // The selection chrome is pure Core Animation geometry, so dragging
        // never rasterizes the whole display on the CPU.
        shadeLayer.fillRule = .evenOdd
        shadeLayer.fillColor = SelectionChrome.mask.cgColor
        layer?.addSublayer(shadeLayer)

        outerBorderLayer.fillColor = nil
        outerBorderLayer.strokeColor = SelectionChrome.outerContrast.cgColor
        outerBorderLayer.lineWidth = 2.4
        layer?.addSublayer(outerBorderLayer)

        borderLayer.fillColor = nil
        borderLayer.strokeColor = SelectionChrome.accent.cgColor
        borderLayer.lineWidth = 1.5
        layer?.addSublayer(borderLayer)

        badgeBackground.cornerRadius = 6
        badgeBackground.backgroundColor = Self.badgeColor
        badgeBackground.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        badgeBackground.borderWidth = 0.75
        badgeBackground.isHidden = true
        layer?.addSublayer(badgeBackground)

        badgeLayer.font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
        badgeLayer.fontSize = 10.5
        badgeLayer.foregroundColor = NSColor.white.cgColor
        badgeLayer.alignmentMode = .center
        badgeLayer.contentsScale = max(1, window?.backingScaleFactor ?? 2)
        badgeBackground.addSublayer(badgeLayer)

        promptBackground.cornerRadius = 17
        promptBackground.backgroundColor = Self.badgeColor
        promptBackground.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        promptBackground.borderWidth = 0.8
        promptBackground.isHidden = true
        layer?.addSublayer(promptBackground)

        promptLayer.font = NSFont.systemFont(ofSize: 13.5, weight: .semibold)
        promptLayer.fontSize = 13.5
        promptLayer.foregroundColor = NSColor.white.cgColor
        promptLayer.alignmentMode = .center
        promptLayer.contentsScale = max(1, window?.backingScaleFactor ?? 2)
        promptBackground.addSublayer(promptLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        snapshotLayer.frame = bounds
        CATransaction.commit()
        refreshChrome()
    }

    private func updateSnapshotLayer() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        snapshotLayer.frame = bounds
        snapshotLayer.contentsScale = max(1, backingScale)
        snapshotLayer.contents = frozenSnapshot?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        CATransaction.commit()
    }

    private static var badgeColor: CGColor {
        NSColor(srgbRed: 0.082, green: 0.094, blue: 0.118, alpha: 0.88).cgColor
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
            options: [.mouseMoved, .mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    private func isActiveTopWindow(for event: NSEvent) -> Bool {
        guard controller != nil, let window, window.isVisible else { return false }
        let screenPoint = window.convertPoint(toScreen: event.locationInWindow)
        let topNumber = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        return topNumber == 0 || topNumber == window.windowNumber
    }

    override func cursorUpdate(with event: NSEvent) {
        if isActiveTopWindow(for: event) {
            NSCursor.crosshair.set()
        } else {
            NSCursor.arrow.set()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard isActiveTopWindow(for: event) else { return }
        NSCursor.crosshair.set()
        controller?.hover(at: convert(event.locationInWindow, from: nil), screenFrame: screenFrame)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    /// Pushes the current selection geometry to the Core Animation layers.
    /// Dragging only updates path geometry, never full-screen CPU bitmaps.
    fileprivate func refreshChrome() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let rectBounds = bounds
        let selectionRect = controller?.selection(in: self)
        let isDragging = controller?.isDraggingSelection ?? false
        let maskPath = CGMutablePath()
        maskPath.addRect(rectBounds)
        if let selectionRect, !selectionRect.isEmpty {
            maskPath.addRect(selectionRect)
        }
        shadeLayer.frame = rectBounds
        shadeLayer.path = maskPath

        if let selectionRect, !selectionRect.isEmpty {
            outerBorderLayer.strokeColor = SelectionChrome.outerContrast.cgColor
            outerBorderLayer.frame = rectBounds
            outerBorderLayer.path = CGPath(
                rect: selectionRect.insetBy(dx: 0.5, dy: 0.5),
                transform: nil
            )
            outerBorderLayer.isHidden = false

            borderLayer.strokeColor = SelectionChrome.accent.cgColor
            borderLayer.frame = rectBounds
            borderLayer.path = CGPath(
                rect: selectionRect.insetBy(dx: 0.75, dy: 0.75),
                transform: nil
            )
            borderLayer.isHidden = false
        } else {
            outerBorderLayer.isHidden = true
            borderLayer.isHidden = true
        }

        let prompt = controller?.displayPrompt ?? ""
        if !prompt.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold), .foregroundColor: NSColor.white
            ]
            let size = (prompt as NSString).size(withAttributes: attributes)
            let badge = CGRect(x: (rectBounds.width - size.width) / 2 - 15, y: rectBounds.height - 78,
                               width: size.width + 30, height: 34)
            promptBackground.isHidden = false
            promptBackground.frame = badge
            promptLayer.contentsScale = max(1, backingScale)
            promptLayer.frame = CGRect(
                x: 15,
                y: (badge.height - size.height) / 2,
                width: size.width,
                height: size.height
            )
            promptLayer.string = prompt
        } else {
            promptBackground.isHidden = true
        }

        // Show a clean, compact W × H pixel badge only while actively dragging
        // so pre-drag hover stays completely calm and distraction-free.
        if isDragging, let selectionRect, !selectionRect.isEmpty,
           selectionRect.width > 16, selectionRect.height > 12 {
            let pxW = Int((selectionRect.width * backingScale).rounded())
            let pxH = Int((selectionRect.height * backingScale).rounded())
            let text = "\(pxW) × \(pxH)"
            let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
            let textSize = (text as NSString).size(withAttributes: attrs)
            let pillSize = CGSize(width: textSize.width + 14, height: textSize.height + 6)
            let badgeRect = CaptureSelectionGeometry.sizeBadgeRect(
                for: selectionRect,
                badgeSize: pillSize,
                bounds: rectBounds,
                margin: 6,
                preferAbove: true
            )
            badgeBackground.isHidden = false
            badgeBackground.frame = badgeRect
            badgeLayer.frame = CGRect(x: 7, y: 2.5, width: textSize.width, height: textSize.height)
            badgeLayer.string = text
        } else {
            badgeBackground.isHidden = true
        }
        CATransaction.commit()
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        controller?.mouseDown(
            at: convert(event.locationInWindow, from: nil),
            screenFrame: screenFrame,
            modifiers: event.modifierFlags
        )
    }

    override func mouseDragged(with event: NSEvent) {
        controller?.mouseDragged(
            to: convert(event.locationInWindow, from: nil),
            modifiers: event.modifierFlags
        )
    }

    override func mouseUp(with event: NSEvent) {
        controller?.mouseDragged(
            to: convert(event.locationInWindow, from: nil),
            modifiers: event.modifierFlags
        )
        controller?.mouseUp()
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        controller?.flagsChanged(modifiers: event.modifierFlags)
    }

    override func keyDown(with event: NSEvent) {
        if controller?.handleKeyDown(event, in: self) == true { return }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 {
            controller?.setSpaceHeld(false)
            return
        }
        super.keyUp(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        controller?.handleScrollWheel(deltaY: event.scrollingDeltaY, screenFrame: screenFrame)
    }

    override func rightMouseDown(with event: NSEvent) {
        controller?.cancelByUser()
    }
}

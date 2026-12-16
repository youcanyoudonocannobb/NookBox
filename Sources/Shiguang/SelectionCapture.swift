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
    /// Kitty Tools, the overlay shows the selection, loupe, and compact hints.
    var prompt = ""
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
    private var hoveredRect: CGRect?
    private var hoveredOwnerName: String?
    private var hoveredScreen = CGRect.zero
    private var hoverStack: [(rect: CGRect, label: String?)] = []
    private var hoverStackIndex = 0
    private var lastElementQueryPoint: CGPoint?
    private var lastElementQueryAt: ContinuousClock.Instant?
    private var elementSnapEnabled = SelectionElementResolver.isAvailable
    private var windowCandidates: [SelectionWindowCandidate] = []
    private var primaryScreenTop: CGFloat = 0
    private var captureTask: Task<Void, Never>?
    private var captureWatchdog: Task<Void, Never>?
    private var preparationTask: Task<Void, Never>?
    private var prefetchTask: Task<(CGRect, NSImage?), Never>?
    private var escapeHotKey: EventHotKeyRef?
    var isActive: Bool { !windows.isEmpty || captureTask != nil || preparationTask != nil }

    fileprivate var isDraggingSelection: Bool { startPoint != nil }
    fileprivate var hasLastRegionOnHoveredScreen: Bool {
        guard let saved = SelectionRegionMemory.load() else { return false }
        let targetFrame = activeScreen?.frame ?? hoveredScreen
        guard !targetFrame.isEmpty else { return true }
        return SelectionRegionMemory.localRect(on: targetFrame, savedRect: saved) != nil
    }
    fileprivate var canToggleElementSnap: Bool { SelectionElementResolver.isAvailable }
    fileprivate var isElementSnapActive: Bool { elementSnapEnabled && SelectionElementResolver.isAvailable }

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
        lastDragPoint = nil
        activeScreen = nil
        activeModifiers = NSEvent.modifierFlags
        isSpaceDown = false
        cursorPoint = nil
        cursorScreen = .zero
        hoveredRect = nil
        hoveredOwnerName = nil
        hoveredScreen = .zero
        hoverStack.removeAll(keepingCapacity: false)
        hoverStackIndex = 0
        lastElementQueryPoint = nil
        lastElementQueryAt = nil
        elementSnapEnabled = SelectionElementResolver.isAvailable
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
        lastDragPoint = nil
        activeScreen = nil
        activeModifiers = []
        isSpaceDown = false
        cursorPoint = nil
        cursorScreen = .zero
        hoveredRect = nil
        hoveredOwnerName = nil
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
        if local.width <= 4, local.height <= 4, hoveredScreen == screen.frame, let hoveredRect {
            local = hoveredRect
        }
        completeSelection(local: local, on: screen)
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
                if let point = cursorPoint, cursorScreen == view.screenFrame {
                    hover(at: point, screenFrame: view.screenFrame, forceElementQuery: true)
                } else {
                    refresh(screenFrame: view.screenFrame)
                }
            } else if hoverStack.count > 1 {
                stepHoverStack(delta: 1, screenFrame: view.screenFrame)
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

    private func completeSelection(local rawLocal: NSRect, on screen: NSScreen) {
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

        var stack: [(rect: CGRect, label: String?)] = []
        if isElementSnapActive, let topWindow = matchingWindows.first {
            let now = ContinuousClock.now
            let movedEnough: Bool = {
                guard let last = lastElementQueryPoint else { return true }
                return hypot(global.x - last.x, global.y - last.y) >= 3
            }()
            let cooledDown: Bool = {
                guard let lastAt = lastElementQueryAt else { return true }
                return lastAt.duration(to: now) >= .milliseconds(24)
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
                    stack.append((rect, topWindow.candidate.ownerName))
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
                stack.append((match.localRect, match.candidate.ownerName))
            }
        }

        hoverStack = stack
        hoverStackIndex = 0
        hoveredRect = stack.first?.rect
        hoveredOwnerName = stack.first?.label
        hoveredScreen = screenFrame
        if previousScreen != screenFrame {
            refresh(screenFrame: previousScreen)
        }
        if previousCursorScreen != screenFrame && previousCursorScreen != previousScreen {
            refresh(screenFrame: previousCursorScreen)
        }
        refresh(screenFrame: screenFrame)
    }

    private func cacheWindowCandidates() {
        windowCandidates.removeAll(keepingCapacity: true)
        guard let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return }
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? 0
        primaryScreenTop = primaryTop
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
            return SelectionWindowCandidate(
                rect: CGRect(
                    x: rect.minX, y: primaryTop - rect.maxY,
                    width: rect.width, height: rect.height
                ),
                pid: pid,
                ownerName: owner,
                windowNumber: number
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
        return CaptureSelectionGeometry.dragSelectionRect(
            from: start,
            to: current,
            bounds: view.bounds,
            lockSquare: activeModifiers.contains(.shift),
            fromCenter: activeModifiers.contains(.option)
        )
    }

    fileprivate func cursor(in view: SelectionView) -> NSPoint? {
        guard cursorScreen == view.screenFrame else { return nil }
        return cursorPoint
    }

    fileprivate func hoveredLabel(in view: SelectionView) -> String? {
        guard startPoint == nil, view.screenFrame == hoveredScreen else { return nil }
        return hoveredOwnerName
    }

    fileprivate func hintText(in view: SelectionView) -> String {
        if isDraggingSelection {
            return L("按住空格平移 · Shift 正方形 · Option 中心 · Esc 取消")
        }
        var parts: [String] = [L("拖动框选"), L("单击选窗口")]
        if hasLastRegionOnHoveredScreen {
            parts.append(L("D 上次区域"))
        }
        if canToggleElementSnap {
            parts.append(isElementSnapActive ? L("Tab 仅窗口") : L("Tab 认元素"))
        } else if hoverStack.count > 1 {
            parts.append(L("滚轮切换重叠窗口"))
        }
        parts.append(L("Esc 取消"))
        return parts.joined(separator: "  ·  ")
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
        didSet {
            snapshotLayer.contentsScale = max(1, backingScale)
            badgeLayer.contentsScale = max(1, backingScale)
            promptLayer.contentsScale = max(1, backingScale)
            hintLayer.contentsScale = max(1, backingScale)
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
    private let innerBorderLayer = CAShapeLayer()
    private let badgeBackground = CALayer()
    private let badgeLayer = CATextLayer()
    private let promptBackground = CALayer()
    private let promptLayer = CATextLayer()
    private let hintBackground = CALayer()
    private let hintLayer = CATextLayer()
    private var cornerLayers: [SelectionHandle: CAShapeLayer] = [:]
    private var gripLayers: [SelectionHandle: CAShapeLayer] = [:]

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
        outerBorderLayer.lineWidth = 3.0
        layer?.addSublayer(outerBorderLayer)

        borderLayer.fillColor = nil
        borderLayer.strokeColor = SelectionChrome.accent.cgColor
        borderLayer.lineWidth = 1.75
        borderLayer.shadowColor = SelectionChrome.accent.withAlphaComponent(0.32).cgColor
        borderLayer.shadowOpacity = 1
        borderLayer.shadowRadius = 5
        borderLayer.shadowOffset = .zero
        layer?.addSublayer(borderLayer)

        innerBorderLayer.fillColor = nil
        innerBorderLayer.strokeColor = SelectionChrome.innerHighlight.cgColor
        innerBorderLayer.lineWidth = 0.6
        layer?.addSublayer(innerBorderLayer)

        for handle in SelectionHandle.allCases {
            let shape = CAShapeLayer()
            shape.fillColor = NSColor.white.withAlphaComponent(0.98).cgColor
            shape.strokeColor = SelectionChrome.accent.cgColor
            shape.lineWidth = handle.isCorner ? 1.5 : 1.1
            layer?.addSublayer(shape)
            if handle.isCorner { cornerLayers[handle] = shape } else { gripLayers[handle] = shape }
        }

        badgeBackground.cornerRadius = 6
        badgeBackground.backgroundColor = Self.badgeColor
        badgeBackground.borderColor = NSColor.white.withAlphaComponent(0.16).cgColor
        badgeBackground.borderWidth = 0.8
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

        hintBackground.cornerRadius = 14
        hintBackground.backgroundColor = Self.hintColor
        hintBackground.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        hintBackground.borderWidth = 0.8
        hintBackground.shadowColor = NSColor.black.withAlphaComponent(0.28).cgColor
        hintBackground.shadowOpacity = 1
        hintBackground.shadowRadius = 10
        hintBackground.shadowOffset = CGSize(width: 0, height: -2)
        hintBackground.isHidden = true
        layer?.addSublayer(hintBackground)

        hintLayer.font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        hintLayer.fontSize = 11.5
        hintLayer.foregroundColor = NSColor.white.withAlphaComponent(0.92).cgColor
        hintLayer.alignmentMode = .center
        hintLayer.contentsScale = max(1, window?.backingScaleFactor ?? 2)
        hintBackground.addSublayer(hintLayer)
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
        NSColor(srgbRed: 0.082, green: 0.094, blue: 0.118, alpha: 0.92).cgColor
    }

    private static var hintColor: CGColor {
        NSColor(srgbRed: 0.075, green: 0.088, blue: 0.112, alpha: 0.86).cgColor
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

    /// Pushes the current selection geometry to the Core Animation layers.
    /// Dragging only updates path geometry, never full-screen CPU bitmaps.
    fileprivate func refreshChrome() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let rectBounds = bounds
        let selectionRect = controller?.selection(in: self)
        let cursor = controller?.cursor(in: self)
        let isDragging = controller?.isDraggingSelection ?? false
        let maskPath = CGMutablePath()
        maskPath.addRect(rectBounds)
        if let selectionRect, !selectionRect.isEmpty {
            maskPath.addRect(selectionRect)
        }
        shadeLayer.frame = rectBounds
        shadeLayer.path = maskPath

        if let selectionRect, !selectionRect.isEmpty {
            outerBorderLayer.frame = rectBounds
            outerBorderLayer.path = CGPath(
                rect: selectionRect.insetBy(dx: 0.5, dy: 0.5),
                transform: nil
            )
            outerBorderLayer.isHidden = false

            borderLayer.frame = rectBounds
            borderLayer.path = CGPath(
                rect: selectionRect.insetBy(dx: 1, dy: 1),
                transform: nil
            )
            borderLayer.isHidden = false

            innerBorderLayer.frame = rectBounds
            innerBorderLayer.path = CGPath(
                rect: selectionRect.insetBy(dx: 1.9, dy: 1.9),
                transform: nil
            )
            innerBorderLayer.isHidden = false

            // Show crisp resize grips while actively dragging a region, and keep
            // window/element hover outlines ultra-clean before drag.
            let showsHandles = isDragging && selectionRect.width >= 34 && selectionRect.height >= 34
            for handle in SelectionHandle.allCases {
                let point = handle.point(in: selectionRect)
                if handle.isCorner {
                    let radius: CGFloat = 4
                    let dot = CGRect(x: point.x - radius, y: point.y - radius,
                                     width: radius * 2, height: radius * 2)
                    let shape = cornerLayers[handle]
                    shape?.frame = rectBounds
                    shape?.path = CGPath(ellipseIn: dot, transform: nil)
                    shape?.isHidden = !showsHandles
                } else {
                    let horizontal = handle == .top || handle == .bottom
                    let grip = CGRect(x: point.x - (horizontal ? 9 : 2),
                                      y: point.y - (horizontal ? 2 : 9),
                                      width: horizontal ? 18 : 4,
                                      height: horizontal ? 4 : 18)
                    let shape = gripLayers[handle]
                    shape?.frame = rectBounds
                    shape?.path = CGPath(
                        roundedRect: grip, cornerWidth: 2, cornerHeight: 2, transform: nil
                    )
                    shape?.isHidden = !showsHandles
                }
            }
        } else {
            outerBorderLayer.isHidden = true
            borderLayer.isHidden = true
            innerBorderLayer.isHidden = true
            for shape in cornerLayers.values { shape.isHidden = true }
            for shape in gripLayers.values { shape.isHidden = true }
        }

        let prompt = controller?.prompt ?? ""
        if !prompt.isEmpty {
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13.5, weight: .semibold), .foregroundColor: NSColor.white
            ]
            let size = (prompt as NSString).size(withAttributes: attributes)
            let badge = CGRect(x: (rectBounds.width - size.width) / 2 - 15, y: rectBounds.height - 78,
                               width: size.width + 30, height: 34)
            promptBackground.isHidden = false
            promptBackground.frame = badge
            promptLayer.frame = badge.insetBy(dx: 15, dy: 4)
            promptLayer.string = prompt
        } else {
            promptBackground.isHidden = true
        }

        // Size pill (with optional hovered app name)
        if let selectionRect, !selectionRect.isEmpty,
           selectionRect.width > 16, selectionRect.height > 12 {
            let pxW = Int((selectionRect.width * backingScale).rounded())
            let pxH = Int((selectionRect.height * backingScale).rounded())
            let baseText = "\(pxW) × \(pxH) px"
            let owner = controller?.hoveredLabel(in: self)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let text: String
            if let owner, !owner.isEmpty {
                let shortOwner = owner.count > 22 ? String(owner.prefix(21)) + "…" : owner
                text = "\(baseText)  ·  \(shortOwner)"
            } else {
                text = baseText
            }
            let font = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
            let textSize = (text as NSString).size(withAttributes: attrs)
            let pillSize = CGSize(width: textSize.width + 16, height: textSize.height + 7)
            let badgeRect = CaptureSelectionGeometry.sizeBadgeRect(
                for: selectionRect,
                badgeSize: pillSize,
                bounds: rectBounds,
                margin: 6,
                preferAbove: true
            )
            badgeBackground.isHidden = false
            badgeBackground.frame = badgeRect
            badgeLayer.frame = CGRect(x: 8, y: 3, width: textSize.width, height: textSize.height)
            badgeLayer.string = text
        } else {
            badgeBackground.isHidden = true
        }

        // Bottom context-sensitive shortcut hint pill
        if let cursor, rectBounds.contains(cursor), let hint = controller?.hintText(in: self), !hint.isEmpty {
            let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
            let attrs: [NSAttributedString.Key: Any] = [.font: font]
            let textSize = (hint as NSString).size(withAttributes: attrs)
            let pillW = min(rectBounds.width - 24, textSize.width + 26)
            let pillH: CGFloat = 28
            let pillRect = CGRect(
                x: (rectBounds.width - pillW) / 2,
                y: 26,
                width: pillW,
                height: pillH
            )
            // Duck away when pointer gets close to the bottom pill so it never blocks edges.
            let cursorNearHint = pillRect.insetBy(dx: -36, dy: -28).contains(cursor)
            if cursorNearHint {
                hintBackground.isHidden = true
            } else {
                hintBackground.isHidden = false
                hintBackground.frame = pillRect
                hintBackground.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
                hintLayer.foregroundColor = NSColor.white.withAlphaComponent(0.92).cgColor
                hintLayer.frame = CGRect(x: 13, y: (pillH - textSize.height) / 2,
                                         width: pillW - 26, height: textSize.height)
                hintLayer.string = hint
            }
        } else {
            hintBackground.isHidden = true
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

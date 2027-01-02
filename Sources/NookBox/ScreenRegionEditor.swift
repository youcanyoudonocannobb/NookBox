import AppKit
import Combine
import QuartzCore
import SwiftUI

@MainActor
final class ScreenRegionEditorController {
    let window: NSWindow
    private let view: ScreenRegionEditorView

    init(snapshot: NSImage, screen: NSScreen, selection: CGRect, model: AppModel) {
        let panel = ScreenRegionEditorPanel(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        panel.title = "Trove · 选区编辑"
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.setFrame(screen.frame, display: false)
        window = panel
        view = ScreenRegionEditorView(snapshot: snapshot, screen: screen,
            selection: selection.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY), model: model)
        window.contentView = view
    }

    func show() {
        window.alphaValue = 1
        window.displayIfNeeded()
        window.orderFrontRegardless()
        CATransaction.flush()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view.canvas)
    }

    func hide() {
        view.endSpacePreview(restoreVisibility: false)
        NSCursor.arrow.set()
        window.alphaValue = 0
        window.orderOut(nil)
        CATransaction.flush()
    }

    func teardown() {
        let targetWindow = window
        let targetView = view
        NSCursor.arrow.set()
        targetWindow.alphaValue = 0
        targetWindow.orderOut(nil)
        CATransaction.flush()
        targetView.teardown()
        DispatchQueue.main.async {
            targetWindow.contentView = nil
        }
    }

    var targetScreen: NSScreen { view.targetScreen }
    var selectionScreenRect: CGRect { view.selectionScreenRect }
    var toolbarScreenRect: CGRect { view.toolbarScreenRect }
}

private final class ScreenRegionEditorPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask,
                  backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        acceptsMouseMovedEvents = true
    }

    override func sendEvent(_ event: NSEvent) {
        // Clicking a SwiftUI button on `AnnotationToolbar` or closing a style
        // popover can leave `firstResponder` on `NSHostingView` or the panel
        // itself, causing single-key shortcuts (`1-8`, `V`, `Return`, `Arrows`)
        // to beep or stall. Restore focus to `canvas` whenever no text field is active.
        if event.type == .keyDown,
           let editorView = contentView as? ScreenRegionEditorView,
           !(firstResponder is NSText),
           firstResponder !== editorView.canvas {
            makeFirstResponder(editorView.canvas)
        }
        super.sendEvent(event)
    }
}

@MainActor
private final class ScreenRegionEditorView: NSView {
    let canvas = NativeImageCanvas()
    private let model: AppModel
    private let snapshot: NSImage
    private let screen: NSScreen
    private var selection: CGRect
    private var startRect = CGRect.zero
    private var startPoint = CGPoint.zero
    private var currentDragPoint = CGPoint.zero
    private var lastDragPoint = CGPoint.zero
    private var activeDragModifiers: NSEvent.ModifierFlags = []
    private var isSpaceDownDuringSelect = false
    private var dragHandle: SelectionHandle?
    private var hoveredHandle: SelectionHandle?
    private var selecting = false
    private var isLiveDraggingSelection = false
    private var dragStartCommittedSelection = CGRect.zero
    private var toolbarAttachment: ToolbarAttachment?
    private var pendingLivePreviewRect: CGRect?
    private var livePreviewScheduled = false
    private var subscription: AnyCancellable?
    private var refreshScheduled = false
    private var cachedToolbarSize = CGSize.zero
    private var toolbarManualOrigin: CGPoint?
    private var toolbarHiddenForDrag = false
    private var toolbarDragStartMouse = CGPoint.zero
    private var toolbarDragStartOrigin = CGPoint.zero
    private var holdingSpacePreview = false
    private var spaceReleaseMonitor: Any?
    private let snapshotView = SelectionSnapshotView()
    private let shadeView = SelectionShadeView()
    private let decoration = SelectionDecorationView()
    private var toolbar: NSHostingView<AnyView>!

    var targetScreen: NSScreen { screen }
    var selectionScreenRect: CGRect {
        selection.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
    }
    var toolbarScreenRect: CGRect {
        let interactive = CaptureSelectionGeometry.toolbarInteractiveFrame(
            toolbarFrame: toolbar.frame,
            hoverSpace: AnnotationToolbar.hoverSpace
        )
        return interactive.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
    }

    private var toolbarInteractiveFrame: CGRect {
        guard !toolbar.isHidden else { return .zero }
        return CaptureSelectionGeometry.toolbarInteractiveFrame(
            toolbarFrame: toolbar.frame,
            hoverSpace: AnnotationToolbar.hoverSpace
        )
    }

    init(snapshot: NSImage, screen: NSScreen, selection: CGRect, model: AppModel) {
        self.snapshot = snapshot
        self.screen = screen
        let viewBounds = CGRect(origin: .zero, size: screen.frame.size)
        self.selection = CaptureSelectionGeometry.pixelAligned(
            selection, scale: screen.backingScaleFactor, bounds: viewBounds
        )
        self.model = model
        super.init(frame: viewBounds)
        wantsLayer = true
        snapshotView.frame = viewBounds
        snapshotView.configure(
            cgImage: snapshot.cgImage(forProposedRect: nil, context: nil, hints: nil),
            scale: screen.backingScaleFactor
        )

        toolbar = QRCodeHostingView(rootView: AnyView(
            ScreenCaptureToolbar(model: model) { [weak self] mouseInWindow, phase in
                self?.dragToolbar(mouseInWindow: mouseInWindow, phase: phase)
            }
            .environment(\.locale, model.appLanguage.locale)
        ))
        addSubview(snapshotView)
        addSubview(canvas)
        addSubview(shadeView)
        addSubview(decoration)
        addSubview(toolbar)
        // Moving, deleting, re-editing and restyling marks all go through the
        // model; only creating marks was wired here before, so existing marks
        // could not be moved in the on-screen editor.
        canvas.bindAnnotationEditing(to: model)
        canvas.onEscape = { [weak model] in model?.discardDraft() }
        canvas.onDoubleClickEmpty = { [weak model] in model?.confirmDraft() }
        canvas.onZoom = { [weak model] in model?.zoomFactor = $0 }
        canvas.onSelectionDrag = { [weak self] event, phase in
            guard let self, !model.isBusy else { return }
            let location = self.convert(event.locationInWindow, from: nil)
            switch phase {
            case .began:
                self.startRect = self.selection
                self.startPoint = location
                self.beginInteractiveSelectionDrag()
            case .changed:
                let delta = CGSize(width: location.x - self.startPoint.x,
                                   height: location.y - self.startPoint.y)
                let moved = CaptureSelectionGeometry.clamped(
                    self.startRect.offsetBy(dx: delta.width, dy: delta.height), to: self.bounds
                )
                self.updateInteractiveSelection(moved, isMove: true)
            case .ended:
                let delta = CGSize(width: location.x - self.startPoint.x,
                                   height: location.y - self.startPoint.y)
                let moved = CaptureSelectionGeometry.clamped(
                    self.startRect.offsetBy(dx: delta.width, dy: delta.height), to: self.bounds
                )
                self.finishInteractiveSelectionDrag(finalRect: moved, isMove: true)
                self.window?.invalidateCursorRects(for: self)
                self.window?.invalidateCursorRects(for: self.canvas)
            }
        }
        // ✓, pin, OCR and translate also take a size still being typed.
        model.finishPendingAnnotation = { [weak canvas] in
            canvas?.applyPendingToolbarStyle()
            canvas?.commitPendingText()
        }
        subscription = model.objectWillChange.sink { [weak self] _ in
            self?.scheduleRefresh()
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            endSpacePreview(restoreVisibility: false)
        } else {
            window?.invalidateCursorRects(for: self)
            window?.invalidateCursorRects(for: canvas)
        }
    }

    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshScheduled = false
            self.refresh()
        }
    }

    private func refresh() {
        guard let image = model.image else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        snapshotView.frame = bounds
        if !isLiveDraggingSelection {
            canvas.alphaValue = 1
            canvas.frame = selection
            canvas.configure(image: image, marks: model.marks, tool: model.tool, color: model.markColor,
                zoom: model.zoomFactor, resetID: model.viewportResetID, movesWindow: false,
                enabled: !model.isBusy, inPlace: true, filledShapes: model.fillShapes,
                lineWidthPoints: model.markLineWidthPoints, numberSizePoints: model.numberSizePoints,
                nextNumberValue: model.nextNumberValue,
                arrowDoubleHeaded: model.arrowDoubleHeaded,
                textFontSize: model.textFontSize, textPresentation: model.textPresentation,
                maskStyle: model.maskStyle, maskSizePoints: model.maskSizePoints,
                spotlightStrength: model.spotlightStrength)
        }
        syncSelectionChrome()
        CATransaction.commit()
    }

    /// Updates shade cutout, border/handles, and floating toolbar synchronously
    /// inside the caller's CATransaction so every visual layer moves in lockstep.
    private func syncSelectionChrome() {
        let scale = max(1, screen.backingScaleFactor)
        let chromeRect = selection
        shadeView.frame = bounds
        shadeView.update(selection: chromeRect)
        decoration.frame = bounds
        decoration.update(
            selection: chromeRect,
            bounds: bounds,
            scale: scale,
            activeHandle: dragHandle ?? hoveredHandle
        )
        guard !toolbarHiddenForDrag else { return }
        if cachedToolbarSize.width <= 100 || cachedToolbarSize.height <= 20 {
            toolbar.layoutSubtreeIfNeeded()
            let fitted = toolbar.fittingSize
            cachedToolbarSize = fitted.width > 100 && fitted.height > 20 ? fitted
                : CGSize(width: AnnotationToolbar.minimumWidth, height: 46 + AnnotationToolbar.hoverSpace)
        }
        let size = cachedToolbarSize
        let visible = screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let barSize = CGSize(width: size.width, height: max(20, size.height - AnnotationToolbar.hoverSpace))
        let anchoredSelection = CaptureSelectionGeometry.pixelAligned(
            chromeRect, scale: scale, bounds: bounds
        )
        toolbarAttachment = CaptureSelectionGeometry.toolbarAttachment(
            selection: anchoredSelection,
            size: barSize,
            visible: visible,
            horizontal: .center,
            current: toolbarAttachment
        )
        var frame = CaptureSelectionGeometry.toolbarFrame(
            selection: anchoredSelection, size: barSize, visible: visible, horizontal: .center,
            attachment: toolbarAttachment
        )
        // Grow upward so the hover label has room without moving the bar.
        frame.size.height += AnnotationToolbar.hoverSpace
        if let manualOrigin = toolbarManualOrigin {
            let safe = visible.insetBy(dx: 4, dy: 4)
            frame.origin = CGPoint(
                x: min(max(safe.minX, manualOrigin.x), max(safe.minX, safe.maxX - frame.width)),
                y: min(max(safe.minY, manualOrigin.y), max(safe.minY, safe.maxY - frame.height))
            )
        }
        frame.origin.x = (frame.origin.x * scale).rounded() / scale
        frame.origin.y = (frame.origin.y * scale).rounded() / scale
        toolbar.frame = frame
    }

    private func dragToolbar(mouseInWindow: CGPoint, phase: NSEvent.Phase) {
        if phase == .began {
            toolbarDragStartMouse = mouseInWindow
            toolbarDragStartOrigin = toolbar.frame.origin
        }
        let visible = screen.visibleFrame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        let safe = visible.insetBy(dx: 4, dy: 4)
        let size = toolbar.frame.size
        let proposedX = toolbarDragStartOrigin.x + mouseInWindow.x - toolbarDragStartMouse.x
        let proposedY = toolbarDragStartOrigin.y + mouseInWindow.y - toolbarDragStartMouse.y
        let clamped = CGPoint(
            x: min(max(safe.minX, proposedX), max(safe.minX, safe.maxX - size.width)),
            y: min(max(safe.minY, proposedY), max(safe.minY, safe.maxY - size.height))
        )
        toolbarManualOrigin = clamped
        toolbar.frame.origin = clamped
    }

    private func handle(at point: CGPoint) -> SelectionHandle? {
        CaptureSelectionGeometry.handle(
            at: point,
            in: selection,
            tolerance: 8,
            outerTolerance: 14,
            cornerSpan: 16
        )
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if toolbarInteractiveFrame.contains(point) { return super.hitTest(point) }
        if handle(at: point) != nil { return self }
        if selection.contains(point) { return canvas.hitTest(point) ?? canvas }
        return self
    }

    override func resetCursorRects() {
        let innerX = min(8, selection.width * 0.28)
        let innerY = min(8, selection.height * 0.28)
        let outer: CGFloat = 14
        let cornerX = min(16, selection.width * 0.30)
        let cornerY = min(16, selection.height * 0.30)

        let edgeRects: [(SelectionHandle, CGRect)] = [
            (.top, CGRect(x: selection.minX + cornerX, y: selection.maxY - innerY,
                          width: max(0, selection.width - cornerX * 2), height: innerY + outer)),
            (.bottom, CGRect(x: selection.minX + cornerX, y: selection.minY - outer,
                             width: max(0, selection.width - cornerX * 2), height: innerY + outer)),
            (.left, CGRect(x: selection.minX - outer, y: selection.minY + cornerY,
                           width: innerX + outer, height: max(0, selection.height - cornerY * 2))),
            (.right, CGRect(x: selection.maxX - innerX, y: selection.minY + cornerY,
                            width: innerX + outer, height: max(0, selection.height - cornerY * 2)))
        ]
        for (item, rect) in edgeRects where !rect.isEmpty {
            addCursorRect(rect, cursor: item.resizeCursor)
        }
        let cornerRects: [(SelectionHandle, CGRect)] = [
            (.topLeft, CGRect(x: selection.minX - outer, y: selection.maxY - cornerY,
                              width: outer + cornerX, height: outer + cornerY)),
            (.topRight, CGRect(x: selection.maxX - cornerX, y: selection.maxY - cornerY,
                               width: outer + cornerX, height: outer + cornerY)),
            (.bottomLeft, CGRect(x: selection.minX - outer, y: selection.minY - outer,
                                 width: outer + cornerX, height: outer + cornerY)),
            (.bottomRight, CGRect(x: selection.maxX - cornerX, y: selection.minY - outer,
                                  width: outer + cornerX, height: outer + cornerY))
        ]
        for (item, rect) in cornerRects where !rect.isEmpty {
            addCursorRect(rect, cursor: item.resizeCursor)
        }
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

    private func isPointerOverHigherWindow(_ event: NSEvent) -> Bool {
        guard let window else { return false }
        let screenPoint = window.convertPoint(toScreen: event.locationInWindow)
        let topWindowNumber = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
        return topWindowNumber != 0 && topWindowNumber != window.windowNumber
    }

    private func preferredCursor(at point: CGPoint) -> NSCursor? {
        if let dragHandle { return dragHandle.resizeCursor }
        if selecting { return .crosshair }
        if toolbarInteractiveFrame.contains(point) {
            if let hit = super.hitTest(point), hit is ToolbarDragNSView {
                return .openHand
            }
            return .arrow
        }
        if let hit = handle(at: point) { return hit.resizeCursor }
        if !selection.contains(point) { return .arrow }
        return nil
    }

    private func updateCursor(at point: CGPoint) {
        if let cursor = preferredCursor(at: point) {
            cursor.set()
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if isPointerOverHigherWindow(event) {
            NSCursor.arrow.set()
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if let cursor = preferredCursor(at: point) {
            cursor.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard !isLiveDraggingSelection else { return }
        if isPointerOverHigherWindow(event) {
            if hoveredHandle != nil {
                hoveredHandle = nil
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                decoration.update(
                    selection: selection,
                    bounds: bounds,
                    scale: max(1, screen.backingScaleFactor),
                    activeHandle: dragHandle
                )
                CATransaction.commit()
            }
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        let nextHover: SelectionHandle? = toolbarInteractiveFrame.contains(point) ? nil : handle(at: point)
        if nextHover != hoveredHandle {
            hoveredHandle = nextHover
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            decoration.update(
                selection: selection,
                bounds: bounds,
                scale: max(1, screen.backingScaleFactor),
                activeHandle: dragHandle ?? hoveredHandle
            )
            CATransaction.commit()
        }
        updateCursor(at: point)
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredHandle != nil {
            hoveredHandle = nil
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            decoration.update(
                selection: selection,
                bounds: bounds,
                scale: max(1, screen.backingScaleFactor),
                activeHandle: dragHandle
            )
            CATransaction.commit()
        }
        if !isLiveDraggingSelection {
            NSCursor.arrow.set()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !selection.contains(point) && !toolbarInteractiveFrame.contains(point) {
            model.discardDraft()
            return
        }
        super.rightMouseDown(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard !model.isBusy else { return }
        canvas.applyPendingToolbarStyle()
        canvas.commitPendingText()
        window?.makeFirstResponder(self)
        startPoint = convert(event.locationInWindow, from: nil)
        currentDragPoint = startPoint
        lastDragPoint = startPoint
        activeDragModifiers = event.modifierFlags
        isSpaceDownDuringSelect = false
        startRect = selection
        dragHandle = handle(at: startPoint)
        hoveredHandle = dragHandle
        selecting = dragHandle == nil
        beginInteractiveSelectionDrag()
        updateCursor(at: startPoint)
    }

    override func mouseDragged(with event: NSEvent) {
        guard !model.isBusy else { return }
        let point = convert(event.locationInWindow, from: nil)
        activeDragModifiers = event.modifierFlags
        applyInteractiveDrag(at: point, modifiers: event.modifierFlags)
        lastDragPoint = point
        updateCursor(at: point)
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard isLiveDraggingSelection, dragHandle != nil || selecting else { return }
        activeDragModifiers = event.modifierFlags
        applyInteractiveDrag(at: lastDragPoint, modifiers: event.modifierFlags)
    }

    private func applyInteractiveDrag(at point: CGPoint, modifiers: NSEvent.ModifierFlags) {
        if let dragHandle {
            let lockedRatio: CGFloat? = modifiers.contains(.shift) && startRect.height > 1
                ? startRect.width / startRect.height
                : nil
            let next = CaptureSelectionGeometry.resized(
                startRect,
                handle: dragHandle,
                delta: CGSize(width: point.x - startPoint.x, height: point.y - startPoint.y),
                bounds: bounds,
                aspectRatio: lockedRatio,
                fromCenter: modifiers.contains(.option)
            )
            updateInteractiveSelection(next)
        } else if selecting {
            let spaceHeld = isSpaceDownDuringSelect ||
                CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(49))
            if spaceHeld {
                let delta = CGSize(width: point.x - lastDragPoint.x, height: point.y - lastDragPoint.y)
                let moved = CaptureSelectionGeometry.translatedDrag(
                    start: startPoint,
                    current: currentDragPoint,
                    by: delta,
                    bounds: bounds,
                    fromCenter: modifiers.contains(.option),
                    lockSquare: modifiers.contains(.shift)
                )
                startPoint = moved.start
                currentDragPoint = moved.current
            } else {
                currentDragPoint = point
            }
            let rect = CaptureSelectionGeometry.dragSelectionRect(
                from: startPoint,
                to: currentDragPoint,
                bounds: bounds,
                lockSquare: modifiers.contains(.shift),
                fromCenter: modifiers.contains(.option)
            )
            if rect.width >= 3 || rect.height >= 3 {
                updateInteractiveSelection(rect)
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard isLiveDraggingSelection else { return }
        let point = convert(event.locationInWindow, from: nil)
        activeDragModifiers = event.modifierFlags
        // A click without a meaningful drag keeps the current selection.
        var finalRect = dragStartCommittedSelection
        if let dragHandle {
            let lockedRatio: CGFloat? = activeDragModifiers.contains(.shift) && startRect.height > 1
                ? startRect.width / startRect.height
                : nil
            finalRect = CaptureSelectionGeometry.resized(
                startRect,
                handle: dragHandle,
                delta: CGSize(width: point.x - startPoint.x, height: point.y - startPoint.y),
                bounds: bounds,
                aspectRatio: lockedRatio,
                fromCenter: activeDragModifiers.contains(.option)
            )
        } else if selecting {
            let spaceHeld = isSpaceDownDuringSelect ||
                CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(49))
            if spaceHeld {
                let delta = CGSize(width: point.x - lastDragPoint.x, height: point.y - lastDragPoint.y)
                let moved = CaptureSelectionGeometry.translatedDrag(
                    start: startPoint,
                    current: currentDragPoint,
                    by: delta,
                    bounds: bounds,
                    fromCenter: activeDragModifiers.contains(.option),
                    lockSquare: activeDragModifiers.contains(.shift)
                )
                startPoint = moved.start
                currentDragPoint = moved.current
            } else {
                currentDragPoint = point
            }
            let rect = CaptureSelectionGeometry.dragSelectionRect(
                from: startPoint,
                to: currentDragPoint,
                bounds: bounds,
                lockSquare: activeDragModifiers.contains(.shift),
                fromCenter: activeDragModifiers.contains(.option)
            )
            if rect.width >= 8 && rect.height >= 8 { finalRect = rect }
        }
        selecting = false
        dragHandle = nil
        isSpaceDownDuringSelect = false
        finishInteractiveSelectionDrag(finalRect: finalRect)
        hoveredHandle = toolbarInteractiveFrame.contains(point) ? nil : handle(at: point)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        decoration.update(
            selection: selection,
            bounds: bounds,
            scale: max(1, screen.backingScaleFactor),
            activeHandle: hoveredHandle
        )
        CATransaction.commit()
        window?.makeFirstResponder(canvas)
        window?.invalidateCursorRects(for: self)
        window?.invalidateCursorRects(for: canvas)
        updateCursor(at: point)
    }

    private func beginInteractiveSelectionDrag() {
        guard !isLiveDraggingSelection else { return }
        isLiveDraggingSelection = true
        dragStartCommittedSelection = selection
        toolbarManualOrigin = nil
        // When there are no annotations, hide the canvas so the GPU-backed
        // full-screen snapshot shows through 1:1 with zero per-frame cropping
        // or sub-pixel stretch jitter.
        if model.marks.isEmpty {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            // The canvas also owns annotation clicks; hide only its drawing,
            // never its hit-testing.
            canvas.alphaValue = 0.001
            CATransaction.commit()
        }
    }

    private func updateInteractiveSelection(_ rawRect: CGRect, isMove: Bool = false) {
        // Keep the exact pointer-tracked rectangle while dragging. Snapping
        // every live edge to pixels makes the border visibly stutter; the
        // final rect is aligned once, on mouse-up.
        let next = rawRect
        guard next != selection else { return }
        selection = next
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !toolbarHiddenForDrag {
            toolbarHiddenForDrag = true
            toolbar.isHidden = true
        }
        if !model.marks.isEmpty {
            // Re-cropping the frozen snapshot and remapping marks atomically
            // keeps annotations pinned to real screen pixels during both move
            // and resize without bitmap stretch distortion.
            scheduleLiveCanvasPreview(selection)
        }
        syncSelectionChrome()
        CATransaction.commit()
    }

    private func scheduleLiveCanvasPreview(_ rect: CGRect) {
        pendingLivePreviewRect = rect
        guard !livePreviewScheduled else { return }
        livePreviewScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.livePreviewScheduled = false
            guard let pending = self.pendingLivePreviewRect else { return }
            self.pendingLivePreviewRect = nil
            guard self.isLiveDraggingSelection else { return }
            self.updateLiveCanvasPreview(pending)
        }
    }

    private func updateLiveCanvasPreview(_ rect: CGRect) {
        // Marks are relative to the capture, so a live resize crops the frozen
        // screen and remaps annotations now rather than waiting for mouse-up.
        guard let image = CaptureSelectionGeometry.crop(snapshot, rect: rect, displaySize: bounds.size) else {
            return
        }
        let remapped = model.marks.map {
            CaptureSelectionGeometry.remap($0, from: dragStartCommittedSelection, to: rect)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.alphaValue = 1
        canvas.frame = rect
        canvas.configure(image: image, marks: remapped, tool: model.tool, color: model.markColor,
            zoom: model.zoomFactor, resetID: model.viewportResetID, movesWindow: false,
            enabled: false, inPlace: true, filledShapes: model.fillShapes,
            lineWidthPoints: model.markLineWidthPoints, numberSizePoints: model.numberSizePoints,
            nextNumberValue: model.nextNumberValue,
            arrowDoubleHeaded: model.arrowDoubleHeaded,
            textFontSize: model.textFontSize, textPresentation: model.textPresentation,
            maskStyle: model.maskStyle, maskSizePoints: model.maskSizePoints,
            spotlightStrength: model.spotlightStrength)
        CATransaction.commit()
    }

    private func finishInteractiveSelectionDrag(finalRect rawRect: CGRect, isMove: Bool = false) {
        let aligned = CaptureSelectionGeometry.pixelAligned(
            rawRect, scale: screen.backingScaleFactor, bounds: bounds
        )
        let previous = dragStartCommittedSelection
        isLiveDraggingSelection = false
        pendingLivePreviewRect = nil
        toolbarHiddenForDrag = false
        toolbar.isHidden = false
        if aligned == previous {
            selection = previous
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvas.alphaValue = 1
            canvas.frame = selection
            syncSelectionChrome()
            CATransaction.commit()
            if !model.marks.isEmpty {
                refresh()
            }
            return
        }
        selection = aligned
        commitSelection(aligned, from: previous)
    }

    private func changeSelection(_ rect: CGRect) {
        let aligned = CaptureSelectionGeometry.pixelAligned(
            rect, scale: screen.backingScaleFactor, bounds: bounds
        )
        guard aligned != selection else { return }
        let previous = selection
        selection = aligned
        commitSelection(aligned, from: previous)
    }

    private func commitSelection(_ rect: CGRect, from previous: CGRect) {
        toolbarManualOrigin = nil
        endSpacePreview(restoreVisibility: false)
        guard let image = CaptureSelectionGeometry.crop(snapshot, rect: rect, displaySize: bounds.size) else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvas.alphaValue = 1
            syncSelectionChrome()
            CATransaction.commit()
            return
        }
        let global = rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        SelectionRegionMemory.save(global)
        model.updateCaptureRegion(image, rect: global) { CaptureSelectionGeometry.remap($0, from: previous, to: rect) }
        // Apply synchronously right now so canvas, shade, border, and toolbar
        // never spend a single frame out of sync.
        refresh()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.alphaValue = 1
        CATransaction.commit()
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49, selecting {
            isSpaceDownDuringSelect = true
            return
        }
        if event.keyCode == 49,
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if let result = model.imageTranslation, !model.isBusy {
                if !event.isARepeat && result.showsTranslation {
                    beginSpacePreview()
                }
            }
            // Swallow Space so holding Space to drag the selection never triggers NSBeep().
            return
        }
        if event.keyCode == 53 { model.discardDraft(); return }
        if event.keyCode == 36 || event.keyCode == 76 { model.confirmDraft(); return }
        if event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let key = event.charactersIgnoringModifiers?.lowercased() {
            // Digits follow the toolbar order, so key n is the n-th button.
            if let tool = MarkTool.forShortcut(key) {
                model.tool = tool
                return
            }
            if key == "o" {
                model.recognizeInWindow()
                return
            }
            if key == "s" {
                if !event.isARepeat { model.captureScrolling(.manual) }
                return
            }
            if key == "t" {
                model.requestPin()
                return
            }
        }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1 / screen.backingScaleFactor
        let resizeWithOption = event.modifierFlags.contains(.option) &&
            event.modifierFlags.intersection([.command, .control]).isEmpty
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch event.keyCode {
        case 123: dx = -step
        case 124: dx = step
        case 125: dy = -step
        case 126: dy = step
        default: super.keyDown(with: event); return
        }
        if !model.isBusy {
            if resizeWithOption {
                let handle: SelectionHandle = dx != 0 ? .right : .top
                let next = CaptureSelectionGeometry.resized(
                    selection,
                    handle: handle,
                    delta: CGSize(width: dx, height: dy),
                    bounds: bounds
                )
                changeSelection(next)
            } else {
                changeSelection(CaptureSelectionGeometry.clamped(selection.offsetBy(dx: dx, dy: dy), to: bounds))
            }
            window?.invalidateCursorRects(for: self)
            window?.invalidateCursorRects(for: canvas)
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49, isSpaceDownDuringSelect {
            isSpaceDownDuringSelect = false
            return
        }
        if event.keyCode == 49, holdingSpacePreview {
            endSpacePreview(restoreVisibility: true)
            return
        }
        super.keyUp(with: event)
    }

    private func beginSpacePreview() {
        guard !holdingSpacePreview else { return }
        holdingSpacePreview = true
        model.setImageTranslationVisible(false)
        spaceReleaseMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyUp) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 49 {
                MainActor.assumeIsolated {
                    self.endSpacePreview(restoreVisibility: true)
                }
            }
            return event
        }
    }

    func teardown() {
        endSpacePreview(restoreVisibility: false)
        subscription?.cancel()
        subscription = nil
        toolbar?.rootView = AnyView(EmptyView())
        toolbar?.removeFromSuperview()
    }

    func endSpacePreview(restoreVisibility: Bool) {
        if let spaceReleaseMonitor {
            NSEvent.removeMonitor(spaceReleaseMonitor)
            self.spaceReleaseMonitor = nil
        }
        guard holdingSpacePreview else { return }
        holdingSpacePreview = false
        if restoreVisibility, model.imageTranslation != nil {
            model.setImageTranslationVisible(true)
        }
    }
}

private struct ScreenCaptureToolbar: View {
    @ObservedObject var model: AppModel
    var onDragToolbar: ((CGPoint, NSEvent.Phase) -> Void)? = nil
    var body: some View {
        VStack(spacing: 0) {
            Color.clear
                .frame(height: AnnotationToolbar.hoverSpace)
                .allowsHitTesting(false)
            AnnotationToolbar(model: model, showsSelectionTools: true, showsChevrons: false,
                              onDragToolbar: onDragToolbar)
        }
        .fixedSize()
    }
}

/// GPU-backed frozen screen snapshot view placed strictly beneath the canvas and shade veil.
private final class SelectionSnapshotView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.contentsGravity = .resize
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(cgImage: CGImage?, scale: CGFloat) {
        layer?.contentsScale = max(1, scale)
        layer?.contents = cgImage
    }
}

/// GPU-backed dimming veil using an even-odd CAShapeLayer cutout so resizing
/// the selection updates in sub-millisecond time without CPU full-screen draws.
private final class SelectionShadeView: NSView {
    private let maskLayer = CAShapeLayer()
    private var currentSelection = CGRect.zero

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        maskLayer.fillRule = .evenOdd
        maskLayer.fillColor = SelectionChrome.mask.cgColor
        layer?.addSublayer(maskLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        update(selection: currentSelection)
    }

    func update(selection: CGRect) {
        currentSelection = selection
        guard !bounds.isEmpty else {
            maskLayer.path = nil
            return
        }
        maskLayer.frame = bounds
        let path = CGMutablePath()
        path.addRect(bounds)
        if !selection.isEmpty {
            path.addRect(selection)
        }
        maskLayer.path = path
    }
}

/// Pure Core Animation selection border, resize handles, active-edge highlight,
/// and `W × H` size badge. Updates in sub-millisecond GPU time with zero
/// full-screen CPU rasterization while stretching.
private final class SelectionDecorationView: NSView {
    private let outerBorderLayer = CAShapeLayer()
    private let borderLayer = CAShapeLayer()
    private let activeEdgeLayer = CAShapeLayer()
    private var handleLayers: [SelectionHandle: CAShapeLayer] = [:]
    private let badgeBackground = CALayer()
    private let badgeLayer = CATextLayer()
    private static let badgeFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        guard let root = layer else { return }

        outerBorderLayer.fillColor = nil
        outerBorderLayer.strokeColor = SelectionChrome.outerContrast.cgColor
        outerBorderLayer.lineWidth = 2.4
        root.addSublayer(outerBorderLayer)

        borderLayer.fillColor = nil
        borderLayer.strokeColor = SelectionChrome.accent.cgColor
        borderLayer.lineWidth = 1.5
        root.addSublayer(borderLayer)

        activeEdgeLayer.fillColor = nil
        activeEdgeLayer.strokeColor = SelectionChrome.accent.cgColor
        activeEdgeLayer.lineWidth = 2.6
        activeEdgeLayer.lineCap = .round
        activeEdgeLayer.isHidden = true
        root.addSublayer(activeEdgeLayer)

        for handle in SelectionHandle.allCases {
            let item = CAShapeLayer()
            item.shadowColor = NSColor.black.withAlphaComponent(0.28).cgColor
            item.shadowOffset = CGSize(width: 0, height: -0.5)
            item.shadowRadius = 1.5
            item.shadowOpacity = 1
            root.addSublayer(item)
            handleLayers[handle] = item
        }

        badgeBackground.cornerRadius = 6
        badgeBackground.backgroundColor = NSColor(srgbRed: 0.082, green: 0.094, blue: 0.118, alpha: 0.88).cgColor
        badgeBackground.borderColor = NSColor.white.withAlphaComponent(0.14).cgColor
        badgeBackground.borderWidth = 0.75
        root.addSublayer(badgeBackground)

        badgeLayer.font = Self.badgeFont
        badgeLayer.fontSize = 10.5
        badgeLayer.foregroundColor = NSColor.white.cgColor
        badgeLayer.alignmentMode = .center
        badgeBackground.addSublayer(badgeLayer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(selection: CGRect, bounds rectBounds: CGRect, scale: CGFloat,
                activeHandle: SelectionHandle?) {
        let contentScale = max(1, scale)
        outerBorderLayer.frame = rectBounds
        borderLayer.frame = rectBounds
        activeEdgeLayer.frame = rectBounds
        badgeLayer.contentsScale = contentScale

        guard !selection.isEmpty, selection.width > 0, selection.height > 0 else {
            outerBorderLayer.isHidden = true
            borderLayer.isHidden = true
            activeEdgeLayer.isHidden = true
            handleLayers.values.forEach { $0.isHidden = true }
            badgeBackground.isHidden = true
            return
        }

        outerBorderLayer.isHidden = false
        outerBorderLayer.strokeColor = SelectionChrome.outerContrast.cgColor
        outerBorderLayer.path = CGPath(rect: selection.insetBy(dx: 0.5, dy: 0.5), transform: nil)
        borderLayer.isHidden = false
        borderLayer.strokeColor = SelectionChrome.accent.cgColor
        borderLayer.path = CGPath(rect: selection.insetBy(dx: 0.75, dy: 0.75), transform: nil)
        activeEdgeLayer.strokeColor = SelectionChrome.accent.cgColor

        if let activeHandle, !activeHandle.isCorner {
            let edgePath = CGMutablePath()
            switch activeHandle {
            case .top:
                edgePath.move(to: CGPoint(x: selection.minX, y: selection.maxY - 0.75))
                edgePath.addLine(to: CGPoint(x: selection.maxX, y: selection.maxY - 0.75))
            case .bottom:
                edgePath.move(to: CGPoint(x: selection.minX, y: selection.minY + 0.75))
                edgePath.addLine(to: CGPoint(x: selection.maxX, y: selection.minY + 0.75))
            case .left:
                edgePath.move(to: CGPoint(x: selection.minX + 0.75, y: selection.minY))
                edgePath.addLine(to: CGPoint(x: selection.minX + 0.75, y: selection.maxY))
            case .right:
                edgePath.move(to: CGPoint(x: selection.maxX - 0.75, y: selection.minY))
                edgePath.addLine(to: CGPoint(x: selection.maxX - 0.75, y: selection.maxY))
            default:
                break
            }
            activeEdgeLayer.path = edgePath
            activeEdgeLayer.isHidden = false
        } else {
            activeEdgeLayer.isHidden = true
        }

        let showCorners = selection.width >= 20 && selection.height >= 20
        let showHorizontalEdges = selection.width >= 48
        let showVerticalEdges = selection.height >= 48

        for handle in SelectionHandle.allCases {
            guard let item = handleLayers[handle] else { continue }
            item.frame = rectBounds
            let visible: Bool
            switch handle {
            case .topLeft, .topRight, .bottomRight, .bottomLeft:
                visible = showCorners
            case .top, .bottom:
                visible = showHorizontalEdges
            case .left, .right:
                visible = showVerticalEdges
            }
            item.isHidden = !visible
            guard visible else { continue }

            let isActive = handle == activeHandle
            let point = CaptureSelectionGeometry.visibleHandlePoint(
                for: handle, in: selection, bounds: rectBounds, inset: 5
            )
            if handle.isCorner {
                let radius: CGFloat = isActive ? 5.0 : 4.0
                let dot = CGRect(x: point.x - radius, y: point.y - radius,
                                 width: radius * 2, height: radius * 2)
                item.path = CGPath(ellipseIn: dot, transform: nil)
                item.fillColor = isActive
                    ? SelectionChrome.accent.cgColor
                    : NSColor.white.withAlphaComponent(0.98).cgColor
                item.strokeColor = isActive
                    ? NSColor.white.cgColor
                    : SelectionChrome.accent.cgColor
                item.lineWidth = isActive ? 1.8 : 1.5
            } else {
                let horizontal = handle == .top || handle == .bottom
                let length: CGFloat = isActive ? 22 : 16
                let thickness: CGFloat = isActive ? 4.6 : 3.6
                let grip = CGRect(
                    x: point.x - (horizontal ? length / 2 : thickness / 2),
                    y: point.y - (horizontal ? thickness / 2 : length / 2),
                    width: horizontal ? length : thickness,
                    height: horizontal ? thickness : length
                )
                item.path = CGPath(
                    roundedRect: grip,
                    cornerWidth: thickness / 2,
                    cornerHeight: thickness / 2,
                    transform: nil
                )
                item.fillColor = isActive
                    ? SelectionChrome.accent.cgColor
                    : NSColor.white.withAlphaComponent(0.96).cgColor
                item.strokeColor = isActive
                    ? NSColor.white.cgColor
                    : SelectionChrome.accent.withAlphaComponent(0.92).cgColor
                item.lineWidth = isActive ? 1.5 : 1.1
            }
        }

        let text = "\(Int((selection.width * contentScale).rounded())) × \(Int((selection.height * contentScale).rounded()))"
        let attributes: [NSAttributedString.Key: Any] = [.font: Self.badgeFont]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let pillSize = CGSize(width: textSize.width + 14, height: textSize.height + 6)
        let badge = CaptureSelectionGeometry.sizeBadgeRect(
            for: selection,
            badgeSize: pillSize,
            bounds: rectBounds,
            margin: 6,
            preferAbove: true
        )
        badgeBackground.isHidden = false
        badgeBackground.frame = badge
        badgeLayer.frame = CGRect(
            x: 7,
            y: (badge.height - textSize.height) / 2,
            width: textSize.width,
            height: textSize.height
        )
        badgeLayer.string = text
        setAccessibilityLabel(text)
    }
}

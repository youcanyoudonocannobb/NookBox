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
        panel.title = "NookBox · 选区编辑"
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .black
        panel.isOpaque = true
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
        window.displayIfNeeded()
        window.orderFrontRegardless()
        CATransaction.flush()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view.canvas)
    }

    func hide() { window.orderOut(nil) }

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
        var rect = toolbar.frame
        rect.size.height = max(20, rect.size.height - AnnotationToolbar.hoverSpace)
        return rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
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

        toolbar = NSHostingView(rootView: AnyView(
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
            switch phase {
            case .began:
                self.startRect = self.selection
                self.startPoint = event.locationInWindow
                self.beginInteractiveSelectionDrag()
            case .changed:
                let delta = CGSize(width: event.locationInWindow.x - self.startPoint.x,
                                   height: event.locationInWindow.y - self.startPoint.y)
                let moved = CaptureSelectionGeometry.clamped(
                    self.startRect.offsetBy(dx: delta.width, dy: delta.height), to: self.bounds
                )
                self.updateInteractiveSelection(moved, isMove: true)
            case .ended:
                let delta = CGSize(width: event.locationInWindow.x - self.startPoint.x,
                                   height: event.locationInWindow.y - self.startPoint.y)
                let moved = CaptureSelectionGeometry.clamped(
                    self.startRect.offsetBy(dx: delta.width, dy: delta.height), to: self.bounds
                )
                self.finishInteractiveSelectionDrag(finalRect: moved, isMove: true)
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
        decoration.selection = chromeRect
        decoration.activeHandle = dragHandle ?? hoveredHandle
        decoration.scale = scale
        decoration.needsDisplay = true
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
        CaptureSelectionGeometry.handle(at: point, in: selection, tolerance: 9)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if toolbar.frame.contains(point) { return super.hitTest(point) }
        if handle(at: point) != nil { return self }
        if selection.contains(point) { return canvas.hitTest(point) ?? canvas }
        return self
    }

    override func resetCursorRects() {
        let band: CGFloat = 9
        let edgeRects: [(SelectionHandle, CGRect)] = [
            (.top, CGRect(x: selection.minX, y: selection.maxY - band,
                          width: selection.width, height: band * 2)),
            (.bottom, CGRect(x: selection.minX, y: selection.minY - band,
                             width: selection.width, height: band * 2)),
            (.left, CGRect(x: selection.minX - band, y: selection.minY,
                           width: band * 2, height: selection.height)),
            (.right, CGRect(x: selection.maxX - band, y: selection.minY,
                            width: band * 2, height: selection.height))
        ]
        for (item, rect) in edgeRects {
            addCursorRect(rect, cursor: item.resizeCursor)
        }
        for item in SelectionHandle.allCases where item.isCorner {
            let point = item.point(in: selection)
            addCursorRect(CGRect(x: point.x - band, y: point.y - band,
                                 width: band * 2, height: band * 2),
                          cursor: item.resizeCursor)
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        ))
    }

    override func mouseMoved(with event: NSEvent) {
        guard !isLiveDraggingSelection else { return }
        let point = convert(event.locationInWindow, from: nil)
        let nextHover: SelectionHandle? = toolbar.frame.contains(point) ? nil : handle(at: point)
        if nextHover != hoveredHandle {
            hoveredHandle = nextHover
            decoration.activeHandle = dragHandle ?? hoveredHandle
            decoration.needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        guard hoveredHandle != nil else { return }
        hoveredHandle = nil
        decoration.activeHandle = dragHandle
        decoration.needsDisplay = true
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if !selection.contains(point) && !toolbar.frame.contains(point) {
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
        startPoint = event.locationInWindow
        lastDragPoint = startPoint
        activeDragModifiers = event.modifierFlags
        isSpaceDownDuringSelect = false
        startRect = selection
        dragHandle = handle(at: startPoint)
        hoveredHandle = dragHandle
        selecting = dragHandle == nil
        beginInteractiveSelectionDrag()
    }

    override func mouseDragged(with event: NSEvent) {
        guard !model.isBusy else { return }
        let point = event.locationInWindow
        activeDragModifiers = event.modifierFlags
        applyInteractiveDrag(at: point, modifiers: event.modifierFlags)
        lastDragPoint = point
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
                    current: lastDragPoint,
                    by: delta,
                    bounds: bounds,
                    fromCenter: modifiers.contains(.option),
                    lockSquare: modifiers.contains(.shift)
                )
                startPoint = moved.start
            }
            let rect = CaptureSelectionGeometry.dragSelectionRect(
                from: startPoint,
                to: point,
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
        let point = event.locationInWindow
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
            let rect = CaptureSelectionGeometry.dragSelectionRect(
                from: startPoint,
                to: point,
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
        window?.makeFirstResponder(canvas)
        window?.invalidateCursorRects(for: self)
    }

    private func beginInteractiveSelectionDrag() {
        guard !isLiveDraggingSelection else { return }
        isLiveDraggingSelection = true
        dragStartCommittedSelection = selection
        toolbarManualOrigin = nil
        // When there are no marks or translation overlays, hide the canvas so
        // the GPU-backed full-screen snapshot shows through directly with zero
        // per-frame cropping or sub-pixel stretch jitter.
        if model.marks.isEmpty && model.imageTranslation == nil {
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
        if isMove, !model.marks.isEmpty {
            // Resizing the frame is a pure GPU transform, so the visible
            // selection follows the pointer immediately. Re-rendering the
            // annotated bitmap is deferred to one update per run-loop turn.
            canvas.alphaValue = 1
            canvas.frame = selection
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
        canvas.alphaValue = 1
        canvas.frame = rect
        canvas.configure(image: image, marks: remapped, tool: model.tool, color: model.markColor,
            zoom: model.zoomFactor, resetID: model.viewportResetID, movesWindow: false,
            enabled: false, inPlace: true, filledShapes: model.fillShapes,
            lineWidthPoints: model.markLineWidthPoints, numberSizePoints: model.numberSizePoints,
            arrowDoubleHeaded: model.arrowDoubleHeaded,
            textFontSize: model.textFontSize, textPresentation: model.textPresentation,
            maskStyle: model.maskStyle, maskSizePoints: model.maskSizePoints,
            spotlightStrength: model.spotlightStrength)
    }

    private func finishInteractiveSelectionDrag(finalRect rawRect: CGRect, isMove: Bool = false) {
        let aligned = CaptureSelectionGeometry.pixelAligned(
            rawRect, scale: screen.backingScaleFactor, bounds: bounds
        )
        let previous = dragStartCommittedSelection
        isLiveDraggingSelection = false
        pendingLivePreviewRect = nil
        if aligned == previous {
            selection = previous
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            canvas.alphaValue = 1
            canvas.frame = selection
            syncSelectionChrome()
            CATransaction.commit()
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
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
           let result = model.imageTranslation,
           !model.isBusy {
            if !event.isARepeat && result.showsTranslation {
                beginSpacePreview()
            }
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

    private func endSpacePreview(restoreVisibility: Bool) {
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
            Color.clear.frame(height: AnnotationToolbar.hoverSpace)
            AnnotationToolbar(model: model, showsSelectionTools: false, showsChevrons: false,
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

private final class SelectionDecorationView: NSView {
    var selection = CGRect.zero
    var scale: CGFloat = 1
    var activeHandle: SelectionHandle?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        if let context = NSGraphicsContext.current?.cgContext {
            SelectionChrome.draw(in: selection, context: context, activeHandle: activeHandle)
        }
        let text = "\(Int((selection.width * scale).rounded())) × \(Int((selection.height * scale).rounded())) px" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let badge = CaptureSelectionGeometry.sizeBadgeRect(
            for: selection,
            badgeSize: CGSize(width: size.width + 16, height: size.height + 7),
            bounds: bounds,
            margin: 6,
            preferAbove: true
        )
        NSColor(srgbRed: 0.082, green: 0.094, blue: 0.118, alpha: 0.92).setFill()
        NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6).fill()
        NSColor.white.withAlphaComponent(0.15).setStroke()
        let badgeBorder = NSBezierPath(roundedRect: badge, xRadius: 6, yRadius: 6)
        badgeBorder.lineWidth = 0.8
        badgeBorder.stroke()
        text.draw(at: CGPoint(x: badge.minX + 8,
                              y: badge.minY + (badge.height - size.height) / 2),
                  withAttributes: attributes)
        setAccessibilityLabel(text as String)
    }
}

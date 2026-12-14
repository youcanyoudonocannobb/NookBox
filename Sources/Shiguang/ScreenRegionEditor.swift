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
    private var dragHandle: SelectionHandle?
    private var selecting = false
    private var subscription: AnyCancellable?
    private var refreshScheduled = false
    private var cachedToolbarSize = CGSize.zero
    private var toolbarManualOrigin: CGPoint?
    private var toolbarDragStartMouse = CGPoint.zero
    private var toolbarDragStartOrigin = CGPoint.zero
    private var holdingSpacePreview = false
    private var spaceReleaseMonitor: Any?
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
        self.selection = selection
        self.model = model
        super.init(frame: CGRect(origin: .zero, size: screen.frame.size))
        toolbar = NSHostingView(rootView: AnyView(
            ScreenCaptureToolbar(model: model) { [weak self] mouseInWindow, phase in
                self?.dragToolbar(mouseInWindow: mouseInWindow, phase: phase)
            }
            .environment(\.locale, model.appLanguage.locale)
        ))
        addSubview(canvas)
        addSubview(decoration)
        addSubview(toolbar)
        // Moving, deleting, re-editing and restyling marks all go through the
        // model; only creating marks was wired here before, so existing marks
        // could not be moved in the on-screen editor.
        canvas.bindAnnotationEditing(to: model)
        canvas.onEscape = { [weak model] in model?.discardDraft() }
        canvas.onZoom = { [weak model] in model?.zoomFactor = $0 }
        canvas.onSelectionDrag = { [weak self] event, phase in
            guard let self, !model.isBusy else { return }
            if phase == .began { self.startRect = self.selection; self.startPoint = event.locationInWindow }
            let delta = CGSize(width: event.locationInWindow.x - self.startPoint.x, height: event.locationInWindow.y - self.startPoint.y)
            self.changeSelection(CaptureSelectionGeometry.clamped(self.startRect.offsetBy(dx: delta.width, dy: delta.height), to: self.bounds))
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
        canvas.frame = selection
        canvas.configure(image: image, marks: model.marks, tool: model.tool, color: model.markColor,
            zoom: model.zoomFactor, resetID: model.viewportResetID, movesWindow: false,
            enabled: !model.isBusy, inPlace: true, filledShapes: model.fillShapes,
            lineWidthPoints: model.markLineWidthPoints, numberSizePoints: model.numberSizePoints,
            arrowDoubleHeaded: model.arrowDoubleHeaded,
            textFontSize: model.textFontSize, textPresentation: model.textPresentation,
            maskStyle: model.maskStyle, maskSizePoints: model.maskSizePoints,
            spotlightStrength: model.spotlightStrength)
        decoration.frame = bounds
        decoration.selection = selection
        decoration.scale = screen.backingScaleFactor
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
        var frame = CaptureSelectionGeometry.toolbarFrame(
            selection: selection, size: barSize, visible: visible, horizontal: .center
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
        toolbar.frame = frame
        needsDisplay = true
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

    override func draw(_ dirtyRect: NSRect) {
        snapshot.draw(in: bounds)
        let shade = NSBezierPath(rect: bounds)
        shade.appendRect(selection)
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.42).setFill()
        shade.fill()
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

    override func mouseDown(with event: NSEvent) {
        guard !model.isBusy else { return }
        canvas.applyPendingToolbarStyle()
        canvas.commitPendingText()
        window?.makeFirstResponder(self)
        startPoint = event.locationInWindow
        startRect = selection
        dragHandle = handle(at: startPoint)
        selecting = dragHandle == nil
    }

    override func mouseDragged(with event: NSEvent) {
        guard !model.isBusy else { return }
        let point = event.locationInWindow
        if let dragHandle {
            changeSelection(CaptureSelectionGeometry.resized(startRect, handle: dragHandle,
                delta: CGSize(width: point.x - startPoint.x, height: point.y - startPoint.y),
                bounds: bounds))
        } else if selecting {
            let rect = CaptureSelectionGeometry.selectionRect(
                from: startPoint, to: point, bounds: bounds
            )
            if rect.width >= 8 && rect.height >= 8 { changeSelection(rect) }
        }
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        selecting = false
        dragHandle = nil
        window?.makeFirstResponder(canvas)
        window?.invalidateCursorRects(for: self)
    }

    private func changeSelection(_ rect: CGRect) {
        guard rect != selection, let image = CaptureSelectionGeometry.crop(snapshot, rect: rect, displaySize: bounds.size) else { return }
        let previous = selection
        selection = rect
        toolbarManualOrigin = nil
        endSpacePreview(restoreVisibility: false)
        let global = rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)
        model.updateCaptureRegion(image, rect: global) { CaptureSelectionGeometry.remap($0, from: previous, to: rect) }
        // objectWillChange schedules one coalesced refresh for all published
        // values that updateCaptureRegion changes.
    }

    override func keyDown(with event: NSEvent) {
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
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch event.keyCode {
        case 123: dx = -step
        case 124: dx = step
        case 125: dy = -step
        case 126: dy = step
        default: super.keyDown(with: event); return
        }
        if !model.isBusy {
            changeSelection(CaptureSelectionGeometry.clamped(selection.offsetBy(dx: dx, dy: dy), to: bounds))
            window?.invalidateCursorRects(for: self)
        }
    }

    override func keyUp(with event: NSEvent) {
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

private final class SelectionDecorationView: NSView {
    var selection = CGRect.zero
    var scale: CGFloat = 1
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        if let context = NSGraphicsContext.current?.cgContext {
            SelectionChrome.draw(in: selection, context: context)
        }
        let text = "\(Int((selection.width * scale).rounded())) × \(Int((selection.height * scale).rounded())) px" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let y = selection.maxY + size.height + 8 < bounds.maxY ? selection.maxY + 4 : selection.maxY - size.height - 8
        let badge = CGRect(x: min(selection.minX, bounds.maxX - size.width - 16),
                           y: y, width: size.width + 16, height: size.height + 7)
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

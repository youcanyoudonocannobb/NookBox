import AppKit
import SwiftUI

struct CanvasViewport {
    var zoom: CGFloat = 1
    var offset = CGPoint.zero
    var inset: CGFloat = 12
    var alignsToBottom = false

    func imageRect(image: CGSize, viewport: CGSize) -> CGRect {
        let scale = min(max(1, viewport.width - inset * 2) / max(1, image.width),
                        max(1, viewport.height - inset * 2) / max(1, image.height)) * zoom
        let size = CGSize(width: image.width * scale, height: image.height * scale)
        return CGRect(x: (viewport.width - size.width) / 2 + offset.x,
                      y: (alignsToBottom ? viewport.height - size.height - inset :
                            (viewport.height - size.height) / 2) + offset.y,
                      width: size.width, height: size.height)
    }

    mutating func setZoom(_ value: CGFloat, anchor: CGPoint, image: CGSize, viewport: CGSize) {
        let next = min(8, max(0.25, value))
        let before = imageRect(image: image, viewport: viewport)
        let unit = CGPoint(x: (anchor.x - before.minX) / before.width,
                           y: (anchor.y - before.minY) / before.height)
        zoom = next
        let after = imageRect(image: image, viewport: viewport)
        offset.x += anchor.x - after.minX - unit.x * after.width
        offset.y += anchor.y - after.minY - unit.y * after.height
        constrain(image: image, viewport: viewport)
    }

    mutating func constrain(image: CGSize, viewport: CGSize) {
        let rect = imageRect(image: image, viewport: viewport)
        let x = max(0, (rect.width + viewport.width) / 2 - min(48, rect.width / 2))
        let y = max(0, (rect.height + viewport.height) / 2 - min(48, rect.height / 2))
        offset.x = min(x, max(-x, offset.x))
        offset.y = min(y, max(-y, offset.y))
    }
}

struct ImageCanvas: NSViewRepresentable {
    let model: AppModel
    let image: NSImage
    let marks: [Mark]
    let tool: MarkTool
    let colorHex: String
    @Binding var zoom: CGFloat
    var resetID: UUID
    var movesWindow = false
    var enabled = true
    var filledShapes = false
    var lineWidthPoints = AnnotationSizeMetrics.defaultLineWidthPoints
    var numberSizePoints = AnnotationSizeMetrics.defaultNumberSizePoints
    var nextNumberValue = 1
    var arrowDoubleHeaded = false
    var textFontSize: Double = 20
    var textPresentation: TextPresentation = .plain
    var maskStyle: MaskStyle = .pixel
    var maskSizePoints = AnnotationSizeMetrics.defaultMaskSizePoints
    var spotlightStrength: SpotlightStrength = .light
    let onEscape: () -> Void

    func makeNSView(context: Context) -> NativeImageCanvas { NativeImageCanvas() }

    func updateNSView(_ view: NativeImageCanvas, context: Context) {
        view.bindAnnotationEditing(to: model)
        view.onEscape = onEscape
        view.onZoom = { zoom = $0 }
        view.configure(image: image, marks: marks, tool: tool, color: colorHex, zoom: zoom,
                       resetID: resetID, movesWindow: movesWindow, enabled: enabled,
                       filledShapes: filledShapes, lineWidthPoints: lineWidthPoints,
                       numberSizePoints: numberSizePoints,
                       nextNumberValue: nextNumberValue,
                       arrowDoubleHeaded: arrowDoubleHeaded, textFontSize: textFontSize,
                       textPresentation: textPresentation, maskStyle: maskStyle,
                       maskSizePoints: maskSizePoints, spotlightStrength: spotlightStrength)
    }
}

extension NativeImageCanvas {
    /// Routes every annotation edit to the model. Each editor host must use
    /// this so moving, deleting and restyling marks behave (and undo) the same
    /// in the on-screen selection editor and the editor window.
    func bindAnnotationEditing(to model: AppModel) {
        onMark = { [weak model] in model?.addMark($0) }
        onBeginMarkEdit = { [weak model] in model?.beginEditingMark($0) }
        onUpdateMark = { [weak model] in model?.updateMark($0) }
        onFinishMarkEdit = { [weak model] in model?.finishEditingMark() }
        onDeleteMark = { [weak model] in model?.deleteMark($0) }
        onSelectMark = { [weak model] mark, size in model?.adoptStyle(of: mark, imagePointSize: size) }
        onColorPick = { [weak model] in model?.applyPickedColor($0) }
        onTextFontStep = { [weak model] in model?.stepTextFontSize($0) }
        model.finishPendingAnnotation = { [weak self] in
            guard let self, self.window?.isVisible == true, !self.isHiddenOrHasHiddenAncestor else { return }
            self.applyPendingToolbarStyle()
            self.commitPendingText()
        }
        // Both hosts configure the canvas with exactly these model values.
        latestToolbarStyle = { [weak model] in
            guard let model else { return nil }
            model.finishPendingToolbarEdits()
            return CanvasStyle(color: model.markColor, filled: model.fillShapes,
                               lineWidthPoints: model.markLineWidthPoints,
                               numberSizePoints: model.numberSizePoints,
                               nextNumberValue: model.nextNumberValue,
                               arrowDoubleHeaded: model.arrowDoubleHeaded,
                               textFontSize: model.textFontSize,
                               textPresentation: model.textPresentation,
                               maskStyle: model.maskStyle, maskSizePoints: model.maskSizePoints)
        }
    }
}

/// The toolbar values a canvas was last configured with. Comparing two
/// snapshots tells which control the user just changed.
private struct CanvasStyle: Equatable {
    var color: String
    var filled: Bool
    var lineWidthPoints: Double
    var numberSizePoints: Double
    var nextNumberValue: Int
    var arrowDoubleHeaded: Bool
    var textFontSize: Double
    var textPresentation: TextPresentation
    var maskStyle: MaskStyle
    var maskSizePoints: Double
}

final class NativeImageCanvas: NSView, NSTextViewDelegate {
    enum SelectionDrag { case began, changed, ended }
    var onSelectionDrag: ((NSEvent, SelectionDrag) -> Void)?
    var onDoubleClickEmpty: (() -> Void)?
    var onMark: ((Mark) -> Void)?
    var onBeginMarkEdit: ((UUID) -> Void)?
    var onUpdateMark: ((Mark) -> Void)?
    var onFinishMarkEdit: (() -> Void)?
    var onDeleteMark: ((UUID) -> Void)?
    /// Called when the user clicks an existing mark, with the image size in points.
    var onSelectMark: ((Mark, CGSize) -> Void)?
    var onEscape: (() -> Void)?
    var onColorPick: ((String) -> Void)?
    var onZoom: ((CGFloat) -> Void)?
    /// Asks for the text size to move one step up (1) or down (-1).
    var onTextFontStep: ((Int) -> Void)?
    private var image: NSImage?
    private var rendered: NSImage?
    private var marks: [Mark] = []
    private var tool = MarkTool.pointer
    private var color = "E45F3C"
    private var filledShapes = false
    private var lineWidthPoints = AnnotationSizeMetrics.defaultLineWidthPoints
    private var numberSizePoints = AnnotationSizeMetrics.defaultNumberSizePoints
    private var nextNumberValue = 1
    private var arrowDoubleHeaded = false
    private var textFontSize: Double = 20
    private var textPresentation = TextPresentation.plain
    private var maskStyle = MaskStyle.pixel
    private var maskSizePoints = AnnotationSizeMetrics.defaultMaskSizePoints
    private var spotlightStrength = SpotlightStrength.light
    private var enabled = true
    private var viewport = CanvasViewport()
    private var draft: Mark?
    private var dragStart = CGPoint.zero
    private var offsetStart = CGPoint.zero
    private var textField: CanvasAnnotationTextField?
    private var textAnchor: UnitPoint?
    private var textColor = ""
    private var textFraction = 0.035
    private var resetID: UUID?
    private var movesWindow = false
    private var isPanning = false
    private var inPlace = false
    private var isMovingSelection = false
    private var selectedMarkID: UUID?
    private var editingMark: Mark?
    private var editingPointIndex: Int?
    private var didBeginMarkEdit = false
    /// An existing text mark whose content is open in the text field; it is
    /// hidden from the rendered image until editing ends.
    private var editingTextMark: Mark?
    private var fieldPresentation = TextPresentation.plain
    private var hasConfiguredStyle = false
    private var isConfiguring = false
    /// The toolbar's values right now, after committing a value still being
    /// typed. Configure passes arrive asynchronously, after a click.
    private var latestToolbarStyle: (() -> CanvasStyle?)?
    private var nudgeRegisteredUndo = false
    private var pointerTrackingArea: NSTrackingArea?
    /// The pointer target the cursor rect was last rebuilt for.
    private var shownPointerTarget: PointerTarget?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    private var imageSize: CGSize { rendered?.size ?? CGSize(width: 1, height: 1) }
    private var imagePointSize: CGSize {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return imageSize }
        return size
    }
    private var imageRect: CGRect { viewport.imageRect(image: imageSize, viewport: bounds.size) }
    private var currentStyle: CanvasStyle {
        CanvasStyle(color: color, filled: filledShapes, lineWidthPoints: lineWidthPoints,
                    numberSizePoints: numberSizePoints, nextNumberValue: nextNumberValue,
                    arrowDoubleHeaded: arrowDoubleHeaded,
                    textFontSize: textFontSize, textPresentation: textPresentation,
                    maskStyle: maskStyle, maskSizePoints: maskSizePoints)
    }

    func configure(image: NSImage, marks: [Mark], tool: MarkTool, color: String, zoom: CGFloat,
                   resetID: UUID, movesWindow: Bool, enabled: Bool, inPlace: Bool = false,
                   filledShapes: Bool = false,
                   lineWidthPoints: Double = AnnotationSizeMetrics.defaultLineWidthPoints,
                   numberSizePoints: Double = AnnotationSizeMetrics.defaultNumberSizePoints,
                   nextNumberValue: Int = 1,
                   arrowDoubleHeaded: Bool = false, textFontSize: Double = 20,
                   textPresentation: TextPresentation = .plain, maskStyle: MaskStyle = .pixel,
                   maskSizePoints: Double = AnnotationSizeMetrics.defaultMaskSizePoints,
                   spotlightStrength: SpotlightStrength = .light) {
        isConfiguring = true
        defer { isConfiguring = false }
        let changedImage = self.image !== image
        let previousStyle = currentStyle
        if changedImage {
            finishText(commit: false)
            viewport = CanvasViewport()
            draft = nil
            selectedMarkID = nil
        }
        if changedImage || self.marks != marks {
            self.image = image
            self.marks = marks
            if let editing = editingTextMark, !marks.contains(where: { $0.id == editing.id }) {
                finishText(commit: false)
            }
            if let selectedMarkID, !marks.contains(where: { $0.id == selectedMarkID }) {
                self.selectedMarkID = nil
            }
            rerender()
        }
        self.color = color
        self.filledShapes = filledShapes
        self.lineWidthPoints = lineWidthPoints
        self.numberSizePoints = numberSizePoints
        self.nextNumberValue = nextNumberValue
        self.arrowDoubleHeaded = arrowDoubleHeaded
        self.textFontSize = textFontSize
        self.textPresentation = textPresentation
        self.maskStyle = maskStyle
        self.maskSizePoints = maskSizePoints
        let nextStyle = currentStyle
        // A toolbar change made while a mark is selected, or while text is
        // being typed, restyles it (as in CleanShot X and Snipaste).
        if hasConfiguredStyle, !changedImage, previousStyle != nextStyle {
            styleDidChange(from: previousStyle, to: nextStyle)
        }
        hasConfiguredStyle = true
        if self.tool != tool {
            finishText(commit: true)
            draft = nil
            // Choosing another drawing tool ends the selection. The eyedropper
            // keeps it so the sampled color can be applied to the selected mark.
            if self.tool != .picker, tool != .picker, let selectedMarkID,
               marks.first(where: { $0.id == selectedMarkID })?.tool != tool {
                self.selectedMarkID = nil
            }
        }
        self.tool = tool
        self.spotlightStrength = spotlightStrength
        self.enabled = enabled
        self.movesWindow = movesWindow
        self.inPlace = inPlace
        if self.resetID != resetID {
            viewport = CanvasViewport()
            self.resetID = resetID
        }
        viewport.inset = movesWindow || inPlace ? 0 : 12
        viewport.alignsToBottom = movesWindow
        if abs(viewport.zoom - zoom) > 0.0001 {
            finishText(commit: true)
            viewport.setZoom(zoom, anchor: CGPoint(x: bounds.midX, y: bounds.midY),
                             image: imageSize, viewport: bounds.size)
        }
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    private func rerender() {
        guard let image else { rendered = nil; return }
        let visible = editingTextMark.map { editing in marks.filter { $0.id != editing.id } } ?? marks
        rendered = ImageRenderer.render(image, marks: visible)
    }

    /// Shows an edit immediately instead of waiting for the model to round-trip it.
    private func replaceLocally(_ mark: Mark) {
        guard let index = marks.firstIndex(where: { $0.id == mark.id }) else { return }
        marks[index] = mark
        rerender()
        needsDisplay = true
    }

    /// Model callbacks triggered from `configure` run inside a SwiftUI or
    /// AppKit update pass, so they are deferred instead of mutating the
    /// model mid-update.
    private func publish(_ body: @escaping (NativeImageCanvas) -> Void) {
        if isConfiguring {
            DispatchQueue.main.async { [weak self] in
                if let self { body(self) }
            }
        } else {
            body(self)
        }
    }

    private func publishEdit(_ mark: Mark) {
        publish { canvas in
            canvas.onBeginMarkEdit?(mark.id)
            canvas.onUpdateMark?(mark)
            canvas.onFinishMarkEdit?()
        }
    }

    /// Commits a size still being typed in the toolbar and applies the
    /// toolbar's style to the selected mark (or the text being typed) now.
    /// Clicking the canvas ends the typing, but SwiftUI reports that only
    /// after the click has been handled: the typed size then reached the
    /// mark after the click had already deselected it, or selected another.
    func applyPendingToolbarStyle() {
        guard hasConfiguredStyle, !isConfiguring, let style = latestToolbarStyle?() else { return }
        let previous = currentStyle
        guard style != previous else { return }
        // The next configure pass brings the same values, so it does not
        // apply them a second time, to whatever is selected by then.
        color = style.color
        filledShapes = style.filled
        lineWidthPoints = style.lineWidthPoints
        numberSizePoints = style.numberSizePoints
        nextNumberValue = style.nextNumberValue
        arrowDoubleHeaded = style.arrowDoubleHeaded
        textFontSize = style.textFontSize
        textPresentation = style.textPresentation
        maskStyle = style.maskStyle
        maskSizePoints = style.maskSizePoints
        styleDidChange(from: previous, to: style)
    }

    private func styleDidChange(from old: CanvasStyle, to new: CanvasStyle) {
        if let field = textField {
            if editingTextMark?.tool == .number {
                if old.color.uppercased() != new.color.uppercased() {
                    textColor = new.color
                    let font = field.font ?? NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .bold)
                    field.applyNumberBadgeStyle(font: font, badgeColor: NSColor(hex: new.color))
                }
                return
            }
            if old.color.uppercased() != new.color.uppercased() { textColor = new.color }
            if old.textFontSize != new.textFontSize {
                textFraction = AnnotationSizeMetrics.textFraction(points: new.textFontSize,
                                                                  imageSize: imagePointSize)
            }
            if old.textPresentation != new.textPresentation { fieldPresentation = new.textPresentation }
            styleTextField(field)
            return
        }
        guard enabled, let selectedMarkID,
              let original = marks.first(where: { $0.id == selectedMarkID }) else { return }
        let updated = Self.restyled(original, from: old, to: new, imageSize: imagePointSize)
        guard updated != original else { return }
        replaceLocally(updated)
        publishEdit(updated)
    }

    /// Applies only the toolbar value that changed, and only when the mark
    /// does not already show it. Selecting a mark copies its style into the
    /// toolbar, and that round trip must not rewrite the mark.
    private static func restyled(_ mark: Mark, from old: CanvasStyle, to new: CanvasStyle,
                                 imageSize: CGSize) -> Mark {
        var updated = mark
        let shortestSide = min(imageSize.width, imageSize.height)
        func shown(_ fraction: Double?, base: CGFloat, range: ClosedRange<Double>) -> Double? {
            fraction.map { AnnotationSizeMetrics.points(fromFraction: $0, base: base, within: range) }
        }
        if old.color.uppercased() != new.color.uppercased(), mark.tool.usesColor,
           mark.colorHex.uppercased() != new.color.uppercased() {
            updated.colorHex = new.color
        }
        if old.filled != new.filled, mark.tool == .rectangle || mark.tool == .ellipse,
           (mark.filled == true) != new.filled {
            updated.filled = new.filled
        }
        if old.lineWidthPoints != new.lineWidthPoints, mark.tool.usesStroke,
           shown(mark.lineWidth, base: shortestSide,
                 range: AnnotationSizeMetrics.lineWidthRange) != new.lineWidthPoints {
            updated.lineWidth = AnnotationSizeMetrics.fraction(points: new.lineWidthPoints,
                                                               imageSize: imageSize)
        }
        if old.numberSizePoints != new.numberSizePoints, mark.tool == .number,
           shown(mark.numberSize, base: shortestSide,
                 range: AnnotationSizeMetrics.numberSizeRange) != new.numberSizePoints {
            let fraction = AnnotationSizeMetrics.fraction(points: new.numberSizePoints, imageSize: imageSize)
            updated.numberSize = fraction
            updated.lineWidth = fraction
        }
        if old.nextNumberValue != new.nextNumberValue, mark.tool == .number {
            let nextText = String(new.nextNumberValue)
            if updated.text != nextText {
                updated.text = nextText
            }
        }
        if old.arrowDoubleHeaded != new.arrowDoubleHeaded, mark.tool == .arrow,
           (mark.arrowDoubleHeaded == true) != new.arrowDoubleHeaded {
            updated.arrowDoubleHeaded = new.arrowDoubleHeaded ? true : nil
        }
        if mark.tool == .text {
            if old.textFontSize != new.textFontSize,
               shown(mark.fontSize, base: imageSize.height,
                     range: AnnotationSizeMetrics.textSizeRange) != new.textFontSize {
                updated.fontSize = AnnotationSizeMetrics.textFraction(points: new.textFontSize,
                                                                      imageSize: imageSize)
            }
            if old.textPresentation != new.textPresentation,
               (mark.textPresentation ?? .plain) != new.textPresentation {
                updated.textPresentation = new.textPresentation
            }
        }
        if mark.tool == .mosaic {
            if old.maskStyle != new.maskStyle, (mark.maskStyle ?? .pixel) != new.maskStyle {
                updated.maskStyle = new.maskStyle
            }
            if old.maskSizePoints != new.maskSizePoints,
               shown(mark.maskSize, base: shortestSide,
                     range: AnnotationSizeMetrics.maskSizeRange) != new.maskSizePoints {
                updated.maskSize = AnnotationSizeMetrics.fraction(points: new.maskSizePoints,
                                                                  imageSize: imageSize)
            }
        }
        return updated
    }

    /// Moves every point by the same offset without pushing the mark further
    /// outside the image. Marks may already overhang after the selection shrinks.
    static func translated(_ mark: Mark, dx: Double, dy: Double) -> Mark {
        let xs = mark.points.map(\.x), ys = mark.points.map(\.y)
        let minX = xs.min() ?? 0, maxX = xs.max() ?? 1
        let minY = ys.min() ?? 0, maxY = ys.max() ?? 1
        let clampedX = min(max(0, 1 - maxX), max(min(0, -minX), dx))
        let clampedY = min(max(0, 1 - maxY), max(min(0, -minY), dy))
        var moved = mark
        moved.points = mark.points.map { UnitPoint(x: $0.x + clampedX, y: $0.y + clampedY) }
        return moved
    }

    override func layout() {
        super.layout()
        viewport.constrain(image: imageSize, viewport: bounds.size)
        needsDisplay = true
    }

    override func resetCursorRects() {
        let targetRect: CGRect
        if inPlace {
            // Keep the inner resize-handle band clear so ScreenRegionEditorView
            // owns the resize cursor cleanly without subview flicker.
            let insetX = min(8, bounds.width * 0.28)
            let insetY = min(8, bounds.height * 0.28)
            targetRect = bounds.insetBy(dx: insetX, dy: insetY)
        } else {
            targetRect = bounds
        }
        guard !targetRect.isEmpty else { return }
        addCursorRect(targetRect, cursor: cursor(for: pointerTargetUnderMouse()))
    }

    // MARK: Pointer feedback

    /// What a click at a point would act on. Existing marks take precedence
    /// over drawing (see mouseDown), so the pointer changes over a mark that
    /// can be picked up and edited instead of keeping the tool's pointer.
    enum PointerTarget: Equatable {
        /// Empty canvas: the current tool draws, types or moves the capture.
        case tool
        /// The body of a mark: dragging moves it, double-clicking text edits it.
        case mark
        /// An endpoint or corner of a mark: dragging reshapes it.
        case handle(NSCursor.FrameResizePosition)
    }

    func pointerTarget(at point: CGPoint,
                       modifiers: NSEvent.ModifierFlags = []) -> PointerTarget {
        // The open text box handles its own pointer (caret, ⌘-drag hand).
        if textField != nil, textField!.frame.insetBy(dx: -6, dy: -6).contains(point) { return .tool }
        if isSpaceDragHeld || modifiers.contains(.option) { return .tool }
        guard grabsExistingMarks(modifiers), let mark = hitMark(at: point) else { return .tool }
        return pointerTarget(on: mark, handle: handleIndex(for: mark, at: point, in: imageRect))
    }

    /// Whether a press on an existing mark picks it up instead of drawing.
    /// Freehand tools (pen, highlighter) draw through what is already there:
    /// pausing between strokes left the next press grabbing the stroke just
    /// drawn, so the pen could only move marks. ⌘ asks for the mark instead.
    private func grabsExistingMarks(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        guard enabled, tool != .picker else { return false }
        if tool == .pen || tool == .highlighter { return modifiers.contains(.command) }
        return true
    }

    private func pointerTarget(on mark: Mark, handle index: Int?) -> PointerTarget {
        guard let index, let last = mark.points.indices.last, mark.points.indices.contains(index)
        else { return .mark }
        let rect = imageRect
        return .handle(Self.resizePosition(
            from: imagePoint(mark.points[index == 0 ? last : 0], in: rect),
            to: imagePoint(mark.points[index], in: rect),
            corner: mark.tool != .line && mark.tool != .arrow
        ))
    }

    /// The resize pointer for dragging a point away from its opposite point.
    /// Boxes use their corner; lines follow their angle in 45° steps. View
    /// coordinates are flipped, so up is -y.
    nonisolated static func resizePosition(from opposite: CGPoint, to point: CGPoint,
                                           corner: Bool) -> NSCursor.FrameResizePosition {
        let dx = point.x - opposite.x
        let up = opposite.y - point.y
        if corner {
            switch (dx < 0, up > 0) {
            case (true, true): return .topLeft
            case (false, true): return .topRight
            case (true, false): return .bottomLeft
            case (false, false): return .bottomRight
            }
        }
        switch Int((atan2(up, dx) / (.pi / 4)).rounded()) {
        case 0: return .right
        case 1: return .topRight
        case 2: return .top
        case 3: return .topLeft
        case -1: return .bottomRight
        case -2: return .bottom
        case -3: return .bottomLeft
        default: return .left
        }
    }

    func cursor(for target: PointerTarget) -> NSCursor {
        switch target {
        case .tool:
            if tool == .pointer || currentModifiers.contains(.option) || isSpaceDragHeld {
                return .openHand
            }
            return tool == .text ? .iBeam : .crosshair
        case .mark: return .openHand
        case .handle(let position): return .frameResize(position: position, directions: .all)
        }
    }

    private var isSpaceDragHeld: Bool {
        textField == nil && CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(49))
    }

    /// Whether a click here reaches the canvas itself, rather than the
    /// selection's resize band, the toolbar or an open text field.
    private func receivesClicks(at point: CGPoint) -> Bool {
        guard let window, let content = window.contentView else { return false }
        let location = convert(point, to: nil)
        return content.hitTest(content.superview?.convert(location, from: nil) ?? location) === self
    }

    private func pointerTargetUnderMouse() -> PointerTarget {
        guard let window else { return .tool }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(point), receivesClicks(at: point) else { return .tool }
        return pointerTarget(at: point, modifiers: currentModifiers)
    }

    /// The modifier flags last seen, so the pointer can tell ⌘-grab from
    /// drawing even before the next mouse move.
    private var currentModifiers: NSEvent.ModifierFlags = []

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        currentModifiers = event.modifierFlags
        guard let window else { return }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        guard bounds.contains(point) else { return }
        updatePointer(at: point)
    }

    /// Shows the pointer for what a click at this point would do. Points that
    /// another view receives keep that view's pointer.
    private func updatePointer(at point: CGPoint) {
        guard bounds.contains(point), receivesClicks(at: point) else {
            if shownPointerTarget != nil {
                shownPointerTarget = nil
                window?.invalidateCursorRects(for: self)
                if !inPlace {
                    NSCursor.arrow.set()
                }
            }
            return
        }
        let target = pointerTarget(at: point, modifiers: currentModifiers)
        // Set it directly as well: cursor rects only work in the key window,
        // and a toolbar style popover is often key while editing.
        cursor(for: target).set()
        guard target != shownPointerTarget else { return }
        shownPointerTarget = target
        window?.invalidateCursorRects(for: self)
    }

    /// Keeps the pointer of the mark being dragged; it follows a line's new angle.
    private func showEditPointer(for mark: Mark, isDraggingBody: Bool = false) {
        guard window != nil else { return }
        if isDraggingBody, editingPointIndex == nil {
            NSCursor.closedHand.set()
            return
        }
        cursor(for: pointerTarget(on: mark, handle: editingPointIndex)).set()
    }

    override func mouseEntered(with event: NSEvent) {
        updatePointer(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        currentModifiers = event.modifierFlags
        updatePointer(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        shownPointerTarget = nil
        window?.invalidateCursorRects(for: self)
        if !isMovingSelection && editingMark == nil && draft == nil {
            NSCursor.arrow.set()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let rendered else { return }
        let rect = imageRect
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        if !inPlace {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.18)
            shadow.shadowBlurRadius = 10
            shadow.shadowOffset = NSSize(width: 0, height: -3)
            shadow.set()
            rendered.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                          hints: [.interpolation: NSImageInterpolation.high])
            NSShadow().set()
        } else {
            rendered.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true,
                          hints: [.interpolation: NSImageInterpolation.high])
        }
        NSBezierPath(rect: rect).addClip()
        if let draft { drawDraft(draft, rect: rect) }
        if let selectedMarkID, selectedMarkID != editingTextMark?.id,
           let selectedMark = marks.first(where: { $0.id == selectedMarkID }) {
            drawSelection(for: selectedMark, in: rect)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func drawDraft(_ mark: Mark, rect: CGRect) {
        guard let a = mark.points.first, let b = mark.points.last else { return }
        func point(_ p: UnitPoint) -> CGPoint {
            CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
        }
        let first = point(a), last = point(b)
        let box = CGRect(x: min(first.x, last.x), y: min(first.y, last.y),
                         width: abs(first.x - last.x), height: abs(first.y - last.y))
        let path = NSBezierPath()
        let displayScale = min(rect.width / max(1, imageSize.width),
                               rect.height / max(1, imageSize.height))
        path.lineWidth = max(2, min(imageSize.width, imageSize.height) *
                             (mark.lineWidth ?? 0.005) * displayScale)
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        let color = NSColor(hex: mark.colorHex)
        switch mark.tool {
        case .pointer, .picker, .number, .text: return
        case .redact:
            NSColor.black.setFill(); NSBezierPath(rect: box).fill(); return
        case .mosaic:
            NSColor.gray.withAlphaComponent(mark.maskStyle == .blur ? 0.34 : 0.48).setFill()
            NSBezierPath(rect: box).fill()
            path.appendRect(box)
        case .spotlight:
            NSColor.black.withAlphaComponent(mark.spotlightStrength?.alpha ?? SpotlightStrength.light.alpha)
                .setFill()
            let shade = NSBezierPath(rect: imageRect)
            shade.appendRoundedRect(box, xRadius: 5, yRadius: 5)
            shade.windingRule = .evenOdd
            shade.fill()
            NSColor.white.withAlphaComponent(0.42).setStroke()
            path.appendRoundedRect(box, xRadius: 5, yRadius: 5)
        case .rectangle:
            if mark.filled == true {
                color.setFill()
                NSBezierPath(rect: box).fill()
                return
            }
            path.appendRect(box)
        case .ellipse:
            if mark.filled == true {
                color.setFill()
                NSBezierPath(ovalIn: box).fill()
                return
            }
            path.appendOval(in: box)
        case .line:
            path.move(to: first)
            path.line(to: last)
        case .pen:
            addFreehand(mark.points.map(point), to: path)
        case .highlighter:
            color.withAlphaComponent(0.34).setStroke()
            path.lineWidth *= 3.8
            addFreehand(mark.points.map(point), to: path)
            path.stroke()
            return
        case .arrow:
            path.move(to: first); path.line(to: last)
            let angle = atan2(last.y - first.y, last.x - first.x)
            let length = min(path.lineWidth * 5, hypot(last.x - first.x, last.y - first.y) * 0.4)
            drawArrowHead(in: path, tip: last, angle: angle, length: length)
            if mark.arrowDoubleHeaded == true {
                drawArrowHead(in: path, tip: first, angle: angle + .pi, length: length)
            }
        }
        color.setStroke()
        path.stroke()
    }

    private func drawArrowHead(in path: NSBezierPath, tip: CGPoint, angle: CGFloat, length: CGFloat) {
        for offset in [-Double.pi / 6, Double.pi / 6] {
            path.move(to: tip)
            path.line(to: CGPoint(x: tip.x - length * cos(angle + offset),
                                  y: tip.y - length * sin(angle + offset)))
        }
    }

    private func drawSelection(for mark: Mark, in rect: CGRect) {
        guard let firstPoint = mark.points.first, rect.width > 0, rect.height > 0 else { return }
        let first = imagePoint(firstPoint, in: rect)
        let last = mark.points.last.map { imagePoint($0, in: rect) } ?? first
        let accent = NSColor.controlAccentColor
        let selectionPath = NSBezierPath()
        var handlePoints: [CGPoint] = []

        switch mark.tool {
        case .text:
            selectionPath.appendRoundedRect(textBounds(for: mark, in: rect), xRadius: 4, yRadius: 4)
        case .number:
            let radius = numberRadius(for: mark, in: rect) + 2
            selectionPath.appendOval(in: CGRect(x: first.x - radius, y: first.y - radius,
                                                width: radius * 2, height: radius * 2))
        case .line, .arrow:
            selectionPath.move(to: first)
            selectionPath.line(to: last)
            handlePoints = [first, last]
        case .pen, .highlighter:
            addFreehand(mark.points.map { imagePoint($0, in: rect) }, to: selectionPath)
        case .rectangle, .ellipse, .redact, .mosaic, .spotlight:
            let box = markBounds(mark, in: rect)
            if mark.tool == .ellipse {
                selectionPath.appendOval(in: box)
            } else {
                selectionPath.appendRoundedRect(box, xRadius: 3, yRadius: 3)
            }
            handlePoints = [first, last]
        case .pointer, .picker:
            return
        }

        NSGraphicsContext.saveGraphicsState()
        accent.setStroke()
        selectionPath.lineWidth = 1.4
        selectionPath.setLineDash([4, 3], count: 2, phase: 0)
        selectionPath.stroke()
        NSGraphicsContext.restoreGraphicsState()

        for point in handlePoints {
            let handle = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
            NSColor.white.setFill()
            accent.setStroke()
            let path = NSBezierPath(ovalIn: handle)
            path.lineWidth = 1.5
            path.fill()
            path.stroke()
        }
    }

    private func imagePoint(_ point: UnitPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + point.x * rect.width,
                y: rect.minY + point.y * rect.height)
    }

    private func markBounds(_ mark: Mark, in rect: CGRect) -> CGRect {
        guard let first = mark.points.first else { return .zero }
        let firstPoint = imagePoint(first, in: rect)
        let lastPoint = imagePoint(mark.points.last ?? first, in: rect)
        return CGRect(x: min(firstPoint.x, lastPoint.x),
                      y: min(firstPoint.y, lastPoint.y),
                      width: abs(lastPoint.x - firstPoint.x),
                      height: abs(lastPoint.y - firstPoint.y))
    }

    private func textBounds(for mark: Mark, in rect: CGRect) -> CGRect {
        guard let text = mark.text, let first = mark.points.first else { return .zero }
        let origin = imagePoint(first, in: rect)
        let displayScale = rect.height / max(1, imageSize.height)
        let font = AnnotationTextStyle.font(
            size: max(8, (mark.fontSize ?? 0.035) * imageSize.height) * displayScale
        )
        let maxWidth = max(40, rect.maxX - origin.x - 4)
        let measuredRect = (text as NSString).boundingRect(
            with: NSSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let padding = max(3, font.pointSize * 0.2)
        // The plate adds padding; plain and outlined text add the drop
        // shadow / outline reach, so the whole mark stays easy to grab.
        let reach = (mark.textPresentation ?? .plain) == .highlighted ? 0 : padding * 0.6
        return CGRect(x: origin.x - padding - reach,
                      y: origin.y - padding * 0.55 - reach,
                      width: ceil(measuredRect.width) + (padding + reach) * 2,
                      height: ceil(measuredRect.height) + padding * 1.1 + reach * 2)
    }

    private func numberRadius(for mark: Mark, in rect: CGRect) -> CGFloat {
        let shortestSide = min(rect.width, rect.height)
        if let sizeFraction = mark.numberSize {
            return max(2, min(shortestSide * 0.45, shortestSide * max(0.002, sizeFraction)))
        }
        return max(9, min(46, shortestSide * 0.022))
    }

    private func hitMark(at point: CGPoint) -> Mark? {
        let rect = imageRect
        guard rect.contains(point) else { return nil }
        return marks.reversed().first { markContains($0, point: point, in: rect) }
    }

    private func markContains(_ mark: Mark, point: CGPoint, in rect: CGRect) -> Bool {
        let tolerance: CGFloat = 16
        switch mark.tool {
        case .text:
            return textBounds(for: mark, in: rect).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .number:
            guard let first = mark.points.first else { return false }
            let center = imagePoint(first, in: rect)
            return hypot(point.x - center.x, point.y - center.y) <= numberRadius(for: mark, in: rect) + tolerance
        case .rectangle, .ellipse, .redact, .mosaic, .spotlight:
            return markBounds(mark, in: rect).insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        case .line, .arrow, .pen, .highlighter:
            guard let first = mark.points.first else { return false }
            let path = mark.points.map { imagePoint($0, in: rect) }
            let points = mark.tool == .line || mark.tool == .arrow
                ? [imagePoint(first, in: rect), imagePoint(mark.points.last ?? first, in: rect)]
                : path
            let width = max(2, min(imageSize.width, imageSize.height) *
                            (mark.lineWidth ?? 0.005) * (rect.width / max(1, imageSize.width)))
            let hitWidth = max(tolerance, width * (mark.tool == .highlighter ? 2 : 0.75))
            guard points.count > 1 else { return false }
            for index in 1..<points.count {
                if distance(from: point, toSegment: points[index - 1], points[index]) <= hitWidth {
                    return true
                }
            }
            return false
        case .pointer, .picker:
            return false
        }
    }

    private func handleIndex(for mark: Mark, at point: CGPoint, in rect: CGRect) -> Int? {
        guard mark.points.count >= 2 else { return nil }
        switch mark.tool {
        case .line, .arrow, .rectangle, .ellipse, .redact, .mosaic, .spotlight:
            let first = imagePoint(mark.points[0], in: rect)
            let last = imagePoint(mark.points[mark.points.count - 1], in: rect)
            if hypot(point.x - first.x, point.y - first.y) <= 11 { return 0 }
            if hypot(point.x - last.x, point.y - last.y) <= 11 { return mark.points.count - 1 }
            return nil
        default:
            return nil
        }
    }

    private func distance(from point: CGPoint, toSegment start: CGPoint, _ end: CGPoint) -> CGFloat {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return hypot(point.x - start.x, point.y - start.y) }
        let projection = min(1, max(0, ((point.x - start.x) * dx + (point.y - start.y) * dy) / lengthSquared))
        let nearest = CGPoint(x: start.x + projection * dx, y: start.y + projection * dy)
        return hypot(point.x - nearest.x, point.y - nearest.y)
    }

    private func normalized(_ point: CGPoint) -> UnitPoint {
        let rect = imageRect
        return UnitPoint(x: (point.x - rect.minX) / max(1, rect.width),
                         y: (point.y - rect.minY) / max(1, rect.height))
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // A press anywhere outside the open text box commits it, and that
        // press does nothing else (as in Kitty Tools): with the text tool
        // still selected it must not open a second box right away.
        applyPendingToolbarStyle()
        if textField != nil {
            finishText(commit: true)
            window?.makeFirstResponder(self)
            needsDisplay = true
            return
        }
        window?.makeFirstResponder(self)
        dragStart = point
        offsetStart = viewport.offset
        isPanning = false
        editingMark = nil
        editingPointIndex = nil
        didBeginMarkEdit = false
        nudgeRegisteredUndo = false
        guard imageRect.contains(point) else { return }

        if tool == .picker {
            // Sampling keeps the current selection, so the picked color can
            // be applied to the selected mark.
            if enabled, let picked = sampledColor(at: point) { onColorPick?(picked) }
            return
        }

        let previousSelectedMark = selectedMarkID.flatMap { id in marks.first { $0.id == id } }
        if grabsExistingMarks(event.modifierFlags), !isSpaceDragHeld, let hit = hitMark(at: point) {
            // Existing annotations take precedence over creating another mark.
            // This lets users drag immediately after drawing, even while the
            // drawing tool is still selected.
            if event.clickCount >= 2, hit.tool == .text {
                beginEditingText(hit)
                return
            }
            if event.clickCount >= 2, hit.tool == .number {
                beginEditingNumber(hit)
                return
            }
            selectedMarkID = hit.id
            editingMark = hit
            editingPointIndex = handleIndex(for: hit, at: point, in: imageRect)
            showEditPointer(for: hit, isDraggingBody: true)
            onSelectMark?(hit, imagePointSize)
            needsDisplay = true
            return
        } else {
            selectedMarkID = nil
            needsDisplay = true
        }

        if tool == .pointer || event.modifierFlags.contains(.option) || isSpaceDragHeld {
            if inPlace && tool == .pointer && enabled && event.clickCount == 2 &&
               !isSpaceDragHeld &&
               event.modifierFlags.intersection([.option, .command, .control, .shift]).isEmpty {
                onDoubleClickEmpty?()
                return
            }
            if inPlace && viewport.zoom <= 1.001 && enabled {
                isMovingSelection = true
                NSCursor.closedHand.set()
                onSelectionDrag?(event, .began)
            } else if movesWindow && (viewport.zoom <= 1.001 || event.modifierFlags.contains(.option) || isSpaceDragHeld) {
                window?.performDrag(with: event)
            } else {
                isPanning = true
                NSCursor.closedHand.set()
            }
            return
        }
        guard enabled else { return }
        if tool == .text { beginText(at: point); return }
        if tool == .number {
            let existingNumbers = Set(marks.filter { $0.tool == .number }.compactMap { Int($0.text ?? "") })
            let stampValue: Int
            if previousSelectedMark?.tool == .number, existingNumbers.contains(nextNumberValue) {
                stampValue = min(AnnotationSizeMetrics.numberValueRange.upperBound,
                                 (existingNumbers.max() ?? 0) + 1)
            } else {
                stampValue = nextNumberValue
            }
            // Advance local mirror synchronously before `onMark` so the
            // resulting model refresh never restyles the newly stamped badge.
            nextNumberValue = min(AnnotationSizeMetrics.numberValueRange.upperBound,
                                  max(AnnotationSizeMetrics.numberValueRange.lowerBound, stampValue + 1))
            let mark = Mark(tool: .number, points: [normalized(point)], colorHex: color,
                            filled: nil, text: String(stampValue), fontSize: nil,
                            lineWidth: AnnotationSizeMetrics.fraction(
                                points: numberSizePoints, imageSize: imagePointSize),
                            numberSize: AnnotationSizeMetrics.fraction(
                                points: numberSizePoints, imageSize: imagePointSize))
            selectedMarkID = mark.id
            onMark?(mark)
            return
        }
        if tool != .pointer {
            let shouldFill = (tool == .rectangle || tool == .ellipse) && filledShapes
            draft = Mark(tool: tool, points: [normalized(point)], colorHex: color,
                         filled: shouldFill, text: nil, fontSize: nil,
                         lineWidth: AnnotationSizeMetrics.fraction(
                            points: lineWidthPoints, imageSize: imagePointSize),
                         arrowDoubleHeaded: arrowDoubleHeaded ? true : nil,
                         maskStyle: tool == .mosaic ? maskStyle : nil,
                         maskSize: tool == .mosaic
                            ? AnnotationSizeMetrics.fraction(points: maskSizePoints, imageSize: imagePointSize)
                            : nil,
                         spotlightStrength: tool == .spotlight ? spotlightStrength : nil)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if let original = editingMark {
            if !didBeginMarkEdit {
                didBeginMarkEdit = true
                onBeginMarkEdit?(original.id)
            }
            let point = convert(event.locationInWindow, from: nil)
            let rect = imageRect
            var updated = original
            if let editingPointIndex {
                updated.points[editingPointIndex] = normalized(point)
            } else {
                updated = Self.translated(original,
                                          dx: Double((point.x - dragStart.x) / max(1, rect.width)),
                                          dy: Double((point.y - dragStart.y) / max(1, rect.height)))
            }
            replaceLocally(updated)
            onUpdateMark?(updated)
            showEditPointer(for: updated, isDraggingBody: true)
            return
        }
        if isMovingSelection { onSelectionDrag?(event, .changed); return }
        let point = convert(event.locationInWindow, from: nil)
        if isPanning {
            viewport.offset = CGPoint(x: offsetStart.x + point.x - dragStart.x,
                                      y: offsetStart.y + point.y - dragStart.y)
            viewport.constrain(image: imageSize, viewport: bounds.size)
        } else if enabled, var mark = draft, let start = mark.points.first {
            if tool == .pen || tool == .highlighter {
                // Freehand: one point per pointer move is enough, and points
                // closer than this to the last one only cost work (a stroke
                // is smoothed, so it does not need every pixel).
                let last = imagePoint(mark.points.last ?? start, in: imageRect)
                if hypot(point.x - last.x, point.y - last.y) >= 1.5 {
                    mark.points.append(normalized(point))
                }
            }
            else { mark.points = [start, normalized(point)] }
            draft = mark
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if editingMark != nil {
            if didBeginMarkEdit { onFinishMarkEdit?() }
            editingMark = nil
            editingPointIndex = nil
            didBeginMarkEdit = false
            window?.invalidateCursorRects(for: self)
            updatePointer(at: point)
            needsDisplay = true
            return
        }
        if isMovingSelection {
            onSelectionDrag?(event, .ended)
            isMovingSelection = false
            window?.invalidateCursorRects(for: self)
            updatePointer(at: point)
            return
        }
        isPanning = false
        window?.invalidateCursorRects(for: self)
        if let mark = draft, mark.points.count > 1 {
            selectedMarkID = mark.id
            onMark?(mark)
        }
        draft = nil
        updatePointer(at: point)
        needsDisplay = true
    }

    private func sampledColor(at point: CGPoint) -> String? {
        guard let cg = rendered?.cgImageValue else { return nil }
        let rect = imageRect
        guard rect.width > 0, rect.height > 0 else { return nil }
        let unitX = min(0.999, max(0, (point.x - rect.minX) / rect.width))
        let unitY = min(0.999, max(0, (point.y - rect.minY) / rect.height))
        let x = min(cg.width - 1, max(0, Int(unitX * CGFloat(cg.width))))
        let y = min(cg.height - 1, max(0, Int(unitY * CGFloat(cg.height))))
        let bitmap = NSBitmapImageRep(cgImage: cg)
        // Bitmap rows start at the top, like the flipped view, so y needs no
        // flipping; flipping it sampled the mirrored pixel.
        guard let color = bitmap.colorAt(x: x, y: y)?
            .usingColorSpace(.sRGB) else { return nil }
        return String(format: "%02X%02X%02X",
                      Int((color.redComponent * 255).rounded()),
                      Int((color.greenComponent * 255).rounded()),
                      Int((color.blueComponent * 255).rounded()))
    }

    override func scrollWheel(with event: NSEvent) {
        let overText = textField != nil
            || (selectedMarkID.flatMap { id in marks.first { $0.id == id } }?.tool == .text
                && hitMark(at: convert(event.locationInWindow, from: nil))?.tool == .text)
        // Scrolling over the text being typed (or the selected text) changes
        // its size a step, as in Kitty Tools; elsewhere the wheel keeps the
        // canvas zoom.
        if overText, enabled, event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            // Natural scrolling flips the wheel's sign; "up" on the trackpad
            // always means "bigger".
            let delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
            if delta != 0 { onTextFontStep?(delta > 0 ? 1 : -1) }
            return
        }
        if textField != nil { finishText(commit: true) }
    }

    /// ⌘+ / ⌘− (and ⌘=) step the text size while a text mark is open or
    /// selected, so the size can be changed without leaving the keyboard.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control])
        let editingText = textField != nil || marks.first(where: { $0.id == selectedMarkID })?.tool == .text
        guard flags == .command, editingText, enabled
        else { return super.performKeyEquivalent(with: event) }
        let characters = event.charactersIgnoringModifiers ?? ""
        let step: Int
        switch characters {
        case "+", "=", "¬": step = 1   // ¬ is ⇧⌘= on some layouts; "=" is plain ⌘=
        case "-", "_": step = -1
        default: return super.performKeyEquivalent(with: event)
        }
        onTextFontStep?(step)
        return true
    }

    override func magnify(with event: NSEvent) {
        finishText(commit: true)
        changeZoom(viewport.zoom * (1 + event.magnification), anchor: convert(event.locationInWindow, from: nil))
    }

    private func changeZoom(_ value: CGFloat, anchor: CGPoint) {
        viewport.setZoom(value, anchor: anchor, image: imageSize, viewport: bounds.size)
        onZoom?(viewport.zoom)
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelOperation(nil); return }
        if event.keyCode == 49, textField == nil, inPlace,
           event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            if let window {
                let pt = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if bounds.contains(pt) { updatePointer(at: pt) }
            }
            super.keyDown(with: event)
            return
        }
        let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if plain, enabled, textField == nil, let selectedMarkID,
           let mark = marks.first(where: { $0.id == selectedMarkID }) {
            if event.keyCode == 51 || event.keyCode == 117, let onDeleteMark {
                marks.removeAll { $0.id == mark.id }
                self.selectedMarkID = nil
                editingMark = nil
                rerender()
                needsDisplay = true
                onDeleteMark(mark.id)
                return
            }
            if [123, 124, 125, 126].contains(event.keyCode) {
                // A selected mark takes the arrow keys; without a selection
                // they fall through and move the capture region instead.
                nudge(mark, keyCode: event.keyCode,
                      step: event.modifierFlags.contains(.shift) ? 10 : 1,
                      isRepeat: event.isARepeat)
                return
            }
        }
        super.keyDown(with: event)
    }

    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49, textField == nil, inPlace {
            if let window {
                let pt = convert(window.mouseLocationOutsideOfEventStream, from: nil)
                if bounds.contains(pt) { updatePointer(at: pt) }
            }
        }
        super.keyUp(with: event)
    }

    /// Moves the selected mark by whole image points. Holding the key is one
    /// undo step; every new press is another.
    private func nudge(_ mark: Mark, keyCode: UInt16, step: CGFloat, isRepeat: Bool) {
        let size = imagePointSize
        var dx: CGFloat = 0, dy: CGFloat = 0
        switch keyCode {
        case 123: dx = -step
        case 124: dx = step
        case 125: dy = step // The view is flipped, so down is +y.
        case 126: dy = -step
        default: return
        }
        let moved = Self.translated(mark, dx: Double(dx / max(1, size.width)),
                                    dy: Double(dy / max(1, size.height)))
        guard moved != mark else { return }
        if !isRepeat || !nudgeRegisteredUndo {
            onBeginMarkEdit?(mark.id)
            nudgeRegisteredUndo = true
        }
        replaceLocally(moved)
        onUpdateMark?(moved)
        onFinishMarkEdit?()
    }

    /// Esc first commits the text being typed (as in Kitty Tools); only the
    /// next Esc leaves the capture. It discards an unfinished draft shape.
    override func cancelOperation(_ sender: Any?) {
        if textField != nil {
            finishText(commit: true)
            window?.makeFirstResponder(self)
        } else {
            draft = nil
            onEscape?()
        }
    }

    // MARK: Keys typed while a toolbar popover is key

    private static let popoverKeyTargets = NSHashTable<NativeImageCanvas>.weakObjects()
    private static var popoverKeyMonitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else {
            shownPointerTarget = nil
            Self.popoverKeyTargets.remove(self)
            if Self.popoverKeyTargets.allObjects.isEmpty, let monitor = Self.popoverKeyMonitor {
                NSEvent.removeMonitor(monitor)
                Self.popoverKeyMonitor = nil
            }
            return
        }
        if pointerTrackingArea == nil {
            // Follows the pointer over marks; it tracks the visible rect, so
            // it never needs rebuilding when the canvas moves or resizes.
            let area = NSTrackingArea(rect: .zero,
                                      options: [.mouseMoved, .mouseEnteredAndExited,
                                                .activeInActiveApp, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            pointerTrackingArea = area
        }
        Self.popoverKeyTargets.add(self)
        guard Self.popoverKeyMonitor == nil else { return }
        Self.popoverKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let forwarded = MainActor.assumeIsolated { NativeImageCanvas.forwardPopoverKey(event) }
            return forwarded ? nil : event
        }
    }

    enum PopoverKeyRoute: Equatable { case popover, canvas, openText }

    /// Where a key typed in a toolbar popover belongs. Style popovers open on
    /// tool and mark selection and become the key window, which swallowed
    /// Delete, the arrow keys, Return and the tool shortcuts. Esc still
    /// closes the popover, Tab keeps moving between its controls, and a value
    /// being typed in the popover keeps every key.
    nonisolated static func popoverKeyRoute(keyCode: UInt16,
                                            modifiers: NSEvent.ModifierFlags,
                                            popoverIsEditingText: Bool,
                                            canvasIsEditingText: Bool) -> PopoverKeyRoute {
        if popoverIsEditingText || keyCode == 53 || keyCode == 48 { return .popover }
        let flags = modifiers.intersection([.command, .control, .option])
        if canvasIsEditingText {
            // Typing continues in the open text mark; Option types symbols.
            // Letters must never reach the tool shortcuts here.
            return flags.subtracting(.option).isEmpty ? .openText : .popover
        }
        // Space stays with the popover for keyboard navigation.
        return flags.isEmpty && keyCode != 49 ? .canvas : .popover
    }

    private static func forwardPopoverKey(_ event: NSEvent) -> Bool {
        if popoverKeyTargets.allObjects.isEmpty, let monitor = popoverKeyMonitor {
            NSEvent.removeMonitor(monitor)
            popoverKeyMonitor = nil
            return false
        }
        guard let source = event.window, let parent = source.parent,
              NSStringFromClass(type(of: source)).contains("Popover"),
              let canvas = popoverKeyTargets.allObjects.first(where: {
                  $0.window === parent && parent.isVisible && !$0.isHiddenOrHasHiddenAncestor
              })
        else { return false }
        switch popoverKeyRoute(keyCode: event.keyCode, modifiers: event.modifierFlags,
                               popoverIsEditingText: source.firstResponder is NSText,
                               canvasIsEditingText: canvas.textField != nil) {
        case .popover:
            return false
        case .canvas:
            canvas.keyDown(with: event)
            return true
        case .openText:
            // Give the keyboard back first so input methods keep composing
            // in the text mark, then deliver this key to it.
            guard let editor = canvas.textField else { return false }
            parent.makeKey()
            editor.keyDown(with: event)
            return true
        }
    }

    private func beginText(at point: CGPoint) {
        editingTextMark = nil
        textColor = color
        // Text renders relative to the image height, so its size must be
        // stored against the height as well.
        textFraction = AnnotationSizeMetrics.textFraction(points: textFontSize, imageSize: imagePointSize)
        fieldPresentation = textPresentation
        let rect = imageRect
        let displayScale = rect.height / max(1, imageSize.height)
        let fontSize = max(8, CGFloat(textFraction) * imageSize.height) * displayScale
        let font = NSFont.systemFont(ofSize: max(4, fontSize), weight: .semibold)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let originX = min(max(rect.minX + 2, point.x), max(rect.minX + 2, rect.maxX - 96))
        let originY = min(max(rect.minY + 2, point.y - lineHeight * 0.5),
                          max(rect.minY + 2, rect.maxY - lineHeight - 2))
        openTextField(anchor: normalized(CGPoint(x: originX, y: originY)), text: "")
    }

    /// Double-clicking a text mark reopens it in place, keeping its identity.
    private func beginEditingText(_ mark: Mark) {
        guard let anchor = mark.points.first else { return }
        editingTextMark = mark
        selectedMarkID = mark.id
        textColor = mark.colorHex
        textFraction = mark.fontSize ?? 0.035
        fieldPresentation = mark.textPresentation ?? .plain
        rerender()
        openTextField(anchor: anchor, text: mark.text ?? "")
        // The text is now being typed into, so the pointer says so at once.
        if window != nil { NSCursor.iBeam.set() }
        needsDisplay = true
    }

    /// Double-clicking a number badge opens a compact high-contrast pill editor
    /// right over the badge so the user can change its number directly on canvas.
    private func beginEditingNumber(_ mark: Mark) {
        guard let anchor = mark.points.first else { return }
        editingTextMark = mark
        selectedMarkID = mark.id
        textColor = mark.colorHex
        fieldPresentation = .highlighted
        rerender()
        let center = imagePoint(anchor, in: imageRect)
        let radius = max(14, numberRadius(for: mark, in: imageRect))
        let width = max(radius * 2.8, 56)
        let height = max(radius * 2.1, 32)
        let rect = imageRect
        let originX = min(max(rect.minX + 2, center.x - width / 2), max(rect.minX + 2, rect.maxX - width - 2))
        let originY = min(max(rect.minY + 2, center.y - height / 2), max(rect.minY + 2, rect.maxY - height - 2))
        let field = CanvasAnnotationTextField()
        field.frame = CGRect(x: originX, y: originY, width: width, height: height)
        field.textContainer?.widthTracksTextView = true
        field.textContainer?.containerSize = CGSize(width: width - 10, height: height)
        field.string = mark.text ?? "1"
        field.placeholder = "1"
        field.delegate = self
        let fontSize = max(13, min(22, radius * 0.95))
        let font = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .bold)
        field.applyNumberBadgeStyle(font: font, badgeColor: NSColor(hex: mark.colorHex))
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        field.textContainerInset = NSSize(width: 5, height: max(2, floor((height - lineHeight) * 0.5)))
        textAnchor = anchor
        textField = field
        addSubview(field)
        window?.makeFirstResponder(field)
        field.setSelectedRange(NSRange(location: 0, length: (field.string as NSString).length))
        if window != nil { NSCursor.iBeam.set() }
        needsDisplay = true
    }

    private func openTextField(anchor: UnitPoint, text: String) {
        textAnchor = anchor
        let origin = imagePoint(anchor, in: imageRect)
        // The mark's anchor is the top-left of its text; the editor keeps its
        // own padding around that point, so nothing shifts when it commits.
        let inset = AnnotationTextStyle.editingInset(for: fieldPresentation)
        let field = CanvasAnnotationTextField()
        field.frame = CGRect(x: origin.x - inset.width, y: origin.y - inset.height, width: 88, height: 30)
        field.string = text
        field.placeholder = L("输入文字")
        // Without this the editor never talks back: the box would not grow
        // while typing, and Esc / ⌘Return would not commit.
        field.delegate = self
        textField = field
        field.onCommandDrag = { [weak self] _, delta in
            guard let self else { return }
            self.moveActiveTextBy(dx: delta.x, dy: delta.y)
        }
        addSubview(field)
        resizeTextField(field)
        styleTextField(field)
        window?.makeFirstResponder(field)
        field.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        if window != nil { NSCursor.iBeam.set() }
        needsDisplay = true
    }

    /// Moves the open text note by a delta while keeping it inside the image.
    func moveActiveTextBy(dx: CGFloat, dy: CGFloat) {
        guard let field = textField else { return }
        let rect = imageRect
        let proposedX = field.frame.origin.x + dx
        let proposedY = field.frame.origin.y + dy
        let clampedX = min(max(rect.minX, proposedX), max(rect.minX, rect.maxX - 44))
        let clampedY = min(max(rect.minY, proposedY), max(rect.minY, rect.maxY - min(field.frame.height, rect.height)))
        field.setFrameOrigin(CGPoint(x: clampedX, y: clampedY))
        let inset = AnnotationTextStyle.editingInset(for: fieldPresentation)
        textAnchor = normalized(CGPoint(x: clampedX + inset.width, y: clampedY + inset.height))
        needsDisplay = true
        NSCursor.closedHand.set()
    }

    private func styleTextField(_ field: CanvasAnnotationTextField) {
        // Same font, color and decoration as ImageRenderer.drawText, so the
        // text being typed already looks like the committed mark.
        let displayScale = imageRect.height / max(1, imageSize.height)
        let fontSize = max(8, CGFloat(textFraction) * imageSize.height) * displayScale
        field.applyStyle(font: AnnotationTextStyle.font(size: fontSize), color: NSColor(hex: textColor),
                         presentation: fieldPresentation)
        resizeTextField(field)
        needsDisplay = true
    }

    private func resizeTextField(_ field: CanvasAnnotationTextField) {
        guard let font = field.font else { return }
        // Grow with the text, starting at the placeholder's width, instead of
        // a fixed 360 pt box that dwarfed short labels.
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let placeholder = (field.placeholder as NSString).size(withAttributes: attributes)
        let inset = AnnotationTextStyle.editingInset(for: fieldPresentation)
        let rightLimit = max(field.frame.minX + 48, min(bounds.maxX, imageRect.maxX + inset.width))
        let available = max(48, rightLimit - field.frame.minX)
        let contentMaxWidth = max(32, available - inset.width * 2)
        let rawText = field.string
        let probeText = rawText.isEmpty ? field.placeholder : (rawText + (rawText.hasSuffix("\n") ? " " : ""))
        let singleLine = (probeText as NSString).size(withAttributes: attributes)
        let wrapped = (probeText as NSString).boundingRect(
            with: NSSize(width: contentMaxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        let naturalWidth = ceil(max(placeholder.width, min(singleLine.width, contentMaxWidth)))
        let width = min(available, max(72, naturalWidth) + inset.width * 2)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        // A trailing newline opens an empty line for the caret, like the
        // committed mark reserves one.
        let height = max(lineHeight, ceil(wrapped.height))
        field.textContainerInset = inset
        field.textContainer?.size = CGSize(width: width - inset.width * 2,
                                           height: CGFloat.greatestFiniteMagnitude)
        field.setFrameSize(CGSize(width: width, height: height + inset.height * 2))
        needsDisplay = true
    }

    private func finishText(commit: Bool) {
        guard let field = textField else { return }
        textField = nil
        let value = field.string.trimmingCharacters(in: .whitespacesAndNewlines)
        // Hand the keyboard back before removing the view, so the single-key
        // shortcuts keep working right after the text is committed.
        if window?.firstResponder === field { window?.makeFirstResponder(self) }
        field.removeFromSuperview()
        if let window {
            let local = convert(window.mouseLocationOutsideOfEventStream, from: nil)
            if bounds.contains(local), receivesClicks(at: local) {
                updatePointer(at: local)
            } else {
                shownPointerTarget = nil
                NSCursor.arrow.set()
            }
        }
        needsDisplay = true
        let anchor = textAnchor
        textAnchor = nil
        if let original = editingTextMark {
            editingTextMark = nil
            if original.tool == .number {
                if commit, !value.isEmpty {
                    let clean = String(value.prefix(4))
                    var updated = original
                    updated.text = clean
                    if !textColor.isEmpty, textColor.uppercased() != original.colorHex.uppercased() {
                        updated.colorHex = textColor
                    }
                    replaceLocally(updated)
                    if updated != original {
                        publishEdit(updated)
                        let size = imagePointSize
                        publish { $0.onSelectMark?(updated, size) }
                    }
                } else {
                    rerender()
                }
                needsDisplay = true
                return
            }
            if commit, value.isEmpty {
                // Clearing the text removes the annotation.
                marks.removeAll { $0.id == original.id }
                if selectedMarkID == original.id { selectedMarkID = nil }
                rerender()
                publish { $0.onDeleteMark?(original.id) }
            } else if commit {
                var updated = original
                updated.text = value
                // Only record values that changed, so reopening text without
                // editing it adds no undo step.
                if textColor.uppercased() != original.colorHex.uppercased() { updated.colorHex = textColor }
                if textFraction != (original.fontSize ?? 0.035) { updated.fontSize = textFraction }
                if fieldPresentation != (original.textPresentation ?? .plain) {
                    updated.textPresentation = fieldPresentation
                }
                if let anchor, [original.points.first ?? anchor] != [anchor] { updated.points = [anchor] }
                replaceLocally(updated)
                if updated != original { publishEdit(updated) }
            } else {
                rerender()
            }
            needsDisplay = true
            return
        }
        if commit, !value.isEmpty, let anchor {
            let mark = Mark(tool: .text, points: [anchor], colorHex: textColor, text: value,
                            fontSize: textFraction, lineWidth: nil,
                            textPresentation: fieldPresentation)
            selectedMarkID = mark.id
            publish { $0.onMark?(mark) }
        }
    }

    func commitPendingText() { finishText(commit: true) }

    // MARK: Text editor delegate (the open text mark)

    /// Typing keeps the box fitted to the text; the committed mark reserves
    /// a line after a trailing newline, so the editor does too.
    func textDidChange(_ notification: Notification) {
        if let textField, editingTextMark?.tool != .number { resizeTextField(textField) }
    }

    /// Input methods move the selection while composing, without a text
    /// change: follow it so the box grows at the same time.
    func textViewDidChangeSelection(_ notification: Notification) {
        if let textField, editingTextMark?.tool != .number { resizeTextField(textField) }
    }

    /// Esc commits the text (as in Kitty Tools) instead of throwing it away;
    /// the canvas handles the next Esc, which then leaves the capture.
    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            finishText(commit: true)
            window?.makeFirstResponder(self)
            return true
        case #selector(NSResponder.insertNewline(_:)), #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)):
            if editingTextMark?.tool == .number {
                finishText(commit: true)
                window?.makeFirstResponder(self)
                return true
            }
            // Return inserts a line; only an unmodified Return would commit.
            let flags = NSApp.currentEvent?.modifierFlags.intersection([.command, .option]) ?? []
            if !flags.isEmpty {
                finishText(commit: true)
                window?.makeFirstResponder(self)
                return true
            }
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        default:
            return false
        }
    }
}

/// The open text annotation. A borderless, backgroundless text view that
/// draws exactly what the committed mark will look like (soft drop shadow,
/// white/black outline or a colored plate), so there is no restyling jump
/// when the text is committed. ⌘-drag moves it from anywhere inside; a plain
/// click keeps editing the text; Esc or a click outside commits it.
private final class CanvasAnnotationTextField: NSTextView {
    var placeholder = ""
    var onCommandDrag: ((NSEvent, CGPoint) -> Void)?
    private var commandDragStart: CGPoint?
    private var plateColor: NSColor?
    private var solidBadgeColor: NSColor?
    private var cursorTrackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTrackingArea { removeTrackingArea(cursorTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeInActiveApp, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func resetCursorRects() {
        discardCursorRects()
    }

    init() {
        let storage = NSTextStorage()
        let container = NSTextContainer(size: CGSize(width: CGFloat.greatestFiniteMagnitude,
                                                     height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = false
        container.heightTracksTextView = false
        container.lineFragmentPadding = 0
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        drawsBackground = false
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        isHorizontallyResizable = false
        isVerticallyResizable = false
        textContainerInset = .zero
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isIncrementalSearchingEnabled = false
        wantsLayer = true
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Applies the mark's typography and decoration. The typing attributes
    /// carry them, so newly typed characters pick the same look up at once.
    func applyStyle(font: NSFont, color: NSColor, presentation: TextPresentation) {
        solidBadgeColor = nil
        typingAttributes = AnnotationTextStyle.attributes(
            font: font, color: color, presentation: presentation
        )
        insertionPointColor = AnnotationTextStyle.caretColor(for: color, presentation: presentation)
        selectedTextAttributes = [.backgroundColor: SelectionChrome.accent.withAlphaComponent(0.32)]
        let length = textStorage?.length ?? 0
        if length > 0 {
            textStorage?.setAttributes(typingAttributes, range: NSRange(location: 0, length: length))
        }
        plateColor = presentation == .highlighted ? color : nil
        needsDisplay = true
    }

    /// Solid high-contrast pill styling for inline editing of a sequence number badge.
    func applyNumberBadgeStyle(font: NSFont, badgeColor: NSColor) {
        plateColor = nil
        solidBadgeColor = badgeColor
        let srgb = badgeColor.usingColorSpace(.sRGB) ?? badgeColor
        let luminance = 0.2126 * srgb.redComponent + 0.7152 * srgb.greenComponent + 0.0722 * srgb.blueComponent
        let isLightBadge = luminance > 0.72
        let foreground: NSColor = isLightBadge
            ? NSColor(srgbRed: 0.08, green: 0.10, blue: 0.14, alpha: 1.0)
            : .white
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        typingAttributes = [
            .font: font,
            .foregroundColor: foreground,
            .paragraphStyle: paragraph
        ]
        insertionPointColor = foreground
        selectedTextAttributes = [
            .backgroundColor: isLightBadge
                ? SelectionChrome.accent.withAlphaComponent(0.28)
                : NSColor.black.withAlphaComponent(0.32),
            .foregroundColor: foreground
        ]
        let length = textStorage?.length ?? 0
        if length > 0 {
            textStorage?.setAttributes(typingAttributes, range: NSRange(location: 0, length: length))
        }
        needsDisplay = true
    }

    /// The plate is drawn (not a sublayer, which would sit on top of the
    /// text in a layer-backed view) and hugs the text exactly like the
    /// committed background does.
    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        if let solidBadgeColor {
            let pillRect = bounds.insetBy(dx: 1.5, dy: 1.5)
            let radius = pillRect.height * 0.5
            let path = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.set()
            solidBadgeColor.setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSColor.white.withAlphaComponent(0.96).setStroke()
            path.lineWidth = 2.0
            path.stroke()
            return
        }
        guard let plateColor, let font, let glyph = layoutManager, let container = textContainer else { return }
        let used = glyph.usedRect(for: container)
        let padding = max(3, font.pointSize * 0.2)
        let radius = AnnotationTextStyle.plateCornerRadius(for: font.pointSize)
        // flipped view: y grows downward, same as the used rect
        let box = CGRect(x: textContainerOrigin.x + used.minX - padding,
                         y: textContainerOrigin.y + used.minY - padding * 0.55,
                         width: used.width + padding * 2,
                         height: used.height + padding * 1.1)
        let path = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
        plateColor.withAlphaComponent(0.2).setFill()
        path.fill()
        plateColor.withAlphaComponent(0.34).setStroke()
        path.lineWidth = max(0.7, font.pointSize * 0.035)
        path.stroke()
    }

    override func draw(_ dirtyRect: NSRect) {
        if string.isEmpty, !placeholder.isEmpty {
            let attributes = AnnotationTextStyle.attributes(
                font: font ?? NSFont.systemFont(ofSize: 12), color: NSColor.placeholderTextColor,
                presentation: .plain
            )
            (placeholder as NSString).draw(at: textContainerOrigin, withAttributes: attributes)
        }
        super.draw(dirtyRect)
    }

    /// Command-drag moves the whole note from anywhere inside it; a plain
    /// click keeps editing the text.
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), onCommandDrag != nil {
            commandDragStart = convert(event.locationInWindow, from: nil)
            NSCursor.closedHand.set()
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = commandDragStart, let onCommandDrag else {
            super.mouseDragged(with: event)
            return
        }
        let current = convert(event.locationInWindow, from: nil)
        onCommandDrag(event, CGPoint(x: current.x - start.x, y: current.y - start.y))
    }

    override func mouseUp(with event: NSEvent) {
        if commandDragStart != nil {
            commandDragStart = nil
            window?.makeFirstResponder(self)
            return
        }
        super.mouseUp(with: event)
    }

    override func mouseMoved(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            NSCursor.openHand.set()
        } else {
            NSCursor.iBeam.set()
        }
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
        super.mouseExited(with: event)
    }

    override func cursorUpdate(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            NSCursor.openHand.set()
        } else {
            NSCursor.iBeam.set()
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { nil }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        // Show the hand as soon as ⌘ goes down, not only on the next move.
        if event.modifierFlags.contains(.command) {
            NSCursor.openHand.set()
        } else {
            NSCursor.iBeam.set()
        }
    }

    override var acceptsFirstResponder: Bool { true }
}

extension NativeImageCanvas {
    /// Whether a text view is one of the canvas's annotation editors (the
    /// app's Esc monitor must leave the key to it, as it commits the text).
    static func isTextAnnotationEditor(_ view: NSTextView) -> Bool {
        view is CanvasAnnotationTextField
    }
}

/// A freehand stroke: consecutive midpoints joined by curves through the
/// sampled points, so a hand-drawn line has no corners. The caller sets the
/// stroke color and width, then strokes the path.
private func addFreehand(_ points: [CGPoint], to path: NSBezierPath) {
    guard let first = points.first, let last = points.last else { return }
    path.move(to: first)
    var start = first
    for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
        let end = CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2)
        // NSBezierPath only has cubic curves: the cubic that draws the same
        // arc as a quadratic through `point`.
        path.curve(to: end,
                   controlPoint1: CGPoint(x: start.x + (point.x - start.x) * 2 / 3,
                                          y: start.y + (point.y - start.y) * 2 / 3),
                   controlPoint2: CGPoint(x: end.x + (point.x - end.x) * 2 / 3,
                                          y: end.y + (point.y - end.y) * 2 / 3))
        start = end
    }
    // A single point is a zero-length line, which the round cap draws as a dot.
    path.line(to: last)
}

/// Typography shared by the text editor and the renderer, so the committed
/// mark is pixel-for-pixel the text the user was looking at.
enum AnnotationTextStyle {
    static func font(size: CGFloat) -> NSFont {
        let base = NSFont.systemFont(ofSize: max(4, size), weight: .semibold)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: max(4, size)) } ?? base
    }

    static func attributes(font: NSFont, color: NSColor,
                           presentation: TextPresentation) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        switch presentation {
        case .plain:
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = .zero
            attributes[.shadow] = shadow
        case .outlined:
            attributes[.strokeColor] = outlineColor(for: color)
            attributes[.strokeWidth] = -3.2
        case .highlighted:
            attributes[.foregroundColor] = inkColor(for: color)
        }
        return attributes
    }

    private static func luminance(_ color: NSColor) -> CGFloat {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let red: CGFloat = rgb.redComponent
        let green: CGFloat = rgb.greenComponent
        let blue: CGFloat = rgb.blueComponent
        return 0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// A dark outline for light text, white for dark text.
    static func outlineColor(for color: NSColor) -> NSColor {
        luminance(color) > 0.72 ? NSColor.black : NSColor.white
    }

    /// The text color on a colored plate: dark on yellow/white, white else.
    static func inkColor(for color: NSColor) -> NSColor {
        luminance(color) > 0.6 ? NSColor.black : NSColor.white
    }

    static func caretColor(for color: NSColor, presentation: TextPresentation) -> NSColor {
        presentation == .highlighted ? inkColor(for: color) : color
    }

    static func plateCornerRadius(for fontSize: CGFloat) -> CGFloat {
        max(3, fontSize * 0.28)
    }

    /// Padding around the text while editing: room for the drop shadow and
    /// outline so they are not clipped, and the plate's own padding.
    static func editingInset(for presentation: TextPresentation) -> CGSize {
        switch presentation {
        case .plain: return CGSize(width: 6, height: 4)
        case .outlined: return CGSize(width: 4, height: 4)
        case .highlighted: return CGSize(width: 6, height: 3)
        }
    }
}

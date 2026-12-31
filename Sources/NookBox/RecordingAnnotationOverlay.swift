import AppKit
import Combine
import Foundation

enum RecordingAnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case pen
    case arrow
    case rectangle
    case ellipse

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pen: return L("画笔")
        case .arrow: return L("箭头")
        case .rectangle: return L("矩形")
        case .ellipse: return L("椭圆")
        }
    }

    var symbol: String {
        switch self {
        case .pen: return "pencil"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        }
    }
}

struct RecordingAnnotationStroke: Identifiable, Equatable, Sendable {
    let id: UUID
    let tool: RecordingAnnotationTool
    let colorHex: String
    let lineWidth: CGFloat
    var points: [CGPoint]

    init(
        id: UUID = UUID(),
        tool: RecordingAnnotationTool,
        colorHex: String,
        lineWidth: CGFloat,
        points: [CGPoint]
    ) {
        self.id = id
        self.tool = tool
        self.colorHex = colorHex
        self.lineWidth = lineWidth
        self.points = points
    }
}

@MainActor
final class RecordingAnnotationState: ObservableObject {
    static let presetColors: [String] = [
        "F05A52", "F29A38", "F1CF45", "58B75B", "0C6EF3", "FFFFFF"
    ]
    static let widthPresets: [CGFloat] = [2.5, 4.0, 6.5]

    @Published var isToolbarVisible = false
    @Published var activeTool: RecordingAnnotationTool?
    @Published var colorHex = "F05A52"
    @Published var lineWidth: CGFloat = 4.0
    @Published private(set) var strokes: [RecordingAnnotationStroke] = []
    @Published private(set) var redoStack: [RecordingAnnotationStroke] = []

    var isDrawingEnabled: Bool { activeTool != nil }
    var canUndo: Bool { !strokes.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var hasAnnotations: Bool { !strokes.isEmpty }

    func toggleAnnotationDrawer() {
        if !isToolbarVisible {
            isToolbarVisible = true
            if activeTool == nil {
                activeTool = .pen
            }
        } else {
            activeTool = nil
            isToolbarVisible = false
        }
    }

    func selectTool(_ tool: RecordingAnnotationTool?) {
        if let tool, activeTool == tool {
            activeTool = nil
        } else {
            activeTool = tool
        }
    }

    func selectColor(_ hex: String) {
        colorHex = hex
        if activeTool == nil {
            activeTool = .pen
        }
    }

    func cycleLineWidth() {
        if let index = Self.widthPresets.firstIndex(where: { abs($0 - lineWidth) < 0.25 }) {
            lineWidth = Self.widthPresets[(index + 1) % Self.widthPresets.count]
        } else {
            lineWidth = Self.widthPresets[1]
        }
    }

    func appendStroke(_ stroke: RecordingAnnotationStroke) {
        guard stroke.points.count >= 2 else { return }
        strokes.append(stroke)
        redoStack.removeAll(keepingCapacity: false)
    }

    func undo() {
        guard let last = strokes.popLast() else { return }
        redoStack.append(last)
    }

    func redo() {
        guard let restored = redoStack.popLast() else { return }
        strokes.append(restored)
    }

    func clear() {
        guard !strokes.isEmpty || !redoStack.isEmpty else { return }
        strokes.removeAll(keepingCapacity: false)
        redoStack.removeAll(keepingCapacity: false)
    }

    func exitDrawingMode() {
        activeTool = nil
    }
}

/// Transparent floating overlay positioned over the recording region.
/// Kept OUT of `SCContentFilter.excludingWindows` so everything drawn live
/// is captured directly into the recorded MP4 / GIF, while passing clicks
/// straight through to underlying apps whenever drawing mode is off.
@MainActor
final class RecordingAnnotationController {
    let window: NSPanel
    let state: RecordingAnnotationState
    private let canvasView: RecordingAnnotationCanvasView
    private var cancellable: AnyCancellable?

    init(frame: CGRect, state: RecordingAnnotationState) {
        self.state = state
        let panel = RecordingAnnotationPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.title = "Trove · 录屏画板"
        panel.isReleasedWhenClosed = false
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.ignoresMouseEvents = !state.isDrawingEnabled

        let canvas = RecordingAnnotationCanvasView(
            frame: CGRect(origin: .zero, size: frame.size),
            state: state
        )
        canvas.autoresizingMask = [.width, .height]
        panel.contentView = canvas

        self.window = panel
        self.canvasView = canvas

        cancellable = state.$activeTool.sink { [weak panel, weak canvas] tool in
            let drawing = tool != nil
            panel?.ignoresMouseEvents = !drawing
            if drawing, let canvas {
                DispatchQueue.main.async {
                    panel?.invalidateCursorRects(for: canvas)
                }
            } else {
                NSCursor.arrow.set()
            }
        }
    }

    func show() {
        window.orderFront(nil)
    }

    func close() {
        cancellable?.cancel()
        cancellable = nil
        window.orderOut(nil)
        window.contentView = nil
    }
}

private final class RecordingAnnotationPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
private final class RecordingAnnotationCanvasView: NSView {
    private let state: RecordingAnnotationState
    private var draftStroke: RecordingAnnotationStroke?
    private var cancellables: Set<AnyCancellable> = []
    private var drawingEnabled = false
    private var cursorTrackingArea: NSTrackingArea?

    init(frame frameRect: NSRect, state: RecordingAnnotationState) {
        self.state = state
        self.drawingEnabled = state.isDrawingEnabled
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        state.$strokes
            .sink { [weak self] _ in self?.needsDisplay = true }
            .store(in: &cancellables)
        state.$activeTool
            .sink { [weak self] tool in
                guard let self else { return }
                let enabled = tool != nil
                self.drawingEnabled = enabled
                self.draftStroke = nil
                self.needsDisplay = true
                self.window?.invalidateCursorRects(for: self)
                if !enabled {
                    NSCursor.arrow.set()
                }
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let cursorTrackingArea { removeTrackingArea(cursorTrackingArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }

    override func resetCursorRects() {
        discardCursorRects()
        if drawingEnabled {
            addCursorRect(bounds, cursor: .crosshair)
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        (drawingEnabled ? NSCursor.crosshair : NSCursor.arrow).set()
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        guard let tool = state.activeTool else { return }
        let point = convert(event.locationInWindow, from: nil)
        draftStroke = RecordingAnnotationStroke(
            tool: tool,
            colorHex: state.colorHex,
            lineWidth: state.lineWidth,
            points: [point, point]
        )
        NSCursor.crosshair.set()
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard var stroke = draftStroke, let start = stroke.points.first else { return }
        let raw = convert(event.locationInWindow, from: nil)
        let point = constrainedPoint(from: start, to: raw, tool: stroke.tool, modifiers: event.modifierFlags)
        switch stroke.tool {
        case .pen:
            if let last = stroke.points.last, hypot(point.x - last.x, point.y - last.y) >= 1.5 {
                stroke.points.append(point)
            }
        case .arrow, .rectangle, .ellipse:
            stroke.points = [start, point]
        }
        draftStroke = stroke
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard var stroke = draftStroke, let start = stroke.points.first else { return }
        let raw = convert(event.locationInWindow, from: nil)
        let point = constrainedPoint(from: start, to: raw, tool: stroke.tool, modifiers: event.modifierFlags)
        switch stroke.tool {
        case .pen:
            if let last = stroke.points.last, hypot(point.x - last.x, point.y - last.y) >= 0.5 {
                stroke.points.append(point)
            }
        case .arrow, .rectangle, .ellipse:
            stroke.points = [start, point]
        }
        draftStroke = nil
        if let first = stroke.points.first, let last = stroke.points.last,
           stroke.points.count > 2 || hypot(last.x - first.x, last.y - first.y) >= 2.5 {
            state.appendStroke(stroke)
        }
        needsDisplay = true
    }

    private func constrainedPoint(
        from start: CGPoint,
        to raw: CGPoint,
        tool: RecordingAnnotationTool,
        modifiers: NSEvent.ModifierFlags
    ) -> CGPoint {
        guard modifiers.contains(.shift) else { return raw }
        let dx = raw.x - start.x
        let dy = raw.y - start.y
        switch tool {
        case .rectangle, .ellipse:
            let side = max(abs(dx), abs(dy))
            return CGPoint(x: start.x + (dx < 0 ? -side : side), y: start.y + (dy < 0 ? -side : side))
        case .arrow:
            let angle = atan2(dy, dx)
            let snapped = (angle / (.pi / 4)).rounded() * (.pi / 4)
            let length = hypot(dx, dy)
            return CGPoint(x: start.x + cos(snapped) * length, y: start.y + sin(snapped) * length)
        case .pen:
            return raw
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.clear(dirtyRect)
        context.setShouldAntialias(true)
        context.setAllowsAntialiasing(true)
        for stroke in state.strokes {
            draw(stroke, in: context)
        }
        if let draftStroke {
            draw(draftStroke, in: context)
        }
    }

    private func draw(_ stroke: RecordingAnnotationStroke, in context: CGContext) {
        guard let first = stroke.points.first, let last = stroke.points.last, stroke.points.count >= 2 else { return }
        let baseColor = NSColor(hex: stroke.colorHex)
        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        switch stroke.tool {
        case .pen:
            context.setShadow(
                offset: CGSize(width: 0, height: -1),
                blur: 2.5,
                color: NSColor.black.withAlphaComponent(0.32).cgColor
            )
            context.setStrokeColor(baseColor.cgColor)
            context.setLineWidth(stroke.lineWidth)
            let path = smoothFreehandPath(for: stroke.points)
            context.addPath(path)
            context.strokePath()

        case .arrow:
            let dx = last.x - first.x
            let dy = last.y - first.y
            let length = hypot(dx, dy)
            guard length >= 2 else { break }
            context.setShadow(
                offset: CGSize(width: 0, height: -1),
                blur: 2.5,
                color: NSColor.black.withAlphaComponent(0.32).cgColor
            )
            let headLength = min(max(12, stroke.lineWidth * 4.2), length * 0.48)
            let headWidth = headLength * 0.72
            let ux = dx / length
            let uy = dy / length
            let shaftEnd = CGPoint(x: last.x - ux * headLength * 0.78, y: last.y - uy * headLength * 0.78)

            context.setStrokeColor(baseColor.cgColor)
            context.setLineWidth(stroke.lineWidth)
            context.beginPath()
            context.move(to: first)
            context.addLine(to: shaftEnd)
            context.strokePath()

            let perpX = -uy
            let perpY = ux
            let leftWing = CGPoint(
                x: last.x - ux * headLength + perpX * headWidth / 2,
                y: last.y - uy * headLength + perpY * headWidth / 2
            )
            let rightWing = CGPoint(
                x: last.x - ux * headLength - perpX * headWidth / 2,
                y: last.y - uy * headLength - perpY * headWidth / 2
            )
            context.setFillColor(baseColor.cgColor)
            context.beginPath()
            context.move(to: last)
            context.addLine(to: leftWing)
            context.addLine(to: rightWing)
            context.closePath()
            context.fillPath()

        case .rectangle:
            let rect = CGRect(
                x: min(first.x, last.x),
                y: min(first.y, last.y),
                width: abs(last.x - first.x),
                height: abs(last.y - first.y)
            )
            guard rect.width >= 1 || rect.height >= 1 else { break }
            context.setShadow(
                offset: CGSize(width: 0, height: -1),
                blur: 2.5,
                color: NSColor.black.withAlphaComponent(0.32).cgColor
            )
            context.setStrokeColor(baseColor.cgColor)
            context.setLineWidth(stroke.lineWidth)
            context.stroke(rect)

        case .ellipse:
            let rect = CGRect(
                x: min(first.x, last.x),
                y: min(first.y, last.y),
                width: abs(last.x - first.x),
                height: abs(last.y - first.y)
            )
            guard rect.width >= 1 || rect.height >= 1 else { break }
            context.setShadow(
                offset: CGSize(width: 0, height: -1),
                blur: 2.5,
                color: NSColor.black.withAlphaComponent(0.32).cgColor
            )
            context.setStrokeColor(baseColor.cgColor)
            context.setLineWidth(stroke.lineWidth)
            context.strokeEllipse(in: rect)
        }
        context.restoreGState()
    }

    private func smoothFreehandPath(for points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 2 {
            path.addLine(to: points[1])
            return path
        }
        for index in 1..<(points.count - 1) {
            let current = points[index]
            let next = points[index + 1]
            let mid = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
            path.addQuadCurve(to: mid, control: current)
        }
        if let last = points.last {
            path.addLine(to: last)
        }
        return path
    }
}

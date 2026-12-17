import AppKit
import PDFKit
import SwiftUI

struct PDFEditCanvasView: NSViewRepresentable {
    let document: PDFDocument
    let revision: Int
    let pageIndex: Int
    let session: PDFEditSession
    let selectedID: UUID?
    let insertTextMode: Bool
    @Binding var zoomScale: CGFloat
    let resetSerial: Int

    let onSelect: (UUID?) -> Void
    let onBeginUndoableChange: () -> Void
    let onSessionChange: (PDFEditSession) -> Void
    let onInteractionEnd: () -> Void
    let onInsertText: (CGPoint) -> Void
    let onDeleteSelected: () -> Void
    let onCancelModes: () -> Void

    func makeNSView(context: Context) -> PDFEditCanvasNSView {
        let view = PDFEditCanvasNSView()
        bind(view)
        view.configure(
            document: document, revision: revision, pageIndex: pageIndex,
            session: session, selectedID: selectedID,
            insertTextMode: insertTextMode, zoomScale: zoomScale, resetSerial: resetSerial
        )
        return view
    }

    func updateNSView(_ view: PDFEditCanvasNSView, context: Context) {
        bind(view)
        view.configure(
            document: document, revision: revision, pageIndex: pageIndex,
            session: session, selectedID: selectedID,
            insertTextMode: insertTextMode, zoomScale: zoomScale, resetSerial: resetSerial
        )
    }

    private func bind(_ view: PDFEditCanvasNSView) {
        view.onSelect = onSelect
        view.onBeginUndoableChange = onBeginUndoableChange
        view.onSessionChange = onSessionChange
        view.onInteractionEnd = onInteractionEnd
        view.onInsertText = onInsertText
        view.onDeleteSelected = onDeleteSelected
        view.onCancelModes = onCancelModes
        view.onZoomChange = { zoomScale = $0 }
    }
}

final class PDFEditCanvasNSView: NSView {
    var onSelect: ((UUID?) -> Void)?
    var onBeginUndoableChange: (() -> Void)?
    var onSessionChange: ((PDFEditSession) -> Void)?
    var onInteractionEnd: (() -> Void)?
    var onInsertText: ((CGPoint) -> Void)?
    var onDeleteSelected: (() -> Void)?
    var onCancelModes: (() -> Void)?
    var onZoomChange: ((CGFloat) -> Void)?

    private enum DragState {
        case pan(startOffset: CGPoint, startView: CGPoint)
        case moveImage(id: UUID, startBounds: CGRect, startPage: CGPoint, didBegin: Bool)
        case resizeImage(id: UUID, corner: CGPoint, fixed: CGPoint, startBounds: CGRect, startPage: CGPoint, didBegin: Bool)
    }

    private var document: PDFDocument?
    private var revision = -1
    private var pageIndex = 0
    private var session = PDFEditSession()
    private var selectedID: UUID?
    private var insertTextMode = false
    private var zoom: CGFloat = 1
    private var offset: CGPoint = .zero
    private var lastResetSerial = 0
    private var hasConfigured = false
    private var hoveredID: UUID?
    private var tracking: NSTrackingArea?
    private var dragState: DragState?

    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    private let accent = NSColor(srgbRed: 0.047, green: 0.431, blue: 0.953, alpha: 1)

    // MARK: Configuration

    func configure(
        document: PDFDocument,
        revision: Int,
        pageIndex: Int,
        session: PDFEditSession,
        selectedID: UUID?,
        insertTextMode: Bool,
        zoomScale: CGFloat,
        resetSerial: Int
    ) {
        let pageChanged = self.pageIndex != pageIndex || self.document !== document
        let documentChanged = self.document !== document || self.revision != revision
        self.document = document
        self.revision = revision
        self.pageIndex = pageIndex
        self.session = session
        self.selectedID = selectedID
        self.insertTextMode = insertTextMode

        let targetZoom = clampZoom(zoomScale)
        if !hasConfigured {
            hasConfigured = true
            zoom = targetZoom
            lastResetSerial = resetSerial
        } else if resetSerial != lastResetSerial {
            lastResetSerial = resetSerial
            zoom = targetZoom
            offset = .zero
        } else if abs(zoom - targetZoom) > 0.001 {
            setZoom(targetZoom, anchor: CGPoint(x: bounds.midX, y: bounds.midY), notify: false)
        }

        if pageChanged {
            offset = .zero
            hoveredID = nil
            dragState = nil
        } else if documentChanged {
            dragState = nil
        }
        constrainOffset()
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        constrainOffset()
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    // MARK: Geometry

    private var currentPage: PDFPage? {
        guard let document, pageIndex >= 0, pageIndex < document.pageCount else { return nil }
        return document.page(at: pageIndex)
    }

    private func clampZoom(_ value: CGFloat) -> CGFloat {
        min(3.0, max(0.4, value))
    }

    private func layoutGeometry() -> (rect: CGRect, transform: CGAffineTransform) {
        guard let page = currentPage, page.pageRef != nil,
              bounds.width > 1, bounds.height > 1 else { return (.zero, .identity) }
        let display = PDFEditRenderer.displaySize(for: page)
        guard display.width > 1, display.height > 1 else { return (.zero, .identity) }
        let inset: CGFloat = 20
        let availableWidth = max(40, bounds.width - inset * 2)
        let availableHeight = max(40, bounds.height - inset * 2)
        let fit = min(availableWidth / display.width, availableHeight / display.height)
        let scale = fit * zoom
        let size = CGSize(width: display.width * scale, height: display.height * scale)
        let rect = CGRect(
            x: (bounds.width - size.width) / 2 + offset.x,
            y: (bounds.height - size.height) / 2 + offset.y,
            width: size.width, height: size.height
        )
        let transform = PDFEditRenderer.pageToRectTransform(for: page, rect: rect)
        return (rect, transform)
    }

    private func constrainOffset() {
        guard let page = currentPage, bounds.width > 1, bounds.height > 1 else {
            offset = .zero
            return
        }
        let display = PDFEditRenderer.displaySize(for: page)
        guard display.width > 1, display.height > 1 else { offset = .zero; return }
        let inset: CGFloat = 20
        let availableWidth = max(40, bounds.width - inset * 2)
        let availableHeight = max(40, bounds.height - inset * 2)
        let fit = min(availableWidth / display.width, availableHeight / display.height)
        let scale = fit * zoom
        let width = display.width * scale
        let height = display.height * scale
        let limitX = max(0, (width - bounds.width) / 2)
        let limitY = max(0, (height - bounds.height) / 2)
        offset.x = min(limitX, max(-limitX, offset.x))
        offset.y = min(limitY, max(-limitY, offset.y))
    }

    private func setZoom(_ target: CGFloat, anchor: CGPoint, notify: Bool) {
        let next = clampZoom(target)
        guard abs(next - zoom) > 0.0001 else { return }
        let before = layoutGeometry().rect
        guard before.width > 1, before.height > 1 else { zoom = next; return }
        let unitX = (anchor.x - before.minX) / before.width
        let unitY = (anchor.y - before.minY) / before.height
        zoom = next
        offset = .zero
        let base = layoutGeometry().rect
        guard base.width > 1, base.height > 1 else { return }
        let desiredOriginX = anchor.x - unitX * base.width
        let desiredOriginY = anchor.y - unitY * base.height
        offset = CGPoint(x: desiredOriginX - base.minX, y: desiredOriginY - base.minY)
        constrainOffset()
        needsDisplay = true
        if notify { onZoomChange?(zoom) }
    }

    private func viewRect(forPage pageRect: CGRect, transform: CGAffineTransform) -> CGRect {
        let p1 = CGPoint(x: pageRect.minX, y: pageRect.minY).applying(transform)
        let p2 = CGPoint(x: pageRect.maxX, y: pageRect.maxY).applying(transform)
        return CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y),
                      width: abs(p1.x - p2.x), height: abs(p1.y - p2.y))
    }

    private func viewScale(of transform: CGAffineTransform) -> CGFloat {
        max(0.05, sqrt(abs(transform.a * transform.d - transform.b * transform.c)))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(Palette.nsWindowBackground.cgColor)
        context.fill(bounds)
        guard let page = currentPage, bounds.width > 1, bounds.height > 1 else { return }
        let geometry = layoutGeometry()
        guard geometry.rect.width > 1, geometry.rect.height > 1 else { return }

        // Paper backdrop with a soft shadow.
        context.saveGState()
        context.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 9,
                          color: NSColor.black.withAlphaComponent(0.20).cgColor)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(geometry.rect)
        context.restoreGState()

        let pageBox = page.bounds(for: .mediaBox)
        let state = session.pageState(pageIndex)

        context.saveGState()
        context.clip(to: geometry.rect)
        context.saveGState()
        context.concatenate(geometry.transform)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(pageBox)
        if let cgPage = page.pageRef {
            context.drawPDFPage(cgPage)
        }
        PDFEditRenderer.drawEdits(pageState: state, in: context, pageBounds: pageBox)
        context.restoreGState()

        drawAnnotations(page: page, in: geometry.rect, context: context)
        drawOverlays(page: page, state: state, in: context,
                     pageRect: geometry.rect, transform: geometry.transform, pageBox: pageBox)
        context.restoreGState()
    }

    private func drawAnnotations(page: PDFPage, in rect: CGRect, context: CGContext) {
        let annotations = page.annotations
        guard !annotations.isEmpty else { return }
        let display = PDFEditRenderer.displaySize(for: page)
        guard display.width > 0, display.height > 0 else { return }
        let scaleX = rect.width / display.width
        let scaleY = rect.height / display.height
        context.saveGState()
        context.clip(to: rect)
        context.translateBy(x: rect.minX, y: rect.minY)
        context.scaleBy(x: scaleX, y: scaleY)
        for annotation in annotations {
            annotation.draw(with: .mediaBox, in: context)
        }
        context.restoreGState()
    }

    private func boundsForElement(id: UUID, state: PDFPageEditState, pageBox: CGRect) -> CGRect? {
        if let text = state.texts.first(where: { $0.id == id }), !text.isDeleted {
            return PDFEditRenderer.displayBounds(for: text, pageBounds: pageBox)
        }
        if let image = state.images.first(where: { $0.id == id }), !image.isDeleted {
            return image.bounds
        }
        return nil
    }

    private func drawOverlays(
        page: PDFPage,
        state: PDFPageEditState,
        in context: CGContext,
        pageRect: CGRect,
        transform: CGAffineTransform,
        pageBox: CGRect
    ) {
        if let hoveredID, hoveredID != selectedID,
           let rect = boundsForElement(id: hoveredID, state: state, pageBox: pageBox) {
            let viewRect = viewRect(forPage: rect, transform: transform)
            context.saveGState()
            context.setFillColor(accent.withAlphaComponent(0.10).cgColor)
            context.fill(viewRect)
            context.setStrokeColor(accent.withAlphaComponent(0.85).cgColor)
            context.setLineWidth(1)
            context.stroke(viewRect.insetBy(dx: 0.5, dy: 0.5))
            context.restoreGState()
        }

        if let selectedID,
           let rect = boundsForElement(id: selectedID, state: state, pageBox: pageBox) {
            let viewRect = viewRect(forPage: rect, transform: transform)
            context.saveGState()
            context.setFillColor(accent.withAlphaComponent(0.09).cgColor)
            context.fill(viewRect)
            context.setStrokeColor(accent.cgColor)
            context.setLineWidth(1.8)
            context.stroke(viewRect.insetBy(dx: 0.9, dy: 0.9))
            context.restoreGState()

            if let image = state.images.first(where: { $0.id == selectedID }), !image.isDeleted {
                let corners = [
                    CGPoint(x: viewRect.minX, y: viewRect.minY),
                    CGPoint(x: viewRect.maxX, y: viewRect.minY),
                    CGPoint(x: viewRect.maxX, y: viewRect.maxY),
                    CGPoint(x: viewRect.minX, y: viewRect.maxY)
                ]
                for corner in corners {
                    let handle = CGRect(x: corner.x - 4, y: corner.y - 4, width: 8, height: 8)
                    context.saveGState()
                    context.setFillColor(NSColor.white.cgColor)
                    context.fill(handle)
                    context.setStrokeColor(accent.cgColor)
                    context.setLineWidth(1.5)
                    context.stroke(handle.insetBy(dx: 0.75, dy: 0.75))
                    context.restoreGState()
                }
            }
        }
    }

    // MARK: Hit Testing

    private func hitElement(
        atPage point: CGPoint,
        state: PDFPageEditState,
        pageBox: CGRect,
        tolerance: CGFloat
    ) -> (id: UUID, isImage: Bool)? {
        var best: (id: UUID, isImage: Bool, area: CGFloat)?
        for image in state.images where !image.isDeleted {
            let rect = image.bounds
            guard rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { continue }
            let area = rect.width * rect.height
            if best == nil || area < (best?.area ?? .greatestFiniteMagnitude) {
                best = (image.id, true, area)
            }
        }
        for text in state.texts where !text.isDeleted {
            let rect = PDFEditRenderer.displayBounds(for: text, pageBounds: pageBox)
            guard rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point) else { continue }
            let area = rect.width * rect.height
            if best == nil || area < (best?.area ?? .greatestFiniteMagnitude) {
                best = (text.id, false, area)
            }
        }
        return best.map { ($0.id, $0.isImage) }
    }

    private func handleCorners(of rect: CGRect) -> [(corner: CGPoint, opposite: CGPoint)] {
        [
            (CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY)),
            (CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY)),
            (CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.minY)),
            (CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY))
        ]
    }

    private func isOverSelectedHandle(at viewPoint: CGPoint, geometry: (rect: CGRect, transform: CGAffineTransform), state: PDFPageEditState) -> Bool {
        guard let selectedID,
              let image = state.images.first(where: { $0.id == selectedID }),
              !image.isDeleted else { return false }
        for pair in handleCorners(of: image.bounds) {
            let cornerView = pair.corner.applying(geometry.transform)
            if hypot(viewPoint.x - cornerView.x, viewPoint.y - cornerView.y) <= 9 {
                return true
            }
        }
        return false
    }

    // MARK: Session Mutation

    private func updateImage(id: UUID, _ transform: (inout PDFEditableImage) -> Void) {
        var state = session.pageState(pageIndex)
        guard let index = state.images.firstIndex(where: { $0.id == id }) else { return }
        transform(&state.images[index])
        session.pages[pageIndex] = state
    }

    private func publishSession() {
        onSessionChange?(session)
        needsDisplay = true
    }

    private func materializeImageData(id: UUID, page: PDFPage) {
        guard let image = session.pageState(pageIndex).images.first(where: { $0.id == id }),
              image.imageData == nil else { return }
        let rect = image.originalBounds ?? image.bounds
        var data = image.originalData
        if data == nil {
            let pixelWidth = image.pixelSize?.width ?? 0
            let scale = min(4, max(2, pixelWidth > 0 ? pixelWidth / max(1, rect.width) : 2))
            data = PDFContentDetector.renderRegionPNGData(page: page, rect: rect, scale: scale)
        }
        guard let data else { return }
        updateImage(id: id) { element in
            element.originalData = data
            element.imageData = data
        }
    }

    // MARK: Mouse & Keyboard

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let geometry = layoutGeometry()
        guard let page = currentPage, geometry.rect.width > 1 else { return }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let pagePoint = viewPoint.applying(geometry.transform.inverted())

        if insertTextMode {
            if geometry.rect.contains(viewPoint) {
                onInsertText?(pagePoint)
            }
            return
        }

        let pageBox = page.bounds(for: .mediaBox)
        let state = session.pageState(pageIndex)

        if let selectedID,
           let image = state.images.first(where: { $0.id == selectedID }),
           !image.isDeleted {
            for pair in handleCorners(of: image.bounds) {
                let cornerView = pair.corner.applying(geometry.transform)
                if hypot(viewPoint.x - cornerView.x, viewPoint.y - cornerView.y) <= 9 {
                    dragState = .resizeImage(
                        id: selectedID, corner: pair.corner, fixed: pair.opposite,
                        startBounds: image.bounds, startPage: pagePoint, didBegin: false
                    )
                    return
                }
            }
        }

        let tolerance = 3 / viewScale(of: geometry.transform)
        if let hit = hitElement(atPage: pagePoint, state: state, pageBox: pageBox, tolerance: tolerance) {
            if selectedID != hit.id {
                onSelect?(hit.id)
            }
            if hit.isImage,
               let image = state.images.first(where: { $0.id == hit.id }),
               !image.isDeleted {
                dragState = .moveImage(
                    id: hit.id, startBounds: image.bounds,
                    startPage: pagePoint, didBegin: false
                )
            } else {
                dragState = nil
            }
            needsDisplay = true
            return
        }

        if selectedID != nil {
            onSelect?(nil)
        }
        dragState = .pan(startOffset: offset, startView: viewPoint)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag = dragState, let page = currentPage else { return }
        let geometry = layoutGeometry()
        guard geometry.rect.width > 1 else { return }
        let viewPoint = convert(event.locationInWindow, from: nil)
        let pagePoint = viewPoint.applying(geometry.transform.inverted())
        let pageBox = page.bounds(for: .mediaBox)

        switch drag {
        case .pan(let startOffset, let startView):
            offset = CGPoint(x: startOffset.x + viewPoint.x - startView.x,
                             y: startOffset.y + viewPoint.y - startView.y)
            constrainOffset()
            needsDisplay = true

        case .moveImage(let id, let startBounds, let startPage, let didBegin):
            let dx = pagePoint.x - startPage.x
            let dy = pagePoint.y - startPage.y
            guard didBegin || abs(dx) > 0.05 || abs(dy) > 0.05 else { return }
            if !didBegin {
                onBeginUndoableChange?()
                materializeImageData(id: id, page: page)
                dragState = .moveImage(id: id, startBounds: startBounds, startPage: startPage, didBegin: true)
                NSCursor.closedHand.set()
            }
            var newBounds = startBounds.offsetBy(dx: dx, dy: dy)
            newBounds.origin.x = min(max(newBounds.origin.x, pageBox.minX),
                                     max(pageBox.minX, pageBox.maxX - newBounds.width))
            newBounds.origin.y = min(max(newBounds.origin.y, pageBox.minY),
                                     max(pageBox.minY, pageBox.maxY - newBounds.height))
            updateImage(id: id) { $0.bounds = newBounds }
            publishSession()

        case .resizeImage(let id, let corner, let fixed, let startBounds, let startPage, let didBegin):
            guard didBegin || abs(pagePoint.x - startPage.x) > 0.05 || abs(pagePoint.y - startPage.y) > 0.05 else { return }
            if !didBegin {
                onBeginUndoableChange?()
                materializeImageData(id: id, page: page)
                dragState = .resizeImage(
                    id: id, corner: corner, fixed: fixed,
                    startBounds: startBounds, startPage: startPage, didBegin: true
                )
                NSCursor.crosshair.set()
            }
            let candidateWidth = abs(pagePoint.x - fixed.x)
            let candidateHeight = abs(pagePoint.y - fixed.y)
            let startWidth = max(1, startBounds.width)
            let startHeight = max(1, startBounds.height)
            let aspect = startWidth / startHeight
            var factor = max(candidateWidth / startWidth, candidateHeight / startHeight)
            factor = max(factor, 12 / min(startWidth, startHeight))
            var newWidth = startWidth * factor
            var newHeight = newWidth / aspect
            let maxWidth = max(pageBox.width * 2, startWidth)
            let maxHeight = max(pageBox.height * 2, startHeight)
            if newWidth > maxWidth {
                newWidth = maxWidth
                newHeight = newWidth / aspect
            }
            if newHeight > maxHeight {
                newHeight = maxHeight
                newWidth = newHeight * aspect
            }
            var newRect = CGRect.zero
            newRect.size = CGSize(width: newWidth, height: newHeight)
            if corner.x >= fixed.x {
                newRect.origin.x = fixed.x
            } else {
                newRect.origin.x = fixed.x - newWidth
            }
            if corner.y >= fixed.y {
                newRect.origin.y = fixed.y
            } else {
                newRect.origin.y = fixed.y - newHeight
            }
            updateImage(id: id) { $0.bounds = newRect }
            publishSession()
        }
    }

    override func mouseUp(with event: NSEvent) {
        let drag = dragState
        dragState = nil
        switch drag {
        case .moveImage(_, _, _, let didBegin):
            if didBegin { onInteractionEnd?() }
        case .resizeImage(_, _, _, _, _, let didBegin):
            if didBegin { onInteractionEnd?() }
        default:
            break
        }
        updateHover(at: convert(event.locationInWindow, from: nil))
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        if hoveredID != nil {
            hoveredID = nil
            needsDisplay = true
        }
        NSCursor.arrow.set()
    }

    private func updateHover(at viewPoint: CGPoint) {
        let geometry = layoutGeometry()
        guard let page = currentPage, geometry.rect.width > 1 else {
            if hoveredID != nil { hoveredID = nil; needsDisplay = true }
            return
        }
        let state = session.pageState(pageIndex)
        var nextHover: UUID?
        if insertTextMode {
            if geometry.rect.contains(viewPoint) {
                NSCursor.crosshair.set()
            } else {
                NSCursor.arrow.set()
            }
        } else if geometry.rect.contains(viewPoint) {
            if isOverSelectedHandle(at: viewPoint, geometry: geometry, state: state) {
                NSCursor.crosshair.set()
            } else {
                let pagePoint = viewPoint.applying(geometry.transform.inverted())
                let pageBox = page.bounds(for: .mediaBox)
                let tolerance = 3 / viewScale(of: geometry.transform)
                if let hit = hitElement(atPage: pagePoint, state: state, pageBox: pageBox, tolerance: tolerance) {
                    nextHover = hit.id
                    if hit.isImage {
                        if dragState != nil {
                            NSCursor.closedHand.set()
                        } else {
                            NSCursor.openHand.set()
                        }
                    } else {
                        NSCursor.pointingHand.set()
                    }
                } else {
                    NSCursor.arrow.set()
                }
            }
        } else {
            NSCursor.arrow.set()
        }
        if nextHover != hoveredID {
            hoveredID = nextHover
            needsDisplay = true
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            if insertTextMode || selectedID != nil {
                onCancelModes?()
                return
            }
        }
        if event.keyCode == 51 || event.keyCode == 117 {
            if selectedID != nil {
                onDeleteSelected?()
                return
            }
        }
        super.keyDown(with: event)
    }

    override func magnify(with event: NSEvent) {
        let anchor = convert(event.locationInWindow, from: nil)
        setZoom(zoom * (1 + event.magnification), anchor: anchor, notify: true)
    }

    override func scrollWheel(with event: NSEvent) {
        if event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option) {
            let delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1)
            if abs(delta) > 0.001 {
                let anchor = convert(event.locationInWindow, from: nil)
                setZoom(zoom * (1 + delta * 0.01), anchor: anchor, notify: true)
            }
            return
        }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        guard abs(dx) > 0.01 || abs(dy) > 0.01 else { return }
        offset.x -= dx
        offset.y -= dy
        constrainOffset()
        needsDisplay = true
    }
}

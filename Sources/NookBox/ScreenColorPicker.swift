import AppKit
import Carbon

enum ScreenColorLoupeGeometry {
    static let gridCells = 9
    static let cellSize: CGFloat = 9
    static let lensSide: CGFloat = CGFloat(gridCells) * cellSize
    static let cardSize = CGSize(width: lensSide + 16, height: lensSide + 46)
    static let overlayStyleMask: NSWindow.StyleMask = [.borderless, .nonactivatingPanel]

    /// Positions the compact loupe beside the cursor while keeping the whole
    /// card inside `bounds`. Prefers bottom-right, flipping left/up near edges.
    static func loupeRect(
        for cursor: CGPoint,
        in bounds: CGRect,
        size: CGSize = cardSize,
        offset: CGFloat = 16,
        margin: CGFloat = 8
    ) -> CGRect {
        let minX = bounds.minX + margin
        let maxX = max(minX, bounds.maxX - margin - size.width)
        let minY = bounds.minY + margin
        let maxY = max(minY, bounds.maxY - margin - size.height)

        let rightX = cursor.x + offset
        let leftX = cursor.x - offset - size.width
        let x = rightX + size.width <= bounds.maxX - margin ? rightX : leftX

        let belowY = cursor.y - offset - size.height
        let aboveY = cursor.y + offset
        let y = belowY >= bounds.minY + margin ? belowY : aboveY

        return CGRect(
            x: min(max(x, minX), maxX),
            y: min(max(y, minY), maxY),
            width: size.width,
            height: size.height
        )
    }

    /// Returns the minimal view-space dirty rect covering the loupe card and
    /// its drop shadow so moving the cursor never redraws the full display.
    static func loupeDirtyRect(
        for cursor: CGPoint,
        in bounds: CGRect,
        padding: CGFloat = 24
    ) -> CGRect {
        loupeRect(for: cursor, in: bounds)
            .insetBy(dx: -padding, dy: -padding)
            .intersection(bounds)
    }

    /// Converts a bottom-left AppKit point inside a fullscreen overlay view
    /// into top-left pixel coordinates inside the screen's bitmap snapshot.
    static func pixelCoordinate(
        for viewPoint: CGPoint,
        viewSize: CGSize,
        bitmapWidth: Int,
        bitmapHeight: Int
    ) -> (x: Int, y: Int) {
        guard viewSize.width > 0, viewSize.height > 0, bitmapWidth > 0, bitmapHeight > 0 else {
            return (0, 0)
        }
        let nx = min(max(viewPoint.x / viewSize.width, 0), 1)
        let ny = min(max(1.0 - (viewPoint.y / viewSize.height), 0), 1)
        let px = min(max(Int(floor(nx * CGFloat(bitmapWidth))), 0), bitmapWidth - 1)
        let py = min(max(Int(floor(ny * CGFloat(bitmapHeight))), 0), bitmapHeight - 1)
        return (px, py)
    }
}

@MainActor
final class ScreenColorPickerController: NSObject {
    private var windows: [ScreenColorPickerWindow] = []
    private var escapeHotKey: EventHotKeyRef?
    private var preparationTask: Task<Void, Never>?
    private var fallbackSampler: NSColorSampler?
    private var cursorPushed = false
    private var onPick: ((LauncherColorPreview) -> Void)?
    private var onCancel: (() -> Void)?

    var isActive: Bool {
        !windows.isEmpty || preparationTask != nil || fallbackSampler != nil
    }

    func start(
        excludingWindowIDs: Set<CGWindowID> = [],
        onPick: @escaping (LauncherColorPreview) -> Void,
        onCancel: @escaping () -> Void = {}
    ) {
        cancel(notify: false)
        self.onPick = onPick
        self.onCancel = onCancel

        let screens = NSScreen.screens
        guard !screens.isEmpty else {
            cancel(notify: true)
            return
        }

        let keyID = EventHotKeyID(signature: OSType(0x53484747), id: 7)
        RegisterEventHotKey(53, 0, keyID, GetApplicationEventTarget(), 0, &escapeHotKey)

        preparationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let watchdog = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .milliseconds(2500)) } catch { return }
                guard let self, self.preparationTask != nil else { return }
                self.preparationTask?.cancel()
                self.preparationTask = nil
                self.startFallbackSampler()
            }
            defer { watchdog.cancel() }
            do {
                let snapshots = try await ScreenCaptureService.captureDisplays(
                    screens,
                    excludingWindowIDs: excludingWindowIDs
                )
                guard !Task.isCancelled else { return }
                self.preparationTask = nil
                if snapshots.isEmpty {
                    self.startFallbackSampler()
                } else {
                    self.presentOverlays(screens: screens, snapshots: snapshots)
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.preparationTask = nil
                self.startFallbackSampler()
            }
        }
    }

    func cancel(notify: Bool = true) {
        preparationTask?.cancel()
        preparationTask = nil
        fallbackSampler = nil
        if let escapeHotKey {
            UnregisterEventHotKey(escapeHotKey)
            self.escapeHotKey = nil
        }
        if cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
        NSCursor.arrow.set()
        let oldWindows = windows
        windows.removeAll()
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
        let cancelHandler = onCancel
        onPick = nil
        onCancel = nil
        if notify { cancelHandler?() }
    }

    fileprivate func completePick(_ preview: LauncherColorPreview) {
        let pickHandler = onPick
        cancel(notify: false)
        pickHandler?(preview)
    }

    fileprivate func pointerMoved(on activeView: ScreenColorPickerView) {
        for window in windows {
            guard let view = window.contentView as? ScreenColorPickerView, view !== activeView else { continue }
            view.clearCursor()
        }
    }

    /// Builds a transparent, non-activating, animation-free overlay panel so
    /// picking colors never steals focus from external apps, never triggers
    /// macOS panel pop-in/zoom animations, and never covers or redraws other
    /// windows on screen.
    static func makeOverlayPanel(for frame: CGRect) -> NSPanel {
        let panel = ScreenColorPickerWindow(
            contentRect: frame,
            styleMask: ScreenColorLoupeGeometry.overlayStyleMask,
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovable = false
        panel.animationBehavior = .none
        panel.backgroundColor = .clear
        panel.ignoresMouseEvents = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.setFrame(frame, display: false)
        return panel
    }

    private func presentOverlays(screens: [NSScreen], snapshots: [CGRect: NSImage]) {
        if escapeHotKey == nil {
            let keyID = EventHotKeyID(signature: OSType(0x53484747), id: 7)
            RegisterEventHotKey(53, 0, keyID, GetApplicationEventTarget(), 0, &escapeHotKey)
        }

        let initialMouse = NSEvent.mouseLocation
        var keyCandidate: ScreenColorPickerWindow?

        for screen in screens {
            guard let snapshot = snapshots[screen.frame],
                  let bitmap = Self.bitmap(from: snapshot),
                  let panel = Self.makeOverlayPanel(for: screen.frame) as? ScreenColorPickerWindow else {
                continue
            }

            let view = ScreenColorPickerView(
                frame: CGRect(origin: .zero, size: screen.frame.size),
                bitmap: bitmap,
                controller: self
            )
            if screen.frame.contains(initialMouse) {
                let local = CGPoint(x: initialMouse.x - screen.frame.minX,
                                    y: initialMouse.y - screen.frame.minY)
                view.updateCursor(to: local)
                keyCandidate = panel
            }
            panel.contentView = view
            panel.displayIfNeeded()
            panel.orderFrontRegardless()
            windows.append(panel)
        }

        guard !windows.isEmpty else {
            startFallbackSampler()
            return
        }
        NSCursor.crosshair.push()
        cursorPushed = true
        NSCursor.crosshair.set()
        // Keep external apps peacefully focused (no NSApp.activate ping-pong).
        // Only take key window when NookBox itself is already the active app.
        if NSApp.isActive, let target = keyCandidate ?? windows.first {
            target.makeKey()
            target.makeFirstResponder(target.contentView)
        }
    }

    private func startFallbackSampler() {
        if let escapeHotKey {
            UnregisterEventHotKey(escapeHotKey)
            self.escapeHotKey = nil
        }
        let sampler = NSColorSampler()
        let samplerID = ObjectIdentifier(sampler)
        fallbackSampler = sampler
        sampler.show { [weak self] selectedColor in
            Task { @MainActor in
                guard let self,
                      let active = self.fallbackSampler,
                      ObjectIdentifier(active) == samplerID else { return }
                self.fallbackSampler = nil
                if let selectedColor,
                   let preview = ScreenColorPickerFormatter.preview(from: selectedColor) {
                    self.completePick(preview)
                } else {
                    self.cancel(notify: true)
                }
            }
        }
    }

    private static func bitmap(from image: NSImage) -> NSBitmapImageRep? {
        if let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return NSBitmapImageRep(cgImage: cg)
        }
        if let tiff = image.tiffRepresentation {
            return NSBitmapImageRep(data: tiff)
        }
        return nil
    }
}

private final class ScreenColorPickerWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        (contentView as? ScreenColorPickerView)?.controller?.cancel(notify: true)
    }
}

private final class ScreenColorPickerView: NSView {
    weak var controller: ScreenColorPickerController?
    private let bitmap: NSBitmapImageRep
    private let cgImage: CGImage?
    private var cursorPoint: CGPoint?
    private var lastLoupeDirtyRect: CGRect?
    private var sampledPreview = LauncherColorPreview(red: 0, green: 0, blue: 0, alpha: 1)

    override var isOpaque: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    init(frame: CGRect, bitmap: NSBitmapImageRep, controller: ScreenColorPickerController) {
        self.bitmap = bitmap
        self.cgImage = bitmap.cgImage
        self.controller = controller
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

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

    override func cursorUpdate(with event: NSEvent) {
        guard controller != nil, window?.isVisible == true else {
            NSCursor.arrow.set()
            return
        }
        NSCursor.crosshair.set()
    }

    override func mouseEntered(with event: NSEvent) {
        guard controller != nil, window?.isVisible == true else { return }
        NSCursor.crosshair.set()
        let point = convert(event.locationInWindow, from: nil)
        updateCursor(to: point)
        controller?.pointerMoved(on: self)
        if NSApp.isActive {
            window?.makeKey()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        guard controller != nil, window?.isVisible == true else { return }
        NSCursor.crosshair.set()
        let point = convert(event.locationInWindow, from: nil)
        updateCursor(to: point)
        controller?.pointerMoved(on: self)
    }

    override func mouseExited(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateCursor(to: point)
        controller?.completePick(sampledPreview)
    }

    override func rightMouseDown(with event: NSEvent) {
        controller?.cancel(notify: true)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: // Esc
            controller?.cancel(notify: true)
        case 36, 76, 8: // Return, Enter, C
            if cursorPoint != nil {
                controller?.completePick(sampledPreview)
            }
        default:
            break
        }
    }

    func clearCursor() {
        guard cursorPoint != nil else { return }
        cursorPoint = nil
        if let old = lastLoupeDirtyRect {
            lastLoupeDirtyRect = nil
            setNeedsDisplay(old)
        } else {
            needsDisplay = true
        }
    }

    func updateCursor(to point: CGPoint) {
        cursorPoint = point
        let (px, py) = ScreenColorLoupeGeometry.pixelCoordinate(
            for: point,
            viewSize: bounds.size,
            bitmapWidth: bitmap.pixelsWide,
            bitmapHeight: bitmap.pixelsHigh
        )
        if let color = bitmap.colorAt(x: px, y: py),
           let preview = ScreenColorPickerFormatter.preview(from: color) {
            sampledPreview = preview
        }
        let newDirty = ScreenColorLoupeGeometry.loupeDirtyRect(for: point, in: bounds)
        let invalidRect = lastLoupeDirtyRect.map { $0.union(newDirty) } ?? newDirty
        lastLoupeDirtyRect = newDirty
        setNeedsDisplay(invalidRect)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill(using: .copy)
        guard let cursorPoint, let context = NSGraphicsContext.current?.cgContext else { return }

        let card = ScreenColorLoupeGeometry.loupeRect(for: cursorPoint, in: bounds)
        let lensSide = ScreenColorLoupeGeometry.lensSide
        let lensRect = CGRect(x: card.minX + 8, y: card.maxY - 8 - lensSide, width: lensSide, height: lensSide)

        context.saveGState()
        // Card shadow + frosted dark pill background
        let cardPath = CGPath(roundedRect: card, cornerWidth: 11, cornerHeight: 11, transform: nil)
        context.setShadow(offset: CGSize(width: 0, height: -4), blur: 14,
                          color: NSColor.black.withAlphaComponent(0.32).cgColor)
        context.setFillColor(NSColor(srgbRed: 0.082, green: 0.094, blue: 0.118, alpha: 0.94).cgColor)
        context.addPath(cardPath)
        context.fillPath()
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.16).cgColor)
        context.setLineWidth(1)
        context.addPath(cardPath)
        context.strokePath()

        // Compact 9x9 crisp pixel grid
        let lensPath = CGPath(roundedRect: lensRect, cornerWidth: 7, cornerHeight: 7, transform: nil)
        context.saveGState()
        context.addPath(lensPath)
        context.clip()
        context.interpolationQuality = .none
        let (px, py) = ScreenColorLoupeGeometry.pixelCoordinate(
            for: cursorPoint,
            viewSize: bounds.size,
            bitmapWidth: bitmap.pixelsWide,
            bitmapHeight: bitmap.pixelsHigh
        )
        let cells = ScreenColorLoupeGeometry.gridCells
        let half = cells / 2
        let cell = ScreenColorLoupeGeometry.cellSize
        if let cgImage {
            // Draw cropped pixel grid directly with nearest-neighbor scaling.
            let srcX = px - half
            let srcY = py - half
            let cropOriginX = max(0, srcX)
            let cropOriginY = max(0, srcY)
            let cropMaxX = min(bitmap.pixelsWide, srcX + cells)
            let cropMaxY = min(bitmap.pixelsHigh, srcY + cells)
            context.setFillColor(NSColor.black.cgColor)
            context.fill(lensRect)
            if cropMaxX > cropOriginX, cropMaxY > cropOriginY,
               let cropped = cgImage.cropping(to: CGRect(
                   x: cropOriginX,
                   y: cropOriginY,
                   width: cropMaxX - cropOriginX,
                   height: cropMaxY - cropOriginY
               )) {
                let dx = CGFloat(cropOriginX - srcX) * cell
                let dyTop = CGFloat(cropOriginY - srcY) * cell
                let drawWidth = CGFloat(cropMaxX - cropOriginX) * cell
                let drawHeight = CGFloat(cropMaxY - cropOriginY) * cell
                let destRect = CGRect(
                    x: lensRect.minX + dx,
                    y: lensRect.maxY - dyTop - drawHeight,
                    width: drawWidth,
                    height: drawHeight
                )
                context.draw(cropped, in: destRect)
            }
        }

        // Subtle pixel gridlines
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.10).cgColor)
        context.setLineWidth(0.5)
        for step in 1..<cells {
            let offset = CGFloat(step) * cell
            context.move(to: CGPoint(x: lensRect.minX + offset, y: lensRect.minY))
            context.addLine(to: CGPoint(x: lensRect.minX + offset, y: lensRect.maxY))
            context.move(to: CGPoint(x: lensRect.minX, y: lensRect.minY + offset))
            context.addLine(to: CGPoint(x: lensRect.maxX, y: lensRect.minY + offset))
        }
        context.strokePath()

        // Center target pixel box
        let targetRect = CGRect(
            x: lensRect.minX + CGFloat(half) * cell,
            y: lensRect.minY + CGFloat(half) * cell,
            width: cell,
            height: cell
        )
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineWidth(1.6)
        context.stroke(targetRect.insetBy(dx: -0.5, dy: -0.5))
        context.setStrokeColor(NSColor.black.withAlphaComponent(0.85).cgColor)
        context.setLineWidth(0.8)
        context.stroke(targetRect.insetBy(dx: 0.7, dy: 0.7))
        context.restoreGState()

        context.setStrokeColor(NSColor.white.withAlphaComponent(0.18).cgColor)
        context.setLineWidth(0.8)
        context.addPath(lensPath)
        context.strokePath()

        // Compact color swatch + HEX + RGB readout
        let footerY = card.minY + 8
        let swatchRect = CGRect(x: card.minX + 9, y: footerY + 11, width: 13, height: 13)
        let swatchPath = CGPath(roundedRect: swatchRect, cornerWidth: 3.5, cornerHeight: 3.5, transform: nil)
        context.setFillColor(NSColor(
            srgbRed: sampledPreview.redFraction,
            green: sampledPreview.greenFraction,
            blue: sampledPreview.blueFraction,
            alpha: 1
        ).cgColor)
        context.addPath(swatchPath)
        context.fillPath()
        context.setStrokeColor(NSColor.white.withAlphaComponent(0.32).cgColor)
        context.setLineWidth(0.8)
        context.addPath(swatchPath)
        context.strokePath()

        let hexAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        (sampledPreview.hexString as NSString).draw(
            at: CGPoint(x: swatchRect.maxX + 6, y: footerY + 10.5),
            withAttributes: hexAttrs
        )

        let rgbText = "\(sampledPreview.red), \(sampledPreview.green), \(sampledPreview.blue)" as NSString
        let rgbAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .regular),
            .foregroundColor: NSColor.white.withAlphaComponent(0.66)
        ]
        rgbText.draw(at: CGPoint(x: card.minX + 9, y: footerY - 2), withAttributes: rgbAttrs)
        context.restoreGState()
    }
}

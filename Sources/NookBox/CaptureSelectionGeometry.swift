import AppKit
import ApplicationServices

struct SelectionWindowCandidate: Equatable {
    let rect: CGRect
    let pid: pid_t
    let ownerName: String
    let windowNumber: CGWindowID
}

enum SelectionRegionMemory {
    private static let xKey = "selection.lastRegion.x"
    private static let yKey = "selection.lastRegion.y"
    private static let wKey = "selection.lastRegion.w"
    private static let hKey = "selection.lastRegion.h"
    private static let hasValueKey = "selection.lastRegion.hasValue"

    static func save(_ globalRect: CGRect, in defaults: UserDefaults = .standard) {
        guard !globalRect.isNull, globalRect.width >= 8, globalRect.height >= 8 else { return }
        defaults.set(Double(globalRect.minX), forKey: xKey)
        defaults.set(Double(globalRect.minY), forKey: yKey)
        defaults.set(Double(globalRect.width), forKey: wKey)
        defaults.set(Double(globalRect.height), forKey: hKey)
        defaults.set(true, forKey: hasValueKey)
    }

    static func load(in defaults: UserDefaults = .standard) -> CGRect? {
        guard defaults.bool(forKey: hasValueKey) else { return nil }
        let rect = CGRect(
            x: defaults.double(forKey: xKey),
            y: defaults.double(forKey: yKey),
            width: defaults.double(forKey: wKey),
            height: defaults.double(forKey: hKey)
        )
        guard rect.width >= 8, rect.height >= 8 else { return nil }
        return rect
    }

    static func localRect(on screenFrame: CGRect, savedRect: CGRect?) -> CGRect? {
        guard let savedRect else { return nil }
        let clipped = savedRect.intersection(screenFrame)
        guard !clipped.isNull, clipped.width >= 8, clipped.height >= 8 else { return nil }
        return clipped.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }
}

/// Resolves hovered UI sub-elements via Accessibility (when trusted) so users
/// can snap to buttons, sidebars, cards, or panes inside a window — matching
/// Kitty Tools' element-detection mode.
enum SelectionElementResolver {
    static var isAvailable: Bool { AXIsProcessTrusted() }

    /// Returns distinct element frames (smallest to largest) containing the
    /// AppKit global `point`, clipped to `windowRect` and `screenFrame`.
    static func elementRects(
        atAppKitPoint point: CGPoint,
        primaryTop: CGFloat,
        in candidate: SelectionWindowCandidate,
        screenFrame: CGRect
    ) -> [CGRect] {
        guard isAvailable, primaryTop > 0 else { return [] }
        let cgX = Float(point.x)
        let cgY = Float(primaryTop - point.y)
        let appElement = AXUIElementCreateApplication(candidate.pid)
        AXUIElementSetMessagingTimeout(appElement, 0.04)

        var hitElement: AXUIElement?
        let status = AXUIElementCopyElementAtPosition(appElement, cgX, cgY, &hitElement)
        guard status == .success, let startElement = hitElement else { return [] }

        var results: [CGRect] = []
        var current: AXUIElement? = startElement
        let clippedWindow = candidate.rect.intersection(screenFrame)
        guard !clippedWindow.isNull else { return [] }

        for _ in 0..<10 {
            guard let element = current else { break }
            if let frame = axFrame(of: element, primaryTop: primaryTop) {
                let clipped = frame.intersection(clippedWindow)
                if !clipped.isNull,
                   clipped.width >= 40,
                   clipped.height >= 24,
                   clipped.contains(point) {
                    let almostWholeWindow =
                        abs(clipped.width - clippedWindow.width) < 6 &&
                        abs(clipped.height - clippedWindow.height) < 6
                    if !almostWholeWindow {
                        let local = clipped.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
                        if !results.contains(where: { approxEqual($0, local) }) {
                            results.append(local)
                        }
                    }
                }
            }
            var parentRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parentRef) == .success,
                  let parentRef,
                  CFGetTypeID(parentRef) == AXUIElementGetTypeID() else { break }
            let parent = parentRef as! AXUIElement
            var roleRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(parent, kAXRoleAttribute as CFString, &roleRef) == .success,
               let role = roleRef as? String,
               role == kAXApplicationRole {
                break
            }
            current = parent
        }
        return results
    }

    private static func axFrame(of element: AXUIElement, primaryTop: CGFloat) -> CGRect? {
        var posRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posRef, let sizeRef,
              CFGetTypeID(posRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var pos = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(posRef as! AXValue, .cgPoint, &pos),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size),
              size.width > 0, size.height > 0 else { return nil }
        return CGRect(x: pos.x, y: primaryTop - (pos.y + size.height), width: size.width, height: size.height)
    }

    private static func approxEqual(_ a: CGRect, _ b: CGRect) -> Bool {
        abs(a.minX - b.minX) < 3 &&
        abs(a.minY - b.minY) < 3 &&
        abs(a.width - b.width) < 3 &&
        abs(a.height - b.height) < 3
    }
}

enum SelectionHandle: CaseIterable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var isCorner: Bool {
        [.topLeft, .topRight, .bottomRight, .bottomLeft].contains(self)
    }

    var resizeCursor: NSCursor {
        let position: NSCursor.FrameResizePosition
        switch self {
        case .topLeft: position = .topLeft
        case .top: position = .top
        case .topRight: position = .topRight
        case .right: position = .right
        case .bottomRight: position = .bottomRight
        case .bottom: position = .bottom
        case .bottomLeft: position = .bottomLeft
        case .left: position = .left
        }
        return NSCursor.frameResize(position: position, directions: .all)
    }

    func point(in rect: CGRect) -> CGPoint {
        switch self {
        case .topLeft: return CGPoint(x: rect.minX, y: rect.maxY)
        case .top: return CGPoint(x: rect.midX, y: rect.maxY)
        case .topRight: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .right: return CGPoint(x: rect.maxX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.maxX, y: rect.minY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.minY)
        case .bottomLeft: return CGPoint(x: rect.minX, y: rect.minY)
        case .left: return CGPoint(x: rect.minX, y: rect.midY)
        }
    }
}

enum ToolbarHorizontalAlignment {
    case center
    case leading
    case trailing
}

enum ToolbarAttachment: CaseIterable {
    case below
    case above
    case right
    case left
}

enum CaptureSelectionGeometry {
    static func windowRect(_ cgBounds: CGRect, primaryTop: CGFloat, screenFrame: CGRect) -> CGRect? {
        let appKit = CGRect(x: cgBounds.minX, y: primaryTop - cgBounds.maxY, width: cgBounds.width, height: cgBounds.height)
        let clipped = appKit.intersection(screenFrame)
        guard !clipped.isNull, clipped.width >= 8, clipped.height >= 8 else { return nil }
        return clipped.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    static func clamped(_ rect: CGRect, to bounds: CGRect) -> CGRect {
        let size = CGSize(width: min(bounds.width, max(8, rect.width)), height: min(bounds.height, max(8, rect.height)))
        return CGRect(x: min(bounds.maxX - size.width, max(bounds.minX, rect.minX)),
                      y: min(bounds.maxY - size.height, max(bounds.minY, rect.minY)), width: size.width, height: size.height)
    }

    /// The whole edge is interactive, like macOS screenshot and Kitty Tools,
    /// rather than requiring the pointer to land on a tiny corner dot.
    /// - `tolerance`: inner reach inside the border (clamped proportionally on
    ///   small selections so the interior stays grabbable for moving).
    /// - `outerTolerance`: outer reach outside the border (defaults to
    ///   `tolerance` when omitted; larger values make grabbing edges effortless).
    /// - `cornerSpan`: distance from each corner along the edges that snaps to
    ///   a diagonal corner resize (defaults to `tolerance`).
    static func handle(at point: CGPoint, in rect: CGRect,
                       tolerance: CGFloat = 8,
                       outerTolerance: CGFloat? = nil,
                       cornerSpan: CGFloat? = nil) -> SelectionHandle? {
        guard !rect.isEmpty else { return nil }
        let outer = max(tolerance, outerTolerance ?? tolerance)
        guard point.x >= rect.minX - outer, point.x <= rect.maxX + outer,
              point.y >= rect.minY - outer, point.y <= rect.maxY + outer else {
            return nil
        }

        let innerX = min(tolerance, rect.width * 0.28)
        let innerY = min(tolerance, rect.height * 0.28)
        if point.x > rect.minX + innerX && point.x < rect.maxX - innerX &&
           point.y > rect.minY + innerY && point.y < rect.maxY - innerY {
            return nil
        }

        let cornerReach = max(tolerance, cornerSpan ?? tolerance)
        let cornerX = min(cornerReach, rect.width * 0.30)
        let cornerY = min(cornerReach, rect.height * 0.30)

        func axis(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat, _ span: CGFloat) -> Int {
            let nearLow = value <= low + span
            let nearHigh = value >= high - span
            if nearLow && nearHigh {
                return abs(value - low) <= abs(high - value) ? -1 : 1
            }
            return nearLow ? -1 : (nearHigh ? 1 : 0)
        }

        let x = axis(point.x, rect.minX, rect.maxX, cornerX)
        let y = axis(point.y, rect.minY, rect.maxY, cornerY)
        guard x != 0 || y != 0 else { return nil }
        switch (x, y) {
        case (-1, -1): return .bottomLeft
        case (1, -1): return .bottomRight
        case (1, 1): return .topRight
        case (-1, 1): return .topLeft
        case (0, -1): return .bottom
        case (0, 1): return .top
        case (-1, 0): return .left
        case (1, 0): return .right
        default: return nil
        }
    }

    /// Returns the clickable bar rect of a floating annotation toolbar,
    /// excluding the transparent `hoverSpace` above it reserved for tooltips
    /// so it never swallows selection bottom-edge / corner resize drags.
    static func toolbarInteractiveFrame(toolbarFrame: CGRect, hoverSpace: CGFloat) -> CGRect {
        guard !toolbarFrame.isEmpty else { return .zero }
        return CGRect(
            x: toolbarFrame.minX,
            y: toolbarFrame.minY,
            width: toolbarFrame.width,
            height: max(20, toolbarFrame.height - hoverSpace)
        )
    }

    /// Clamps a visual handle center inside `bounds` so handles on selections
    /// flush with display edges remain fully visible and inviting to grab.
    static func visibleHandlePoint(for handle: SelectionHandle, in selection: CGRect,
                                   bounds: CGRect, inset: CGFloat = 5) -> CGPoint {
        let raw = handle.point(in: selection)
        guard bounds.width > inset * 2, bounds.height > inset * 2 else { return raw }
        return CGPoint(
            x: min(max(bounds.minX + inset, raw.x), bounds.maxX - inset),
            y: min(max(bounds.minY + inset, raw.y), bounds.maxY - inset)
        )
    }

    static func resized(_ rect: CGRect, handle: SelectionHandle, delta: CGSize, bounds: CGRect,
                        aspectRatio: CGFloat? = nil, fromCenter: Bool = false) -> CGRect {
        if fromCenter {
            let center = CGPoint(x: rect.midX, y: rect.midY)
            var halfW = rect.width / 2
            var halfH = rect.height / 2
            if [.topLeft, .left, .bottomLeft].contains(handle) {
                halfW = max(4, rect.width / 2 - delta.width)
            } else if [.topRight, .right, .bottomRight].contains(handle) {
                halfW = max(4, rect.width / 2 + delta.width)
            }
            if [.bottomLeft, .bottom, .bottomRight].contains(handle) {
                halfH = max(4, rect.height / 2 - delta.height)
            } else if [.topLeft, .top, .topRight].contains(handle) {
                halfH = max(4, rect.height / 2 + delta.height)
            }
            if let aspectRatio, aspectRatio > 0 {
                if handle == .top || handle == .bottom {
                    halfW = max(4, halfH * aspectRatio)
                } else if handle == .left || handle == .right {
                    halfH = max(4, halfW / aspectRatio)
                } else if halfW / max(halfH, 0.001) >= aspectRatio {
                    halfH = max(4, halfW / aspectRatio)
                } else {
                    halfW = max(4, halfH * aspectRatio)
                }
            }
            let maxHalfW = max(4, min(center.x - bounds.minX, bounds.maxX - center.x))
            let maxHalfH = max(4, min(center.y - bounds.minY, bounds.maxY - center.y))
            if let aspectRatio, aspectRatio > 0 {
                let scale = min(1, maxHalfW / max(1, halfW), maxHalfH / max(1, halfH))
                halfW = max(4, halfW * scale)
                halfH = max(4, halfH * scale)
                if halfW / halfH > aspectRatio {
                    halfW = halfH * aspectRatio
                } else {
                    halfH = halfW / aspectRatio
                }
            } else {
                halfW = min(halfW, maxHalfW)
                halfH = min(halfH, maxHalfH)
            }
            return CGRect(
                x: center.x - halfW,
                y: center.y - halfH,
                width: halfW * 2,
                height: halfH * 2
            ).intersection(bounds)
        }
        if let aspectRatio, aspectRatio > 0 {
            if [.top, .bottom, .left, .right].contains(handle) {
                return edgeRatioRect(rect, handle: handle, delta: delta,
                                     aspectRatio: aspectRatio, bounds: bounds)
            }
            let anchor = opposite(of: handle, in: rect)
            let target = CGPoint(x: handle.point(in: rect).x + delta.width,
                                 y: handle.point(in: rect).y + delta.height)
            return ratioRect(anchor: anchor, target: target, aspectRatio: aspectRatio, bounds: bounds)
        }
        var left = rect.minX, right = rect.maxX, bottom = rect.minY, top = rect.maxY
        if [.topLeft, .left, .bottomLeft].contains(handle) { left = max(bounds.minX, min(right - 8, left + delta.width)) }
        if [.topRight, .right, .bottomRight].contains(handle) { right = min(bounds.maxX, max(left + 8, right + delta.width)) }
        if [.bottomLeft, .bottom, .bottomRight].contains(handle) { bottom = max(bounds.minY, min(top - 8, bottom + delta.height)) }
        if [.topLeft, .top, .topRight].contains(handle) { top = min(bounds.maxY, max(bottom + 8, top + delta.height)) }
        return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
    }

    static func selectionRect(from start: CGPoint, to end: CGPoint, bounds: CGRect,
                              aspectRatio: CGFloat? = nil) -> CGRect {
        if let aspectRatio, aspectRatio > 0 {
            return ratioRect(anchor: start, target: end, aspectRatio: aspectRatio, bounds: bounds)
        }
        return CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                      width: abs(end.x - start.x), height: abs(end.y - start.y)).intersection(bounds)
    }

    /// Computes a drag-selection rectangle supporting `Shift` (1:1 square lock)
    /// and `Option` (symmetric expansion around `start`), clamped inside `bounds`.
    static func dragSelectionRect(from start: CGPoint, to end: CGPoint, bounds: CGRect,
                                  lockSquare: Bool = false, fromCenter: Bool = false) -> CGRect {
        guard fromCenter else {
            return selectionRect(from: start, to: end, bounds: bounds,
                                 aspectRatio: lockSquare ? 1 : nil)
        }
        var halfW = abs(end.x - start.x)
        var halfH = abs(end.y - start.y)
        if lockSquare {
            let side = max(halfW, halfH)
            halfW = side
            halfH = side
        }
        let maxHalfW = max(0, min(start.x - bounds.minX, bounds.maxX - start.x))
        let maxHalfH = max(0, min(start.y - bounds.minY, bounds.maxY - start.y))
        halfW = min(halfW, maxHalfW)
        halfH = min(halfH, maxHalfH)
        if lockSquare {
            let clamped = min(halfW, halfH)
            halfW = clamped
            halfH = clamped
        }
        return CGRect(x: start.x - halfW, y: start.y - halfH,
                      width: halfW * 2, height: halfH * 2).intersection(bounds)
    }

    /// Translates an in-progress drag (`start` + `current`) while holding Space
    /// without pushing the resulting selection outside `bounds`.
    static func translatedDrag(start: CGPoint, current: CGPoint, by delta: CGSize,
                               bounds: CGRect, fromCenter: Bool = false,
                               lockSquare: Bool = false) -> (start: CGPoint, current: CGPoint) {
        let rect = dragSelectionRect(from: start, to: current, bounds: bounds,
                                     lockSquare: lockSquare, fromCenter: fromCenter)
        let clampedDX = min(max(delta.width, bounds.minX - rect.minX), bounds.maxX - rect.maxX)
        let clampedDY = min(max(delta.height, bounds.minY - rect.minY), bounds.maxY - rect.maxY)
        return (
            CGPoint(x: start.x + clampedDX, y: start.y + clampedDY),
            CGPoint(x: current.x + clampedDX, y: current.y + clampedDY)
        )
    }

    /// Places the `W × H px` size pill cleanly above or below `selection`,
    /// falling back inside the top-left corner when the selection fills the screen.
    static func sizeBadgeRect(for selection: CGRect, badgeSize: CGSize, bounds: CGRect,
                              margin: CGFloat = 6, preferAbove: Bool = true) -> CGRect {
        let safe = bounds.insetBy(dx: margin, dy: margin)
        let x = min(max(safe.minX, selection.minX), max(safe.minX, safe.maxX - badgeSize.width))
        let aboveY = selection.maxY + 6
        let belowY = selection.minY - badgeSize.height - 6
        let insideY = selection.maxY - badgeSize.height - 8
        let y: CGFloat
        if preferAbove {
            if aboveY + badgeSize.height <= safe.maxY {
                y = aboveY
            } else if belowY >= safe.minY {
                y = belowY
            } else {
                y = min(max(safe.minY, insideY), max(safe.minY, safe.maxY - badgeSize.height))
            }
        } else {
            if belowY >= safe.minY {
                y = belowY
            } else if aboveY + badgeSize.height <= safe.maxY {
                y = aboveY
            } else {
                y = min(max(safe.minY, insideY), max(safe.minY, safe.maxY - badgeSize.height))
            }
        }
        return CGRect(x: x, y: y, width: badgeSize.width, height: badgeSize.height)
    }

    /// Snaps every edge of a selection rect to physical display pixels so the
    /// cutout mask, selection border, and cropped CGImage never drift or shimmer
    /// by sub-pixel rounding during interactive resizing.
    static func pixelAligned(_ rect: CGRect, scale: CGFloat, bounds: CGRect,
                             minimumSize: CGFloat = 8) -> CGRect {
        guard bounds.width > 0, bounds.height > 0 else { return rect }
        let s = max(1, scale)
        let minW = min(minimumSize, bounds.width)
        let minH = min(minimumSize, bounds.height)
        var minX = (rect.minX * s).rounded() / s
        var minY = (rect.minY * s).rounded() / s
        var maxX = (rect.maxX * s).rounded() / s
        var maxY = (rect.maxY * s).rounded() / s
        minX = min(max(bounds.minX, minX), bounds.maxX - minW)
        minY = min(max(bounds.minY, minY), bounds.maxY - minH)
        maxX = max(minX + minW, min(bounds.maxX, maxX))
        maxY = max(minY + minH, min(bounds.maxY, maxY))
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func fittedToAspect(_ rect: CGRect, aspectRatio: CGFloat, bounds: CGRect) -> CGRect {
        guard aspectRatio > 0, bounds.width >= 8, bounds.height >= 8 else { return rect }
        var width = max(8, rect.width)
        var height = width / aspectRatio
        if height < 8 {
            height = 8
            width = height * aspectRatio
        }
        if width > bounds.width {
            width = bounds.width
            height = width / aspectRatio
        }
        if height > bounds.height {
            height = bounds.height
            width = height * aspectRatio
        }
        if width < 8 {
            width = 8
            height = width / aspectRatio
        }
        if height < 8 {
            height = 8
            width = height * aspectRatio
        }
        let x = min(max(bounds.minX, rect.midX - width / 2), bounds.maxX - width)
        let y = min(max(bounds.minY, rect.midY - height / 2), bounds.maxY - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func opposite(of handle: SelectionHandle, in rect: CGRect) -> CGPoint {
        switch handle {
        case .topLeft: return CGPoint(x: rect.maxX, y: rect.minY)
        case .top: return CGPoint(x: rect.midX, y: rect.minY)
        case .topRight: return CGPoint(x: rect.minX, y: rect.minY)
        case .right: return CGPoint(x: rect.minX, y: rect.midY)
        case .bottomRight: return CGPoint(x: rect.minX, y: rect.maxY)
        case .bottom: return CGPoint(x: rect.midX, y: rect.maxY)
        case .bottomLeft: return CGPoint(x: rect.maxX, y: rect.maxY)
        case .left: return CGPoint(x: rect.maxX, y: rect.midY)
        }
    }

    private static func ratioRect(anchor: CGPoint, target: CGPoint, aspectRatio: CGFloat,
                                  bounds: CGRect) -> CGRect {
        let signX: CGFloat = target.x < anchor.x ? -1 : 1
        let signY: CGFloat = target.y < anchor.y ? -1 : 1
        let minimumWidth = max(8, 8 * aspectRatio)
        let minimumHeight = minimumWidth / aspectRatio
        let rawWidth = abs(target.x - anchor.x)
        let rawHeight = abs(target.y - anchor.y)
        var width: CGFloat
        var height: CGFloat
        if rawWidth / max(rawHeight, 0.001) >= aspectRatio {
            width = max(minimumWidth, rawWidth)
            height = width / aspectRatio
        } else {
            height = max(minimumHeight, rawHeight)
            width = height * aspectRatio
        }
        let maximumWidth = signX > 0 ? bounds.maxX - anchor.x : anchor.x - bounds.minX
        let maximumHeight = signY > 0 ? bounds.maxY - anchor.y : anchor.y - bounds.minY
        let scale = min(1, maximumWidth / max(1, width), maximumHeight / max(1, height))
        width = max(1, width * scale)
        height = max(1, height * scale)
        if width / height > aspectRatio {
            width = height * aspectRatio
        } else {
            height = width / aspectRatio
        }
        let end = CGPoint(x: anchor.x + signX * width, y: anchor.y + signY * height)
        return CGRect(x: min(anchor.x, end.x), y: min(anchor.y, end.y),
                      width: width, height: height)
    }

    private static func edgeRatioRect(_ rect: CGRect, handle: SelectionHandle, delta: CGSize,
                                      aspectRatio: CGFloat, bounds: CGRect) -> CGRect {
        switch handle {
        case .top, .bottom:
            let anchorY = handle == .top ? rect.minY : rect.maxY
            var height = max(8, rect.height + (handle == .top ? delta.height : -delta.height))
            let maximumHeight = handle == .top ? bounds.maxY - anchorY : anchorY - bounds.minY
            height = min(height, maximumHeight)
            var width = height * aspectRatio
            if width > bounds.width {
                width = bounds.width
                height = width / aspectRatio
            }
            let centerX = min(max(rect.midX, bounds.minX + width / 2),
                              bounds.maxX - width / 2)
            let y = handle == .top ? anchorY : anchorY - height
            return CGRect(x: centerX - width / 2, y: y, width: width, height: height)
        case .left, .right:
            let anchorX = handle == .left ? rect.maxX : rect.minX
            var width = max(8, rect.width + (handle == .right ? delta.width : -delta.width))
            let maximumWidth = handle == .right ? bounds.maxX - anchorX : anchorX - bounds.minX
            width = min(width, maximumWidth)
            var height = width / aspectRatio
            if height > bounds.height {
                height = bounds.height
                width = height * aspectRatio
            }
            let centerY = min(max(rect.midY, bounds.minY + height / 2),
                              bounds.maxY - height / 2)
            let x = handle == .right ? anchorX : anchorX - width
            return CGRect(x: x, y: centerY - height / 2, width: width, height: height)
        default:
            return rect
        }
    }

    static func toolbarFrame(selection: CGRect, size: CGSize, visible: CGRect, gap: CGFloat = 10,
                             horizontal: ToolbarHorizontalAlignment = .center) -> CGRect {
        toolbarFrame(
            selection: selection,
            size: size,
            visible: visible,
            gap: gap,
            horizontal: horizontal,
            attachment: nil
        )
    }

    /// Places the toolbar while keeping its current attachment whenever that
    /// side still fits. This prevents the bar from jumping between edges while
    /// the user continuously resizes a selection.
    static func toolbarFrame(selection: CGRect, size: CGSize, visible: CGRect, gap: CGFloat = 10,
                             horizontal: ToolbarHorizontalAlignment = .center,
                             attachment: ToolbarAttachment?) -> CGRect {
        let safe = visible.insetBy(dx: 4, dy: 4)
        let centeredX = selection.midX - size.width / 2
        let centeredY = selection.midY - size.height / 2
        let preferredX: CGFloat
        switch horizontal {
        case .center:
            preferredX = centeredX
        case .leading:
            preferredX = selection.minX
        case .trailing:
            preferredX = selection.maxX - size.width + 8
        }
        let x = min(max(safe.minX, preferredX), max(safe.minX, safe.maxX - size.width))
        let y = min(max(safe.minY, centeredY), max(safe.minY, safe.maxY - size.height))

        let candidates: [ToolbarAttachment: CGRect] = [
            .below: CGRect(x: x, y: selection.minY - gap - size.height, width: size.width, height: size.height),
            .above: CGRect(x: x, y: selection.maxY + gap, width: size.width, height: size.height),
            .right: CGRect(x: selection.maxX + gap, y: y, width: size.width, height: size.height),
            .left: CGRect(x: selection.minX - gap - size.width, y: y, width: size.width, height: size.height)
        ]
        let preferredOrder: [ToolbarAttachment] = [.below, .above, .right, .left]
        if let attachment, let current = candidates[attachment], safe.contains(current) {
            return current
        }
        if let fitting = preferredOrder.compactMap({ candidates[$0] }).first(where: { safe.contains($0) }) {
            return fitting
        }

        let fallback = preferredOrder.compactMap { candidates[$0] }.max {
            $0.intersection(safe).width * $0.intersection(safe).height <
                $1.intersection(safe).width * $1.intersection(safe).height
        } ?? candidates[.below]!
        return CGRect(
            x: min(max(safe.minX, fallback.minX), max(safe.minX, safe.maxX - size.width)),
            y: min(max(safe.minY, fallback.minY), max(safe.minY, safe.maxY - size.height)),
            width: size.width,
            height: size.height
        )
    }

    static func toolbarAttachment(
        selection: CGRect,
        size: CGSize,
        visible: CGRect,
        gap: CGFloat = 10,
        horizontal: ToolbarHorizontalAlignment = .center,
        current: ToolbarAttachment?
    ) -> ToolbarAttachment {
        let safe = visible.insetBy(dx: 4, dy: 4)
        let frame = toolbarFrame(
            selection: selection,
            size: size,
            visible: visible,
            gap: gap,
            horizontal: horizontal,
            attachment: current
        )
        if safe.contains(frame) {
            if let current {
                let currentFrame = toolbarFrame(
                    selection: selection,
                    size: size,
                    visible: visible,
                    gap: gap,
                    horizontal: horizontal,
                    attachment: current
                )
                if currentFrame == frame { return current }
            }
            let center = CGPoint(x: frame.midX, y: frame.midY)
            if abs(center.y - (selection.minY - gap - size.height / 2)) < 0.5 { return .below }
            if abs(center.y - (selection.maxY + gap + size.height / 2)) < 0.5 { return .above }
            if abs(center.x - (selection.maxX + gap + size.width / 2)) < 0.5 { return .right }
            if abs(center.x - (selection.minX - gap - size.width / 2)) < 0.5 { return .left }
        }
        return .below
    }

    static func crop(_ image: NSImage, rect: CGRect, displaySize: CGSize) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil), displaySize.width > 0, displaySize.height > 0 else { return nil }
        let scaleX = CGFloat(cg.width) / displaySize.width, scaleY = CGFloat(cg.height) / displaySize.height
        let pixelRect = CGRect(x: rect.minX * scaleX, y: (displaySize.height - rect.maxY) * scaleY,
                               width: rect.width * scaleX, height: rect.height * scaleY).integral
            .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        guard !pixelRect.isEmpty, let cropped = cg.cropping(to: pixelRect) else { return nil }
        return NSImage(cgImage: cropped, size: rect.size)
    }

    static func remap(_ mark: Mark, from old: CGRect, to new: CGRect) -> Mark {
        var mapped = mark
        mapped.points = mark.points.map { point in
            var next = point
            next.x = (old.minX + point.x * old.width - new.minX) / new.width
            next.y = (new.maxY - (old.maxY - point.y * old.height)) / new.height
            return next
        }
        if let font = mark.fontSize { mapped.fontSize = font * old.height / new.height }
        if let lineWidth = mark.lineWidth {
            mapped.lineWidth = lineWidth * min(old.width, old.height) / max(1, min(new.width, new.height))
        }
        if let numberSize = mark.numberSize {
            mapped.numberSize = numberSize * min(old.width, old.height) / max(1, min(new.width, new.height))
        }
        if let maskSize = mark.maskSize {
            mapped.maskSize = maskSize * min(old.width, old.height) / max(1, min(new.width, new.height))
        }
        return mapped
    }

    /// Filters on-screen windows eligible for hover window-snap during region
    /// selection. NookBox's own normal windows (such as Settings, Toolbox, and
    /// Clipboard) and explicitly capturable floating panels (such as Launcher,
    /// Selection Translation, pinned windows, and pinned images) remain
    /// selectable, while internal/transient chrome stays excluded.
    /// External apps' open right-click context menus (pop-up menu layer) stay
    /// eligible so users can snap-select a frozen menu cleanly.
    static func shouldIncludeWindowCandidate(
        layer: Int,
        alpha: Double,
        ownerPID: pid_t,
        ownPID: pid_t,
        ownerName: String,
        windowNumber: CGWindowID,
        excludedWindowIDs: Set<CGWindowID>,
        capturableOwnFloatingWindowIDs: Set<CGWindowID> = [],
        bounds: CGRect
    ) -> Bool {
        let popupLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let isExternalPopupMenu = ownerPID != ownPID && layer == popupLayer
        let isCapturableOwnFloating = ownerPID == ownPID && capturableOwnFloatingWindowIDs.contains(windowNumber)
        let allowedLayer = (0...3).contains(layer) || isExternalPopupMenu || isCapturableOwnFloating
        let minWidth: CGFloat = isExternalPopupMenu ? 40 : 60
        let minHeight: CGFloat = isExternalPopupMenu ? 24 : 40
        guard allowedLayer,
              alpha > 0.01,
              !excludedWindowIDs.contains(windowNumber),
              bounds.width > minWidth,
              bounds.height > minHeight else { return false }
        let ignored: Set<String> = [
            "Dock", "Window Server", "WindowManager", "Control Center", "Notification Center"
        ]
        guard !ignored.contains(ownerName) else { return false }
        if ownerPID == ownPID {
            return layer == 0 || capturableOwnFloatingWindowIDs.contains(windowNumber)
        }
        return true
    }

    /// Keeps NookBox frontmost (returning `nil` external target) whenever the
    /// user triggers a capture while actively viewing one of NookBox's own
    /// windows/panels (Launcher, Clipboard, Settings, Toolbox, Selection
    /// Translation, Pinned Images, etc.) so macOS never switches back to the
    /// previous app and dismisses the panel before the screenshot is captured.
    static func shouldKeepOwnAppActiveForSelection(
        frontmostIsOwnApp: Bool,
        hasVisibleOwnCapturableWindow: Bool
    ) -> Bool {
        frontmostIsOwnApp && hasVisibleOwnCapturableWindow
    }

    /// An unpinned Spotlight-style launcher dismisses when another NookBox tool
    /// window takes key focus, but must stay visible during capture/recording/
    /// scroll-capture sessions so the user can screenshot or record it cleanly.
    static func shouldDismissLauncherOnResignKey(
        isPinned: Bool,
        isCaptureSessionActive: Bool
    ) -> Bool {
        !isPinned && !isCaptureSessionActive
    }

    /// An unpinned selection-translation popup dismisses as soon as the user
    /// clicks empty space or focuses another window/app, unless a capture
    /// session is actively running (so the popup can still be screenshotted)
    /// or the click landed inside the popup itself / its own dropdown menu.
    static func shouldDismissSelectionTranslation(
        isPinned: Bool,
        isCaptureSessionActive: Bool,
        clickedInsidePanel: Bool = false,
        clickedPopupMenu: Bool = false
    ) -> Bool {
        guard !isPinned, !isCaptureSessionActive else { return false }
        return !clickedInsidePanel && !clickedPopupMenu
    }

    /// Screenshot, OCR, and translate flows freeze displays before presenting
    /// the selection overlay so transient UI such as right-click context menus
    /// stays visible; live flows (recording, scrolling capture) do not freeze.
    static func shouldFreezeScreenForSelection(hasRegionCallback: Bool) -> Bool {
        !hasRegionCallback
    }

    /// Activating NookBox ends any external app's modal NSMenu tracking loop
    /// so mouse drags are never swallowed after right-clicking, and keeps focus
    /// when capturing one of NookBox's own windows. Normal external-app
    /// captures stay non-activating even when displays are frozen so macOS
    /// Stage Manager never shrinks the active window into the left strip.
    static func shouldActivateAppForSelection(
        hasFrozenSnapshots: Bool,
        targetApplicationIsNil: Bool,
        hasExternalPopupMenu: Bool
    ) -> Bool {
        targetApplicationIsNil || hasExternalPopupMenu
    }

    /// Places the QR code result popover outside the active selection and
    /// annotation toolbar whenever space allows, so it never covers the code
    /// the user just captured.
    static func qrResultOrigin(
        panelSize: CGSize,
        selection: CGRect?,
        toolbar: CGRect?,
        visible: CGRect,
        mouse: CGPoint,
        gap: CGFloat = 14,
        margin: CGFloat = 10
    ) -> CGPoint {
        let minX = visible.minX + margin
        let maxX = max(minX, visible.maxX - panelSize.width - margin)
        let minY = visible.minY + margin
        let maxY = max(minY, visible.maxY - panelSize.height - margin)

        func clampX(_ value: CGFloat) -> CGFloat { min(max(value, minX), maxX) }
        func clampY(_ value: CGFloat) -> CGFloat { min(max(value, minY), maxY) }

        guard let selection, selection.width > 1, selection.height > 1 else {
            let preferredY = mouse.y + 12 + panelSize.height <= visible.maxY - margin
                ? mouse.y + 12
                : mouse.y - panelSize.height - 12
            return CGPoint(x: clampX(mouse.x - panelSize.width / 2), y: clampY(preferredY))
        }

        let safeBounds = visible.insetBy(dx: margin, dy: margin)
        let belowAnchorY = min(selection.minY, toolbar?.minY ?? selection.minY)
        let aboveAnchorY = max(selection.maxY, toolbar?.maxY ?? selection.maxY)
        let candidates: [CGPoint] = [
            // 1. Right of selection, aligned near top
            CGPoint(x: selection.maxX + gap, y: clampY(selection.maxY - panelSize.height)),
            // 2. Left of selection, aligned near top
            CGPoint(x: selection.minX - gap - panelSize.width, y: clampY(selection.maxY - panelSize.height)),
            // 3. Above selection (clearing toolbar if toolbar sits above)
            CGPoint(x: clampX(selection.midX - panelSize.width / 2), y: aboveAnchorY + gap),
            // 4. Below selection (clearing toolbar if toolbar sits below)
            CGPoint(x: clampX(selection.midX - panelSize.width / 2), y: belowAnchorY - gap - panelSize.height),
            // 5. Right of selection, aligned near bottom
            CGPoint(x: selection.maxX + gap, y: clampY(selection.minY)),
            // 6. Left of selection, aligned near bottom
            CGPoint(x: selection.minX - gap - panelSize.width, y: clampY(selection.minY))
        ]

        for origin in candidates {
            let rect = CGRect(origin: origin, size: panelSize)
            guard rect.minX >= safeBounds.minX - 0.5,
                  rect.maxX <= safeBounds.maxX + 0.5,
                  rect.minY >= safeBounds.minY - 0.5,
                  rect.maxY <= safeBounds.maxY + 0.5 else { continue }
            if rect.intersects(selection) { continue }
            if let toolbar, rect.intersects(toolbar) { continue }
            return origin
        }

        // Fallback when selection covers almost the full screen: park in the
        // top-right corner (or top-left if top-right overlaps the toolbar).
        let topRight = CGPoint(x: maxX, y: maxY)
        if let toolbar, CGRect(origin: topRight, size: panelSize).intersects(toolbar) {
            return CGPoint(x: minX, y: maxY)
        }
        return topRight
    }
}

enum PinnedWindowGeometry {
    static func resizedContentSize(current: CGSize, imageAspectRatio: CGFloat, scale: CGFloat,
                                   chromeHeight: CGFloat, visibleFrameSize: CGSize) -> CGSize {
        guard current.width > 0, current.height > 0, visibleFrameSize.width > 0, visibleFrameSize.height > 0 else {
            return current
        }
        let ratio = max(0.01, imageAspectRatio)
        let usableHeight = max(80, visibleFrameSize.height * 0.92 - max(0, chromeHeight))
        let maximumWidth = min(visibleFrameSize.width * 0.92, usableHeight / ratio)
        let minimumWidth = min(140, maximumWidth)
        let factor = min(2, max(0.5, scale))
        let width = min(maximumWidth, max(minimumWidth, current.width * factor))
        return CGSize(width: width, height: width * ratio)
    }

    static func anchoredFrame(currentFrame: CGRect, currentContentSize: CGSize,
                              targetContentSize: CGSize, anchorInContent: CGPoint,
                              chromeHeight: CGFloat, visibleFrame: CGRect) -> CGRect {
        guard currentContentSize.width > 0, currentContentSize.height > 0 else {
            return currentFrame
        }
        let anchorX = min(1, max(0, anchorInContent.x / currentContentSize.width))
        let anchorY = min(1, max(0, anchorInContent.y / currentContentSize.height))
        let screenAnchor = CGPoint(x: currentFrame.minX + anchorX * currentContentSize.width,
                                   y: currentFrame.minY + anchorY * currentContentSize.height)
        let frameSize = CGSize(width: targetContentSize.width,
                               height: targetContentSize.height + max(0, chromeHeight))
        let proposed = CGRect(x: screenAnchor.x - anchorX * frameSize.width,
                              y: screenAnchor.y - anchorY * targetContentSize.height,
                              width: frameSize.width, height: frameSize.height)
        return CaptureSelectionGeometry.clamped(proposed, to: visibleFrame.insetBy(dx: 4, dy: 4))
    }

    static func shouldCloseOnClick(clickCount: Int, modifiers: NSEvent.ModifierFlags,
                                   point: CGPoint, protectedRects: [CGRect]) -> Bool {
        guard clickCount >= 2 else { return false }
        guard modifiers.intersection([.control]).isEmpty else { return false }
        return !protectedRects.contains(where: { $0.contains(point) })
    }
}

enum LauncherWindowGeometry {
    struct Anchor: Equatable {
        let midX: CGFloat
        let topY: CGFloat
    }

    private static let midXKey = "launcherWindowAnchorMidX"
    private static let topYKey = "launcherWindowAnchorTopY"
    private static let hasCustomKey = "launcherWindowHasCustomAnchor"

    static func saveAnchor(for frame: CGRect, in defaults: UserDefaults = .standard) {
        defaults.set(Double(frame.midX), forKey: midXKey)
        defaults.set(Double(frame.maxY), forKey: topYKey)
        defaults.set(true, forKey: hasCustomKey)
    }

    static func storedAnchor(in defaults: UserDefaults = .standard) -> Anchor? {
        guard defaults.bool(forKey: hasCustomKey) else { return nil }
        return Anchor(
            midX: CGFloat(defaults.double(forKey: midXKey)),
            topY: CGFloat(defaults.double(forKey: topYKey))
        )
    }

    /// Resolves which display frame contains `point`, handling inclusive top/right
    /// screen edges and falling back to the nearest display on rounding seams.
    static func screenIndex(containing point: CGPoint, in frames: [CGRect]) -> Int? {
        guard !frames.isEmpty else { return nil }
        if let strict = frames.firstIndex(where: { $0.contains(point) }) {
            return strict
        }
        if let inclusive = frames.firstIndex(where: {
            point.x >= $0.minX && point.x <= $0.maxX &&
            point.y >= $0.minY && point.y <= $0.maxY
        }) {
            return inclusive
        }
        return frames.enumerated().min { lhs, rhs in
            squaredDistance(from: point, to: lhs.element) < squaredDistance(from: point, to: rhs.element)
        }?.offset
    }

    static func screenFrame(containing point: CGPoint, in frames: [CGRect]) -> CGRect? {
        guard let index = screenIndex(containing: point, in: frames) else { return nil }
        return frames[index]
    }

    static func screen(containing point: CGPoint, in screens: [NSScreen]) -> NSScreen? {
        guard let index = screenIndex(containing: point, in: screens.map(\.frame)) else { return nil }
        return screens[index]
    }

    private static func squaredDistance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let clampedX = min(max(point.x, rect.minX), rect.maxX)
        let clampedY = min(max(point.y, rect.minY), rect.maxY)
        let dx = point.x - clampedX
        let dy = point.y - clampedY
        return dx * dx + dy * dy
    }

    static func initialFrame(size: CGSize,
                             defaultVisibleFrame: CGRect,
                             allVisibleFrames: [CGRect],
                             savedAnchor: Anchor?) -> (frame: CGRect, topEdge: CGFloat) {
        if let saved = savedAnchor {
            let probePoint = CGPoint(x: saved.midX, y: saved.topY - min(size.height / 2, 33))
            let strictlyOnTarget = defaultVisibleFrame.contains(probePoint)
            let strictlyOnAnother = !strictlyOnTarget && allVisibleFrames.contains { frame in
                frame != defaultVisibleFrame && frame.contains(probePoint)
            }
            if strictlyOnTarget || (!strictlyOnAnother && defaultVisibleFrame.insetBy(dx: -120, dy: -40).contains(probePoint)) {
                let keep: CGFloat = 40
                let rawOrigin = CGPoint(x: saved.midX - size.width / 2, y: saved.topY - size.height)
                let x = min(max(rawOrigin.x, defaultVisibleFrame.minX - size.width + keep), defaultVisibleFrame.maxX - keep)
                let y = min(max(rawOrigin.y, defaultVisibleFrame.minY), defaultVisibleFrame.maxY - size.height)
                let frame = CGRect(x: x, y: y, width: size.width, height: size.height)
                return (frame, frame.maxY)
            }
        }
        let topEdge = defaultVisibleFrame.maxY - 24
        let origin = CGPoint(
            x: defaultVisibleFrame.midX - size.width / 2,
            y: max(defaultVisibleFrame.minY, topEdge - size.height)
        )
        let frame = CGRect(origin: origin, size: size)
        return (frame, frame.maxY)
    }

    static func resizedFrame(currentFrame: CGRect,
                             targetSize: CGSize,
                             pinnedTopEdge: CGFloat,
                             visibleFrame: CGRect?) -> CGRect {
        let x = currentFrame.midX - targetSize.width / 2
        var y = pinnedTopEdge - targetSize.height
        if let visible = visibleFrame {
            y = max(visible.minY + 8, min(y, visible.maxY - targetSize.height))
        }
        return CGRect(x: x, y: y, width: targetSize.width, height: targetSize.height)
    }
}

enum ScrollCaptureChrome {
    /// Theme light-blue border used for the fixed long-screenshot region frame.
    static let borderNSColor = NSColor(srgbRed: 0.36, green: 0.67, blue: 0.98, alpha: 0.92)
}

enum SelectionChrome {
    static var accent: NSColor { AppAccentColor.stored.lightNSColor }
    static let outerContrast = NSColor.black.withAlphaComponent(0.32)
    static let mask = NSColor(srgbRed: 0.03, green: 0.05, blue: 0.09, alpha: 0.30)

    static func draw(in rect: CGRect, context: CGContext, showsHandles: Bool = true,
                     activeHandle: SelectionHandle? = nil) {
        guard rect.width > 0, rect.height > 0 else { return }
        context.saveGState()

        // Subtle outer contrast hairline keeps the crisp 1.5pt accent border
        // legible on bright white surfaces without visual bulk.
        context.setStrokeColor(outerContrast.cgColor)
        context.setLineWidth(2.4)
        context.stroke(rect.insetBy(dx: 0.5, dy: 0.5))

        context.setStrokeColor(accent.cgColor)
        context.setLineWidth(1.5)
        context.stroke(rect.insetBy(dx: 0.75, dy: 0.75))

        if showsHandles && rect.width >= 34 && rect.height >= 34 {
            let corners: Set<SelectionHandle> = [.topLeft, .topRight, .bottomRight, .bottomLeft]
            for handle in SelectionHandle.allCases {
                let point = handle.point(in: rect)
                let isCorner = corners.contains(handle)
                let isActive = handle == activeHandle
                if isCorner {
                    let radius: CGFloat = isActive ? 4.5 : 3.5
                    let dot = CGRect(x: point.x - radius, y: point.y - radius,
                                     width: radius * 2, height: radius * 2)
                    context.setFillColor(NSColor.white.withAlphaComponent(0.98).cgColor)
                    context.fillEllipse(in: dot)
                    context.setStrokeColor(accent.cgColor)
                    context.setLineWidth(isActive ? 1.8 : 1.4)
                    context.strokeEllipse(in: dot)
                } else {
                    let horizontal = handle == .top || handle == .bottom
                    let length: CGFloat = isActive ? 18 : 14
                    let thickness: CGFloat = isActive ? 4.0 : 3.2
                    let grip = CGRect(x: point.x - (horizontal ? length / 2 : thickness / 2),
                                      y: point.y - (horizontal ? thickness / 2 : length / 2),
                                      width: horizontal ? length : thickness,
                                      height: horizontal ? thickness : length)
                    let path = CGPath(roundedRect: grip,
                                      cornerWidth: thickness / 2, cornerHeight: thickness / 2, transform: nil)
                    context.setFillColor(NSColor.white.withAlphaComponent(0.96).cgColor)
                    context.addPath(path)
                    context.fillPath()
                    context.setStrokeColor(accent.withAlphaComponent(0.92).cgColor)
                    context.setLineWidth(isActive ? 1.4 : 1.0)
                    context.addPath(path)
                    context.strokePath()
                }
            }
        }
        context.restoreGState()
    }
}

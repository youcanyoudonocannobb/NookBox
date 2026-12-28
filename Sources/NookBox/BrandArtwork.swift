import AppKit

enum BrandArtwork {
    static func menuBarImage(tintHex: String? = nil,
                             customImageData: Data? = nil,
                             size: NSSize = NSSize(width: 20, height: 18)) -> NSImage {
        if let customImageData,
           let customImage = customMenuBarImage(data: customImageData, size: size) {
            return customImage
        }

        let tint = tintHex.map { color(hex: $0) }
        let primaryInk = tint ?? .black
        let secondaryInk = (tint ?? .black).withAlphaComponent(0.84)

        let image = NSImage(size: size, flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            NSGraphicsContext.saveGraphicsState()
            // Isolate the mark so the spark cutout never erases anything behind it.
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            defer {
                context.endTransparencyLayer()
                NSGraphicsContext.restoreGraphicsState()
            }

            let side = min(rect.width, rect.height) * 0.88
            let transform = NSAffineTransform()
            transform.translateX(by: rect.midX - side / 2, yBy: rect.midY - side / 2)
            transform.scale(by: side / 100)
            transform.concat()

            // Golden-ratio 4-module Bento silhouette (y-up 0..100).
            let tl = superellipsePath(in: NSRect(x: 4, y: 44, width: 52, height: 52), cornerRatio: 0.28)
            let tr = superellipsePath(in: NSRect(x: 64, y: 44, width: 32, height: 52), cornerRatio: 0.38)
            let bl = superellipsePath(in: NSRect(x: 4, y: 4, width: 52, height: 32), cornerRatio: 0.38)
            let br = superellipsePath(in: NSRect(x: 64, y: 4, width: 32, height: 32), cornerRatio: 0.36)

            primaryInk.setFill()
            tl.fill()
            secondaryInk.setFill()
            tr.fill()
            bl.fill()

            primaryInk.setFill()
            br.fill()

            // Crisp 4-point spark centered at (80, 20) inside the bottom-right tile.
            let spark = fourPointSparkPath(center: NSPoint(x: 80, y: 20), radius: 11.5, waist: 3.1)
            if tint == nil {
                context.setBlendMode(.clear)
                NSColor.black.setFill()
            } else {
                NSColor.white.setFill()
            }
            spark.fill()
            return true
        }
        image.isTemplate = tintHex == nil
        image.accessibilityDescription = "Trove"
        return image
    }

    static func normalizedMenuBarIconData(from data: Data) -> Data? {
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0 else {
            return nil
        }

        let side: CGFloat = 64
        let normalized = NSImage(size: NSSize(width: side, height: side))
        normalized.lockFocus()
        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: side, height: side).fill()
        let scale = min(side / image.size.width, side / image.size.height)
        let drawSize = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let drawRect = NSRect(x: (side - drawSize.width) / 2,
                              y: (side - drawSize.height) / 2,
                              width: drawSize.width, height: drawSize.height)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
        normalized.unlockFocus()

        guard let tiff = normalized.tiffRepresentation,
              let representation = NSBitmapImageRep(data: tiff) else { return nil }
        return representation.representation(using: .png, properties: [:])
    }

    private static func customMenuBarImage(data: Data, size: NSSize) -> NSImage? {
        guard let source = NSImage(data: data), source.isValid,
              source.size.width > 0, source.size.height > 0 else { return nil }
        let image = NSImage(size: size, flipped: false) { rect in
            let available = rect.insetBy(dx: 1, dy: 1)
            let scale = min(available.width / source.size.width,
                            available.height / source.size.height)
            let size = NSSize(width: source.size.width * scale,
                              height: source.size.height * scale)
            let drawRect = NSRect(x: available.midX - size.width / 2,
                                  y: available.midY - size.height / 2,
                                  width: size.width, height: size.height)
            NSGraphicsContext.current?.imageInterpolation = .high
            source.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        image.isTemplate = false
        image.accessibilityDescription = "Trove"
        return image
    }

    private static func color(hex: String, alpha: CGFloat = 1) -> NSColor {
        let value = UInt64(hex, radix: 16) ?? 0
        return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                       green: CGFloat((value >> 8) & 255) / 255,
                       blue: CGFloat(value & 255) / 255,
                       alpha: alpha)
    }

    static func drawAppIcon() {
        // Apple HIG macOS icon grid: 824x824 continuous superellipse centered in 1024x1024.
        let tileRect = NSRect(x: 100, y: 100, width: 824, height: 824)
        let tile = superellipsePath(in: tileRect, cornerRatio: 0.225)

        // Ambient icon drop shadow.
        NSGraphicsContext.saveGraphicsState()
        let outerShadow = NSShadow()
        outerShadow.shadowColor = color(hex: "1E3A8A", alpha: 0.24)
        outerShadow.shadowOffset = NSSize(width: 0, height: -20)
        outerShadow.shadowBlurRadius = 36
        outerShadow.set()
        color(hex: "2246C8").setFill()
        tile.fill()
        NSGraphicsContext.restoreGraphicsState()

        // Clean cerulean-to-cobalt gradient (top-left -> bottom-right).
        NSGradient(colorsAndLocations:
            (color(hex: "38B6FF"), 0.0),
            (color(hex: "2563EB"), 0.55),
            (color(hex: "2246C8"), 1.0)
        )?.draw(in: tile, angle: -45)

        // Hairline inner specular rim.
        let rim = superellipsePath(in: tileRect.insetBy(dx: 3, dy: 3), cornerRatio: 0.225)
        NSGraphicsContext.saveGraphicsState()
        rim.addClip()
        rim.lineWidth = 4.5
        NSColor.white.withAlphaComponent(0.42).setStroke()
        rim.stroke()
        NSGraphicsContext.restoreGraphicsState()

        // Golden-ratio 4-module Bento cluster (276..748 => 472x472, 28px gutter).
        // AppKit coordinates are y-up: top row y=474..748, bottom row y=276..446.
        let tlPath = superellipsePath(in: NSRect(x: 276, y: 474, width: 274, height: 274), cornerRatio: 0.26)
        let trPath = superellipsePath(in: NSRect(x: 578, y: 474, width: 170, height: 274), cornerRatio: 0.36)
        let blPath = superellipsePath(in: NSRect(x: 276, y: 276, width: 274, height: 170), cornerRatio: 0.36)
        let brRect = NSRect(x: 578, y: 276, width: 170, height: 170)
        let brPath = superellipsePath(in: brRect, cornerRatio: 0.34)
        let brRim = superellipsePath(in: brRect.insetBy(dx: 3.5, dy: 3.5), cornerRatio: 0.34)

        let tileShadow = NSShadow()
        tileShadow.shadowColor = color(hex: "1E3A8A", alpha: 0.24)
        tileShadow.shadowOffset = NSSize(width: 0, height: -12)
        tileShadow.shadowBlurRadius = 22

        drawShadowedGradient(path: tlPath, shadow: tileShadow,
                             gradient: NSGradient(starting: .white, ending: color(hex: "F2F7FF")),
                             angle: -90)
        drawShadowedGradient(path: trPath, shadow: tileShadow,
                             gradient: NSGradient(starting: NSColor.white.withAlphaComponent(0.88),
                                                  ending: color(hex: "E0ECFF", alpha: 0.74)),
                             angle: -45)
        drawShadowedGradient(path: blPath, shadow: tileShadow,
                             gradient: NSGradient(starting: NSColor.white.withAlphaComponent(0.82),
                                                  ending: color(hex: "DBEAFE", alpha: 0.68)),
                             angle: -45)

        // Bottom-right sunlit amber-gold gem tile with soft warm glow.
        let gemShadow = NSShadow()
        gemShadow.shadowColor = color(hex: "D97706", alpha: 0.48)
        gemShadow.shadowOffset = NSSize(width: 0, height: -12)
        gemShadow.shadowBlurRadius = 26
        drawShadowedGradient(path: brPath, shadow: gemShadow,
                             gradient: NSGradient(colorsAndLocations:
                                (color(hex: "FFF275"), 0.0),
                                (color(hex: "FFD02C"), 0.48),
                                (color(hex: "F59E0B"), 1.0)
                             ),
                             angle: -45)

        brRim.lineWidth = 3.5
        NSColor.white.withAlphaComponent(0.54).setStroke()
        brRim.stroke()

        // Pure-white 4-point spark centered at (663, 361) inside the golden tile.
        let spark = fourPointSparkPath(center: NSPoint(x: 663, y: 361), radius: 47, waist: 13.5)
        NSColor.white.withAlphaComponent(0.96).setFill()
        spark.fill()
    }

    private static func drawShadowedGradient(path: NSBezierPath,
                                             shadow: NSShadow,
                                             gradient: NSGradient?,
                                             angle: CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        // Use a transparency layer so the drop shadow matches translucent frosted fills cleanly.
        if let cgContext = NSGraphicsContext.current?.cgContext {
            shadow.set()
            cgContext.beginTransparencyLayer(auxiliaryInfo: nil)
            gradient?.draw(in: path, angle: angle)
            cgContext.endTransparencyLayer()
        } else {
            shadow.set()
            gradient?.draw(in: path, angle: angle)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Continuous Apple-style superellipse rounded rectangle.
    private static func superellipsePath(in rect: NSRect, cornerRatio: CGFloat) -> NSBezierPath {
        let s = min(rect.width, rect.height)
        let c = s * cornerRatio
        let k = c * 0.32
        let x0 = rect.minX, y0 = rect.minY
        let x1 = rect.maxX, y1 = rect.maxY

        let path = NSBezierPath()
        path.move(to: NSPoint(x: x0 + c, y: y0))
        path.line(to: NSPoint(x: x1 - c, y: y0))
        path.curve(to: NSPoint(x: x1, y: y0 + c),
                   controlPoint1: NSPoint(x: x1 - k, y: y0),
                   controlPoint2: NSPoint(x: x1, y: y0 + k))
        path.line(to: NSPoint(x: x1, y: y1 - c))
        path.curve(to: NSPoint(x: x1 - c, y: y1),
                   controlPoint1: NSPoint(x: x1, y: y1 - k),
                   controlPoint2: NSPoint(x: x1 - k, y: y1))
        path.line(to: NSPoint(x: x0 + c, y: y1))
        path.curve(to: NSPoint(x: x0, y: y1 - c),
                   controlPoint1: NSPoint(x: x0 + k, y: y1),
                   controlPoint2: NSPoint(x: x0, y: y1 - k))
        path.line(to: NSPoint(x: x0, y: y0 + c))
        path.curve(to: NSPoint(x: x0 + c, y: y0),
                   controlPoint1: NSPoint(x: x0, y: y0 + k),
                   controlPoint2: NSPoint(x: x0 + k, y: y0))
        path.close()
        return path
    }

    /// Sculpted 4-point star/spark centered at `center`.
    private static func fourPointSparkPath(center: NSPoint, radius: CGFloat, waist: CGFloat) -> NSBezierPath {
        let cx = center.x, cy = center.y
        let path = NSBezierPath()
        path.move(to: NSPoint(x: cx, y: cy + radius))
        path.curve(to: NSPoint(x: cx + radius, y: cy),
                   controlPoint1: NSPoint(x: cx + waist * 0.3, y: cy + waist),
                   controlPoint2: NSPoint(x: cx + waist, y: cy + waist * 0.3))
        path.curve(to: NSPoint(x: cx, y: cy - radius),
                   controlPoint1: NSPoint(x: cx + waist, y: cy - waist * 0.3),
                   controlPoint2: NSPoint(x: cx + waist * 0.3, y: cy - waist))
        path.curve(to: NSPoint(x: cx - radius, y: cy),
                   controlPoint1: NSPoint(x: cx - waist * 0.3, y: cy - waist),
                   controlPoint2: NSPoint(x: cx - waist, y: cy - waist * 0.3))
        path.curve(to: NSPoint(x: cx, y: cy + radius),
                   controlPoint1: NSPoint(x: cx - waist, y: cy + waist * 0.3),
                   controlPoint2: NSPoint(x: cx - waist * 0.3, y: cy + waist))
        path.close()
        return path
    }
}

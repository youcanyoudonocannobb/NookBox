import Accelerate
import AppKit
import CoreGraphics
import Foundation

enum ImageWatermarkPlacement: String, CaseIterable, Identifiable {
    case tiled
    case topLeft
    case topRight
    case center
    case bottomLeft
    case bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tiled: return L("全图平铺")
        case .topLeft: return L("左上角")
        case .topRight: return L("右上角")
        case .center: return L("正中央")
        case .bottomLeft: return L("左下角")
        case .bottomRight: return L("右下角")
        }
    }
}

struct ImageWatermarkConfig: Equatable {
    var text: String = "Trove"
    var fontSize: CGFloat = 32
    var opacity: CGFloat = 0.28
    var angleDegrees: CGFloat = -30
    var tileSpacing: CGFloat = 140
    var colorHex: String = "FFFFFF"
    var placement: ImageWatermarkPlacement = .tiled
    var logoScale: CGFloat = 0.18
}

/// Normalized brush stroke or rectangle mask painted on the image (`0...1`
/// coordinates with top-left origin matching SwiftUI view coordinates).
enum WatermarkMaskShape: Identifiable, Equatable {
    case brush(id: UUID = UUID(), points: [CGPoint], normalizedRadius: CGFloat)
    case rect(id: UUID = UUID(), rect: CGRect)

    var id: UUID {
        switch self {
        case .brush(let id, _, _): return id
        case .rect(let id, _): return id
        }
    }
}

enum WatermarkRemovalMode: String, CaseIterable, Identifiable {
    case smartAlpha
    case inpaint

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smartAlpha: return L("智能无损")
        case .inpaint: return L("遮挡修补")
        }
    }
}

enum ImageWatermarkEngine {
    // MARK: - Add Text or Logo Watermark

    static func applyWatermark(
        to image: NSImage,
        config: ImageWatermarkConfig,
        logoImage: NSImage? = nil
    ) -> NSImage? {
        guard let cgSource = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let width = cgSource.width
        let height = cgSource.height
        guard width > 0, height > 0 else { return nil }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let fullRect = CGRect(x: 0, y: 0, width: width, height: height)
        ctx.interpolationQuality = .high
        ctx.draw(cgSource, in: fullRect)

        let opacity = min(max(config.opacity, 0.04), 1.0)

        if let logoImage, let cgLogo = logoImage.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            drawLogoWatermark(cgLogo, in: ctx, canvasSize: fullRect.size, config: config, opacity: opacity)
        } else {
            let text = config.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                drawTextWatermark(text, in: ctx, canvasSize: fullRect.size, config: config, opacity: opacity)
            }
        }

        guard let outputCG = ctx.makeImage() else { return nil }
        return NSImage(cgImage: outputCG, size: NSSize(width: width, height: height))
    }

    private static func drawTextWatermark(
        _ text: String,
        in ctx: CGContext,
        canvasSize: CGSize,
        config: ImageWatermarkConfig,
        opacity: CGFloat
    ) {
        let scaleFactor = max(1.0, min(canvasSize.width, canvasSize.height) / 900.0)
        let fontSize = max(12, config.fontSize * scaleFactor)
        let baseColor = nsColor(fromHex: config.colorHex).withAlphaComponent(opacity)
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: baseColor
        ]
        let attributed = NSAttributedString(string: text, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attributed)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        let radians = config.angleDegrees * .pi / 180.0

        func drawCentered(at point: CGPoint) {
            ctx.saveGState()
            ctx.translateBy(x: point.x, y: point.y)
            ctx.rotate(by: radians)
            ctx.textMatrix = .identity
            ctx.textPosition = CGPoint(x: -bounds.width / 2, y: -bounds.height / 2)
            CTLineDraw(line, ctx)
            ctx.restoreGState()
        }

        let pad = max(24, fontSize * 0.9)
        switch config.placement {
        case .tiled:
            let stepX = max(bounds.width + 48, config.tileSpacing * scaleFactor)
            let stepY = max(bounds.height + 56, config.tileSpacing * 0.85 * scaleFactor)
            let diag = hypot(canvasSize.width, canvasSize.height)
            var row = 0
            var y = -diag * 0.25
            while y < canvasSize.height + diag * 0.25 {
                let rowShift = (row % 2 == 0) ? 0 : stepX * 0.5
                var x = -diag * 0.25 + rowShift
                while x < canvasSize.width + diag * 0.25 {
                    drawCentered(at: CGPoint(x: x, y: y))
                    x += stepX
                }
                y += stepY
                row += 1
            }
        case .topLeft:
            drawCentered(at: CGPoint(x: pad + bounds.width / 2, y: canvasSize.height - pad - bounds.height / 2))
        case .topRight:
            drawCentered(at: CGPoint(x: canvasSize.width - pad - bounds.width / 2, y: canvasSize.height - pad - bounds.height / 2))
        case .center:
            drawCentered(at: CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2))
        case .bottomLeft:
            drawCentered(at: CGPoint(x: pad + bounds.width / 2, y: pad + bounds.height / 2))
        case .bottomRight:
            drawCentered(at: CGPoint(x: canvasSize.width - pad - bounds.width / 2, y: pad + bounds.height / 2))
        }
    }

    private static func drawLogoWatermark(
        _ logo: CGImage,
        in ctx: CGContext,
        canvasSize: CGSize,
        config: ImageWatermarkConfig,
        opacity: CGFloat
    ) {
        let targetWidth = max(24, canvasSize.width * min(max(config.logoScale, 0.05), 0.6))
        let aspect = CGFloat(logo.height) / max(1, CGFloat(logo.width))
        let size = CGSize(width: targetWidth, height: targetWidth * aspect)
        let pad = max(20, min(canvasSize.width, canvasSize.height) * 0.035)

        ctx.saveGState()
        ctx.setAlpha(opacity)
        switch config.placement {
        case .tiled:
            let stepX = size.width + max(40, config.tileSpacing)
            let stepY = size.height + max(40, config.tileSpacing)
            var y: CGFloat = pad
            while y < canvasSize.height {
                var x: CGFloat = pad
                while x < canvasSize.width {
                    ctx.draw(logo, in: CGRect(origin: CGPoint(x: x, y: y), size: size))
                    x += stepX
                }
                y += stepY
            }
        case .topLeft:
            ctx.draw(logo, in: CGRect(x: pad, y: canvasSize.height - pad - size.height, width: size.width, height: size.height))
        case .topRight:
            ctx.draw(logo, in: CGRect(x: canvasSize.width - pad - size.width, y: canvasSize.height - pad - size.height, width: size.width, height: size.height))
        case .center:
            ctx.draw(logo, in: CGRect(x: (canvasSize.width - size.width) / 2, y: (canvasSize.height - size.height) / 2, width: size.width, height: size.height))
        case .bottomLeft:
            ctx.draw(logo, in: CGRect(x: pad, y: pad, width: size.width, height: size.height))
        case .bottomRight:
            ctx.draw(logo, in: CGRect(x: canvasSize.width - pad - size.width, y: pad, width: size.width, height: size.height))
        }
        ctx.restoreGState()
    }

    // MARK: - Remove Watermark

    /// Removes watermarks inside the painted brush strokes / rectangles.
    /// - `.smartAlpha` (default): Preserves original image content, text, icons,
    ///   and sharp boundaries by computing an edge-preserving local median
    ///   reference, estimating the semi-transparent watermark's color & opacity,
    ///   and restoring only matching watermark pixels.
    /// - `.inpaint`: Replaces opaque stickers/logos using boundary-seeded
    ///   inward propagation and SOR harmonic diffusion.
    /// - Returns: The processed image, or the input image unchanged when no watermark layer
    ///   could be identified. Use `didRemoveWatermark` to tell the two apart.
    /// - Note: `didRemoveWatermark` is only updated by `removeWatermark`.
    /// Thread-safe watermark removal returning both the resulting image and whether
    /// any watermark pixels were actually identified and removed.
    static func removeWatermarkWithOutcome(
        from image: NSImage,
        shapes: [WatermarkMaskShape],
        mode: WatermarkRemovalMode = .smartAlpha
    ) -> (image: NSImage, didRemove: Bool)? {
        guard !shapes.isEmpty,
              let cgSource = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return (image, false)
        }
        let width = cgSource.width
        let height = cgSource.height
        guard width > 2, height > 2 else { return (image, false) }

        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = rgba.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.draw(cgSource, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }

        // Rasterize shapes into a 1-byte mask (top-left origin matching RGBA rows).
        var mask = [UInt8](repeating: 0, count: width * height)
        let maskRendered: Bool = mask.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let maskCtx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width,
                    space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue
                  ) else { return false }
            // Flip to top-left origin so normalized SwiftUI coordinates map 1:1.
            maskCtx.translateBy(x: 0, y: CGFloat(height))
            maskCtx.scaleBy(x: 1, y: -1)
            maskCtx.setFillColor(gray: 1, alpha: 1)
            maskCtx.setStrokeColor(gray: 1, alpha: 1)
            maskCtx.setLineCap(.round)
            maskCtx.setLineJoin(.round)

            let minDim = CGFloat(min(width, height))
            for shape in shapes {
                switch shape {
                case .rect(_, let rect):
                    let pixelRect = CGRect(
                        x: rect.minX * CGFloat(width),
                        y: rect.minY * CGFloat(height),
                        width: rect.width * CGFloat(width),
                        height: rect.height * CGFloat(height)
                    ).insetBy(dx: -1, dy: -1)
                    maskCtx.fill(pixelRect)
                case .brush(_, let points, let normalizedRadius):
                    guard !points.isEmpty else { continue }
                    let radius = max(3, normalizedRadius * minDim)
                    let mapped = points.map { CGPoint(x: $0.x * CGFloat(width), y: $0.y * CGFloat(height)) }
                    if mapped.count == 1 {
                        let p = mapped[0]
                        maskCtx.fillEllipse(in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
                    } else {
                        maskCtx.setLineWidth(radius * 2)
                        maskCtx.beginPath()
                        maskCtx.move(to: mapped[0])
                        for pt in mapped.dropFirst() { maskCtx.addLine(to: pt) }
                        maskCtx.strokePath()
                    }
                }
            }
            return true
        }
        guard maskRendered else { return nil }

        // Collect masked pixels and bounding box for fast localized inpainting.
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        var maskedIndices: [Int] = []
        for y in 0..<height {
            let rowOffset = y * width
            for x in 0..<width {
                if mask[rowOffset + x] > 127 {
                    maskedIndices.append(rowOffset + x)
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        guard !maskedIndices.isEmpty else { return (image, false) }

        switch mode {
        case .smartAlpha:
            // First attempt automatic periodic lattice separation (recovers exact
            // per-pixel watermark alpha matte & RGB color across repeating tiles
            // with zero damage to non-repeating original text, icons, or borders).
            // Only pixels inside `maskedIndices` are modified, so both one-click
            // full-image removal and targeted brush/box removal work seamlessly.
            let removedTiled = removeTiledSemiTransparentWatermark(
                rgba: &rgba,
                width: width,
                height: height,
                maskedIndices: maskedIndices
            )
            if !removedTiled {
                // Only treat >= 80% coverage (such as the one-click full-image action)
                // as an unguided full-page scan; any explicit box or brush region
                // painted by the user (< 80%) runs targeted single-watermark removal.
                let pointedAt = maskedIndices.count * 10 < width * height * 8
                let removedSingle = removeSingleLayerWatermark(
                    rgba: &rgba,
                    width: width,
                    height: height,
                    maskedIndices: maskedIndices,
                    minX: minX,
                    maxX: maxX,
                    minY: minY,
                    maxY: maxY,
                    requireStrongEvidence: !pointedAt
                )
                if !removedSingle {
                    guard pointedAt else { return (image, false) }
                    let modified = removeSingleSemiTransparentWatermark(
                        rgba: &rgba,
                        width: width,
                        height: height,
                        maskedIndices: maskedIndices,
                        minX: minX,
                        maxX: maxX,
                        minY: minY,
                        maxY: maxY
                    )
                    if modified < max(16, maskedIndices.count / 500) {
                        return (image, false)
                    }
                }
            }
        case .inpaint:
            removeOpaqueRegionInpaint(
                rgba: &rgba,
                width: width,
                height: height,
                maskedIndices: maskedIndices,
                minX: minX,
                maxX: maxX,
                minY: minY,
                maxY: maxY
            )
        }

        let outputCG: CGImage? = rgba.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let outCtx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            return outCtx.makeImage()
        }
        guard let outputCG else { return nil }
        return (NSImage(cgImage: outputCG, size: NSSize(width: width, height: height)), true)
    }

    static func removeWatermark(
        from image: NSImage,
        shapes: [WatermarkMaskShape],
        mode: WatermarkRemovalMode = .smartAlpha
    ) -> NSImage? {
        removeWatermarkWithOutcome(from: image, shapes: shapes, mode: mode)?.image
    }

    // MARK: - Periodic Tiled Semi-Transparent Watermark Separation

    private static func separableBoxBlur(_ src: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        let count = width * height
        var tmp = [Float](repeating: 0, count: count)
        var dst = [Float](repeating: 0, count: count)
        let r = max(1, radius)

        var prefix = [Float](repeating: 0, count: width + 1)
        for y in 0..<height {
            let row = y * width
            prefix[0] = 0
            for x in 0..<width { prefix[x + 1] = prefix[x] + src[row + x] }
            for x in 0..<width {
                let x0 = max(0, x - r)
                let x1 = min(width - 1, x + r)
                tmp[row + x] = (prefix[x1 + 1] - prefix[x0]) / Float(x1 - x0 + 1)
            }
        }

        var vprefix = [Float](repeating: 0, count: height + 1)
        for x in 0..<width {
            vprefix[0] = 0
            for y in 0..<height { vprefix[y + 1] = vprefix[y] + tmp[y * width + x] }
            for y in 0..<height {
                let y0 = max(0, y - r)
                let y1 = min(height - 1, y + r)
                dst[y * width + x] = (vprefix[y1 + 1] - vprefix[y0]) / Float(y1 - y0 + 1)
            }
        }
        return dst
    }

    private static func maskedBoxBlur(_ src: [Float], mask: [Float], width: Int, height: Int, radius: Int) -> [Float] {
        let count = width * height
        var weighted = [Float](repeating: 0, count: count)
        for i in 0..<count { weighted[i] = src[i] * mask[i] }
        let num = separableBoxBlur(weighted, width: width, height: height, radius: radius)
        let den = separableBoxBlur(mask, width: width, height: height, radius: radius)
        var out = [Float](repeating: 0, count: count)
        for i in 0..<count {
            out[i] = den[i] > 1e-4 ? (num[i] / den[i]) : src[i]
        }
        return out
    }

    /// Separable sliding extremum over clean pixels (`mask > 0.5`) within `radius`.
    /// Returns the local clean upper bound (`isMax == true`) or lower bound (`isMax == false`).
    private static func maskedExtremum(_ src: [Float], mask: [Float], width: Int, height: Int, radius: Int, isMax: Bool) -> [Float] {
        let count = width * height
        let sentinel: Float = isMax ? -1e9 : 1e9
        var tmp = [Float](repeating: sentinel, count: count)
        var dst = [Float](repeating: sentinel, count: count)
        let r = max(1, radius)

        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                let x0 = max(0, x - r), x1 = min(width - 1, x + r)
                var best = sentinel
                if isMax {
                    for kx in x0...x1 where mask[row + kx] > 0.5 {
                        let v = src[row + kx]
                        if v > best { best = v }
                    }
                } else {
                    for kx in x0...x1 where mask[row + kx] > 0.5 {
                        let v = src[row + kx]
                        if v < best { best = v }
                    }
                }
                tmp[row + x] = best
            }
        }
        for x in 0..<width {
            for y in 0..<height {
                let y0 = max(0, y - r), y1 = min(height - 1, y + r)
                var best = sentinel
                if isMax {
                    for ky in y0...y1 {
                        let v = tmp[ky * width + x]
                        if v > best { best = v }
                    }
                    dst[y * width + x] = best > -1e8 ? best : src[y * width + x]
                } else {
                    for ky in y0...y1 {
                        let v = tmp[ky * width + x]
                        if v < best { best = v }
                    }
                    dst[y * width + x] = best < 1e8 ? best : src[y * width + x]
                }
            }
        }
        return dst
    }

    private static func nextPow2(_ n: Int) -> Int {
        var p = 1
        while p < n { p <<= 1 }
        return p
    }

    private static func gaussReduceLattice(_ a: (Float, Float), _ b: (Float, Float)) -> ((Float, Float), (Float, Float)) {
        var v1 = a
        var v2 = b
        for _ in 0..<12 {
            let n1 = v1.0 * v1.0 + v1.1 * v1.1
            let n2 = v2.0 * v2.0 + v2.1 * v2.1
            if n2 < n1 { swap(&v1, &v2) }
            let dot = v1.0 * v2.0 + v1.1 * v2.1
            let denom = max(1e-6, v1.0 * v1.0 + v1.1 * v1.1)
            let mu = round(dot / denom)
            if mu == 0 { break }
            v2 = (v2.0 - mu * v1.0, v2.1 - mu * v1.1)
        }
        return (v1, v2)
    }

    /// Detects any repeating 2D tiled watermark lattice (rectangular or brick-staggered)
    /// using vDSP 2D FFT autocorrelation, solves for the exact watermark color and
    /// per-pixel alpha matte across tile copies, and mathematically inverts the alpha
    /// blend on `maskedIndices` without damaging original text, icons, or sharp edges.
    private static func removeTiledSemiTransparentWatermark(
        rgba: inout [UInt8],
        width: Int,
        height: Int,
        maskedIndices: [Int]
    ) -> Bool {
        if removeTiledSemiTransparentWatermarkPass(
            rgba: &rgba, width: width, height: height, maskedIndices: maskedIndices, useTextFree: false
        ) {
            return true
        }
        return removeTiledSemiTransparentWatermarkPass(
            rgba: &rgba, width: width, height: height, maskedIndices: maskedIndices, useTextFree: true
        )
    }

    private static func removeTiledSemiTransparentWatermarkPass(
        rgba: inout [UInt8],
        width: Int,
        height: Int,
        maskedIndices: [Int],
        useTextFree: Bool
    ) -> Bool {
        guard width >= 96, height >= 96 else { return false }
        let count = width * height
        var lum = [Float](repeating: 0, count: count)
        var chR = [Float](repeating: 0, count: count)
        var chG = [Float](repeating: 0, count: count)
        var chB = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let b = i * 4
            let r = Float(rgba[b]), g = Float(rgba[b + 1]), bl = Float(rgba[b + 2])
            chR[i] = r; chG[i] = g; chB[i] = bl
            lum[i] = 0.299 * r + 0.587 * g + 0.114 * bl
        }

        let blurR = max(8, min(22, min(width, height) / 36))
        let bgLum0 = separableBoxBlur(lum, width: width, height: height, radius: blurR)

        // In the fallback `useTextFree` pass, build a text/edge-suppressed background
        // and residual so high-contrast repeating UI text rows (|lum - bg| > 68)
        // never drown out faint 5%–25% tiled watermarks or create box-blur halos.
        var textFreeMask: [Float] = []
        var bgLumTextFree: [Float] = []
        var softFullResid: [Float] = []
        var rawFullResid: [Float] = []
        if useTextFree {
            var rawHighContrast = [Bool](repeating: false, count: count)
            for i in 0..<count {
                if abs(lum[i] - bgLum0[i]) > 68.0 {
                    rawHighContrast[i] = true
                }
            }
            textFreeMask = [Float](repeating: 1.0, count: count)
            for y in 0..<height {
                let row = y * width
                for x in 0..<width {
                    guard rawHighContrast[row + x] else { continue }
                    let y0 = max(0, y - 1), y1 = min(height - 1, y + 1)
                    let x0 = max(0, x - 1), x1 = min(width - 1, x + 1)
                    for ny in y0...y1 {
                        let nRow = ny * width
                        for nx in x0...x1 { textFreeMask[nRow + nx] = 0.0 }
                    }
                }
            }
            bgLumTextFree = maskedBoxBlur(lum, mask: textFreeMask, width: width, height: height, radius: blurR)
            softFullResid = [Float](repeating: 0, count: count)
            for i in 0..<count where textFreeMask[i] > 0.5 {
                let d = lum[i] - bgLumTextFree[i]
                let ad = abs(d)
                if ad <= 58.0 {
                    softFullResid[i] = d
                } else if ad < 86.0 {
                    softFullResid[i] = d * ((86.0 - ad) / 28.0)
                }
            }
        } else {
            rawFullResid = [Float](repeating: 0, count: count)
            for i in 0..<count {
                rawFullResid[i] = max(-75.0, min(75.0, lum[i] - bgLum0[i]))
            }
        }

        // Downsample luminance residual for fast 2D FFT autocorrelation on large/Retina images.
        let ds = max(1, Int(ceil(Double(max(width, height)) / 780.0)))
        let dw = width / ds
        let dh = height / ds
        guard dw >= 64, dh >= 64 else { return false }
        let dCount = dw * dh
        let fftW = nextPow2(dw * 2)
        let fftH = nextPow2(dh * 2)
        let log2W = vDSP_Length(Int(round(log2(Double(fftW)))))
        let log2H = vDSP_Length(Int(round(log2(Double(fftH)))))
        let fftCount = fftW * fftH
        guard let setup = vDSP_create_fftsetup(max(log2W, log2H), FFTRadix(kFFTRadix2)) else { return false }
        defer { vDSP_destroy_fftsetup(setup) }

        let rowStride = max(1, height / 520)
        let promRing = max(6, min(14, min(width, height) / 70))

        func detectLattice(using fullResid: [Float], minTemplatePeak: Float) -> ((Float, Float), (Float, Float))? {
            var resid = [Float](repeating: 0, count: dCount)
            var mean: Float = 0
            for y in 0..<dh {
                let sy = y * ds
                for x in 0..<dw {
                    let d = fullResid[sy * width + x * ds]
                    resid[y * dw + x] = d
                    mean += d
                }
            }
            mean /= Float(dCount)
            var energySum: Float = 0
            for i in 0..<dCount {
                resid[i] -= mean
                energySum += resid[i] * resid[i]
            }
            guard energySum > Float(dCount) * 0.25 else { return nil }

            var real = [Float](repeating: 0, count: fftCount)
            var imag = [Float](repeating: 0, count: fftCount)
            for y in 0..<dh {
                let sr = y * dw, dr = y * fftW
                for x in 0..<dw { real[dr + x] = resid[sr + x] }
            }
            real.withUnsafeMutableBufferPointer { rPtr in
                imag.withUnsafeMutableBufferPointer { iPtr in
                    var split = DSPSplitComplex(realp: rPtr.baseAddress!, imagp: iPtr.baseAddress!)
                    vDSP_fft2d_zip(setup, &split, 1, 0, log2W, log2H, FFTDirection(kFFTDirection_Forward))
                    for k in 0..<fftCount {
                        let re = rPtr[k], im = iPtr[k]
                        rPtr[k] = re * re + im * im
                        iPtr[k] = 0
                    }
                    vDSP_fft2d_zip(setup, &split, 1, 0, log2W, log2H, FFTDirection(kFFTDirection_Inverse))
                }
            }

            let zeroLag = max(1e-6, real[0])
            let minLag = max(16, 24 / ds)
            let maxLagX = dw * 2 / 3
            let maxLagY = dh * 2 / 3
            let acfW = 2 * maxLagX + 1
            var acf = [Float](repeating: 0, count: acfW * (2 * maxLagY + 1))

            func rawACF(dx: Int, dy: Int) -> Float {
                let fx = dx >= 0 ? dx : (fftW + dx)
                let fy = dy >= 0 ? dy : (fftH + dy)
                let overlap = Float((dw - abs(dx)) * (dh - abs(dy)))
                guard overlap > Float(dCount) * 0.12 else { return 0 }
                return (real[fy * fftW + fx] / zeroLag) * (Float(dCount) / overlap)
            }
            for dy in -maxLagY...maxLagY {
                for dx in -maxLagX...maxLagX {
                    if abs(dx) < minLag && abs(dy) < minLag { continue }
                    acf[(dy + maxLagY) * acfW + (dx + maxLagX)] = rawACF(dx: dx, dy: dy)
                }
            }

            struct Peak { let dx: Int; let dy: Int; let score: Float; let subX: Float; let subY: Float }
            var peaks: [Peak] = []
            let nmsR = max(6, 10 / ds)
            let ring = max(5, 7 / ds)
            let minPeakVal: Float = minTemplatePeak < 5 ? 0.018 : 0.032
            let minPeakProm: Float = minTemplatePeak < 5 ? 0.012 : 0.022
            for dy in 0...maxLagY {
                let xStart = (dy == 0) ? minLag : -maxLagX
                for dx in xStart...maxLagX {
                    if abs(dx) < minLag && abs(dy) < minLag { continue }
                    let val = acf[(dy + maxLagY) * acfW + (dx + maxLagX)]
                    guard val > minPeakVal else { continue }
                    var isMax = true
                    for oy in -nmsR...nmsR where isMax {
                        let ny = dy + oy
                        guard ny >= -maxLagY && ny <= maxLagY else { continue }
                        for ox in -nmsR...nmsR {
                            let nx = dx + ox
                            guard nx >= -maxLagX && nx <= maxLagX else { continue }
                            if acf[(ny + maxLagY) * acfW + (nx + maxLagX)] > val { isMax = false; break }
                        }
                    }
                    guard isMax else { continue }
                    let hBg = 0.5 * (rawACF(dx: dx - ring, dy: dy) + rawACF(dx: dx + ring, dy: dy))
                    let vBg = 0.5 * (rawACF(dx: dx, dy: dy - ring) + rawACF(dx: dx, dy: dy + ring))
                    let d1Bg = 0.5 * (rawACF(dx: dx - ring, dy: dy - ring) + rawACF(dx: dx + ring, dy: dy + ring))
                    let d2Bg = 0.5 * (rawACF(dx: dx - ring, dy: dy + ring) + rawACF(dx: dx + ring, dy: dy - ring))
                    let prominence = val - max(max(hBg, vBg), max(d1Bg, d2Bg))
                    guard prominence > minPeakProm else { continue }
                    let xm = rawACF(dx: dx - 1, dy: dy), xp = rawACF(dx: dx + 1, dy: dy)
                    let ym = rawACF(dx: dx, dy: dy - 1), yp = rawACF(dx: dx, dy: dy + 1)
                    let denX = xm - 2 * val + xp, denY = ym - 2 * val + yp
                    let offX = abs(denX) > 1e-6 ? max(-0.5, min(0.5, 0.5 * (xm - xp) / denX)) : 0
                    let offY = abs(denY) > 1e-6 ? max(-0.5, min(0.5, 0.5 * (ym - yp) / denY)) : 0
                    peaks.append(Peak(dx: dx, dy: dy, score: prominence, subX: Float(dx) + offX, subY: Float(dy) + offY))
                }
            }
            peaks.sort { $0.score > $1.score }
            guard peaks.count >= 2 else { return nil }

            let minCandidateDist = Float(max(20, 30 / ds))
            func candidateList(_ relativeStrength: Float, _ limit: Int) -> [Peak] {
                let threshold = max(minPeakProm, peaks[0].score * relativeStrength)
                return Array(peaks.filter { $0.score >= threshold && hypot($0.subX, $0.subY) >= minCandidateDist }
                    .sorted { hypot($0.subX, $0.subY) < hypot($1.subX, $1.subY) }
                    .prefix(limit))
            }
            let candidates = candidateList(0.42, 24)
            guard candidates.count >= 2 else { return nil }

            func peakScoreNear(x: Float, y: Float) -> Float {
                var qx = x, qy = y
                if qy < 0 || (qy == 0 && qx < 0) { qx = -qx; qy = -qy }
                var best: Float = 0
                let tol = Float(max(3.5, 4.5 / Double(ds)))
                for pk in peaks where hypot(pk.subX - qx, pk.subY - qy) <= tol {
                    best = max(best, pk.score)
                }
                return best
            }

            func rankPairs(_ list: [Peak]) -> [(score: Float, a: Peak, b: Peak)] {
                var pairs: [(score: Float, a: Peak, b: Peak)] = []
                for i in 0..<list.count {
                    let aVec = list[i], lenA = hypot(aVec.subX, aVec.subY)
                    for j in (i + 1)..<list.count {
                        let bVec = list[j], lenB = hypot(bVec.subX, bVec.subY)
                        let detAB = abs(aVec.subX * bVec.subY - aVec.subY * bVec.subX)
                        guard detAB > lenA * lenB * 0.35 else { continue }
                        var hits = 0, inBounds = 0, sumScore: Float = 0
                        var crossHits = 0
                        var crossInBounds = 0
                        var crossScore: Float = 0
                        let minCrossScore = min(aVec.score, bVec.score) * 0.38
                        for m in -2...2 {
                            for n in 0...2 {
                                if (m == 0 && n == 0) || (n == 0 && m < 0) { continue }
                                let lx = Float(m) * aVec.subX + Float(n) * bVec.subX
                                let ly = Float(m) * aVec.subY + Float(n) * bVec.subY
                                if abs(lx) <= Float(maxLagX) && abs(ly) <= Float(maxLagY) {
                                    inBounds += 1
                                    let isCross = (m != 0 && n != 0)
                                    if isCross { crossInBounds += 1 }
                                    let ps = peakScoreNear(x: lx, y: ly)
                                    if ps > 0 {
                                        hits += 1
                                        sumScore += ps
                                        if isCross && ps >= minCrossScore {
                                            crossHits += 1
                                            crossScore += ps
                                        }
                                    }
                                }
                            }
                        }
                        guard inBounds >= 3, hits >= 3, crossInBounds >= 1, crossHits >= 1 else { continue }
                        let crossRatio = Float(crossHits) / Float(crossInBounds)
                        guard crossHits >= 2 || crossRatio >= 0.45 else { continue }
                        let hitRatio = Float(hits) / Float(inBounds)
                        let avgCross = crossScore / Float(crossInBounds)
                        let score = (avgCross * 0.75 + (sumScore / Float(inBounds)) * 0.25) * hitRatio * crossRatio * (1.0 + 1800.0 / max(1500.0, detAB))
                        pairs.append((score, aVec, bVec))
                    }
                }
                return pairs.sorted { $0.score > $1.score }
            }

            var rankedPairs = rankPairs(candidates)
            if rankedPairs.isEmpty {
                rankedPairs = rankPairs(candidateList(0.12, 60))
            }
            guard !rankedPairs.isEmpty else { return nil }

            func refineOnDownsampled(_ base: (Float, Float)) -> (Float, Float) {
                var sx = base.0, sy = base.1, sw: Float = 1.0
                for k in 2...5 {
                    let tx = base.0 * Float(k), ty = base.1 * Float(k)
                    var qx = tx, qy = ty
                    var flip: Float = 1
                    if qy < 0 || (qy == 0 && qx < 0) { qx = -qx; qy = -qy; flip = -1 }
                    if let match = peaks.first(where: { hypot($0.subX - qx, $0.subY - qy) < 3.5 }) {
                        let w = Float(k * k) * match.score
                        sx += (match.subX * flip / Float(k)) * w
                        sy += (match.subY * flip / Float(k)) * w
                        sw += w
                    }
                }
                return ((sx / sw) * Float(ds), (sy / sw) * Float(ds))
            }

            func fullResCorr(dx: Int, dy: Int) -> Float {
                let y0 = max(0, -dy)
                let y1 = min(height, height - dy)
                let x0 = max(0, -dx)
                let x1 = min(width, width - dx)
                let spanX = x1 - x0
                let spanY = y1 - y0
                guard spanX > 24, spanY > 24 else { return -1e9 }
                var sum: Float = 0
                var rows = 0
                fullResid.withUnsafeBufferPointer { buf in
                    guard let base = buf.baseAddress else { return }
                    var y = y0
                    while y < y1 {
                        var dot: Float = 0
                        vDSP_dotpr(base + (y * width + x0), 1,
                                   base + ((y + dy) * width + (x0 + dx)), 1,
                                   &dot, vDSP_Length(spanX))
                        sum += dot
                        rows += 1
                        y += rowStride
                    }
                }
                return sum / Float(max(1, rows * spanX))
            }

            func fullResProminence(dx: Int, dy: Int) -> Float {
                let c = fullResCorr(dx: dx, dy: dy)
                let hBg = 0.5 * (fullResCorr(dx: dx - promRing, dy: dy) + fullResCorr(dx: dx + promRing, dy: dy))
                let vBg = 0.5 * (fullResCorr(dx: dx, dy: dy - promRing) + fullResCorr(dx: dx, dy: dy + promRing))
                return c - max(hBg, vBg)
            }

            func refineAtFullRes(_ initVec: (Float, Float)) -> (Float, Float) {
                var vx = initVec.0
                var vy = initVec.1
                var k1Peak: Float = 0

                for k in 1...6 {
                    let tx = vx * Float(k)
                    let ty = vy * Float(k)
                    let cx = Int(round(tx))
                    let cy = Int(round(ty))
                    let overlapW = width - abs(cx)
                    let overlapH = height - abs(cy)
                    if k > 1 {
                        guard overlapW > width / 4 && overlapH > height / 4 else { break }
                        guard Float(overlapW * overlapH) > Float(count) * 0.14 else { break }
                    }
                    let searchR = (k == 1) ? max(2, ds + 1) : 2
                    var bestX = cx, bestY = cy
                    var bestVal: Float = -1e9
                    for oy in -searchR...searchR {
                        for ox in -searchR...searchR {
                            let c = fullResProminence(dx: cx + ox, dy: cy + oy)
                            if c > bestVal {
                                bestVal = c
                                bestX = cx + ox
                                bestY = cy + oy
                            }
                        }
                    }
                    if k == 1 {
                        guard bestVal > 0 else { return initVec }
                        k1Peak = bestVal
                    } else if bestVal < k1Peak * 0.25 {
                        continue
                    }
                    let xm = fullResProminence(dx: bestX - 1, dy: bestY), xp = fullResProminence(dx: bestX + 1, dy: bestY)
                    let ym = fullResProminence(dx: bestX, dy: bestY - 1), yp = fullResProminence(dx: bestX, dy: bestY + 1)
                    let denX = xm - 2 * bestVal + xp, denY = ym - 2 * bestVal + yp
                    let offX = abs(denX) > 1e-6 ? max(-0.5, min(0.5, 0.5 * (xm - xp) / denX)) : 0
                    let offY = abs(denY) > 1e-6 ? max(-0.5, min(0.5, 0.5 * (ym - yp) / denY)) : 0
                    let candX = (Float(bestX) + offX) / Float(k)
                    let candY = (Float(bestY) + offY) / Float(k)
                    if k == 1 || (abs(candX - vx) < 1.2 && abs(candY - vy) < 1.2) {
                        vx = candX
                        vy = candY
                    }
                }
                return (vx, vy)
            }

            struct LatticeTemplate { let cw: Int; let ch: Int; let values: [Float]; let peak: Float }
            var templateSamples: [Float] = []
            func latticeTemplate(_ a: (Float, Float), _ b: (Float, Float)) -> LatticeTemplate? {
                let d = a.0 * b.1 - a.1 * b.0
                guard abs(d) > 200 else { return nil }
                let cw = max(16, min(300, Int(ceil(hypot(a.0, a.1)))))
                let ch = max(16, min(300, Int(ceil(hypot(b.0, b.1)))))
                var loA = Int.max, hiA = Int.min, loB = Int.max, hiB = Int.min
                for corner in [(Float(0), Float(0)), (Float(width), Float(0)), (Float(0), Float(height)), (Float(width), Float(height))] {
                    let ca = (corner.0 * b.1 - corner.1 * b.0) / d
                    let cb = (a.0 * corner.1 - a.1 * corner.0) / d
                    loA = min(loA, Int(floor(ca))); hiA = max(hiA, Int(ceil(ca)))
                    loB = min(loB, Int(floor(cb))); hiB = max(hiB, Int(ceil(cb)))
                }
                guard (hiA - loA + 1) * (hiB - loB + 1) <= 4000 else { return nil }
                var values = [Float](repeating: 0, count: cw * ch)
                var peak: Float = 0
                for v in 0..<ch {
                    let t = (Float(v) + 0.5) / Float(ch)
                    for u in 0..<cw {
                        let sFrac = (Float(u) + 0.5) / Float(cw)
                        templateSamples.removeAll(keepingCapacity: true)
                        for tb in loB...hiB {
                            for ta in loA...hiA {
                                let gx = Int(((Float(ta) + sFrac) * a.0 + (Float(tb) + t) * b.0).rounded())
                                let gy = Int(((Float(ta) + sFrac) * a.1 + (Float(tb) + t) * b.1).rounded())
                                if gx >= 0 && gx < width && gy >= 0 && gy < height {
                                    templateSamples.append(fullResid[gy * width + gx])
                                }
                            }
                        }
                        guard templateSamples.count >= 6 else { continue }
                        templateSamples.sort()
                        let median = templateSamples[templateSamples.count / 2]
                        values[v * cw + u] = median
                        if abs(median) > peak && abs(median) < 70 { peak = abs(median) }
                    }
                }
                return LatticeTemplate(cw: cw, ch: ch, values: values, peak: peak)
            }

            func templateCoverage(_ tpl: LatticeTemplate) -> Float {
                let floorValue = max(min(3.0, minTemplatePeak * 0.6), tpl.peak * 0.25)
                var marked = 0
                for value in tpl.values where abs(value) >= floorValue && abs(value) < 70 { marked += 1 }
                return Float(marked) / Float(max(1, tpl.values.count))
            }

            /// Rejects pure 1D stripes (e.g. uniform horizontal gaps between text lines)
            /// that stay nearly constant along one entire tile axis.
            func isTwoDimensionalMotif(_ tpl: LatticeTemplate) -> Bool {
                let cov = templateCoverage(tpl)
                guard cov > 0.005 && cov < 0.62 else { return false }
                let floorValue = max(min(3.0, minTemplatePeak * 0.6), tpl.peak * 0.35)
                var fullRows = 0
                for v in 0..<tpl.ch {
                    var rowHits = 0
                    let off = v * tpl.cw
                    for u in 0..<tpl.cw where abs(tpl.values[off + u]) >= floorValue { rowHits += 1 }
                    if rowHits * 10 >= tpl.cw * 9 { fullRows += 1 }
                }
                var fullCols = 0
                for u in 0..<tpl.cw {
                    var colHits = 0
                    for v in 0..<tpl.ch where abs(tpl.values[v * tpl.cw + u]) >= floorValue { colHits += 1 }
                    if colHits * 10 >= tpl.ch * 9 { fullCols += 1 }
                }
                return fullRows * 10 < tpl.ch * 4 && fullCols * 10 < tpl.cw * 4
            }

            func tileAgreement(_ tpl: LatticeTemplate, _ a: (Float, Float), _ b: (Float, Float)) -> (share: Float, tiles: Int) {
                let d = a.0 * b.1 - a.1 * b.0
                var support: [(Float, Float, Float)] = []
                let weakest = tpl.peak * 0.4
                let cellStride = max(1, Int(sqrt(Double(tpl.cw * tpl.ch) / 6000.0)))
                var v = 0
                while v < tpl.ch {
                    var u = 0
                    while u < tpl.cw {
                        let value = tpl.values[v * tpl.cw + u]
                        if abs(value) >= weakest && abs(value) < 70 {
                            support.append(((Float(u) + 0.5) / Float(tpl.cw), (Float(v) + 0.5) / Float(tpl.ch), value))
                        }
                        u += cellStride
                    }
                    v += cellStride
                }
                guard support.count >= 24 else { return (0, 0) }
                var loA = Int.max, hiA = Int.min, loB = Int.max, hiB = Int.min
                for corner in [(Float(0), Float(0)), (Float(width), Float(0)), (Float(0), Float(height)), (Float(width), Float(height))] {
                    let ca = (corner.0 * b.1 - corner.1 * b.0) / d
                    let cb = (a.0 * corner.1 - a.1 * corner.0) / d
                    loA = min(loA, Int(floor(ca))); hiA = max(hiA, Int(ceil(ca)))
                    loB = min(loB, Int(floor(cb))); hiB = max(hiB, Int(ceil(cb)))
                }
                var tiles = 0, agreeing = 0
                for tb in loB...hiB {
                    for ta in loA...hiA {
                        var dot: Float = 0, energy: Float = 0
                        var visible = 0
                        for pt in support {
                            let gx = Int(((Float(ta) + pt.0) * a.0 + (Float(tb) + pt.1) * b.0).rounded())
                            let gy = Int(((Float(ta) + pt.0) * a.1 + (Float(tb) + pt.1) * b.1).rounded())
                            guard gx >= 0 && gx < width && gy >= 0 && gy < height else { continue }
                            dot += pt.2 * fullResid[gy * width + gx]
                            energy += pt.2 * pt.2
                            visible += 1
                        }
                        guard visible * 10 >= support.count * 7, energy > 0 else { continue }
                        tiles += 1
                        let presence = dot / energy
                        if presence >= 0.3 && presence <= 2.5 { agreeing += 1 }
                    }
                }
                return (tiles > 0 ? Float(agreeing) / Float(tiles) : 0, tiles)
            }

            func peakProminence(_ x: Float, _ y: Float) -> (Float, Int, Int) {
                let cx = Int(round(x)), cy = Int(round(y))
                var best: Float = -1e9
                var bestX = cx, bestY = cy
                for oy in -1...1 {
                    for ox in -1...1 {
                        let c = fullResProminence(dx: cx + ox, dy: cy + oy)
                        if c > best { best = c; bestX = cx + ox; bestY = cy + oy }
                    }
                }
                return (best, bestX, bestY)
            }

            var chosen: ((Float, Float), (Float, Float))? = nil
            var bestAgreementShare: Float = 0
            var triedCells: [Float] = []
            for candidate in rankedPairs.prefix(32) {
                let (red1, red2) = gaussReduceLattice((candidate.a.subX, candidate.a.subY), (candidate.b.subX, candidate.b.subY))
                var first = refineAtFullRes(refineOnDownsampled(red1))
                var second = refineAtFullRes(refineOnDownsampled(red2))
                let cell = abs(first.0 * second.1 - first.1 * second.0)
                guard cell > 200 else { continue }
                if triedCells.contains(where: { abs($0 - cell) < cell * 0.02 }) { continue }
                triedCells.append(cell)

                densify: for _ in 0..<4 {
                    guard let tpl = latticeTemplate(first, second), tpl.peak >= minTemplatePeak * 0.75 else { break }
                    let coverage = templateCoverage(tpl)
                    guard coverage > 0 else { break }
                    let reference = min(peakProminence(first.0, first.1).0, peakProminence(second.0, second.1).0)
                    guard reference > 0 else { break }
                    let cellArea = abs(first.0 * second.1 - first.1 * second.0)
                    var tested: [(Float, Float)] = []
                    var adopted: ((Float, Float), (Float, Float))? = nil
                    search: for n in 2...4 {
                        for i in 0..<n {
                            for j in 0..<n where i != 0 || j != 0 {
                                let px = (Float(i) * first.0 + Float(j) * second.0) / Float(n)
                                let py = (Float(i) * first.1 + Float(j) * second.1) / Float(n)
                                guard hypot(px, py) >= 24, abs(px) < Float(width) * 0.6, abs(py) < Float(height) * 0.6 else { continue }
                                let (value, bx, by) = peakProminence(px, py)
                                guard value >= reference * 0.3 else { continue }
                                let finer = (Float(bx), Float(by))
                                if tested.contains(where: { hypot($0.0 - finer.0, $0.1 - finer.1) < 2 }) { continue }
                                tested.append(finer)
                                var combos: [(Float, Float)] = []
                                for a in -4...4 {
                                    for b in -4...4 {
                                        for c in -4...4 where a != 0 || b != 0 || c != 0 {
                                            let x = Float(a) * first.0 + Float(b) * second.0 + Float(c) * finer.0
                                            let y = Float(a) * first.1 + Float(b) * second.1 + Float(c) * finer.1
                                            if hypot(x, y) >= 16 { combos.append((x, y)) }
                                        }
                                    }
                                }
                                combos.sort { hypot($0.0, $0.1) < hypot($1.0, $1.1) }
                                guard let shortest = combos.first,
                                      let other = combos.first(where: { abs(shortest.0 * $0.1 - shortest.1 * $0.0) > hypot(shortest.0, shortest.1) * hypot($0.0, $0.1) * 0.35 }) else { continue }
                                let (r1, r2) = gaussReduceLattice(shortest, other)
                                let finerArea = abs(r1.0 * r2.1 - r1.1 * r2.0)
                                guard finerArea > 200, finerArea < cellArea * 0.75 else { continue }
                                let f1 = refineAtFullRes(r1), f2 = refineAtFullRes(r2)
                                guard let finerTpl = latticeTemplate(f1, f2), finerTpl.peak >= max(minTemplatePeak, tpl.peak * 0.5),
                                      isTwoDimensionalMotif(finerTpl) else { continue }
                                let finerCoverage = templateCoverage(finerTpl)
                                let finerAgreement = tileAgreement(finerTpl, f1, f2)
                                if finerCoverage >= coverage * 0.6 && finerAgreement.tiles >= 6 && finerAgreement.share >= 0.6 {
                                    adopted = (f1, f2)
                                    break search
                                }
                            }
                        }
                    }
                    guard let adopted else { break densify }
                    first = adopted.0
                    second = adopted.1
                }

                guard let tpl = latticeTemplate(first, second),
                      tpl.peak >= minTemplatePeak,
                      isTwoDimensionalMotif(tpl) else { continue }
                let agreement = tileAgreement(tpl, first, second)
                if agreement.tiles >= 6 && agreement.share >= 0.6 && agreement.share > bestAgreementShare {
                    bestAgreementShare = agreement.share
                    chosen = (first, second)
                    if bestAgreementShare >= 0.98 { break }
                }
            }
            return chosen
        }

        let usedTextFreePass = useTextFree
        let chosen: ((Float, Float), (Float, Float))
        if useTextFree {
            guard let softChosen = detectLattice(using: softFullResid, minTemplatePeak: 3.0) else {
                return false
            }
            chosen = softChosen
        } else {
            guard let rawChosen = detectLattice(using: rawFullResid, minTemplatePeak: 6.0) else {
                return false
            }
            chosen = rawChosen
        }
        let fullResid = usedTextFreePass ? softFullResid : rawFullResid
        let activeBgLum = usedTextFreePass ? bgLumTextFree : bgLum0
        let minPeakAbs: Float = usedTextFreePass ? 3.0 : 6.0
        var (v1x, v1y) = chosen.0
        var (v2x, v2y) = chosen.1

        var det = v1x * v2y - v1y * v2x
        guard abs(det) > 200 else { return false }

        // Oversample canonical tile (2x) so sharp diagonal glyph edges stay crisp.
        let cellW = max(32, min(520, Int(ceil(hypot(v1x, v1y) * 2.0))))
        let cellH = max(32, min(520, Int(ceil(hypot(v2x, v2y) * 2.0))))
        let cellCount = cellW * cellH

        var minA = Int.max, maxA = Int.min, minB = Int.max, maxB = Int.min
        func updateTileBounds() {
            minA = Int.max; maxA = Int.min; minB = Int.max; maxB = Int.min
            for corner in [(Float(0), Float(0)), (Float(width), Float(0)), (Float(0), Float(height)), (Float(width), Float(height))] {
                let a = (corner.0 * v2y - corner.1 * v2x) / det
                let b = (v1x * corner.1 - v1y * corner.0) / det
                minA = min(minA, Int(floor(a)) - 1); maxA = max(maxA, Int(ceil(a)) + 1)
                minB = min(minB, Int(floor(b)) - 1); maxB = max(maxB, Int(ceil(b)) + 1)
            }
        }
        updateTileBounds()

        func sampleBilinear(_ arr: [Float], x: Float, y: Float) -> Float {
            let x0 = Int(floor(x)), y0 = Int(floor(y))
            let fx = x - Float(x0), fy = y - Float(y0)
            let cx0 = max(0, min(width - 1, x0)), cx1 = max(0, min(width - 1, x0 + 1))
            let cy0 = max(0, min(height - 1, y0)), cy1 = max(0, min(height - 1, y0 + 1))
            let a = arr[cy0 * width + cx0] * (1 - fx) + arr[cy0 * width + cx1] * fx
            let b = arr[cy1 * width + cx0] * (1 - fx) + arr[cy1 * width + cx1] * fx
            return a * (1 - fy) + b * fy
        }

        func sampleTile(_ tile: [Float], s: Float, t: Float) -> Float {
            let fx = s * Float(cellW) - 0.5, fy = t * Float(cellH) - 0.5
            let x0 = Int(floor(fx)), y0 = Int(floor(fy))
            let dx = fx - Float(x0), dy = fy - Float(y0)
            let wx0 = ((x0 % cellW) + cellW) % cellW, wx1 = (wx0 + 1) % cellW
            let wy0 = ((y0 % cellH) + cellH) % cellH, wy1 = (wy0 + 1) % cellH
            let a = tile[wy0 * cellW + wx0] * (1 - dx) + tile[wy0 * cellW + wx1] * dx
            let b = tile[wy1 * cellW + wx0] * (1 - dx) + tile[wy1 * cellW + wx1] * dx
            return a * (1 - dy) + b * dy
        }

        // Step 1: Cross-tile median luminance residual to confirm real periodic watermark & find support.
        var tileLum = [Float](repeating: 0, count: cellCount)
        var buf: [Float] = []
        buf.reserveCapacity(64)
        let tileLumMaxAbs: Float = usedTextFreePass ? 72.0 : 145.0
        func buildTileLum() {
            for i in 0..<cellCount { tileLum[i] = 0 }
            for v in 0..<cellH {
                let t = (Float(v) + 0.5) / Float(cellH)
                for u in 0..<cellW {
                    let s = (Float(u) + 0.5) / Float(cellW)
                    buf.removeAll(keepingCapacity: true)
                    for b in minB...maxB {
                        let fb = Float(b) + t
                        for a in minA...maxA {
                            let fa = Float(a) + s
                            let gx = fa * v1x + fb * v2x, gy = fa * v1y + fb * v2y
                            if gx >= 1 && gx < Float(width - 2) && gy >= 1 && gy < Float(height - 2) {
                                let diff = sampleBilinear(lum, x: gx, y: gy) - sampleBilinear(activeBgLum, x: gx, y: gy)
                                if usedTextFreePass {
                                    let gi = Int(gy.rounded()) * width + Int(gx.rounded())
                                    if textFreeMask[gi] < 0.5 || abs(diff) >= tileLumMaxAbs { continue }
                                }
                                buf.append(diff)
                            }
                        }
                    }
                    if buf.count >= 3 {
                        buf.sort()
                        tileLum[v * cellW + u] = buf[buf.count / 2]
                    }
                }
            }
        }
        buildTileLum()

        var negMax: Float = 0, posMax: Float = 0
        for val in tileLum {
            // Ignore extreme opaque UI rows that may accidentally align with a tile harmonic.
            if val < -negMax && val > -tileLumMaxAbs { negMax = -val }
            if val > posMax && val < tileLumMaxAbs { posMax = val }
        }
        let isLight = posMax > negMax
        let peakAbs = max(negMax, posMax)
        guard peakAbs >= minPeakAbs else { return false }

        // Step 1b: Template-guided subpixel lattice lock.
        // Aligns every individual tile copy directly against the clean canonical
        // watermark template `tileLum` (free of non-repeating UI text/borders) and
        // solves a 2D weighted affine fit for (dv1, dv2), locking lattice vectors
        // to < 0.01px across all tiles even on resized or JPEG-compressed screenshots.
        // The fit is repeated because each pass sharpens the template the next one aligns to.
        // Clip the residual to the watermark's own range first: text and borders are several
        // times stronger than the watermark and would otherwise drag tiles towards themselves.
        var lockResid = fullResid
        let lockLow: Float = isLight ? -peakAbs * 0.3 : -peakAbs * 1.3
        let lockHigh: Float = isLight ? peakAbs * 1.3 : peakAbs * 0.3
        for i in 0..<count { lockResid[i] = max(lockLow, min(lockHigh, lockResid[i])) }
        for _ in 0..<4 {
            var latticeMoved = false
            var tplPts: [(Float, Float, Float)] = []
            let tplThresh = max(3.5, peakAbs * 0.28)
            let stepCell = max(1, Int(sqrt(Double(cellCount) / 320.0)))
            var v = 0
            while v < cellH {
                let t = (Float(v) + 0.5) / Float(cellH)
                var u = 0
                while u < cellW {
                    let val = tileLum[v * cellW + u]
                    if isLight ? (val > tplThresh && val < 145.0) : (val < -tplThresh && val > -145.0) {
                        tplPts.append(((Float(u) + 0.5) / Float(cellW), t, val))
                    }
                    u += stepCell
                }
                v += stepCell
            }
            if tplPts.count > 260 {
                let strideN = max(1, tplPts.count / 240)
                var sampled: [(Float, Float, Float)] = []
                sampled.reserveCapacity(260)
                var idx = 0
                while idx < tplPts.count { sampled.append(tplPts[idx]); idx += strideN }
                tplPts = sampled
            }
            if tplPts.count >= 16 {
                struct TileObs { let a: Double; let b: Double; let dx: Double; let dy: Double; let score: Float }
                var obs: [TileObs] = []
                let minVisible = max(12, tplPts.count * 2 / 3)
                var scoresGrid = [Float](repeating: 0, count: 25)
                var tileGX: [Float] = [], tileGY: [Float] = [], tileVal: [Float] = []
                for b in minB...maxB {
                    for a in minA...maxA {
                        let baseX = Float(a) * v1x + Float(b) * v2x
                        let baseY = Float(a) * v1y + Float(b) * v2y
                        var bestScore: Float = -1e12
                        var bestOx = 0, bestOy = 0
                        // Score every trial offset over the same points. Letting points drop in
                        // and out at the image border skews the peak of edge tiles, and since the
                        // skew flips between opposite borders it shows up as a lattice scale error.
                        tileGX.removeAll(keepingCapacity: true)
                        tileGY.removeAll(keepingCapacity: true)
                        tileVal.removeAll(keepingCapacity: true)
                        for pt in tplPts {
                            let gx = baseX + pt.0 * v1x + pt.1 * v2x
                            let gy = baseY + pt.0 * v1y + pt.1 * v2y
                            if gx >= 3 && gx < Float(width - 4) && gy >= 3 && gy < Float(height - 4) {
                                tileGX.append(gx); tileGY.append(gy); tileVal.append(pt.2)
                            }
                        }
                        let visibleCount = tileGX.count
                        guard visibleCount >= minVisible else { continue }
                        for oy in -2...2 {
                            for ox in -2...2 {
                                var dot: Float = 0
                                for k in 0..<visibleCount {
                                    dot += tileVal[k] * sampleBilinear(lockResid, x: tileGX[k] + Float(ox), y: tileGY[k] + Float(oy))
                                }
                                let sc = dot / Float(visibleCount)
                                scoresGrid[(oy + 2) * 5 + (ox + 2)] = sc
                                if sc > bestScore { bestScore = sc; bestOx = ox; bestOy = oy }
                            }
                        }
                        guard visibleCount >= minVisible, bestScore > 0, abs(bestOx) <= 1, abs(bestOy) <= 1 else { continue }
                        let xm = scoresGrid[(bestOy + 2) * 5 + (bestOx + 1)]
                        let xp = scoresGrid[(bestOy + 2) * 5 + (bestOx + 3)]
                        let ym = scoresGrid[(bestOy + 1) * 5 + (bestOx + 2)]
                        let yp = scoresGrid[(bestOy + 3) * 5 + (bestOx + 2)]
                        let denX = xm - 2 * bestScore + xp
                        let denY = ym - 2 * bestScore + yp
                        let offX = abs(denX) > 1e-6 ? max(-0.5, min(0.5, 0.5 * (xm - xp) / denX)) : 0
                        let offY = abs(denY) > 1e-6 ? max(-0.5, min(0.5, 0.5 * (ym - yp) / denY)) : 0
                        obs.append(TileObs(a: Double(a), b: Double(b), dx: Double(Float(bestOx) + offX), dy: Double(Float(bestOy) + offY), score: bestScore))
                    }
                }
                if obs.count >= 6 {
                    let sortedScores = obs.map(\.score).sorted()
                    let scoreFloor = sortedScores[sortedScores.count / 2] * 0.45
                    let inliers = obs.filter { $0.score >= scoreFloor }

                    func solve3x3(_ list: [TileObs]) -> (Double, Double, Double, Double, Double, Double)? {
                        guard list.count >= 5 else { return nil }
                        var m00 = 0.0, m01 = 0.0, m02 = 0.0, m11 = 0.0, m12 = 0.0, m22 = 0.0
                        var rx0 = 0.0, rx1 = 0.0, rx2 = 0.0, ry0 = 0.0, ry1 = 0.0, ry2 = 0.0
                        for o in list {
                            m00 += 1; m01 += o.a; m02 += o.b
                            m11 += o.a * o.a; m12 += o.a * o.b; m22 += o.b * o.b
                            rx0 += o.dx; rx1 += o.a * o.dx; rx2 += o.b * o.dx
                            ry0 += o.dy; ry1 += o.a * o.dy; ry2 += o.b * o.dy
                        }
                        let d = m00 * (m11 * m22 - m12 * m12)
                              - m01 * (m01 * m22 - m12 * m02)
                              + m02 * (m01 * m12 - m11 * m02)
                        guard abs(d) > 1e-6 else { return nil }
                        func solveRHS(_ r0: Double, _ r1: Double, _ r2: Double) -> (Double, Double, Double) {
                            let d0 = r0 * (m11 * m22 - m12 * m12) - m01 * (r1 * m22 - m12 * r2) + m02 * (r1 * m12 - m11 * r2)
                            let d1 = m00 * (r1 * m22 - m12 * r2) - r0 * (m01 * m22 - m12 * m02) + m02 * (m01 * r2 - r1 * m02)
                            let d2 = m00 * (m11 * r2 - r1 * m12) - m01 * (m01 * r2 - r1 * m02) + r0 * (m01 * m12 - m11 * m02)
                            return (d0 / d, d1 / d, d2 / d)
                        }
                        let (c0x, dv1x, dv2x) = solveRHS(rx0, rx1, rx2)
                        let (c0y, dv1y, dv2y) = solveRHS(ry0, ry1, ry2)
                        return (c0x, dv1x, dv2x, c0y, dv1y, dv2y)
                    }

                    if let fit1 = solve3x3(inliers) {
                        let refined = inliers.filter { o in
                            let ex = o.dx - (fit1.0 + o.a * fit1.1 + o.b * fit1.2)
                            let ey = o.dy - (fit1.3 + o.a * fit1.4 + o.b * fit1.5)
                            return (ex * ex + ey * ey) < 0.20
                        }
                        let fit = solve3x3(refined) ?? fit1
                        if abs(fit.1) < 1.2 && abs(fit.2) < 1.2 && abs(fit.4) < 1.2 && abs(fit.5) < 1.2 {
                            let newV1x = v1x + Float(fit.1), newV1y = v1y + Float(fit.4)
                            let newV2x = v2x + Float(fit.2), newV2y = v2y + Float(fit.5)
                            let newDet = newV1x * newV2y - newV1y * newV2x
                            if abs(newDet) > 200 {
                                latticeMoved = max(abs(fit.1), abs(fit.2), abs(fit.4), abs(fit.5)) > 0.004
                                v1x = newV1x; v1y = newV1y
                                v2x = newV2x; v2y = newV2y
                                det = newDet
                                updateTileBounds()
                                buildTileLum()
                            }
                        }
                    }
                }
            }
            if !latticeMoved { break }
        }

        negMax = 0; posMax = 0
        for val in tileLum {
            if val < -negMax && val > -145.0 { negMax = -val }
            if val > posMax && val < 145.0 { posMax = val }
        }
        let finalPeakAbs = max(negMax, posMax)
        guard finalPeakAbs >= minPeakAbs else { return false }

        // Step 2: Build dilated clean-pixel mask (0 on watermark glyph + 2px margin, 1 elsewhere).
        var tileIsClean = [Float](repeating: 1.0, count: cellCount)
        let supportThresh = max(min(2.5, minPeakAbs * 0.55), min(8.0, finalPeakAbs * 0.12))
        for i in 0..<cellCount {
            let val = tileLum[i]
            if isLight ? (val > supportThresh) : (val < -supportThresh) {
                tileIsClean[i] = 0.0
            }
        }
        var dilatedClean = tileIsClean
        let dilateCells = 4 // ~2 image pixels at 2x oversampling
        for v in 0..<cellH {
            for u in 0..<cellW {
                if tileIsClean[v * cellW + u] < 0.5 {
                    for dy in -dilateCells...dilateCells {
                        let ny = (v + dy + cellH) % cellH
                        for dx in -dilateCells...dilateCells {
                            let nx = (u + dx + cellW) % cellW
                            dilatedClean[ny * cellW + nx] = 0.0
                        }
                    }
                }
            }
        }

        var imgCleanMask = [Float](repeating: 1.0, count: count)
        for y in 0..<height {
            let fy = Float(y)
            for x in 0..<width {
                let fx = Float(x)
                var s = (fx * v2y - fy * v2x) / det; s -= floor(s)
                var t = (v1x * fy - v1y * fx) / det; t -= floor(t)
                imgCleanMask[y * width + x] = sampleTile(dilatedClean, s: s, t: t) > 0.5 ? 1.0 : 0.0
            }
        }

        // Step 3: Unbiased background estimate computed strictly from clean (non-watermark) pixels.
        let bgR = maskedBoxBlur(chR, mask: imgCleanMask, width: width, height: height, radius: blurR)
        let bgG = maskedBoxBlur(chG, mask: imgCleanMask, width: width, height: height, radius: blurR)
        let bgB = maskedBoxBlur(chB, mask: imgCleanMask, width: width, height: height, radius: blurR)

        // Measure clean-pixel background flatness (low std-dev => uniform region without text/edges).
        var lumSq = [Float](repeating: 0, count: count)
        for i in 0..<count { lumSq[i] = lum[i] * lum[i] }
        let bgLumMean = maskedBoxBlur(lum, mask: imgCleanMask, width: width, height: height, radius: blurR)
        let bgLumSqMean = maskedBoxBlur(lumSq, mask: imgCleanMask, width: width, height: height, radius: blurR)
        var bgFlat = [Bool](repeating: false, count: count)
        for i in 0..<count {
            let variance = bgLumSqMean[i] - bgLumMean[i] * bgLumMean[i]
            // Strict flatness (< 3.5 stddev) so subtle UI step edges (e.g. sidebar 243|252)
            // use exact inverse alpha unblending instead of flat-region box clamping.
            bgFlat[i] = variance < 12.25
        }

        // Step 4: Solve exact watermark color W via linear regression I = (1 - a)*B + a*W.
        // Bin samples by background luminance (16 bins) so small colored UI cards/sidebars
        // contribute equally alongside large white/dark areas.
        let coreThresh = finalPeakAbs * 0.65
        var binSumB = [[Double]](repeating: [0, 0, 0], count: 16)
        var binSumI = [[Double]](repeating: [0, 0, 0], count: 16)
        var binCnt = [Double](repeating: 0, count: 16)
        var fallbackSumD = [Double](repeating: 0, count: 3)
        var fallbackSumB = [Double](repeating: 0, count: 3)
        var fallbackN: Double = 0
        for v in 0..<cellH {
            let t = (Float(v) + 0.5) / Float(cellH)
            for u in 0..<cellW {
                let rv = tileLum[v * cellW + u]
                if isLight ? (rv < coreThresh || rv > 145.0) : (rv > -coreThresh || rv < -145.0) { continue }
                let s = (Float(u) + 0.5) / Float(cellW)
                for b in minB...maxB {
                    let fb = Float(b) + t
                    for a in minA...maxA {
                        let fa = Float(a) + s
                        let gx = fa * v1x + fb * v2x, gy = fa * v1y + fb * v2y
                        if gx >= 1 && gx < Float(width - 2) && gy >= 1 && gy < Float(height - 2) {
                            let gi = Int(gy.rounded()) * width + Int(gx.rounded())
                            guard bgFlat[gi] else { continue }
                            let ins = [Double(sampleBilinear(chR, x: gx, y: gy)),
                                       Double(sampleBilinear(chG, x: gx, y: gy)),
                                       Double(sampleBilinear(chB, x: gx, y: gy))]
                            let bgs = [Double(sampleBilinear(bgR, x: gx, y: gy)),
                                       Double(sampleBilinear(bgG, x: gx, y: gy)),
                                       Double(sampleBilinear(bgB, x: gx, y: gy))]
                            let bLum = 0.299 * bgs[0] + 0.587 * bgs[1] + 0.114 * bgs[2]
                            let bin = min(15, max(0, Int(bLum / 16.0)))
                            for c in 0..<3 {
                                binSumB[bin][c] += bgs[c]
                                binSumI[bin][c] += ins[c]
                                fallbackSumD[c] += ins[c] - bgs[c]
                                fallbackSumB[c] += bgs[c]
                            }
                            binCnt[bin] += 1
                            fallbackN += 1
                        }
                    }
                }
            }
        }

        var estW: [Float] = isLight ? [255, 255, 255] : [20, 24, 34]
        var solvedAlpha: Float? = nil
        var regSumB = [Double](repeating: 0, count: 3), regSumI = [Double](repeating: 0, count: 3)
        var regSumBB = [Double](repeating: 0, count: 3), regSumBI = [Double](repeating: 0, count: 3)
        var regW: Double = 0
        for bin in 0..<16 where binCnt[bin] >= 12 {
            let w = sqrt(binCnt[bin])
            for c in 0..<3 {
                let mb = binSumB[bin][c] / binCnt[bin]
                let mi = binSumI[bin][c] / binCnt[bin]
                regSumB[c] += mb * w; regSumI[c] += mi * w
                regSumBB[c] += mb * mb * w; regSumBI[c] += mb * mi * w
            }
            regW += w
        }
        if regW > 1 {
            var slopes: [Double] = []
            let minVarB = 324.0 * regW * regW
            for c in 0..<3 {
                let varB = regW * regSumBB[c] - regSumB[c] * regSumB[c]
                if varB > minVarB {
                    let slope = (regW * regSumBI[c] - regSumB[c] * regSumI[c]) / varB
                    if slope > 0.12 && slope < 0.975 { slopes.append(slope) }
                }
            }
            if !slopes.isEmpty {
                let avgSlope = slopes.reduce(0, +) / Double(slopes.count)
                let estAlpha = max(0.025, min(0.88, 1.0 - avgSlope))
                solvedAlpha = Float(estAlpha)
                for c in 0..<3 {
                    let intercept = (regSumI[c] - avgSlope * regSumB[c]) / regW
                    estW[c] = Float(max(0, min(255, intercept / estAlpha)))
                }
            }
        }
        if solvedAlpha == nil && fallbackN > 20 {
            // Uniform background fallback: estimate chromatic direction from (I - B) so colored
            // watermarks (e.g. red/blue on white) unblend without leaving a tinted ghost.
            let mb = fallbackSumB.map { $0 / fallbackN }
            let md = fallbackSumD.map { $0 / fallbackN }
            var tCube = Double.greatestFiniteMagnitude
            for c in 0..<3 {
                if md[c] < -1.0 { tCube = min(tCube, (0.0 - mb[c]) / md[c]) }
                else if md[c] > 1.0 { tCube = min(tCube, (255.0 - mb[c]) / md[c]) }
            }
            if tCube.isFinite && tCube >= 1.1 && tCube <= 25.0 {
                for c in 0..<3 {
                    estW[c] = Float(max(0.0, min(255.0, mb[c] + md[c] * tCube)))
                }
            }
        }

        // Step 4b: Exact refit of opacity and colour. A fully covered pixel sitting on a
        // perfectly uniform background gives one exact (background, blended) colour pair,
        // and pairs taken over different backgrounds pin down both unknowns of
        // `I = (1 - a) * B + a * W`. The binned estimate above mixes in half-covered edge
        // pixels and backgrounds averaged over nearby text, which is enough to leave dark
        // text a few levels off after unblending.
        var exactAlpha: Float? = nil
        do {
            var candidates: [Int] = []
            let deepCore = finalPeakAbs * 0.8
            for flatRange in [2, 6] {
                candidates.removeAll(keepingCapacity: true)
                for y in 1..<(height - 1) {
                    let fy = Float(y)
                    for x in 1..<(width - 1) {
                        let idx = y * width + x
                        guard imgCleanMask[idx] < 0.5 else { continue }
                        let fx = Float(x)
                        var s = (fx * v2y - fy * v2x) / det; s -= floor(s)
                        var t = (v1x * fy - v1y * fx) / det; t -= floor(t)
                        let lumShift = sampleTile(tileLum, s: s, t: t)
                        guard isLight ? lumShift >= deepCore : lumShift <= -deepCore else { continue }
                        var lo = [Int](repeating: 255, count: 3), hi = [Int](repeating: 0, count: 3)
                        for dy in -1...1 {
                            for dx in -1...1 {
                                let b = (idx + dy * width + dx) * 4
                                for c in 0..<3 {
                                    let v = Int(rgba[b + c])
                                    if v < lo[c] { lo[c] = v }
                                    if v > hi[c] { hi[c] = v }
                                }
                            }
                        }
                        if hi[0] - lo[0] <= flatRange && hi[1] - lo[1] <= flatRange && hi[2] - lo[2] <= flatRange {
                            candidates.append(idx)
                        }
                    }
                }
                if candidates.count >= 300 { break }
            }

            // One cluster per background colour, so a large white area cannot outvote a card.
            var clusters: [Int: (n: Double, b: [Double], i: [Double])] = [:]
            let window = 10
            let stride = max(1, candidates.count / 6000)
            var histograms = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
            var k = 0
            while k < candidates.count {
                let idx = candidates[k]
                k += stride
                let x = idx % width, y = idx / width
                for c in 0..<3 { for v in 0..<256 { histograms[c][v] = 0 } }
                var cleanCount = 0
                for ny in max(0, y - window)...min(height - 1, y + window) {
                    for nx in max(0, x - window)...min(width - 1, x + window) {
                        let n = ny * width + nx
                        guard imgCleanMask[n] > 0.5 else { continue }
                        let b = n * 4
                        histograms[0][Int(rgba[b])] += 1
                        histograms[1][Int(rgba[b + 1])] += 1
                        histograms[2][Int(rgba[b + 2])] += 1
                        cleanCount += 1
                    }
                }
                guard cleanCount >= 40 else { continue }
                var median = [Int](repeating: 0, count: 3)
                var uniform = true
                for c in 0..<3 {
                    var seen = 0
                    for v in 0..<256 {
                        seen += histograms[c][v]
                        if seen * 2 > cleanCount { median[c] = v; break }
                    }
                    var near = 0
                    for v in max(0, median[c] - 2)...min(255, median[c] + 2) { near += histograms[c][v] }
                    if near * 10 < cleanCount * 8 { uniform = false; break }
                }
                guard uniform else { continue }
                let key = (median[0] >> 2) << 12 | (median[1] >> 2) << 6 | (median[2] >> 2)
                var entry = clusters[key] ?? (0, [0, 0, 0], [0, 0, 0])
                entry.n += 1
                for c in 0..<3 {
                    entry.b[c] += Double(median[c])
                    entry.i[c] += Double(rgba[idx * 4 + c])
                }
                clusters[key] = entry
            }

            var points = clusters.values.filter { $0.n >= 6 }.map { entry in
                (w: sqrt(entry.n), b: entry.b.map { $0 / entry.n }, i: entry.i.map { $0 / entry.n })
            }
            for _ in 0..<2 {
                guard points.count >= 2 else { break }
                let weight = points.reduce(0.0) { $0 + $1.w }
                var meanB = [0.0, 0.0, 0.0], meanI = [0.0, 0.0, 0.0]
                for pt in points {
                    for c in 0..<3 { meanB[c] += pt.w * pt.b[c]; meanI[c] += pt.w * pt.i[c] }
                }
                for c in 0..<3 { meanB[c] /= weight; meanI[c] /= weight }
                var covariance = 0.0, variance = 0.0
                for pt in points {
                    for c in 0..<3 {
                        covariance += pt.w * (pt.b[c] - meanB[c]) * (pt.i[c] - meanI[c])
                        variance += pt.w * (pt.b[c] - meanB[c]) * (pt.b[c] - meanB[c])
                    }
                }
                // Needs backgrounds that really differ; otherwise the two unknowns trade off.
                guard variance / weight >= 60.0 else { break }
                let slope = covariance / variance
                let alpha = 1.0 - slope
                guard alpha > 0.025 && alpha < 0.92 else { break }
                let colour = (0..<3).map { (meanI[$0] - slope * meanB[$0]) / alpha }
                guard colour.allSatisfy({ $0 > -20 && $0 < 275 }) else { break }
                exactAlpha = Float(alpha)
                solvedAlpha = Float(alpha)
                estW = colour.map { Float(max(0, min(255, $0))) }
                let inliers = points.filter { pt in
                    (0..<3).allSatisfy { abs(pt.i[$0] - (slope * pt.b[$0] + alpha * colour[$0])) <= 3.0 }
                }
                if inliers.count == points.count { break }
                points = inliers
            }
        }

        // Step 5: Recover exact per-pixel alpha matte on the canonical tile using unbiased bg.
        let maxTileAlpha: Float = solvedAlpha.map { min(0.86, max(0.55, $0 * 1.6 + 0.12)) } ?? 0.86
        var tileAlpha = [Float](repeating: 0, count: cellCount)
        for v in 0..<cellH {
            let t = (Float(v) + 0.5) / Float(cellH)
            for u in 0..<cellW {
                let s = (Float(u) + 0.5) / Float(cellW)
                buf.removeAll(keepingCapacity: true)
                for b in minB...maxB {
                    let fb = Float(b) + t
                    for a in minA...maxA {
                        let fa = Float(a) + s
                        let gx = fa * v1x + fb * v2x, gy = fa * v1y + fb * v2y
                        if gx >= 1 && gx < Float(width - 2) && gy >= 1 && gy < Float(height - 2) {
                            let gi = Int(gy.rounded()) * width + Int(gx.rounded())
                            if !bgFlat[gi] { continue }
                            let ir = sampleBilinear(chR, x: gx, y: gy)
                            let ig = sampleBilinear(chG, x: gx, y: gy)
                            let ib = sampleBilinear(chB, x: gx, y: gy)
                            let br = sampleBilinear(bgR, x: gx, y: gy)
                            let bg = sampleBilinear(bgG, x: gx, y: gy)
                            let bb = sampleBilinear(bgB, x: gx, y: gy)
                            let ur = estW[0] - br, ug = estW[1] - bg, ub = estW[2] - bb
                            let uSq = ur * ur + ug * ug + ub * ub
                            if uSq > 400.0 {
                                buf.append(((ir - br) * ur + (ig - bg) * ug + (ib - bb) * ub) / uSq)
                            }
                        }
                    }
                }
                if buf.count >= 3 {
                    buf.sort()
                    let med = buf[buf.count / 2]
                    tileAlpha[v * cellW + u] = (med >= 0.012 && med <= maxTileAlpha) ? min(0.90, med) : 0
                } else {
                    // Fallback if every copy of this tile cell overlapped a busy region.
                    buf.removeAll(keepingCapacity: true)
                    for b in minB...maxB {
                        let fb = Float(b) + t
                        for a in minA...maxA {
                            let fa = Float(a) + s
                            let gx = fa * v1x + fb * v2x, gy = fa * v1y + fb * v2y
                            if gx >= 1 && gx < Float(width - 2) && gy >= 1 && gy < Float(height - 2) {
                                let ir = sampleBilinear(chR, x: gx, y: gy)
                                let ig = sampleBilinear(chG, x: gx, y: gy)
                                let ib = sampleBilinear(chB, x: gx, y: gy)
                                let br = sampleBilinear(bgR, x: gx, y: gy)
                                let bg = sampleBilinear(bgG, x: gx, y: gy)
                                let bb = sampleBilinear(bgB, x: gx, y: gy)
                                let ur = estW[0] - br, ug = estW[1] - bg, ub = estW[2] - bb
                                let uSq = ur * ur + ug * ug + ub * ub
                                if uSq > 400.0 {
                                    buf.append(((ir - br) * ur + (ig - bg) * ug + (ib - bb) * ub) / uSq)
                                }
                            }
                        }
                    }
                    if buf.count >= 3 {
                        buf.sort()
                        let med = buf[buf.count / 2]
                        tileAlpha[v * cellW + u] = (med >= 0.012 && med <= maxTileAlpha) ? min(0.90, med) : 0
                    }
                }
            }
        }

        // Step 6: First-pass unblend of a full image copy, used only to measure what the
        // tile matte still leaves behind on every tile.
        var pass1R = chR, pass1G = chG, pass1B = chB
        for y in 0..<height {
            let fy = Float(y)
            let row = y * width
            for x in 0..<width {
                let idx = row + x
                guard imgCleanMask[idx] < 0.5 else { continue }
                let fx = Float(x)
                var s = (fx * v2y - fy * v2x) / det; s -= floor(s)
                var t = (v1x * fy - v1y * fx) / det; t -= floor(t)
                let al = sampleTile(tileAlpha, s: s, t: t)
                guard al > 0.006 else { continue }
                let inv = 1.0 / max(0.08, 1.0 - al)
                pass1R[idx] = min(255, max(0, (chR[idx] - al * estW[0]) * inv))
                pass1G[idx] = min(255, max(0, (chG[idx] - al * estW[1]) * inv))
                pass1B[idx] = min(255, max(0, (chB[idx] - al * estW[2]) * inv))
            }
        }

        // Step 6b: Cross-tile iterative residual deconvolution of `tileAlpha`.
        // Any double-bilinear edge softening or systematic thin-stroke under-subtraction
        // repeats identically on every tile while real text/icons cancel via median.
        var refinedTileAlpha = tileAlpha
        for v in 0..<cellH {
            let t = (Float(v) + 0.5) / Float(cellH)
            for u in 0..<cellW {
                let cellIdx = v * cellW + u
                guard dilatedClean[cellIdx] < 0.5 else { continue }
                let s = (Float(u) + 0.5) / Float(cellW)
                buf.removeAll(keepingCapacity: true)
                for b in minB...maxB {
                    let fb = Float(b) + t
                    for a in minA...maxA {
                        let fa = Float(a) + s
                        let gx = fa * v1x + fb * v2x, gy = fa * v1y + fb * v2y
                        if gx >= 1 && gx < Float(width - 2) && gy >= 1 && gy < Float(height - 2) {
                            let gi = Int(gy.rounded()) * width + Int(gx.rounded())
                            if !bgFlat[gi] { continue }
                            let pr = sampleBilinear(pass1R, x: gx, y: gy)
                            let pg = sampleBilinear(pass1G, x: gx, y: gy)
                            let pb = sampleBilinear(pass1B, x: gx, y: gy)
                            let br = sampleBilinear(bgR, x: gx, y: gy)
                            let bg = sampleBilinear(bgG, x: gx, y: gy)
                            let bb = sampleBilinear(bgB, x: gx, y: gy)
                            let ur = estW[0] - br, ug = estW[1] - bg, ub = estW[2] - bb
                            let uSq = ur * ur + ug * ug + ub * ub
                            if uSq > 400.0 {
                                buf.append(((pr - br) * ur + (pg - bg) * ug + (pb - bb) * ub) / uSq)
                            }
                        }
                    }
                }
                if buf.count >= 3 {
                    buf.sort()
                    let delta = buf[buf.count / 2]
                    let cur = tileAlpha[cellIdx]
                    let updated = cur + delta * max(0.25, 1.0 - cur)
                    refinedTileAlpha[cellIdx] = (updated >= 0.008 && updated <= maxTileAlpha) ? min(0.90, updated) : 0
                }
            }
        }

        // Step 6c: Super-resolve the matte. Every watermark pixel on a flat background is a
        // direct opacity reading taken at its own sub-pixel offset inside the tile. Back-
        // projecting those readings sharpens the tile beyond what bilinear sampling gives,
        // so the opacity predicted for pixels over text and lines is accurate too.
        var matte = refinedTileAlpha
        let subOffsets: [Float] = [-0.375, -0.125, 0.125, 0.375]
        let subCount = subOffsets.count * subOffsets.count
        func matteCells(px: Float, py: Float, into cells: inout [Int]) {
            var k = 0
            for oy in subOffsets {
                let fy = py + oy
                for ox in subOffsets {
                    let fx = px + ox
                    var s = (fx * v2y - fy * v2x) / det; s -= floor(s)
                    var t = (v1x * fy - v1y * fx) / det; t -= floor(t)
                    cells[k] = min(cellH - 1, Int(t * Float(cellH))) * cellW + min(cellW - 1, Int(s * Float(cellW)))
                    k += 1
                }
            }
        }
        var probeCells = [Int](repeating: 0, count: subCount)
        func matteValue(px: Float, py: Float) -> Float {
            matteCells(px: px, py: py, into: &probeCells)
            var sum: Float = 0
            for c in probeCells { sum += matte[c] }
            return sum / Float(subCount)
        }

        var readings: [(Int, Float)] = []
        var readingHist = [Int](repeating: 0, count: 200)
        for idx in 0..<count where imgCleanMask[idx] < 0.5 && bgFlat[idx] {
            let br = bgR[idx], bg = bgG[idx], bb = bgB[idx]
            let ur = estW[0] - br, ug = estW[1] - bg, ub = estW[2] - bb
            let uSq = ur * ur + ug * ug + ub * ub
            guard uSq > 400.0 else { continue }
            let a = ((chR[idx] - br) * ur + (chG[idx] - bg) * ug + (chB[idx] - bb) * ub) / uSq
            guard a > -0.08 && a < 0.95 else { continue }
            readings.append((idx, a))
            if a > 0.02 { readingHist[min(199, Int(a / 0.005))] += 1 }
        }

        var maxRefined: Float = 0
        for al in refinedTileAlpha where al > maxRefined { maxRefined = al }
        guard maxRefined > 0.02 else { return false }
        var plateauValues: [Float] = []
        for al in refinedTileAlpha where al > maxRefined * 0.6 { plateauValues.append(al) }
        plateauValues.sort()
        var peakAlpha = min(0.9, plateauValues[plateauValues.count / 2])

        // Fully covered pixels all read the same opacity, so they form a sharp spike.
        // Also track a 5-bin (±0.0125) spike so JPEG-compressed watermarks with mild
        // DCT quantization spread still pass once a 2D periodic lattice is verified.
        var spikeBin = 0, spikeCount = 0, wideSpikeCount = 0, readingTotal = 0
        for b in 0..<200 {
            readingTotal += readingHist[b]
            let c = readingHist[b] + (b > 0 ? readingHist[b - 1] : 0) + (b < 199 ? readingHist[b + 1] : 0)
            if c > spikeCount { spikeCount = c; spikeBin = b }
            var wc = 0
            for k in max(0, b - 2)...min(199, b + 2) { wc += readingHist[k] }
            if wc > wideSpikeCount { wideSpikeCount = wc }
        }
        if readingTotal > 200 && spikeCount * 8 > readingTotal {
            let centre = (Float(spikeBin) + 0.5) * 0.005
            var sum: Float = 0, n: Float = 0
            for (_, a) in readings where abs(a - centre) <= 0.0125 { sum += a; n += 1 }
            if n > 0 && sum / n > peakAlpha * 0.7 && sum / n < peakAlpha * 1.4 { peakAlpha = min(0.9, sum / n) }
        }
        // A real mark has one opacity, so most covered pixels read the same value. Layout that
        // merely repeats gives a spread of readings; inverting that would repaint the page.
        let spikeShare = readingTotal > 0 ? Float(spikeCount) / Float(readingTotal) : 0
        let wideSpikeShare = readingTotal > 0 ? Float(wideSpikeCount) / Float(readingTotal) : 0
        let minAcceptedPeakAlpha: Float = usedTextFreePass ? 0.032 : 0.06
        let hasValidSpike = spikeShare >= 0.28 || (usedTextFreePass && wideSpikeShare >= 0.26)
        guard readingTotal >= 320, hasValidSpike, peakAlpha >= minAcceptedPeakAlpha, peakAlpha <= 0.9 else { return false }
        // Readings use a background averaged over a window, which sparse text nearby drags
        // down by a level or two. Rescale them so the spike sits on the exact opacity.
        if let exactAlpha, peakAlpha > 0.01 {
            let scale = exactAlpha / peakAlpha
            if scale > 0.85 && scale < 1.18 {
                for k in 0..<readings.count { readings[k].1 *= scale }
                for c in 0..<cellCount { matte[c] *= scale }
                peakAlpha = exactAlpha
            }
        }

        if readings.count > 200 {
            let cap = min(0.92, peakAlpha * 1.04)
            var acc = [Float](repeating: 0, count: cellCount)
            var wgt = [Float](repeating: 0, count: cellCount)
            var cells = [Int](repeating: 0, count: subCount)
            func backProject(iterations: Int) {
                for _ in 0..<iterations {
                    for c in 0..<cellCount { acc[c] = 0; wgt[c] = 0 }
                    for (idx, a) in readings {
                        matteCells(px: Float(idx % width), py: Float(idx / width), into: &cells)
                        var pred: Float = 0
                        for c in cells { pred += matte[c] }
                        pred /= Float(subCount)
                        let r = max(-0.25, min(0.25, a - pred))
                        for c in cells { acc[c] += r; wgt[c] += 1 }
                    }
                    for c in 0..<cellCount where wgt[c] > 0 {
                        matte[c] = min(cap, max(0, matte[c] + acc[c] / wgt[c]))
                    }
                }
            }
            backProject(iterations: 4)

            // Step 6d: Polish the lattice against the readings. Text and borders pull the
            // luminance-based lock off by a few hundredths of a pixel per tile, which adds
            // up to most of a pixel across the image. The readings are taken on flat
            // backgrounds only, so a least-squares fit of a small linear drift (where the
            // sharpened matte must move to explain them) is free of that pull.
            let readingStride = max(1, readings.count / 40_000)
            for _ in 0..<4 {
                var jtj = [Double](repeating: 0, count: 36)
                var jtr = [Double](repeating: 0, count: 6)
                var used = 0
                var k = 0
                while k < readings.count {
                    let (idx, a) = readings[k]
                    k += readingStride
                    let px = Float(idx % width), py = Float(idx / width)
                    let gx = matteValue(px: px + 0.5, py: py) - matteValue(px: px - 0.5, py: py)
                    let gy = matteValue(px: px, py: py + 0.5) - matteValue(px: px, py: py - 0.5)
                    guard abs(gx) + abs(gy) > 0.01 else { continue }
                    let r = a - matteValue(px: px, py: py)
                    guard abs(r) < peakAlpha * 0.6 else { continue }
                    let xn = Double(px) / 1000.0, yn = Double(py) / 1000.0
                    let j: [Double] = [Double(gx) * xn, Double(gx) * yn, Double(gy) * xn, Double(gy) * yn, Double(gx), Double(gy)]
                    for m in 0..<6 {
                        jtr[m] -= j[m] * Double(r)
                        for n in 0..<6 { jtj[m * 6 + n] += j[m] * j[n] }
                    }
                    used += 1
                }
                guard used > 400 else { break }
                // Solve the 6x6 normal equations by Gaussian elimination with pivoting.
                var solvable = true
                for col in 0..<6 {
                    var pivot = col
                    for row in (col + 1)..<6 where abs(jtj[row * 6 + col]) > abs(jtj[pivot * 6 + col]) { pivot = row }
                    if abs(jtj[pivot * 6 + col]) < 1e-9 { solvable = false; break }
                    if pivot != col {
                        for n in 0..<6 { jtj.swapAt(col * 6 + n, pivot * 6 + n) }
                        jtr.swapAt(col, pivot)
                    }
                    for row in 0..<6 where row != col {
                        let f = jtj[row * 6 + col] / jtj[col * 6 + col]
                        if f == 0 { continue }
                        for n in 0..<6 { jtj[row * 6 + n] -= f * jtj[col * 6 + n] }
                        jtr[row] -= f * jtr[col]
                    }
                }
                guard solvable else { break }
                let d11 = Float(jtr[0] / jtj[0] / 1000.0), d12 = Float(jtr[1] / jtj[7] / 1000.0)
                let d21 = Float(jtr[2] / jtj[14] / 1000.0), d22 = Float(jtr[3] / jtj[21] / 1000.0)
                let c1 = Float(jtr[4] / jtj[28]), c2 = Float(jtr[5] / jtj[35])
                guard max(abs(d11), abs(d12), abs(d21), abs(d22)) < 0.004, max(abs(c1), abs(c2)) < 1.5 else { break }

                let oldV1x = v1x, oldV1y = v1y, oldV2x = v2x, oldV2y = v2y, oldDet = det
                let newV1x = v1x + d11 * v1x + d12 * v1y, newV1y = v1y + d21 * v1x + d22 * v1y
                let newV2x = v2x + d11 * v2x + d12 * v2y, newV2y = v2y + d21 * v2x + d22 * v2y
                let newDet = newV1x * newV2y - newV1y * newV2x
                guard abs(newDet) > 200 else { break }

                // Carry the matte over to the new lattice through the tile nearest the centre.
                let midX = Float(width) / 2, midY = Float(height) / 2
                let anchorA = floor((midX * newV2y - midY * newV2x) / newDet)
                let anchorB = floor((newV1x * midY - newV1y * midX) / newDet)
                var moved = [Float](repeating: 0, count: cellCount)
                for v in 0..<cellH {
                    let tb = anchorB + (Float(v) + 0.5) / Float(cellH)
                    for u in 0..<cellW {
                        let sa = anchorA + (Float(u) + 0.5) / Float(cellW)
                        let nx = sa * newV1x + tb * newV2x, ny = sa * newV1y + tb * newV2y
                        let ox = nx - (d11 * nx + d12 * ny) - c1
                        let oy = ny - (d21 * nx + d22 * ny) - c2
                        var s = (ox * oldV2y - oy * oldV2x) / oldDet; s -= floor(s)
                        var t = (oldV1x * oy - oldV1y * ox) / oldDet; t -= floor(t)
                        moved[v * cellW + u] = matte[min(cellH - 1, Int(t * Float(cellH))) * cellW + min(cellW - 1, Int(s * Float(cellW)))]
                    }
                }
                v1x = newV1x; v1y = newV1y; v2x = newV2x; v2y = newV2y; det = newDet
                matte = moved
                backProject(iterations: 3)
                let drift = max(abs(d11), abs(d12), abs(d21), abs(d22)) * Float(max(width, height))
                if drift < 0.02 && max(abs(c1), abs(c2)) < 0.02 { break }
            }
            backProject(iterations: 4)
        }

        // Step 7: Split the footprint into a fully covered core and an anti-aliased rim.
        // Core pixels are inverted exactly, so lines and text under the watermark come
        // back untouched; rim pixels are solved against their already-known neighbours.
        var alphaImage = [Float](repeating: 0, count: count)
        var footprint = [Bool](repeating: false, count: count)
        var coreCandidate = [Bool](repeating: false, count: count)
        for idx in 0..<count where imgCleanMask[idx] < 0.5 {
            let al = matteValue(px: Float(idx % width), py: Float(idx / width))
            footprint[idx] = true
            alphaImage[idx] = min(al, peakAlpha)
            coreCandidate[idx] = al >= peakAlpha * 0.975
        }

        var editable = [Bool](repeating: false, count: count)
        for idx in maskedIndices { editable[idx] = true }

        var coreMask = [Bool](repeating: false, count: count)
        var rimMask = [Bool](repeating: false, count: count)
        var ringPrior = [Float](repeating: 0, count: count)
        var ringLow = [Float](repeating: 0, count: count)
        var ringHigh = [Float](repeating: 0, count: count)
        let span = peakAlpha * 0.5
        for y in 0..<height {
            let row = y * width
            for x in 0..<width {
                let idx = row + x
                guard footprint[idx] else { continue }
                var inner = coreCandidate[idx] && x > 0 && y > 0 && x < width - 1 && y < height - 1
                if inner {
                    for dy in -1...1 where inner {
                        for dx in -1...1 where !coreCandidate[idx + dy * width + dx] {
                            inner = false
                            break
                        }
                    }
                }
                if inner {
                    coreMask[idx] = true
                } else {
                    let al = alphaImage[idx]
                    rimMask[idx] = true
                    ringPrior[idx] = al
                    ringLow[idx] = max(0, al - span)
                    ringHigh[idx] = min(peakAlpha, al + span)
                }
            }
        }

        // Step 7b: Calibrate the opacity against the whole colour range. Uniform backgrounds
        // in a screenshot are usually all light, so the fit above only pins the blend near
        // white and dark text is left to extrapolation: 0.01 of opacity is ~3 levels there.
        // A tiled watermark covers a fair sample of the image, so the colours under its core
        // are the clean colours pushed through the same blend. Sliding the clean histogram
        // along `I = k * B + m` until it lines up with the core histogram (the text colour is
        // a sharp spike in both) gives the slope directly.
        var finalAlpha = peakAlpha
        var finalW = estW
        do {
            var cleanHist = [[Float]](repeating: [Float](repeating: 0, count: 256), count: 3)
            var coreHist = [[Float]](repeating: [Float](repeating: 0, count: 256), count: 3)
            var cleanTotal: Float = 0, coreTotal: Float = 0
            for idx in 0..<count {
                let b = idx * 4
                if coreMask[idx] {
                    for c in 0..<3 { coreHist[c][Int(rgba[b + c])] += 1 }
                    coreTotal += 1
                } else if imgCleanMask[idx] > 0.5 {
                    for c in 0..<3 { cleanHist[c][Int(rgba[b + c])] += 1 }
                    cleanTotal += 1
                }
            }
            if coreTotal >= 3000 && cleanTotal >= 3000 {
                // Anchor on the most common clean colour, where the current model is exact.
                var anchorB = [Float](repeating: 0, count: 3), anchorI = [Float](repeating: 0, count: 3)
                var offAnchor: Float = 0
                for c in 0..<3 {
                    var best = 0
                    for v in 1..<256 where cleanHist[c][v] > cleanHist[c][best] { best = v }
                    anchorB[c] = Float(best)
                    anchorI[c] = (1 - peakAlpha) * Float(best) + peakAlpha * estW[c]
                    for v in 0..<256 where abs(v - best) >= 25 { offAnchor += cleanHist[c][v] }
                }
                if offAnchor / (cleanTotal * 3) > 0.01 {
                    // Keep only the spikes (solid text and fill colours). Photos and gradients
                    // spread smoothly over the range and would line up at any slope. Square
                    // roots then keep one large fill from drowning out the text spike.
                    func spikes(_ hist: [Float], _ total: Float, soften: Bool) -> [Float] {
                        var out = [Float](repeating: 0, count: 256)
                        for v in 0..<256 {
                            var around: Float = 0, n: Float = 0
                            for k in max(0, v - 7)...min(255, v + 7) { around += hist[k]; n += 1 }
                            var value = hist[v]
                            if soften {
                                value = (hist[max(0, v - 1)] + 2 * hist[v] + hist[min(255, v + 1)]) / 4
                            }
                            out[v] = sqrt(max(0, value - around / n) / total)
                        }
                        return out
                    }
                    var cleanRoot = cleanHist, coreRoot = coreHist
                    for c in 0..<3 {
                        cleanRoot[c] = spikes(cleanHist[c], cleanTotal, soften: false)
                        coreRoot[c] = spikes(coreHist[c], coreTotal, soften: true)
                    }
                    func alignment(_ slope: Float) -> Float {
                        var score: Float = 0
                        for c in 0..<3 {
                            let offset = anchorI[c] - slope * anchorB[c]
                            for v in 0..<256 where abs(Float(v) - anchorB[c]) >= 25 {
                                let target = slope * Float(v) + offset
                                guard target >= 0 && target <= 255 else { continue }
                                let t0 = Int(target), f = target - Float(t0)
                                let sample = coreRoot[c][t0] * (1 - f) + coreRoot[c][min(255, t0 + 1)] * f
                                score += cleanRoot[c][v] * sample
                            }
                        }
                        return score
                    }
                    let current = 1 - peakAlpha
                    let lowest = max(0.08, current - 0.04), highest = min(0.97, current + 0.04)
                    var bestSlope = current, bestScore: Float = 0
                    var scoreSum: Float = 0, scoreCount: Float = 0
                    var slope = lowest
                    while slope <= highest {
                        let score = alignment(slope)
                        scoreSum += score; scoreCount += 1
                        if score > bestScore { bestScore = score; bestSlope = slope }
                        slope += 0.001
                    }
                    // Only a clear peak inside the search range counts as a measurement.
                    let distinct = bestScore > 0 && bestScore > 1.25 * scoreSum / max(1, scoreCount)
                        && bestSlope > lowest + 0.004 && bestSlope < highest - 0.004
                    let alpha = 1 - bestSlope
                    if distinct && alpha > 0.025 && alpha < 0.92 {
                        let colour = (0..<3).map { (anchorI[$0] - bestSlope * anchorB[$0]) / alpha }
                        if colour.allSatisfy({ $0 > -25 && $0 < 280 }) {
                            finalAlpha = alpha
                            finalW = colour.map { max(0, min(255, $0)) }
                        }
                    }
                }
            }
        }
        if finalAlpha != peakAlpha {
            // Keep the rim's expected opacity in step with the recalibrated peak.
            let scale = finalAlpha / peakAlpha
            for idx in 0..<count where rimMask[idx] {
                ringPrior[idx] *= scale
                ringLow[idx] *= scale
                ringHigh[idx] = min(finalAlpha, ringHigh[idx] * scale)
            }
        }

        // Compression noise on clean flat areas decides how far a restored pixel may sit
        // from its background before it counts as real content.
        var noiseSum: Float = 0
        var noiseCount: Float = 0
        var step = max(1, count / 60_000)
        if step % width == 0 { step += 1 }
        var probe = 0
        while probe < count {
            if imgCleanMask[probe] > 0.5 && bgFlat[probe] {
                let d = abs(chR[probe] - bgR[probe]) + abs(chG[probe] - bgG[probe]) + abs(chB[probe] - bgB[probe])
                if d < 24 {
                    noiseSum += d / 3
                    noiseCount += 1
                }
            }
            probe += step
        }
        let noise = noiseCount > 50 ? noiseSum / noiseCount : 0

        restoreConstantAlphaWatermark(
            rgba: &rgba,
            width: width,
            height: height,
            editable: editable,
            core: coreMask,
            ring: rimMask,
            ringPrior: ringPrior,
            ringLow: ringLow,
            ringHigh: ringHigh,
            alpha: finalAlpha,
            watermark: (finalW[0], finalW[1], finalW[2]),
            background: (bgR, bgG, bgB),
            backgroundIsFlat: bgFlat,
            snapTolerance: noise < 0.35 ? 2.5 : min(14.0, 3.5 + noise * 3.0)
        )
        return true
    }

    // MARK: - Constant-Alpha Watermark Restoration

    /// Undoes `I = (1 - a) * B + a * W` for a watermark with one colour and one peak opacity.
    /// - `core`: pixels covered at the peak opacity. They are inverted exactly, which keeps
    ///   whatever was underneath (text, separators, photos) intact.
    /// - `ring`: anti-aliased rim pixels whose opacity is only roughly known. Each is solved
    ///   for the opacity that makes it agree with an already-known neighbour, working inward
    ///   from clean pixels and outward from the restored core.
    private static func restoreConstantAlphaWatermark(
        rgba: inout [UInt8],
        width: Int,
        height: Int,
        editable: [Bool],
        core: [Bool],
        ring: [Bool],
        ringPrior: [Float],
        ringLow: [Float],
        ringHigh: [Float],
        alpha: Float,
        watermark: (Float, Float, Float),
        background: ([Float], [Float], [Float])?,
        backgroundIsFlat: [Bool]?,
        snapTolerance: Float
    ) {
        let count = width * height
        var outR = [Float](repeating: 0, count: count)
        var outG = [Float](repeating: 0, count: count)
        var outB = [Float](repeating: 0, count: count)
        var known = [Bool](repeating: true, count: count)
        var pending: [Int] = []
        let wr = watermark.0, wg = watermark.1, wb = watermark.2
        let coreInv = 1.0 / max(0.08, 1.0 - alpha)
        for i in 0..<count {
            let b = i * 4
            let r = Float(rgba[b]), g = Float(rgba[b + 1]), bl = Float(rgba[b + 2])
            if core[i] {
                if editable[i] {
                    outR[i] = min(255, max(0, (r - alpha * wr) * coreInv))
                    outG[i] = min(255, max(0, (g - alpha * wg) * coreInv))
                    outB[i] = min(255, max(0, (bl - alpha * wb) * coreInv))
                } else {
                    outR[i] = r; outG[i] = g; outB[i] = bl
                    known[i] = false
                }
            } else {
                outR[i] = r; outG[i] = g; outB[i] = bl
                if ring[i] {
                    known[i] = false
                    if editable[i] { pending.append(i) }
                }
            }
        }

        func unblended(_ i: Int, _ a: Float) -> (Float, Float, Float) {
            let inv = 1.0 / max(0.08, 1.0 - a)
            return (min(255, max(0, (outR[i] - a * wr) * inv)),
                    min(255, max(0, (outG[i] - a * wg) * inv)),
                    min(255, max(0, (outB[i] - a * wb) * inv)))
        }

        var resolved: [(Int, Float, Float, Float)] = []
        let neighbourSpread = max(9, snapTolerance * 3)
        let maxPasses = 10
        for pass in 0..<maxPasses {
            guard !pending.isEmpty else { break }
            let minKnown = pass < 2 ? 3 : (pass < 5 ? 2 : 1)
            resolved.removeAll(keepingCapacity: true)
            var next: [Int] = []
            for i in pending {
                let x = i % width, y = i / width
                let ir = outR[i], ig = outG[i], ib = outB[i]
                let prior = ringPrior[i], lo = ringLow[i], hi = ringHigh[i]
                // Only trust neighbours that agree with each other. Around text and lines the
                // neighbours differ, any of them could be matched by accident, and the expected
                // opacity is the safer answer.
                var knownCount = 0
                var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0
                var minR: Float = 255, minG: Float = 255, minB: Float = 255
                var maxR: Float = 0, maxG: Float = 0, maxB: Float = 0
                for dy in -1...1 {
                    let ny = y + dy
                    guard ny >= 0 && ny < height else { continue }
                    for dx in -1...1 where dx != 0 || dy != 0 {
                        let nx = x + dx
                        guard nx >= 0 && nx < width else { continue }
                        let n = ny * width + nx
                        guard known[n] else { continue }
                        knownCount += 1
                        let kr = outR[n], kg = outG[n], kb = outB[n]
                        sumR += kr; sumG += kg; sumB += kb
                        if kr < minR { minR = kr }; if kr > maxR { maxR = kr }
                        if kg < minG { minG = kg }; if kg > maxG { maxG = kg }
                        if kb < minB { minB = kb }; if kb > maxB { maxB = kb }
                    }
                }
                if knownCount < minKnown {
                    next.append(i)
                    continue
                }
                var a = prior
                if (maxR - minR) + (maxG - minG) + (maxB - minB) <= neighbourSpread {
                    let invN = 1.0 / Float(knownCount)
                    let kr = sumR * invN, kg = sumG * invN, kb = sumB * invN
                    let ur = wr - kr, ug = wg - kg, ub = wb - kb
                    let uSq = ur * ur + ug * ug + ub * ub
                    if uSq > 64 {
                        let fitted = min(hi, max(lo, ((ir - kr) * ur + (ig - kg) * ug + (ib - kb) * ub) / uSq))
                        let inv = 1.0 / max(0.08, 1.0 - fitted)
                        let res = abs((ir - fitted * wr) * inv - kr) + abs((ig - fitted * wg) * inv - kg) + abs((ib - fitted * wb) * inv - kb)
                        if res <= neighbourSpread { a = fitted }
                    }
                }
                let v = unblended(i, a)
                resolved.append((i, v.0, v.1, v.2))
            }
            for (i, r, g, b) in resolved {
                outR[i] = r; outG[i] = g; outB[i] = b
                known[i] = true
            }
            if resolved.isEmpty && pass >= 5 { pending = next; break }
            pending = next
        }
        // Rim pixels that never met a known neighbour fall back to their expected opacity.
        for i in pending {
            let v = unblended(i, ringPrior[i])
            outR[i] = v.0; outG[i] = v.1; outB[i] = v.2
        }

        // Rounding and compression leave a few levels of residue on flat areas; snap it away.
        // Also polish 1px outer anti-aliasing tails right outside the ring so faint ghost
        // contours around glyphs do not remain on flat backgrounds.
        var outerCleaned = [Bool](repeating: false, count: count)
        if snapTolerance > 0, let background, let backgroundIsFlat {
            let softSnap = snapTolerance * 1.75
            for i in 0..<count where (core[i] || ring[i]) && editable[i] && backgroundIsFlat[i] {
                let br = background.0[i], bg = background.1[i], bb = background.2[i]
                let dr = outR[i] - br, dg = outG[i] - bg, db = outB[i] - bb
                let maxDiff = max(abs(dr), max(abs(dg), abs(db)))
                if maxDiff <= snapTolerance {
                    outR[i] = br; outG[i] = bg; outB[i] = bb
                } else if maxDiff <= softSnap {
                    let ur = wr - br, ug = wg - bg, ub = wb - bb
                    let uLen = sqrt(ur * ur + ug * ug + ub * ub)
                    let dLen = sqrt(dr * dr + dg * dg + db * db)
                    if uLen > 12, dLen > 0.1 {
                        let cosSim = abs((dr * ur + dg * ug + db * ub) / (dLen * uLen))
                        if cosSim >= 0.72 {
                            let t = min(1.0, max(0.0, (softSnap - maxDiff) / max(0.5, softSnap - snapTolerance)))
                            let blend = 0.45 + 0.55 * t
                            outR[i] = outR[i] + (br - outR[i]) * blend
                            outG[i] = outG[i] + (bg - outG[i]) * blend
                            outB[i] = outB[i] + (bb - outB[i]) * blend
                        }
                    }
                }
            }

            // 1px outer anti-aliasing halo sweep on flat backgrounds.
            let maxOuterAlpha = min(0.30, alpha * 0.60)
            let maxOuterPerp = max(5.0, snapTolerance * 1.15)
            for y in 0..<height {
                let row = y * width
                for x in 0..<width {
                    let i = row + x
                    guard editable[i], !core[i], !ring[i], backgroundIsFlat[i] else { continue }
                    var touchesMark = false
                    for dy in -1...1 where !touchesMark {
                        let ny = y + dy
                        guard ny >= 0 && ny < height else { continue }
                        let nRow = ny * width
                        for dx in -1...1 where dx != 0 || dy != 0 {
                            let nx = x + dx
                            guard nx >= 0 && nx < width else { continue }
                            let n = nRow + nx
                            if core[n] || ring[n] { touchesMark = true; break }
                        }
                    }
                    guard touchesMark else { continue }
                    let br = background.0[i], bg = background.1[i], bb = background.2[i]
                    let dr = outR[i] - br, dg = outG[i] - bg, db = outB[i] - bb
                    let maxDiff = max(abs(dr), max(abs(dg), abs(db)))
                    guard maxDiff >= 1.0 else { continue }
                    let ur = wr - br, ug = wg - bg, ub = wb - bb
                    let uSq = ur * ur + ug * ug + ub * ub
                    guard uSq > 64 else { continue }
                    let aOuter = (dr * ur + dg * ug + db * ub) / uSq
                    guard aOuter > 0.004 && aOuter <= maxOuterAlpha else { continue }
                    let pr = dr - aOuter * ur, pg = dg - aOuter * ug, pb = db - aOuter * ub
                    let perp = sqrt(pr * pr + pg * pg + pb * pb)
                    guard perp <= maxOuterPerp else { continue }
                    let v = unblended(i, aOuter)
                    if abs(v.0 - br) <= snapTolerance && abs(v.1 - bg) <= snapTolerance && abs(v.2 - bb) <= snapTolerance {
                        outR[i] = br; outG[i] = bg; outB[i] = bb
                    } else {
                        outR[i] = v.0; outG[i] = v.1; outB[i] = v.2
                    }
                    outerCleaned[i] = true
                }
            }
        }

        for i in 0..<count where (core[i] || ring[i] || outerCleaned[i]) && editable[i] {
            let b = i * 4
            rgba[b] = UInt8(min(255, max(0, Int(outR[i].rounded()))))
            rgba[b + 1] = UInt8(min(255, max(0, Int(outG[i].rounded()))))
            rgba[b + 2] = UInt8(min(255, max(0, Int(outB[i].rounded()))))
        }
    }

    // MARK: - Single Semi-Transparent Layer Separation

    /// Removes one non-repeating semi-transparent watermark (centre mark, corner logo text).
    ///
    /// A watermark of one colour `W` and one opacity `a` maps every colour underneath it the
    /// same way: `covered = (1 - a) * clean + a * W`. The image is cut into flat colour patches,
    /// neighbouring patches are compared, and the one mapping that explains the most patch
    /// borders is taken as the watermark. Patches on the covered side of such a border are
    /// inverted exactly, so text and icons under the mark come back instead of being painted over.
    ///
    /// - Parameter requireStrongEvidence: Set when the caller did not point at the watermark
    ///   (full-image mask). The mapping must then hold on two different backgrounds that meet
    ///   under the mark, which ordinary page layout practically never does.
    /// - Returns: `false` when no such layer was found; `rgba` is untouched in that case.
    private static func removeSingleLayerWatermark(
        rgba: inout [UInt8],
        width: Int,
        height: Int,
        maskedIndices: [Int],
        minX: Int,
        maxX: Int,
        minY: Int,
        maxY: Int,
        requireStrongEvidence: Bool
    ) -> Bool {
        let margin = 24
        let rx0 = max(0, minX - margin), rx1 = min(width - 1, maxX + margin)
        let ry0 = max(0, minY - margin), ry1 = min(height - 1, maxY + margin)
        let rw = rx1 - rx0 + 1, rh = ry1 - ry0 + 1
        guard rw >= 8, rh >= 8 else { return false }
        let rcount = rw * rh

        var cr = [UInt8](repeating: 0, count: rcount)
        var cg = [UInt8](repeating: 0, count: rcount)
        var cb = [UInt8](repeating: 0, count: rcount)
        for y in 0..<rh {
            var src = ((ry0 + y) * width + rx0) * 4
            let row = y * rw
            for x in 0..<rw {
                cr[row + x] = rgba[src]; cg[row + x] = rgba[src + 1]; cb[row + x] = rgba[src + 2]
                src += 4
            }
        }
        var inMask = [Bool](repeating: false, count: rcount)
        for idx in maskedIndices {
            inMask[(idx / width - ry0) * rw + (idx % width - rx0)] = true
        }

        // 1. Flat pixels: members of a 2x2 block of one colour. Anti-aliased rims and small
        // text never form such blocks, thin watermark strokes still do.
        let tol = 3
        var flat = [Bool](repeating: false, count: rcount)
        for y in 0..<(rh - 1) {
            let row = y * rw
            for x in 0..<(rw - 1) {
                let i = row + x
                let j = i + rw
                func spread(_ c: [UInt8]) -> Int {
                    let a = Int(c[i]), b = Int(c[i + 1]), d = Int(c[j]), e = Int(c[j + 1])
                    return max(max(a, b), max(d, e)) - min(min(a, b), min(d, e))
                }
                if spread(cr) <= tol && spread(cg) <= tol && spread(cb) <= tol {
                    flat[i] = true; flat[i + 1] = true; flat[j] = true; flat[j + 1] = true
                }
            }
        }

        // 2. Patches: connected flat pixels of (nearly) the same colour.
        var parent = [Int32](repeating: -1, count: rcount)
        func find(_ start: Int32) -> Int32 {
            var node = start
            while parent[Int(node)] != node {
                parent[Int(node)] = parent[Int(parent[Int(node)])]
                node = parent[Int(node)]
            }
            return node
        }
        func close(_ i: Int, _ j: Int) -> Bool {
            abs(Int(cr[i]) - Int(cr[j])) <= tol && abs(Int(cg[i]) - Int(cg[j])) <= tol && abs(Int(cb[i]) - Int(cb[j])) <= tol
        }
        for y in 0..<rh {
            let row = y * rw
            for x in 0..<rw {
                let i = row + x
                guard flat[i] else { continue }
                parent[i] = Int32(i)
                if x > 0 && flat[i - 1] && close(i, i - 1) {
                    parent[i] = find(Int32(i - 1))
                }
                if y > 0 && flat[i - rw] && close(i, i - rw) {
                    let up = find(Int32(i - rw)), mine = find(Int32(i))
                    if up != mine { parent[Int(mine)] = up }
                }
            }
        }
        var patchOf = [Int32](repeating: -1, count: rcount)
        var patchCount = 0
        var rootToPatch = [Int32: Int32]()
        for i in 0..<rcount where flat[i] {
            let root = find(Int32(i))
            if let known = rootToPatch[root] {
                patchOf[i] = known
            } else {
                rootToPatch[root] = Int32(patchCount)
                patchOf[i] = Int32(patchCount)
                patchCount += 1
            }
        }
        guard patchCount >= 2 else { return false }

        var pSize = [Int](repeating: 0, count: patchCount)
        var pMasked = [Int](repeating: 0, count: patchCount)
        var pSumR = [Int](repeating: 0, count: patchCount)
        var pSumG = [Int](repeating: 0, count: patchCount)
        var pSumB = [Int](repeating: 0, count: patchCount)
        var pLo = [UInt8](repeating: 255, count: patchCount * 3)
        var pHi = [UInt8](repeating: 0, count: patchCount * 3)
        for i in 0..<rcount {
            let p = Int(patchOf[i])
            guard p >= 0 else { continue }
            pSize[p] += 1
            if inMask[i] { pMasked[p] += 1 }
            pSumR[p] += Int(cr[i]); pSumG[p] += Int(cg[i]); pSumB[p] += Int(cb[i])
            pLo[p * 3] = min(pLo[p * 3], cr[i]); pHi[p * 3] = max(pHi[p * 3], cr[i])
            pLo[p * 3 + 1] = min(pLo[p * 3 + 1], cg[i]); pHi[p * 3 + 1] = max(pHi[p * 3 + 1], cg[i])
            pLo[p * 3 + 2] = min(pLo[p * 3 + 2], cb[i]); pHi[p * 3 + 2] = max(pHi[p * 3 + 2], cb[i])
        }
        var pR = [Float](repeating: 0, count: patchCount)
        var pG = [Float](repeating: 0, count: patchCount)
        var pB = [Float](repeating: 0, count: patchCount)
        // Patches that drift in colour are gradients: no single colour to reason about.
        var pGradient = [Bool](repeating: false, count: patchCount)
        for p in 0..<patchCount {
            let n = Float(pSize[p])
            pR[p] = Float(pSumR[p]) / n; pG[p] = Float(pSumG[p]) / n; pB[p] = Float(pSumB[p]) / n
            for c in 0..<3 where Int(pHi[p * 3 + c]) - Int(pLo[p * 3 + c]) > 10 { pGradient[p] = true }
        }

        // 3. Which patches touch, looking across up to four pixels of anti-aliased rim.
        var patchAdjacency = [UInt64: Int32]()
        func pairKey(_ a: Int, _ b: Int) -> UInt64 { UInt64(min(a, b)) << 32 | UInt64(max(a, b)) }
        let reach = 4
        for y in 0..<rh {
            let row = y * rw
            for x in 0..<rw {
                let i = row + x
                let p = patchOf[i]
                guard p >= 0 else { continue }
                var step = 1
                while step <= reach && x + step < rw {
                    let q = patchOf[i + step]
                    if q >= 0 {
                        if q != p && (inMask[i] || inMask[i + step]) { patchAdjacency[pairKey(Int(p), Int(q)), default: 0] += 1 }
                        break
                    }
                    step += 1
                }
                step = 1
                while step <= reach && y + step < rh {
                    let q = patchOf[i + step * rw]
                    if q >= 0 {
                        if q != p && (inMask[i] || inMask[i + step * rw]) { patchAdjacency[pairKey(Int(p), Int(q)), default: 0] += 1 }
                        break
                    }
                    step += 1
                }
            }
        }
        guard !patchAdjacency.isEmpty else { return false }

        // 4. Colour classes: patches of one colour anywhere in the region vote together.
        let order = (0..<patchCount).filter { !pGradient[$0] && pSize[$0] >= 4 }.sorted { pSize[$0] > pSize[$1] }
        var classOf = [Int](repeating: -1, count: patchCount)
        var kR: [Float] = [], kG: [Float] = [], kB: [Float] = []
        var kMasked: [Int] = []
        let classLimit = 400
        for p in order {
            var found = -1
            for k in 0..<kR.count where abs(kR[k] - pR[p]) <= 2.5 && abs(kG[k] - pG[p]) <= 2.5 && abs(kB[k] - pB[p]) <= 2.5 {
                found = k
                break
            }
            if found < 0 {
                guard kR.count < classLimit else { continue }
                found = kR.count
                kR.append(pR[p]); kG.append(pG[p]); kB.append(pB[p]); kMasked.append(0)
            }
            classOf[p] = found
            kMasked[found] += pMasked[p]
        }
        let classCount = kR.count
        guard classCount >= 2 else { return false }
        var classAdjacency = [UInt64: Float]()
        for (key, weight) in patchAdjacency {
            let a = classOf[Int(key >> 32)], b = classOf[Int(key & 0xFFFF_FFFF)]
            guard a >= 0, b >= 0, a != b else { continue }
            classAdjacency[pairKey(a, b), default: 0] += Float(weight)
        }
        func colourGap(_ a: Int, _ b: Int) -> Float {
            max(abs(kR[a] - kR[b]), max(abs(kG[a] - kG[b]), abs(kB[a] - kB[b])))
        }

        var neighbours = [[(other: Int, weight: Float)]](repeating: [], count: patchCount)
        for (key, weight) in patchAdjacency {
            let a = Int(key >> 32), b = Int(key & 0xFFFF_FFFF)
            neighbours[a].append((b, Float(weight)))
            neighbours[b].append((a, Float(weight)))
        }

        // 5. Find the layer `covered = s * clean + t` that explains the most borders.
        struct Border { let covered: Int; let clean: Int; let weight: Float }
        var borders: [Border] = []
        for (key, weight) in classAdjacency.sorted(by: { $0.value > $1.value }).prefix(80) where weight >= 6 {
            let a = Int(key >> 32), b = Int(key & 0xFFFF_FFFF)
            guard colourGap(a, b) >= 5 else { continue }
            borders.append(Border(covered: a, clean: b, weight: weight))
            borders.append(Border(covered: b, clean: a, weight: weight))
        }
        guard !borders.isEmpty else { return false }

        struct Layer { var s: Float; var tR: Float; var tG: Float; var tB: Float }
        let fitTol: Float = 3
        func explains(_ layer: Layer, _ covered: Int, _ clean: Int) -> Bool {
            abs(kR[covered] - (layer.s * kR[clean] + layer.tR)) <= fitTol
                && abs(kG[covered] - (layer.s * kG[clean] + layer.tG)) <= fitTol
                && abs(kB[covered] - (layer.s * kB[clean] + layer.tB)) <= fitTol
        }
        func inGamut(_ layer: Layer) -> Bool {
            let inv = 1 / (1 - layer.s)
            for t in [layer.tR, layer.tG, layer.tB] where t * inv < -8 || t * inv > 263 { return false }
            return true
        }
        func score(_ layer: Layer) -> Float {
            var total: Float = 0
            for border in borders where explains(layer, border.covered, border.clean) { total += border.weight }
            return total
        }
        /// Places where the mark runs across the line between two backgrounds: four patches
        /// around one point, two clean, two covered, each covered one explained by its clean
        /// neighbour. Page layout produces matching colour pairs now and then, but not this.
        func crossings(_ layer: Layer) -> Int {
            var partners = [Int: [Int]]()
            for (key, weight) in patchAdjacency where weight >= 2 {
                let p = Int(key >> 32), q = Int(key & 0xFFFF_FFFF)
                let cp = classOf[p], cq = classOf[q]
                guard cp >= 0, cq >= 0, cp != cq, colourGap(cp, cq) >= 5 else { continue }
                if explains(layer, cp, cq) { partners[p, default: []].append(q) }
                if explains(layer, cq, cp) { partners[q, default: []].append(p) }
            }
            var found = Set<UInt64>()
            for (x1, cleans1) in partners {
                for (x2, _) in neighbours[x1] where x2 > x1 {
                    guard let cleans2 = partners[x2] else { continue }
                    search: for y1 in cleans1 {
                        for y2 in cleans2 where y2 != y1 {
                            // The two backgrounds must still look different under the mark.
                            guard layer.s * colourGap(classOf[y1], classOf[y2]) >= 8 else { continue }
                            if patchAdjacency[pairKey(y1, y2)] != nil {
                                found.insert(pairKey(x1, x2))
                                break search
                            }
                        }
                    }
                }
            }
            return found.count
        }
        /// Least-squares refit of the layer over every border it explains.
        func refit(_ layer: Layer) -> Layer {
            var sw: Float = 0
            var mx = [Float](repeating: 0, count: 3), my = [Float](repeating: 0, count: 3)
            let explained = borders.filter { explains(layer, $0.covered, $0.clean) }
            for border in explained {
                sw += border.weight
                mx[0] += border.weight * kR[border.clean]; my[0] += border.weight * kR[border.covered]
                mx[1] += border.weight * kG[border.clean]; my[1] += border.weight * kG[border.covered]
                mx[2] += border.weight * kB[border.clean]; my[2] += border.weight * kB[border.covered]
            }
            guard sw > 0 else { return layer }
            for c in 0..<3 { mx[c] /= sw; my[c] /= sw }
            var num: Float = 0, den: Float = 0
            for border in explained {
                let xs = [kR[border.clean], kG[border.clean], kB[border.clean]]
                let ys = [kR[border.covered], kG[border.covered], kB[border.covered]]
                for c in 0..<3 {
                    num += border.weight * (xs[c] - mx[c]) * (ys[c] - my[c])
                    den += border.weight * (xs[c] - mx[c]) * (xs[c] - mx[c])
                }
            }
            guard den > 400 else { return layer }
            let s = num / den
            guard s >= 0.1 && s <= 0.95 else { return layer }
            let refined = Layer(s: s, tR: my[0] - s * mx[0], tG: my[1] - s * mx[1], tB: my[2] - s * mx[2])
            return inGamut(refined) ? refined : layer
        }

        var hypotheses: [(layer: Layer, score: Float)] = []
        for i in 0..<borders.count {
            let a = borders[i]
            for j in (i + 1)..<max(i + 1, borders.count) {
                let b = borders[j]
                guard colourGap(a.clean, b.clean) >= 12 else { continue }
                let dy = [kR[a.clean] - kR[b.clean], kG[a.clean] - kG[b.clean], kB[a.clean] - kB[b.clean]]
                let dx = [kR[a.covered] - kR[b.covered], kG[a.covered] - kG[b.covered], kB[a.covered] - kB[b.covered]]
                let den = dy[0] * dy[0] + dy[1] * dy[1] + dy[2] * dy[2]
                let s = (dx[0] * dy[0] + dx[1] * dy[1] + dx[2] * dy[2]) / den
                // Above ~70% opacity every colour ends up next to the watermark colour and
                // anything fits; such a mark cannot be undone cleanly anyway.
                guard s >= 0.3 && s <= 0.9 else { continue }
                guard abs(dx[0] - s * dy[0]) <= 3 && abs(dx[1] - s * dy[1]) <= 3 && abs(dx[2] - s * dy[2]) <= 3 else { continue }
                let layer = Layer(
                    s: s,
                    tR: 0.5 * ((kR[a.covered] - s * kR[a.clean]) + (kR[b.covered] - s * kR[b.clean])),
                    tG: 0.5 * ((kG[a.covered] - s * kG[a.clean]) + (kG[b.covered] - s * kG[b.clean])),
                    tB: 0.5 * ((kB[a.covered] - s * kB[a.clean]) + (kB[b.covered] - s * kB[b.clean]))
                )
                guard inGamut(layer) else { continue }
                if hypotheses.contains(where: {
                    abs($0.layer.s - layer.s) < 0.01 && abs($0.layer.tR - layer.tR) < 1.5 && abs($0.layer.tG - layer.tG) < 1.5 && abs($0.layer.tB - layer.tB) < 1.5
                }) { continue }
                hypotheses.append((layer, score(layer)))
            }
        }
        hypotheses.sort { $0.score > $1.score }

        var chosen: Layer? = nil
        var chosenCrossings = 0
        var chosenScore: Float = 0
        for hypothesis in hypotheses.prefix(24) {
            let refined = refit(hypothesis.layer)
            let found = crossings(refined)
            guard found > 0 else { continue }
            let refinedScore = score(refined)
            if found > chosenCrossings || (found == chosenCrossings && refinedScore > chosenScore) {
                chosen = refined
                chosenCrossings = found
                chosenScore = refinedScore
            }
        }
        if requireStrongEvidence {
            // One real layer leaves exactly one plausible mapping. Page layout offers many
            // contradictory ones, and picking any of them would repaint the image.
            var distinct: [(s: Float, tR: Float)] = []
            for hypothesis in hypotheses where score(hypothesis.layer) * 10 >= chosenScore * 4 {
                let refined = refit(hypothesis.layer)
                if !distinct.contains(where: { abs($0.s - refined.s) < 0.04 && abs($0.tR - refined.tR) < 4 }) {
                    distinct.append((refined.s, refined.tR))
                }
            }
            if distinct.count > 2 || chosenCrossings < 3 || chosenScore < 120 { chosen = nil }
        }
        if chosen == nil && !requireStrongEvidence {
            // The user boxed a mark that sits on one uniform flat background only.
            // Only use this single-backdrop fallback when the backdrop + mark account
            // for almost all flat patches (i.e. NOT a gradient, photo, or dual-polarity
            // shadowed watermark, which `removeSingleSemiTransparentWatermark` handles
            // far more cleanly with its local sliding median + shadow pass).
            var backdrop = 0
            for k in 1..<classCount where kMasked[k] > kMasked[backdrop] { backdrop = k }
            let totalClassMasked = kMasked.reduce(0, +)
            let minimumArea = max(40, maskedIndices.count / 300)
            var bestWeight: Float = 0
            var mark = -1
            for border in borders where border.clean == backdrop {
                let k = border.covered
                guard kMasked[k] >= minimumArea, kMasked[k] <= kMasked[backdrop], colourGap(k, backdrop) >= 6 else { continue }
                if border.weight > bestWeight { bestWeight = border.weight; mark = k }
            }
            if mark >= 0 && bestWeight >= 12,
               totalClassMasked > 0,
               (kMasked[backdrop] + kMasked[mark]) * 100 >= totalClassMasked * 88,
               kMasked[backdrop] * 100 >= maskedIndices.count * 62 {
                var a: Float = 0
                let pairs = [(kR[mark], kR[backdrop]), (kG[mark], kG[backdrop]), (kB[mark], kB[backdrop])]
                for (x, y) in pairs {
                    let d = x - y
                    if d > 0.5 { a = max(a, d / max(1, 255 - y)) } else if d < -0.5 { a = max(a, -d / max(1, y)) }
                }
                if a >= 0.05 && a <= 0.7 {
                    let s = 1 - a
                    chosen = Layer(s: s, tR: pairs[0].0 - s * pairs[0].1, tG: pairs[1].0 - s * pairs[1].1, tB: pairs[2].0 - s * pairs[2].1)
                }
            }
        }
        // Tie-break between layers that explain the same borders. A watermark colour that
        // nearly equals a background (white on white) makes every reading of that background
        // meaningless, so the layer that actually changes colours must win.
        func visibility(_ layer: Layer) -> Float {
            var total: Float = 0
            for border in borders where explains(layer, border.covered, border.clean) {
                total += border.weight * colourGap(border.covered, border.clean)
            }
            return total
        }
        if hypotheses.count > 1, let bestLayer = chosen {
            let bestVisible = visibility(bestLayer)
            for hypothesis in hypotheses.prefix(24) {
                let refined = refit(hypothesis.layer)
                guard crossings(refined) > 0, visibility(refined) > bestVisible * 1.3 else { continue }
                chosen = refined
                break
            }
        }

        guard let layer = chosen else { return false }
        let alpha = 1 - layer.s
        guard alpha >= 0.05 && alpha <= 0.72 else { return false }
        // Inverting a colour that blends to itself cannot restore anything; treat it as "not found".
        var explainedWeight: Float = 0, changingWeight: Float = 0
        for border in borders where explains(layer, border.covered, border.clean) {
            explainedWeight += border.weight
            if colourGap(border.covered, border.clean) >= 4 { changingWeight += border.weight }
        }
        guard explainedWeight > 0, changingWeight * 2 >= explainedWeight else { return false }
        let wmR = min(255, max(0, layer.tR / alpha))
        let wmG = min(255, max(0, layer.tG / alpha))
        let wmB = min(255, max(0, layer.tB / alpha))

        // 6. Label patches. 1 = under the mark, 2 = clean, 0 = undecided.
        var state = [UInt8](repeating: 0, count: patchCount)
        var cleanClass = [Int](repeating: -1, count: patchCount)
        var provenClean = [Bool](repeating: false, count: patchCount)
        for p in 0..<patchCount where classOf[p] >= 0 {
            var heaviest: Float = 0
            for (q, weight) in neighbours[p] where classOf[q] >= 0 && weight >= 2 && colourGap(classOf[p], classOf[q]) >= 5 {
                guard explains(layer, classOf[p], classOf[q]) else { continue }
                provenClean[q] = true
                if weight > heaviest { heaviest = weight; cleanClass[p] = classOf[q] }
            }
            if heaviest > 0 { state[p] = 1 }
        }
        for p in 0..<patchCount where state[p] != 1 {
            if provenClean[p] { state[p] = 2; continue }
            // Something of another colour sitting inside the mark (bold text, an icon).
            var total: Float = 0, covered: Float = 0
            for (q, weight) in neighbours[p] {
                total += weight
                if state[q] == 1 { covered += weight }
            }
            if total >= 3 && covered >= total * 0.9 {
                state[p] = 3
            } else if pSize[p] >= 30 {
                state[p] = 2
            }
        }

        // 7. Per-pixel labels and the distance of every pixel to the nearest covered / clean patch.
        let far: UInt16 = 4000
        var toCovered = [UInt16](repeating: far, count: rcount)
        var toClean = [UInt16](repeating: far, count: rcount)
        var coveredFlat = 0
        for i in 0..<rcount {
            let p = Int(patchOf[i])
            guard p >= 0 else { continue }
            if state[p] == 1 || state[p] == 3 {
                toCovered[i] = 0
                if inMask[i] { coveredFlat += 1 }
            } else if state[p] == 2 {
                toClean[i] = 0
            }
        }
        guard coveredFlat >= 24 else { return false }
        // The mark is drawn in strokes, so no single covered patch may dominate. A reading
        // that labels one large background block as "covered" is the layer seen backwards.
        var largestCovered = 0
        for p in 0..<patchCount where state[p] == 1 || state[p] == 3 {
            if pSize[p] > largestCovered { largestCovered = pSize[p] }
        }
        guard largestCovered * 100 <= coveredFlat * 35, largestCovered * 100 <= rcount * 8 else { return false }
        // The mark must be one compact object. A guess that labels bits all over the page is
        // not a mark, and inverting it would damage the image everywhere.
        var boxMinX = rw, boxMaxX = -1, boxMinY = rh, boxMaxY = -1
        for y in 0..<rh {
            let row = y * rw
            for x in 0..<rw where toCovered[row + x] == 0 {
                if x < boxMinX { boxMinX = x }
                if x > boxMaxX { boxMaxX = x }
                if y < boxMinY { boxMinY = y }
                if y > boxMaxY { boxMaxY = y }
            }
        }
        let boxArea = (boxMaxX - boxMinX + 1) * (boxMaxY - boxMinY + 1)
        if !requireStrongEvidence {
            // The user boxed one mark, so the covered area must be one compact object. A guess
            // that labels bits all over the box is not a mark, and inverting it would damage
            // the image everywhere.
            guard boxArea * 100 <= rw * rh * 40, boxArea <= coveredFlat * 30 else { return false }
        }
        func spreadDistance(_ d: inout [UInt16]) {
            for y in 0..<rh {
                let row = y * rw
                for x in 0..<rw {
                    let i = row + x
                    var v = d[i]
                    if x > 0 { v = min(v, d[i - 1] &+ 1) }
                    if y > 0 {
                        v = min(v, d[i - rw] &+ 1)
                        if x > 0 { v = min(v, d[i - rw - 1] &+ 1) }
                        if x + 1 < rw { v = min(v, d[i - rw + 1] &+ 1) }
                    }
                    d[i] = v
                }
            }
            for y in stride(from: rh - 1, through: 0, by: -1) {
                let row = y * rw
                for x in stride(from: rw - 1, through: 0, by: -1) {
                    let i = row + x
                    var v = d[i]
                    if x + 1 < rw { v = min(v, d[i + 1] &+ 1) }
                    if y + 1 < rh {
                        v = min(v, d[i + rw] &+ 1)
                        if x + 1 < rw { v = min(v, d[i + rw + 1] &+ 1) }
                        if x > 0 { v = min(v, d[i + rw - 1] &+ 1) }
                    }
                    d[i] = v
                }
            }
        }
        spreadDistance(&toCovered)
        spreadDistance(&toClean)

        let count = width * height
        var editable = [Bool](repeating: false, count: count)
        for idx in maskedIndices { editable[idx] = true }
        var core = [Bool](repeating: false, count: count)
        var ring = [Bool](repeating: false, count: count)
        var ringPrior = [Float](repeating: 0, count: count)
        let ringLow = [Float](repeating: 0, count: count)
        var ringHigh = [Float](repeating: 0, count: count)
        var bgR = [Float](repeating: 0, count: count)
        var bgG = [Float](repeating: 0, count: count)
        var bgB = [Float](repeating: 0, count: count)
        var bgFlat = [Bool](repeating: false, count: count)
        // Undecided pixels (text, rims) follow the nearest patch, up to this far away.
        let follow = 16
        for y in 0..<rh {
            for x in 0..<rw {
                let i = y * rw + x
                let g = (ry0 + y) * width + rx0 + x
                let dCovered = Int(toCovered[i]), dClean = Int(toClean[i])
                if dCovered == 0 {
                    core[g] = true
                    let p = Int(patchOf[i])
                    if state[p] == 1, cleanClass[p] >= 0 {
                        let k = cleanClass[p]
                        bgR[g] = kR[k]; bgG[g] = kG[k]; bgB[g] = kB[k]
                        bgFlat[g] = true
                    }
                    continue
                }
                guard dClean != 0, dCovered <= follow else { continue }
                if abs(dCovered - dClean) <= 2 {
                    ring[g] = true
                    ringPrior[g] = dCovered < dClean ? alpha : (dCovered == dClean ? alpha * 0.5 : 0)
                    ringHigh[g] = alpha
                } else if dCovered < dClean {
                    core[g] = true
                }
            }
        }

        restoreConstantAlphaWatermark(
            rgba: &rgba,
            width: width,
            height: height,
            editable: editable,
            core: core,
            ring: ring,
            ringPrior: ringPrior,
            ringLow: ringLow,
            ringHigh: ringHigh,
            alpha: alpha,
            watermark: (wmR, wmG, wmB),
            background: (bgR, bgG, bgB),
            backgroundIsFlat: bgFlat,
            snapTolerance: alpha > 0.6 ? 5 : 3.5
        )
        return true
    }

    /// Content-preserving semi-transparent watermark removal using a fast
    /// sliding-histogram median reference (preserves sharp window/object edges),
    /// automatic watermark opacity/color estimation, and high-contrast content
    /// protection so original text and icons stay untouched.
    private static func removeSingleSemiTransparentWatermark(
        rgba: inout [UInt8],
        width: Int,
        height: Int,
        maskedIndices: [Int],
        minX: Int,
        maxX: Int,
        minY: Int,
        maxY: Int
    ) -> Int {
        // Choose median window radius wide enough to span bold text watermark
        // strokes while keeping step edges crisp.
        let radius = min(26, max(18, min(width, height) / 42))
        let roiMinX = max(0, minX - radius)
        let roiMaxX = min(width - 1, maxX + radius)
        let roiMinY = max(0, minY - radius)
        let roiMaxY = min(height - 1, maxY + radius)
        let roiW = roiMaxX - roiMinX + 1
        let roiH = roiMaxY - roiMinY + 1

        // Compute edge-preserving channel-wise median across the ROI using a
        // sliding 256-bin histogram per row (O(roiW * roiH * radius)).
        func computeMedianROI(from pixels: [UInt8], exclude: [Bool]? = nil) -> ([UInt8], [UInt8], [UInt8]) {
            var outR = [UInt8](repeating: 0, count: roiW * roiH)
            var outG = [UInt8](repeating: 0, count: roiW * roiH)
            var outB = [UInt8](repeating: 0, count: roiW * roiH)
            var histR = [Int](repeating: 0, count: 256)
            var histG = [Int](repeating: 0, count: 256)
            var histB = [Int](repeating: 0, count: 256)

            func medianValue(_ hist: [Int], halfCount: Int) -> UInt8 {
                var acc = 0
                for v in 0..<256 {
                    acc += hist[v]
                    if acc > halfCount { return UInt8(v) }
                }
                return 255
            }

            func isExcluded(gx: Int, gy: Int) -> Bool {
                guard let ex = exclude else { return false }
                if gx < roiMinX || gx > roiMaxX || gy < roiMinY || gy > roiMaxY { return false }
                return ex[(gy - roiMinY) * roiW + (gx - roiMinX)]
            }

            for ry in 0..<roiH {
                let gy = roiMinY + ry
                let y0 = max(0, gy - radius)
                let y1 = min(height - 1, gy + radius)

                for i in 0..<256 { histR[i] = 0; histG[i] = 0; histB[i] = 0 }
                var totalSamples = 0

                let initX0 = max(0, roiMinX - radius)
                let initX1 = min(width - 1, roiMinX + radius)
                for gx in initX0...initX1 {
                    for y in y0...y1 {
                        if isExcluded(gx: gx, gy: y) { continue }
                        let base = (y * width + gx) * 4
                        histR[Int(pixels[base])] += 1
                        histG[Int(pixels[base + 1])] += 1
                        histB[Int(pixels[base + 2])] += 1
                        totalSamples += 1
                    }
                }

                let rowOff = ry * roiW
                for rx in 0..<roiW {
                    if rx > 0 {
                        let gx = roiMinX + rx
                        let removeX = gx - radius - 1
                        if removeX >= 0 {
                            for y in y0...y1 {
                                if isExcluded(gx: removeX, gy: y) { continue }
                                let base = (y * width + removeX) * 4
                                histR[Int(pixels[base])] -= 1
                                histG[Int(pixels[base + 1])] -= 1
                                histB[Int(pixels[base + 2])] -= 1
                                totalSamples -= 1
                            }
                        }
                        let addX = gx + radius
                        if addX < width {
                            for y in y0...y1 {
                                if isExcluded(gx: addX, gy: y) { continue }
                                let base = (y * width + addX) * 4
                                histR[Int(pixels[base])] += 1
                                histG[Int(pixels[base + 1])] += 1
                                histB[Int(pixels[base + 2])] += 1
                                totalSamples += 1
                            }
                        }
                    }
                    if totalSamples >= 5 {
                        let half = totalSamples / 2
                        outR[rowOff + rx] = medianValue(histR, halfCount: half)
                        outG[rowOff + rx] = medianValue(histG, halfCount: half)
                        outB[rowOff + rx] = medianValue(histB, halfCount: half)
                    } else {
                        let base = (gy * width + (roiMinX + rx)) * 4
                        outR[rowOff + rx] = pixels[base]
                        outG[rowOff + rx] = pixels[base + 1]
                        outB[rowOff + rx] = pixels[base + 2]
                    }
                }
            }
            return (outR, outG, outB)
        }

        let origRGBA = rgba
        var (medR, medG, medB) = computeMedianROI(from: rgba)

        // Pass 1: Determine watermark polarity (dark vs light) and dominant
        // opacity mode rho_peak from luminance shifts across masked pixels.
        // Exclude 2px anti-aliased fringes around opaque high-contrast text/borders
        // (such as crisp dark body text on white pages or crisp light text on dark)
        // so painting over clean body text never triggers false watermark erasure.
        var opaqueCore = [Bool](repeating: false, count: roiW * roiH)
        for idx in maskedIndices {
            let gx = idx % width
            let gy = idx / width
            let rIdx = (gy - roiMinY) * roiW + (gx - roiMinX)
            let base = idx * 4
            let ir = Float(rgba[base]), ig = Float(rgba[base + 1]), ib = Float(rgba[base + 2])
            let mr = Float(medR[rIdx]), mg = Float(medG[rIdx]), mb = Float(medB[rIdx])
            let lI = 0.299 * ir + 0.587 * ig + 0.114 * ib
            let lM = 0.299 * mr + 0.587 * mg + 0.114 * mb
            let dL = lI - lM
            if dL < -110.0, (-dL / max(32.0, lM)) > 0.68, lM > 180.0 {
                opaqueCore[rIdx] = true
            } else if dL > 155.0, (dL / max(32.0, 255.0 - lM)) > 0.82 {
                opaqueCore[rIdx] = true
            }
        }
        var nearOpaqueText = opaqueCore
        for idx in maskedIndices {
            let rx = (idx % width) - roiMinX
            let ry = (idx / width) - roiMinY
            let rIdx = ry * roiW + rx
            guard !opaqueCore[rIdx] else { continue }
            var touching = false
            for dy in -2...2 where !touching {
                let ny = ry + dy
                guard ny >= 0 && ny < roiH else { continue }
                let rowOff = ny * roiW
                for dx in -2...2 {
                    let nx = rx + dx
                    guard nx >= 0 && nx < roiW else { continue }
                    if opaqueCore[rowOff + nx] { touching = true; break }
                }
            }
            if touching { nearOpaqueText[rIdx] = true }
        }

        let binCount = 36 // Covers rho in [0.06, 0.86]
        let minRhoVote: Float = 0.06
        let maxRhoVote: Float = 0.86
        let rhoSpan: Float = maxRhoVote - minRhoVote
        var darkBins = [Float](repeating: 0, count: binCount)
        var lightBins = [Float](repeating: 0, count: binCount)
        var darkTotal: Float = 0
        var lightTotal: Float = 0
        var darkVotePixels = 0
        var lightVotePixels = 0

        for idx in maskedIndices {
            let gx = idx % width
            let gy = idx / width
            let rIdx = (gy - roiMinY) * roiW + (gx - roiMinX)
            if nearOpaqueText[rIdx] { continue }
            let base = idx * 4
            let ir = Float(rgba[base]), ig = Float(rgba[base + 1]), ib = Float(rgba[base + 2])
            let mr = Float(medR[rIdx]), mg = Float(medG[rIdx]), mb = Float(medB[rIdx])
            let dr = ir - mr, dg = ig - mg, db = ib - mb
            let dMag = sqrt(dr * dr + dg * dg + db * db)
            let lI = 0.299 * ir + 0.587 * ig + 0.114 * ib
            let lM = 0.299 * mr + 0.587 * mg + 0.114 * mb
            let dL = lI - lM
            if dL < -8.0 {
                let rho = -dL / max(32.0, lM)
                if rho >= minRhoVote && rho <= 0.68 {
                    let bin = min(binCount - 1, Int(((rho - minRhoVote) / rhoSpan) * Float(binCount)))
                    darkBins[bin] += rho
                    darkTotal += rho
                    darkVotePixels += 1
                }
            } else if dL > 8.0 {
                let rho = dL / max(32.0, 255.0 - lM)
                if rho >= minRhoVote && rho <= maxRhoVote {
                    let bin = min(binCount - 1, Int(((rho - minRhoVote) / rhoSpan) * Float(binCount)))
                    lightBins[bin] += rho
                    lightTotal += rho
                    lightVotePixels += 1
                }
            } else if dMag >= 14.0 {
                // Colored watermark on a mid-tone background where luminance delta is small.
                let maxPos = max(dr, max(dg, db))
                let maxNeg = max(-dr, max(-dg, -db))
                if maxPos >= maxNeg {
                    let denom = max(32.0, max(255.0 - mr, max(255.0 - mg, 255.0 - mb)))
                    let rho = maxPos / denom
                    if rho >= minRhoVote && rho <= maxRhoVote {
                        let bin = min(binCount - 1, Int(((rho - minRhoVote) / rhoSpan) * Float(binCount)))
                        lightBins[bin] += rho * 0.85
                        lightTotal += rho * 0.85
                        lightVotePixels += 1
                    }
                } else {
                    let denom = max(32.0, max(mr, max(mg, mb)))
                    let rho = maxNeg / denom
                    if rho >= minRhoVote && rho <= 0.68 {
                        let bin = min(binCount - 1, Int(((rho - minRhoVote) / rhoSpan) * Float(binCount)))
                        darkBins[bin] += rho * 0.85
                        darkTotal += rho * 0.85
                        darkVotePixels += 1
                    }
                }
            }
        }

        let isLightWatermark = lightTotal > darkTotal
        let activeVotePixels = isLightWatermark ? lightVotePixels : darkVotePixels
        guard activeVotePixels >= 24 else { return 0 }
        let activeBins = isLightWatermark ? lightBins : darkBins

        // Smooth 1D histogram with [1, 2, 1] kernel to locate the watermark mode.
        var bestBin = 0
        var bestScore: Float = -1
        for b in 0..<binCount {
            let left = b > 0 ? activeBins[b - 1] : activeBins[b]
            let right = b + 1 < binCount ? activeBins[b + 1] : activeBins[b]
            let score = left + activeBins[b] * 2 + right
            if score > bestScore {
                bestScore = score
                bestBin = b
            }
        }
        let rhoPeak = minRhoVote + (Float(bestBin) + 0.5) / Float(binCount) * rhoSpan
        let alphaCap: Float = isLightWatermark ? 0.90 : 0.78
        let maxAllowedAlpha = min(alphaCap, rhoPeak * 1.48 + 0.08)

        // Pass 2: Estimate watermark color W from pixels clustered near rhoPeak.
        var sumWR: Float = 0, sumWG: Float = 0, sumWB: Float = 0
        var wCount: Float = 0
        let lowRho = max(0.04, rhoPeak * 0.60)
        let highRho = min(0.88, rhoPeak * 1.38 + 0.04)

        for idx in maskedIndices {
            let gx = idx % width
            let gy = idx / width
            let rIdx = (gy - roiMinY) * roiW + (gx - roiMinX)
            if nearOpaqueText[rIdx] { continue }
            let base = idx * 4
            let ir = Float(rgba[base]), ig = Float(rgba[base + 1]), ib = Float(rgba[base + 2])
            let mr = Float(medR[rIdx]), mg = Float(medG[rIdx]), mb = Float(medB[rIdx])
            let lI = 0.299 * ir + 0.587 * ig + 0.114 * ib
            let lM = 0.299 * mr + 0.587 * mg + 0.114 * mb
            let dL = lI - lM
            let rho: Float
            if isLightWatermark {
                guard dL > 7.0 else { continue }
                rho = dL / max(32.0, 255.0 - lM)
            } else {
                guard dL < -7.0 else { continue }
                rho = -dL / max(32.0, lM)
            }
            guard rho >= lowRho && rho <= highRho else { continue }
            let estR = min(255, max(0, mr + (ir - mr) / rho))
            let estG = min(255, max(0, mg + (ig - mg) / rho))
            let estB = min(255, max(0, mb + (ib - mb) / rho))
            sumWR += estR
            sumWG += estG
            sumWB += estB
            wCount += 1
        }
        guard wCount >= 18 else { return 0 }

        let wmR: Float = wCount > 8 ? (sumWR / wCount) : (isLightWatermark ? 255 : 24)
        let wmG: Float = wCount > 8 ? (sumWG / wCount) : (isLightWatermark ? 255 : 24)
        let wmB: Float = wCount > 8 ? (sumWB / wCount) : (isLightWatermark ? 255 : 24)

        func buildProtectedMasks(source: [UInt8], mR: [UInt8], mG: [UInt8], mB: [UInt8]) -> ([Bool], [Bool]) {
            var protectedContent = [Bool](repeating: false, count: roiW * roiH)
            for idx in maskedIndices {
                let gx = idx % width
                let gy = idx / width
                let rIdx = (gy - roiMinY) * roiW + (gx - roiMinX)
                let base = idx * 4
                let ir = Float(source[base]), ig = Float(source[base + 1]), ib = Float(source[base + 2])
                let mr = Float(mR[rIdx]), mg = Float(mG[rIdx]), mb = Float(mB[rIdx])
                let dr = ir - mr, dg = ig - mg, db = ib - mb
                let dMag = sqrt(dr * dr + dg * dg + db * db)
                guard dMag > 14.0 else { continue }

                let ur = wmR - mr, ug = wmG - mg, ub = wmB - mb
                let uLenSq = ur * ur + ug * ug + ub * ub
                guard uLenSq > 25.0 else { continue }
                let alpha = (dr * ur + dg * ug + db * ub) / uLenSq
                let pr = dr - alpha * ur, pg = dg - alpha * ug, pb = db - alpha * ub
                let perpErr = sqrt(pr * pr + pg * pg + pb * pb)

                // Only protect genuine high-contrast non-watermark content (opaque text,
                // vibrant icons, or strong opposite-polarity elements). Do NOT flag mild
                // negative alpha caused by a watermark-contaminated Pass-0 median.
                if alpha > maxAllowedAlpha || (alpha < -0.28 && dMag > 48.0) || perpErr > max(26.0, 0.42 * dMag) {
                    protectedContent[rIdx] = true
                }
            }

            var protectedHalo = protectedContent
            for idx in maskedIndices {
                let rx = (idx % width) - roiMinX
                let ry = (idx / width) - roiMinY
                if protectedContent[ry * roiW + rx] { continue }
                var nearProtected = false
                for dy in -1...1 where !nearProtected {
                    let ny = ry + dy
                    guard ny >= 0 && ny < roiH else { continue }
                    let nRow = ny * roiW
                    for dx in -1...1 {
                        let nx = rx + dx
                        guard nx >= 0 && nx < roiW else { continue }
                        if protectedContent[nRow + nx] {
                            nearProtected = true
                            break
                        }
                    }
                }
                if nearProtected {
                    protectedHalo[ry * roiW + rx] = true
                }
            }
            return (protectedContent, protectedHalo)
        }

        // Pass 3 & 4: Two-stage clean-median restoration.
        // Stage 0 identifies watermark strokes so Stage 1 can compute a masked median
        // strictly from clean non-watermark pixels (eliminating median contamination
        // inside bold glyph loops like N/o/B/x and erasing 100% of anti-aliased edges).
        var wmDetected = [Bool](repeating: false, count: roiW * roiH)
        var wmCore = [Bool](repeating: false, count: roiW * roiH)
        var protectedContent = [Bool](repeating: false, count: roiW * roiH)
        var protectedHalo = [Bool](repeating: false, count: roiW * roiH)

        for pass in 0..<2 {
            if pass == 1 {
                (medR, medG, medB) = computeMedianROI(from: origRGBA, exclude: wmDetected)
            }
            (protectedContent, protectedHalo) = buildProtectedMasks(source: origRGBA, mR: medR, mG: medG, mB: medB)
            if pass == 1 {
                for i in 0..<wmCore.count { wmCore[i] = false }
            }

            for idx in maskedIndices {
                let gx = idx % width
                let gy = idx / width
                let rIdx = (gy - roiMinY) * roiW + (gx - roiMinX)
                if protectedHalo[rIdx] { continue }

                let base = idx * 4
                let ir = Float(origRGBA[base]), ig = Float(origRGBA[base + 1]), ib = Float(origRGBA[base + 2])
                let mr = Float(medR[rIdx]), mg = Float(medG[rIdx]), mb = Float(medB[rIdx])
                let dr = ir - mr, dg = ig - mg, db = ib - mb
                let dMag = sqrt(dr * dr + dg * dg + db * db)
                let minMag: Float = (pass == 0) ? 4.0 : 2.0
                guard dMag >= minMag else { continue }

                let ur = wmR - mr, ug = wmG - mg, ub = wmB - mb
                let uLenSq = ur * ur + ug * ug + ub * ub
                guard uLenSq > 25.0 else { continue }

                let alpha = (dr * ur + dg * ug + db * ub) / uLenSq
                let minAlpha: Float = (pass == 0) ? 0.015 : 0.008
                guard alpha > minAlpha && alpha <= maxAllowedAlpha else { continue }

                let pr = dr - alpha * ur, pg = dg - alpha * ug, pb = db - alpha * ub
                let perpErr = sqrt(pr * pr + pg * pg + pb * pb)
                let maxPerp = max(20.0, 0.44 * dMag)
                guard perpErr <= maxPerp else { continue }

                wmDetected[rIdx] = true
                if alpha >= rhoPeak * 0.35 {
                    wmCore[rIdx] = true
                }
                let conf = min(1.0, max(0.0, 1.0 - max(0.0, perpErr - maxPerp * 0.65) / (maxPerp * 0.35)))
                let outR = ir + (mr - ir) * conf
                let outG = ig + (mg - ig) * conf
                let outB = ib + (mb - ib) * conf
                rgba[base] = UInt8(min(255, max(0, Int(outR.rounded()))))
                rgba[base + 1] = UInt8(min(255, max(0, Int(outG.rounded()))))
                rgba[base + 2] = UInt8(min(255, max(0, Int(outB.rounded()))))
            }
        }

        // Pass 4.5: 2px outer anti-aliasing fringe & JPEG ringing sweep around detected
        // watermark strokes so hollow ghost outlines never linger after erasure.
        for idx in maskedIndices {
            let gx = idx % width
            let gy = idx / width
            let rx = gx - roiMinX
            let ry = gy - roiMinY
            let rIdx = ry * roiW + rx
            guard !wmDetected[rIdx] && !protectedHalo[rIdx] else { continue }

            var nearWm = false
            var nearCore = false
            for dy in -2...2 where !nearCore {
                let ny = ry + dy
                guard ny >= 0 && ny < roiH else { continue }
                let nRow = ny * roiW
                for dx in -2...2 {
                    let nx = rx + dx
                    guard nx >= 0 && nx < roiW else { continue }
                    if wmDetected[nRow + nx] { nearWm = true }
                    if abs(dx) <= 1 && abs(dy) <= 1 && wmCore[nRow + nx] { nearCore = true; break }
                }
            }
            guard nearWm else { continue }

            let base = idx * 4
            let ir = Float(origRGBA[base]), ig = Float(origRGBA[base + 1]), ib = Float(origRGBA[base + 2])
            let mr = Float(medR[rIdx]), mg = Float(medG[rIdx]), mb = Float(medB[rIdx])
            let dr = ir - mr, dg = ig - mg, db = ib - mb
            let dMag = sqrt(dr * dr + dg * dg + db * db)
            guard dMag >= 1.5 else { continue }

            let ur = wmR - mr, ug = wmG - mg, ub = wmB - mb
            let uLenSq = ur * ur + ug * ug + ub * ub
            guard uLenSq > 25.0 else { continue }
            let alpha = (dr * ur + dg * ug + db * ub) / uLenSq
            let pr = dr - alpha * ur, pg = dg - alpha * ug, pb = db - alpha * ub
            let perpErr = sqrt(pr * pr + pg * pg + pb * pb)

            let isFringe = alpha > 0.004 && alpha <= maxAllowedAlpha * 1.15 && perpErr <= max(26.0, 0.56 * dMag)
            let isAdjacentRinging = nearCore && dMag <= 16.0 && alpha > -0.08
            guard isFringe || isAdjacentRinging else { continue }

            let blend: Float = isFringe ? 1.0 : 0.85
            rgba[base] = UInt8(min(255, max(0, Int((ir + (mr - ir) * blend).rounded()))))
            rgba[base + 1] = UInt8(min(255, max(0, Int((ig + (mg - ig) * blend).rounded()))))
            rgba[base + 2] = UInt8(min(255, max(0, Int((ib + (mb - ib) * blend).rounded()))))
            wmDetected[rIdx] = true
        }

        // Pass 5: Where the watermark stroke directly crosses real text/icons (`protectedHalo`
        // pixels that border an erased watermark core), apply clamped inverse-alpha unblending
        // instead of leaving a gray smudge or erasing text anti-aliasing.
        for idx in maskedIndices {
            let gx = idx % width
            let gy = idx / width
            let rx = gx - roiMinX
            let ry = gy - roiMinY
            let rIdx = ry * roiW + rx
            guard protectedHalo[rIdx] && !protectedContent[rIdx] else { continue }

            var touchesWmCore = false
            for dy in -1...1 where !touchesWmCore {
                let ny = ry + dy
                guard ny >= 0 && ny < roiH else { continue }
                let nRow = ny * roiW
                for dx in -1...1 {
                    let nx = rx + dx
                    guard nx >= 0 && nx < roiW else { continue }
                    if wmCore[nRow + nx] { touchesWmCore = true; break }
                }
            }
            guard touchesWmCore else { continue }

            let base = idx * 4
            let ir = Float(origRGBA[base]), ig = Float(origRGBA[base + 1]), ib = Float(origRGBA[base + 2])
            let mr = Float(medR[rIdx]), mg = Float(medG[rIdx]), mb = Float(medB[rIdx])
            let dr = ir - mr, dg = ig - mg, db = ib - mb
            let ur = wmR - mr, ug = wmG - mg, ub = wmB - mb
            let uLenSq = ur * ur + ug * ug + ub * ub
            guard uLenSq > 25.0 else { continue }
            let alpha = (dr * ur + dg * ug + db * ub) / uLenSq
            guard alpha > 0.02 && alpha <= maxAllowedAlpha else { continue }
            let unblendAlpha = min(rhoPeak * 1.05, alpha)
            let inv = 1.0 / max(0.15, 1.0 - unblendAlpha)
            let outR = max(min(ir, mr), min(max(ir, mr), (ir - unblendAlpha * wmR) * inv))
            let outG = max(min(ig, mg), min(max(ig, mg), (ig - unblendAlpha * wmG) * inv))
            let outB = max(min(ib, mb), min(max(ib, mb), (ib - unblendAlpha * wmB) * inv))
            rgba[base] = UInt8(min(255, max(0, Int(outR.rounded()))))
            rgba[base + 1] = UInt8(min(255, max(0, Int(outG.rounded()))))
            rgba[base + 2] = UInt8(min(255, max(0, Int(outB.rounded()))))
        }

        // Pass 5.5: Secondary drop-shadow / outline cleanup for dual-polarity watermarks
        // (e.g., white text with a dark shadow or dark text with a white glow). Strictly
        // gated to pixels within 4px of an already-erased `wmCore` whose color shift lies
        // tightly along the multiplicative shadow (`-> 0`) or glow (`-> 255`) ray, so
        // unrelated high-contrast content or colored objects are never touched.
        var shadowDetected = [Bool](repeating: false, count: roiW * roiH)
        var shadowCount = 0
        for idx in maskedIndices {
            let gx = idx % width
            let gy = idx / width
            let rx = gx - roiMinX
            let ry = gy - roiMinY
            let rIdx = ry * roiW + rx
            guard !wmDetected[rIdx] else { continue }

            var nearCore = false
            for dy in -4...4 where !nearCore {
                let ny = ry + dy
                guard ny >= 0 && ny < roiH else { continue }
                let nRow = ny * roiW
                for dx in -4...4 {
                    let nx = rx + dx
                    guard nx >= 0 && nx < roiW else { continue }
                    if wmCore[nRow + nx] { nearCore = true; break }
                }
            }
            guard nearCore else { continue }

            let base = idx * 4
            let ir = Float(origRGBA[base]), ig = Float(origRGBA[base + 1]), ib = Float(origRGBA[base + 2])
            let mr = Float(medR[rIdx]), mg = Float(medG[rIdx]), mb = Float(medB[rIdx])
            let dr = ir - mr, dg = ig - mg, db = ib - mb
            let dMag = sqrt(dr * dr + dg * dg + db * db)
            guard dMag >= 3.0 else { continue }

            // Project onto black (0,0,0) for dark drop-shadow behind a light watermark,
            // or white (255,255,255) for light glow behind a dark watermark.
            let targetVal: Float = isLightWatermark ? 0.0 : 255.0
            let ur = targetVal - mr, ug = targetVal - mg, ub = targetVal - mb
            let uLenSq = ur * ur + ug * ug + ub * ub
            guard uLenSq > 64.0 else { continue }
            let alphaSec = (dr * ur + dg * ug + db * ub) / uLenSq
            guard alphaSec >= 0.025 && alphaSec <= 0.72 else { continue }
            let pr = dr - alphaSec * ur, pg = dg - alphaSec * ug, pb = db - alphaSec * ub
            let perpErr = sqrt(pr * pr + pg * pg + pb * pb)
            guard perpErr <= max(16.0, 0.34 * dMag) else { continue }

            shadowDetected[rIdx] = true
            shadowCount += 1
        }
        if shadowCount >= 12 {
            var combinedExcluded = wmDetected
            for i in 0..<shadowDetected.count where shadowDetected[i] {
                combinedExcluded[i] = true
            }
            let (cleanMedR, cleanMedG, cleanMedB) = computeMedianROI(from: origRGBA, exclude: combinedExcluded)
            for idx in maskedIndices {
                let gx = idx % width
                let gy = idx / width
                let rIdx = (gy - roiMinY) * roiW + (gx - roiMinX)
                guard combinedExcluded[rIdx] else { continue }
                let base = idx * 4
                rgba[base] = cleanMedR[rIdx]
                rgba[base + 1] = cleanMedG[rIdx]
                rgba[base + 2] = cleanMedB[rIdx]
            }
        }

        var modifiedPixels = 0
        for idx in maskedIndices {
            let b = idx * 4
            let diff = abs(Int(rgba[b]) - Int(origRGBA[b])) +
                       abs(Int(rgba[b + 1]) - Int(origRGBA[b + 1])) +
                       abs(Int(rgba[b + 2]) - Int(origRGBA[b + 2]))
            if diff >= 6 { modifiedPixels += 1 }
        }
        return modifiedPixels
    }

    /// Multi-scale exemplar PatchMatch + harmonic diffusion inpainter for solid,
    /// opaque, or complex watermarks/logos where no underlying content remains.
    ///
    /// 1. Adaptive 2px halo guard absorbs watermark fringe/shadow pixels sitting
    ///    right on the edge of the user's brush so they never bleed inward.
    /// 2. Coarse-to-fine multi-grid SOR harmonic diffusion creates a seamless,
    ///    ridge-free gradient base (and is already exact on flat/smooth regions).
    /// 3. On textured or photographic regions, PatchMatch exemplar synthesis
    ///    copies coherent surrounding structure & grain with feathered blending.
    private static func removeOpaqueRegionInpaint(
        rgba: inout [UInt8],
        width: Int,
        height: Int,
        maskedIndices: [Int],
        minX: Int,
        maxX: Int,
        minY: Int,
        maxY: Int
    ) {
        let totalPixels = width * height
        var isMasked = [Bool](repeating: false, count: totalPixels)
        for idx in maskedIndices { isMasked[idx] = true }

        // Step 0: Adaptive 2px halo guard. Absorb immediate 1-2px border pixels that
        // deviate noticeably from the clean outer ring (3-5px out) so clipped watermark
        // anti-aliasing/shadows don't contaminate the boundary fill.
        var activeMask = maskedIndices
        var curMinX = minX, curMaxX = maxX, curMinY = minY, curMaxY = maxY
        if activeMask.count * 100 < totalPixels * 55 {
            var haloAdded: [Int] = []
            let ringMinX = max(0, minX - 2), ringMaxX = min(width - 1, maxX + 2)
            let ringMinY = max(0, minY - 2), ringMaxY = min(height - 1, maxY + 2)
            for y in ringMinY...ringMaxY {
                let row = y * width
                for x in ringMinX...ringMaxX {
                    let idx = row + x
                    guard !isMasked[idx] else { continue }
                    var nearMask = false
                    for dy in -2...2 where !nearMask {
                        let ny = y + dy
                        guard ny >= 0 && ny < height else { continue }
                        let nRow = ny * width
                        for dx in -2...2 {
                            let nx = x + dx
                            guard nx >= 0 && nx < width else { continue }
                            if isMasked[nRow + nx] { nearMask = true; break }
                        }
                    }
                    guard nearMask else { continue }

                    // Compare against clean pixels 3-5px away.
                    var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0, nClean: Float = 0
                    let sy0 = max(0, y - 5), sy1 = min(height - 1, y + 5)
                    let sx0 = max(0, x - 5), sx1 = min(width - 1, x + 5)
                    for sy in sy0...sy1 {
                        let sRow = sy * width
                        for sx in sx0...sx1 {
                            let dist = max(abs(sx - x), abs(sy - y))
                            guard dist >= 3 else { continue }
                            let sIdx = sRow + sx
                            guard !isMasked[sIdx] else { continue }
                            let sb = sIdx * 4
                            sumR += Float(rgba[sb]); sumG += Float(rgba[sb + 1]); sumB += Float(rgba[sb + 2])
                            nClean += 1
                        }
                    }
                    guard nClean >= 8 else { continue }
                    let b = idx * 4
                    let diff = abs(Float(rgba[b]) - sumR / nClean)
                        + abs(Float(rgba[b + 1]) - sumG / nClean)
                        + abs(Float(rgba[b + 2]) - sumB / nClean)
                    if diff > 36.0 {
                        haloAdded.append(idx)
                    }
                }
            }
            for idx in haloAdded {
                isMasked[idx] = true
                activeMask.append(idx)
                let x = idx % width, y = idx / width
                if x < curMinX { curMinX = x }; if x > curMaxX { curMaxX = x }
                if y < curMinY { curMinY = y }; if y > curMaxY { curMaxY = y }
            }
        }

        let maskW = curMaxX - curMinX + 1
        let maskH = curMaxY - curMinY + 1

        // Build localized ROI with generous surrounding context for both harmonic
        // diffusion and PatchMatch exemplar search.
        let searchPad = min(128, max(44, max(maskW, maskH) * 2))
        let roiMinX = max(0, curMinX - searchPad)
        let roiMaxX = min(width - 1, curMaxX + searchPad)
        let roiMinY = max(0, curMinY - searchPad)
        let roiMaxY = min(height - 1, curMaxY + searchPad)
        let roiW = roiMaxX - roiMinX + 1
        let roiH = roiMaxY - roiMinY + 1
        let roiCount = roiW * roiH

        var roiMask = [Bool](repeating: false, count: roiCount)
        var roiMaskedList: [Int] = []
        roiMaskedList.reserveCapacity(activeMask.count)
        var workR = [Float](repeating: 0, count: roiCount)
        var workG = [Float](repeating: 0, count: roiCount)
        var workB = [Float](repeating: 0, count: roiCount)
        var workA = [Float](repeating: 0, count: roiCount)

        for ry in 0..<roiH {
            let gy = roiMinY + ry
            let gRow = gy * width
            let rRow = ry * roiW
            for rx in 0..<roiW {
                let gIdx = gRow + roiMinX + rx
                let rIdx = rRow + rx
                let base = gIdx * 4
                workR[rIdx] = Float(rgba[base])
                workG[rIdx] = Float(rgba[base + 1])
                workB[rIdx] = Float(rgba[base + 2])
                workA[rIdx] = Float(rgba[base + 3])
                if isMasked[gIdx] {
                    roiMask[rIdx] = true
                    roiMaskedList.append(rIdx)
                }
            }
        }

        // Step 1: Breadth-first inward seeding + coarse-to-fine SOR harmonic base fill.
        var filled = roiMask.map { !$0 }
        var remaining = roiMaskedList
        let neighborOffsets = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)]
        let neighborWeights: [Float] = [1.0, 1.0, 1.0, 1.0, 0.7, 0.7, 0.7, 0.7]
        var safetyPasses = 0
        while !remaining.isEmpty && safetyPasses < 600 {
            safetyPasses += 1
            var newlyFilled: [(Int, Float, Float, Float, Float)] = []
            var stillRemaining: [Int] = []
            stillRemaining.reserveCapacity(remaining.count)
            for idx in remaining {
                let x = idx % roiW, y = idx / roiW
                var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0, sumA: Float = 0, totalW: Float = 0
                for k in 0..<8 {
                    let nx = x + neighborOffsets[k].0, ny = y + neighborOffsets[k].1
                    guard nx >= 0, nx < roiW, ny >= 0, ny < roiH else { continue }
                    let nIdx = ny * roiW + nx
                    if filled[nIdx] {
                        let w = neighborWeights[k]
                        sumR += workR[nIdx] * w; sumG += workG[nIdx] * w
                        sumB += workB[nIdx] * w; sumA += workA[nIdx] * w
                        totalW += w
                    }
                }
                if totalW > 0 {
                    newlyFilled.append((idx, sumR / totalW, sumG / totalW, sumB / totalW, sumA / totalW))
                } else {
                    stillRemaining.append(idx)
                }
            }
            if newlyFilled.isEmpty { break }
            for (idx, r, g, b, a) in newlyFilled {
                workR[idx] = r; workG[idx] = g; workB[idx] = b; workA[idx] = a
                filled[idx] = true
            }
            remaining = stillRemaining
        }

        // Coarse half-resolution SOR pass for large masks so global gradients converge cleanly.
        if max(maskW, maskH) >= 36 && roiW >= 16 && roiH >= 16 {
            let cw = max(4, (roiW + 1) / 2), ch = max(4, (roiH + 1) / 2)
            var cR = [Float](repeating: 0, count: cw * ch)
            var cG = [Float](repeating: 0, count: cw * ch)
            var cB = [Float](repeating: 0, count: cw * ch)
            var cA = [Float](repeating: 0, count: cw * ch)
            var cMaskedList: [Int] = []
            for cy in 0..<ch {
                for cx in 0..<cw {
                    var sR: Float = 0, sG: Float = 0, sB: Float = 0, sA: Float = 0, n: Float = 0
                    var anyMasked = false
                    for dy in 0..<2 {
                        let ry = min(roiH - 1, cy * 2 + dy)
                        for dx in 0..<2 {
                            let rx = min(roiW - 1, cx * 2 + dx)
                            let ri = ry * roiW + rx
                            if roiMask[ri] { anyMasked = true }
                            sR += workR[ri]; sG += workG[ri]; sB += workB[ri]; sA += workA[ri]; n += 1
                        }
                    }
                    let ci = cy * cw + cx
                    cR[ci] = sR / n; cG[ci] = sG / n; cB[ci] = sB / n; cA[ci] = sA / n
                    if anyMasked { cMaskedList.append(ci) }
                }
            }
            let cOmega: Float = 1.72
            for _ in 0..<110 {
                for ci in cMaskedList {
                    let cx = ci % cw, cy = ci / cw
                    var sR: Float = 0, sG: Float = 0, sB: Float = 0, sA: Float = 0, cnt: Float = 0
                    if cx > 0 { let n = ci - 1; sR += cR[n]; sG += cG[n]; sB += cB[n]; sA += cA[n]; cnt += 1 }
                    if cx + 1 < cw { let n = ci + 1; sR += cR[n]; sG += cG[n]; sB += cB[n]; sA += cA[n]; cnt += 1 }
                    if cy > 0 { let n = ci - cw; sR += cR[n]; sG += cG[n]; sB += cB[n]; sA += cA[n]; cnt += 1 }
                    if cy + 1 < ch { let n = ci + cw; sR += cR[n]; sG += cG[n]; sB += cB[n]; sA += cA[n]; cnt += 1 }
                    guard cnt > 0 else { continue }
                    cR[ci] = min(255, max(0, cR[ci] + cOmega * (sR / cnt - cR[ci])))
                    cG[ci] = min(255, max(0, cG[ci] + cOmega * (sG / cnt - cG[ci])))
                    cB[ci] = min(255, max(0, cB[ci] + cOmega * (sB / cnt - cB[ci])))
                    cA[ci] = min(255, max(0, cA[ci] + cOmega * (sA / cnt - cA[ci])))
                }
            }
            for ri in roiMaskedList {
                let rx = Float(ri % roiW) * 0.5, ry = Float(ri / roiW) * 0.5
                let x0 = min(cw - 1, Int(rx)), y0 = min(ch - 1, Int(ry))
                let x1 = min(cw - 1, x0 + 1), y1 = min(ch - 1, y0 + 1)
                let fx = rx - Float(x0), fy = ry - Float(y0)
                let i00 = y0 * cw + x0, i10 = y0 * cw + x1, i01 = y1 * cw + x0, i11 = y1 * cw + x1
                let w00 = (1 - fx) * (1 - fy), w10 = fx * (1 - fy), w01 = (1 - fx) * fy, w11 = fx * fy
                workR[ri] = cR[i00] * w00 + cR[i10] * w10 + cR[i01] * w01 + cR[i11] * w11
                workG[ri] = cG[i00] * w00 + cG[i10] * w10 + cG[i01] * w01 + cG[i11] * w11
                workB[ri] = cB[i00] * w00 + cB[i10] * w10 + cB[i01] * w01 + cB[i11] * w11
                workA[ri] = cA[i00] * w00 + cA[i10] * w10 + cA[i01] * w01 + cA[i11] * w11
            }
        }

        // Full-resolution SOR harmonic refinement.
        let iterations = min(140, max(48, max(maskW, maskH)))
        let omega: Float = 1.68
        for _ in 0..<iterations {
            for idx in roiMaskedList {
                let x = idx % roiW, y = idx / roiW
                var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0, sumA: Float = 0, cnt: Float = 0
                if x > 0 { let n = idx - 1; sumR += workR[n]; sumG += workG[n]; sumB += workB[n]; sumA += workA[n]; cnt += 1 }
                if x + 1 < roiW { let n = idx + 1; sumR += workR[n]; sumG += workG[n]; sumB += workB[n]; sumA += workA[n]; cnt += 1 }
                if y > 0 { let n = idx - roiW; sumR += workR[n]; sumG += workG[n]; sumB += workB[n]; sumA += workA[n]; cnt += 1 }
                if y + 1 < roiH { let n = idx + roiW; sumR += workR[n]; sumG += workG[n]; sumB += workB[n]; sumA += workA[n]; cnt += 1 }
                guard cnt > 0 else { continue }
                workR[idx] = min(255, max(0, workR[idx] + omega * (sumR / cnt - workR[idx])))
                workG[idx] = min(255, max(0, workG[idx] + omega * (sumG / cnt - workG[idx])))
                workB[idx] = min(255, max(0, workB[idx] + omega * (sumB / cnt - workB[idx])))
                workA[idx] = min(255, max(0, workA[idx] + omega * (sumA / cnt - workA[idx])))
            }
        }

        // Step 2: Measure local texture energy on the clean surrounding ring.
        // Flat/smooth regions are already exact after harmonic diffusion; textured
        // photos/patterns use PatchMatch exemplar synthesis to eliminate blurry blotches.
        var edgeEnergySum: Float = 0
        var edgeEnergyCount = 0
        let sampleMinX = max(1, (curMinX - roiMinX) - 18)
        let sampleMaxX = min(roiW - 2, (curMaxX - roiMinX) + 18)
        let sampleMinY = max(1, (curMinY - roiMinY) - 18)
        let sampleMaxY = min(roiH - 2, (curMaxY - roiMinY) + 18)
        for ry in sampleMinY...sampleMaxY {
            let row = ry * roiW
            for rx in sampleMinX...sampleMaxX {
                let idx = row + rx
                guard !roiMask[idx], !roiMask[idx - 1], !roiMask[idx - roiW] else { continue }
                let dx = abs(workR[idx] - workR[idx - 1]) + abs(workG[idx] - workG[idx - 1]) + abs(workB[idx] - workB[idx - 1])
                let dy = abs(workR[idx] - workR[idx - roiW]) + abs(workG[idx] - workG[idx - roiW]) + abs(workB[idx] - workB[idx - roiW])
                edgeEnergySum += (dx + dy) / 6.0
                edgeEnergyCount += 1
            }
        }
        let edgeEnergy = edgeEnergyCount > 20 ? (edgeEnergySum / Float(edgeEnergyCount)) : 0

        if edgeEnergy > 2.2 && roiMaskedList.count <= 95_000 && roiW >= 15 && roiH >= 15 {
            let pRad = (min(maskW, maskH) < 14) ? 2 : (min(roiW, roiH) >= 24 ? 4 : 3)
            let pDia = pRad * 2 + 1
            let pArea = pDia * pDia

            // Prefix sum of mask bits gives O(1) check whether a (2*pRad+1)^2 patch is 100% clean.
            var maskSum = [Int32](repeating: 0, count: (roiW + 1) * (roiH + 1))
            let sw = roiW + 1
            for y in 0..<roiH {
                var rowSum: Int32 = 0
                let dstRow = (y + 1) * sw
                let prevRow = y * sw
                let srcRow = y * roiW
                for x in 0..<roiW {
                    rowSum += roiMask[srcRow + x] ? 1 : 0
                    maskSum[dstRow + x + 1] = maskSum[prevRow + x + 1] + rowSum
                }
            }
            func isValidSourcePatch(cx: Int, cy: Int) -> Bool {
                guard cx >= pRad && cx < roiW - pRad && cy >= pRad && cy < roiH - pRad else { return false }
                let x0 = cx - pRad, y0 = cy - pRad, x1 = cx + pRad + 1, y1 = cy + pRad + 1
                let count = maskSum[y1 * sw + x1] - maskSum[y0 * sw + x1] - maskSum[y1 * sw + x0] + maskSum[y0 * sw + x0]
                return count == 0
            }

            var validSources: [(Int, Int)] = []
            validSources.reserveCapacity(roiCount / 2)
            for y in pRad..<(roiH - pRad) {
                for x in pRad..<(roiW - pRad) where isValidSourcePatch(cx: x, cy: y) {
                    validSources.append((x, y))
                }
            }

            if validSources.count >= 32 {
                let cleanR = workR, cleanG = workG, cleanB = workB
                var rngState: UInt64 = 0x9E3779B97F4A7C15 ^ UInt64(width &* 31 &+ height)
                func nextRand() -> UInt64 {
                    rngState ^= rngState << 13
                    rngState ^= rngState >> 7
                    rngState ^= rngState << 17
                    return rngState
                }

                var nnX = [Int32](repeating: -1, count: roiCount)
                var nnY = [Int32](repeating: -1, count: roiCount)
                var nnCost = [Float](repeating: Float.greatestFiniteMagnitude, count: roiCount)

                // Phase A: Boundary-inward onion-peel exemplar synthesis.
                // Matching ONLY already-known/filled pixels in each patch preserves sharp
                // edges, stripes, and texture phase instead of matching blurry harmonic gray.
                var synthKnown = roiMask.map { !$0 }
                var synthR = workR, synthG = workG, synthB = workB

                func maskedPatchCost(tx: Int, ty: Int, sx: Int, sy: Int, best: Float) -> Float {
                    var ssd: Float = 0
                    var knownCnt: Float = 0
                    for dy in -pRad...pRad {
                        let ty2 = ty + dy
                        guard ty2 >= 0 && ty2 < roiH else { continue }
                        let tRow = ty2 * roiW + tx
                        let sRow = (sy + dy) * roiW + sx
                        for dx in -pRad...pRad {
                            let tx2 = tx + dx
                            guard tx2 >= 0 && tx2 < roiW else { continue }
                            let ti = tRow + dx
                            guard synthKnown[ti] else { continue }
                            let si = sRow + dx
                            let dr = synthR[ti] - cleanR[si]
                            let dg = synthG[ti] - cleanG[si]
                            let db = synthB[ti] - cleanB[si]
                            ssd += dr * dr + dg * dg + db * db
                            knownCnt += 1
                            if knownCnt > 0 && ssd >= best * knownCnt { return best + 1 }
                        }
                    }
                    guard knownCnt > 0 else { return Float.greatestFiniteMagnitude }
                    return ssd / knownCnt
                }

                // Build a compact stride-sampled list of nearby valid source candidates
                // so the very first frontier ring finds exact phase matches quickly.
                let srcStep = max(1, validSources.count / 96)
                var sampledSources: [(Int, Int)] = []
                var siPos = 0
                while siPos < validSources.count {
                    sampledSources.append(validSources[siPos])
                    siPos += srcStep
                }

                var unfilled = roiMaskedList
                var peelPass = 0
                let cardDirs = [(-1, 0), (1, 0), (0, -1), (0, 1)]
                while !unfilled.isEmpty && peelPass < 400 {
                    peelPass += 1
                    var frontier: [(idx: Int, knownNeighbors: Int)] = []
                    var nextUnfilled: [Int] = []
                    nextUnfilled.reserveCapacity(unfilled.count)
                    for idx in unfilled {
                        let tx = idx % roiW, ty = idx / roiW
                        var kn = 0
                        for (dx, dy) in cardDirs {
                            let nx = tx + dx, ny = ty + dy
                            if nx >= 0 && nx < roiW && ny >= 0 && ny < roiH && synthKnown[ny * roiW + nx] {
                                kn += 1
                            }
                        }
                        if kn > 0 {
                            frontier.append((idx, kn))
                        } else {
                            nextUnfilled.append(idx)
                        }
                    }
                    if frontier.isEmpty { break }
                    frontier.sort { $0.knownNeighbors > $1.knownNeighbors }

                    for item in frontier {
                        let idx = item.idx
                        let tx = idx % roiW, ty = idx / roiW
                        var bestC = Float.greatestFiniteMagnitude
                        var bestSX = validSources[0].0, bestSY = validSources[0].1

                        // 1. Propagate shifted offsets from already-synthesized neighbors.
                        for dy in -1...1 {
                            let ny = ty + dy
                            guard ny >= 0 && ny < roiH else { continue }
                            for dx in -1...1 where dx != 0 || dy != 0 {
                                let nx = tx + dx
                                guard nx >= 0 && nx < roiW else { continue }
                                let nIdx = ny * roiW + nx
                                let nsx = Int(nnX[nIdx]), nsy = Int(nnY[nIdx])
                                guard nsx >= 0 else { continue }
                                let candX = nsx - dx, candY = nsy - dy
                                if isValidSourcePatch(cx: candX, cy: candY) {
                                    let c = maskedPatchCost(tx: tx, ty: ty, sx: candX, sy: candY, best: bestC)
                                    if c < bestC { bestC = c; bestSX = candX; bestSY = candY }
                                }
                            }
                        }

                        // 2. If neighbor propagation didn't lock tightly (or on first ring),
                        // test structured candidates + local random probes.
                        if bestC > 24.0 {
                            let probes = (peelPass <= 2) ? sampledSources.count : min(24, sampledSources.count)
                            let startOff = Int(nextRand() % UInt64(max(1, sampledSources.count)))
                            for p in 0..<probes {
                                let pick = sampledSources[(startOff + p) % sampledSources.count]
                                let c = maskedPatchCost(tx: tx, ty: ty, sx: pick.0, sy: pick.1, best: bestC)
                                if c < bestC { bestC = c; bestSX = pick.0; bestSY = pick.1 }
                            }
                            // Refine around the best match with local 3px radius sweep.
                            var radius = 16
                            while radius >= 1 {
                                let span = radius * 2 + 1
                                for _ in 0..<4 {
                                    let candX = bestSX + Int(nextRand() % UInt64(span)) - radius
                                    let candY = bestSY + Int(nextRand() % UInt64(span)) - radius
                                    if isValidSourcePatch(cx: candX, cy: candY) {
                                        let c = maskedPatchCost(tx: tx, ty: ty, sx: candX, sy: candY, best: bestC)
                                        if c < bestC { bestC = c; bestSX = candX; bestSY = candY }
                                    }
                                }
                                radius >>= 1
                            }
                        }

                        nnX[idx] = Int32(bestSX)
                        nnY[idx] = Int32(bestSY)
                        nnCost[idx] = bestC
                        let sIdx = bestSY * roiW + bestSX
                        synthR[idx] = cleanR[sIdx]
                        synthG[idx] = cleanG[sIdx]
                        synthB[idx] = cleanB[sIdx]
                        synthKnown[idx] = true
                    }
                    unfilled = nextUnfilled
                }

                workR = synthR; workG = synthG; workB = synthB

                // Phase B: PatchMatch EM coherence refinement + weighted patch voting
                // removes any meeting-line seam between inward-growing fronts.
                let tMinX = max(pRad, (curMinX - roiMinX) - pRad)
                let tMaxX = min(roiW - 1 - pRad, (curMaxX - roiMinX) + pRad)
                let tMinY = max(pRad, (curMinY - roiMinY) - pRad)
                let tMaxY = min(roiH - 1 - pRad, (curMaxY - roiMinY) + pRad)

                var targetMask = [Bool](repeating: false, count: roiCount)
                var targetPixels: [Int] = []
                for y in tMinY...tMaxY {
                    let row = y * roiW
                    for x in tMinX...tMaxX {
                        let x0 = x - pRad, y0 = y - pRad, x1 = x + pRad + 1, y1 = y + pRad + 1
                        let mCnt = maskSum[y1 * sw + x1] - maskSum[y0 * sw + x1] - maskSum[y1 * sw + x0] + maskSum[y0 * sw + x0]
                        if mCnt > 0 {
                            let idx = row + x
                            targetMask[idx] = true
                            targetPixels.append(idx)
                        }
                    }
                }

                func patchCost(tx: Int, ty: Int, sx: Int, sy: Int, best: Float) -> Float {
                    var ssd: Float = 0
                    for dy in -pRad...pRad {
                        let tRow = (ty + dy) * roiW + tx
                        let sRow = (sy + dy) * roiW + sx
                        for dx in -pRad...pRad {
                            let ti = tRow + dx
                            let si = sRow + dx
                            let dr = workR[ti] - cleanR[si]
                            let dg = workG[ti] - cleanG[si]
                            let db = workB[ti] - cleanB[si]
                            let w: Float = roiMask[ti] ? 1.0 : 2.5
                            ssd += (dr * dr + dg * dg + db * db) * w
                            if ssd >= best { return ssd }
                        }
                    }
                    return ssd
                }

                let srcCount = validSources.count
                for idx in targetPixels where nnX[idx] < 0 {
                    let tx = idx % roiW, ty = idx / roiW
                    var bestC = Float.greatestFiniteMagnitude
                    var bestSX = validSources[0].0, bestSY = validSources[0].1
                    for _ in 0..<8 {
                        let pick = validSources[Int(nextRand() % UInt64(srcCount))]
                        let c = patchCost(tx: tx, ty: ty, sx: pick.0, sy: pick.1, best: bestC)
                        if c < bestC { bestC = c; bestSX = pick.0; bestSY = pick.1 }
                    }
                    nnX[idx] = Int32(bestSX)
                    nnY[idx] = Int32(bestSY)
                    nnCost[idx] = bestC
                }

                let voteStride = (targetPixels.count > 26_000) ? 2 : 1
                let maxSearchRadius = max(roiW, roiH) / 2
                let pmIterations = 3

                var accR = [Float](repeating: 0, count: roiCount)
                var accG = [Float](repeating: 0, count: roiCount)
                var accB = [Float](repeating: 0, count: roiCount)
                var accW = [Float](repeating: 0, count: roiCount)

                for iter in 0..<pmIterations {
                    let reverse = (iter % 2 == 1)
                    let indices: AnySequence<Int> = reverse
                        ? AnySequence(targetPixels.reversed())
                        : AnySequence(targetPixels)

                    for idx in indices {
                        let tx = idx % roiW, ty = idx / roiW
                        var bestX = Int(nnX[idx]), bestY = Int(nnY[idx])
                        var bestC = patchCost(tx: tx, ty: ty, sx: bestX, sy: bestY, best: Float.greatestFiniteMagnitude)

                        let step = reverse ? 1 : -1
                        let nx1 = tx + step
                        if nx1 >= pRad && nx1 < roiW - pRad {
                            let nIdx = ty * roiW + nx1
                            if targetMask[nIdx] {
                                let candX = Int(nnX[nIdx]) - step
                                let candY = Int(nnY[nIdx])
                                if isValidSourcePatch(cx: candX, cy: candY) {
                                    let c = patchCost(tx: tx, ty: ty, sx: candX, sy: candY, best: bestC)
                                    if c < bestC { bestC = c; bestX = candX; bestY = candY }
                                }
                            }
                        }
                        let ny1 = ty + step
                        if ny1 >= pRad && ny1 < roiH - pRad {
                            let nIdx = ny1 * roiW + tx
                            if targetMask[nIdx] {
                                let candX = Int(nnX[nIdx])
                                let candY = Int(nnY[nIdx]) - step
                                if isValidSourcePatch(cx: candX, cy: candY) {
                                    let c = patchCost(tx: tx, ty: ty, sx: candX, sy: candY, best: bestC)
                                    if c < bestC { bestC = c; bestX = candX; bestY = candY }
                                }
                            }
                        }

                        var radius = maxSearchRadius
                        while radius >= 4 {
                            let span = radius * 2 + 1
                            let candX = bestX + Int(nextRand() % UInt64(span)) - radius
                            let candY = bestY + Int(nextRand() % UInt64(span)) - radius
                            if isValidSourcePatch(cx: candX, cy: candY) {
                                let c = patchCost(tx: tx, ty: ty, sx: candX, sy: candY, best: bestC)
                                if c < bestC { bestC = c; bestX = candX; bestY = candY }
                            }
                            radius >>= 1
                        }

                        nnX[idx] = Int32(bestX)
                        nnY[idx] = Int32(bestY)
                        nnCost[idx] = bestC
                    }

                    for ri in roiMaskedList {
                        accR[ri] = 0; accG[ri] = 0; accB[ri] = 0; accW[ri] = 0
                    }
                    let invNorm = 1.0 / Float(pArea * 3)
                    for (tIdxPos, idx) in targetPixels.enumerated() {
                        if voteStride > 1 && (tIdxPos % voteStride != 0) { continue }
                        let tx = idx % roiW, ty = idx / roiW
                        let sx = Int(nnX[idx]), sy = Int(nnY[idx])
                        let mse = nnCost[idx] * invNorm
                        let weight = 1.0 / (1.0 + mse / 120.0)
                        for dy in -pRad...pRad {
                            let tRow = (ty + dy) * roiW + tx
                            let sRow = (sy + dy) * roiW + sx
                            for dx in -pRad...pRad {
                                let ti = tRow + dx
                                guard roiMask[ti] else { continue }
                                let si = sRow + dx
                                accR[ti] += cleanR[si] * weight
                                accG[ti] += cleanG[si] * weight
                                accB[ti] += cleanB[si] * weight
                                accW[ti] += weight
                            }
                        }
                    }
                    for ri in roiMaskedList where accW[ri] > 0 {
                        let invW = 1.0 / accW[ri]
                        workR[ri] = accR[ri] * invW
                        workG[ri] = accG[ri] * invW
                        workB[ri] = accB[ri] * invW
                    }
                }
            }
        }

        // Write repaired pixels back into RGBA buffer.
        for ri in roiMaskedList {
            let rx = ri % roiW, ry = ri / roiW
            let gIdx = (roiMinY + ry) * width + (roiMinX + rx)
            let base = gIdx * 4
            rgba[base] = UInt8(min(255, max(0, Int(workR[ri].rounded()))))
            rgba[base + 1] = UInt8(min(255, max(0, Int(workG[ri].rounded()))))
            rgba[base + 2] = UInt8(min(255, max(0, Int(workB[ri].rounded()))))
            rgba[base + 3] = UInt8(min(255, max(0, Int(workA[ri].rounded()))))
        }
    }

    private static func nsColor(fromHex raw: String) -> NSColor {
        let hex = raw.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        guard hex.count == 6, Scanner(string: hex).scanHexInt64(&value) else { return .white }
        return NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255.0,
            green: CGFloat((value >> 8) & 0xFF) / 255.0,
            blue: CGFloat(value & 0xFF) / 255.0,
            alpha: 1.0
        )
    }
}

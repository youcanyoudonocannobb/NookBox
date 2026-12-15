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
    var text: String = "NookBox"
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
    static func removeWatermark(
        from image: NSImage,
        shapes: [WatermarkMaskShape],
        mode: WatermarkRemovalMode = .smartAlpha
    ) -> NSImage? {
        guard !shapes.isEmpty,
              let cgSource = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return image
        }
        let width = cgSource.width
        let height = cgSource.height
        guard width > 2, height > 2 else { return image }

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
        guard !maskedIndices.isEmpty else { return image }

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
                removeSingleSemiTransparentWatermark(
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
        return NSImage(cgImage: outputCG, size: NSSize(width: width, height: height))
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

        // Downsample luminance residual for fast 2D FFT autocorrelation on large/Retina images.
        let ds = max(1, Int(ceil(Double(max(width, height)) / 780.0)))
        let dw = width / ds
        let dh = height / ds
        guard dw >= 64, dh >= 64 else { return false }
        let dCount = dw * dh
        var resid = [Float](repeating: 0, count: dCount)
        var mean: Float = 0
        for y in 0..<dh {
            let sy = y * ds
            for x in 0..<dw {
                let sx = x * ds
                let i = sy * width + sx
                let d = max(-75.0, min(75.0, lum[i] - bgLum0[i]))
                resid[y * dw + x] = d
                mean += d
            }
        }
        mean /= Float(dCount)
        for i in 0..<dCount { resid[i] -= mean }

        let fftW = nextPow2(dw * 2)
        let fftH = nextPow2(dh * 2)
        let log2W = vDSP_Length(Int(round(log2(Double(fftW)))))
        let log2H = vDSP_Length(Int(round(log2(Double(fftH)))))
        let fftCount = fftW * fftH
        guard let setup = vDSP_create_fftsetup(max(log2W, log2H), FFTRadix(kFFTRadix2)) else { return false }
        defer { vDSP_destroy_fftsetup(setup) }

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
        for dy in 0...maxLagY {
            let xStart = (dy == 0) ? minLag : -maxLagX
            for dx in xStart...maxLagX {
                if abs(dx) < minLag && abs(dy) < minLag { continue }
                let val = acf[(dy + maxLagY) * acfW + (dx + maxLagX)]
                guard val > 0.032 else { continue }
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
                // Reject 1D horizontal/vertical UI border ridges by comparing against all 4 axes.
                let hBg = 0.5 * (rawACF(dx: dx - ring, dy: dy) + rawACF(dx: dx + ring, dy: dy))
                let vBg = 0.5 * (rawACF(dx: dx, dy: dy - ring) + rawACF(dx: dx, dy: dy + ring))
                let d1Bg = 0.5 * (rawACF(dx: dx - ring, dy: dy - ring) + rawACF(dx: dx + ring, dy: dy + ring))
                let d2Bg = 0.5 * (rawACF(dx: dx - ring, dy: dy + ring) + rawACF(dx: dx + ring, dy: dy - ring))
                let prominence = val - max(max(hBg, vBg), max(d1Bg, d2Bg))
                guard prominence > 0.022 else { continue }
                let xm = rawACF(dx: dx - 1, dy: dy), xp = rawACF(dx: dx + 1, dy: dy)
                let ym = rawACF(dx: dx, dy: dy - 1), yp = rawACF(dx: dx, dy: dy + 1)
                let denX = xm - 2 * val + xp, denY = ym - 2 * val + yp
                let offX = abs(denX) > 1e-6 ? max(-0.5, min(0.5, 0.5 * (xm - xp) / denX)) : 0
                let offY = abs(denY) > 1e-6 ? max(-0.5, min(0.5, 0.5 * (ym - yp) / denY)) : 0
                peaks.append(Peak(dx: dx, dy: dy, score: prominence, subX: Float(dx) + offX, subY: Float(dy) + offY))
            }
        }
        peaks.sort { $0.score > $1.score }
        guard peaks.count >= 2 else { return false }

        let strongThreshold = max(0.032, peaks[0].score * 0.42)
        let minCandidateDist = Float(max(20, 30 / ds))
        let candidates = Array(peaks.filter { $0.score >= strongThreshold && hypot($0.subX, $0.subY) >= minCandidateDist }
            .sorted { hypot($0.subX, $0.subY) < hypot($1.subX, $1.subY) }
            .prefix(24))
        guard candidates.count >= 2 else { return false }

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

        var bestPair: (Peak, Peak)? = nil
        var bestLatticeScore: Float = -1
        for i in 0..<candidates.count {
            let aVec = candidates[i], lenA = hypot(aVec.subX, aVec.subY)
            for j in (i + 1)..<candidates.count {
                let bVec = candidates[j], lenB = hypot(bVec.subX, bVec.subY)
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
                // A genuine 2D lattice must have at least one off-axis cross-peak (m != 0 && n != 0)
                // so unrelated 1D UI row periods (e.g. text lines) can never pair with a watermark axis.
                guard inBounds >= 3, hits >= 3, crossInBounds >= 1, crossHits >= 1 else { continue }
                let crossRatio = Float(crossHits) / Float(crossInBounds)
                guard crossHits >= 2 || crossRatio >= 0.45 else { continue }
                let hitRatio = Float(hits) / Float(inBounds)
                let avgCross = crossScore / Float(crossInBounds)
                // Score primarily by 2D cross-peak energy so strong 1D repeating text rows
                // can never outscore the true 2D tiled watermark lattice.
                let score = (avgCross * 0.75 + (sumScore / Float(inBounds)) * 0.25) * hitRatio * crossRatio * (1.0 + 1800.0 / max(1500.0, detAB))
                if score > bestLatticeScore {
                    bestLatticeScore = score
                    bestPair = (aVec, bVec)
                }
            }
        }
        guard let (rawV1, rawV2) = bestPair else { return false }

        let (red1, red2) = gaussReduceLattice((rawV1.subX, rawV1.subY), (rawV2.subX, rawV2.subY))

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

        let initV1 = refineOnDownsampled(red1)
        let initV2 = refineOnDownsampled(red2)

        // Full-resolution multi-harmonic cross-correlation refinement so downsampled
        // FFT vectors (ds >= 2 on Retina images) lock to < 0.03px accuracy across all tiles.
        var fullResid = [Float](repeating: 0, count: count)
        for i in 0..<count {
            fullResid[i] = max(-75.0, min(75.0, lum[i] - bgLum0[i]))
        }
        let rowStride = max(1, height / 520)
        let promRing = max(6, min(14, min(width, height) / 70))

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

        // 2D prominence at full resolution rejects 1D repeating horizontal/vertical UI rows
        // (e.g., list items, code lines, table borders) that form flat autocorrelation ridges.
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

        var (v1x, v1y) = refineAtFullRes(initV1)
        var (v2x, v2y) = refineAtFullRes(initV2)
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
                                buf.append(sampleBilinear(lum, x: gx, y: gy) - sampleBilinear(bgLum0, x: gx, y: gy))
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
            // Ignore extreme opaque UI rows (|val| > 145) that may accidentally align with a tile harmonic.
            if val < -negMax && val > -145.0 { negMax = -val }
            if val > posMax && val < 145.0 { posMax = val }
        }
        let isLight = posMax > negMax
        let peakAbs = max(negMax, posMax)
        guard peakAbs >= 6.0 else { return false }

        // Step 1b: Template-guided subpixel lattice lock.
        // Aligns every individual tile copy directly against the clean canonical
        // watermark template `tileLum` (free of non-repeating UI text/borders) and
        // solves a 2D weighted affine fit for (dv1, dv2), locking lattice vectors
        // to < 0.01px across all tiles even on resized or JPEG-compressed screenshots.
        do {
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
                for b in minB...maxB {
                    for a in minA...maxA {
                        let baseX = Float(a) * v1x + Float(b) * v2x
                        let baseY = Float(a) * v1y + Float(b) * v2y
                        var bestScore: Float = -1e12
                        var bestOx = 0, bestOy = 0
                        var visibleCount = 0
                        for oy in -2...2 {
                            for ox in -2...2 {
                                var dot: Float = 0
                                var vis = 0
                                for pt in tplPts {
                                    let gx = baseX + pt.0 * v1x + pt.1 * v2x + Float(ox)
                                    let gy = baseY + pt.0 * v1y + pt.1 * v2y + Float(oy)
                                    if gx >= 1 && gx < Float(width - 2) && gy >= 1 && gy < Float(height - 2) {
                                        dot += pt.2 * sampleBilinear(fullResid, x: gx, y: gy)
                                        vis += 1
                                    }
                                }
                                if ox == 0 && oy == 0 { visibleCount = vis }
                                let sc = vis >= minVisible ? (dot / Float(vis)) : -1e12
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
        }

        negMax = 0; posMax = 0
        for val in tileLum {
            if val < -negMax && val > -145.0 { negMax = -val }
            if val > posMax && val < 145.0 { posMax = val }
        }
        let finalPeakAbs = max(negMax, posMax)
        guard finalPeakAbs >= 6.0 else { return false }

        // Step 2: Build dilated clean-pixel mask (0 on watermark glyph + 2px margin, 1 elsewhere).
        var tileIsClean = [Float](repeating: 1.0, count: cellCount)
        let supportThresh = max(2.5, min(8.0, finalPeakAbs * 0.10))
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
                    if slope > 0.15 && slope < 0.96 { slopes.append(slope) }
                }
            }
            if !slopes.isEmpty {
                let avgSlope = slopes.reduce(0, +) / Double(slopes.count)
                let estAlpha = max(0.05, min(0.88, 1.0 - avgSlope))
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

        // Step 6: Mathematically invert alpha blend B = (I - al * W) / (1 - al) on maskedIndices.
        // Use the local clean-pixel channel envelope (`envR/G/B`: local clean max for dark
        // watermarks, local clean min for light watermarks) to prevent halo overshoot on
        // non-watermarked/redacted regions without smearing text or colored UI cards.
        let envRadius = max(6, min(14, blurR * 2 / 3))
        let envR = maskedExtremum(chR, mask: imgCleanMask, width: width, height: height, radius: envRadius, isMax: !isLight)
        let envG = maskedExtremum(chG, mask: imgCleanMask, width: width, height: height, radius: envRadius, isMax: !isLight)
        let envB = maskedExtremum(chB, mask: imgCleanMask, width: width, height: height, radius: envRadius, isMax: !isLight)

        func applyUnblend(using alphaTile: [Float], writeTo target: inout [UInt8], indices: [Int]) {
            for idx in indices {
                let x = idx % width
                let y = idx / width
                let fx = Float(x), fy = Float(y)
                var s = (fx * v2y - fy * v2x) / det; s -= floor(s)
                var t = (v1x * fy - v1y * fx) / det; t -= floor(t)
                let al = sampleTile(alphaTile, s: s, t: t)
                let base = idx * 4
                let ir = chR[idx], ig = chG[idx], ib = chB[idx]
                guard al > 0.006 else {
                    target[base] = UInt8(min(255, max(0, Int(ir.rounded()))))
                    target[base + 1] = UInt8(min(255, max(0, Int(ig.rounded()))))
                    target[base + 2] = UInt8(min(255, max(0, Int(ib.rounded()))))
                    continue
                }
                let isFlat = bgFlat[idx]
                let br = bgR[idx], bg = bgG[idx], bb = bgB[idx]
                if isFlat {
                    let ur = estW[0] - br, ug = estW[1] - bg, ub = estW[2] - bb
                    let uSq = ur * ur + ug * ug + ub * ub
                    if uSq > 250.0 {
                        let localProj = ((ir - br) * ur + (ig - bg) * ug + (ib - bb) * ub) / uSq
                        if localProj < 0.010 && abs(ir - br) + abs(ig - bg) + abs(ib - bb) < 18 {
                            target[base] = UInt8(min(255, max(0, Int(ir.rounded()))))
                            target[base + 1] = UInt8(min(255, max(0, Int(ig.rounded()))))
                            target[base + 2] = UInt8(min(255, max(0, Int(ib.rounded()))))
                            continue
                        }
                    }
                }
                let inv = 1.0 / max(0.08, 1.0 - al)
                var r = (ir - al * estW[0]) * inv
                var g = (ig - al * estW[1]) * inv
                var b = (ib - al * estW[2]) * inv
                if isFlat {
                    if !isLight {
                        if ir <= br + 4 && r > br + 4 { r = br }
                        if ig <= bg + 4 && g > bg + 4 { g = bg }
                        if ib <= bb + 4 && b > bb + 4 { b = bb }
                    } else {
                        if ir >= br - 4 && r < br - 4 { r = br }
                        if ig >= bg - 4 && g < bg - 4 { g = bg }
                        if ib >= bb - 4 && b < bb - 4 { b = bb }
                    }
                } else {
                    if !isLight {
                        let hiR = max(ir, envR[idx] + 2), hiG = max(ig, envG[idx] + 2), hiB = max(ib, envB[idx] + 2)
                        if r > hiR { r = hiR }
                        if g > hiG { g = hiG }
                        if b > hiB { b = hiB }
                    } else {
                        let loR = min(ir, envR[idx] - 2), loG = min(ig, envG[idx] - 2), loB = min(ib, envB[idx] - 2)
                        if r < loR { r = loR }
                        if g < loG { g = loG }
                        if b < loB { b = loB }
                    }
                }
                target[base] = UInt8(min(255, max(0, Int(r.rounded()))))
                target[base + 1] = UInt8(min(255, max(0, Int(g.rounded()))))
                target[base + 2] = UInt8(min(255, max(0, Int(b.rounded()))))
            }
        }

        // Pass 1 unblend across full image copy for cross-tile residual measurement.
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

        // Apply final sharpened alpha matte directly on the original pixels inside `maskedIndices`.
        applyUnblend(using: refinedTileAlpha, writeTo: &rgba, indices: maskedIndices)

        // Step 7: Edge-preserving clean-neighbor fringe polish strictly inside the known
        // watermark mask (`imgCleanMask == 0`) & `maskedIndices`. Uses the median of nearby
        // clean pixels instead of a box blur so it cleans JPEG ringing and subpixel hinting
        // traces even 2px away from black text without smearing step edges or text anti-aliasing.
        var peakTileAlpha: Float = 0
        for al in refinedTileAlpha where al > peakTileAlpha { peakTileAlpha = al }
        let maxFlatFringeProj = min(0.44, max(0.28, peakTileAlpha * 1.15 + 0.06))
        let maxNearTextFringeProj = min(0.16, max(0.08, peakTileAlpha * 0.52))
        let textEdgeGuard = max(80.0, finalPeakAbs * 1.95)

        var outR = [Float](repeating: 0, count: count)
        var outG = [Float](repeating: 0, count: count)
        var outB = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let b = i * 4
            outR[i] = Float(rgba[b]); outG[i] = Float(rgba[b + 1]); outB[i] = Float(rgba[b + 2])
        }

        let cleanR = max(5, min(7, blurR / 2))
        var nR: [Float] = [], nG: [Float] = [], nB: [Float] = []
        nR.reserveCapacity(128); nG.reserveCapacity(128); nB.reserveCapacity(128)

        for idx in maskedIndices {
            guard imgCleanMask[idx] < 0.5 else { continue }
            let base = idx * 4
            let ir = outR[idx], ig = outG[idx], ib = outB[idx]
            let x = idx % width
            let y = idx / width
            let y0 = max(0, y - cleanR), y1 = min(height - 1, y + cleanR)
            let x0 = max(0, x - cleanR), x1 = min(width - 1, x + cleanR)

            // Fast first pass: compute clean-neighbor mean & min/max spread.
            var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0
            var minR: Float = 255, minG: Float = 255, minB: Float = 255
            var maxR: Float = 0, maxG: Float = 0, maxB: Float = 0
            var nCount = 0
            for ny in y0...y1 {
                let rOff = ny * width
                for nx in x0...x1 {
                    let nIdx = rOff + nx
                    if imgCleanMask[nIdx] > 0.5 {
                        let r = outR[nIdx], g = outG[nIdx], b = outB[nIdx]
                        sumR += r; sumG += g; sumB += b
                        if r < minR { minR = r }; if r > maxR { maxR = r }
                        if g < minG { minG = g }; if g > maxG { maxG = g }
                        if b < minB { minB = b }; if b > maxB { maxB = b }
                        nCount += 1
                    }
                }
            }
            guard nCount >= 6 else { continue }

            let br: Float, bg: Float, bb: Float
            let isPureFlatBg: Bool
            if (maxR - minR) + (maxG - minG) + (maxB - minB) <= 20.0 {
                let invN = 1.0 / Float(nCount)
                br = sumR * invN; bg = sumG * invN; bb = sumB * invN
                isPureFlatBg = true
            } else {
                nR.removeAll(keepingCapacity: true)
                nG.removeAll(keepingCapacity: true)
                nB.removeAll(keepingCapacity: true)
                for ny in y0...y1 {
                    let rOff = ny * width
                    for nx in x0...x1 {
                        let nIdx = rOff + nx
                        if imgCleanMask[nIdx] > 0.5 {
                            nR.append(outR[nIdx]); nG.append(outG[nIdx]); nB.append(outB[nIdx])
                        }
                    }
                }
                nR.sort(); nG.sort(); nB.sort()
                br = nR[nCount / 2]; bg = nG[nCount / 2]; bb = nB[nCount / 2]
                var inliers = 0
                var maxCleanL1: Float = 0
                for ny in y0...y1 {
                    let rOff = ny * width
                    for nx in x0...x1 {
                        let nIdx = rOff + nx
                        if imgCleanMask[nIdx] > 0.5 {
                            let l1 = abs(outR[nIdx] - br) + abs(outG[nIdx] - bg) + abs(outB[nIdx] - bb)
                            if l1 > maxCleanL1 { maxCleanL1 = l1 }
                            if l1 <= 14.0 {
                                inliers += 1
                            }
                        }
                    }
                }
                let inlierRatio = Float(inliers) / Float(nCount)
                guard inlierRatio >= 0.62 else { continue }
                // Only treat surroundings as pure flat if ZERO clean neighbors are dark text/edges.
                isPureFlatBg = (maxCleanL1 <= 24.0)
            }

            let dr = ir - br, dg = ig - bg, db = ib - bb
            let dMag = sqrt(dr * dr + dg * dg + db * db)
            guard dMag > 1.5 else { continue }
            let ur = estW[0] - br, ug = estW[1] - bg, ub = estW[2] - bb
            let uSq = ur * ur + ug * ug + ub * ub
            guard uSq > 200.0 else { continue }
            let proj = (dr * ur + dg * ug + db * ub) / uSq
            let pr = dr - proj * ur, pg = dg - proj * ug, pb = db - proj * ub
            let perp = sqrt(pr * pr + pg * pg + pb * pb)

            if isPureFlatBg {
                // Rule A: Clean surroundings are 100% uniform (no text/borders nearby).
                // Remove JPEG/subpixel residuals along the watermark color line, while still
                // guarding any real high-contrast text/icon pixel overlapping the watermark mask.
                guard proj > -0.08 && proj < maxFlatFringeProj && perp < max(14.0, 0.44 * dMag) else { continue }
                var nearHighContrast = false
                let gy0 = max(0, y - 1), gy1 = min(height - 1, y + 1)
                let gx0 = max(0, x - 1), gx1 = min(width - 1, x + 1)
                for ny in gy0...gy1 where !nearHighContrast {
                    let rOff = ny * width
                    for nx in gx0...gx1 {
                        let nIdx = rOff + nx
                        let nr = outR[nIdx] - br, ng = outG[nIdx] - bg, nb = outB[nIdx] - bb
                        let nMag = sqrt(nr * nr + ng * ng + nb * nb)
                        if nMag > textEdgeGuard {
                            let nProj = (nr * ur + ng * ug + nb * ub) / uSq
                            let nPerp = sqrt((nr - nProj * ur) * (nr - nProj * ur) + (ng - nProj * ug) * (ng - nProj * ug) + (nb - nProj * ub) * (nb - nProj * ub))
                            if nProj > maxFlatFringeProj || nProj < -0.15 || nPerp > max(22.0, 0.42 * nMag) {
                                nearHighContrast = true
                                break
                            }
                        }
                    }
                }
                if nearHighContrast { continue }
            } else {
                // Rule B: Real text or UI elements exist nearby — only polish faint resampling
                // fringes and strictly protect any pixel bordering real content in 3x3.
                guard dMag < 38.0 && proj > -0.06 && proj < maxNearTextFringeProj && perp < max(11.0, 0.38 * dMag) else { continue }
                var nearContent = false
                let gy0 = max(0, y - 1), gy1 = min(height - 1, y + 1)
                let gx0 = max(0, x - 1), gx1 = min(width - 1, x + 1)
                for ny in gy0...gy1 where !nearContent {
                    let rOff = ny * width
                    for nx in gx0...gx1 {
                        let nIdx = rOff + nx
                        let nr = outR[nIdx] - br, ng = outG[nIdx] - bg, nb = outB[nIdx] - bb
                        if nr * nr + ng * ng + nb * nb > 45.0 * 45.0 {
                            nearContent = true
                            break
                        }
                    }
                }
                if nearContent { continue }
            }

            rgba[base] = UInt8(min(255, max(0, Int(br.rounded()))))
            rgba[base + 1] = UInt8(min(255, max(0, Int(bg.rounded()))))
            rgba[base + 2] = UInt8(min(255, max(0, Int(bb.rounded()))))
        }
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
    ) {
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
        // Weight histogram votes by rho so faint UI borders/compression ripples
        // (rho ~ 0.05) never outvote the actual watermark strokes (rho ~ 0.15..0.60).
        let binCount = 32 // Covers rho in [0.08, 0.74]
        var darkBins = [Float](repeating: 0, count: binCount)
        var lightBins = [Float](repeating: 0, count: binCount)
        var darkTotal: Float = 0
        var lightTotal: Float = 0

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
            if dL < -14.0 {
                let rho = -dL / max(32.0, lM)
                if rho >= 0.08 && rho <= 0.74 {
                    let bin = min(binCount - 1, Int(((rho - 0.08) / 0.66) * Float(binCount)))
                    darkBins[bin] += rho
                    darkTotal += rho
                }
            } else if dL > 14.0 {
                let rho = dL / max(32.0, 255.0 - lM)
                if rho >= 0.08 && rho <= 0.74 {
                    let bin = min(binCount - 1, Int(((rho - 0.08) / 0.66) * Float(binCount)))
                    lightBins[bin] += rho
                    lightTotal += rho
                }
            }
        }

        let totalCandidates = darkTotal + lightTotal
        guard totalCandidates > 0 else { return }

        let isLightWatermark = lightTotal > darkTotal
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
        let rhoPeak = 0.08 + (Float(bestBin) + 0.5) / Float(binCount) * 0.66
        let maxAllowedAlpha = min(0.80, rhoPeak * 1.48 + 0.07)

        // Pass 2: Estimate watermark color W from pixels clustered near rhoPeak.
        var sumWR: Float = 0, sumWG: Float = 0, sumWB: Float = 0
        var wCount: Float = 0
        let lowRho = max(0.04, rhoPeak * 0.60)
        let highRho = min(0.75, rhoPeak * 1.38 + 0.04)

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
    }

    /// Boundary-seeded inward propagation + SOR harmonic diffusion for solid,
    /// fully opaque watermarks/stickers where no underlying content remains.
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
        // Step 1: Breadth-first inward propagation from known boundary pixels
        // seeds every masked pixel with clean surrounding colors.
        var filled = [Bool](repeating: true, count: width * height)
        for idx in maskedIndices { filled[idx] = false }

        var workR = [Float](repeating: 0, count: width * height)
        var workG = [Float](repeating: 0, count: width * height)
        var workB = [Float](repeating: 0, count: width * height)
        var workA = [Float](repeating: 0, count: width * height)

        let pad = 4
        let roiMinX = max(0, minX - pad)
        let roiMaxX = min(width - 1, maxX + pad)
        let roiMinY = max(0, minY - pad)
        let roiMaxY = min(height - 1, maxY + pad)

        for y in roiMinY...roiMaxY {
            let rowOffset = y * width
            for x in roiMinX...roiMaxX {
                let idx = rowOffset + x
                let base = idx * 4
                workR[idx] = Float(rgba[base])
                workG[idx] = Float(rgba[base + 1])
                workB[idx] = Float(rgba[base + 2])
                workA[idx] = Float(rgba[base + 3])
            }
        }

        var remaining = maskedIndices
        let neighborOffsets = [(-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)]
        let neighborWeights: [Float] = [1.0, 1.0, 1.0, 1.0, 0.7, 0.7, 0.7, 0.7]

        var safetyPasses = 0
        while !remaining.isEmpty && safetyPasses < 600 {
            safetyPasses += 1
            var newlyFilled: [(Int, Float, Float, Float, Float)] = []
            var stillRemaining: [Int] = []
            stillRemaining.reserveCapacity(remaining.count)

            for idx in remaining {
                let x = idx % width
                let y = idx / width
                var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0, sumA: Float = 0, totalW: Float = 0
                for k in 0..<8 {
                    let nx = x + neighborOffsets[k].0
                    let ny = y + neighborOffsets[k].1
                    guard nx >= 0, nx < width, ny >= 0, ny < height else { continue }
                    let nIdx = ny * width + nx
                    if filled[nIdx] {
                        let w = neighborWeights[k]
                        sumR += workR[nIdx] * w
                        sumG += workG[nIdx] * w
                        sumB += workB[nIdx] * w
                        sumA += workA[nIdx] * w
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
                workR[idx] = r
                workG[idx] = g
                workB[idx] = b
                workA[idx] = a
                filled[idx] = true
            }
            remaining = stillRemaining
        }

        // Step 2: Successive Over-Relaxation (SOR) harmonic smoothing eliminates
        // seams and preserves smooth gradients across the repaired region.
        let iterations = min(90, max(28, (max(maxX - minX, maxY - minY)) / 2))
        let omega: Float = 1.65
        for _ in 0..<iterations {
            for idx in maskedIndices {
                let x = idx % width
                let y = idx / width
                var sumR: Float = 0, sumG: Float = 0, sumB: Float = 0, sumA: Float = 0, count: Float = 0
                if x > 0 {
                    let n = idx - 1; sumR += workR[n]; sumG += workG[n]; sumB += workB[n]; sumA += workA[n]; count += 1
                }
                if x + 1 < width {
                    let n = idx + 1; sumR += workR[n]; sumG += workG[n]; sumB += workB[n]; sumA += workA[n]; count += 1
                }
                if y > 0 {
                    let n = idx - width; sumR += workR[n]; sumG += workG[n]; sumB += workB[n]; sumA += workA[n]; count += 1
                }
                if y + 1 < height {
                    let n = idx + width; sumR += workR[n]; sumG += workG[n]; sumB += workB[n]; sumA += workA[n]; count += 1
                }
                guard count > 0 else { continue }
                let avgR = sumR / count
                let avgG = sumG / count
                let avgB = sumB / count
                let avgA = sumA / count
                workR[idx] = min(255, max(0, workR[idx] + omega * (avgR - workR[idx])))
                workG[idx] = min(255, max(0, workG[idx] + omega * (avgG - workG[idx])))
                workB[idx] = min(255, max(0, workB[idx] + omega * (avgB - workB[idx])))
                workA[idx] = min(255, max(0, workA[idx] + omega * (avgA - workA[idx])))
            }
        }

        // Write repaired pixels back into RGBA buffer.
        for idx in maskedIndices {
            let base = idx * 4
            rgba[base] = UInt8(min(255, max(0, Int(workR[idx].rounded()))))
            rgba[base + 1] = UInt8(min(255, max(0, Int(workG[idx].rounded()))))
            rgba[base + 2] = UInt8(min(255, max(0, Int(workB[idx].rounded()))))
            rgba[base + 3] = UInt8(min(255, max(0, Int(workA[idx].rounded()))))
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

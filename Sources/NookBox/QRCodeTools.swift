import AppKit
import CoreImage
import Vision

enum QRCodeTools {
    /// Payloads of every QR code in the image, in reading order and without
    /// duplicates. Empty when the image holds none.
    static func codes(in image: CGImage) -> [String] {
        var seen = Set<String>()
        var payloads: [String] = []

        func collect(_ values: [String]) {
            for raw in values {
                let payload = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !payload.isEmpty, seen.insert(payload).inserted {
                    payloads.append(payload)
                }
            }
        }

        let ciContext = CIContext(options: nil)
        let ciDetector = CIDetector(
            ofType: CIDetectorTypeQRCode,
            context: ciContext,
            options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]
        )

        // Pass 1: Vision handles center logos, tight crops, and slight skew much
        // better than CIDetector alone; merge CIDetector as a fast backup.
        collect(visionCodes(in: image))
        collect(ciCodes(in: image, detector: ciDetector))
        if !payloads.isEmpty { return payloads }

        // Pass 2: Add a generous white quiet zone and upscale small captures so
        // tightly cropped screenshots still satisfy QR finder-margin rules.
        let minScale = max(image.width, image.height) < 420 ? 2 : 1
        if let padded = paddedImage(image, padRatio: 0.18, scale: minScale, inverted: false) {
            collect(visionCodes(in: padded))
            collect(ciCodes(in: padded, detector: ciDetector))
            if !payloads.isEmpty { return payloads }
        }

        // Pass 3: Binarized high-contrast variants remove colored outer borders
        // and color noise around embedded center logos.
        for threshold: UInt8 in [128, 160, 96] {
            if let binarized = binarizedImage(image, threshold: threshold, padRatio: 0.18, scale: 2) {
                collect(visionCodes(in: binarized))
                collect(ciCodes(in: binarized, detector: ciDetector))
                if !payloads.isEmpty { return payloads }
            }
        }

        // Pass 4: Inverted luminance handles light-on-dark QR codes.
        if let inverted = paddedImage(image, padRatio: 0.18, scale: minScale, inverted: true) {
            collect(visionCodes(in: inverted))
            collect(ciCodes(in: inverted, detector: ciDetector))
        }

        return payloads
    }

    /// The payload as a link that can be opened, or nil when it is plain text
    /// (a Wi-Fi or contact code) that no browser can open.
    static func link(for payload: String) -> URL? {
        // URL(string:) accepts anything with a colon, so "WIFI:S:..." parses as
        // a URL with scheme "WIFI". Only web schemes open in the browser.
        guard let url = URL(string: payload),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private static func visionCodes(in image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations = (request.results ?? []).sorted { lhs, rhs in
            if abs(lhs.boundingBox.maxY - rhs.boundingBox.maxY) > 0.05 {
                return lhs.boundingBox.maxY > rhs.boundingBox.maxY
            }
            return lhs.boundingBox.minX < rhs.boundingBox.minX
        }
        return observations.compactMap(\.payloadStringValue)
    }

    private static func ciCodes(in image: CGImage, detector: CIDetector?) -> [String] {
        guard let detector else { return [] }
        return detector.features(in: CIImage(cgImage: image)).compactMap { feature in
            guard let code = feature as? CIQRCodeFeature,
                  let payload = code.messageString else { return nil }
            return payload
        }
    }

    private static func paddedImage(_ image: CGImage, padRatio: CGFloat, scale: Int,
                                    inverted: Bool) -> CGImage? {
        let sourceWidth = image.width
        let sourceHeight = image.height
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let prepared: CGImage
        if inverted {
            guard let srcCtx = CGContext(
                data: nil, width: sourceWidth, height: sourceHeight, bitsPerComponent: 8,
                bytesPerRow: sourceWidth * 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ), let data = srcCtx.data else { return nil }
            srcCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            srcCtx.fill(CGRect(x: 0, y: 0, width: sourceWidth, height: sourceHeight))
            srcCtx.draw(image, in: CGRect(x: 0, y: 0, width: sourceWidth, height: sourceHeight))
            let ptr = data.assumingMemoryBound(to: UInt8.self)
            let count = sourceWidth * sourceHeight * 4
            for i in stride(from: 0, to: count, by: 4) {
                ptr[i] = 255 &- ptr[i]
                ptr[i + 1] = 255 &- ptr[i + 1]
                ptr[i + 2] = 255 &- ptr[i + 2]
                ptr[i + 3] = 255
            }
            guard let made = srcCtx.makeImage() else { return nil }
            prepared = made
        } else {
            prepared = image
        }
        let outW = sourceWidth * max(1, scale)
        let outH = sourceHeight * max(1, scale)
        let pad = max(20, Int((CGFloat(max(outW, outH)) * padRatio).rounded(.up)))
        let totalW = outW + pad * 2
        let totalH = outH + pad * 2
        guard let outCtx = CGContext(
            data: nil, width: totalW, height: totalH, bitsPerComponent: 8,
            bytesPerRow: totalW * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        outCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        outCtx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))
        outCtx.interpolationQuality = scale > 1 ? .high : .none
        outCtx.draw(prepared, in: CGRect(x: pad, y: pad, width: outW, height: outH))
        return outCtx.makeImage()
    }

    private static func binarizedImage(_ image: CGImage, threshold: UInt8,
                                       padRatio: CGFloat, scale: Int) -> CGImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let srcCtx = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let srcData = srcCtx.data else { return nil }
        srcCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        srcCtx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        srcCtx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let ptr = srcData.assumingMemoryBound(to: UInt8.self)
        let cutoff = Double(threshold)
        let count = width * height * 4
        for i in stride(from: 0, to: count, by: 4) {
            let lum = 0.299 * Double(ptr[i]) + 0.587 * Double(ptr[i + 1]) + 0.114 * Double(ptr[i + 2])
            let value: UInt8 = lum < cutoff ? 0 : 255
            ptr[i] = value
            ptr[i + 1] = value
            ptr[i + 2] = value
            ptr[i + 3] = 255
        }
        guard let binary = srcCtx.makeImage() else { return nil }
        let outW = width * max(1, scale)
        let outH = height * max(1, scale)
        let pad = max(20, Int((CGFloat(max(outW, outH)) * padRatio).rounded(.up)))
        let totalW = outW + pad * 2
        let totalH = outH + pad * 2
        guard let outCtx = CGContext(
            data: nil, width: totalW, height: totalH, bitsPerComponent: 8,
            bytesPerRow: totalW * 4, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        outCtx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        outCtx.fill(CGRect(x: 0, y: 0, width: totalW, height: totalH))
        outCtx.interpolationQuality = .none
        outCtx.draw(binary, in: CGRect(x: pad, y: pad, width: outW, height: outH))
        return outCtx.makeImage()
    }
}

// MARK: - QR Code Generator (CaoLiao-inspired)

enum QRCodeGenerator {
    enum ErrorCorrection: String, CaseIterable, Identifiable, Hashable {
        case low = "L"
        case medium = "M"
        case quartile = "Q"
        case high = "H"

        var id: String { rawValue }

        var label: String {
            switch self {
            case .low: return "L · 7%"
            case .medium: return "M · 15%"
            case .quartile: return "Q · 25%"
            case .high: return "H · 30%"
            }
        }
    }

    enum ModuleStyle: String, CaseIterable, Identifiable, Hashable {
        case square
        case rounded
        case dots

        var id: String { rawValue }

        var title: String {
            switch self {
            case .square: return "方块"
            case .rounded: return "圆角"
            case .dots: return "圆点"
            }
        }
    }

    enum EyeStyle: String, CaseIterable, Identifiable, Hashable {
        case square
        case rounded
        case circle

        var id: String { rawValue }

        var title: String {
            switch self {
            case .square: return "直角"
            case .rounded: return "圆角"
            case .circle: return "圆环"
            }
        }
    }

    enum QuietZone: Int, CaseIterable, Identifiable, Hashable {
        case tight = 2
        case standard = 4
        case wide = 6

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .tight: return "紧凑"
            case .standard: return "标准"
            case .wide: return "宽边距"
            }
        }
    }

    enum ExportSize: Int, CaseIterable, Identifiable, Hashable {
        case small = 256
        case medium = 512
        case large = 1024

        var id: Int { rawValue }
        var label: String { "\(rawValue) px" }
    }

    struct ColorPreset: Identifiable, Hashable {
        let id: String
        let title: String
        let foregroundHex: String
        let backgroundHex: String
    }

    static let colorPresets: [ColorPreset] = [
        ColorPreset(id: "classic", title: "经典黑", foregroundHex: "111827", backgroundHex: "FFFFFF"),
        ColorPreset(id: "cobalt", title: "深海蓝", foregroundHex: "0C6EF3", backgroundHex: "FFFFFF"),
        ColorPreset(id: "forest", title: "森林绿", foregroundHex: "0D7A5F", backgroundHex: "FFFFFF"),
        ColorPreset(id: "vermilion", title: "朱砂红", foregroundHex: "C93636", backgroundHex: "FFFFFF"),
        ColorPreset(id: "amber", title: "琥珀棕", foregroundHex: "8F4D12", backgroundHex: "FFFDF8"),
        ColorPreset(id: "indigo", title: "深靛紫", foregroundHex: "4338CA", backgroundHex: "FFFFFF")
    ]

    struct Options {
        var content: String
        var errorCorrection: ErrorCorrection = .medium
        var moduleStyle: ModuleStyle = .square
        var eyeStyle: EyeStyle = .square
        var foregroundHex: String = "111827"
        var backgroundHex: String = "FFFFFF"
        var quietZoneModules: Int = QuietZone.standard.rawValue
        var exportSize: Int = ExportSize.medium.rawValue
        var logo: CGImage? = nil
        var logoPNGData: Data? = nil
        var logoScale: CGFloat = 0.21
        var caption: String = ""
    }

    /// Extracts the pure M x M QR code module matrix (top-to-bottom rows,
    /// left-to-right columns), trimming any white quiet-zone border emitted by
    /// CoreImage so caller-controlled quiet zones and finder styles align cleanly.
    static func matrix(for content: String, correctionLevel: ErrorCorrection = .medium) -> [[Bool]]? {
        guard !content.isEmpty, let data = content.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue(correctionLevel.rawValue, forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }
        let extent = output.extent.integral
        let width = Int(extent.width)
        let height = Int(extent.height)
        guard width > 0, height > 0 else { return nil }

        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        context.render(
            output,
            toBitmap: &bytes,
            rowBytes: width * 4,
            bounds: extent,
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        var raw = Array(repeating: Array(repeating: false, count: width), count: height)
        var minRow = height, maxRow = -1, minCol = width, maxCol = -1
        for row in 0..<height {
            for col in 0..<width {
                let offset = (row * width + col) * 4
                let dark = bytes[offset] < 128
                raw[row][col] = dark
                if dark {
                    if row < minRow { minRow = row }
                    if row > maxRow { maxRow = row }
                    if col < minCol { minCol = col }
                    if col > maxCol { maxCol = col }
                }
            }
        }
        guard maxRow >= minRow, maxCol >= minCol else { return nil }
        let trimmedHeight = maxRow - minRow + 1
        let trimmedWidth = maxCol - minCol + 1
        guard trimmedHeight == trimmedWidth, trimmedHeight >= 21 else { return nil }
        return (minRow...maxRow).map { row in
            Array(raw[row][minCol...maxCol])
        }
    }

    static func render(options: Options) -> CGImage? {
        guard let grid = matrix(for: options.content, correctionLevel: options.errorCorrection) else {
            return nil
        }
        let count = grid.count
        let quiet = max(1, options.quietZoneModules)
        let totalModules = count + quiet * 2
        let qrSize = CGFloat(max(128, options.exportSize))
        let trimmedCaption = options.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let captionFontSize = max(13, (qrSize * 0.044).rounded())
        let captionHeight: CGFloat = trimmedCaption.isEmpty ? 0 : (captionFontSize * 2.1).rounded()
        let canvasWidth = Int(qrSize.rounded())
        let canvasHeight = Int((qrSize + captionHeight).rounded())

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: canvasWidth,
            height: canvasHeight,
            bitsPerComponent: 8,
            bytesPerRow: canvasWidth * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        let fgColor = NSColor(hex: options.foregroundHex).cgColor
        let bgColor = NSColor(hex: options.backgroundHex).cgColor

        ctx.setFillColor(bgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))

        // Flip into top-left origin for QR module drawing.
        ctx.saveGState()
        ctx.translateBy(x: 0, y: CGFloat(canvasHeight))
        ctx.scaleBy(x: 1, y: -1)

        let moduleSize = qrSize / CGFloat(totalModules)
        let originOffset = CGFloat(quiet) * moduleSize

        let logoPlateRect: CGRect? = options.logo.map { _ in
            let side = (qrSize * min(max(options.logoScale, 0.14), 0.25)).rounded()
            let plateSide = side + max(8, (moduleSize * 1.1).rounded())
            return CGRect(
                x: (qrSize - plateSide) / 2,
                y: (qrSize - plateSide) / 2,
                width: plateSide,
                height: plateSide
            )
        }

        // Draw data modules outside the 3 finder patterns (and outside logo safe plate).
        ctx.setFillColor(fgColor)
        for row in 0..<count {
            for col in 0..<count {
                guard grid[row][col], !isFinderModule(row: row, col: col, count: count) else { continue }
                let rect = CGRect(
                    x: originOffset + CGFloat(col) * moduleSize,
                    y: originOffset + CGFloat(row) * moduleSize,
                    width: moduleSize,
                    height: moduleSize
                )
                if let logoPlateRect, logoPlateRect.intersects(rect) { continue }
                drawDataModule(in: ctx, rect: rect, style: options.moduleStyle)
            }
        }

        // Draw the 3 7x7 finder patterns cleanly according to eyeStyle.
        let finderOrigins = [(0, 0), (0, count - 7), (count - 7, 0)]
        for (r, c) in finderOrigins {
            let rect = CGRect(
                x: originOffset + CGFloat(c) * moduleSize,
                y: originOffset + CGFloat(r) * moduleSize,
                width: moduleSize * 7,
                height: moduleSize * 7
            )
            drawFinderEye(in: ctx, rect: rect, moduleSize: moduleSize,
                          style: options.eyeStyle, foreground: fgColor, background: bgColor)
        }

        // Draw center logo on a clean rounded background safe plate.
        if let logo = options.logo, let plate = logoPlateRect {
            let plateRadius = max(6, plate.width * 0.18)
            let platePath = CGPath(roundedRect: plate, cornerWidth: plateRadius, cornerHeight: plateRadius, transform: nil)
            ctx.setFillColor(bgColor)
            ctx.addPath(platePath)
            ctx.fillPath()

            let inset = max(4, plate.width * 0.1)
            let target = plate.insetBy(dx: inset, dy: inset)
            let logoRadius = max(4, target.width * 0.16)
            let clipPath = CGPath(roundedRect: target, cornerWidth: logoRadius, cornerHeight: logoRadius, transform: nil)
            ctx.saveGState()
            ctx.addPath(clipPath)
            ctx.clip()
            // Un-flip locally so the logo draws right-side up.
            ctx.translateBy(x: target.minX, y: target.maxY)
            ctx.scaleBy(x: 1, y: -1)
            let drawRect = aspectFillRect(imageSize: CGSize(width: logo.width, height: logo.height),
                                          in: CGRect(origin: .zero, size: target.size))
            ctx.interpolationQuality = .high
            ctx.draw(logo, in: drawRect)
            ctx.restoreGState()
        }

        ctx.restoreGState()

        // Draw optional bottom caption in AppKit bottom-left coordinates.
        if !trimmedCaption.isEmpty, captionHeight > 0 {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            paragraph.lineBreakMode = .byTruncatingTail
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: captionFontSize, weight: .semibold),
                .foregroundColor: NSColor(hex: options.foregroundHex),
                .paragraphStyle: paragraph
            ]
            let attrString = NSAttributedString(string: trimmedCaption, attributes: attributes)
            let textSize = attrString.size()
            let textRect = CGRect(
                x: qrSize * 0.06,
                y: (captionHeight - textSize.height) / 2 + 2,
                width: qrSize * 0.88,
                height: textSize.height + 4
            )
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            attrString.draw(in: textRect)
            NSGraphicsContext.restoreGraphicsState()
        }

        return ctx.makeImage()
    }

    static func renderNSImage(options: Options) -> NSImage? {
        guard let cg = render(options: options) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    static func svg(options: Options) -> String? {
        guard let grid = matrix(for: options.content, correctionLevel: options.errorCorrection) else {
            return nil
        }
        let count = grid.count
        let quiet = max(1, options.quietZoneModules)
        let totalModules = count + quiet * 2
        let qrSize = Double(max(128, options.exportSize))
        let trimmedCaption = options.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        let captionFontSize = max(13.0, (qrSize * 0.044).rounded())
        let captionHeight = trimmedCaption.isEmpty ? 0.0 : (captionFontSize * 2.1).rounded()
        let totalHeight = qrSize + captionHeight
        let moduleSize = qrSize / Double(totalModules)
        let origin = Double(quiet) * moduleSize

        let fg = "#" + sanitizedHex(options.foregroundHex, fallback: "111827")
        let bg = "#" + sanitizedHex(options.backgroundHex, fallback: "FFFFFF")

        let logoPlateRect: CGRect? = (options.logo != nil || options.logoPNGData != nil) ? {
            let side = (qrSize * Double(min(max(options.logoScale, 0.14), 0.25))).rounded()
            let plateSide = side + max(8.0, (moduleSize * 1.1).rounded())
            return CGRect(
                x: (qrSize - plateSide) / 2,
                y: (qrSize - plateSide) / 2,
                width: plateSide,
                height: plateSide
            )
        }() : nil

        var lines: [String] = []
        lines.append(#"<?xml version="1.0" encoding="UTF-8"?>"#)
        lines.append(
            #"<svg xmlns="http://www.w3.org/2000/svg" width="\#(Int(qrSize))" height="\#(Int(totalHeight))" viewBox="0 0 \#(fmt(qrSize)) \#(fmt(totalHeight))">"#
        )
        lines.append(#"  <rect width="100%" height="100%" fill="\#(bg)"/>"#)

        // Data modules
        lines.append(#"  <g fill="\#(fg)">"#)
        for row in 0..<count {
            for col in 0..<count {
                guard grid[row][col], !isFinderModule(row: row, col: col, count: count) else { continue }
                let x = origin + Double(col) * moduleSize
                let y = origin + Double(row) * moduleSize
                let rect = CGRect(x: x, y: y, width: moduleSize, height: moduleSize)
                if let logoPlateRect, logoPlateRect.intersects(rect) { continue }
                switch options.moduleStyle {
                case .square:
                    let pad = 0.04
                    lines.append(
                        #"    <rect x="\#(fmt(x - pad))" y="\#(fmt(y - pad))" width="\#(fmt(moduleSize + pad * 2))" height="\#(fmt(moduleSize + pad * 2))"/>"#
                    )
                case .rounded:
                    let inset = moduleSize * 0.06
                    let size = moduleSize - inset * 2
                    let r = size * 0.34
                    lines.append(
                        #"    <rect x="\#(fmt(x + inset))" y="\#(fmt(y + inset))" width="\#(fmt(size))" height="\#(fmt(size))" rx="\#(fmt(r))" ry="\#(fmt(r))"/>"#
                    )
                case .dots:
                    let radius = moduleSize * 0.43
                    lines.append(
                        #"    <circle cx="\#(fmt(x + moduleSize / 2))" cy="\#(fmt(y + moduleSize / 2))" r="\#(fmt(radius))"/>"#
                    )
                }
            }
        }
        lines.append("  </g>")

        // Finder eyes
        let finderOrigins = [(0, 0), (0, count - 7), (count - 7, 0)]
        for (r, c) in finderOrigins {
            let x = origin + Double(c) * moduleSize
            let y = origin + Double(r) * moduleSize
            let outer = moduleSize * 7
            let inner = moduleSize * 5
            let core = moduleSize * 3
            let outerR: Double
            let innerR: Double
            let coreR: Double
            switch options.eyeStyle {
            case .square:
                (outerR, innerR, coreR) = (0, 0, 0)
            case .rounded:
                (outerR, innerR, coreR) = (moduleSize * 1.6, moduleSize * 1.1, moduleSize * 0.75)
            case .circle:
                (outerR, innerR, coreR) = (outer / 2, inner / 2, core / 2)
            }
            lines.append(
                #"  <rect x="\#(fmt(x))" y="\#(fmt(y))" width="\#(fmt(outer))" height="\#(fmt(outer))" rx="\#(fmt(outerR))" ry="\#(fmt(outerR))" fill="\#(fg)"/>"#
            )
            lines.append(
                #"  <rect x="\#(fmt(x + moduleSize))" y="\#(fmt(y + moduleSize))" width="\#(fmt(inner))" height="\#(fmt(inner))" rx="\#(fmt(innerR))" ry="\#(fmt(innerR))" fill="\#(bg)"/>"#
            )
            lines.append(
                #"  <rect x="\#(fmt(x + moduleSize * 2))" y="\#(fmt(y + moduleSize * 2))" width="\#(fmt(core))" height="\#(fmt(core))" rx="\#(fmt(coreR))" ry="\#(fmt(coreR))" fill="\#(fg)"/>"#
            )
        }

        // Optional center logo
        if let plate = logoPlateRect {
            let plateRadius = max(6.0, Double(plate.width) * 0.18)
            lines.append(
                #"  <rect x="\#(fmt(Double(plate.minX)))" y="\#(fmt(Double(plate.minY)))" width="\#(fmt(Double(plate.width)))" height="\#(fmt(Double(plate.height)))" rx="\#(fmt(plateRadius))" ry="\#(fmt(plateRadius))" fill="\#(bg)"/>"#
            )
            let pngData: Data? = options.logoPNGData ?? options.logo.flatMap {
                NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
            }
            if let pngData {
                let inset = max(4.0, Double(plate.width) * 0.1)
                let target = plate.insetBy(dx: CGFloat(inset), dy: CGFloat(inset))
                let clipR = max(4.0, Double(target.width) * 0.16)
                let base64 = pngData.base64EncodedString()
                lines.append("  <defs>")
                lines.append(
                    #"    <clipPath id="qr-logo-clip"><rect x="\#(fmt(Double(target.minX)))" y="\#(fmt(Double(target.minY)))" width="\#(fmt(Double(target.width)))" height="\#(fmt(Double(target.height)))" rx="\#(fmt(clipR))" ry="\#(fmt(clipR))"/></clipPath>"#
                )
                lines.append("  </defs>")
                lines.append(
                    #"  <image x="\#(fmt(Double(target.minX)))" y="\#(fmt(Double(target.minY)))" width="\#(fmt(Double(target.width)))" height="\#(fmt(Double(target.height)))" preserveAspectRatio="xMidYMid slice" clip-path="url(#qr-logo-clip)" href="data:image/png;base64,\#(base64)"/>"#
                )
            }
        }

        if !trimmedCaption.isEmpty, captionHeight > 0 {
            let escaped = xmlEscaped(trimmedCaption)
            let textY = qrSize + captionHeight * 0.54
            lines.append(
                #"  <text x="\#(fmt(qrSize / 2))" y="\#(fmt(textY))" text-anchor="middle" dominant-baseline="middle" font-family="-apple-system, BlinkMacSystemFont, 'PingFang SC', sans-serif" font-size="\#(fmt(captionFontSize))" font-weight="600" fill="\#(fg)">\#(escaped)</text>"#
            )
        }

        lines.append("</svg>")
        return lines.joined(separator: "\n")
    }

    /// WCAG contrast ratio between foreground and background hex colors (1..21).
    static func contrastRatio(foregroundHex: String, backgroundHex: String) -> Double {
        let l1 = relativeLuminance(hex: foregroundHex)
        let l2 = relativeLuminance(hex: backgroundHex)
        let lighter = max(l1, l2)
        let darker = min(l1, l2)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// Suggests prepending `https://` when the user types a bare domain such as
    /// `github.com/org/repo` without a URL scheme.
    static func normalizedURLSuggestion(for input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.contains(where: \.isWhitespace),
              !trimmed.contains("://"),
              !trimmed.lowercased().hasPrefix("mailto:"),
              !trimmed.lowercased().hasPrefix("tel:"),
              !trimmed.lowercased().hasPrefix("wifi:") else { return nil }
        let hostPart = trimmed.split(separator: "/").first.map(String.init) ?? trimmed
        guard hostPart.contains("."),
              let tld = hostPart.split(separator: ".").last,
              tld.count >= 2, tld.allSatisfy(\.isLetter) else { return nil }
        let candidate = "https://\(trimmed)"
        return QRCodeTools.link(for: candidate)?.absoluteString
    }

    private static func isFinderModule(row: Int, col: Int, count: Int) -> Bool {
        let topLeft = row < 7 && col < 7
        let topRight = row < 7 && col >= count - 7
        let bottomLeft = row >= count - 7 && col < 7
        return topLeft || topRight || bottomLeft
    }

    private static func drawDataModule(in ctx: CGContext, rect: CGRect, style: ModuleStyle) {
        switch style {
        case .square:
            // Slight expansion avoids subpixel hairline seams between adjacent square modules.
            ctx.fill(rect.insetBy(dx: -0.15, dy: -0.15))
        case .rounded:
            let inset = rect.width * 0.06
            let target = rect.insetBy(dx: inset, dy: inset)
            let radius = target.width * 0.34
            let path = CGPath(roundedRect: target, cornerWidth: radius, cornerHeight: radius, transform: nil)
            ctx.addPath(path)
            ctx.fillPath()
        case .dots:
            let inset = rect.width * 0.07
            ctx.fillEllipse(in: rect.insetBy(dx: inset, dy: inset))
        }
    }

    private static func drawFinderEye(in ctx: CGContext, rect: CGRect, moduleSize: CGFloat,
                                      style: EyeStyle, foreground: CGColor, background: CGColor) {
        let inner = rect.insetBy(dx: moduleSize, dy: moduleSize)
        let core = rect.insetBy(dx: moduleSize * 2, dy: moduleSize * 2)
        switch style {
        case .square:
            ctx.setFillColor(foreground)
            ctx.fill(rect)
            ctx.setFillColor(background)
            ctx.fill(inner)
            ctx.setFillColor(foreground)
            ctx.fill(core)
        case .rounded:
            let rOuter = moduleSize * 1.6
            let rInner = moduleSize * 1.1
            let rCore = moduleSize * 0.75
            ctx.setFillColor(foreground)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: rOuter, cornerHeight: rOuter, transform: nil))
            ctx.fillPath()
            ctx.setFillColor(background)
            ctx.addPath(CGPath(roundedRect: inner, cornerWidth: rInner, cornerHeight: rInner, transform: nil))
            ctx.fillPath()
            ctx.setFillColor(foreground)
            ctx.addPath(CGPath(roundedRect: core, cornerWidth: rCore, cornerHeight: rCore, transform: nil))
            ctx.fillPath()
        case .circle:
            ctx.setFillColor(foreground)
            ctx.fillEllipse(in: rect)
            ctx.setFillColor(background)
            ctx.fillEllipse(in: inner)
            ctx.setFillColor(foreground)
            ctx.fillEllipse(in: core)
        }
    }

    private static func aspectFillRect(imageSize: CGSize, in bounds: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let scale = max(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: bounds.midX - w / 2,
            y: bounds.midY - h / 2,
            width: w,
            height: h
        )
    }

    private static func relativeLuminance(hex: String) -> Double {
        let color = NSColor(hex: hex).usingColorSpace(.sRGB) ?? NSColor(hex: hex)
        func linear(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(Double(color.redComponent))
            + 0.7152 * linear(Double(color.greenComponent))
            + 0.7152 * linear(Double(color.blueComponent))
    }

    private static func sanitizedHex(_ raw: String, fallback: String) -> String {
        let cleaned = raw.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).uppercased()
        guard cleaned.count == 6, cleaned.allSatisfy({ $0.isHexDigit }) else { return fallback }
        return cleaned
    }

    private static func fmt(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    private static func xmlEscaped(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }
}

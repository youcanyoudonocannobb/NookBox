import AppKit
import CoreGraphics
import CoreText
import CryptoKit
import Foundation
import ImageIO
import PDFKit

// MARK: - Editable Content Model

enum PDFImageContentMode: String, CaseIterable, Identifiable, Equatable {
    case fit
    case fill

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: return L("等比适应")
        case .fill: return L("填充裁剪")
        }
    }
}

struct PDFEditableText: Identifiable, Equatable {
    let id: UUID
    /// Page-space rectangle (unrotated PDF coordinates) the replacement is anchored to.
    var bounds: CGRect
    /// Non-nil for text lines detected in the original document; nil for newly inserted text.
    var originalText: String?
    var originalBounds: CGRect?
    var originalFontSize: CGFloat
    var originalColorHex: String
    var originalBold: Bool
    var originalItalic: Bool
    var fontName: String?

    var text: String
    var fontSize: CGFloat
    var colorHex: String
    var isBold: Bool
    var isItalic: Bool
    var backgroundHex: String
    var isDeleted: Bool

    var isInserted: Bool { originalBounds == nil }

    var isModified: Bool {
        guard let originalBounds, let originalText else { return true }
        return isDeleted
            || text != originalText
            || abs(fontSize - originalFontSize) > 0.01
            || colorHex.uppercased() != originalColorHex.uppercased()
            || isBold != originalBold
            || isItalic != originalItalic
            || bounds != originalBounds
    }

    var hasVisualChange: Bool {
        guard !isInserted else { return !isDeleted }
        return isModified
    }
}

struct PDFEditableImage: Identifiable, Equatable {
    let id: UUID
    /// Current placement rectangle (page coordinates).
    var bounds: CGRect
    /// Non-nil for images already placed in the document; nil for newly inserted images.
    var originalBounds: CGRect?
    var pixelSize: CGSize?
    var originalPixelSize: CGSize?
    var backgroundHex: String
    /// Replacement bytes, inserted image bytes, or a rasterized copy of the original once moved.
    var imageData: Data?
    /// Rasterized copy of the original image region, used for previews and moving.
    var originalData: Data?
    var imageName: String?
    var contentMode: PDFImageContentMode
    var isDeleted: Bool

    var isInserted: Bool { originalBounds == nil }

    var isModified: Bool {
        if isInserted { return !isDeleted }
        guard let originalBounds else { return true }
        return isDeleted || imageData != nil || pixelSize != originalPixelSize
            || bounds != originalBounds || contentMode != .fit
    }

    var hasVisualChange: Bool { isDeleted || isModified }
}

struct PDFPageEditState: Equatable {
    var texts: [PDFEditableText] = []
    var images: [PDFEditableImage] = []

    var hasChanges: Bool {
        texts.contains { $0.isInserted || $0.isDeleted || $0.isModified }
            || images.contains { $0.isInserted || $0.isDeleted || $0.isModified }
    }

    var modificationCount: Int {
        texts.filter { $0.isInserted || $0.isDeleted || $0.isModified }.count
            + images.filter { $0.isInserted || $0.isDeleted || $0.isModified }.count
    }
}

struct PDFEditSession: Equatable {
    var pages: [Int: PDFPageEditState] = [:]

    func pageState(_ pageIndex: Int) -> PDFPageEditState {
        pages[pageIndex] ?? PDFPageEditState()
    }

    var hasChanges: Bool {
        pages.values.contains { $0.hasChanges }
    }

    var modificationCount: Int {
        pages.values.reduce(0) { $0 + $1.modificationCount }
    }

    mutating func ensureDetected(page: PDFPage, pageIndex: Int) {
        guard pages[pageIndex] == nil else { return }
        pages[pageIndex] = PDFContentDetector.detectPage(page)
    }

    mutating func removePage(at index: Int) {
        pages.removeValue(forKey: index)
        var shifted: [Int: PDFPageEditState] = [:]
        for (key, value) in pages {
            shifted[key > index ? key - 1 : key] = value
        }
        pages = shifted
    }

    mutating func movePage(from source: Int, to destination: Int) {
        guard source != destination else { return }
        var moved: [Int: PDFPageEditState] = [:]
        for (key, value) in pages {
            let next: Int
            if key == source {
                next = destination
            } else if source < destination, key > source, key <= destination {
                next = key - 1
            } else if destination < source, key >= destination, key < source {
                next = key + 1
            } else {
                next = key
            }
            moved[next] = value
        }
        pages = moved
    }

    mutating func insertPages(count: Int, at index: Int) {
        guard count > 0 else { return }
        var shifted: [Int: PDFPageEditState] = [:]
        for (key, value) in pages {
            shifted[key >= index ? key + count : key] = value
        }
        pages = shifted
    }
}

// MARK: - Image Codec

enum PDFImageCodec {
    private final class Box {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }

    private static let cache: NSCache<NSString, Box> = {
        let c = NSCache<NSString, Box>()
        c.countLimit = 24
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    static func clearCache() {
        cache.removeAllObjects()
    }

    static func cgImage(from data: Data) -> CGImage? {
        let digest = SHA256.hash(data: data)
        let key = digest.compactMap { String(format: "%02x", $0) }.joined() as NSString
        if let cached = cache.object(forKey: key) { return cached.image }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let orientation = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        var decoded: CGImage?
        if orientation == 1 {
            decoded = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        if decoded == nil {
            let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 2048
            let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 2048
            let maxPixel = max(1024, max(width, height))
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            decoded = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        if decoded == nil {
            decoded = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        guard let decoded else { return nil }
        let cost = max(1, decoded.bytesPerRow * decoded.height)
        cache.setObject(Box(decoded), forKey: key, cost: cost)
        return decoded
    }

    static func pixelSize(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width > 0, height > 0 else { return nil }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        if (5...8).contains(orientation) {
            return CGSize(width: height, height: width)
        }
        return CGSize(width: width, height: height)
    }
}

// MARK: - Page Raster Sampling

struct PDFPageRaster {
    let width: Int
    let height: Int
    let scale: CGFloat
    let box: CGRect
    /// Tightly packed RGBA (premultiplied last). Row 0 is the top of the page (box.maxY).
    let pixels: [UInt8]

    static func make(page: PDFPage, requestedScale: CGFloat = 2.0, maxPixelDimension: CGFloat = 2200) -> PDFPageRaster? {
        guard let cgPage = page.pageRef else { return nil }
        let box = page.bounds(for: .mediaBox)
        guard box.width > 1, box.height > 1 else { return nil }
        let fitScale = max(0.25, maxPixelDimension / max(box.width, box.height))
        let scale = min(requestedScale, fitScale)
        let width = max(1, Int((box.width * scale).rounded(.up)))
        let height = max(1, Int((box.height * scale).rounded(.up)))
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                    data: base, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            context.setFillColor(NSColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.minX, y: -box.minY)
            context.drawPDFPage(cgPage)
            return true
        }
        guard drawn else { return nil }
        return PDFPageRaster(width: width, height: height, scale: scale, box: box, pixels: pixels)
    }

    private func index(at point: CGPoint) -> Int? {
        let px = Int(((point.x - box.minX) * scale).rounded(.down))
        let py = Int(((box.maxY - point.y) * scale).rounded(.down))
        guard px >= 0, px < width, py >= 0, py < height else { return nil }
        return py * width + px
    }

    func color(at point: CGPoint) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        guard let idx = index(at: point) else { return nil }
        let offset = idx * 4
        return (CGFloat(pixels[offset]) / 255,
                CGFloat(pixels[offset + 1]) / 255,
                CGFloat(pixels[offset + 2]) / 255)
    }

    private func quantizedKey(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> Int {
        let ri = min(31, max(0, Int(r * 31)))
        let gi = min(31, max(0, Int(g * 31)))
        let bi = min(31, max(0, Int(b * 31)))
        return (ri << 10) | (gi << 5) | bi
    }

    private func hexString(r: CGFloat, g: CGFloat, b: CGFloat) -> String {
        String(format: "%02X%02X%02X",
               Int((min(max(r, 0), 1) * 255).rounded()),
               Int((min(max(g, 0), 1) * 255).rounded()),
               Int((min(max(b, 0), 1) * 255).rounded()))
    }

    private func dominantColor(samples: [(CGFloat, CGFloat, CGFloat)], fallback: String) -> String {
        guard !samples.isEmpty else { return fallback }
        struct Bucket {
            var count = 0
            var sumR: CGFloat = 0
            var sumG: CGFloat = 0
            var sumB: CGFloat = 0
        }
        var buckets: [Int: Bucket] = [:]
        for sample in samples {
            let key = quantizedKey(sample.0, sample.1, sample.2)
            var bucket = buckets[key] ?? Bucket()
            bucket.count += 1
            bucket.sumR += sample.0
            bucket.sumG += sample.1
            bucket.sumB += sample.2
            buckets[key] = bucket
        }
        guard let best = buckets.values.max(by: { $0.count < $1.count }) else { return fallback }
        let n = CGFloat(max(1, best.count))
        return hexString(r: best.sumR / n, g: best.sumG / n, b: best.sumB / n)
    }

    /// Dominant color of the whole page, mostly used as a fallback background.
    func dominantPageColor() -> String {
        var samples: [(CGFloat, CGFloat, CGFloat)] = []
        let columns = 24
        let rows = 24
        for row in 0..<rows {
            for column in 0..<columns {
                let x = box.minX + box.width * (CGFloat(column) + 0.5) / CGFloat(columns)
                let y = box.minY + box.height * (CGFloat(row) + 0.5) / CGFloat(rows)
                if let c = color(at: CGPoint(x: x, y: y)) {
                    samples.append(c)
                }
            }
        }
        return dominantColor(samples: samples, fallback: "FFFFFF")
    }

    /// Dominant color of the ring immediately around a region (used to cover old content).
    func surroundingColor(of rect: CGRect, fallback: String) -> String {
        let pad: CGFloat = max(2, 3 / max(scale, 0.25))
        let points: [CGPoint] = [
            CGPoint(x: rect.minX - pad, y: rect.minY - pad),
            CGPoint(x: rect.midX, y: rect.minY - pad),
            CGPoint(x: rect.maxX + pad, y: rect.minY - pad),
            CGPoint(x: rect.minX - pad, y: rect.midY),
            CGPoint(x: rect.maxX + pad, y: rect.midY),
            CGPoint(x: rect.minX - pad, y: rect.maxY + pad),
            CGPoint(x: rect.midX, y: rect.maxY + pad),
            CGPoint(x: rect.maxX + pad, y: rect.maxY + pad),
            CGPoint(x: rect.minX + 3, y: rect.minY + 1),
            CGPoint(x: rect.maxX - 3, y: rect.minY + 1),
            CGPoint(x: rect.minX + 3, y: rect.maxY - 1),
            CGPoint(x: rect.maxX - 3, y: rect.maxY - 1)
        ]
        var samples: [(CGFloat, CGFloat, CGFloat)] = []
        for point in points {
            guard point.x >= box.minX, point.x <= box.maxX,
                  point.y >= box.minY, point.y <= box.maxY else { continue }
            if let c = color(at: point) { samples.append(c) }
        }
        guard samples.count >= 4 else { return fallback }
        return dominantColor(samples: samples, fallback: fallback)
    }

    /// Picks the pixel inside `rect` that contrasts most with the background (the text ink).
    func inkColor(in rect: CGRect, backgroundHex: String) -> String? {
        let bg = NSColor(hex: backgroundHex)
        let br = bg.redComponent, bgG = bg.greenComponent, bgB = bg.blueComponent
        var best: (CGFloat, CGFloat, CGFloat)?
        var bestDistance: CGFloat = 0
        let columns = 24
        let rows = 8
        let inset: CGFloat = 1.5
        let sampleRect = rect.insetBy(dx: inset, dy: inset)
        guard sampleRect.width > 1, sampleRect.height > 1 else { return nil }
        for row in 0..<rows {
            for column in 0..<columns {
                let x = sampleRect.minX + sampleRect.width * (CGFloat(column) + 0.5) / CGFloat(columns)
                let y = sampleRect.minY + sampleRect.height * (CGFloat(row) + 0.5) / CGFloat(rows)
                guard let c = color(at: CGPoint(x: x, y: y)) else { continue }
                let dr = c.r - br, dg = c.g - bgG, db = c.b - bgB
                let distance = sqrt(dr * dr + dg * dg + db * db)
                if distance > bestDistance {
                    bestDistance = distance
                    best = c
                }
            }
        }
        guard bestDistance > 0.22, let best else { return nil }
        return hexString(r: best.0, g: best.1, b: best.2)
    }
}

// MARK: - Detector

enum PDFContentDetector {
    static func detectPage(_ page: PDFPage) -> PDFPageEditState {
        let box = page.bounds(for: .mediaBox)
        let raster = PDFPageRaster.make(page: page)
        let pageBackground = raster?.dominantPageColor() ?? "FFFFFF"
        let texts = detectTexts(page: page, raster: raster, pageBackground: pageBackground, box: box)
        let images = detectImages(page: page, raster: raster, pageBackground: pageBackground, box: box)
        return PDFPageEditState(texts: texts, images: images)
    }

    static func detectTexts(
        page: PDFPage,
        raster: PDFPageRaster?,
        pageBackground: String,
        box: CGRect
    ) -> [PDFEditableText] {
        guard page.numberOfCharacters > 0,
              let selection = page.selection(for: NSRange(location: 0, length: page.numberOfCharacters)) else {
            return []
        }
        let lines = selection.selectionsByLine()
        let attributed = page.attributedString
        let attrString = attributed?.string as NSString?
        var searchCursor = 0
        var results: [PDFEditableText] = []

        for line in lines {
            guard let raw = line.string else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let bounds = line.bounds(for: page)
            guard !trimmed.isEmpty,
                  bounds.width > 1, bounds.height > 1,
                  bounds.width.isFinite, bounds.height.isFinite,
                  bounds.maxY <= box.maxY + 4, bounds.minY >= box.minY - 4 else { continue }

            var fontSize = max(6, (bounds.height / 1.18).rounded())
            var bold = false
            var italic = false
            var fontName: String?
            var attributedColor: String?

            if let attributed, let attrString, attrString.length > 0 {
                let start = min(searchCursor, attrString.length)
                let remaining = NSRange(location: start, length: attrString.length - start)
                var found = attrString.range(of: raw, options: [], range: remaining)
                if found.location == NSNotFound {
                    found = attrString.range(of: trimmed, options: [], range: remaining)
                }
                if found.location == NSNotFound {
                    let fullRange = NSRange(location: 0, length: attrString.length)
                    found = attrString.range(of: trimmed, options: [], range: fullRange)
                }
                if found.location != NSNotFound, found.length > 0 {
                    searchCursor = found.location + found.length
                    let attrs = attributed.attributes(at: found.location, effectiveRange: nil)
                    if let font = attrs[.font] as? NSFont {
                        fontSize = max(4, font.pointSize)
                        fontName = font.fontName
                        let managerTraits = NSFontManager.shared.traits(of: font)
                        bold = managerTraits.contains(.boldFontMask)
                            || font.fontDescriptor.symbolicTraits.contains(.bold)
                        italic = managerTraits.contains(.italicFontMask)
                            || font.fontDescriptor.symbolicTraits.contains(.italic)
                    }
                    if let color = attrs[.foregroundColor] as? NSColor,
                       let hex = color.pdfEditorHexString {
                        attributedColor = hex
                    }
                }
            }

            let backgroundHex = raster?.surroundingColor(of: bounds, fallback: pageBackground) ?? pageBackground
            let ink = attributedColor
                ?? raster?.inkColor(in: bounds, backgroundHex: backgroundHex)
                ?? "111827"

            results.append(PDFEditableText(
                id: UUID(),
                bounds: bounds,
                originalText: trimmed,
                originalBounds: bounds,
                originalFontSize: fontSize,
                originalColorHex: ink,
                originalBold: bold,
                originalItalic: italic,
                fontName: fontName,
                text: trimmed,
                fontSize: fontSize,
                colorHex: ink,
                isBold: bold,
                isItalic: italic,
                backgroundHex: backgroundHex,
                isDeleted: false
            ))
        }
        return results
    }

    static func detectImages(
        page: PDFPage,
        raster: PDFPageRaster?,
        pageBackground: String,
        box: CGRect
    ) -> [PDFEditableImage] {
        guard let cgPage = page.pageRef, let dictionary = cgPage.dictionary else { return [] }
        let resources = inheritedResources(from: dictionary)
        let found = PDFImageScanner.scan(page: cgPage, resources: resources)
        let pageArea = max(1, box.width * box.height)
        var results: [PDFEditableImage] = []
        for item in found {
            let rect = item.bounds
            guard rect.width >= 2, rect.height >= 2,
                  rect.width.isFinite, rect.height.isFinite else { continue }
            let background: String
            if rect.width * rect.height > pageArea * 0.5 {
                background = "FFFFFF"
            } else {
                background = raster?.surroundingColor(of: rect, fallback: pageBackground) ?? pageBackground
            }
            let pixelSize = (item.pixelSize.width > 0 && item.pixelSize.height > 0) ? item.pixelSize : nil
            results.append(PDFEditableImage(
                id: UUID(),
                bounds: rect,
                originalBounds: rect,
                pixelSize: pixelSize,
                originalPixelSize: pixelSize,
                backgroundHex: background,
                imageData: nil,
                originalData: nil,
                imageName: nil,
                contentMode: .fit,
                isDeleted: false
            ))
        }
        return results
    }

    static func inheritedResources(from dictionary: CGPDFDictionaryRef) -> CGPDFDictionaryRef? {
        var current: CGPDFDictionaryRef? = dictionary
        var depth = 0
        while let node = current, depth < 32 {
            var resources: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(node, "Resources", &resources), let resources {
                return resources
            }
            var parent: CGPDFDictionaryRef?
            if CGPDFDictionaryGetDictionary(node, "Parent", &parent), let parent {
                current = parent
            } else {
                break
            }
            depth += 1
        }
        return nil
    }

    /// Rasterizes a page-space region of the original page into PNG bytes.
    static func renderRegionPNGData(
        page: PDFPage,
        rect: CGRect,
        scale preferredScale: CGFloat = 2.0,
        maxPixelDimension: CGFloat = 2400
    ) -> Data? {
        guard let cgPage = page.pageRef, rect.width > 0.5, rect.height > 0.5 else { return nil }
        let box = page.bounds(for: .mediaBox)
        let clipped = rect.intersection(box)
        guard clipped.width > 0.5, clipped.height > 0.5 else { return nil }
        let limitScale = max(0.5, maxPixelDimension / max(clipped.width, clipped.height))
        let scale = min(max(0.5, preferredScale), limitScale)
        let width = max(1, Int((clipped.width * scale).rounded(.up)))
        let height = max(1, Int((clipped.height * scale).rounded(.up)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -clipped.minX, y: -clipped.minY)
        context.drawPDFPage(cgPage)
        guard let cgImage = context.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Content Stream Image Scanner

enum PDFImageScanner {
    struct FoundImage {
        let bounds: CGRect
        let pixelSize: CGSize
    }

    private final class State {
        var ctm: CGAffineTransform
        var stack: [CGAffineTransform] = []
        var results: [FoundImage] = []
        let resources: CGPDFDictionaryRef?
        let depth: Int

        init(ctm: CGAffineTransform, resources: CGPDFDictionaryRef?, depth: Int) {
            self.ctm = ctm
            self.resources = resources
            self.depth = depth
        }
    }

    static func scan(page: CGPDFPage, resources: CGPDFDictionaryRef?) -> [FoundImage] {
        guard let table = makeTable() else { return [] }
        defer { CGPDFOperatorTableRelease(table) }
        let state = State(ctm: .identity, resources: resources, depth: 0)
        let content = CGPDFContentStreamCreateWithPage(page)
        defer { CGPDFContentStreamRelease(content) }
        let scanner = CGPDFScannerCreate(content, table, Unmanaged.passUnretained(state).toOpaque())
        defer { CGPDFScannerRelease(scanner) }
        CGPDFScannerScan(scanner)
        return state.results
    }

    private static func xobjects(from resources: CGPDFDictionaryRef?) -> CGPDFDictionaryRef? {
        guard let resources else { return nil }
        var dictionary: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(resources, "XObject", &dictionary) else { return nil }
        return dictionary
    }

    private static func makeTable() -> CGPDFOperatorTableRef? {
        guard let table = CGPDFOperatorTableCreate() else { return nil }
        CGPDFOperatorTableSetCallback(table, "q", qCallback)
        CGPDFOperatorTableSetCallback(table, "Q", qPopCallback)
        CGPDFOperatorTableSetCallback(table, "cm", cmCallback)
        CGPDFOperatorTableSetCallback(table, "Do", doCallback)
        return table
    }

    private static let qCallback: CGPDFOperatorCallback = { _, info in
        guard let info else { return }
        let state = Unmanaged<State>.fromOpaque(info).takeUnretainedValue()
        state.stack.append(state.ctm)
    }

    private static let qPopCallback: CGPDFOperatorCallback = { _, info in
        guard let info else { return }
        let state = Unmanaged<State>.fromOpaque(info).takeUnretainedValue()
        if let previous = state.stack.popLast() {
            state.ctm = previous
        }
    }

    private static let cmCallback: CGPDFOperatorCallback = { scanner, info in
        guard let info else { return }
        let state = Unmanaged<State>.fromOpaque(info).takeUnretainedValue()
        var values = [CGPDFReal](repeating: 0, count: 6)
        for index in stride(from: 5, through: 0, by: -1) {
            var value: CGPDFReal = 0
            if CGPDFScannerPopNumber(scanner, &value) {
                values[index] = value
            }
        }
        let matrix = CGAffineTransform(
            a: CGFloat(values[0]), b: CGFloat(values[1]),
            c: CGFloat(values[2]), d: CGFloat(values[3]),
            tx: CGFloat(values[4]), ty: CGFloat(values[5])
        )
        state.ctm = matrix.concatenating(state.ctm)
    }

    private static let doCallback: CGPDFOperatorCallback = { scanner, info in
        guard let info else { return }
        let state = Unmanaged<State>.fromOpaque(info).takeUnretainedValue()
        var namePointer: UnsafePointer<CChar>?
        guard CGPDFScannerPopName(scanner, &namePointer), let namePointer else { return }
        let name = String(cString: namePointer)
        guard let xobjectDictionary = xobjects(from: state.resources) else { return }
        var stream: CGPDFStreamRef?
        guard CGPDFDictionaryGetStream(xobjectDictionary, name, &stream), let stream,
              let streamDictionary = CGPDFStreamGetDictionary(stream) else { return }
        var subtypePointer: UnsafePointer<CChar>?
        CGPDFDictionaryGetName(streamDictionary, "Subtype", &subtypePointer)
        let subtype = subtypePointer.map { String(cString: $0) } ?? ""

        if subtype == "Image" {
            var imageMask: CGPDFBoolean = 0
            if CGPDFDictionaryGetBoolean(streamDictionary, "ImageMask", &imageMask), imageMask != 0 {
                return
            }
            let corners = [
                CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0),
                CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)
            ].map { $0.applying(state.ctm) }
            let xs = corners.map(\.x)
            let ys = corners.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { return }
            let bounds = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            guard bounds.width > 1, bounds.height > 1,
                  bounds.width.isFinite, bounds.height.isFinite else { return }
            var width: CGPDFInteger = 0
            var height: CGPDFInteger = 0
            CGPDFDictionaryGetInteger(streamDictionary, "Width", &width)
            CGPDFDictionaryGetInteger(streamDictionary, "Height", &height)
            state.results.append(FoundImage(
                bounds: bounds,
                pixelSize: CGSize(width: width, height: height)
            ))
        } else if subtype == "Form", state.depth < 8 {
            var formResources: CGPDFDictionaryRef?
            var resources = state.resources
            if CGPDFDictionaryGetDictionary(streamDictionary, "Resources", &formResources),
               let formResources {
                resources = formResources
            }
            var formMatrix = CGAffineTransform.identity
            var matrixArray: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(streamDictionary, "Matrix", &matrixArray), let matrixArray {
                let count = min(6, CGPDFArrayGetCount(matrixArray))
                var values: [CGPDFReal] = []
                for index in 0..<count {
                    var value: CGPDFReal = 0
                    if CGPDFArrayGetNumber(matrixArray, index, &value) {
                        values.append(value)
                    }
                }
                if values.count == 6 {
                    formMatrix = CGAffineTransform(
                        a: CGFloat(values[0]), b: CGFloat(values[1]),
                        c: CGFloat(values[2]), d: CGFloat(values[3]),
                        tx: CGFloat(values[4]), ty: CGFloat(values[5])
                    )
                }
            }
            guard let resources, let childTable = makeTable() else { return }
            defer { CGPDFOperatorTableRelease(childTable) }
            let child = State(ctm: formMatrix.concatenating(state.ctm), resources: resources, depth: state.depth + 1)
            let content = CGPDFContentStreamCreateWithStream(stream, resources, CGPDFScannerGetContentStream(scanner))
            defer { CGPDFContentStreamRelease(content) }
            let childScanner = CGPDFScannerCreate(content, childTable, Unmanaged.passUnretained(child).toOpaque())
            defer { CGPDFScannerRelease(childScanner) }
            CGPDFScannerScan(childScanner)
            state.results.append(contentsOf: child.results)
        }
    }
}

// MARK: - Text Layout & Rendering

struct PDFTextLayout {
    let framesetter: CTFramesetter
    let frameRect: CGRect
    let hitRect: CGRect
}

enum PDFEditRenderer {
    private static let colorPresets = ["111827", "E11D48", "0C6EF3", "16A34A", "D97706", "6B7280"]

    static func displaySize(for page: PDFPage) -> CGSize {
        let box = page.bounds(for: .mediaBox)
        let rotation = ((page.rotation % 360) + 360) % 360
        return (rotation == 90 || rotation == 270)
            ? CGSize(width: box.height, height: box.width)
            : CGSize(width: box.width, height: box.height)
    }

    /// Maps unrotated PDF page coordinates into `rect`, applying page rotation.
    /// `CGPDFPage.getDrawingTransform` never scales above 1x, so build the
    /// transform from a unit display rect and scale explicitly to support zoom.
    static func pageToRectTransform(for page: PDFPage, rect: CGRect) -> CGAffineTransform {
        guard let cgPage = page.pageRef, rect.width > 0, rect.height > 0 else { return .identity }
        let display = displaySize(for: page)
        guard display.width > 0, display.height > 0 else { return .identity }
        let unitRect = CGRect(origin: .zero, size: display)
        let base = cgPage.getDrawingTransform(.mediaBox, rect: unitRect, rotate: 0, preserveAspectRatio: true)
        let sx = rect.width / display.width
        let sy = rect.height / display.height
        return base
            .concatenating(CGAffineTransform(scaleX: sx, y: sy))
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
    }

    static func makeFont(name: String?, size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        let clamped = max(4, min(size, 240))
        var font: NSFont
        if let name, !name.hasPrefix("."), let resolved = NSFont(name: name, size: clamped) {
            font = resolved
        } else {
            font = NSFont.systemFont(ofSize: clamped, weight: bold ? .bold : .regular)
        }
        let traits = NSFontManager.shared.traits(of: font)
        if bold {
            if !traits.contains(.boldFontMask) {
                let converted = NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
                if converted.fontName != font.fontName || converted.fontDescriptor.symbolicTraits.contains(.bold) {
                    font = converted
                }
            }
        } else if traits.contains(.boldFontMask) || font.fontDescriptor.symbolicTraits.contains(.bold) {
            let converted = NSFontManager.shared.convert(font, toNotHaveTrait: .boldFontMask)
            if !NSFontManager.shared.traits(of: converted).contains(.boldFontMask) {
                font = converted
            } else if let name, let named = NSFont(name: name, size: clamped) {
                font = named
            } else {
                font = NSFont.systemFont(ofSize: clamped, weight: .regular)
            }
        }
        let updatedTraits = NSFontManager.shared.traits(of: font)
        if italic {
            if !updatedTraits.contains(.italicFontMask) && !font.fontDescriptor.symbolicTraits.contains(.italic) {
                font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
            }
        } else if updatedTraits.contains(.italicFontMask) || font.fontDescriptor.symbolicTraits.contains(.italic) {
            let converted = NSFontManager.shared.convert(font, toNotHaveTrait: .italicFontMask)
            if !NSFontManager.shared.traits(of: converted).contains(.italicFontMask) {
                font = converted
            }
        }
        return font
    }

    static func layoutText(
        text: String,
        bounds: CGRect,
        fontSize: CGFloat,
        colorHex: String,
        bold: Bool,
        italic: Bool,
        fontName: String?,
        pageBounds: CGRect,
        isInserted: Bool
    ) -> PDFTextLayout? {
        guard !text.isEmpty else { return nil }
        let font = makeFont(name: fontName, size: fontSize, bold: bold, italic: italic)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = .left
        let color = NSColor(hex: colorHex)
        let attributed = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: paragraph
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let unbounded = CGSize(width: 100_000, height: 100_000)
        let natural = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil, unbounded, nil
        )
        let margin = min(36, max(12, pageBounds.width * 0.06))
        let maxRight = pageBounds.maxX - margin
        let availableWidth: CGFloat
        if isInserted {
            availableWidth = max(24, bounds.width)
        } else {
            availableWidth = max(bounds.width, maxRight - bounds.minX)
        }
        let naturalWidth = max(bounds.width, ceil(natural.width) + 2)
        let layoutWidth = isInserted ? availableWidth : min(availableWidth, naturalWidth)
        let constrained = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: max(1, layoutWidth), height: 100_000), nil
        )
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let contentHeight = max(lineHeight, ceil(constrained.height) + 2)
        let frameHeight = max(bounds.height, contentHeight)
        let frameRect = CGRect(
            x: bounds.minX,
            y: bounds.maxY - frameHeight,
            width: max(1, layoutWidth),
            height: frameHeight
        )
        return PDFTextLayout(framesetter: framesetter, frameRect: frameRect, hitRect: frameRect)
    }

    static func layoutText(
        element: PDFEditableText,
        pageBounds: CGRect
    ) -> PDFTextLayout? {
        layoutText(
            text: element.text,
            bounds: element.bounds,
            fontSize: element.fontSize,
            colorHex: element.colorHex,
            bold: element.isBold,
            italic: element.isItalic,
            fontName: element.fontName,
            pageBounds: pageBounds,
            isInserted: element.isInserted
        )
    }

    static func displayBounds(for element: PDFEditableText, pageBounds: CGRect) -> CGRect {
        if element.isInserted || element.isModified,
           let layout = layoutText(element: element, pageBounds: pageBounds) {
            return layout.hitRect
        }
        return element.bounds
    }

    static func displayBounds(for element: PDFEditableImage) -> CGRect {
        element.bounds
    }

    static func drawTextLayout(_ layout: PDFTextLayout, in context: CGContext) {
        context.saveGState()
        context.textMatrix = .identity
        let path = CGPath(rect: layout.frameRect, transform: nil)
        let frame = CTFramesetterCreateFrame(
            layout.framesetter, CFRange(location: 0, length: 0), path, nil
        )
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    static func fill(_ rect: CGRect, colorHex: String, in context: CGContext) {
        guard rect.width > 0, rect.height > 0 else { return }
        context.saveGState()
        context.setFillColor(NSColor(hex: colorHex).cgColor)
        context.fill(rect)
        context.restoreGState()
    }

    static func drawImage(
        _ image: CGImage,
        in rect: CGRect,
        contentMode: PDFImageContentMode,
        context: CGContext
    ) {
        let imageSize = CGSize(width: image.width, height: image.height)
        guard imageSize.width > 0, imageSize.height > 0,
              rect.width > 0, rect.height > 0 else { return }
        context.saveGState()
        context.interpolationQuality = .high
        switch contentMode {
        case .fit:
            let scale = min(rect.width / imageSize.width, rect.height / imageSize.height)
            let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            let drawRect = CGRect(
                x: rect.midX - size.width / 2,
                y: rect.midY - size.height / 2,
                width: size.width, height: size.height
            )
            context.draw(image, in: drawRect)
        case .fill:
            context.clip(to: rect)
            let scale = max(rect.width / imageSize.width, rect.height / imageSize.height)
            let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
            let drawRect = CGRect(
                x: rect.midX - size.width / 2,
                y: rect.midY - size.height / 2,
                width: size.width, height: size.height
            )
            context.draw(image, in: drawRect)
        }
        context.restoreGState()
    }

    /// Draws every committed edit for a page. Expects the context to already be in
    /// unrotated page coordinates (origin bottom-left, y up).
    static func drawEdits(pageState: PDFPageEditState, in context: CGContext, pageBounds: CGRect) {
        // 1. Modified or deleted original images.
        for image in pageState.images where image.originalBounds != nil && (image.isDeleted || image.isModified) {
            guard let original = image.originalBounds else { continue }
            fill(original.insetBy(dx: -1, dy: -1), colorHex: image.backgroundHex, in: context)
            if !image.isDeleted, let data = image.imageData, let cgImage = PDFImageCodec.cgImage(from: data) {
                drawImage(cgImage, in: image.bounds, contentMode: image.contentMode, context: context)
            }
        }

        // 2. Modified or deleted original text lines.
        for text in pageState.texts where text.originalBounds != nil && (text.isDeleted || text.isModified) {
            if let original = text.originalBounds {
                fill(original.insetBy(dx: -2, dy: -1.5), colorHex: text.backgroundHex, in: context)
            }
            guard !text.isDeleted, !text.text.isEmpty,
                  let layout = layoutText(
                    text: text.text,
                    bounds: text.bounds,
                    fontSize: text.fontSize,
                    colorHex: text.colorHex,
                    bold: text.isBold,
                    italic: text.isItalic,
                    fontName: text.fontName,
                    pageBounds: pageBounds,
                    isInserted: false
                  ) else { continue }
            drawTextLayout(layout, in: context)
        }

        // 3. Newly inserted images.
        for image in pageState.images where image.originalBounds == nil && !image.isDeleted {
            if let data = image.imageData, let cgImage = PDFImageCodec.cgImage(from: data) {
                drawImage(cgImage, in: image.bounds, contentMode: image.contentMode, context: context)
            }
        }

        // 4. Newly inserted text.
        for text in pageState.texts where text.originalBounds == nil && !text.isDeleted {
            guard !text.text.isEmpty,
                  let layout = layoutText(
                    text: text.text,
                    bounds: text.bounds,
                    fontSize: text.fontSize,
                    colorHex: text.colorHex,
                    bold: text.isBold,
                    italic: text.isItalic,
                    fontName: text.fontName,
                    pageBounds: pageBounds,
                    isInserted: true
                  ) else { continue }
            drawTextLayout(layout, in: context)
        }
    }

    // MARK: Flatten

    static func flatten(document: PDFDocument, session: PDFEditSession) -> PDFDocument? {
        let editedPages = session.pages
            .filter { $0.value.hasChanges }
            .map(\.key)
            .sorted()
        guard !editedPages.isEmpty else { return document }
        guard let baseData = document.dataRepresentation(),
              let output = PDFDocument(data: baseData) else { return nil }

        for index in editedPages {
            guard index >= 0, index < output.pageCount,
                  let originalPage = output.page(at: index),
                  let cgPage = originalPage.pageRef,
                  let pageState = session.pages[index] else { continue }
            let box = originalPage.bounds(for: .mediaBox)
            let rotation = ((originalPage.rotation % 360) + 360) % 360

            let pageData = NSMutableData()
            var outputBox = CGRect(origin: .zero, size: box.size)
            guard let consumer = CGDataConsumer(data: pageData as CFMutableData),
                  let context = CGContext(consumer: consumer, mediaBox: &outputBox, nil) else {
                return nil
            }
            context.beginPDFPage(nil)
            context.saveGState()
            context.translateBy(x: -box.minX, y: -box.minY)
            context.drawPDFPage(cgPage)
            drawEdits(pageState: pageState, in: context, pageBounds: box)
            drawAnnotations(originalPage.annotations, page: originalPage, in: context, preservingPageCoordinates: true)
            context.restoreGState()
            context.endPDFPage()
            context.closePDF()

            guard let renderedDocument = PDFDocument(data: pageData as Data),
                  let renderedPage = renderedDocument.page(at: 0) else { return nil }
            let replacement = (renderedPage.copy() as? PDFPage) ?? renderedPage
            replacement.rotation = rotation
            output.removePage(at: index)
            output.insert(replacement, at: index)
        }
        return output
    }

    /// PDFAnnotation.draw renders in the page's display (rotated) coordinate
    /// space. For the canvas we map that display space to the view rect; for
    /// flattening we map it back into unrotated page coordinates.
    static func drawAnnotations(
        _ annotations: [PDFAnnotation],
        page: PDFPage,
        in context: CGContext,
        preservingPageCoordinates: Bool
    ) {
        guard !annotations.isEmpty else { return }
        if preservingPageCoordinates {
            let display = displaySize(for: page)
            if page.pageRef != nil, display.width > 0, display.height > 0 {
                let displayRect = CGRect(origin: .zero, size: display)
                let displayToPage = pageToRectTransform(for: page, rect: displayRect).inverted()
                for annotation in annotations {
                    context.saveGState()
                    context.concatenate(displayToPage)
                    annotation.draw(with: .mediaBox, in: context)
                    context.restoreGState()
                }
                return
            }
        }
        for annotation in annotations {
            context.saveGState()
            annotation.draw(with: .mediaBox, in: context)
            context.restoreGState()
        }
    }

    // MARK: Thumbnail

    static func thumbnailImage(
        page: PDFPage,
        pageState: PDFPageEditState,
        maxSize: CGSize
    ) -> NSImage? {
        guard let cgPage = page.pageRef else { return nil }
        let box = page.bounds(for: .mediaBox)
        let display = displaySize(for: page)
        guard display.width > 0, display.height > 0 else { return nil }
        let scale = min(maxSize.width / display.width, maxSize.height / display.height)
        let pixelWidth = max(1, Int((display.width * scale).rounded(.up)))
        let pixelHeight = max(1, Int((display.height * scale).rounded(.up)))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: pixelWidth, height: pixelHeight,
            bitsPerComponent: 8, bytesPerRow: pixelWidth * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        let target = CGRect(x: 0, y: 0, width: pixelWidth, height: pixelHeight)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(target)
        let transform = pageToRectTransform(for: page, rect: target)
        context.saveGState()
        context.concatenate(transform)
        context.drawPDFPage(cgPage)
        if pageState.hasChanges {
            drawEdits(pageState: pageState, in: context, pageBounds: box)
        }
        context.restoreGState()
        // Annotations draw in display coordinates: map display -> target.
        context.saveGState()
        context.clip(to: target)
        let displayToTarget = CGAffineTransform(
            scaleX: CGFloat(pixelWidth) / display.width,
            y: CGFloat(pixelHeight) / display.height
        )
        context.concatenate(displayToTarget)
        for annotation in page.annotations {
            annotation.draw(with: .mediaBox, in: context)
        }
        context.restoreGState()
        guard let cgImage = context.makeImage() else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: pixelWidth, height: pixelHeight))
    }
}

extension NSColor {
    var pdfEditorHexString: String? {
        guard let converted = usingColorSpace(.sRGB), converted.alphaComponent > 0.05 else { return nil }
        let r = Int((min(max(converted.redComponent, 0), 1) * 255).rounded())
        let g = Int((min(max(converted.greenComponent, 0), 1) * 255).rounded())
        let b = Int((min(max(converted.blueComponent, 0), 1) * 255).rounded())
        return String(format: "%02X%02X%02X", r, g, b)
    }
}

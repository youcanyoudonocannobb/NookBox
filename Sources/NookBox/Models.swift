import AppKit
import CoreImage
import CoreML
import CoreText
import Foundation
import SwiftUI
import Vision

enum RecordingFormat: String, CaseIterable {
    case video, gif
    var title: String { L(self == .video ? "MP4 视频" : "GIF 动图") }
    var fileExtension: String { self == .video ? "mp4" : "gif" }
}

enum ScrollCaptureMode: String, CaseIterable {
    case automatic, manual
    var title: String { L(self == .automatic ? "自动长截图" : "手动长截图") }
}

enum AppAppearanceMode: String, Codable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "明亮"
        case .dark: return "暗黑"
        }
    }

    var symbol: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }

    static var stored: AppAppearanceMode {
        AppAppearanceMode(
            rawValue: UserDefaults.standard.string(forKey: "appearanceMode") ?? ""
        ) ?? .system
    }
}

enum AppAccentColor: String, Codable, CaseIterable, Identifiable {
    case blue
    case teal
    case emerald
    case amber
    case coral
    case rose
    case purple
    case custom

    static let presets: [AppAccentColor] = [.blue, .teal, .emerald, .amber, .coral, .rose, .purple]
    static let customHexKey = "customAccentHex"

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .blue: return "海蓝"
        case .teal: return "青绿"
        case .emerald: return "翠绿"
        case .amber: return "琥珀"
        case .coral: return "珊瑚"
        case .rose: return "莓粉"
        case .purple: return "靛紫"
        case .custom: return "自定义"
        }
    }

    var lightNSColor: NSColor {
        switch self {
        case .blue: return NSColor(srgbRed: 0.047, green: 0.431, blue: 0.953, alpha: 1.0)
        case .teal: return NSColor(srgbRed: 0.047, green: 0.580, blue: 0.533, alpha: 1.0)
        case .emerald: return NSColor(srgbRed: 0.086, green: 0.639, blue: 0.290, alpha: 1.0)
        case .amber: return NSColor(srgbRed: 0.851, green: 0.467, blue: 0.024, alpha: 1.0)
        case .coral: return NSColor(srgbRed: 0.878, green: 0.353, blue: 0.278, alpha: 1.0)
        case .rose: return NSColor(srgbRed: 0.859, green: 0.153, blue: 0.467, alpha: 1.0)
        case .purple: return NSColor(srgbRed: 0.427, green: 0.357, blue: 0.816, alpha: 1.0)
        case .custom: return Self.nsColor(fromHex: Self.storedCustomHex) ?? Self.blue.lightNSColor
        }
    }

    var darkNSColor: NSColor {
        switch self {
        case .blue: return NSColor(srgbRed: 0.310, green: 0.565, blue: 1.000, alpha: 1.0)
        case .teal: return NSColor(srgbRed: 0.176, green: 0.831, blue: 0.749, alpha: 1.0)
        case .emerald: return NSColor(srgbRed: 0.290, green: 0.871, blue: 0.502, alpha: 1.0)
        case .amber: return NSColor(srgbRed: 0.980, green: 0.749, blue: 0.141, alpha: 1.0)
        case .coral: return NSColor(srgbRed: 0.941, green: 0.443, blue: 0.376, alpha: 1.0)
        case .rose: return NSColor(srgbRed: 0.957, green: 0.447, blue: 0.714, alpha: 1.0)
        case .purple: return NSColor(srgbRed: 0.557, green: 0.498, blue: 0.961, alpha: 1.0)
        case .custom: return Self.adjusted(lightNSColor, brightnessDelta: 0.12)
        }
    }

    var lightDeepNSColor: NSColor { Self.adjusted(lightNSColor, brightnessDelta: -0.10) }
    var darkDeepNSColor: NSColor { Self.adjusted(darkNSColor, brightnessDelta: -0.10) }
    var lightTopNSColor: NSColor { Self.adjusted(lightNSColor, brightnessDelta: 0.06) }
    var darkTopNSColor: NSColor { Self.adjusted(darkNSColor, brightnessDelta: 0.06) }

    static var stored: AppAccentColor {
        AppAccentColor(rawValue: UserDefaults.standard.string(forKey: "appAccentColor") ?? "") ?? .blue
    }

    static var storedCustomHex: String {
        normalizedHex(UserDefaults.standard.string(forKey: customHexKey) ?? "") ?? "#0C6EF3"
    }

    static func normalizedHex(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        let hexChars = CharacterSet(charactersIn: "0123456789ABCDEF")
        guard trimmed.unicodeScalars.allSatisfy({ hexChars.contains($0) }) else { return nil }
        if trimmed.count == 3 {
            let expanded = trimmed.map { "\($0)\($0)" }.joined()
            return "#\(expanded)"
        }
        guard trimmed.count == 6 else { return nil }
        return "#\(trimmed)"
    }

    static func nsColor(fromHex raw: String) -> NSColor? {
        guard let normalized = normalizedHex(raw) else { return nil }
        let hex = String(normalized.dropFirst())
        guard let value = UInt32(hex, radix: 16) else { return nil }
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    static func hexString(from color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "#0C6EF3" }
        let r = Int((min(1, max(0, rgb.redComponent)) * 255).rounded())
        let g = Int((min(1, max(0, rgb.greenComponent)) * 255).rounded())
        let b = Int((min(1, max(0, rgb.blueComponent)) * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    private static func adjusted(_ color: NSColor, brightnessDelta: CGFloat) -> NSColor {
        guard let rgb = color.usingColorSpace(.sRGB) else { return color }
        let clamp: (CGFloat) -> CGFloat = { min(1, max(0, $0)) }
        return NSColor(
            srgbRed: clamp(rgb.redComponent + brightnessDelta),
            green: clamp(rgb.greenComponent + brightnessDelta),
            blue: clamp(rgb.blueComponent + brightnessDelta),
            alpha: 1.0
        )
    }
}

enum MenuBarIconStyle: String, Codable, CaseIterable, Identifiable {
    case system
    case lake
    case coral
    case teal
    case amber
    case custom

    init?(savedValue: String) {
        switch savedValue {
        case "cat", "rabbit", "fox", "panda": self = .system
        default: self.init(rawValue: savedValue)
        }
    }

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .system: return "系统单色"
        case .lake: return "湖蓝"
        case .coral: return "珊瑚红"
        case .teal: return "青绿"
        case .amber: return "琥珀"
        case .custom: return "自定义图标"
        }
    }

    var colorHex: String? {
        switch self {
        case .system, .custom: return nil
        case .lake: return "317F9D"
        case .coral: return "BF6254"
        case .teal: return "36856F"
        case .amber: return "AD782B"
        }
    }
}

enum MarkTool: String, Codable, CaseIterable {
    case pointer, rectangle, ellipse, line, arrow, pen, highlighter, number, text, mosaic, spotlight, redact, picker

    var symbol: String {
        switch self {
        case .pointer: return "cursorarrow"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "minus"
        case .arrow: return "arrow.up.right"
        case .pen: return "pencil.tip"
        case .highlighter: return "highlighter"
        case .number: return "list.number"
        case .text: return "square.and.pencil"
        case .mosaic: return "checkerboard.rectangle"
        case .spotlight: return "sun.max"
        case .redact: return "rectangle.fill"
        case .picker: return "eyedropper"
        }
    }

    var title: String {
        switch self {
        case .pointer: return L("浏览")
        case .rectangle: return L("矩形")
        case .ellipse: return L("椭圆")
        case .line: return L("直线")
        case .arrow: return L("箭头")
        case .pen: return L("画笔")
        case .highlighter: return L("荧光笔")
        case .number: return L("编号")
        case .text: return L("文字")
        case .mosaic: return L("马赛克")
        case .spotlight: return L("聚光灯")
        case .redact: return L("遮盖")
        case .picker: return L("取色")
        }
    }

    /// The drawing tools in toolbar order.
    static let toolbarOrder: [MarkTool] = [
        .rectangle, .ellipse, .line, .arrow, .pen, .number, .text, .mosaic
    ]

    /// Number keys pick tools in toolbar order, as in Snipaste and PixPin.
    /// `0` or `v` switches back to pointer (move selection) mode.
    static func forShortcut(_ key: String) -> MarkTool? {
        if key == "0" || key == "v" { return .pointer }
        guard key.count == 1, let digit = Int(key),
              toolbarOrder.indices.contains(digit - 1) else { return nil }
        return toolbarOrder[digit - 1]
    }

    /// Tools whose marks carry a user-selected color.
    var usesColor: Bool {
        [.rectangle, .ellipse, .line, .arrow, .pen, .highlighter, .number, .text].contains(self)
    }

    /// Tools whose marks are drawn with the line-width setting.
    var usesStroke: Bool {
        [.rectangle, .ellipse, .line, .arrow, .pen, .highlighter].contains(self)
    }
}

enum AnnotationSizeMetrics {
    static let defaultLineWidthPoints = 3.0
    static let lineWidthRange = 2.0...24.0
    static let defaultNumberSizePoints = 14.0
    static let numberSizeRange = 8.0...48.0
    static let numberValueRange = 1...999
    static let textSizeRange = 12.0...72.0
    static let defaultMaskSizePoints = 24.0
    static let maskSizeRange = 2.0...80.0
    static let stepPoints = 1.0

    /// Parses the compact point-size field and normalizes manual input to a
    /// whole point inside the setting's supported range.
    static func clampedPoints(from text: String,
                              within range: ClosedRange<Double>) -> Double? {
        var numeric = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if numeric.lowercased().hasSuffix("pt") {
            numeric.removeLast(2)
            numeric = numeric.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        numeric = numeric.replacingOccurrences(of: ",", with: ".")
        guard let value = Double(numeric), value.isFinite else { return nil }
        return min(range.upperBound, max(range.lowerBound, value.rounded()))
    }

    /// Marks store sizes as a fraction of the image's shortest side so they
    /// survive cropping and history reloads. The input and output use points.
    static func fraction(points: Double, imageSize: CGSize) -> Double {
        let shortestSide = max(1, min(imageSize.width, imageSize.height))
        return max(0.0001, points / Double(shortestSide))
    }

    /// Text is rendered relative to the image height, so its stored size must
    /// use the height too; the shortest side enlarged text in portrait crops.
    static func textFraction(points: Double, imageSize: CGSize) -> Double {
        max(0.0001, points / Double(max(1, imageSize.height)))
    }

    /// Converts a stored fraction back to the whole-point value shown in the toolbar.
    static func points(fromFraction fraction: Double, base: CGFloat,
                       within range: ClosedRange<Double>) -> Double {
        min(range.upperBound, max(range.lowerBound, (fraction * Double(max(1, base))).rounded()))
    }
}

enum TextPresentation: String, CaseIterable, Codable {
    case plain, outlined, highlighted

    var title: String {
        switch self {
        case .plain: return L("无底")
        case .outlined: return L("描边")
        case .highlighted: return L("底色")
        }
    }
}

enum MaskStyle: String, CaseIterable, Codable {
    case blur, pixel

    var title: String {
        L(self == .blur ? "模糊" : "像素")
    }
}

enum MaskStrength: String, CaseIterable, Codable {
    case weak, medium, strong

    var title: String {
        switch self {
        case .weak: return L("弱")
        case .medium: return L("中")
        case .strong: return L("强")
        }
    }

    var fraction: Double {
        switch self {
        case .weak: return 0.012
        case .medium: return 0.024
        case .strong: return 0.045
        }
    }
}

enum SpotlightStrength: String, CaseIterable, Codable {
    case light, deep

    var title: String { L(self == .light ? "浅" : "深") }
    var alpha: Double { self == .light ? 0.36 : 0.58 }
}

enum CaptureAspectRatio: String, CaseIterable, Identifiable {
    case free, square, fourThree, threeTwo, sixteenNine, nineSixteen

    var id: String { rawValue }

    var title: String {
        switch self {
        case .free: return L("自由")
        case .square: return "1:1"
        case .fourThree: return "4:3"
        case .threeTwo: return "3:2"
        case .sixteenNine: return "16:9"
        case .nineSixteen: return "9:16"
        }
    }

    var value: CGFloat? {
        switch self {
        case .free: return nil
        case .square: return 1
        case .fourThree: return 4 / 3
        case .threeTwo: return 3 / 2
        case .sixteenNine: return 16 / 9
        case .nineSixteen: return 9 / 16
        }
    }
}

struct UnitPoint: Codable, Equatable {
    var x: Double
    var y: Double

    init(x: Double, y: Double) {
        self.x = min(1, max(0, x))
        self.y = min(1, max(0, y))
    }

    func scaled(_ size: CGSize) -> CGPoint {
        CGPoint(x: x * size.width, y: y * size.height)
    }
}

struct Mark: Codable, Identifiable, Equatable {
    var id = UUID()
    var tool: MarkTool
    var points: [UnitPoint]
    var colorHex: String
    var filled: Bool?
    var text: String?
    var fontSize: Double?
    var lineWidth: Double?
    var numberSize: Double?
    var arrowDoubleHeaded: Bool?
    var textPresentation: TextPresentation?
    var maskStyle: MaskStyle?
    var maskStrength: MaskStrength?
    var maskSize: Double?
    var spotlightStrength: SpotlightStrength?
}

struct CaptureRecord: Codable, Identifiable {
    var id: UUID
    var createdAt: Date
    var title: String
    var fileName: String
    var text: String = ""
    var translation: String = ""
    var sourceLanguage: String = "auto"
    var targetLanguage: String = "zh-Hans"
    var marks: [Mark] = []
}

struct LanguageChoice: Identifiable {
    let id: String
    let name: String
    /// Language names stay in their own script; "auto detect" and "follow system"
    /// follow the interface language.
    var displayName: String { (id == "auto" || id == "system") ? L(name) : name }
    static let targets = [
        LanguageChoice(id: "zh-Hans", name: "简体中文"),
        LanguageChoice(id: "zh-Hant", name: "繁體中文"),
        LanguageChoice(id: "en", name: "English"),
        LanguageChoice(id: "ja", name: "日本語"),
        LanguageChoice(id: "ko", name: "한국어"),
        LanguageChoice(id: "fr", name: "Français"),
        LanguageChoice(id: "de", name: "Deutsch"),
        LanguageChoice(id: "es", name: "Español")
    ]
    static let defaultTargets = [LanguageChoice(id: "system", name: "跟随系统")] + targets
    static let sources = [LanguageChoice(id: "auto", name: "自动检测")] + targets

    static func resolveTarget(_ raw: String) -> String {
        if raw.isEmpty || raw == "system" {
            return AppLanguage.systemResolved.rawValue
        }
        return raw
    }
}

enum LocalError: LocalizedError {
    case image, capture(String), storage(String)
    var errorDescription: String? {
        switch self {
        case .image: return "无法读取这张图片，请使用 PNG、JPEG、HEIC 或 TIFF 文件。"
        case .capture(let text), .storage(let text): return text
        }
    }
}

extension NSImage {
    var cgImageValue: CGImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        if let cg = cgImage(forProposedRect: nil, context: nil, hints: nil) {
            return cg
        }
        var rect = CGRect(origin: .zero, size: size)
        return cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    var pngData: Data? {
        guard let cg = cgImageValue else { return nil }
        return NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:])
    }
}

extension NSColor {
    convenience init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        self.init(srgbRed: Double((value >> 16) & 255) / 255,
                  green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255, alpha: 1)
    }
}

enum ImageRenderer {
    // Marks use top-left normalized coordinates in both the preview and exported image.
    static func render(_ image: NSImage, marks: [Mark]) -> NSImage {
        guard !marks.isEmpty, let source = image.cgImageValue else { return image }
        let size = CGSize(width: source.width, height: source.height)
        guard size.width > 0, size.height > 0 else { return image }
        guard let context = CGContext(data: nil, width: source.width, height: source.height,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.draw(source, in: CGRect(origin: .zero, size: size))
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for mark in marks {
            guard let first = mark.points.first?.scaled(size),
                  let last = mark.points.last?.scaled(size) else { continue }
            let width = max(2, min(size.width, size.height) * (mark.lineWidth ?? 0.005))
            context.setLineWidth(width)
            let color = NSColor(hex: mark.colorHex).cgColor
            context.setStrokeColor(color)
            let rect = CGRect(x: min(first.x, last.x), y: min(first.y, last.y),
                              width: abs(last.x - first.x), height: abs(last.y - first.y))
            switch mark.tool {
            case .pointer, .picker:
                break
            case .rectangle:
                if mark.filled == true {
                    context.setFillColor(color)
                    context.fill(rect)
                } else {
                    context.stroke(rect)
                }
            case .ellipse:
                if mark.filled == true {
                    context.setFillColor(color)
                    context.fillEllipse(in: rect)
                } else {
                    context.strokeEllipse(in: rect)
                }
            case .line:
                context.beginPath()
                context.move(to: first)
                context.addLine(to: last)
                context.strokePath()
            case .redact:
                context.setFillColor(NSColor.black.cgColor)
                context.fill(rect)
            case .mosaic:
                // Mask only the affected crop (padded for Gaussian blur) so we never
                // blur or pixelate an entire 5K screenshot on every mosaic mark.
                guard rect.width > 0, rect.height > 0, let composite = context.makeImage() else { continue }
                let strength = mark.maskSize ?? (mark.maskStrength ?? .medium).fraction
                let detail = max(1, min(size.width, size.height) * strength)
                let pad: CGFloat = (mark.maskStyle ?? .pixel) == .blur ? ceil(detail * 3.0) : 0
                let fullBounds = CGRect(origin: .zero, size: size)
                let cropRect = rect.insetBy(dx: -pad, dy: -pad).integral.intersection(fullBounds)
                guard cropRect.width >= 1, cropRect.height >= 1,
                      let cropped = composite.cropping(to: cropRect) else { continue }
                let processed: CGImage?
                switch mark.maskStyle ?? .pixel {
                case .blur:
                    processed = blurred(cropped, radius: max(1, detail))
                case .pixel:
                    processed = pixelated(cropped, blockPixels: detail)
                }
                guard let processed else { continue }
                context.saveGState()
                context.clip(to: rect)
                context.translateBy(x: 0, y: size.height)
                context.scaleBy(x: 1, y: -1)
                context.interpolationQuality = mark.maskStyle == .blur ? .high : .none
                let drawRect = CGRect(
                    x: cropRect.minX,
                    y: size.height - cropRect.maxY,
                    width: cropRect.width,
                    height: cropRect.height
                )
                context.draw(processed, in: drawRect)
                context.restoreGState()
            case .spotlight:
                context.saveGState()
                context.setFillColor(NSColor.black.withAlphaComponent(
                    mark.spotlightStrength?.alpha ?? SpotlightStrength.light.alpha).cgColor)
                let path = CGMutablePath()
                path.addRect(CGRect(origin: .zero, size: size))
                path.addRoundedRect(in: rect,
                                    cornerWidth: min(rect.width, rect.height) * 0.025,
                                    cornerHeight: min(rect.width, rect.height) * 0.025)
                context.addPath(path)
                context.fillPath(using: .evenOdd)
                context.setStrokeColor(CGColor(gray: 1, alpha: 0.28))
                context.setLineWidth(max(1, width * 0.45))
                context.stroke(rect)
                context.restoreGState()
            case .number:
                drawNumber(mark.text ?? "1", at: first, color: color, imageSize: size,
                           sizeFraction: mark.numberSize, context: context)
            case .text:
                drawText(mark, at: first, imageSize: size, context: context)
            case .pen:
                Self.addFreehand(mark.points.map { $0.scaled(size) }, to: context)
                context.strokePath()
            case .highlighter:
                context.saveGState()
                context.setAlpha(0.34)
                context.setLineWidth(width * 3.8)
                Self.addFreehand(mark.points.map { $0.scaled(size) }, to: context)
                context.strokePath()
                context.restoreGState()
            case .arrow:
                context.beginPath()
                context.move(to: first)
                context.addLine(to: last)
                let angle = atan2(last.y - first.y, last.x - first.x)
                let length = min(width * 5, hypot(last.x - first.x, last.y - first.y) * 0.4)
                drawArrowHead(in: context, tip: last, angle: angle, length: length)
                if mark.arrowDoubleHeaded == true {
                    drawArrowHead(in: context, tip: first, angle: angle + .pi, length: length)
                }
                context.strokePath()
            }
        }
        guard let output = context.makeImage() else { return image }
        return NSImage(cgImage: output, size: size)
    }

    /// A freehand stroke: consecutive midpoints joined by curves through the
    /// sampled points, so a hand-drawn line has no corners. The caller sets
    /// the stroke color and width, then strokes the path.
    static func addFreehand(_ points: [CGPoint], to context: CGContext) {
        context.beginPath()
        guard let first = points.first, let last = points.last else { return }
        context.move(to: first)
        for (point, next) in zip(points.dropFirst(), points.dropFirst(2)) {
            context.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2),
                                 control: point)
        }
        // A single point is a zero-length line, which the round cap draws as a dot.
        context.addLine(to: last)
    }

    private static func drawNumber(_ text: String, at point: CGPoint, color: CGColor,
                                   imageSize: CGSize, sizeFraction: Double?,
                                   context: CGContext) {
        let shortestSide = min(imageSize.width, imageSize.height)
        let radius: CGFloat
        if let sizeFraction {
            radius = max(2, min(shortestSide * 0.45,
                                shortestSide * max(0.002, sizeFraction)))
        } else {
            // Number marks created before point sizing have no stored size.
            radius = max(9, min(46, shortestSide * 0.022))
        }
        let badge = CGRect(x: point.x - radius, y: point.y - radius,
                           width: radius * 2, height: radius * 2)
        context.saveGState()
        context.setFillColor(color)
        context.fillEllipse(in: badge)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.94))
        context.setLineWidth(max(1, radius * 0.12))
        context.strokeEllipse(in: badge.insetBy(dx: 1, dy: 1))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        let fontScale: CGFloat = text.count >= 3 ? 0.72 : (text.count == 2 ? 0.88 : 1.05)
        let font = NSFont.monospacedDigitSystemFont(ofSize: max(5, radius * fontScale), weight: .bold)
        let nsBadge = NSColor(cgColor: color)?.usingColorSpace(.sRGB)
        let badgeLuminance = nsBadge.map { 0.2126 * $0.redComponent + 0.7152 * $0.greenComponent + 0.0722 * $0.blueComponent } ?? 0
        let textColor: NSColor = badgeLuminance > 0.72
            ? NSColor(srgbRed: 0.08, green: 0.10, blue: 0.14, alpha: 1.0)
            : .white
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: textColor
        ]
        let value = text as NSString
        let valueSize = value.size(withAttributes: attributes)
        value.draw(at: CGPoint(x: point.x - valueSize.width / 2,
                               y: point.y - valueSize.height / 2),
                   withAttributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    private static func drawArrowHead(in context: CGContext, tip: CGPoint,
                                      angle: CGFloat, length: CGFloat) {
        for offset in [-Double.pi / 6, Double.pi / 6] {
            context.move(to: tip)
            context.addLine(to: CGPoint(x: tip.x - length * cos(angle + offset),
                                        y: tip.y - length * sin(angle + offset)))
        }
    }

    private static func drawText(_ mark: Mark, at point: CGPoint,
                                 imageSize: CGSize, context: CGContext) {
        guard let text = mark.text, !text.isEmpty else { return }
        context.saveGState()
        context.clip(to: CGRect(origin: .zero, size: imageSize))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        let presentation = mark.textPresentation ?? .plain
        let foreground = NSColor(hex: mark.colorHex)
        let font = AnnotationTextStyle.font(
            size: max(8, (mark.fontSize ?? 0.035) * imageSize.height))
        var attributes = AnnotationTextStyle.attributes(
            font: font, color: foreground, presentation: presentation)
        let value = text as NSString
        let maxWidth = max(40, imageSize.width - point.x - 4)
        let measuredBounds = value.boundingRect(
            with: NSSize(width: maxWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attributes
        )
        let textSize = CGSize(width: ceil(measuredBounds.width), height: ceil(measuredBounds.height))
        if presentation == .highlighted {
            let padding = max(3, font.pointSize * 0.2)
            let radius = AnnotationTextStyle.plateCornerRadius(for: font.pointSize)
            let box = CGRect(x: point.x - padding, y: point.y - padding * 0.55,
                             width: textSize.width + padding * 2,
                             height: textSize.height + padding * 1.1)
            foreground.withAlphaComponent(0.2).setFill()
            NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius).fill()
            foreground.withAlphaComponent(0.34).setStroke()
            let border = NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
            border.lineWidth = max(0.7, font.pointSize * 0.035)
            border.stroke()
            attributes[.foregroundColor] = AnnotationTextStyle.inkColor(for: foreground)
        }
        let drawRect = CGRect(
            origin: point,
            size: CGSize(width: max(maxWidth, textSize.width + 2), height: textSize.height + 4)
        )
        value.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
        NSGraphicsContext.restoreGraphicsState()
        context.restoreGState()
    }

    private static func pixelated(_ source: CGImage, blockPixels: CGFloat) -> CGImage? {
        let block = max(1, Int(blockPixels.rounded()))
        let width = max(1, source.width / block)
        let height = max(1, source.height / block)
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .low
        context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    private static let ciContext = CIContext(options: [.cacheIntermediates: false])

    private static func blurred(_ source: CGImage, radius: Double) -> CGImage? {
        let input = CIImage(cgImage: source)
        let extent = input.extent
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        guard let output = filter.outputImage?.cropped(to: extent) else { return nil }
        return ciContext.createCGImage(output, from: extent)
    }
}

final class HistoryStore {
    let directory: URL
    private let manager = FileManager.default
    private var indexURL: URL { directory.appendingPathComponent("history.json") }

    init(directory: URL? = nil) throws {
        self.directory = directory ?? AppIdentity.supportDirectoryURL
        try manager.createDirectory(at: self.directory, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
    }

    func load() throws -> [CaptureRecord] {
        guard manager.fileExists(atPath: indexURL.path) else { return [] }
        let data = try Data(contentsOf: indexURL)
        let records = try JSONDecoder().decode([CaptureRecord].self, from: data)
        return records.filter { manager.fileExists(atPath: url(for: $0).path) }
    }

    func save(_ records: [CaptureRecord]) throws {
        let data = try JSONEncoder().encode(records)
        try data.write(to: indexURL, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: indexURL.path)
    }

    func add(_ image: NSImage, title: String) throws -> CaptureRecord {
        guard let data = image.pngData else { throw LocalError.image }
        return try add(pngData: data, title: title)
    }

    /// Stores PNG bytes that are already encoded, so an image that was just
    /// compressed for the pasteboard is not compressed a second time.
    func add(pngData data: Data, title: String) throws -> CaptureRecord {
        let id = UUID()
        let record = CaptureRecord(id: id, createdAt: Date(), title: title, fileName: "\(id).png")
        try data.write(to: url(for: record), options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(for: record).path)
        return record
    }

    func url(for record: CaptureRecord) -> URL {
        directory.appendingPathComponent(URL(fileURLWithPath: record.fileName).lastPathComponent)
    }

    func image(for record: CaptureRecord) -> NSImage? {
        NSImage(contentsOf: url(for: record))
    }

    func removeImage(_ record: CaptureRecord) throws {
        let path = url(for: record)
        if manager.fileExists(atPath: path.path) { try manager.removeItem(at: path) }
    }
}

enum OCRService {
    /// Warms the Vision text pipeline with a throwaway image so the first real
    /// capture does not pay the model paging cost (measured ~15s on a cold start).
    static func warmUp() async {
        let size = 128
        guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: size, height: size))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: CTFontCreateWithName("Helvetica" as CFString, 40, nil),
            .foregroundColor: CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: "A1", attributes: attributes))
        context.textPosition = CGPoint(x: 14, y: 46)
        CTLineDraw(line, context)
        guard let image = context.makeImage() else { return }
        _ = try? await recognize(image)
    }

    static func recognize(_ image: CGImage) async throws -> String {
        let observations = try await recognizeObservations(in: image)
        return observations.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// Runs Vision text recognition with automatic recovery from transient
    /// `TextRecognition.CRImageReaderError` / Neural Engine (`e5rt`) failures:
    /// 1. Standard `.accurate` request on the original (or upscaled) image.
    /// 2. Fresh `.accurate` request on a normalized 8-bit sRGB RGBA image forced to CPU.
    /// 3. Fresh `.fast` request on the normalized image as a final fallback.
    static func recognizeObservations(in image: CGImage) async throws -> [VNRecognizedTextObservation] {
        guard image.width > 0, image.height > 0 else { return [] }
        let languages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR", "fr-FR", "de-DE", "es-ES"]
        let primaryImage = prepareForRecognition(image, forceSRGB: false) ?? image

        do {
            return try await performRecognition(
                on: primaryImage,
                level: .accurate,
                languages: languages,
                autoDetect: true,
                cpuOnly: false
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Retry with a fresh request, normalized 8-bit sRGB pixels, and CPU
            // compute to bypass corrupted Neural Engine / e5rt execution streams.
            let normalized = prepareForRecognition(image, forceSRGB: true) ?? primaryImage
            do {
                return try await performRecognition(
                    on: normalized,
                    level: .accurate,
                    languages: languages,
                    autoDetect: false,
                    cpuOnly: true
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                do {
                    return try await performRecognition(
                        on: normalized,
                        level: .fast,
                        languages: ["zh-Hans", "zh-Hant", "en-US"],
                        autoDetect: false,
                        cpuOnly: true
                    )
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw friendlyOCRError(error)
                }
            }
        }
    }

    private static func performRecognition(
        on image: CGImage,
        level: VNRequestTextRecognitionLevel,
        languages: [String],
        autoDetect: Bool,
        cpuOnly: Bool
    ) async throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = level
        request.usesLanguageCorrection = level == .accurate
        request.automaticallyDetectsLanguage = autoDetect
        if cpuOnly,
           let cpuDevice = MLComputeDevice.allComputeDevices.first(where: {
               if case .cpu = $0 { return true }
               return false
           }) {
            request.setComputeDevice(cpuDevice, for: .main)
        }
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) {
                let supported = (try? request.supportedRecognitionLanguages()) ?? []
                let filtered = languages.filter { supported.contains($0) }
                if !filtered.isEmpty {
                    request.recognitionLanguages = filtered
                }
                let handler = VNImageRequestHandler(cgImage: image, options: [:])
                try handler.perform([request])
                try Task.checkCancellation()
                return request.results ?? []
            }.value
        } onCancel: {
            request.cancel()
        }
    }

    /// Normalizes tiny crops (upscaled to avoid Vision reader bounds errors) and
    /// optionally converts exotic/HDR pixel formats into standard 8-bit sRGB RGBA.
    static func prepareForRecognition(_ image: CGImage, forceSRGB: Bool) -> CGImage? {
        let minDim: CGFloat = 48
        let srcW = CGFloat(image.width)
        let srcH = CGFloat(image.height)
        let scale: CGFloat
        if srcW < minDim || srcH < minDim {
            scale = min(4.0, max(minDim / max(1, srcW), minDim / max(1, srcH)))
        } else {
            scale = 1.0
        }
        let needsResize = scale > 1.01
        guard forceSRGB || needsResize else { return image }

        let dstW = max(1, Int((srcW * scale).rounded(.up)))
        let dstH = max(1, Int((srcH * scale).rounded(.up)))
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: dstW,
                height: dstH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return image
        }
        context.interpolationQuality = .high
        // Paint opaque white behind transparent crops so OCR contrast stays crisp.
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: dstW, height: dstH))
        context.draw(image, in: CGRect(x: 0, y: 0, width: dstW, height: dstH))
        return context.makeImage() ?? image
    }

    static func friendlyOCRError(_ error: Error) -> NSError {
        let nsError = error as NSError
        let raw = "\(nsError.domain) \(nsError.localizedDescription)"
        if raw.contains("CRImageReaderError") || raw.contains("e5rt") {
            return NSError(
                domain: "dev.nookbox.ocr",
                code: -1,
                userInfo: [
                    NSLocalizedDescriptionKey: L("系统文字识别引擎暂时异常，请重试或重启 Trove。")
                ]
            )
        }
        return nsError
    }
}

@MainActor
enum DemoImage {
    static func make() -> NSImage {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1440, pixelsHigh: 900,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                      isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        NSColor(hex: "F6F1E8").setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1440, height: 900)).fill()
        NSColor(hex: "E46442").setFill()
        NSBezierPath(roundedRect: NSRect(x: 88, y: 690, width: 100, height: 8), xRadius: 4, yRadius: 4).fill()
        func text(_ string: String, x: CGFloat, y: CGFloat, size: CGFloat, color: String, bold: Bool = false) {
            let font = NSFont(name: bold ? "Georgia-Bold" : "Georgia", size: size) ?? .systemFont(ofSize: size)
            (string as NSString).draw(at: NSPoint(x: x, y: y),
                                     withAttributes: [.font: font, .foregroundColor: NSColor(hex: color)])
        }
        text("A LITTLE INSPIRATION", x: 88, y: 740, size: 22, color: "8B8378")
        text("Make room", x: 88, y: 545, size: 92, color: "263C35", bold: true)
        text("for good ideas.", x: 88, y: 430, size: 92, color: "263C35", bold: true)
        text("Capture a thought. Understand a new language.", x: 92, y: 285, size: 32, color: "5F6F66")
        text("Keep the things that make you curious.", x: 92, y: 228, size: 32, color: "5F6F66")
        text("NOOKBOX   /   YOUR EVERYDAY COMPANION", x: 92, y: 85, size: 18, color: "8B8378")
        NSGraphicsContext.restoreGraphicsState()
        return NSImage(cgImage: bitmap.cgImage!, size: NSSize(width: 1440, height: 900))
    }
}

/// Drop-in replacement for `ScrollView(.horizontal, ...)` that allows a standard
/// vertical mouse wheel to scroll horizontally without holding Shift, while
/// preserving native horizontal trackpad swipes, Shift+wheel, and vertical
/// scrolling when content does not overflow horizontally.
struct HorizontalWheelScrollView<Content: View>: View {
    let showsIndicators: Bool
    private let content: Content

    init(showsIndicators: Bool = false, @ViewBuilder content: () -> Content) {
        self.showsIndicators = showsIndicators
        self.content = content()
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: showsIndicators) {
            content
                .background(HorizontalWheelScrollBridge())
        }
    }
}

private struct HorizontalWheelScrollBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> HorizontalWheelAnchorView {
        HorizontalWheelAnchorView()
    }

    func updateNSView(_ nsView: HorizontalWheelAnchorView, context: Context) {
        nsView.configureEnclosingScrollViewIfNeeded()
    }

    static func dismantleNSView(_ nsView: HorizontalWheelAnchorView, coordinator: ()) {
        nsView.unregister()
    }
}

@MainActor
private final class HorizontalWheelAnchorView: NSView {
    private static let anchors = NSHashTable<HorizontalWheelAnchorView>.weakObjects()
    private static var localMonitor: Any?
    private static let minimumLineScroll: CGFloat = 24

    private var isRedirectingGesture = false

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            configureEnclosingScrollViewIfNeeded()
            Self.register(self)
        } else {
            unregister()
        }
    }

    func configureEnclosingScrollViewIfNeeded() {
        guard let scrollView = enclosingScrollView else { return }
        if scrollView.horizontalLineScroll < Self.minimumLineScroll {
            scrollView.horizontalLineScroll = Self.minimumLineScroll
        }
    }

    func unregister() {
        isRedirectingGesture = false
        Self.unregister(self)
    }

    private static func register(_ anchor: HorizontalWheelAnchorView) {
        anchors.add(anchor)
        guard localMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { event in
            let handled = MainActor.assumeIsolated {
                handleScrollWheel(event)
            }
            return handled ? nil : event
        }
    }

    private static func unregister(_ anchor: HorizontalWheelAnchorView) {
        anchors.remove(anchor)
        if anchors.allObjects.isEmpty, let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
            localMonitor = nil
        }
    }

    private static func handleScrollWheel(_ event: NSEvent) -> Bool {
        guard event.type == .scrollWheel else { return false }
        let disallowedModifiers: NSEvent.ModifierFlags = [.command, .control, .option]
        guard event.modifierFlags.intersection(disallowedModifiers).isEmpty else { return false }

        let liveAnchors = anchors.allObjects
        if liveAnchors.isEmpty {
            if let monitor = localMonitor {
                NSEvent.removeMonitor(monitor)
                localMonitor = nil
            }
            return false
        }

        // Find the visible horizontally-overflowing scroll view under the cursor.
        var matched: (anchor: HorizontalWheelAnchorView, scrollView: NSScrollView, maxX: CGFloat)?
        for anchor in liveAnchors {
            guard let scrollView = anchor.enclosingScrollView,
                  let window = scrollView.window,
                  event.window === window,
                  window.isVisible,
                  window.attachedSheet == nil,
                  !scrollView.isHiddenOrHasHiddenAncestor,
                  !scrollView.visibleRect.isEmpty else {
                continue
            }
            let pointInScrollView = scrollView.convert(event.locationInWindow, from: nil)
            guard scrollView.visibleRect.contains(pointInScrollView) else { continue }

            // Avoid intercepting when an unrelated AppKit view sits on top of the scroll view.
            if let contentView = window.contentView {
                let pointInContent = contentView.convert(event.locationInWindow, from: nil)
                if let hitView = contentView.hitTest(pointInContent),
                   hitView !== scrollView,
                   !hitView.isDescendant(of: scrollView),
                   !scrollView.isDescendant(of: hitView) {
                    continue
                }
            }

            let documentWidth = scrollView.documentView?.frame.width ?? 0
            let visibleWidth = scrollView.contentView.bounds.width
            let maxX = max(0, documentWidth - visibleWidth)
            guard maxX > 1 else { continue }

            if let existing = matched {
                if scrollView.isDescendant(of: existing.scrollView) {
                    matched = (anchor, scrollView, maxX)
                }
            } else {
                matched = (anchor, scrollView, maxX)
            }
        }

        guard let (anchor, scrollView, maxX) = matched else { return false }

        if scrollView.horizontalLineScroll < minimumLineScroll {
            scrollView.horizontalLineScroll = minimumLineScroll
        }

        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY

        // Complete an active redirected trackpad gesture cleanly so elastic bounce settles.
        let isGestureEnd = event.phase == .ended || event.phase == .cancelled
            || event.momentumPhase == .ended || event.momentumPhase == .cancelled
        if anchor.isRedirectingGesture && isGestureEnd && abs(dx) <= 0.01 && abs(dy) <= 0.01 {
            anchor.isRedirectingGesture = false
            if let mapped = remapVerticalScrollToHorizontal(event) {
                scrollView.scrollWheel(with: mapped)
                return true
            }
            return false
        }

        // Preserve native horizontal scrolling (trackpad horizontal swipe, tilt wheel, Shift+wheel).
        guard abs(dy) > 0.01, abs(dy) > abs(dx) else { return false }

        // If nested inside an outer vertical scroll view and already at the horizontal boundary,
        // let the outer scroll view handle continued vertical scrolling.
        let currentOrigin = scrollView.contentView.bounds.origin
        if scrollView.superview?.enclosingScrollView != nil {
            let scrollingRight = dy < 0
            if (scrollingRight && currentOrigin.x >= maxX - 0.5)
                || (!scrollingRight && currentOrigin.x <= 0.5) {
                return false
            }
        }

        if event.phase == .began || event.phase == .changed {
            anchor.isRedirectingGesture = true
        } else if isGestureEnd {
            anchor.isRedirectingGesture = false
        }

        if let mapped = remapVerticalScrollToHorizontal(event) {
            scrollView.scrollWheel(with: mapped)
            return true
        }

        let step = event.hasPreciseScrollingDeltas ? dy : dy * max(scrollView.horizontalLineScroll, minimumLineScroll)
        let nextX = min(max(0, currentOrigin.x - step), maxX)
        scrollView.contentView.scroll(to: NSPoint(x: nextX, y: currentOrigin.y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        return true
    }

    private static func remapVerticalScrollToHorizontal(_ event: NSEvent) -> NSEvent? {
        guard let copy = event.cgEvent?.copy() else { return nil }
        let axis1 = copy.getIntegerValueField(.scrollWheelEventDeltaAxis1)
        let point1 = copy.getIntegerValueField(.scrollWheelEventPointDeltaAxis1)
        let fixed1 = copy.getDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1)
        copy.setIntegerValueField(.scrollWheelEventDeltaAxis1, value: 0)
        copy.setIntegerValueField(.scrollWheelEventPointDeltaAxis1, value: 0)
        copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 0)
        copy.setIntegerValueField(.scrollWheelEventDeltaAxis2, value: axis1)
        copy.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: point1)
        copy.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: fixed1)
        return NSEvent(cgEvent: copy)
    }
}

import AppKit
import CoreText
import NaturalLanguage
import Translation

/// A paragraph of text found in an image for 原图翻译 (in-place image translation).
/// Rects are image pixels in Core Graphics coordinates, origin at the bottom left.
struct ImageTextSegment: Equatable {
    var text: String
    var lines: [CGRect]
    var centered = false
    /// The text of each line, in the same order as `lines`.
    var lineTexts: [String] = []

    var bounds: CGRect { lines.dropFirst().reduce(lines.first ?? .zero) { $0.union($1) } }

    var lineHeight: CGFloat {
        let heights = lines.map(\.height).sorted()
        return heights.isEmpty ? 0 : heights[heights.count / 2]
    }
}

/// Groups Vision text lines into paragraphs so wrapped sentences are translated
/// as a whole, while stacked labels (menus, lists, table cells) stay separate.
enum ImageTextLayout {
    private struct Line {
        let text: String
        let rect: CGRect
    }

    static func segments(from blocks: [OCRTextBlock], imageSize: CGSize) -> [ImageTextSegment] {
        guard imageSize.width > 0, imageSize.height > 0 else { return [] }
        let imageBounds = CGRect(origin: .zero, size: imageSize)
        let lines = blocks.compactMap { block -> Line? in
            let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let rect = CGRect(x: block.box.minX * imageSize.width, y: block.box.minY * imageSize.height,
                              width: block.box.width * imageSize.width,
                              height: block.box.height * imageSize.height).intersection(imageBounds)
            guard !text.isEmpty, !rect.isNull, rect.width >= 1, rect.height >= 1 else { return nil }
            return Line(text: text, rect: rect)
        }.sorted {
            $0.rect.maxY != $1.rect.maxY ? $0.rect.maxY > $1.rect.maxY : $0.rect.minX < $1.rect.minX
        }

        var paragraphs: [[Line]] = []
        for line in lines {
            var best: Int?
            var bestGap = CGFloat.greatestFiniteMagnitude
            for index in paragraphs.indices where continues(paragraphs[index], with: line) {
                let gap = paragraphs[index][paragraphs[index].count - 1].rect.minY - line.rect.maxY
                if gap < bestGap {
                    best = index
                    bestGap = gap
                }
            }
            if let best { paragraphs[best].append(line) } else { paragraphs.append([line]) }
        }
        return paragraphs.map { lines in
            ImageTextSegment(text: joined(lines.map(\.text)), lines: lines.map(\.rect),
                             centered: isCentered(lines.map(\.rect)), lineTexts: lines.map(\.text))
        }
    }

    private static func continues(_ paragraph: [Line], with next: Line) -> Bool {
        guard let previous = paragraph.last else { return false }
        let above = previous.rect, below = next.rect
        let small = min(above.height, below.height)
        guard max(above.height, below.height) <= small * 1.35 else { return false }
        let gap = above.minY - below.maxY
        guard gap >= -small * 0.35, gap <= small * 0.85 else { return false }
        guard !startsListItem(next.text) else { return false }
        // Only a long line can have wrapped; short stacked lines are labels.
        guard above.width >= small * 9 else { return false }
        // "Check for updates" above "Download automatically": a capitalised
        // line after one without punctuation starts a new item.
        if let first = next.text.first, first.isUppercase,
           let last = previous.text.last, last.isLetter || last.isNumber {
            return false
        }
        let rightEdge = paragraph.map(\.rect.maxX).max() ?? above.maxX
        if abs(above.minX - below.minX) <= small * 0.9 {
            // A wrapped line reaches the paragraph's right edge, and the next
            // line cannot be much wider than the paragraph.
            return above.maxX >= rightEdge - small * 1.5 && below.maxX <= rightEdge + small * 1.2
        }
        if abs(above.midX - below.midX) <= small * 0.7 {
            return below.width <= above.width + small * 2
        }
        return false
    }

    static func startsListItem(_ text: String) -> Bool {
        guard let first = text.first else { return false }
        if "•·‣◦●○■□▪▫►▶✓✔-–—*+→".contains(first) { return true }
        if let scalar = first.unicodeScalars.first, (0x2460...0x2473).contains(scalar.value) { return true }
        let numbered = #"^(\(?\d{1,3}[.)、．](?!\d)|\(\d{1,3}\)|[A-Za-z][.)]\s)"#
        return text.range(of: numbered, options: .regularExpression) != nil
    }

    private static func isCentered(_ lines: [CGRect]) -> Bool {
        guard lines.count >= 2 else { return false }
        let height = lines.map(\.height).min() ?? 0
        let lefts = lines.map(\.minX), middles = lines.map(\.midX)
        let leftSpread = (lefts.max() ?? 0) - (lefts.min() ?? 0)
        let middleSpread = (middles.max() ?? 0) - (middles.min() ?? 0)
        return leftSpread > height && middleSpread <= height * 0.7
    }

    /// Joins wrapped lines: no space inside CJK text, hyphenated words rejoined.
    static func joined(_ parts: [String]) -> String {
        var result = ""
        for part in parts {
            guard let last = result.last, let first = part.first else {
                result += part
                continue
            }
            if last == "-", first.isLowercase, result.dropLast().last?.isLetter == true {
                result.removeLast()
                result += part
            } else if isWide(last) || isWide(first) {
                result += part
            } else {
                result += " " + part
            }
        }
        return result
    }

    /// Han, kana and full-width punctuation, which are written without spaces.
    static func isWide(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x2E80...0x303F, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF,
             0xF900...0xFAFF, 0xFF00...0xFF60, 0x20000...0x2FFFF:
            return true
        default:
            return false
        }
    }
}

struct ImageTranslationGroup: Equatable {
    let source: String
    let indices: [Int]
}

struct ImageTranslationPlan: Equatable {
    let target: String
    let groups: [ImageTranslationGroup]

    var isEmpty: Bool { groups.isEmpty }
    /// The source language reported for the whole image.
    var primarySource: String {
        groups.max { $0.indices.count < $1.indices.count }?.source ?? "auto"
    }
}

/// Decides the target language and which segments need translating.
/// Segments are grouped by script first, because language detection on a
/// short label ("Menu", "OK") is unreliable and Apple Translation needs one
/// source language per batch.
enum ImageTranslationPlanner {
    enum Script: Hashable {
        case han, kana, hangul, latin, other
    }

    private static let latinLanguages: [NLLanguage] = [
        .english, .french, .german, .spanish, .italian, .portuguese, .dutch, .swedish, .danish,
        .norwegian, .finnish, .polish, .czech, .slovak, .hungarian, .romanian, .croatian,
        .turkish, .indonesian, .malay, .vietnamese, .catalan
    ]

    static func script(of text: String) -> Script? {
        var scores: [Script: Int] = [:]
        for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9D:
                scores[.kana, default: 0] += 3
            case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2FFFF:
                scores[.han, default: 0] += 3
            case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF:
                scores[.hangul, default: 0] += 2
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x1E00...0x1EFF:
                scores[.latin, default: 0] += 1
            default:
                scores[.other, default: 0] += 1
            }
        }
        // Japanese mixes kana with kanji.
        if let kana = scores[.kana] {
            scores[.kana] = kana + (scores[.han] ?? 0)
            scores[.han] = nil
        }
        var best: Script?
        var bestScore = 0
        for script in [Script.kana, .han, .hangul, .latin, .other] where (scores[script] ?? 0) > bestScore {
            best = script
            bestScore = scores[script] ?? 0
        }
        return best
    }

    static func family(_ identifier: String) -> String {
        String(identifier.split(separator: "-").first ?? Substring(identifier))
    }

    static func plan(_ segments: [ImageTextSegment], preferredTarget: String) -> ImageTranslationPlan {
        let scripts = segments.map { script(of: $0.text) }
        func detect(_ texts: [String], constraints: [NLLanguage] = [],
                    hints: [NLLanguage: Double] = [:]) -> String? {
            let text = texts.joined(separator: "\n")
            guard !text.isEmpty else { return nil }
            let recognizer = NLLanguageRecognizer()
            if !constraints.isEmpty { recognizer.languageConstraints = constraints }
            if !hints.isEmpty { recognizer.languageHints = hints }
            recognizer.processString(text)
            return recognizer.dominantLanguage?.rawValue
        }
        func texts(_ script: Script) -> [String] {
            zip(segments, scripts).filter { $0.1 == script }.map(\.0.text)
        }

        let han = scripts.contains(.kana) ? "ja"
            : detect(texts(.han), constraints: [.simplifiedChinese, .traditionalChinese]) ?? "zh-Hans"
        // Screenshots are mostly English UI; the hint keeps short words such
        // as "Menu" from being read as French or German.
        let latin = detect(texts(.latin), constraints: latinLanguages,
                           hints: [.english: 0.6, .french: 0.08, .german: 0.08, .spanish: 0.08,
                                   .italian: 0.05, .portuguese: 0.05]) ?? "en"
        let languages: [String?] = segments.indices.map { index in
            switch scripts[index] {
            case .kana?: return "ja"
            case .han?: return han
            case .hangul?: return "ko"
            case .latin?: return latin
            case .other?: return detect([segments[index].text])
            case nil: return nil
            }
        }

        var weights: [String: Int] = [:]
        for (index, language) in languages.enumerated() {
            guard let language else { continue }
            weights[family(language), default: 0] += weight(of: segments[index].text)
        }
        let dominant = weights.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        var target = preferredTarget
        // Chinese text goes to English; everything else to the preferred language.
        if let dominant, dominant == family(preferredTarget) {
            target = dominant == "zh" ? "en" : "zh-Hans"
        }

        var order: [String] = []
        var buckets: [String: [Int]] = [:]
        for (index, language) in languages.enumerated() {
            guard let language, family(language) != family(target) else { continue }
            if buckets[language] == nil { order.append(language) }
            buckets[language, default: []].append(index)
        }
        return ImageTranslationPlan(target: target, groups: order.map {
            ImageTranslationGroup(source: $0, indices: buckets[$0] ?? [])
        })
    }

    private static func weight(of text: String) -> Int {
        text.unicodeScalars.reduce(0) { total, scalar in
            guard scalar.properties.isAlphabetic else { return total }
            return total + (scalar.value >= 0x2E80 ? 3 : 1)
        }
    }
}

struct ImageTranslationItem: Equatable {
    let index: Int
    let text: String
}

/// The translated copy of the current image, kept with the original so the
/// toolbar can switch between them.
struct ImageTranslationResult {
    let original: NSImage
    let translated: NSImage
    var showsTranslation = true
}

/// One source language's segments, waiting for the Apple Translation session
/// of the toolbar that started the run.
struct ImageTranslationAppleBatch: Identifiable, Equatable {
    let id = UUID()
    let hostID: UUID
    let source: String
    let target: String
    let items: [ImageTranslationItem]
}

enum ImageTranslationFailure: LocalizedError {
    case noTranslation, render

    var errorDescription: String? {
        switch self {
        case .noTranslation: return L("翻译服务没有返回译文")
        case .render: return L("无法绘制译文")
        }
    }
}

enum AppleImageTranslation {
    /// Optional per-segment callback bound by `AppModel` so installed-language
    /// runs can stream translated rows live without breaking the closure API.
    @TaskLocal static var onSegmentTranslated: (@Sendable (Int, String) async -> Void)?

    /// Translates straight away when both languages are installed (macOS 26
    /// and later). Returns nil when the system first has to offer a language
    /// download, which needs a view to present it.
    static func translateIfInstalled(_ batch: ImageTranslationAppleBatch) async throws -> [Int: String]? {
        // The installed-language initializer ships with the macOS 26 SDK
        // (Swift 6.2); older toolchains always use the toolbar session.
        #if compiler(>=6.2)
        guard #available(macOS 26.0, *) else { return nil }
        let source = Locale.Language(identifier: batch.source)
        let target = Locale.Language(identifier: batch.target)
        guard await LanguageAvailability().status(from: source, to: target) == .installed else { return nil }
        return try await translate(
            batch.items,
            with: TranslationSession(installedSource: source, target: target),
            onSegment: onSegmentTranslated
        )
        #else
        return nil
        #endif
    }

    /// Translates segments one by one in reading order so each completed line
    /// can be painted onto the screenshot immediately. Results are keyed by
    /// segment index.
    static func translate(_ items: [ImageTranslationItem],
                          with session: TranslationSession,
                          onSegment: (@Sendable (Int, String) async -> Void)? = nil) async throws -> [Int: String] {
        var results: [Int: String] = [:]
        var firstError: Error?
        for item in items {
            try Task.checkCancellation()
            do {
                let response = try await session.translate(item.text)
                results[item.index] = response.targetText
                if let onSegment {
                    await onSegment(item.index, response.targetText)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if results.isEmpty, let firstError { throw firstError }
        return results
    }
}

/// Sends many short segments to an AI service in as few requests as possible.
enum ImageTranslationAI {
    static let instructions = """
    The text contains numbered segments taken from one image, one segment per line, each starting \
    with a marker such as [[1]]. Translate every segment on its own. Return exactly one line per \
    segment, in the same order, starting with the same marker. Keep the markers unchanged; do not \
    merge, split, skip or explain segments.
    """
    static let maximumCharacters = 1_800
    static let maximumItems = 40

    static func prompt(_ items: [ImageTranslationItem]) -> String {
        items.enumerated().map { offset, item in
            "[[\(offset + 1)]] " + item.text.components(separatedBy: .newlines).joined(separator: " ")
        }.joined(separator: "\n")
    }

    /// Reads "[[n]] text" lines; returns translations keyed by marker number.
    static func parse(_ output: String) -> [Int: String] {
        var result: [Int: String] = [:]
        var current: Int?
        for rawLine in output.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            if line.hasPrefix("[["), let close = line.range(of: "]]"),
               let number = Int(line[line.index(line.startIndex, offsetBy: 2)..<close.lowerBound]
                .trimmingCharacters(in: .whitespaces)) {
                var text = line[close.upperBound...].trimmingCharacters(in: .whitespaces)
                if let first = text.first, ":：.".contains(first) {
                    text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                result[number] = text
                current = number
            } else if let current {
                let previous = result[current] ?? ""
                result[current] = previous.isEmpty ? line : previous + " " + line
            }
        }
        return result
    }

    /// Parses only completed `"[[n]] text"` lines from an in-flight stream
    /// (any line terminated by a newline), avoiding half-streamed fragments.
    static func parseCompletedLines(_ output: String) -> [Int: String] {
        guard let lastNewline = output.lastIndex(of: "\n") else { return [:] }
        return parse(String(output[..<lastNewline]))
    }

    static func chunks(_ items: [ImageTranslationItem]) -> [[ImageTranslationItem]] {
        var chunks: [[ImageTranslationItem]] = []
        var current: [ImageTranslationItem] = []
        var characters = 0
        for item in items {
            if !current.isEmpty,
               current.count >= maximumItems || characters + item.text.count > maximumCharacters {
                chunks.append(current)
                current = []
                characters = 0
            }
            current.append(item)
            characters += item.text.count
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    static func translate(_ items: [ImageTranslationItem], source: String, target: String,
                          configuration: AITranslationConfiguration, apiKey: String,
                          service: AITranslationService,
                          onSegment: (@Sendable (Int, String) async -> Void)? = nil) async throws
        -> (translations: [Int: String], api: AITranslationAPI) {
        var configuration = configuration
        var results: [Int: String] = [:]
        for chunk in chunks(items) {
            try Task.checkCancellation()
            var missing = chunk
            // One batch request, then one batch retry for segments the model dropped.
            for _ in 0..<2 where missing.count > 1 {
                var batch = configuration
                batch.instructions = [configuration.instructions.trimmingCharacters(in: .whitespacesAndNewlines),
                                      instructions].filter { !$0.isEmpty }.joined(separator: "\n")
                let currentBatch = missing
                let output: AITranslationResult
                if let onSegment {
                    let tracker = StreamingSegmentTracker()
                    output = try await service.translateStreamingWithProtocolFallback(
                        text: prompt(currentBatch), source: source, target: target,
                        configuration: batch, apiKey: apiKey
                    ) { partial in
                        let completed = parseCompletedLines(partial)
                        for (offset, item) in currentBatch.enumerated() {
                            guard let text = completed[offset + 1]?.trimmingCharacters(in: .whitespacesAndNewlines),
                                  !text.isEmpty,
                                  await tracker.markIfNew(item.index, text: text) else { continue }
                            await onSegment(item.index, text)
                        }
                    }
                    configuration.api = output.api
                    let parsed = parse(output.text)
                    for (offset, item) in currentBatch.enumerated() {
                        if let text = parsed[offset + 1]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                            results[item.index] = text
                            if await tracker.markIfNew(item.index, text: text) {
                                await onSegment(item.index, text)
                            }
                        }
                    }
                } else {
                    output = try await service.translateWithProtocolFallback(
                        text: prompt(currentBatch), source: source, target: target,
                        configuration: batch, apiKey: apiKey)
                    configuration.api = output.api
                    let parsed = parse(output.text)
                    for (offset, item) in currentBatch.enumerated() {
                        if let text = parsed[offset + 1], !text.isEmpty { results[item.index] = text }
                    }
                }
                missing = missing.filter { results[$0.index] == nil }
            }
            for item in missing {
                try Task.checkCancellation()
                let output = try await service.translateWithProtocolFallback(
                    text: item.text, source: source, target: target,
                    configuration: configuration, apiKey: apiKey)
                configuration.api = output.api
                let normalized = output.text.components(separatedBy: .newlines).joined(separator: " ")
                results[item.index] = normalized
                if let onSegment, !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    await onSegment(item.index, normalized)
                }
            }
        }
        return (results, configuration.api)
    }

    private actor StreamingSegmentTracker {
        private var emitted: [Int: String] = [:]

        func markIfNew(_ index: Int, text: String) -> Bool {
            guard emitted[index] != text else { return false }
            emitted[index] = text
            return true
        }
    }
}

struct ImageTranslationPatch {
    let segment: ImageTextSegment
    let translation: String
}

/// Paints translations over the original text. The pixels of each line show
/// where its glyphs are and how large and heavy the font was, so only the
/// glyphs are covered with the background (borders and lines next to them
/// stay), and the translation is drawn in the original colour at a matching
/// size and weight, moved into free space or shrunk until it fits.
enum ImageTranslationRenderer {
    struct RGBA: Equatable {
        var r: Double, g: Double, b: Double, a: Double

        func distance(to other: RGBA) -> Double {
            let dr = r - other.r, dg = g - other.g, db = b - other.b, da = a - other.a
            return (dr * dr + dg * dg + db * db + da * da).squareRoot()
        }

        var luminance: Double {
            func linear(_ value: Double) -> Double {
                let c = value / 255
                return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        }

        func contrast(with other: RGBA) -> Double {
            let lighter = max(luminance, other.luminance), darker = min(luminance, other.luminance)
            return (lighter + 0.05) / (darker + 0.05)
        }
    }

    /// What the pixels say about one line of the original text, in Core
    /// Graphics pixels (origin at the bottom left).
    struct InkLine: Equatable {
        /// Every glyph pixel, i dots and accents included: what the cover hides.
        var ink: CGRect
        /// From the lowest descender to the tallest letter, without floating marks.
        var body: ClosedRange<CGFloat>
        /// The font size the line was drawn at.
        var em: CGFloat
        var baseline: CGFloat
        /// Where the line looks centred: halfway up the capitals, or the middle of CJK characters.
        var center: CGFloat
        /// Chinese, Japanese or Korean characters.
        var wide: Bool
        var bold = false
    }

    /// The size and weight a segment's translation starts from.
    struct Style: Equatable {
        var em: CGFloat
        var bold: Bool
    }

    private struct PixelBuffer {
        let bytes: [UInt8]
        let width: Int
        let height: Int
        let bytesPerRow: Int

        /// Unpremultiplied colour at a Core Graphics pixel (origin bottom left).
        func color(x: Int, y: Int) -> RGBA {
            let offset = (height - 1 - y) * bytesPerRow + x * 4
            let alpha = Double(bytes[offset + 3])
            guard alpha > 0 else { return RGBA(r: 0, g: 0, b: 0, a: 0) }
            let scale = alpha >= 255 ? 1 : 255 / alpha
            return RGBA(r: min(255, Double(bytes[offset]) * scale),
                        g: min(255, Double(bytes[offset + 1]) * scale),
                        b: min(255, Double(bytes[offset + 2]) * scale), a: alpha)
        }
    }

    private struct Bin {
        var count = 0
        var r = 0.0, g = 0.0, b = 0.0, a = 0.0

        mutating func add(_ color: RGBA) {
            count += 1
            r += color.r
            g += color.g
            b += color.b
            a += color.a
        }

        var average: RGBA {
            let n = Double(max(1, count))
            return RGBA(r: r / n, g: g / n, b: b / n, a: a / n)
        }
    }

    private struct Layout {
        /// The original glyphs and the space the translation will take.
        let fills: [CGRect]
        let background: RGBA
        let frame: CGRect
        let text: NSAttributedString
    }

    /// What the pixels say about one segment, measured for every segment
    /// before any translation is laid out, so neighbours can be compared.
    private struct Measurement {
        let background: RGBA
        let foreground: RGBA
        /// One entry per line; nil where no glyphs were found.
        let inks: [InkLine?]
        /// The median font size of the measured lines.
        var em: CGFloat?
        /// The median stem width of the measured lines in pixels, at the size `em`.
        let stem: CGFloat?
        var bold: Bool
        let wide: Bool
    }

    static func render(_ image: CGImage, patches: [ImageTranslationPatch], language: String) -> CGImage? {
        guard let (context, pixels) = bitmap(of: image) else { return nil }
        guard let colorSpace = context.colorSpace else { return nil }
        let imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let found = measurements(of: patches.map(\.segment), pixels: pixels, imageBounds: imageBounds)
        let layouts = zip(patches, found).compactMap { patch, measurement in
            measurement.flatMap {
                layout(patch, measurement: $0, pixels: pixels, imageBounds: imageBounds, language: language,
                       colorSpace: colorSpace)
            }
        }
        for layout in layouts {
            context.saveGState()
            context.setBlendMode(.copy)
            context.setFillColor(cgColor(layout.background, in: colorSpace))
            context.fill(layout.fills)
            context.restoreGState()
        }
        for layout in layouts {
            context.saveGState()
            context.textMatrix = .identity
            let framesetter = CTFramesetterCreateWithAttributedString(layout.text)
            let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                                 CGPath(rect: layout.frame, transform: nil), nil)
            CTFrameDraw(frame, context)
            context.restoreGState()
        }
        return context.makeImage()
    }

    /// Reusable progressive renderer: measures every segment once against the
    /// original pixels (so neighbouring rows share harmonized typography from
    /// the very first line) and composites each translated line in ~2 ms as it
    /// arrives.
    final class ProgressiveSession: @unchecked Sendable {
        private let segments: [ImageTextSegment]
        private let language: String
        private let context: CGContext
        private let colorSpace: CGColorSpace
        private let pixels: PixelBuffer
        private let imageBounds: CGRect
        private let measured: [Measurement?]
        private var layoutsByIndex: [Int: Layout] = [:]

        init?(image: CGImage, segments: [ImageTextSegment], language: String) {
            guard let (context, pixels) = ImageTranslationRenderer.bitmap(of: image),
                  let colorSpace = context.colorSpace else { return nil }
            self.segments = segments
            self.language = language
            self.context = context
            self.colorSpace = colorSpace
            self.pixels = pixels
            self.imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            self.measured = ImageTranslationRenderer.measurements(
                of: segments, pixels: pixels, imageBounds: self.imageBounds
            )
        }

        var patchCount: Int { layoutsByIndex.count }

        /// Adds or updates a single segment's translation and returns the
        /// freshly composited full image, or nil when the text adds no change.
        func apply(index: Int, translation: String) -> CGImage? {
            guard segments.indices.contains(index) else { return nil }
            let cleaned = translation.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, cleaned != segments[index].text,
                  let measurement = measured[index] else { return nil }
            let patch = ImageTranslationPatch(segment: segments[index], translation: cleaned)
            guard let laid = ImageTranslationRenderer.layout(
                patch, measurement: measurement, pixels: pixels,
                imageBounds: imageBounds, language: language, colorSpace: colorSpace
            ) else { return nil }
            layoutsByIndex[index] = laid
            return composite()
        }

        /// Ensures any translations that did not pass through incremental
        /// `apply` calls are included and returns the final composited image.
        func finish(translations: [Int: String]) -> CGImage? {
            for index in translations.keys.sorted() where layoutsByIndex[index] == nil {
                if let text = translations[index] {
                    _ = apply(index: index, translation: text)
                }
            }
            guard !layoutsByIndex.isEmpty else { return nil }
            return composite()
        }

        private func composite() -> CGImage? {
            guard let data = context.data else { return nil }
            let byteCount = pixels.bytes.count
            pixels.bytes.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    memcpy(data, base, byteCount)
                }
            }
            let ordered = layoutsByIndex.keys.sorted().compactMap { layoutsByIndex[$0] }
            for layout in ordered {
                context.saveGState()
                context.setBlendMode(.copy)
                context.setFillColor(ImageTranslationRenderer.cgColor(layout.background, in: colorSpace))
                context.fill(layout.fills)
                context.restoreGState()
            }
            for layout in ordered {
                context.saveGState()
                context.textMatrix = .identity
                let framesetter = CTFramesetterCreateWithAttributedString(layout.text)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0),
                                                     CGPath(rect: layout.frame, transform: nil), nil)
                CTFrameDraw(frame, context)
                context.restoreGState()
            }
            return context.makeImage()
        }
    }

    /// Background and text colours inside a pixel rect (Core Graphics coordinates).
    static func colors(in rect: CGRect, of image: CGImage) -> (background: RGBA, text: RGBA)? {
        guard let (_, pixels) = bitmap(of: image) else { return nil }
        return colors(in: rect, pixels: pixels)
    }

    /// Measures one line of an image: where its glyphs are, and the size and
    /// weight of their font.
    static func inkLine(_ line: CGRect, text: String, of image: CGImage) -> InkLine? {
        guard let (_, pixels) = bitmap(of: image) else { return nil }
        let imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let sample = line.insetBy(dx: -max(2, line.height * 0.22), dy: -max(2, line.height * 0.16))
            .intersection(imageBounds).integral
        guard !sample.isNull, sample.width >= 2, sample.height >= 2 else { return nil }
        let (background, sampledInk) = colors(in: sample, pixels: pixels)
        guard var measured = inkLine(line, text: text, background: background, ink: sampledInk, pixels: pixels)
        else { return nil }
        let ink = inkColor(in: [measured.ink], background: background, pixels: pixels) ?? sampledInk
        if let stem = stemWidth(measured, background: background, ink: ink, pixels: pixels) {
            measured.bold = stem / measured.em > boldThreshold(em: measured.em, wide: measured.wide)
        }
        return measured
    }

    /// The style each segment's translation is drawn in, after lines that
    /// share a row are matched up; nil where no glyphs were found.
    static func styles(of segments: [ImageTextSegment], in image: CGImage) -> [Style?] {
        guard let (_, pixels) = bitmap(of: image) else { return segments.map { _ in nil } }
        let imageBounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        return measurements(of: segments, pixels: pixels, imageBounds: imageBounds).map { measurement in
            guard let measurement, let em = measurement.em else { return nil }
            return Style(em: em, bold: measurement.bold)
        }
    }

    /// Draws the image into an editable bitmap in its own colour space, so
    /// untouched pixels keep their values, plus a copy of the original pixels
    /// for sampling, so one patch never colours the next.
    private static func bitmap(of image: CGImage) -> (CGContext, PixelBuffer)? {
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        func makeContext(_ space: CGColorSpace) -> CGContext? {
            CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        }
        let ownSpace = image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil }
        guard let context = ownSpace.flatMap(makeContext) ?? makeContext(CGColorSpaceCreateDeviceRGB()),
              let data = context.data else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let count = context.bytesPerRow * height
        let bytes = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: count))
        return (context, PixelBuffer(bytes: bytes, width: width, height: height,
                                     bytesPerRow: context.bytesPerRow))
    }

    private static func measurements(of segments: [ImageTextSegment], pixels: PixelBuffer,
                                     imageBounds: CGRect) -> [Measurement?] {
        var found = segments.map { measurement(of: $0, pixels: pixels, imageBounds: imageBounds) }
        harmonize(&found)
        return found
    }

    /// Measures a segment's colours and the glyphs of each of its lines.
    private static func measurement(of segment: ImageTextSegment, pixels: PixelBuffer,
                                    imageBounds: CGRect) -> Measurement? {
        guard !segment.lines.isEmpty else { return nil }
        let lineHeight = max(4, segment.lineHeight)
        let sample = segment.bounds.insetBy(dx: -max(2, lineHeight * 0.22), dy: -max(2, lineHeight * 0.16))
            .intersection(imageBounds).integral
        guard !sample.isNull, sample.width >= 2, sample.height >= 2 else { return nil }
        let (background, sampledInk) = colors(in: sample, pixels: pixels)
        // Vision's boxes vary in height for the same font, so the size comes
        // from the glyph pixels; the box is only the fallback.
        let texts = segment.lineTexts.count == segment.lines.count
            ? segment.lineTexts : Array(repeating: segment.text, count: segment.lines.count)
        var inks = zip(segment.lines, texts).map {
            inkLine($0, text: $1, background: background, ink: sampledInk, pixels: pixels)
        }
        let measured = inks.compactMap { $0 }
        let foreground = inkColor(in: measured.map(\.ink), background: background, pixels: pixels) ?? sampledInk
        var ratios: [CGFloat] = []
        for index in inks.indices {
            guard var line = inks[index],
                  let stem = stemWidth(line, background: background, ink: foreground, pixels: pixels) else { continue }
            line.bold = stem / line.em > boldThreshold(em: line.em, wide: line.wide)
            inks[index] = line
            ratios.append(stem / line.em)
        }
        let em = median(measured.map(\.em))
        let wide = measured.contains(where: \.wide)
        let stem = em.flatMap { em in median(ratios).map { $0 * em } }
        var bold = false
        if let em, let stem { bold = stem / em > boldThreshold(em: em, wide: wide) }
        return Measurement(background: background, foreground: foreground, inks: inks, em: em, stem: stem,
                           bold: bold, wide: wide)
    }

    /// Cells of a table row and labels side by side are nearly always set in
    /// one style, but blur and anti-aliasing make each measure a little
    /// differently. Single lines on one baseline and of about the same size
    /// take their row's median size, and its weight unless their strokes
    /// clearly differ, as in a bold first column.
    private static func harmonize(_ measurements: inout [Measurement?]) {
        var rows: [[Int]] = []
        for index in measurements.indices {
            guard let measurement = measurements[index], measurement.inks.count == 1 else { continue }
            let row = rows.firstIndex { row in
                row.allSatisfy { other in measurements[other].map { sharesRow(measurement, $0) } ?? false }
            }
            if let row { rows[row].append(index) } else { rows.append([index]) }
        }
        for row in rows where row.count > 1 {
            guard let rowEm = median(row.compactMap { measurements[$0]?.em }) else { continue }
            let threshold = boldThreshold(em: rowEm, wide: measurements[row[0]]?.wide ?? false)
            // Compared at one size, so a cell whose size was misread doesn't look bolder.
            let ratios = row.map { measurements[$0]?.stem.map { $0 / rowEm } }
            let known = ratios.compactMap { $0 }
            // Strokes this close are one weight seen through blur; further
            // apart, some cells really are bold.
            if let high = known.max(), let low = known.min(), high - low >= 0.03 {
                for bold in [true, false] {
                    let cluster = row.indices.filter { ((ratios[$0] ?? 0) > threshold) == bold }.map { row[$0] }
                    guard let em = median(cluster.compactMap { measurements[$0]?.em }) else { continue }
                    for index in cluster {
                        measurements[index]?.em = em
                        measurements[index]?.bold = bold
                    }
                }
            } else {
                let bold = median(known).map { $0 > threshold } ?? false
                for index in row {
                    measurements[index]?.em = rowEm
                    measurements[index]?.bold = bold
                }
            }
        }
    }

    private static func sharesRow(_ a: Measurement, _ b: Measurement) -> Bool {
        guard a.inks.count == 1, b.inks.count == 1, let lineA = a.inks[0], let lineB = b.inks[0],
              let emA = a.em, let emB = b.em, a.wide == b.wide else { return false }
        let small = min(emA, emB)
        return max(emA, emB) <= small * 1.2 && abs(lineA.baseline - lineB.baseline) <= max(2, small * 0.15)
    }

    private static func median(_ values: [CGFloat]) -> CGFloat? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted(), middle = sorted.count / 2
        return sorted.count % 2 == 0 ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
    }

    private static func layout(_ patch: ImageTranslationPatch, measurement: Measurement, pixels: PixelBuffer,
                               imageBounds: CGRect, language: String, colorSpace: CGColorSpace) -> Layout? {
        let segment = patch.segment
        guard !segment.lines.isEmpty, measurement.inks.count == segment.lines.count else { return nil }
        let bounds = segment.bounds
        let lineHeight = max(4, segment.lineHeight)
        let padX = max(2, lineHeight * 0.22), padY = max(2, lineHeight * 0.16)
        let background = measurement.background, inks = measurement.inks
        let color = cgColor(measurement.foreground, in: colorSpace)
        let em = measurement.em ?? lineHeight * 0.85
        let bold = measurement.bold
        // Where the original glyphs are, or Vision's box where none were found.
        let area = zip(segment.lines, inks).reduce(CGRect.null) { $0.union($1.1?.ink ?? $1.0) }
        let margin = max(2.5, em * 0.1)
        var fills = zip(segment.lines, inks).map { line, ink in
            ink?.ink.insetBy(dx: -margin, dy: -margin) ?? line.insetBy(dx: -padX, dy: -padY)
        }

        // CJK replacing Latin text is drawn a little taller than the capitals.
        let sourceWide = reach(of: segment.text)?.wide ?? false
        let targetWide = ["zh", "ja", "ko"].contains(ImageTranslationPlanner.family(language))
        let preferred = max(6, em * (targetWide && !sourceWide ? 0.9 : 1))
        let minimum = min(preferred, max(8, preferred * 0.42))
        let single = segment.lines.count == 1
        let centered = segment.centered || (single && inks[0].map {
            centeredInContainer($0, background: background, pixels: pixels)
        } == true)
        func text(_ size: CGFloat) -> NSAttributedString {
            attributed(patch.translation, size: size, bold: bold, color: color, language: language,
                       centered: centered)
        }
        let available = area.union(bounds).insetBy(dx: 0, dy: -padY)
        func fits(_ size: CGFloat, width: CGFloat) -> Bool {
            // One line must stay one line; a paragraph must stay within its lines.
            single ? measure(text(size), width: .greatestFiniteMagnitude).width <= width
                : measure(text(size), width: width).height <= available.height * 1.04
        }

        var width = area.width + max(2, em * 0.2)
        if single, !fits(preferred, width: width) {
            // Let a single label run into empty background instead of shrinking.
            width += freeSpace(beside: area.insetBy(dx: -margin, dy: 0), centered: centered, limit: area.width,
                               lineHeight: em, background: background,
                               pixels: pixels, imageBounds: imageBounds)
        }
        var size = preferred
        if !fits(size, width: width) {
            if fits(minimum, width: width) {
                var low = minimum, high = preferred
                for _ in 0..<9 {
                    let middle = (low + high) / 2
                    if fits(middle, width: width) { low = middle } else { high = middle }
                }
                size = low
            } else {
                size = minimum
            }
        }
        let attributedText = text(size)
        // A point of slack keeps a line that fits exactly from wrapping.
        let frameSize = CGSize(width: width + 1, height: measure(attributedText, width: width).height + 2)
        // Lay the text out once at the origin to see where its lines and glyphs fall.
        let probe = CTFramesetterCreateFrame(CTFramesetterCreateWithAttributedString(attributedText),
                                             CFRange(location: 0, length: 0),
                                             CGPath(rect: CGRect(origin: .zero, size: frameSize), transform: nil), nil)
        let lines = CTFrameGetLines(probe) as? [CTLine] ?? []
        guard !lines.isEmpty else { return nil }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(probe, CFRange(location: 0, length: lines.count), &origins)
        let glyphs = zip(lines, origins).map { line, origin -> CGRect in
            var box = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            if box.isNull || box.isEmpty { box = CTLineGetBoundsWithOptions(line, []) }
            return box.offsetBy(dx: origin.x, dy: origin.y)
        }
        let first = glyphs[0]

        let originX = centered ? area.midX - frameSize.width / 2 : area.minX - (glyphs.map(\.minX).min() ?? 0)
        let originY: CGFloat
        if single, let ink = inks[0], lines.count == 1 {
            // Line up the visual centres: capitals for Latin, whole characters for CJK.
            let bottom = targetWide ? first.minY : origins[0].y
            originY = ink.center - (bottom + first.maxY) / 2
        } else if single || frameSize.height > available.height {
            originY = ((single ? inks[0]?.center : nil) ?? available.midY) - frameSize.height / 2
        } else {
            // A paragraph starts where the top line's letters start.
            let top = zip(segment.lines, inks).max { $0.0.maxY < $1.0.maxY }
            originY = (top?.1?.body.upperBound ?? bounds.maxY) - first.maxY
        }
        let frame = CGRect(x: originX, y: originY, width: frameSize.width, height: frameSize.height)
        fills += glyphs.map { $0.offsetBy(dx: originX, dy: originY).insetBy(dx: -margin, dy: -margin) }
        let clipped = fills.map { $0.intersection(imageBounds) }.filter { !$0.isNull && !$0.isEmpty }.map(\.integral)
        return Layout(fills: clipped, background: background, frame: frame, text: attributedText)
    }

    /// How far a line's glyphs reach above and below the baseline, in ems, as
    /// measured on SF Pro, Helvetica, Georgia and PingFang. i dots and accents
    /// are left out, because the ink scan skips marks that float above the letters.
    static func reach(of text: String) -> (top: CGFloat, bottom: CGFloat, wide: Bool)? {
        var top: CGFloat = 0, bottom: CGFloat = 0, wide = false
        for character in text {
            guard let scalar = String(character).decomposedStringWithCanonicalMapping.unicodeScalars.first
            else { continue }
            var up: CGFloat = 0, down: CGFloat = 0
            switch scalar.value {
            case 0x1100...0x11FF, 0x3040...0x30FF, 0x3130...0x318F, 0x31F0...0x31FF, 0x3400...0x4DBF,
                 0x4E00...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0xFF10...0xFF19, 0xFF21...0xFF3A,
                 0xFF41...0xFF5A, 0x20000...0x2FFFF, 0x3008...0x3011, 0x3014...0x301B:
                (up, down, wide) = (0.8, 0.1, true)
            case 0x3000...0x303F, 0xFF01...0xFF0F, 0xFF1A...0xFF20, 0xFF3B...0xFF40, 0xFF5B...0xFF65:
                // CJK commas and full stops sit low, below the characters.
                (down, wide) = (0.16, true)
            default:
                (up, down) = latinReach(scalar)
            }
            top = max(top, up)
            bottom = max(bottom, down)
        }
        return top > 0 ? (top, bottom, wide) : nil
    }

    private static func latinReach(_ scalar: Unicode.Scalar) -> (CGFloat, CGFloat) {
        switch scalar {
        case "b", "d", "f", "h", "k", "l", "ß", "ð", "ł", "đ", "ħ": return (0.71, 0)
        case "t": return (0.65, 0)
        case "g", "j", "p", "q", "y": return (0.52, 0.19)
        case "þ": return (0.71, 0.19)
        case "Q": return (0.72, 0.07)
        case "(", ")", "[", "]", "{", "}", "|": return (0.71, 0.17)
        case "/", "\\": return (0.71, 0.1)
        case ",", ";": return (0, 0.13)
        case "@": return (0.7, 0.11)
        case "$": return (0.76, 0.07)
        case "%", "&", "#", "?", "!", "'", "\"", "\u{2018}", "\u{2019}", "\u{201C}", "\u{201D}",
             "€", "£", "¥", "^":
            return (0.72, 0)
        default: break
        }
        let properties = scalar.properties
        if properties.isEmojiPresentation { return (0.8, 0.1) }
        if properties.numericType != nil, scalar.value < 0x2000 { return (0.72, 0) }
        guard properties.isAlphabetic else { return (0, 0) }
        if properties.isUppercase { return (0.72, 0) }
        if properties.isLowercase { return (0.52, 0) }
        // Other scripts (Arabic, Thai, Devanagari, …): letters of average reach.
        return (0.72, 0.2)
    }

    /// i dots, accents and underscores, which float apart from the rest of the line.
    private static func hasFloatingMarks(_ text: String) -> Bool {
        text.contains { character in
            guard let first = character.unicodeScalars.first, first.value < 0x2000 else { return false }
            return character == "i" || character == "j" || character == "_"
                || String(character).decomposedStringWithCanonicalMapping.unicodeScalars.count > 1
        }
    }

    /// Finds the glyphs of one line inside (and just around) its Vision box.
    /// Rows and columns inked almost all the way through are borders or rules
    /// and are ignored; the body is the run of inked rows around the densest
    /// one, so a neighbouring line or a border beyond a gap is never included.
    private static func inkLine(_ line: CGRect, text: String, background: RGBA, ink: RGBA,
                                pixels: PixelBuffer) -> InkLine? {
        guard let reach = reach(of: text), line.width >= 2, line.height >= 2 else { return nil }
        let height = line.height
        let threshold = max(28, ink.distance(to: background) * 0.35)
        let padX = max(2, height * 0.2), padY = max(2, height * 0.3)
        let x0 = max(0, Int((line.minX - padX).rounded(.down)))
        let x1 = min(pixels.width, Int((line.maxX + padX).rounded(.up)))
        let y0 = max(0, Int((line.minY - padY).rounded(.down)))
        let y1 = min(pixels.height, Int((line.maxY + padY).rounded(.up)))
        let columns = x1 - x0, rows = y1 - y0
        let bx0 = max(0, Int(line.minX.rounded(.down)) - x0), bx1 = min(columns, Int(line.maxX.rounded(.up)) - x0)
        let by0 = max(0, Int(line.minY.rounded(.down)) - y0), by1 = min(rows, Int(line.maxY.rounded(.up)) - y0)
        guard columns > 0, rows > 0, bx1 > bx0, by1 > by0 else { return nil }

        var mask = [Bool](repeating: false, count: columns * rows)
        var columnInk = [Int](repeating: 0, count: columns)
        for row in 0..<rows {
            for column in 0..<columns
            where pixels.color(x: x0 + column, y: y0 + row).distance(to: background) > threshold {
                mask[row * columns + column] = true
                columnInk[column] += 1
            }
        }
        let ruleColumn = columnInk.map { Double($0) >= Double(rows) * 0.85 }
        let glyphColumns = (bx0..<bx1).filter { !ruleColumn[$0] }
        guard !glyphColumns.isEmpty else { return nil }
        let rowInk = (0..<rows).map { row in glyphColumns.reduce(0) { $0 + (mask[row * columns + $1] ? 1 : 0) } }
        let ruleRow = rowInk.map { glyphColumns.count >= 6 && Double($0) >= Double(glyphColumns.count) * 0.9 }
        guard let seed = (by0..<by1).filter({ !ruleRow[$0] }).max(by: { rowInk[$0] < rowInk[$1] }),
              rowInk[seed] > 0 else { return nil }
        // Rules touching the letters bridge the run but don't count as letters.
        var low = seed, high = seed
        var row = seed - 1
        while row >= 0, rowInk[row] > 0 {
            if !ruleRow[row] { low = row }
            row -= 1
        }
        row = seed + 1
        while row < rows, rowInk[row] > 0 {
            if !ruleRow[row] { high = row }
            row += 1
        }
        let bodyHeight = CGFloat(high - low + 1)
        guard bodyHeight >= max(3, height * 0.3), bodyHeight <= height * 1.45 else { return nil }
        let bodyMin = CGFloat(y0 + low), bodyMax = CGFloat(y0 + high + 1)
        var em = bodyHeight / (reach.top + reach.bottom)
        var baseline = bodyMin + reach.bottom * em
        if !reach.wide {
            // Most Latin letters end on the baseline. Where that line is tells
            // whether a slash, bracket or comma dipped below it in this font.
            var bottoms = [Int: Int]()
            for column in glyphColumns {
                if let bottom = (low...high).first(where: { !ruleRow[$0] && mask[$0 * columns + column] }) {
                    bottoms[bottom, default: 0] += 1
                }
            }
            let total = bottoms.values.reduce(0, +)
            if let mode = bottoms.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) {
                var line = CGFloat(y0 + mode.key)
                // A pixel above the bottom is anti-aliasing, not a descender.
                if line - bodyMin <= max(1, em * 0.03) { line = bodyMin }
                let descends = text.contains { "gjpqyþ".contains($0) }
                if abs(line - baseline) <= em * 0.15
                    || (!descends && line - bodyMin <= bodyHeight * 0.25 && mode.value * 5 >= total) {
                    baseline = line
                    em = (bodyMax - line) / reach.top
                }
            }
        }
        let center = baseline + (reach.top - (reach.wide ? 0.1 : 0)) * em / 2

        // i dots and accents inside the box are covered too.
        var coverLow = low, coverHigh = high
        if hasFloatingMarks(text) {
            let above = min(by1 + 1, high + Int((em * 0.3).rounded(.up)), rows - 1)
            if above > high {
                for row in (high + 1)...above where rowInk[row] > 0 && !ruleRow[row] { coverHigh = row }
            }
            let below = max(by0 - 1, low - Int((em * 0.15).rounded(.up)), 0)
            if below < low {
                for row in stride(from: low - 1, through: below, by: -1) where rowInk[row] > 0 && !ruleRow[row] {
                    coverLow = row
                }
            }
        }
        func columnInked(_ column: Int) -> Bool {
            guard !ruleColumn[column] else { return false }
            for row in coverLow...coverHigh where !ruleRow[row] && mask[row * columns + column] { return true }
            return false
        }
        // Glyph edges just outside the box belong to the line; anything past a gap doesn't.
        guard var left = (bx0..<bx1).first(where: columnInked),
              var right = (bx0..<bx1).last(where: columnInked) else { return nil }
        while left > 0, columnInked(left - 1) { left -= 1 }
        while right < columns - 1, columnInked(right + 1) { right += 1 }
        let inkRect = CGRect(x: x0 + left, y: y0 + coverLow, width: right - left + 1, height: coverHigh - coverLow + 1)
        return InkLine(ink: inkRect, body: bodyMin...bodyMax, em: em, baseline: baseline,
                       center: center, wide: reach.wide)
    }

    /// Bold text has thicker strokes. Rows through the middle of the letters
    /// cross the stems; returns the median crossing in pixels, or nil when the
    /// text is too small or short to tell.
    private static func stemWidth(_ line: InkLine, background: RGBA, ink: RGBA, pixels: PixelBuffer) -> CGFloat? {
        guard line.em >= 11 else { return nil }
        let low: CGFloat, high: CGFloat
        if line.wide {
            let height = line.body.upperBound - line.body.lowerBound
            (low, high) = (line.body.lowerBound + height * 0.25, line.body.upperBound - height * 0.25)
        } else {
            (low, high) = (line.baseline + line.em * 0.12, line.baseline + line.em * 0.4)
        }
        // Spelled out step by step: older compilers time out on the chained version.
        var rowSet = Set<Int>()
        for step in 0..<7 {
            let position: CGFloat = low + (high - low) * CGFloat(step) / 6
            let row = Int(position.rounded(.down))
            let rowPosition = CGFloat(row)
            guard row >= 0, row < pixels.height,
                  rowPosition >= line.body.lowerBound, rowPosition < line.body.upperBound else { continue }
            rowSet.insert(row)
        }
        let rows = rowSet.sorted()
        let firstColumn = max(0, Int(line.ink.minX)), lastColumn = min(pixels.width, Int(line.ink.maxX)) - 1
        guard !rows.isEmpty, lastColumn > firstColumn else { return nil }
        let axis = (r: ink.r - background.r, g: ink.g - background.g, b: ink.b - background.b)
        let norm = axis.r * axis.r + axis.g * axis.g + axis.b * axis.b
        guard norm > 900 else { return nil }
        func coverage(_ x: Int, _ y: Int) -> Double {
            guard x >= 0, x < pixels.width else { return 0 }
            let color = pixels.color(x: x, y: y)
            let projection = (color.r - background.r) * axis.r + (color.g - background.g) * axis.g
                + (color.b - background.b) * axis.b
            return min(1, max(0, projection / norm))
        }
        // Crossings are measured with their anti-aliased edges, to a fraction of a pixel.
        var widths: [Double] = []
        let longest = Double(line.em) * 0.3
        for y in rows {
            let values = (firstColumn - 1...lastColumn + 1).map { coverage($0, y) }
            var index = 1
            while index < values.count - 1 {
                guard values[index] >= 0.5 else {
                    index += 1
                    continue
                }
                var width = values[index - 1]
                var end = index
                while end < values.count - 1, values[end] >= 0.5 {
                    width += values[end]
                    end += 1
                }
                width += values[end]
                if width <= longest { widths.append(width) }
                index = end + 1
            }
        }
        guard widths.count >= 4 else { return nil }
        widths.sort()
        return CGFloat(widths[widths.count / 2])
    }

    /// Stems wider than this, relative to the font size, are bold: regular and
    /// medium stay below it, bold is well above, and semibold sits close to it
    /// (calibrated on SF Pro, Helvetica, Arial, Georgia, Verdana, PingFang and
    /// Hiragino at 12–64 px). CJK strokes are thinner for the character's size,
    /// and small text blurs wider.
    private static func boldThreshold(em: CGFloat, wide: Bool) -> CGFloat {
        wide ? 0.1 + 0.4 / em : 0.122
    }

    /// Whether a single line sits in the middle of something, such as a button
    /// or a tab: the nearest edges on both sides are close and about as far away.
    private static func centeredInContainer(_ line: InkLine, background: RGBA, pixels: PixelBuffer) -> Bool {
        let height = line.body.upperBound - line.body.lowerBound
        let rows = [0.25, 0.5, 0.75].map { Int(line.body.lowerBound + height * $0) }
            .filter { $0 >= 0 && $0 < pixels.height }
        let fringe = max(3, Int(line.em * 0.1)), limit = Int((line.em * 4).rounded())
        guard !rows.isEmpty, limit > fringe else { return false }
        func gap(from start: Int, step: Int) -> Int? {
            for distance in fringe...limit {
                let x = start + step * distance
                guard x >= 0, x < pixels.width else { return distance }
                if rows.contains(where: { pixels.color(x: x, y: $0).distance(to: background) > 30 }) { return distance }
            }
            return nil
        }
        guard let left = gap(from: Int(line.ink.minX), step: -1),
              let right = gap(from: Int(line.ink.maxX) - 1, step: 1) else { return false }
        let tolerance = max(2, line.em * 0.1, CGFloat(max(left, right)) * 0.1)
        return abs(CGFloat(left - right)) <= tolerance
    }

    /// The ink of the glyphs. The commonest strongly contrasting colour inside
    /// the glyph areas keeps a coloured border or icon nearby from becoming the
    /// ink, but thin or blurred strokes are mostly edge pixels, which blend the
    /// ink into the background; the ink itself is the far end of that blend.
    private static func inkColor(in rects: [CGRect], background: RGBA, pixels: PixelBuffer) -> RGBA? {
        var samples: [RGBA] = []
        for rect in rects {
            let x0 = max(0, Int(rect.minX)), x1 = min(pixels.width, Int(rect.maxX.rounded(.up)))
            let y0 = max(0, Int(rect.minY)), y1 = min(pixels.height, Int(rect.maxY.rounded(.up)))
            guard x1 > x0, y1 > y0 else { continue }
            let step = max(1, Int((Double((x1 - x0) * (y1 - y0)) / 20_000).squareRoot().rounded(.up)))
            for y in stride(from: y0, to: y1, by: step) {
                for x in stride(from: x0, to: x1, by: step) { samples.append(pixels.color(x: x, y: y)) }
            }
        }
        let distances = samples.map { $0.distance(to: background) }
        guard let farthest = distances.max(), farthest >= 40 else { return nil }
        var bins: [Int: Bin] = [:]
        var strong: [RGBA] = []
        for (color, distance) in zip(samples, distances) where distance >= farthest * 0.6 {
            bins[binKey(color), default: Bin()].add(color)
            strong.append(color)
        }
        guard let common = mostCommon(bins) else { return nil }
        let axis = (r: common.r - background.r, g: common.g - background.g, b: common.b - background.b)
        let length = (axis.r * axis.r + axis.g * axis.g + axis.b * axis.b).squareRoot()
        guard length > 0 else { return nil }
        // Pixels on the line from the background through that colour, deepest first.
        let along = strong.compactMap { color -> (depth: Double, color: RGBA)? in
            let (r, g, b) = (color.r - background.r, color.g - background.g, color.b - background.b)
            let depth = (r * axis.r + g * axis.g + b * axis.b) / length
            let offset = max(0, r * r + g * g + b * b - depth * depth).squareRoot()
            return depth > 0 && offset <= max(24, length * 0.15) ? (depth, color) : nil
        }.sorted { $0.depth > $1.depth }
        var core = Bin()
        for item in along.prefix(max(3, along.count / 5)) { core.add(item.color) }
        var text = core.count >= 3 ? core.average : common
        text.a = 255
        return background.a >= 128 && text.contrast(with: background) < 2.4 ? nil : text
    }

    private static func binKey(_ color: RGBA) -> Int {
        let red: Int = Int(color.r) >> 3
        let green: Int = Int(color.g) >> 3
        let blue: Int = Int(color.b) >> 3
        let alpha: Int = Int(color.a) >> 6
        return (red << 15) | (green << 10) | (blue << 5) | alpha
    }

    private static func mostCommon(_ bins: [Int: Bin]) -> RGBA? {
        bins.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.value.average
    }

    /// The most common colour is the background; the most common colour among
    /// strongly contrasting pixels is the ink.
    private static func colors(in rect: CGRect, pixels: PixelBuffer) -> (background: RGBA, text: RGBA) {
        let x0 = max(0, Int(rect.minX)), x1 = min(pixels.width, Int(rect.maxX.rounded(.up)))
        let y0 = max(0, Int(rect.minY)), y1 = min(pixels.height, Int(rect.maxY.rounded(.up)))
        let white = RGBA(r: 255, g: 255, b: 255, a: 255)
        guard x1 > x0, y1 > y0 else { return (white, contrasting(white)) }
        let step = max(1, Int((Double((x1 - x0) * (y1 - y0)) / 40_000).squareRoot().rounded(.up)))
        var samples: [RGBA] = []
        var bins: [Int: Bin] = [:]
        for y in stride(from: y0, to: y1, by: step) {
            for x in stride(from: x0, to: x1, by: step) {
                let color = pixels.color(x: x, y: y)
                samples.append(color)
                bins[binKey(color), default: Bin()].add(color)
            }
        }
        let background = mostCommon(bins) ?? white
        let distances = samples.map { $0.distance(to: background) }
        let threshold = max(48, (distances.max() ?? 0) * 0.6)
        var ink: [Int: Bin] = [:]
        for (color, distance) in zip(samples, distances) where distance >= threshold {
            ink[binKey(color), default: Bin()].add(color)
        }
        var text = mostCommon(ink) ?? contrasting(background)
        text.a = 255
        if background.a >= 128, text.contrast(with: background) < 2.4 { text = contrasting(background) }
        return (background, text)
    }

    private static func contrasting(_ background: RGBA) -> RGBA {
        background.a >= 128 && background.luminance < 0.4
            ? RGBA(r: 255, g: 255, b: 255, a: 255) : RGBA(r: 28, g: 28, b: 30, a: 255)
    }

    /// Width of uniform background next to a single line, for labels whose
    /// translation is longer than the original.
    private static func freeSpace(beside cover: CGRect, centered: Bool, limit: CGFloat, lineHeight: CGFloat,
                                  background: RGBA, pixels: PixelBuffer, imageBounds: CGRect) -> CGFloat {
        let rows = Array(stride(from: Int(cover.minY), to: Int(cover.maxY), by: max(1, Int(lineHeight / 6))))
        let step = max(1, Int(lineHeight / 8))
        func run(from start: Int, direction: Int, available: Int) -> Int {
            var distance = 0
            while distance + step <= available {
                let x = start + direction * (distance + step)
                guard x >= 0, x < pixels.width else { break }
                if rows.contains(where: { $0 >= 0 && $0 < pixels.height
                    && pixels.color(x: x, y: $0).distance(to: background) > 30 }) { break }
                distance += step
            }
            return distance
        }
        let limit = Int(limit)
        let margin = lineHeight * 0.4
        let right = run(from: Int(cover.maxX) - 1, direction: 1,
                        available: min(limit, Int(imageBounds.maxX - cover.maxX)))
        guard centered else { return max(0, CGFloat(right) - margin) }
        let left = run(from: Int(cover.minX), direction: -1,
                       available: min(limit, Int(cover.minX - imageBounds.minX)))
        return max(0, CGFloat(min(left, right)) * 2 - margin * 2)
    }

    private static func attributed(_ text: String, size: CGFloat, bold: Bool, color: CGColor, language: String,
                                   centered: Bool) -> NSAttributedString {
        let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size, language as CFString)
            ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        var alignment: CTTextAlignment = centered ? .center : .natural
        var lineBreak = CTLineBreakMode.byWordWrapping
        let style = withUnsafeBytes(of: &alignment) { alignmentBytes in
            withUnsafeBytes(of: &lineBreak) { lineBreakBytes in
                let settings = [
                    CTParagraphStyleSetting(spec: .alignment, valueSize: alignmentBytes.count,
                                            value: alignmentBytes.baseAddress!),
                    CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: lineBreakBytes.count,
                                            value: lineBreakBytes.baseAddress!)
                ]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
        return NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
            NSAttributedString.Key(kCTLanguageAttributeName as String): language
        ])
    }

    private static func measure(_ text: NSAttributedString, width: CGFloat) -> CGSize {
        let framesetter = CTFramesetterCreateWithAttributedString(text)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: max(1, width), height: .greatestFiniteMagnitude), nil)
        return CGSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
    }

    private static func cgColor(_ color: RGBA, in space: CGColorSpace) -> CGColor {
        CGColor(colorSpace: space, components: [color.r / 255, color.g / 255, color.b / 255, color.a / 255])
            ?? CGColor(red: color.r / 255, green: color.g / 255, blue: color.b / 255, alpha: color.a / 255)
    }
}

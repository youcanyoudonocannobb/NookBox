import AppKit
import CoreText
import Foundation
import PDFKit
import UniformTypeIdentifiers

enum PDFPageSizePreset: String, CaseIterable, Identifiable {
    case a4Portrait
    case a4Landscape
    case fitContent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a4Portrait: return L("A4 纵向")
        case .a4Landscape: return L("A4 横向")
        case .fitContent: return L("自适应图片")
        }
    }

    /// Standard point dimensions (72 dpi).
    var documentSize: CGSize {
        switch self {
        case .a4Portrait, .fitContent:
            return CGSize(width: 595.28, height: 841.89)
        case .a4Landscape:
            return CGSize(width: 841.89, height: 595.28)
        }
    }
}

enum PDFInputKind: Equatable {
    case image
    case richDocument
    case markdown
    case plainText
    case pdf
    case unsupported

    var badge: String {
        switch self {
        case .image: return L("图片")
        case .richDocument: return L("文档")
        case .markdown: return "Markdown"
        case .plainText: return L("文本")
        case .pdf: return "PDF"
        case .unsupported: return L("不支持")
        }
    }

    var symbol: String {
        switch self {
        case .image: return "photo"
        case .richDocument: return "doc.richtext"
        case .markdown: return "text.document"
        case .plainText: return "doc.plaintext"
        case .pdf: return "doc.fill"
        case .unsupported: return "questionmark.circle"
        }
    }
}

struct PDFConversionItem: Identifiable, Equatable {
    let id: UUID
    let url: URL
    let kind: PDFInputKind

    init(id: UUID = UUID(), url: URL) {
        self.id = id
        self.url = url
        self.kind = PDFToolbox.classify(url: url)
    }

    var fileName: String { url.lastPathComponent }
    var fileExtension: String { url.pathExtension.uppercased() }
}

enum PDFTextAnchor: String, CaseIterable, Identifiable {
    case topLeft
    case topCenter
    case topRight
    case center
    case bottomLeft
    case bottomCenter
    case bottomRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .topLeft: return L("左上")
        case .topCenter: return L("顶部居中")
        case .topRight: return L("右上")
        case .center: return L("居中")
        case .bottomLeft: return L("左下")
        case .bottomCenter: return L("底部居中")
        case .bottomRight: return L("右下")
        }
    }
}

enum PDFToolboxError: LocalizedError, Equatable {
    case noInputFiles
    case unsupportedFile(String)
    case unreadableFile(String)
    case invalidPDF
    case invalidPageRange(String)
    case cannotDeleteLastPage
    case renderFailed

    var errorDescription: String? {
        switch self {
        case .noInputFiles:
            return L("请先添加要转换的文件。")
        case .unsupportedFile(let name):
            return "\(L("暂不支持转换该文件格式"))：\(name)"
        case .unreadableFile(let name):
            return "\(L("无法读取文件"))：\(name)"
        case .invalidPDF:
            return L("无法读取该 PDF 文件。")
        case .invalidPageRange(let spec):
            return "\(L("页码范围无效"))：\(spec)"
        case .cannotDeleteLastPage:
            return L("PDF 至少需要保留 1 页。")
        case .renderFailed:
            return L("生成 PDF 失败。")
        }
    }
}

enum PDFToolbox {
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tiff", "tif", "webp", "gif", "bmp"
    ]
    static let richDocumentExtensions: Set<String> = [
        "docx", "doc", "rtf", "rtfd", "html", "htm", "odt", "webarchive"
    ]
    static let markdownExtensions: Set<String> = ["md", "markdown"]
    static let plainTextExtensions: Set<String> = [
        "txt", "text", "json", "xml", "csv", "tsv", "yaml", "yml", "toml", "ini",
        "log", "sql", "swift", "py", "js", "ts", "jsx", "tsx", "css", "scss",
        "c", "h", "cpp", "hpp", "java", "kt", "go", "rs", "rb", "php", "sh", "zsh"
    ]

    static var allowedConversionContentTypes: [UTType] {
        var types: [UTType] = [.pdf, .image, .plainText, .rtf, .rtfd, .html, .json, .xml, .commaSeparatedText]
        for ext in ["docx", "doc", "md", "markdown", "webp", "heic", "yaml", "yml"] {
            if let t = UTType(filenameExtension: ext) {
                types.append(t)
            }
        }
        return types
    }

    static func classify(url: URL) -> PDFInputKind {
        let ext = url.pathExtension.lowercased()
        if ext == "pdf" { return .pdf }
        if imageExtensions.contains(ext) { return .image }
        if richDocumentExtensions.contains(ext) { return .richDocument }
        if markdownExtensions.contains(ext) { return .markdown }
        if plainTextExtensions.contains(ext) { return .plainText }
        if let type = UTType(filenameExtension: ext) {
            if type.conforms(to: .image) { return .image }
            if type.conforms(to: .pdf) { return .pdf }
            if type.conforms(to: .plainText) { return .plainText }
        }
        return .unsupported
    }

    // MARK: - Convert Files to PDF

    static func convertFiles(
        _ urls: [URL],
        pageSize: PDFPageSizePreset = .a4Portrait,
        margin: CGFloat = 36
    ) throws -> PDFDocument {
        guard !urls.isEmpty else { throw PDFToolboxError.noInputFiles }
        let output = PDFDocument()

        for url in urls {
            let kind = classify(url: url)
            switch kind {
            case .pdf:
                guard let source = PDFDocument(url: url), source.pageCount > 0 else {
                    throw PDFToolboxError.unreadableFile(url.lastPathComponent)
                }
                appendDocument(source, to: output, after: nil)

            case .image:
                guard let image = NSImage(contentsOf: url) else {
                    throw PDFToolboxError.unreadableFile(url.lastPathComponent)
                }
                let pageDoc = try renderImageAsPDF(image, pageSize: pageSize, margin: margin)
                appendDocument(pageDoc, to: output, after: nil)

            case .richDocument:
                let attributed = try loadRichDocument(at: url)
                let pageDoc = try renderAttributedStringAsPDF(
                    attributed,
                    pageSize: pageSize.documentSize,
                    margin: margin
                )
                appendDocument(pageDoc, to: output, after: nil)

            case .markdown:
                guard let text = readTextFile(at: url) else {
                    throw PDFToolboxError.unreadableFile(url.lastPathComponent)
                }
                let attributed = attributedStringFromMarkdown(text)
                let pageDoc = try renderAttributedStringAsPDF(
                    attributed,
                    pageSize: pageSize.documentSize,
                    margin: margin
                )
                appendDocument(pageDoc, to: output, after: nil)

            case .plainText:
                guard let text = readTextFile(at: url) else {
                    throw PDFToolboxError.unreadableFile(url.lastPathComponent)
                }
                let isCode = ["json", "xml", "yaml", "yml", "sql", "swift", "py", "js", "ts", "sh"]
                    .contains(url.pathExtension.lowercased())
                let attributed = attributedStringFromPlainText(text, monospaced: isCode)
                let pageDoc = try renderAttributedStringAsPDF(
                    attributed,
                    pageSize: pageSize.documentSize,
                    margin: margin
                )
                appendDocument(pageDoc, to: output, after: nil)

            case .unsupported:
                throw PDFToolboxError.unsupportedFile(url.lastPathComponent)
            }
        }

        guard output.pageCount > 0 else { throw PDFToolboxError.renderFailed }
        return output
    }

    static func renderImageAsPDF(
        _ image: NSImage,
        pageSize: PDFPageSizePreset,
        margin: CGFloat = 36
    ) throws -> PDFDocument {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw PDFToolboxError.renderFailed
        }
        let imgWidth = max(1, CGFloat(cgImage.width))
        let imgHeight = max(1, CGFloat(cgImage.height))

        let mediaSize: CGSize
        let drawRect: CGRect
        switch pageSize {
        case .fitContent:
            let maxSide: CGFloat = 1440
            let scale = min(1.0, maxSide / max(imgWidth, imgHeight))
            mediaSize = CGSize(width: max(72, (imgWidth * scale).rounded()),
                               height: max(72, (imgHeight * scale).rounded()))
            drawRect = CGRect(origin: .zero, size: mediaSize)
        case .a4Portrait, .a4Landscape:
            mediaSize = pageSize.documentSize
            let safeMargin = min(margin, min(mediaSize.width, mediaSize.height) / 6)
            let content = CGRect(
                x: safeMargin,
                y: safeMargin,
                width: mediaSize.width - safeMargin * 2,
                height: mediaSize.height - safeMargin * 2
            )
            let fitScale = min(content.width / imgWidth, content.height / imgHeight)
            let w = imgWidth * fitScale
            let h = imgHeight * fitScale
            drawRect = CGRect(
                x: content.midX - w / 2,
                y: content.midY - h / 2,
                width: w,
                height: h
            )
        }

        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: mediaSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw PDFToolboxError.renderFailed
        }
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.white.cgColor)
        context.fill(mediaBox)
        context.interpolationQuality = .high
        context.draw(cgImage, in: drawRect)
        context.endPDFPage()
        context.closePDF()

        guard let document = PDFDocument(data: data as Data), document.pageCount > 0 else {
            throw PDFToolboxError.renderFailed
        }
        return document
    }

    /// Paginates an attributed string cleanly across PDF pages via CoreText,
    /// producing crisp, selectable vector text PDFs without requiring a view.
    static func renderAttributedStringAsPDF(
        _ attributed: NSAttributedString,
        pageSize: CGSize = PDFPageSizePreset.a4Portrait.documentSize,
        margin: CGFloat = 42
    ) throws -> PDFDocument {
        let contentString: NSAttributedString = attributed.length > 0
            ? attributed
            : NSAttributedString(string: " ", attributes: [.font: NSFont.systemFont(ofSize: 11)])

        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw PDFToolboxError.renderFailed
        }

        let framesetter = CTFramesetterCreateWithAttributedString(contentString)
        let textRect = CGRect(
            x: margin,
            y: margin,
            width: max(80, pageSize.width - margin * 2),
            height: max(80, pageSize.height - margin * 2)
        )
        let framePath = CGPath(rect: textRect, transform: nil)
        let totalLength = contentString.length
        var currentIndex = 0
        var pageGuard = 0

        while currentIndex < totalLength && pageGuard < 2000 {
            pageGuard += 1
            context.beginPDFPage(nil)
            context.setFillColor(NSColor.white.cgColor)
            context.fill(mediaBox)
            context.textMatrix = .identity

            let frame = CTFramesetterCreateFrame(
                framesetter,
                CFRange(location: currentIndex, length: 0),
                framePath,
                nil
            )
            CTFrameDraw(frame, context)
            let visible = CTFrameGetVisibleStringRange(frame)
            context.endPDFPage()

            if visible.length <= 0 {
                break
            }
            currentIndex += visible.length
        }
        context.closePDF()

        guard let document = PDFDocument(data: data as Data), document.pageCount > 0 else {
            throw PDFToolboxError.renderFailed
        }
        return document
    }

    // MARK: - Edit PDF

    /// Parses 1-based page ranges like `"1-3, 5, 7-8"` into 0-based indices.
    static func parsePageRanges(_ spec: String, totalPages: Int) throws -> [Int] {
        let cleaned = spec
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard totalPages > 0, !cleaned.isEmpty else {
            throw PDFToolboxError.invalidPageRange(spec)
        }

        var result: [Int] = []
        var seen = Set<Int>()
        for token in cleaned.split(separator: ",") {
            let part = String(token)
            if part.contains("-") {
                let bounds = part.split(separator: "-", omittingEmptySubsequences: false)
                guard bounds.count == 2,
                      let start = Int(bounds[0]),
                      let end = Int(bounds[1]),
                      start >= 1, end <= totalPages, start <= end else {
                    throw PDFToolboxError.invalidPageRange(spec)
                }
                for page in start...end {
                    let zeroBased = page - 1
                    if seen.insert(zeroBased).inserted { result.append(zeroBased) }
                }
            } else {
                guard let page = Int(part), page >= 1, page <= totalPages else {
                    throw PDFToolboxError.invalidPageRange(spec)
                }
                let zeroBased = page - 1
                if seen.insert(zeroBased).inserted { result.append(zeroBased) }
            }
        }

        guard !result.isEmpty else { throw PDFToolboxError.invalidPageRange(spec) }
        return result
    }

    static func extractPages(from document: PDFDocument, zeroBasedIndices: [Int]) throws -> PDFDocument {
        guard !zeroBasedIndices.isEmpty else { throw PDFToolboxError.invalidPageRange("") }
        let output = PDFDocument()
        for index in zeroBasedIndices {
            guard index >= 0, index < document.pageCount,
                  let page = document.page(at: index)?.copy() as? PDFPage else {
                throw PDFToolboxError.invalidPageRange("\(index + 1)")
            }
            output.insert(page, at: output.pageCount)
        }
        return output
    }

    static func rotatePage(in document: PDFDocument, at index: Int, deltaDegrees: Int) {
        guard let page = document.page(at: index) else { return }
        let next = ((page.rotation + deltaDegrees) % 360 + 360) % 360
        page.rotation = next
    }

    static func rotateAllPages(in document: PDFDocument, deltaDegrees: Int) {
        for index in 0..<document.pageCount {
            rotatePage(in: document, at: index, deltaDegrees: deltaDegrees)
        }
    }

    static func movePage(in document: PDFDocument, from sourceIndex: Int, to destinationIndex: Int) {
        guard sourceIndex != destinationIndex,
              sourceIndex >= 0, sourceIndex < document.pageCount,
              destinationIndex >= 0, destinationIndex < document.pageCount,
              let page = document.page(at: sourceIndex) else { return }
        document.removePage(at: sourceIndex)
        document.insert(page, at: destinationIndex)
    }

    static func deletePage(in document: PDFDocument, at index: Int) throws {
        guard document.pageCount > 1 else { throw PDFToolboxError.cannotDeleteLastPage }
        guard index >= 0, index < document.pageCount else { return }
        document.removePage(at: index)
    }

    static func appendDocument(_ incoming: PDFDocument, to target: PDFDocument, after index: Int?) {
        var insertIndex = index.map { min(max(0, $0 + 1), target.pageCount) } ?? target.pageCount
        for pageIndex in 0..<incoming.pageCount {
            guard let copy = incoming.page(at: pageIndex)?.copy() as? PDFPage else { continue }
            target.insert(copy, at: insertIndex)
            insertIndex += 1
        }
    }

    /// Adds a standard PDF FreeText annotation so it renders and stays editable
    /// across Preview, Chrome, Acrobat, and NookBox.
    @discardableResult
    static func addTextAnnotation(
        to document: PDFDocument,
        pageIndex: Int,
        text: String,
        fontSize: CGFloat,
        color: NSColor,
        anchor: PDFTextAnchor
    ) -> PDFAnnotation? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let page = document.page(at: pageIndex) else { return nil }

        let mediaBox = page.bounds(for: .mediaBox)
        let font = NSFont.systemFont(ofSize: max(8, min(fontSize, 72)), weight: .medium)
        let maxWidth = max(120, mediaBox.width - 72)
        let measured = (trimmed as NSString).boundingRect(
            with: NSSize(width: maxWidth, height: mediaBox.height - 72),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        let boxSize = CGSize(
            width: min(maxWidth, ceil(measured.width) + 20),
            height: max(ceil(measured.height) + 14, font.pointSize + 14)
        )
        let pad: CGFloat = 32
        let origin: CGPoint
        switch anchor {
        case .topLeft:
            origin = CGPoint(x: mediaBox.minX + pad, y: mediaBox.maxY - pad - boxSize.height)
        case .topCenter:
            origin = CGPoint(x: mediaBox.midX - boxSize.width / 2, y: mediaBox.maxY - pad - boxSize.height)
        case .topRight:
            origin = CGPoint(x: mediaBox.maxX - pad - boxSize.width, y: mediaBox.maxY - pad - boxSize.height)
        case .center:
            origin = CGPoint(x: mediaBox.midX - boxSize.width / 2, y: mediaBox.midY - boxSize.height / 2)
        case .bottomLeft:
            origin = CGPoint(x: mediaBox.minX + pad, y: mediaBox.minY + pad)
        case .bottomCenter:
            origin = CGPoint(x: mediaBox.midX - boxSize.width / 2, y: mediaBox.minY + pad)
        case .bottomRight:
            origin = CGPoint(x: mediaBox.maxX - pad - boxSize.width, y: mediaBox.minY + pad)
        }

        let annotation = PDFAnnotation(
            bounds: CGRect(origin: origin, size: boxSize),
            forType: .freeText,
            withProperties: nil
        )
        annotation.contents = trimmed
        annotation.font = font
        annotation.fontColor = color
        annotation.color = .clear
        annotation.alignment = (anchor == .topCenter || anchor == .center || anchor == .bottomCenter) ? .center : .left
        annotation.userName = "NookBoxText"
        page.addAnnotation(annotation)
        return annotation
    }

    /// Burns a crisp diagonal vector watermark into the selected pages while
    /// preserving original vector text and annotations on every page.
    static func applyWatermark(
        to document: PDFDocument,
        text: String,
        fontSize: CGFloat = 44,
        opacity: CGFloat = 0.22,
        angleDegrees: CGFloat = 35,
        color: NSColor = NSColor(srgbRed: 0.45, green: 0.48, blue: 0.55, alpha: 1),
        pageIndices: [Int]
    ) throws -> PDFDocument {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, document.pageCount > 0 else { return document }

        let targetSet = Set(pageIndices)
        let outputData = NSMutableData()
        guard let consumer = CGDataConsumer(data: outputData as CFMutableData) else {
            throw PDFToolboxError.renderFailed
        }
        var firstBox = document.page(at: 0)?.bounds(for: .mediaBox) ?? CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let context = CGContext(consumer: consumer, mediaBox: &firstBox, nil) else {
            throw PDFToolboxError.renderFailed
        }

        let watermarkColor = color.withAlphaComponent(min(max(opacity, 0.04), 0.9))
        let font = NSFont.systemFont(ofSize: max(14, min(fontSize, 120)), weight: .bold)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: watermarkColor
        ]
        let attributed = NSAttributedString(string: trimmed, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attributed)
        let textBounds = CTLineGetBoundsWithOptions(line, [])

        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            var box = page.bounds(for: .mediaBox)
            let pageInfo: [CFString: Any] = [
                kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)
            ]
            context.beginPDFPage(pageInfo as CFDictionary)
            page.draw(with: .mediaBox, to: context)
            if targetSet.contains(index) {
                context.saveGState()
                context.translateBy(x: box.midX, y: box.midY)
                context.rotate(by: angleDegrees * .pi / 180.0)
                context.textMatrix = .identity
                context.textPosition = CGPoint(x: -textBounds.width / 2, y: -textBounds.height / 2)
                CTLineDraw(line, context)
                context.restoreGState()
            }
            context.endPDFPage()
        }
        context.closePDF()

        guard let result = PDFDocument(data: outputData as Data), result.pageCount == document.pageCount else {
            throw PDFToolboxError.renderFailed
        }
        if let attrs = document.documentAttributes {
            result.documentAttributes = attrs
        }
        return result
    }

    static func updateMetadata(of document: PDFDocument, title: String, author: String, subject: String) {
        var attributes = document.documentAttributes ?? [:]
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanAuthor = author.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTitle.isEmpty { attributes.removeValue(forKey: PDFDocumentAttribute.titleAttribute) }
        else { attributes[PDFDocumentAttribute.titleAttribute] = cleanTitle }
        if cleanAuthor.isEmpty { attributes.removeValue(forKey: PDFDocumentAttribute.authorAttribute) }
        else { attributes[PDFDocumentAttribute.authorAttribute] = cleanAuthor }
        if cleanSubject.isEmpty { attributes.removeValue(forKey: PDFDocumentAttribute.subjectAttribute) }
        else { attributes[PDFDocumentAttribute.subjectAttribute] = cleanSubject }
        document.documentAttributes = attributes
    }

    // MARK: - Private Text/Document Loaders

    private static func loadRichDocument(at url: URL) throws -> NSAttributedString {
        let ext = url.pathExtension.lowercased()
        var options: [NSAttributedString.DocumentReadingOptionKey: Any] = [:]
        switch ext {
        case "docx": options[.documentType] = NSAttributedString.DocumentType.officeOpenXML
        case "doc": options[.documentType] = NSAttributedString.DocumentType.docFormat
        case "rtf": options[.documentType] = NSAttributedString.DocumentType.rtf
        case "rtfd": options[.documentType] = NSAttributedString.DocumentType.rtfd
        case "html", "htm": options[.documentType] = NSAttributedString.DocumentType.html
        case "webarchive": options[.documentType] = NSAttributedString.DocumentType.webArchive
        case "odt": options[.documentType] = NSAttributedString.DocumentType.openDocument
        default: break
        }
        if let loaded = try? NSAttributedString(url: url, options: options, documentAttributes: nil) {
            return loaded
        }
        if let fallback = try? NSAttributedString(url: url, options: [:], documentAttributes: nil) {
            return fallback
        }
        throw PDFToolboxError.unreadableFile(url.lastPathComponent)
    }

    private static func readTextFile(at url: URL) -> String? {
        if let utf8 = try? String(contentsOf: url, encoding: .utf8) { return utf8 }
        var detected: String.Encoding = .utf8
        return try? String(contentsOf: url, usedEncoding: &detected)
    }

    private static func attributedStringFromPlainText(_ text: String, monospaced: Bool) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let font: NSFont = monospaced
            ? NSFont.monospacedSystemFont(ofSize: 10.5, weight: .regular)
            : NSFont.systemFont(ofSize: 11.5, weight: .regular)
        return NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: NSColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 1),
            .paragraphStyle: paragraph
        ])
    }

    private static func attributedStringFromMarkdown(_ markdown: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let ink = NSColor(srgbRed: 0.10, green: 0.12, blue: 0.16, alpha: 1)
        let muted = NSColor(srgbRed: 0.35, green: 0.39, blue: 0.46, alpha: 1)
        let bodyParagraph = NSMutableParagraphStyle()
        bodyParagraph.lineSpacing = 4
        bodyParagraph.paragraphSpacing = 6

        let codeParagraph = NSMutableParagraphStyle()
        codeParagraph.lineSpacing = 3
        codeParagraph.firstLineHeadIndent = 12
        codeParagraph.headIndent = 12

        var inCodeFence = false
        for rawLine in markdown.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                continue
            }
            if inCodeFence {
                result.append(NSAttributedString(string: rawLine + "\n", attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 10, weight: .regular),
                    .foregroundColor: muted,
                    .paragraphStyle: codeParagraph
                ]))
                continue
            }
            if trimmed.hasPrefix("### ") {
                let heading = String(trimmed.dropFirst(4)) + "\n"
                let style = NSMutableParagraphStyle()
                style.paragraphSpacingBefore = 8
                style.paragraphSpacing = 4
                result.append(NSAttributedString(string: heading, attributes: [
                    .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
                    .foregroundColor: ink,
                    .paragraphStyle: style
                ]))
            } else if trimmed.hasPrefix("## ") {
                let heading = String(trimmed.dropFirst(3)) + "\n"
                let style = NSMutableParagraphStyle()
                style.paragraphSpacingBefore = 10
                style.paragraphSpacing = 5
                result.append(NSAttributedString(string: heading, attributes: [
                    .font: NSFont.systemFont(ofSize: 16.5, weight: .bold),
                    .foregroundColor: ink,
                    .paragraphStyle: style
                ]))
            } else if trimmed.hasPrefix("# ") {
                let heading = String(trimmed.dropFirst(2)) + "\n"
                let style = NSMutableParagraphStyle()
                style.paragraphSpacingBefore = 12
                style.paragraphSpacing = 6
                result.append(NSAttributedString(string: heading, attributes: [
                    .font: NSFont.systemFont(ofSize: 20, weight: .bold),
                    .foregroundColor: ink,
                    .paragraphStyle: style
                ]))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                let bullet = "• " + String(trimmed.dropFirst(2)) + "\n"
                result.append(NSAttributedString(string: bullet, attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: ink,
                    .paragraphStyle: bodyParagraph
                ]))
            } else {
                result.append(NSAttributedString(string: rawLine + "\n", attributes: [
                    .font: NSFont.systemFont(ofSize: 11.5, weight: .regular),
                    .foregroundColor: ink,
                    .paragraphStyle: bodyParagraph
                ]))
            }
        }
        return result
    }
}

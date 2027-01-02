import AppKit
import AVFoundation
import CoreText
import ImageIO
import PDFKit

private struct FeatureFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private final class MockAIURLProtocol: URLProtocol {
    static var handler: ((URLRequest) -> (Int, Data))?
    static var streamHandler: ((URLRequest) -> (Int, String, [Data]))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        if let streamHandler = Self.streamHandler, let url = request.url {
            let (status, contentType, chunks) = streamHandler(request)
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": contentType])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            for chunk in chunks {
                client?.urlProtocol(self, didLoad: chunk)
            }
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        guard let handler = Self.handler, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let (status, data) = handler(request)
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
    if !condition() { throw FeatureFailure(message: message) }
}

private func requireValue<T>(_ value: T?, _ message: String) throws -> T {
    guard let value else { throw FeatureFailure(message: message) }
    return value
}

private func requestBodyData(_ request: URLRequest) -> Data {
    if let body = request.httpBody { return body }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        guard count > 0 else { break }
        data.append(buffer, count: count)
    }
    return data
}

/// A mouse event at a point in a flipped view that is not in a window.
@MainActor
private func mouseEvent(_ type: NSEvent.EventType, at viewPoint: CGPoint, in view: NSView,
                        clickCount: Int = 1, modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
    NSEvent.mouseEvent(with: type,
                       location: CGPoint(x: viewPoint.x, y: view.bounds.height - viewPoint.y),
                       modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
                       windowNumber: 0, context: nil, eventNumber: 0,
                       clickCount: clickCount, pressure: 1)!
}

private func keyEvent(_ keyCode: UInt16, modifiers: NSEvent.ModifierFlags = [],
                      isRepeat: Bool = false) -> NSEvent {
    NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                     windowNumber: 0, context: nil, characters: "", charactersIgnoringModifiers: "",
                     isARepeat: isRepeat, keyCode: keyCode)!
}

/// Polls on the main actor, so the model's own tasks run in between.
@MainActor
private func waitUntil(_ message: String, timeout: Duration = .seconds(5),
                       _ condition: () -> Bool) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while !condition() {
        guard clock.now < deadline else { throw FeatureFailure(message: message) }
        try await Task.sleep(for: .milliseconds(5))
    }
}

/// 8-bit RGBA pixels, top row first.
private func rgbaBytes(_ image: CGImage) -> [UInt8] {
    let width = image.width, height = image.height
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    bytes.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    return bytes
}

/// An opaque 320×120 image with "Hello world" and a red square. Returns the
/// glyph bounds and the square in Core Graphics pixels (origin bottom left).
private func translationFixture(background: CGColor, ink: CGColor) -> (image: CGImage, text: CGRect, square: CGRect) {
    let context = CGContext(data: nil, width: 320, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(background)
    context.fill(CGRect(x: 0, y: 0, width: 320, height: 120))
    let square = CGRect(x: 250, y: 20, width: 40, height: 40)
    context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
    context.fill(square)
    let font = CTFontCreateWithName("Helvetica" as CFString, 22, nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: "Hello world", attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
    ]))
    let origin = CGPoint(x: 20, y: 70)
    context.textPosition = origin
    CTLineDraw(line, context)
    let glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds).offsetBy(dx: origin.x, dy: origin.y)
    return (context.makeImage()!, glyphs.integral, square)
}

/// What 原图翻译 asked the recognizer and Apple Translation for.
private final class ImageTranslationProbe: @unchecked Sendable {
    var blocks: [OCRTextBlock] = []
    var recognizedImages: [CGImage] = []
    var appleBatches: [ImageTranslationAppleBatch] = []
}

/// Glyph bounds of one line of text drawn at the origin.
private func glyphBounds(_ text: String, font: CTFont) -> CGRect {
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
        NSAttributedString.Key(kCTFontAttributeName as String): font
    ]))
    return CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
}

/// Dark lines of text on an off-white card, with optional 2 px strokes such as
/// a red frame or a button border. Returns the image and each line's glyph
/// bounds in Core Graphics pixels (origin bottom left).
private func inkFixture(width: Int, height: Int, lines: [(text: String, font: CTFont, origin: CGPoint)],
                        strokes: [(rect: CGRect, color: CGColor)] = []) -> (image: CGImage, glyphs: [CGRect]) {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(red: 0.98, green: 0.97, blue: 0.95, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    context.setLineWidth(2)
    for stroke in strokes {
        context.setStrokeColor(stroke.color)
        context.stroke(stroke.rect)
    }
    let ink = CGColor(red: 0.1, green: 0.16, blue: 0.2, alpha: 1)
    var glyphs: [CGRect] = []
    for line in lines {
        let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: line.text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): line.font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
        ]))
        context.textPosition = line.origin
        CTLineDraw(ctLine, context)
        glyphs.append(CTLineGetBoundsWithOptions(ctLine, .useGlyphPathBounds)
            .offsetBy(dx: line.origin.x, dy: line.origin.y))
    }
    return (context.makeImage()!, glyphs)
}

/// Bounds of the clearly dark pixels inside a rect, in Core Graphics pixels.
private func darkBounds(_ image: CGImage, in rect: CGRect) -> CGRect? {
    let bytes = rgbaBytes(image)
    let width = image.width, height = image.height
    var bounds = CGRect.null
    for y in max(0, Int(rect.minY))..<min(height, Int(rect.maxY.rounded(.up))) {
        for x in max(0, Int(rect.minX))..<min(width, Int(rect.maxX.rounded(.up))) {
            let offset = ((height - 1 - y) * width + x) * 4
            if Int(bytes[offset]) + Int(bytes[offset + 1]) + Int(bytes[offset + 2]) < 360 {
                bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1))
            }
        }
    }
    return bounds.isNull ? nil : bounds
}

@main
@MainActor
struct EditorFeatureChecks {
    static func sample(pattern: Bool = false) -> NSImage {
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        if pattern {
            for x in 0..<200 {
                context.setFillColor(CGColor(gray: x % 2 == 0 ? 0 : 1, alpha: 1))
                context.fill(CGRect(x: x, y: 0, width: 1, height: 100))
            }
        }
        return NSImage(cgImage: context.makeImage()!, size: CGSize(width: 200, height: 100))
    }

    static func legacyMarks() async throws {
        let mark = Mark(tool: .rectangle, points: [UnitPoint(x: 0.1, y: 0.1), UnitPoint(x: 0.5, y: 0.5)], colorHex: "E45F3C")
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(mark)) as! [String: Any]
        old.removeValue(forKey: "text")
        old.removeValue(forKey: "fontSize")
        let decoded = try JSONDecoder().decode(Mark.self, from: JSONSerialization.data(withJSONObject: old))
        try require(decoded == mark, "Legacy mark history must remain readable")
        let text = Mark(tool: .text, points: [UnitPoint(x: 0.2, y: 0.3)], colorHex: "111111",
                        text: "中文 + Text", fontSize: 0.04, lineWidth: 0.008,
                        arrowDoubleHeaded: true, textPresentation: .highlighted,
                        maskStyle: .blur, maskStrength: .strong,
                        spotlightStrength: .deep)
        let roundTrip = try JSONDecoder().decode(Mark.self, from: JSONEncoder().encode(text))
        try require(roundTrip == text, "Advanced annotation styles must survive history round trips")
    }

    static func annotationPointSizes() async throws {
        let suite = "NookBox.AnnotationPointSizeChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(historyDirectory: folder, preferences: defaults)
        try require(model.markLineWidthPoints == AnnotationSizeMetrics.defaultLineWidthPoints &&
                    model.numberSizePoints == AnnotationSizeMetrics.defaultNumberSizePoints &&
                    model.textFontSize == 20 &&
                    model.maskSizePoints == AnnotationSizeMetrics.defaultMaskSizePoints,
                    "Annotation controls must start from explicit point sizes")

        try require(AnnotationSizeMetrics.clampedPoints(
            from: " 12 pt ", within: AnnotationSizeMetrics.lineWidthRange
        ) == 12, "Manual point-size input must accept an optional pt suffix")
        try require(AnnotationSizeMetrics.clampedPoints(
            from: "120", within: AnnotationSizeMetrics.lineWidthRange
        ) == AnnotationSizeMetrics.lineWidthRange.upperBound,
                    "Manual point-size input must clamp values above the range")
        try require(AnnotationSizeMetrics.clampedPoints(
            from: "0", within: AnnotationSizeMetrics.numberSizeRange
        ) == AnnotationSizeMetrics.numberSizeRange.lowerBound,
                    "Manual point-size input must clamp values below the range")
        try require(AnnotationSizeMetrics.clampedPoints(
            from: "not-a-size", within: AnnotationSizeMetrics.textSizeRange
        ) == nil, "Manual point-size input must reject non-numeric text")

        let sourceSize = CGSize(width: 400, height: 200)
        let lineFraction = AnnotationSizeMetrics.fraction(points: 4, imageSize: sourceSize)
        let maskFraction = AnnotationSizeMetrics.fraction(points: 24, imageSize: sourceSize)
        try require(abs(lineFraction * Double(sourceSize.height) - 4) < 0.0001 &&
                    abs(maskFraction * Double(sourceSize.height) - 24) < 0.0001,
                    "Point sizes must convert to image fractions without changing their value")

        let mosaic = Mark(tool: .mosaic,
                          points: [UnitPoint(x: 0.1, y: 0.1), UnitPoint(x: 0.5, y: 0.5)],
                          colorHex: "111111", maskStyle: .pixel,
                          maskStrength: .medium, maskSize: maskFraction)
        let roundTrip = try JSONDecoder().decode(Mark.self, from: JSONEncoder().encode(mosaic))
        try require(roundTrip == mosaic, "Point-based mosaic sizes must survive history round trips")

        let image = sample()
        func linePixels(points: Double) -> Int {
            let mark = Mark(tool: .line,
                            points: [UnitPoint(x: 0.2, y: 0.5), UnitPoint(x: 0.8, y: 0.5)],
                            colorHex: "E45F3C",
                            lineWidth: AnnotationSizeMetrics.fraction(points: points, imageSize: image.size))
            let bitmap = NSBitmapImageRep(data: ImageRenderer.render(image, marks: [mark]).pngData!)!
            var count = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.redComponent > 0.65 && color.greenComponent < 0.55 && color.blueComponent < 0.55 {
                        count += 1
                    }
                }
            }
            return count
        }
        let thin = linePixels(points: 2)
        let thick = linePixels(points: 8)
        try require(thin > 0 && thick > thin + 500,
                    "Changing line width in points must visibly change the rendered stroke")

        func numberPixels(points: Double) -> Int {
            let fraction = AnnotationSizeMetrics.fraction(points: points, imageSize: image.size)
            let mark = Mark(tool: .number, points: [UnitPoint(x: 0.5, y: 0.5)],
                            colorHex: "E45F3C", text: "1",
                            lineWidth: fraction, numberSize: fraction)
            let bitmap = NSBitmapImageRep(data: ImageRenderer.render(image, marks: [mark]).pngData!)!
            var count = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                    if color.redComponent > 0.65 && color.greenComponent < 0.55 && color.blueComponent < 0.55 {
                        count += 1
                    }
                }
            }
            return count
        }
        let smallNumber = numberPixels(points: 8)
        let largeNumber = numberPixels(points: 24)
        try require(smallNumber > 0 && largeNumber > smallNumber * 4,
                    "Number marker size must scale directly with its point value")
        let number = Mark(tool: .number, points: [UnitPoint(x: 0.5, y: 0.5)],
                          colorHex: "111111", text: "1", numberSize: 0.024)
        let decodedNumber = try JSONDecoder().decode(Mark.self, from: JSONEncoder().encode(number))
        try require(decodedNumber == number,
                    "Number marker point sizes must survive history round trips")
    }

    static func annotationMarksCanBeMoved() async throws {
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 320, height: 240))

        let original = Mark(
            tool: .arrow,
            points: [UnitPoint(x: 0.2, y: 0.2), UnitPoint(x: 0.7, y: 0.6)],
            colorHex: "E45F3C"
        )
        var moved: Mark?
        var beganEditing = false
        var finishedEditing = false
        canvas.onBeginMarkEdit = { id in beganEditing = id == original.id }
        canvas.onUpdateMark = { moved = $0 }
        canvas.onFinishMarkEdit = { finishedEditing = true }
        canvas.configure(
            image: sample(),
            marks: [original],
            tool: .arrow,
            color: "E45F3C",
            zoom: 1,
            resetID: UUID(),
            movesWindow: false,
            enabled: true
        )

        func event(_ type: NSEvent.EventType, viewPoint: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(
                with: type,
                location: CGPoint(x: viewPoint.x, y: canvas.bounds.height - viewPoint.y),
                modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: 0,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            )!
        }

        let midpoint = CGPoint(x: 145, y: 105)
        let destination = CGPoint(x: 185, y: 130)
        canvas.mouseDown(with: event(.leftMouseDown, viewPoint: midpoint))
        canvas.mouseDragged(with: event(.leftMouseDragged, viewPoint: destination))
        canvas.mouseUp(with: event(.leftMouseUp, viewPoint: destination))

        let updated = try requireValue(moved, "Dragging an existing arrow must update its position")
        try require(updated.id == original.id, "Moving an annotation must preserve its identity")
        try require(abs(updated.points[0].x - original.points[0].x) > 0.05 &&
                    abs(updated.points[0].y - original.points[0].y) > 0.05,
                    "Dragging an existing arrow must move both endpoints")
        try require(beganEditing && finishedEditing,
                    "Moving an annotation must register one undoable edit")

        let textMark = Mark(tool: .text, points: [UnitPoint(x: 0.2, y: 0.3)],
                            colorHex: "111111", text: "测试文字", fontSize: 0.2)
        moved = nil
        beganEditing = false
        finishedEditing = false
        canvas.onBeginMarkEdit = { id in beganEditing = id == textMark.id }
        canvas.onFinishMarkEdit = { finishedEditing = true }
        canvas.configure(
            image: sample(),
            marks: [textMark],
            tool: .text,
            color: "111111",
            zoom: 1,
            resetID: UUID(),
            movesWindow: false,
            enabled: true
        )
        canvas.mouseDown(with: event(.leftMouseDown, viewPoint: CGPoint(x: 105, y: 103)))
        canvas.mouseDragged(with: event(.leftMouseDragged, viewPoint: CGPoint(x: 145, y: 123)))
        canvas.mouseUp(with: event(.leftMouseUp, viewPoint: CGPoint(x: 145, y: 123)))
        let movedText = try requireValue(moved, "Dragging existing text must update its position")
        try require(movedText.id == textMark.id && movedText.text == textMark.text,
                    "Moving text must preserve its content")
        try require(beganEditing && finishedEditing,
                    "Moving text must register one undoable edit")
    }

    /// Selected marks can be deleted, nudged, restyled and re-edited, as in
    /// CleanShot X, Snipaste and PixPin. The canvas is the 320x240 fixture
    /// whose 200x100 image is drawn at (12, 46, 296, 148).
    static func selectedAnnotationEditing() async throws {
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        // Reuse one image: a new image counts as a new capture and clears the selection.
        let image = sample()
        let resetID = UUID()
        let rectangle = Mark(tool: .rectangle,
                             points: [UnitPoint(x: 0.2, y: 0.2), UnitPoint(x: 0.5, y: 0.6)],
                             colorHex: "E45F3C",
                             lineWidth: AnnotationSizeMetrics.fraction(points: 4, imageSize: image.size))
        var marks = [rectangle]
        var began: [UUID] = []
        var finished = 0
        var updates: [Mark] = []
        var deleted: [UUID] = []
        var created: [Mark] = []
        var selected: [(Mark, CGSize)] = []
        canvas.onBeginMarkEdit = { began.append($0) }
        canvas.onUpdateMark = { mark in
            updates.append(mark)
            if let index = marks.firstIndex(where: { $0.id == mark.id }) { marks[index] = mark }
        }
        canvas.onFinishMarkEdit = { finished += 1 }
        canvas.onDeleteMark = { id in deleted.append(id); marks.removeAll { $0.id == id } }
        canvas.onMark = { created.append($0); marks.append($0) }
        canvas.onSelectMark = { selected.append(($0, $1)) }
        func configure(tool: MarkTool = .pointer, color: String = "E45F3C", lineWidth: Double = 4,
                       numberSize: Double = AnnotationSizeMetrics.defaultNumberSizePoints) {
            canvas.configure(image: image, marks: marks, tool: tool, color: color, zoom: 1,
                             resetID: resetID, movesWindow: false, enabled: true,
                             lineWidthPoints: lineWidth, numberSizePoints: numberSize)
        }
        func click(_ point: CGPoint, count: Int = 1) {
            canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: canvas, clickCount: count))
            canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: canvas, clickCount: count))
        }

        configure()
        click(CGPoint(x: 115, y: 105))
        try require(selected.count == 1 && selected[0].0.id == rectangle.id &&
                    selected[0].1 == image.size && updates.isEmpty,
                    "Clicking a mark must select it and report its image size without editing it")

        canvas.keyDown(with: keyEvent(124))
        canvas.keyDown(with: keyEvent(124, isRepeat: true))
        var moved = try requireValue(updates.last, "The arrow keys must move the selected mark")
        try require(abs(moved.points[0].x - 0.21) < 0.0001 && abs(moved.points[1].x - 0.51) < 0.0001 &&
                    moved.points[0].y == 0.2 && moved.id == rectangle.id,
                    "Each arrow press must move the selected mark by one image point")
        try require(began == [rectangle.id] && finished == 2,
                    "Holding an arrow key must register a single undo step")
        canvas.keyDown(with: keyEvent(125, modifiers: .shift))
        moved = try requireValue(updates.last, "Shift-arrow must move the selected mark")
        try require(abs(moved.points[0].y - 0.3) < 0.0001 && abs(moved.points[0].x - 0.21) < 0.0001,
                    "Shift-arrow must move the selected mark by ten image points, and down must move down")
        try require(began.count == 2, "A new arrow press must register another undo step")

        configure(color: "3F7EE0")
        try await Task.sleep(for: .milliseconds(50))
        let recolored = try requireValue(updates.last, "Changing the color must restyle the selected mark")
        try require(recolored.colorHex == "3F7EE0" && recolored.lineWidth == rectangle.lineWidth &&
                    recolored.points == moved.points,
                    "Changing the color must restyle only the color of the selected mark")
        configure(color: "3F7EE0", lineWidth: 10)
        try await Task.sleep(for: .milliseconds(50))
        let thicker = try requireValue(updates.last, "Changing the line width must restyle the selected mark")
        try require(thicker.colorHex == "3F7EE0" &&
                    thicker.lineWidth == AnnotationSizeMetrics.fraction(points: 10, imageSize: image.size),
                    "Changing the line width must keep the newly chosen color")
        let restyleCount = updates.count
        configure(color: "3F7EE0", lineWidth: 10)
        try await Task.sleep(for: .milliseconds(50))
        try require(updates.count == restyleCount, "Reconfiguring with the same style must not rewrite the mark")

        canvas.keyDown(with: keyEvent(51))
        try require(deleted == [rectangle.id] && marks.isEmpty,
                    "Delete must remove the selected mark")
        let afterDelete = updates.count
        canvas.keyDown(with: keyEvent(124))
        try require(updates.count == afterDelete, "The arrow keys must not move a deleted mark")

        let text = Mark(tool: .text, points: [UnitPoint(x: 0.2, y: 0.3)], colorHex: "111111",
                        text: "Before", fontSize: 0.2)
        marks = [text]
        configure()
        click(CGPoint(x: 105, y: 103))
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: CGPoint(x: 105, y: 103), in: canvas, clickCount: 2))
        let field = try requireValue(canvas.subviews.compactMap { $0 as? NSTextView }.first,
                                     "Double-clicking text must reopen it for editing")
        try require(field.string == "Before", "The edit field must start with the current text")
        field.string = "After"
        canvas.commitPendingText()
        let edited = try requireValue(updates.last, "Committing edited text must update the mark")
        try require(edited.id == text.id && edited.text == "After" && edited.fontSize == text.fontSize &&
                    marks.count == 1 && created.isEmpty,
                    "Editing text must keep the same mark instead of adding another one")

        let one = Mark(tool: .number, points: [UnitPoint(x: 0.1, y: 0.5)], colorHex: "E45F3C", text: "1")
        let three = Mark(tool: .number, points: [UnitPoint(x: 0.3, y: 0.5)], colorHex: "E45F3C", text: "3")
        marks = [one, three]
        configure(tool: .number)
        click(CGPoint(x: 249, y: 164))
        try require(created.last?.text == "4",
                    "A new number must follow the highest number, so a deletion never causes duplicates")
    }

    /// Selecting a mark copies its style into the toolbar so its controls
    /// show, and then change, that mark.
    static func selectingMarkAdoptsItsStyle() async throws {
        let suite = "NookBox.AdoptStyleChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        let model = AppModel(historyDirectory: folder, preferences: defaults)
        let image = sample()
        model.acceptImage(image, title: "Adopt", inlineRect: CGRect(x: 0, y: 0, width: 200, height: 100))
        let arrow = Mark(tool: .arrow, points: [UnitPoint(x: 0.2, y: 0.2), UnitPoint(x: 0.7, y: 0.6)],
                         colorHex: "3F7EE0",
                         lineWidth: AnnotationSizeMetrics.fraction(points: 9, imageSize: image.size),
                         arrowDoubleHeaded: true)
        model.addMark(arrow)
        model.tool = .rectangle
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        canvas.bindAnnotationEditing(to: model)
        let resetID = UUID()
        func configure() {
            canvas.configure(image: image, marks: model.marks, tool: model.tool, color: model.markColor,
                             zoom: 1, resetID: resetID, movesWindow: false, enabled: true,
                             filledShapes: model.fillShapes, lineWidthPoints: model.markLineWidthPoints,
                             numberSizePoints: model.numberSizePoints,
                             arrowDoubleHeaded: model.arrowDoubleHeaded)
        }
        configure()
        let point = CGPoint(x: 145, y: 105)
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: canvas))
        try require(model.markColor == "3F7EE0" && model.markLineWidthPoints == 9 &&
                    model.arrowDoubleHeaded && model.tool == .arrow,
                    "Selecting a mark must show its color, size and tool in the toolbar")
        configure()
        try await Task.sleep(for: .milliseconds(50))
        try require(model.marks == [arrow],
                    "Showing a selected mark's style must not rewrite the mark")
        model.markColor = "58B75B"
        configure()
        try await Task.sleep(for: .milliseconds(50))
        try require(model.marks.first?.colorHex == "58B75B" && model.marks.first?.lineWidth == arrow.lineWidth,
                    "Choosing a color while a mark is selected must recolor it")
        model.undo()
        try require(model.marks == [arrow], "Restyling a selected mark must be undoable")

        model.tool = .picker
        model.applyPickedColor("111111")
        try require(model.markColor == "111111" && model.tool == .arrow,
                    "The eyedropper must return to the tool it was opened from")
    }

    /// A size typed into the toolbar reaches the mark it was typed for. The
    /// click that ends the typing used to deselect that mark, or select
    /// another, before SwiftUI committed the value. The canvas is the 320x240
    /// fixture whose 200x100 image is drawn at (12, 46, 296, 148).
    static func typedSizeAppliesBeforeCanvasClick() async throws {
        let suite = "NookBox.TypedSizeChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        let model = AppModel(historyDirectory: folder, preferences: defaults)
        let image = sample()
        model.acceptImage(image, title: "Typed size", inlineRect: CGRect(x: 0, y: 0, width: 200, height: 100))
        func width(_ points: Double) -> Double {
            AnnotationSizeMetrics.fraction(points: points, imageSize: image.size)
        }
        let ellipse = Mark(tool: .ellipse, points: [UnitPoint(x: 0.05, y: 0.2), UnitPoint(x: 0.3, y: 0.7)],
                           colorHex: "E45F3C", lineWidth: width(3))
        let box = Mark(tool: .rectangle, points: [UnitPoint(x: 0.6, y: 0.2), UnitPoint(x: 0.9, y: 0.7)],
                       colorHex: "E45F3C", lineWidth: width(5))
        model.addMark(ellipse)
        model.addMark(box)
        model.tool = .ellipse
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        canvas.bindAnnotationEditing(to: model)
        let resetID = UUID()
        // Configures from the model, as both editor hosts do.
        func configure() {
            canvas.configure(image: image, marks: model.marks, tool: model.tool, color: model.markColor,
                             zoom: 1, resetID: resetID, movesWindow: false, enabled: true,
                             filledShapes: model.fillShapes, lineWidthPoints: model.markLineWidthPoints,
                             numberSizePoints: model.numberSizePoints,
                             arrowDoubleHeaded: model.arrowDoubleHeaded, textFontSize: model.textFontSize,
                             textPresentation: model.textPresentation, maskStyle: model.maskStyle,
                             maskSizePoints: model.maskSizePoints)
        }
        func click(_ point: CGPoint) {
            canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: canvas))
            canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: canvas))
        }
        func mark(_ id: UUID) -> Mark? { model.marks.first { $0.id == id } }
        let onEllipse = CGPoint(x: 64, y: 113), onBox = CGPoint(x: 234, y: 113)
        let emptySpot = CGPoint(x: 145, y: 180)
        let field = UUID()
        var commits = 0

        configure()
        click(onEllipse)
        configure()
        try require(model.markLineWidthPoints == 3, "Selecting the ellipse must show its size")
        // 12 is typed; SwiftUI would commit it only after the click is handled.
        model.setPendingToolbarEdit({ commits += 1; model.markLineWidthPoints = 12 }, for: field)
        click(emptySpot)
        try require(commits == 1 && mark(ellipse.id)?.lineWidth == width(12),
                    "A size typed for the selected mark must apply when a click on the canvas ends the typing")
        model.finishPendingToolbarEdits()
        try require(commits == 1, "A typed size must be committed only once")
        configure()
        try await Task.sleep(for: .milliseconds(50))
        try require(mark(ellipse.id)?.lineWidth == width(12) && mark(box.id) == box && model.marks.count == 2,
                    "The configure pass after the click must not restyle again, or restyle other marks")
        model.undo()
        try require(mark(ellipse.id)?.lineWidth == width(3), "Applying a typed size must be one undoable step")
        configure()

        click(onEllipse)
        configure()
        model.setPendingToolbarEdit({ model.markLineWidthPoints = 9 }, for: field)
        click(onBox)
        try require(mark(ellipse.id)?.lineWidth == width(9) && mark(box.id) == box,
                    "A size typed for one mark must not move to the mark clicked next")
        try require(model.markLineWidthPoints == 5 && model.tool == .rectangle,
                    "The toolbar must then show the newly selected mark")
        configure()
        try await Task.sleep(for: .milliseconds(50))
        try require(mark(ellipse.id)?.lineWidth == width(9) && mark(box.id) == box,
                    "Showing the next mark's style must not rewrite either mark")

        // A value committed just before the click, whose configure pass has
        // not run yet, also stays with the mark it was meant for.
        click(onEllipse)
        configure()
        model.markLineWidthPoints = 7
        click(emptySpot)
        try require(mark(ellipse.id)?.lineWidth == width(7) && mark(box.id) == box,
                    "A committed size must reach the selected mark before a click deselects it")
    }

    /// Hovering a mark that a click would pick up shows an edit pointer, so
    /// it is clear the mark can be edited. The canvas is the 320x240 fixture
    /// whose 200x100 image is drawn at (12, 46, 296, 148).
    static func hoveringMarksShowsEditPointer() async throws {
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        let image = sample()
        let resetID = UUID()
        let arrow = Mark(tool: .arrow, points: [UnitPoint(x: 0.2, y: 0.2), UnitPoint(x: 0.7, y: 0.6)],
                         colorHex: "E45F3C")
        let box = Mark(tool: .rectangle, points: [UnitPoint(x: 0.8, y: 0.7), UnitPoint(x: 0.95, y: 0.9)],
                       colorHex: "E45F3C")
        let label = Mark(tool: .text, points: [UnitPoint(x: 0.05, y: 0.75)], colorHex: "111111",
                         text: "Hi", fontSize: 0.2)
        var selections = 0
        var updates: [Mark] = []
        canvas.onSelectMark = { _, _ in selections += 1 }
        canvas.onUpdateMark = { updates.append($0) }
        func configure(_ tool: MarkTool, enabled: Bool = true) {
            canvas.configure(image: image, marks: [arrow, box, label], tool: tool, color: "E45F3C",
                             zoom: 1, resetID: resetID, movesWindow: false, enabled: enabled)
        }

        configure(.pointer)
        try require(canvas.cursor(for: .tool) == NSCursor.openHand,
                    "The pointer tool must also show the open hand")
        let expected: [(CGPoint, NativeImageCanvas.PointerTarget, String)] = [
            (CGPoint(x: 290, y: 60), .tool, "empty canvas"),
            (CGPoint(x: 145, y: 105), .mark, "the middle of an arrow"),
            (CGPoint(x: 219, y: 135), .handle(.right), "an arrow's tip"),
            (CGPoint(x: 71, y: 76), .handle(.left), "an arrow's tail"),
            (CGPoint(x: 249, y: 150), .handle(.topLeft), "a rectangle's top-left corner"),
            (CGPoint(x: 293, y: 179), .handle(.bottomRight), "a rectangle's bottom-right corner"),
            (CGPoint(x: 271, y: 164), .mark, "inside a rectangle"),
            (CGPoint(x: 40, y: 170), .mark, "text")
        ]
        for (point, target, place) in expected {
            let shown = canvas.pointerTarget(at: point)
            try require(shown == target, "Hovering \(place) must show \(target), not \(shown)")
        }
        try require(canvas.cursor(for: .mark) == NSCursor.openHand,
                    "Editable marks must show the open-hand pointer")

        // Lines follow their angle in 45° steps; view coordinates are flipped.
        let compass: [(CGPoint, NSCursor.FrameResizePosition)] = [
            (CGPoint(x: 10, y: 0), .right), (CGPoint(x: 10, y: -10), .topRight),
            (CGPoint(x: 0, y: -10), .top), (CGPoint(x: -10, y: -10), .topLeft),
            (CGPoint(x: -10, y: 0), .left), (CGPoint(x: -10, y: 10), .bottomLeft),
            (CGPoint(x: 0, y: 10), .bottom), (CGPoint(x: 10, y: 10), .bottomRight)
        ]
        for (end, position) in compass {
            let shown = NativeImageCanvas.resizePosition(from: .zero, to: end, corner: false)
            try require(shown == position, "A line end toward \(end) must show \(position), not \(shown)")
        }

        // The pointer must tell the truth: it changes exactly where a click
        // picks up a mark instead of starting a new one.
        configure(.arrow)
        for x in stride(from: 4.0, through: 316.0, by: 6.0) {
            for y in stride(from: 4.0, through: 236.0, by: 6.0) {
                let point = CGPoint(x: x, y: y)
                let target = canvas.pointerTarget(at: point)
                let before = selections
                canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: canvas))
                canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: canvas))
                try require((target != .tool) == (selections > before),
                            "The pointer at \(point) shows \(target), but a click there does otherwise")
            }
        }
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: CGPoint(x: 219, y: 135), in: canvas))
        canvas.mouseDragged(with: mouseEvent(.leftMouseDragged, at: CGPoint(x: 239, y: 175), in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: CGPoint(x: 239, y: 175), in: canvas))
        let reshaped = try requireValue(updates.last, "Dragging an arrow's tip must reshape it")
        try require(reshaped.points.first == arrow.points.first && reshaped.points.last != arrow.points.last,
                    "Where the resize pointer shows, dragging must move only that end")

        configure(.picker)
        try require(canvas.pointerTarget(at: CGPoint(x: 145, y: 105)) == .tool,
                    "The eyedropper samples colors, so marks must keep its pointer")
        configure(.arrow, enabled: false)
        try require(canvas.pointerTarget(at: CGPoint(x: 145, y: 105)) == .tool,
                    "A busy canvas must not offer to edit marks")

    }

    /// The pen and the highlighter draw through what is already there.
    /// Pausing between strokes used to turn the next press into a drag of
    /// the stroke just drawn, so the pen could only move marks; holding ⌘
    /// picks an existing mark up instead.
    static func freehandToolsDrawOverExistingMarks() async throws {
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        let image = sample()
        let resetID = UUID()
        let stroke = Mark(tool: .pen,
                          points: [UnitPoint(x: 0.2, y: 0.2), UnitPoint(x: 0.5, y: 0.5)],
                          colorHex: "E45F3C")
        var created: [Mark] = []
        var moved: [Mark] = []
        canvas.onMark = { created.append($0) }
        canvas.onUpdateMark = { moved.append($0) }
        func configure(_ tool: MarkTool) {
            canvas.configure(image: image, marks: [stroke], tool: tool, color: "E45F3C", zoom: 1,
                             resetID: resetID, movesWindow: false, enabled: true)
        }
        // The middle of the existing stroke, in view points.
        let onStroke = CGPoint(x: 12 + 0.35 * 296, y: 46 + 0.35 * 148)
        let away = CGPoint(x: onStroke.x + 40, y: onStroke.y + 30)

        for tool in [MarkTool.pen, .highlighter] {
            created = []
            moved = []
            configure(tool)
            try require(canvas.pointerTarget(at: onStroke) == .tool,
                        "\(tool) must show the drawing pointer over an existing stroke")
            // A stroke starting on top of the old one, then paused, then
            // starting again from the same place: both must draw.
            canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: onStroke, in: canvas))
            canvas.mouseDragged(with: mouseEvent(.leftMouseDragged, at: away, in: canvas))
            canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: away, in: canvas))
            canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: onStroke, in: canvas))
            canvas.mouseDragged(with: mouseEvent(.leftMouseDragged, at: away, in: canvas))
            canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: away, in: canvas))
            try require(created.count == 2 && created.allSatisfy { $0.tool == tool },
                        "\(tool) must draw a new stroke over an existing one (got \(created.count))")
            try require(moved.isEmpty,
                        "\(tool) must not drag the stroke it starts on (moved \(moved.count) times)")
        }

        // ⌘ still picks the stroke up, for moving it.
        created = []
        moved = []
        configure(.pen)
        try require(canvas.pointerTarget(at: onStroke, modifiers: .command) == .mark,
                    "⌘ over a stroke must offer to move it")
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: onStroke, in: canvas, modifiers: .command))
        canvas.mouseDragged(with: mouseEvent(.leftMouseDragged, at: away, in: canvas, modifiers: .command))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: away, in: canvas, modifiers: .command))
        try require(created.isEmpty && moved.count == 1 && moved[0].id == stroke.id,
                    "⌘-dragging a stroke must move it without drawing a new one")

        // Shape tools keep grabbing marks, so a drawn box can be adjusted
        // right away.
        created = []
        moved = []
        configure(.arrow)
        try require(canvas.pointerTarget(at: onStroke) == .mark,
                    "Shape tools must still pick existing marks up")
    }

    /// The eyedropper must sample the pixel under the pointer.
    static func eyedropperSamplesClickedPixel() async throws {
        let context = CGContext(data: nil, width: 200, height: 100, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Core Graphics puts y = 0 at the bottom: red fills the top half.
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 50, width: 200, height: 50))
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 50))
        let image = NSImage(cgImage: context.makeImage()!, size: CGSize(width: 200, height: 100))
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 320, height: 240))
        var picked: [String] = []
        canvas.onColorPick = { picked.append($0) }
        canvas.configure(image: image, marks: [], tool: .picker, color: "E45F3C", zoom: 1,
                         resetID: UUID(), movesWindow: false, enabled: true)
        for point in [CGPoint(x: 160, y: 60), CGPoint(x: 160, y: 180)] {
            canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: canvas))
            canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: canvas))
        }
        func channels(_ hex: String) -> (red: Int, blue: Int) {
            (Int(hex.prefix(2), radix: 16) ?? -1, Int(hex.suffix(2), radix: 16) ?? -1)
        }
        try require(picked.count == 2, "Each eyedropper click must report a color")
        let top = channels(picked[0]), bottom = channels(picked[1])
        try require(top.red > 200 && top.blue < 60 && bottom.blue > 200 && bottom.red < 60,
                    "The eyedropper must sample the pixel under the pointer, not its mirror image (got \(picked))")
    }

    /// Text size is stored against the image height, which is what the
    /// renderer uses; portrait captures used to draw text twice too large.
    static func textSizeMatchesPointsInPortraitImages() async throws {
        let context = CGContext(data: nil, width: 100, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 200))
        let portrait = NSImage(cgImage: context.makeImage()!, size: CGSize(width: 100, height: 200))
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 240, height: 320))
        var created: Mark?
        canvas.onMark = { created = $0 }
        canvas.configure(image: portrait, marks: [], tool: .text, color: "111111", zoom: 1,
                         resetID: UUID(), movesWindow: false, enabled: true, textFontSize: 20)
        let point = CGPoint(x: 100, y: 120)
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: canvas))
        let field = try requireValue(canvas.subviews.compactMap { $0 as? NSTextView }.first,
                                     "The text tool must open a text editor")
        field.string = "Size"
        canvas.commitPendingText()
        let mark = try requireValue(created, "Committing text must add a text mark")
        let fraction = try requireValue(mark.fontSize, "Text marks must store their size")
        try require(abs(fraction * 200 - 20) < 0.0001,
                    "20 pt text in a portrait image must render 20 pt tall, not scale with the width")
        try require(AnnotationSizeMetrics.points(fromFraction: fraction, base: 200,
                                                 within: AnnotationSizeMetrics.textSizeRange) == 20,
                    "A stored text size must convert back to the same toolbar value")
    }

    /// Status-menu items show the registered global shortcuts natively.
    static func menuKeyEquivalents() async throws {
        func equivalent(_ key: String) -> String { HotkeySettings(key: key).menuKeyEquivalent }
        func scalar(_ value: Int) -> String { String(Character(UnicodeScalar(UInt32(value))!)) }
        try require(equivalent("S") == "s" && equivalent("1") == "1" && equivalent("/") == "/",
                    "Character keys must use their lowercase character")
        try require(equivalent("Space") == " " && equivalent("↩") == "\r" && equivalent("Esc") == "\u{1b}",
                    "Named keys must use the characters NSMenuItem expects")
        try require(equivalent("F5") == scalar(NSF5FunctionKey) && equivalent("F19") == scalar(NSF19FunctionKey) &&
                    equivalent("←") == scalar(NSLeftArrowFunctionKey) &&
                    equivalent("⌦") == scalar(NSDeleteFunctionKey),
                    "Function and arrow keys must use their function-key code points")
    }

    /// Toolbar style popovers become the key window as soon as they open.
    /// Editing keys must still reach the canvas, and letters typed while a
    /// text mark is open must never trigger the tool shortcuts.
    static func toolbarPopoverKeysReachCanvas() async throws {
        func route(_ key: UInt16, _ flags: NSEvent.ModifierFlags = [], field: Bool = false,
                   text: Bool = false) -> NativeImageCanvas.PopoverKeyRoute {
            NativeImageCanvas.popoverKeyRoute(keyCode: key, modifiers: flags,
                                              popoverIsEditingText: field, canvasIsEditingText: text)
        }
        // Delete, Forward Delete, arrows, Return, Enter, "1" and "o".
        for key: UInt16 in [51, 117, 123, 124, 125, 126, 36, 76, 18, 31] {
            try require(route(key) == .canvas, "Key \(key) in a style popover must reach the canvas")
        }
        try require(route(124, .shift) == .canvas, "Shift-arrow must still nudge the selected mark")
        try require(route(53) == .popover && route(48) == .popover && route(49) == .popover,
                    "Esc must close the popover; Tab and Space keep keyboard navigation")
        try require(route(51, .command) == .popover && route(18, .option) == .popover &&
                    route(18, .control) == .popover,
                    "Modified keys are not canvas editing keys")
        try require(route(51, field: true) == .popover && route(123, field: true) == .popover &&
                    route(36, field: true) == .popover,
                    "Typing a pt value must keep every key in the popover")
        try require(route(17, text: true) == .openText && route(49, text: true) == .openText &&
                    route(51, text: true) == .openText && route(19, .option, text: true) == .openText,
                    "Typing must continue in an open text mark, never trigger tool shortcuts")
        try require(route(9, .command, text: true) == .popover && route(53, text: true) == .popover,
                    "Command shortcuts and Esc are not typed into the text mark")
    }

    /// Number keys follow the toolbar, so the n-th button is key n.
    static func toolShortcutsFollowToolbarOrder() async throws {
        let picked = (1...MarkTool.toolbarOrder.count).map { MarkTool.forShortcut(String($0)) }
        try require(picked == MarkTool.toolbarOrder.map { Optional($0) },
                    "Keys 1–\(MarkTool.toolbarOrder.count) must pick the toolbar tools in order (got \(picked))")
        try require(!MarkTool.toolbarOrder.contains(.picker),
                    "Eyedropper (.picker) must not appear in the screen selection toolbar")
        try require(MarkTool.forShortcut("0") == nil &&
                    MarkTool.forShortcut("9") == nil &&
                    MarkTool.forShortcut("10") == nil &&
                    MarkTool.forShortcut("a") == nil,
                    "Other keys must not pick a tool")
        try require(!picked.contains(.highlighter),
                    "No number key may select a tool that is not shown in the toolbar")
    }

    /// The text editor starts at its placeholder's width, grows while
    /// typing, and (as in Kitty Tools) is WYSIWYG, moved by ⌘-drag from
    /// anywhere inside it and committed by a click outside.
    static func textFieldGrowsWithContent() async throws {
        // A 224 x 124 canvas shows the 200 x 100 sample at 1:1 (12 pt inset).
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 224, height: 124))
        var created: [Mark] = []
        var edits: [Mark] = []
        var marks: [Mark] = []
        canvas.onMark = { created.append($0); marks.append($0) }
        canvas.onUpdateMark = { update in
            edits.append(update)
            marks = marks.map { $0.id == update.id ? update : $0 }
        }
        let resetID = UUID()
        canvas.configure(image: sample(), marks: [], tool: .text, color: "111111", zoom: 1,
                         resetID: resetID, movesWindow: false, enabled: true)
        let point = CGPoint(x: 20, y: 20)
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: canvas))
        let field = try requireValue(canvas.subviews.compactMap { $0 as? NSTextView }.first,
                                     "Clicking with the text tool must open a text editor")
        // The editor only reports typing, caret moves and Esc/Return when it
        // has a delegate: without it the box never grows in the real app.
        try require(field.delegate === canvas,
                    "The open text editor must report back to the canvas (delegate not set)")
        let empty = field.frame.width
        let available = canvas.bounds.maxX - field.frame.minX
        try require(empty > 40 && empty < available - 40,
                    "An empty text box must fit its placeholder, not fill the canvas (\(empty) of \(available))")
        try require(field.font == AnnotationTextStyle.font(size: field.font?.pointSize ?? 20),
                    "The text being typed must use the same rounded font as the committed mark")
        try require(field.isAutomaticQuoteSubstitutionEnabled == false &&
                    field.isAutomaticTextReplacementEnabled == false,
                    "The annotation editor must not rewrite what the user types")

        field.string = String(repeating: "Wide label ", count: 4)
        canvas.textDidChange(Notification(name: NSText.didChangeNotification, object: field))
        try require(field.frame.width > empty && field.frame.width <= available + 0.01,
                    "The text box must grow with its text up to the canvas edge")

        field.string = "第一行"
        canvas.textDidChange(Notification(name: NSText.didChangeNotification, object: field))
        let singleLineHeight = field.frame.height
        field.string = "第一行\n第二行"
        canvas.textDidChange(Notification(name: NSText.didChangeNotification, object: field))
        let multilineHeight = field.frame.height
        try require(multilineHeight > singleLineHeight,
                    "A second line must grow the text box vertically (one: \(singleLineHeight), two: \(multilineHeight))")

        // ⌘-drag from inside the text moves the whole note; no border to
        // aim at. The text view is the subview under the pointer, so it gets
        // the mouse the way AppKit delivers it (the canvas is not in a
        // window here, so hit testing is done by hand).
        let beforeCommandDrag = field.frame
        let inside = CGPoint(x: beforeCommandDrag.midX, y: beforeCommandDrag.midY)
        func dragEvent(_ type: NSEvent.EventType, _ point: CGPoint) -> NSEvent {
            mouseEvent(type, at: point, in: canvas, modifiers: .command)
        }
        field.mouseDown(with: dragEvent(.leftMouseDown, inside))
        field.mouseDragged(with: dragEvent(.leftMouseDragged, CGPoint(x: inside.x + 25, y: inside.y + 10)))
        field.mouseUp(with: dragEvent(.leftMouseUp, CGPoint(x: inside.x + 25, y: inside.y + 10)))
        try require(canvas.subviews.contains(field) && field.string == "第一行\n第二行",
                    "Command-dragging inside the text box must keep it open with its text")
        let moved = field.frame
        try require(abs(moved.minX - beforeCommandDrag.minX - 25) < 0.01 &&
                    abs(moved.minY - beforeCommandDrag.minY - 10) < 0.01,
                    "Command-dragging inside the box must move the whole note")

        // A click outside commits what was typed.
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: CGPoint(x: 180, y: 110), in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: CGPoint(x: 180, y: 110), in: canvas))
        try require(!canvas.subviews.contains(field) && created.count == 1,
                    "Clicking outside the text must commit it")
        // ...and that same click must not start another note: with the text
        // tool still selected the next box would pop up right under the
        // pointer the moment the first one lost focus.
        try require(canvas.subviews.compactMap { $0 as? NSTextView }.isEmpty,
                    "The click that commits text must not open a new text box")
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: CGPoint(x: 180, y: 110), in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: CGPoint(x: 180, y: 110), in: canvas))
        try require(canvas.subviews.compactMap { $0 as? NSTextView }.count == 1,
                    "A later click with the text tool must still open a text box")
        canvas.commitPendingText()
        let mark = try requireValue(created.last, "Committing dragged multiline text must create a mark")
        let inset = AnnotationTextStyle.editingInset(for: .plain)
        let expected = UnitPoint(x: (moved.minX + inset.width - 12) / 200,
                                 y: (moved.minY + inset.height - 12) / 100)
        try require(mark.text == "第一行\n第二行" && mark.points.first == expected,
                    "The committed text must retain both lines and its dragged position")

        // Double-clicking the committed text reopens it in place, keeping its
        // id. The model hands the new mark back through configure, as the
        // SwiftUI/AppKit hosts do.
        canvas.configure(image: sample(), marks: marks, tool: .pointer, color: "111111", zoom: 1,
                         resetID: resetID, movesWindow: false, enabled: true)
        let origin = imagePointInView(mark.points[0], canvas: canvas, imageSize: CGSize(width: 200, height: 100))
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: origin, in: canvas, clickCount: 2))
        let reopened = try requireValue(canvas.subviews.compactMap { $0 as? NSTextView }.first,
                                        "Double-clicking a text mark must reopen it for editing")
        try require(reopened.string == "第一行\n第二行",
                    "Reopened text must show the committed content, got \(reopened.string.debugDescription) at \(origin) in \(mark.points[0])")

        // Esc commits (instead of discarding) the text being edited.
        let editor = reopened
        editor.string = "改过的文字"
        canvas.textDidChange(Notification(name: NSText.didChangeNotification, object: editor))
        _ = canvas.textView(editor, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
        try require(!canvas.subviews.contains(editor) && edits.last?.text == "改过的文字" &&
                    edits.last?.id == mark.id,
                    "Esc must commit the edited text to the same mark")

        let rendered = try requireValue(
            NSBitmapImageRep(data: ImageRenderer.render(sample(), marks: [edits.last!]).pngData!),
            "A bitmap for the edited annotation")
        let textOrigin = CGPoint(x: 12 + edits.last!.points[0].x * 200, y: 12 + edits.last!.points[0].y * 100)
        var ink = 0
        for x in max(0, Int(textOrigin.x) - 2)..<min(200, Int(textOrigin.x) + 90) {
            for y in max(0, Int(textOrigin.y))..<min(100, Int(textOrigin.y) + 28) {
                let color = rendered.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                if color.redComponent < 0.5 { ink += 1 }
            }
        }
        try require(ink > 10, "The edited text must be rendered into the image")

        // The editor and the renderer share one style, so the committed mark
        // looks exactly like the text the user was typing.
        let plain = AnnotationTextStyle.attributes(font: AnnotationTextStyle.font(size: 20),
                                                    color: NSColor(hex: "111111"), presentation: .plain)
        try require(plain[.foregroundColor] as? NSColor == NSColor(hex: "111111") && plain[.shadow] != nil,
                    "Plain text must keep its color and drop shadow in the editor and the export")
        let plate = AnnotationTextStyle.attributes(font: AnnotationTextStyle.font(size: 20),
                                                   color: NSColor(hex: "FFCC00"), presentation: .highlighted)
        try require(plate[.foregroundColor] as? NSColor == NSColor.black && plate[.shadow] == nil,
                    "Plate text must switch to dark ink on a light plate")
        let outlined = AnnotationTextStyle.attributes(font: AnnotationTextStyle.font(size: 20),
                                                      color: NSColor(hex: "111111"), presentation: .outlined)
        try require(outlined[.strokeColor] as? NSColor == NSColor.white,
                    "Dark text must get a light outline")
    }

    /// ⌘+ / ⌘− and the wheel step the text size through the same ladder the
    /// toolbar offers (as in Kitty Tools), and only while text is open or
    /// selected.
    static func textSizeStepsWithKeyboardAndWheel() async throws {
        let suite = "NookBox.TextSizeStepChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(historyDirectory: folder, preferences: defaults)
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 224, height: 124))
        canvas.bindAnnotationEditing(to: model)
        let resetID = UUID()
        let image = sample()
        canvas.configure(image: image, marks: [], tool: .text, color: "111111", zoom: 1,
                         resetID: resetID, movesWindow: false, enabled: true)
        let point = CGPoint(x: 30, y: 30)
        canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: canvas))
        canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: canvas))
        try require(canvas.subviews.compactMap { $0 as? NSTextView }.count == 1, "The text editor must be open")

        func key(_ characters: String, modifiers: NSEvent.ModifierFlags = .command) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0,
                             windowNumber: 0, context: nil, characters: characters,
                             charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0)!
        }
        try require(model.textFontSize == 20, "Text starts at 20 pt")
        try require(canvas.performKeyEquivalent(with: key("+")), "⌘+ must be handled while typing text")
        try require(model.textFontSize == 24, "⌘+ must step to the next size (got \(model.textFontSize))")
        try require(canvas.performKeyEquivalent(with: key("-")), "⌘− must be handled while typing text")
        try require(canvas.performKeyEquivalent(with: key("-")), "⌘− must step again")
        try require(model.textFontSize == 16, "Two ⌘− from 24 must land on 16 (got \(model.textFontSize))")
        try require(canvas.performKeyEquivalent(with: key("=")), "⌘= must count as ⌘+")
        try require(model.textFontSize == 20, "⌘= must step back up to 20")

        let wheelUp = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                              wheel1: 3, wheel2: 0, wheel3: 0)!
        canvas.scrollWheel(with: NSEvent(cgEvent: wheelUp)!)
        try require(model.textFontSize == 24, "Scrolling up over the open text must grow it (got \(model.textFontSize))")
        let wheelDown = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                wheel1: -3, wheel2: 0, wheel3: 0)!
        canvas.scrollWheel(with: NSEvent(cgEvent: wheelDown)!)
        try require(model.textFontSize == 20, "Scrolling down must shrink it again (got \(model.textFontSize))")

        // The model hands the new size back through configure (as the hosts
        // do on every model change); the open editor restyles at once.
        canvas.configure(image: image, marks: [], tool: .text, color: "111111", zoom: 1,
                         resetID: resetID, movesWindow: false, enabled: true,
                         textFontSize: model.textFontSize)
        let field = try requireValue(canvas.subviews.compactMap { $0 as? NSTextView }.first,
                                     "The editor must stay open through the size change")
        // 20 pt of a 100 pt image shown at 1:1 is 20 pt on screen.
        try require(abs(field.font!.pointSize - 20) < 0.01,
                    "The open text must restyle to the stepped size (got \(field.font!.pointSize))")

        // Without text open or selected, ⌘+ is not the canvas's to handle.
        canvas.commitPendingText()
        try require(!canvas.performKeyEquivalent(with: key("+")), "⌘+ must not be swallowed when no text is selected")
    }

    /// With a real window, the open text editor must look like the mark it
    /// becomes: rounded semibold text with a soft drop shadow, and a tinted
    /// plate behind the "底色" style. Snapshots both editor styles and the
    /// committed marks and compares the ink they lay down.
    static func textEditorMatchesCommittedLook() async throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 160),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let canvas = NativeImageCanvas(frame: NSRect(x: 0, y: 0, width: 300, height: 160))
        window.contentView = canvas
        var marks: [Mark] = []
        canvas.onMark = { marks.append($0) }

        func open(presentation: TextPresentation) -> (snapshot: NSBitmapImageRep, field: NSTextView) {
            canvas.configure(image: sample(), marks: marks, tool: .text, color: "E45F3C", zoom: 1,
                             resetID: UUID(), movesWindow: false, enabled: true,
                             textFontSize: 28, textPresentation: presentation)
            // Clear of the previously committed mark, so the click starts a
            // new text instead of picking the existing one up.
            let point = presentation == .plain ? CGPoint(x: 60, y: 30) : CGPoint(x: 60, y: 96)
            canvas.mouseDown(with: mouseEvent(.leftMouseDown, at: point, in: canvas))
            canvas.mouseUp(with: mouseEvent(.leftMouseUp, at: point, in: canvas))
            guard let field = canvas.subviews.compactMap({ $0 as? NSTextView }).first else {
                FileHandle.standardError.write("MISS \(presentation) at \(point) imageRect?\n".data(using: .utf8)!)
                return (emptyBitmap(), NSTextView())
            }
            field.string = "标注 Abc"
            canvas.textDidChange(Notification(name: NSText.didChangeNotification, object: field))
            window.orderFront(nil)
            window.makeFirstResponder(field)
            canvas.layoutSubtreeIfNeeded()
            guard let content = window.contentView,
                  let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
                return (emptyBitmap(), NSTextView())
            }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            if let env = ProcessInfo.processInfo.environment["TEXT_EDITOR_SNAPSHOT_\(presentation.rawValue.uppercased())"] {
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: env))
            }
            return (bitmap, field)
        }

        let (plainShot, plainField) = open(presentation: .plain)
        try require(plainField.string == "标注 Abc", "The plain text must be in the editor")
        let plainInk = reddishPixels(plainShot)
        try require(plainInk > 40,
                    "The editor must paint the text in its annotation color (found \(plainInk) px)")

        canvas.commitPendingText()
        try require(marks.count == 1 && marks[0].text == "标注 Abc", "Committing must add the mark")
        // The committed mark must look the same as the text being typed: the
        // same rounded font, color and shadow, now painted by the renderer.
        canvas.configure(image: sample(), marks: marks, tool: .pointer, color: "E45F3C", zoom: 1,
                         resetID: UUID(), movesWindow: false, enabled: true)
        canvas.layoutSubtreeIfNeeded()
        if let content = window.contentView,
           let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) {
            content.cacheDisplay(in: content.bounds, to: bitmap)
            let committedInk = reddishPixels(bitmap)
            try require(committedInk > 40,
                        "The committed text must render with the same ink as the editor (found \(committedInk) px)")
            if let env = ProcessInfo.processInfo.environment["TEXT_EDITOR_SNAPSHOT_COMMITTED"] {
                try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: env))
            }
        }

        let (plateShot, _) = open(presentation: .highlighted)
        let plateInk = tintedPixels(plateShot)
        try require(plateInk > 200,
                    "The 底色 editor must show a tinted plate behind the text (found \(plateInk) px)")
        canvas.commitPendingText()
        window.orderOut(nil)
    }

    private static func emptyBitmap() -> NSBitmapImageRep {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                         colorSpaceName: .deviceRGB, bytesPerRow: 4, bitsPerPixel: 32)!
    }

    /// Ink of the red annotation color (text edges are antialiased, so this
    /// counts anything clearly red rather than an exact match).
    private static func reddishPixels(_ bitmap: NSBitmapImageRep) -> Int {
        var count = 0
        guard bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else { return 0 }
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if c.redComponent > 0.6, c.greenComponent < 0.6, c.blueComponent < 0.6,
                   c.redComponent - c.greenComponent > 0.2 { count += 1 }
            }
        }
        return count
    }

    /// The 20 % tinted plate behind "底色" text on a white image.
    private static func tintedPixels(_ bitmap: NSBitmapImageRep) -> Int {
        var count = 0
        guard bitmap.pixelsWide > 0, bitmap.pixelsHigh > 0 else { return 0 }
        for x in 0..<bitmap.pixelsWide {
            for y in 0..<bitmap.pixelsHigh {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if c.redComponent > 0.95, c.greenComponent < 0.93, c.greenComponent > 0.7,
                   c.blueComponent < 0.93, c.redComponent - c.blueComponent > 0.08 { count += 1 }
            }
        }
        return count
    }

    /// The view point of a normalized image point in a 224 x 124 canvas
    /// showing the 200 x 100 sample at 1:1.
    private static func imagePointInView(_ point: UnitPoint, canvas: NativeImageCanvas,
                                         imageSize: CGSize) -> CGPoint {
        let scale = min(max(1, canvas.bounds.width - 24) / imageSize.width,
                        max(1, canvas.bounds.height - 24) / imageSize.height)
        return CGPoint(x: (canvas.bounds.width - imageSize.width * scale) / 2 + point.x * imageSize.width * scale,
                       y: (canvas.bounds.height - imageSize.height * scale) / 2 + point.y * imageSize.height * scale)
    }

    static func scrollCaptureUsesThemeBlueBorder() async throws {
        let color = try requireValue(ScrollCaptureChrome.borderNSColor.usingColorSpace(.sRGB),
                                     "The long-screenshot border must have an sRGB color")
        try require(color.blueComponent > color.greenComponent &&
                    color.greenComponent > color.redComponent &&
                    color.blueComponent > 0.9 && color.redComponent < 0.5,
                    "The fixed long-screenshot border must use the theme's light blue")
    }

    static func textPixels() async throws {
        let text = Mark(tool: .text, points: [UnitPoint(x: 0.1, y: 0.1)], colorHex: "111111", text: "TEXT", fontSize: 0.2)
        let bitmap = NSBitmapImageRep(data: ImageRenderer.render(sample(), marks: [text]).pngData!)!
        var topInk = 0, bottomInk = 0
        for x in 0..<200 {
            for y in 0..<100 {
                let color = bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
                if color.redComponent < 0.5 {
                    if y < 50 { topInk += 1 } else { bottomInk += 1 }
                }
            }
        }
        try require(topInk > 80 && bottomInk == 0, "Text must be visible at its top-left image coordinates")
        try require(bitmap.pixelsWide == 200 && bitmap.pixelsHigh == 100, "Annotations must retain original dimensions")
    }

    static func mosaicPixels() async throws {
        let original = sample(pattern: true)
        let mark = Mark(tool: .mosaic, points: [UnitPoint(x: 0.1, y: 0.1), UnitPoint(x: 0.5, y: 0.4)], colorHex: "111111")
        let bitmap = NSBitmapImageRep(data: ImageRenderer.render(original, marks: [mark]).pngData!)!
        let input = NSBitmapImageRep(data: original.pngData!)!
        func red(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat {
            image.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!.redComponent
        }
        try require(abs(red(bitmap, 24, 20) - red(bitmap, 25, 20)) < 0.02, "Mosaic must remove the original stripe detail")
        try require(abs(red(bitmap, 24, 20) - red(input, 24, 20)) +
                    abs(red(bitmap, 25, 20) - red(input, 25, 20)) > 0.5, "Mosaic must change covered pixels")
        try require(abs(red(bitmap, 24, 80) - red(input, 24, 80)) < 0.02 &&
                    abs(red(bitmap, 25, 80) - red(input, 25, 80)) < 0.02, "Pixels outside the mosaic must remain intact")
    }

    static func advancedAnnotationStyles() async throws {
        let single = Mark(tool: .arrow,
                          points: [UnitPoint(x: 0.2, y: 0.5), UnitPoint(x: 0.8, y: 0.5)],
                          colorHex: "111111", lineWidth: 0.008)
        var double = single
        double.arrowDoubleHeaded = true
        func bitmap(_ mark: Mark) -> NSBitmapImageRep {
            let bitmap = NSBitmapImageRep(data: ImageRenderer.render(sample(), marks: [mark]).pngData!)!
            return bitmap
        }
        let singleBitmap = bitmap(single), doubleBitmap = bitmap(double)
        func spreadAtStart(_ image: NSBitmapImageRep) -> Int {
            (40..<55).reduce(0) { count, x in
                count + (40..<60).filter { y in
                    abs(y - 50) > 3 &&
                        image.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!.redComponent < 0.35
                }.count
            }
        }
        try require(spreadAtStart(doubleBitmap) > spreadAtStart(singleBitmap) + 10,
                    "Double-headed arrows must add a visible head at the start and end")

        let spotlight = Mark(tool: .spotlight,
                             points: [UnitPoint(x: 0.25, y: 0.2), UnitPoint(x: 0.75, y: 0.8)],
                             colorHex: "111111", spotlightStrength: .deep)
        let spotlightBitmap = NSBitmapImageRep(data: ImageRenderer.render(sample(), marks: [spotlight]).pngData!)!
        let outside = spotlightBitmap.colorAt(x: 10, y: 50)!.usingColorSpace(.deviceRGB)!.redComponent
        let inside = spotlightBitmap.colorAt(x: 100, y: 50)!.usingColorSpace(.deviceRGB)!.redComponent
        try require(outside < 0.55 && inside > 0.92,
                    "Spotlight must dim outside the selected region while preserving the focus area")
    }

    static func fixedAspectSelection() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let drawn = CaptureSelectionGeometry.selectionRect(
            from: CGPoint(x: 100, y: 100), to: CGPoint(x: 500, y: 300),
            bounds: bounds, aspectRatio: 1
        )
        try require(abs(drawn.width - drawn.height) < 0.01 && abs(drawn.width - 400) < 0.01,
                    "Fixed-ratio selection must use the dominant drag distance without distorting the ratio")
        let portrait = CaptureSelectionGeometry.selectionRect(
            from: CGPoint(x: 100, y: 100), to: CGPoint(x: 100, y: 500),
            bounds: bounds, aspectRatio: 9.0 / 16.0
        )
        try require(abs(portrait.width / portrait.height - 9.0 / 16.0) < 0.001 &&
                    abs(portrait.height - 400) < 0.01,
                    "Portrait ratios must follow a vertical drag instead of collapsing to the minimum width")
        let resized = CaptureSelectionGeometry.resized(
            CGRect(x: 100, y: 100, width: 400, height: 225),
            handle: .right, delta: CGSize(width: 100, height: 0),
            bounds: bounds, aspectRatio: 16.0 / 9.0
        )
        try require(abs(resized.width / resized.height - 16.0 / 9.0) < 0.001 &&
                    bounds.contains(resized),
                    "Aspect-locked handle resizing must preserve the selected ratio inside the screen")
        let edgeResized = CaptureSelectionGeometry.resized(
            CGRect(x: 250, y: 200, width: 300, height: 300),
            handle: .top, delta: CGSize(width: 0, height: -80),
            bounds: bounds, aspectRatio: 1
        )
        try require(abs(edgeResized.width - edgeResized.height) < 0.01 &&
                    edgeResized.width > 150 && bounds.contains(edgeResized),
                    "Dragging a side handle with a locked ratio must resize proportionally instead of collapsing")
        let fitted = CaptureSelectionGeometry.fittedToAspect(
            CGRect(x: 900, y: 650, width: 200, height: 100),
            aspectRatio: 1, bounds: bounds
        )
        try require(abs(fitted.width - fitted.height) < 0.01 && bounds.contains(fitted),
                    "Switching to a fixed ratio must refit the current selection on screen")
    }

    static func zoomGeometry() async throws {
        let image = CGSize(width: 1400, height: 900), size = CGSize(width: 700, height: 500)
        var viewport = CanvasViewport(zoom: 2)
        let anchor = CGPoint(x: 400, y: 300)
        let before = viewport.imageRect(image: image, viewport: size)
        let unit = CGPoint(x: (anchor.x - before.minX) / before.width, y: (anchor.y - before.minY) / before.height)
        viewport.setZoom(3, anchor: anchor, image: image, viewport: size)
        let after = viewport.imageRect(image: image, viewport: size)
        try require(abs(after.minX + unit.x * after.width - anchor.x) < 0.001 &&
                    abs(after.minY + unit.y * after.height - anchor.y) < 0.001, "Wheel zoom must preserve the point under the cursor")
        viewport.setZoom(100, anchor: anchor, image: image, viewport: size)
        try require(viewport.zoom == 8, "Zoom must stop at the upper bound")
        viewport.setZoom(0.01, anchor: anchor, image: image, viewport: size)
        try require(viewport.zoom == 0.25, "Zoom must stop at the lower bound")
        viewport.offset = CGPoint(x: 60, y: 40)
        viewport.constrain(image: image, viewport: size)
        try require(viewport.offset == CGPoint(x: 60, y: 40), "Small images must remain draggable")
        viewport.offset = CGPoint(x: 10000, y: 10000)
        viewport.constrain(image: image, viewport: size)
        try require(viewport.imageRect(image: image, viewport: size).intersects(CGRect(origin: .zero, size: size)),
                    "Dragging must keep part of the image reachable")
    }

    static func editorActions() async throws {
        let suite = "NookBox.EditorFeatureChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        defaults.set(false, forKey: "keepHistory")
        let model = AppModel(historyDirectory: folder,
                             permission: ScreenCapturePermission(preflight: { false }, request: { false }),
                             preferences: defaults, recognizeImage: { _ in
            try await Task.sleep(for: .milliseconds(30))
            return "Hello world"
        })
        model.translationProvider = .apple
        model.acceptImage(sample(), title: "Fixture")
        model.acceptDraft()
        model.translateImage()
        try await Task.sleep(for: .milliseconds(100))
        try require(model.translationJob?.text == "Hello world", "Toolbar translation must recognize an image with no text first")
        var closed = false
        model.hideEditor = { closed = true }
        model.closeEditor()
        try require(closed && !model.isBusy && model.translationJob == nil, "Closing must dismiss the editor and cancel work")
        model.zoomFactor = 4
        model.acceptImage(sample(), title: "Next")
        model.acceptDraft()
        try require(model.zoomFactor == 1, "New images must start fitted to the viewport")
        let text = Mark(tool: .text, points: [UnitPoint(x: 0.1, y: 0.1)], colorHex: "111111", text: "Hello")
        model.addMark(text)
        model.undo()
        try require(model.marks.isEmpty, "Text must participate in annotation undo")
        var selectedFormat: RecordingFormat?
        model.beginRecording = { format, _ in selectedFormat = format }
        model.record(.gif)
        try require(selectedFormat == .gif, "GIF toolbar selection must reach the recording controller")
        model.recordingReady = true
        model.record(.video)
        try require(selectedFormat == .video, "Unsaved drafts must not redirect the new recording action")
        var scrollMode: ScrollCaptureMode?
        model.beginScrollCapture = { mode, _ in scrollMode = mode }
        model.captureScrolling(.manual)
        try require(scrollMode == .manual, "Manual long screenshot must reach its controller")
    }

    static func defaultPreferences() async throws {
        let suite = "NookBox.DefaultPreferencesChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }

        defaults.set(TranslationProvider.apple.rawValue, forKey: "translationProvider")
        let first = AppModel(historyDirectory: folder, preferences: defaults)
        try require(first.translationProvider == .google,
                    "A first run upgraded from the old Apple default must default to Google translation")
        try require(first.showsMenuBarIcon && first.menuBarIconStyle == .system,
                    "Menu bar visibility and monochrome icon must use safe defaults")

        first.translationProvider = .ai
        first.showsMenuBarIcon = false
        first.menuBarIconStyle = .lake
        let second = AppModel(historyDirectory: folder, preferences: defaults)
        try require(second.translationProvider == .ai,
                    "A translation engine explicitly selected after migration must persist")
        try require(!second.showsMenuBarIcon && second.menuBarIconStyle == .lake,
                    "Menu bar visibility and icon colour must persist across launches")

        defaults.set("cat", forKey: "menuBarDogStyle")
        let third = AppModel(historyDirectory: folder, preferences: defaults)
        try require(third.menuBarIconStyle == .system,
                    "A removed animal icon must fall back to the system icon")

        let customIconData = Data([0x89, 0x50, 0x4E, 0x47])
        third.customMenuBarIconData = customIconData
        third.menuBarIconStyle = .custom
        let fourth = AppModel(historyDirectory: folder, preferences: defaults)
        try require(fourth.menuBarIconStyle == .custom &&
                    fourth.customMenuBarIconData == customIconData,
                    "Custom menu bar image data must persist across launches")
    }

    static func manualHotkeyInput() async throws {
        let compact = try requireValue(HotkeySettings.parseInput("⌥⇧K"),
                                       "Compact modifier notation must be accepted")
        try require(compact.key == "K" && compact.option && compact.shift &&
                    !compact.control && !compact.command,
                    "⌥⇧K must parse into the expected modifier flags")

        let words = try requireValue(HotkeySettings.parseInput("control + option + s"),
                                     "Word modifier notation must be accepted")
        try require(words.key == "S" && words.control && words.option &&
                    !words.shift && !words.command,
                    "Word modifier notation must parse consistently")

        let optionLetter = try requireValue(HotkeySettings.fromKeyEvent(keyCode: 1, modifiers: [.option]),
                                            "Option+S must be captured from its physical key code")
        try require(optionLetter.key == "S" && optionLetter.option && !optionLetter.shift &&
                    optionLetter.keyCode == 1,
                    "Option+S capture must not depend on the modified text character")

        let optionDigit = try requireValue(HotkeySettings.fromKeyEvent(keyCode: 18, modifiers: [.option]),
                                           "Option+1 must be accepted")
        try require(optionDigit.key == "1" && optionDigit.option && optionDigit.keyCode == 18,
                    "Number keys must retain their physical key code")

        let optionFunction = try requireValue(
            HotkeySettings.fromKeyEvent(keyCode: 122, modifiers: [.option, .shift]),
            "Option+Shift+F1 must be accepted"
        )
        try require(optionFunction.key == "F1" && optionFunction.option && optionFunction.shift &&
                    optionFunction.keyCode == 122,
                    "Function keys must retain their physical key code")

        try require(HotkeySettings.fromKeyEvent(keyCode: 1, modifiers: []) == nil,
                    "A physical key without modifiers must be rejected")
        try require(HotkeySettings.parseInput("K") == nil,
                    "A shortcut without a modifier must be rejected")
        try require(HotkeySettings.parseInput("⌥⇧KK") == nil,
                    "A shortcut must contain exactly one letter key")

        try require(HotkeySettings.shouldCaptureLiveKeyEvent(keyCode: 49, modifiers: [.shift]),
                    "Shift+Space must be captured live in shortcut fields")
        try require(HotkeySettings.shouldCaptureLiveKeyEvent(keyCode: 122, modifiers: [.shift]),
                    "Shift+F1 must be captured live in shortcut fields")
        try require(!HotkeySettings.shouldCaptureLiveKeyEvent(keyCode: 1, modifiers: [.shift]),
                    "Shift+S must still pass through for manual typing in shortcut fields")
        try require(!HotkeySettings.shouldCaptureLiveKeyEvent(keyCode: 24, modifiers: [.shift]),
                    "Shift+= (+) must still pass through for manual notation typing")
        try require(!HotkeySettings.shouldCaptureLiveKeyEvent(keyCode: 123, modifiers: [.shift]),
                    "Shift+LeftArrow must still pass through for text selection")
        try require(!HotkeySettings.shouldCaptureLiveKeyEvent(keyCode: 49, modifiers: []),
                    "Plain Space without modifiers must not be captured as a shortcut")

        let shiftSpace = try requireValue(
            HotkeySettings.fromKeyEvent(keyCode: 49, modifiers: [.shift]),
            "Shift+Space must produce a valid hotkey"
        )
        try require(shiftSpace.isValid && shiftSpace.key == "Space" &&
                    shiftSpace.shift && !shiftSpace.option && !shiftSpace.control && !shiftSpace.command &&
                    shiftSpace.keyCode == 49 && shiftSpace.symbol == "⇧SPACE" &&
                    shiftSpace.menuKeyEquivalent == " ",
                    "Shift+Space metadata mismatch: \(shiftSpace)")
        for notation in ["shift+space", "Shift + Space", "⇧SPACE", "shift+空格", "shift + 空格", "shift＋空格", "⇧空格", "shift+spacebar"] {
            let parsed = try requireValue(HotkeySettings.parseInput(notation),
                                          "Manual notation '\(notation)' must parse as Shift+Space")
            try require(parsed == shiftSpace,
                        "Manual notation '\(notation)' must match live Shift+Space capture: \(parsed)")
        }

        // Token-based hotkey capture state must prevent sibling focus transitions
        // and stale exits from leaving global shortcuts stuck unregistered.
        var state = HotkeyCaptureState()
        let first = UUID()
        let second = UUID()
        try require(!state.isCapturing && !state.end(first),
                    "Ending an unknown recorder token must be a no-op")
        try require(state.begin(first) && state.isCapturing,
                    "Starting the first recorder must pause global hotkeys")
        try require(!state.begin(second) && state.isCapturing,
                    "Starting a sibling recorder must keep global hotkeys paused without double-pausing")
        try require(!state.end(first) && state.isCapturing,
                    "A late exit from the previous row must not re-enable hotkeys while the sibling records")
        try require(!state.end(first) && state.isCapturing,
                    "Duplicate exit calls must remain idempotent")
        try require(state.end(second) && !state.isCapturing,
                    "Exiting the last active recorder must restore global hotkeys")
        try require(state.begin(first) && state.resetAll() && !state.isCapturing && !state.resetAll(),
                    "Resigning focus or closing Settings must clear stuck recorder tokens once")
    }

    static func ocrCopyClosesAfterSuccess() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(historyDirectory: folder)
        var events: [String] = []
        model.hideEditor = { events.append("close") }
        model.sourceText = "识别结果"
        model.publishText = { _ in throw LocalError.storage("fixture") }
        model.copyText(model.sourceText, closeAfterCopy: true)
        try require(events.isEmpty && model.errorMessage != nil && model.sourceText == "识别结果",
                    "A failed OCR copy must preserve the open result for retry")
        model.publishText = { events.append($0) }
        model.copyText("", closeAfterCopy: true)
        model.copyText(model.sourceText, closeAfterCopy: true)
        try require(events == ["识别结果", "close"], "Only close after writing a nonempty OCR result")
    }

    static func selectedTextTranslation() async throws {
        try require(SelectedTextReader.selectedSubstring("🟢选中词 / rest", range: .init(location: 2, length: 3)) == "选中词" &&
                    SelectedTextReader.selectedSubstring("word", range: .init(location: 1, length: .max)) == nil,
                    "Range-only controls must extract exactly the selected UTF-16 text and reject stale ranges")
        try require(SelectedTextReader.normalized(nil) == nil,
                    "Missing selected text must not start translation")
        try require(SelectedTextReader.normalized(" \n\t ") == nil,
                    "Whitespace-only selected text must be rejected")
        try require(SelectedTextReader.normalized("  一段选中的文字。\n") == "一段选中的文字。",
                    "Selected text must be trimmed without changing its content")

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NookBoxSelection-\(UUID().uuidString)", isDirectory: true)
        let defaults = UserDefaults(suiteName: "NookBox.Selection.\(UUID().uuidString)")!
        let model = AppModel(historyDirectory: folder, preferences: defaults)
        model.translationProvider = .apple
        model.translateSelectedText("A selected sentence for translation.")
        try require(model.editorMode == .text,
                    "Selected text must open the standalone translation workspace")
        try require(model.sourceText == "A selected sentence for translation.",
                    "Selected text must be placed in the source editor")
        try require(model.translationJob != nil,
                    "Selected text must begin translation immediately")
        model.cancelTranslation()
    }

    static func aiTranslationRequests() async throws {
        try require(AITranslationService.endpoint(for: "https://api.example.com/v1")?.absoluteString ==
                    "https://api.example.com/v1/chat/completions",
                    "AI endpoint must append Chat Completions to a base URL")
        try require(AITranslationService.endpoint(for: "https://api.example.com/v1/chat/completions")?.absoluteString ==
                    "https://api.example.com/v1/chat/completions",
                    "A complete Chat Completions endpoint must remain unchanged")
        try require(AITranslationService.endpoint(for: "http://insecure.example.com") == nil,
                    "AI translation must require HTTPS")

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockAIURLProtocol.self]
        let session = URLSession(configuration: configuration)
        var capturedPath = ""
        var capturedAuthorization = ""
        var capturedBody = ""
        MockAIURLProtocol.handler = { request in
            capturedPath = request.url?.path ?? ""
            capturedAuthorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
            if let body = request.httpBody {
                capturedBody = String(data: body, encoding: .utf8) ?? ""
            }
            let data = Data(#"{"choices":[{"message":{"role":"assistant","content":"你好"}}]}"#.utf8)
            return (200, data)
        }
        defer { MockAIURLProtocol.handler = nil }
        let translated = try await AITranslationService(session: session).translate(
            text: "Hello",
            source: "en",
            target: "zh-Hans",
            configuration: AITranslationConfiguration(baseURL: "https://api.example.com/v1",
                                                       model: "test-model", instructions: "Keep names unchanged"),
            apiKey: "test-key"
        )
        try require(translated == "你好", "AI translation must decode assistant content")
        try require(capturedPath == "/v1/chat/completions", "AI request must use the configured endpoint")
        try require(capturedAuthorization == "Bearer test-key", "AI request must carry the API key as a bearer token")
        if !capturedBody.isEmpty {
            try require(capturedBody.contains("test-model") && capturedBody.contains("Hello") &&
                        capturedBody.contains("Keep names unchanged"),
                        "AI request body must include model, source text and custom instructions")
        }
    }

    static func localAISettings() async throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let magpie = home.appendingPathComponent(".config/magpie")
        let claude = home.appendingPathComponent(".claude")
        try fm.createDirectory(at: magpie, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        try fm.createDirectory(at: claude, withIntermediateDirectories: true)
        let gateway = magpie.appendingPathComponent("gateway.json")
        try Data(#"{"addr":"127.0.0.1:8765"}"#.utf8).write(to: gateway)
        try Data(#"{"claude":{"fields":{"model":"provider/sample"}}}"#.utf8)
            .write(to: magpie.appendingPathComponent("applied.json"))
        let local = try LocalAISource.magpie.load(home: home, environment: [:])
        try require(local.api == .openAIChat && local.key.isEmpty && local.model == "provider/sample" &&
                    local.baseURL == "http://127.0.0.1:8765/v1", "Read Magpie's gateway and selected model")
        let suite = "LocalAISettings." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let history = home.appendingPathComponent("history")
        let model = AppModel(historyDirectory: history, preferences: defaults)
        model.applyLocalAIConfiguration(local, from: .magpie)
        try require(model.localAISource == .magpie && model.aiReady && model.aiAPIKey.isEmpty,
                    "Magpie must be ready without a placeholder key")
        model.aiModel = "another-listed-model"
        let restarted = AppModel(historyDirectory: history, preferences: defaults)
        restarted.loadStoredAIAPIKey()
        try require(restarted.localAISource == .magpie && restarted.aiAPIKey.isEmpty,
                    "Changing models or reopening settings must preserve the source")
        restarted.aiBaseURL = "https://manual.invalid/v1"
        try require(restarted.localAISource == nil && !restarted.aiReady,
                    "Changing the endpoint restores manual credential entry")
        try Data(#"{"addr":"elsewhere.invalid:8765"}"#.utf8).write(to: gateway)
        do {
            _ = try LocalAISource.magpie.load(home: home, environment: [:])
            try require(false, "Magpie must be a local gateway")
        } catch LocalAISource.ReadError.address {}

        let file = claude.appendingPathComponent("settings.json")
        try Data(#"{"env":{"ANTHROPIC_API_KEY":"sample-key"},"model":"sample-model"}"#.utf8).write(to: file)
        let direct = try LocalAISource.claudeCode.load(home: home, environment: [:])
        try require(direct.api == .anthropicMessages && direct.key == "sample-key" &&
                    direct.baseURL == AITranslationAPI.anthropicMessages.defaultBaseURL,
                    "Use native authentication for an explicit API key")
        try Data(#"{"apiKeyHelper":"fake-helper"}"#.utf8).write(to: file)
        do {
            _ = try LocalAISource.claudeCode.load(home: home, environment: [:])
            try require(false, "A helper-only configuration cannot supply an API key")
        } catch LocalAISource.ReadError.credentials {}

        try Data(#"""
        {"model":"lower-priority","env":{"ANTHROPIC_MODEL":"sonnet[1m]","ANTHROPIC_AUTH_TOKEN":"sample-token",
        "ANTHROPIC_BASE_URL":"https://relay.invalid/proxy/v1/messages",
        "ANTHROPIC_DEFAULT_SONNET_MODEL":"provider/sample[1m]"}}
        """#.utf8).write(to: file)
        let proxy = try LocalAISource.claudeCode.load(home: home, environment: [:])
        try require(proxy.api == .anthropicBearer && proxy.model == "provider/sample" &&
                    proxy.baseURL == "https://relay.invalid/proxy/v1", "Resolve model tiers and proxy paths")
        let config = AITranslationConfiguration(baseURL: proxy.baseURL, model: proxy.model, api: proxy.api)
        let options = URLSessionConfiguration.ephemeral
        options.protocolClasses = [MockAIURLProtocol.self]
        let service = AITranslationService(session: URLSession(configuration: options))
        MockAIURLProtocol.handler = { request in
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer sample-token",
                  request.value(forHTTPHeaderField: "x-api-key") == nil,
                  request.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01"
            else { return (401, Data()) }
            switch (request.httpMethod, request.url?.path) {
            case ("GET", "/proxy/v1/models"): return (200, Data(#"{"data":[{"id":"provider/sample"}]}"#.utf8))
            case ("POST", "/proxy/v1/messages"): return (200, Data(#"{"content":[{"text":"你好"}]}"#.utf8))
            default: return (404, Data())
            }
        }
        defer { MockAIURLProtocol.handler = nil }
        let models = try await service.fetchModels(configuration: config, apiKey: proxy.key)
        let translation = try await service.translate(text: "hello", source: "en", target: "zh-Hans",
                                                      configuration: config, apiKey: proxy.key)
        try require(models.first?.id == proxy.model && translation == "你好",
                    "Imported bearer credentials must work for model discovery and translation")
    }

    static func aiModelDiscovery() async throws {
        let openAI = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1",
            model: "model-b",
            instructions: "",
            api: .openAIChat
        )
        let responses = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1/responses",
            model: "model-b",
            instructions: "",
            api: .openAIResponses
        )
        let anthropic = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1",
            model: "claude-test",
            instructions: "",
            api: .anthropicMessages
        )
        let gemini = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1beta",
            model: "gemini-test",
            instructions: "",
            api: .gemini
        )

        try require(AITranslationService.modelsEndpoint(for: openAI)?.path == "/v1/models",
                    "OpenAI model discovery must use the models endpoint")
        try require(AITranslationService.modelsEndpoint(for: responses)?.path == "/v1/models",
                    "Responses model discovery must remove the operation suffix")
        try require(AITranslationService.modelsEndpoint(for: anthropic)?.path == "/v1/models",
                    "Claude model discovery must use the versioned models endpoint")
        try require(AITranslationService.modelsEndpoint(for: gemini)?.path == "/v1beta/models",
                    "Gemini model discovery must use the models collection endpoint")

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [MockAIURLProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)
        var observedMethod = ""
        var observedPath = ""
        var observedAuthorization = ""
        var observedAnthropicKey = ""
        var observedAnthropicVersion = ""
        var observedGeminiKey = ""
        MockAIURLProtocol.handler = { request in
            observedMethod = request.httpMethod ?? ""
            observedPath = request.url?.path ?? ""
            observedAuthorization = request.value(forHTTPHeaderField: "Authorization") ?? ""
            observedAnthropicKey = request.value(forHTTPHeaderField: "x-api-key") ?? ""
            observedAnthropicVersion = request.value(forHTTPHeaderField: "anthropic-version") ?? ""
            observedGeminiKey = request.value(forHTTPHeaderField: "x-goog-api-key") ?? ""

            if !observedAnthropicKey.isEmpty {
                return (200, Data(#"{"data":[{"id":"claude-a","display_name":"Claude A"}]}"#.utf8))
            }
            if !observedGeminiKey.isEmpty || observedPath == "/v1beta/models" {
                return (200, Data(#"{"models":[{"name":"models/gemini-2.5-pro","displayName":"Gemini 2.5 Pro"}]}"#.utf8))
            }
            return (200, Data(#"{"data":[{"id":"model-b"},{"id":"model-a"}]}"#.utf8))
        }
        defer { MockAIURLProtocol.handler = nil }

        let service = AITranslationService(session: session)
        let openAIModels = try await service.fetchModels(configuration: openAI,
                                                          apiKey: "openai-key")
        try require(openAIModels.map(\.id) == ["model-a", "model-b"],
                    "OpenAI model lists must decode and sort model IDs")
        try require(observedMethod == "GET" && observedPath == "/v1/models" &&
                    observedAuthorization == "Bearer openai-key",
                    "OpenAI model discovery must use GET and bearer authentication")

        let anthropicModels = try await service.fetchModels(configuration: anthropic,
                                                             apiKey: "anthropic-key")
        try require(anthropicModels == [AIModelOption(id: "claude-a", title: "Claude A")],
                    "Claude model lists must decode display names")
        try require(observedAnthropicKey == "anthropic-key" &&
                    observedAnthropicVersion == "2023-06-01",
                    "Claude model discovery must send the native authentication headers")

        let geminiModels = try await service.fetchModels(configuration: gemini,
                                                          apiKey: "gemini-key")
        try require(geminiModels == [AIModelOption(id: "gemini-2.5-pro",
                                                   title: "Gemini 2.5 Pro")],
                    "Gemini model lists must normalize the models/ prefix")
        try require(observedGeminiKey == "gemini-key",
                    "Gemini model discovery must send the Google API key header")
    }

    static func aiProtocolAutoFallback() async throws {
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [MockAIURLProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)
        let service = AITranslationService(session: session)
        let responses = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1",
            model: "deepseek-chat",
            instructions: "",
            api: .openAIResponses
        )

        var paths: [String] = []
        MockAIURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            paths.append(path)
            if path == "/v1/responses" {
                return (404, Data(#"{"error":{"message":"Unknown endpoint"}}"#.utf8))
            }
            return (200, Data(#"{"choices":[{"message":{"content":"自动切换成功"}}]}"#.utf8))
        }
        defer { MockAIURLProtocol.handler = nil }

        let result = try await service.translateWithProtocolFallback(
            text: "Hello",
            source: "en",
            target: "zh-Hans",
            configuration: responses,
            apiKey: "test-key"
        )
        try require(result.text == "自动切换成功" &&
                    result.api == .openAIChat &&
                    result.usedFallback,
                    "An unsupported Responses endpoint must fall back to Chat Completions")
        try require(paths == ["/v1/responses", "/v1/chat/completions"],
                    "Protocol fallback must retry the alternate OpenAI endpoint exactly once")

        paths = []
        MockAIURLProtocol.handler = { request in
            paths.append(request.url?.path ?? "")
            return (401, Data(#"{"error":{"message":"Invalid API key"}}"#.utf8))
        }
        var failed = false
        do {
            _ = try await service.translateWithProtocolFallback(
                text: "Hello",
                source: "en",
                target: "zh-Hans",
                configuration: responses,
                apiKey: "bad-key"
            )
        } catch {
            failed = true
        }
        try require(failed && paths == ["/v1/responses"],
                    "Authentication failures must not trigger an unnecessary protocol retry")
    }

    static func aiTranslationErrors() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockAIURLProtocol.self]
        let session = URLSession(configuration: configuration)
        MockAIURLProtocol.handler = { _ in
            (401, Data(#"{"error":{"message":"Invalid API key"}}"#.utf8))
        }
        defer { MockAIURLProtocol.handler = nil }
        var failed = false
        do {
            _ = try await AITranslationService(session: session).translate(
                text: "Hello", source: "en", target: "zh-Hans",
                configuration: AITranslationConfiguration(baseURL: "https://api.example.com/v1",
                                                           model: "test-model", instructions: ""),
                apiKey: "bad-key"
            )
        } catch {
            failed = true
            try require(error.localizedDescription.contains("Invalid API key"),
                        "AI server errors must surface the service message")
        }
        try require(failed, "A 401 response must fail translation")
    }

    static func aiProtocolCompatibility() async throws {
        let chat = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1",
            model: "chat-model",
            instructions: "",
            api: .openAIChat
        )
        let responses = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1",
            model: "responses-model",
            instructions: "",
            api: .openAIResponses
        )
        let anthropic = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1",
            model: "claude-test",
            instructions: "",
            api: .anthropicMessages
        )
        let gemini = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1beta",
            model: "gemini-test",
            instructions: "",
            api: .gemini
        )
        try require(AITranslationService.endpoint(for: chat)?.path == "/v1/chat/completions",
                    "OpenAI Chat must append its native endpoint")
        try require(AITranslationService.endpoint(for: responses)?.path == "/v1/responses",
                    "OpenAI Responses must append its native endpoint")
        try require(AITranslationService.endpoint(for: anthropic)?.path == "/v1/messages",
                    "Claude Messages must append its native endpoint")
        try require(AITranslationService.endpoint(for: gemini)?.absoluteString ==
                    "https://api.example.com/v1beta/models/gemini-test:generateContent",
                    "Gemini must place the model in the generateContent path")
        try require(AITranslationService.endpoint(for: AITranslationConfiguration(
            baseURL: "http://127.0.0.1:11434/v1", model: "local")) != nil,
                    "Loopback OpenAI-compatible services may use local HTTP")
        try require(AITranslationService.endpoint(for: AITranslationConfiguration(
            baseURL: "http://remote.example.com/v1", model: "remote")) == nil,
                    "Non-loopback endpoints must still require HTTPS")

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [MockAIURLProtocol.self]
        let session = URLSession(configuration: sessionConfiguration)
        defer { MockAIURLProtocol.handler = nil }

        var capturedPath = ""
        var capturedBody: [String: Any] = [:]
        var capturedHeaders: [String: String] = [:]
        MockAIURLProtocol.handler = { request in
            capturedPath = request.url?.path ?? ""
            capturedHeaders = [
                "authorization": request.value(forHTTPHeaderField: "Authorization") ?? "",
                "x-api-key": request.value(forHTTPHeaderField: "x-api-key") ?? "",
                "anthropic-version": request.value(forHTTPHeaderField: "anthropic-version") ?? "",
                "x-goog-api-key": request.value(forHTTPHeaderField: "x-goog-api-key") ?? ""
            ]
            let data = requestBodyData(request)
            if let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                capturedBody = body
            }
            return (200, Data(#"{"choices":[{"message":{"content":"聊天译文"}}]}"#.utf8))
        }
        let chatResult = try await AITranslationService(session: session).translate(
            text: "Hello", source: "en", target: "zh-Hans",
            configuration: chat, apiKey: "chat-key"
        )
        try require(chatResult == "聊天译文" && capturedPath == "/v1/chat/completions" &&
                    capturedHeaders["authorization"] == "Bearer chat-key" &&
                    capturedBody["model"] as? String == "chat-model",
                    "OpenAI Chat request contract must remain compatible: result=\(chatResult) " +
                    "path=\(capturedPath) headers=\(capturedHeaders) body=\(capturedBody)")

        capturedPath = ""
        capturedBody = [:]
        capturedHeaders = [:]
        MockAIURLProtocol.handler = { request in
            capturedPath = request.url?.path ?? ""
            capturedHeaders = [
                "authorization": request.value(forHTTPHeaderField: "Authorization") ?? "",
                "x-api-key": request.value(forHTTPHeaderField: "x-api-key") ?? "",
                "anthropic-version": request.value(forHTTPHeaderField: "anthropic-version") ?? "",
                "x-goog-api-key": request.value(forHTTPHeaderField: "x-goog-api-key") ?? ""
            ]
            let data = requestBodyData(request)
            if let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                capturedBody = body
            }
            return (200, Data(#"{"output":[{"content":[{"type":"output_text","text":"响应译文"}]}]}"#.utf8))
        }
        let responsesResult = try await AITranslationService(session: session).translate(
            text: "Hello", source: "en", target: "zh-Hans",
            configuration: responses, apiKey: "responses-key"
        )
        try require(responsesResult == "响应译文" && capturedPath == "/v1/responses" &&
                    capturedBody["input"] as? String == "Hello" &&
                    capturedBody["instructions"] is String,
                    "OpenAI Responses must send instructions and decode output content")

        capturedPath = ""
        capturedBody = [:]
        capturedHeaders = [:]
        MockAIURLProtocol.handler = { request in
            capturedPath = request.url?.path ?? ""
            capturedHeaders = [
                "authorization": request.value(forHTTPHeaderField: "Authorization") ?? "",
                "x-api-key": request.value(forHTTPHeaderField: "x-api-key") ?? "",
                "anthropic-version": request.value(forHTTPHeaderField: "anthropic-version") ?? "",
                "x-goog-api-key": request.value(forHTTPHeaderField: "x-goog-api-key") ?? ""
            ]
            let data = requestBodyData(request)
            if let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                capturedBody = body
            }
            return (200, Data(#"{"content":[{"type":"text","text":"Claude 译文"}]}"#.utf8))
        }
        let anthropicResult = try await AITranslationService(session: session).translate(
            text: "Hello", source: "en", target: "zh-Hans",
            configuration: anthropic, apiKey: "anthropic-key"
        )
        try require(anthropicResult == "Claude 译文" && capturedPath == "/v1/messages" &&
                    capturedHeaders["x-api-key"] == "anthropic-key" &&
                    capturedHeaders["anthropic-version"] == "2023-06-01" &&
                    capturedBody["max_tokens"] as? Int == 4096,
                    "Claude Messages must use x-api-key and its versioned message body")

        capturedPath = ""
        capturedBody = [:]
        capturedHeaders = [:]
        MockAIURLProtocol.handler = { request in
            capturedPath = request.url?.path ?? ""
            capturedHeaders = [
                "authorization": request.value(forHTTPHeaderField: "Authorization") ?? "",
                "x-api-key": request.value(forHTTPHeaderField: "x-api-key") ?? "",
                "anthropic-version": request.value(forHTTPHeaderField: "anthropic-version") ?? "",
                "x-goog-api-key": request.value(forHTTPHeaderField: "x-goog-api-key") ?? ""
            ]
            let data = requestBodyData(request)
            if let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                capturedBody = body
            }
            return (200, Data(#"{"candidates":[{"content":{"parts":[{"text":"Gemini 译文"}]}}]}"#.utf8))
        }
        let geminiResult = try await AITranslationService(session: session).translate(
            text: "Hello", source: "en", target: "zh-Hans",
            configuration: gemini, apiKey: "gemini-key"
        )
        try require(geminiResult == "Gemini 译文" &&
                    capturedPath == "/v1beta/models/gemini-test:generateContent" &&
                    capturedHeaders["x-goog-api-key"] == "gemini-key" &&
                    capturedBody["systemInstruction"] != nil &&
                    capturedBody["contents"] != nil,
                    "Gemini must use generateContent, google key header and native body")

        let local = AITranslationConfiguration(
            baseURL: "http://127.0.0.1:11434/v1",
            model: "local-model",
            instructions: "",
            api: .openAIChat
        )
        MockAIURLProtocol.handler = { _ in
            (200, Data(#"{"choices":[{"message":{"content":"本机译文"}}]}"#.utf8))
        }
        let localResult = try await AITranslationService(session: session).translate(
            text: "Hello", source: "en", target: "zh-Hans",
            configuration: local, apiKey: ""
        )
        try require(localResult == "本机译文",
                    "Loopback OpenAI-compatible services must work without an API key")
        try require(local.allowsEmptyAPIKey,
                    "Local configuration must explicitly allow an empty API key")
    }

    static func toolboxEncodingAndDecoding() async throws {
        let sample = "NookBox 你好 😀 /?&=+"
        for mode in EncodingMode.allCases {
            let encoded = try EncodingTool.convert(sample, mode: mode, decoding: false)
            let decoded = try EncodingTool.convert(encoded, mode: mode, decoding: true)
            try require(decoded == sample, "\(mode.title) round-trip must preserve text")
        }

        let unpadded = try EncodingTool.convert("SGVsbG8", mode: .base64, decoding: true)
        try require(unpadded == "Hello",
                    "Unpadded Base64 must decode cleanly")
        let jwtHeader = try EncodingTool.convert("eyJhbGciOiJIUzI1NiJ9", mode: .base64, decoding: true)
        try require(jwtHeader == "{\"alg\":\"HS256\"}",
                    "JWT-style Base64 must decode cleanly")
        let urlSafe = Data("你好?>".utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let urlSafeDecoded = try EncodingTool.convert(urlSafe, mode: .base64, decoding: true)
        try require(urlSafeDecoded == "你好?>",
                    "URL-safe Base64 must decode cleanly")

        var rejectedInvalidBase64 = false
        do { _ = try EncodingTool.convert("!!!!", mode: .base64, decoding: true) }
        catch { rejectedInvalidBase64 = true }
        try require(rejectedInvalidBase64, "Invalid Base64 characters must throw an error")

        var rejectedBadUnicode = false
        do { _ = try EncodingTool.convert("\\uD83D\\", mode: .unicode, decoding: true) }
        catch { rejectedBadUnicode = true }
        try require(rejectedBadUnicode, "Truncated surrogate Unicode escape must throw instead of crashing")

        let unicodeDecoded = try EncodingTool.convert("\\u{1F600}\\u4f60", mode: .unicode, decoding: true)
        try require(unicodeDecoded == "😀你",
                    "Braced and 4-digit Unicode escapes must both decode")
        let hexDecoded = try EncodingTool.convert("0x48 0x65 0x6c 0x6c 0x6f", mode: .hex, decoding: true)
        try require(hexDecoded == "Hello",
                    "0x-prefixed hex tokens must decode")
        let urlDecoded = try EncodingTool.convert("%E4%BD%A0%E5%A5%BD%20NookBox", mode: .url, decoding: true)
        try require(urlDecoded == "你好 NookBox",
                    "URL percent encoding must decode")
    }

    static func qrCodeRecognition() async throws {
        let payload = "https://example.com/nookbox?ref=qr"
        let generator = CIFilter(name: "CIQRCodeGenerator")!
        generator.setValue(Data(payload.utf8), forKey: "inputMessage")
        generator.setValue("H", forKey: "inputCorrectionLevel")
        let code = try requireValue(generator.outputImage,
                                    "The QR generator must produce an image")
        let scaled = code.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext(options: nil)
        let cg = try requireValue(context.createCGImage(scaled, from: scaled.extent),
                                  "The QR image must rasterize")

        let found = QRCodeTools.codes(in: cg)
        try require(found == [payload], "A generated QR code must decode to its payload: \(found)")
        try require(QRCodeTools.link(for: payload)?.absoluteString == payload,
                    "An http payload must be offered as a link")
        try require(QRCodeTools.link(for: "WIFI:S:nookbox;T:WPA;P:secret;;") == nil,
                    "A Wi-Fi payload is plain text, not a link a browser can open")
        try require(QRCodeTools.link(for: "example.com") == nil,
                    "Text without a scheme must not be treated as a link")

        let blank = CGContext(data: nil, width: 120, height: 120, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(),
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        blank.setFillColor(CGColor(gray: 1, alpha: 1))
        blank.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
        try require(QRCodeTools.codes(in: blank.makeImage()!).isEmpty,
                    "A blank image must not report a QR code")

        // The model hands the payloads to the result window and leaves the
        // screenshot untouched, so the user can still confirm or cancel it.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(historyDirectory: folder)
        var shown: [String] = []
        model.showQRCodes = { shown = $0 }
        model.acceptImage(NSImage(cgImage: cg, size: CGSize(width: cg.width, height: cg.height)),
                          title: "QR", presentEditor: false)
        model.recognizeQRCodes()
        try await waitUntil("QR recognition must finish") { !model.isBusy }
        try require(shown == [payload], "The screenshot's QR payloads must reach the result window: \(shown)")
        try require(model.draftImage != nil && model.editorMode == .annotation,
                    "Reading a QR code must keep the screenshot open for editing")
    }

    static func launcherCodecCommands() throws {
        let base64 = LauncherCodecRequest("B64 5L2g5aW9")?.preview()
        let decoded = try base64?.decoded.get()
        try require(decoded == "你好", "A launcher Base64 command should offer the decoded UTF-8 text")
        let spaces = LauncherCodecRequest("base64  a ")?.preview()
        try require(spaces?.encoded == "IGEg", "Only the command separator may be removed")
        let url = LauncherCodecRequest("url a%20b")?.preview()
        let urlText = try url?.decoded.get()
        try require(urlText == "a b" && url?.encoded == "a%2520b", "Both URL conversion directions must be available")
        guard case .failure? = LauncherCodecRequest("b64 !!!!")?.preview().decoded else {
            throw FeatureFailure(message: "Invalid input must never produce a copyable decoded value")
        }
        try require(LauncherCodecRequest("url")?.input == "", "Bare commands should offer an input example")
        for search in ["base64.txt", "/tmp/url", "https://example.org", "xt 用户名称"] {
            try require(LauncherCodecRequest(search) == nil, "Other launcher searches must stay untouched")
        }
    }

    static func textToolboxGeneration() async throws {
        try require(VariableNameTransformer.convert(
            "user profile", defaultStyle: .lowerCamel).value == "userProfile",
                    "Lower camel conversion must produce xt-style names")
        try require(VariableNameTransformer.convert(
            "user profile", defaultStyle: .upperCamel).value == "UserProfile",
                    "Upper camel conversion must capitalize every word")
        try require(VariableNameTransformer.convert(
            "用户 名称", defaultStyle: .lowerCamel).value == "userName",
                    "Chinese phrases must translate into English before variable naming: " +
                    VariableNameTransformer.convert("用户 名称", defaultStyle: .lowerCamel).value)
        try require(VariableNameTransformer.convert(
            "lt 用户登录页面", defaultStyle: .upperCamel).value == "userLoginPage",
                    "lt must alias lower camel and translate Chinese arguments into English")
        try require(QuickLauncherParser.invocation(from: "xt 用户登录") ==
                    QuickLauncherInvocation(command: .variable(.lowerCamel), argument: "用户登录"),
                    "Launcher parser must split command aliases and Chinese arguments")
        try require(QuickLauncherParser.invocation(from: "lt用户登录")?.command == .variable(.lowerCamel),
                    "Launcher parser must accept a command immediately followed by Chinese")
        try require(QuickLauncherCommand.matching("sfz") == .random(.identityCard),
                    "Launcher commands must expose short Chinese aliases")
        try require(QuickLauncherCommand.matching("yhk") == .random(.bankCard) &&
                    QuickLauncherCommand.matching("姓名") == .random(.name),
                    "Launcher commands must support uTools aliases for bank card and name")
        try require(QuickLauncherCommand.matching("xt") == .variable(.lowerCamel) &&
                    QuickLauncherCommand.matching("dt") == .variable(.upperCamel) &&
                    QuickLauncherCommand.matching("xhx") == .variable(.snakeCase) &&
                    QuickLauncherCommand.matching("dhx") == .variable(.kebabCase) &&
                    QuickLauncherCommand.matching("cl") == .variable(.constantCase),
                    "Every variable naming shortcut must resolve to its style")
        try require(VariableNameTransformer.convert(
            "snake API response", defaultStyle: .lowerCamel).value == "api_response",
                    "Command prefixes must override the selected variable style")
        try require(VariableNameTransformer.convert(
            "upper API response", defaultStyle: .lowerCamel).value == "API_RESPONSE",
                    "Constant command must generate upper snake case")
        try require(QuickLauncherParser.invocation(from: "xt") ==
                    QuickLauncherInvocation(command: .variable(.lowerCamel), argument: ""),
                    "A bare variable command must wait for its argument")
        try require(QuickLauncherParser.invocation(from: "ip")?.command == .random(.ipv4),
                    "The random IP alias must keep resolving to a command")
        try require(RandomDataType.fromKeyword("地址") == .address,
                    "Quick input must recognize the address keyword")
        try require(RandomDataType.fromKeyword("  IP  ") == .ipv4,
                    "Quick input keyword matching must ignore whitespace and case")
        try require(LocalNetworkInfo.matchesQuery("ip") &&
                    LocalNetworkInfo.matchesQuery("  IP  ") &&
                    LocalNetworkInfo.matchesQuery("本机IP") &&
                    LocalNetworkInfo.matchesQuery("my ip"),
                    "The launcher must resolve the local IP keywords")
        try require(!LocalNetworkInfo.matchesQuery("随机ip") &&
                    !LocalNetworkInfo.matchesQuery("randomip") &&
                    !LocalNetworkInfo.matchesQuery("ipv6") &&
                    !LocalNetworkInfo.matchesQuery("ipconfig"),
                    "Random IP keywords and lookalikes must not resolve to local addresses")
        let localAddresses = LocalNetworkInfo.addresses()
        for item in localAddresses {
            let parts = item.address.split(separator: ".").compactMap { Int($0) }
            try require(parts.count == 4 && parts.allSatisfy { (0...255).contains($0) },
                        "Local address \(item.address) must be a valid IPv4 value")
            try require(!item.address.hasPrefix("127.") && !item.address.hasPrefix("169.254."),
                        "Loopback and link-local addresses must never be listed")
            try require(!item.interface.hasPrefix("lo"),
                        "The loopback interface must never be listed")
        }
        try require(Set(localAddresses.map(\.id)).count == localAddresses.count,
                    "Local addresses must not contain duplicates")
        if let first = localAddresses.first {
            try require(first.kind == .lan,
                        "The primary LAN address must sort before VPN and bridge addresses")
        }
        try require(LocalNetworkInfo.addresses(maxAge: 60) == localAddresses,
                    "Local addresses must be served from the short-lived cache")
        try require(RandomDataType.fromKeyword("身份证") == .identityCard,
                    "Quick input must recognize the identity card keyword")
        try require(RandomDataType.fromKeyword("random-email") == nil,
                    "Quick input keywords must be exact to avoid accidental random generation")

        for type in RandomDataType.allCases {
            let value = RandomDataGenerator.generate(type)
            try require(!value.isEmpty, "Random \(type.title) must not be empty")
            switch type {
            case .email:
                try require(value.contains("@") && value.contains("."),
                            "Generated email must contain a domain")
            case .address:
                try require(value.contains("号") && value.contains("室"),
                            "Generated address must be a complete sample address")
            case .phone:
                try require(value.count == 11 && value.allSatisfy(\.isNumber),
                            "Generated mobile number must contain 11 digits")
            case .ipv4:
                let parts = value.split(separator: ".").compactMap { Int($0) }
                try require(parts.count == 4 && parts.allSatisfy { (0...255).contains($0) },
                            "Generated IPv4 address must be valid")
            case .identityCard:
                try require(value.count == 18 && RandomDataGenerator.isChecksumValidIdentityCard(value),
                            "Generated identity card must have a valid checksum")
            case .bankCard:
                try require(value.count == 16 && RandomDataGenerator.isLuhnValidBankCard(value),
                            "Generated bank card must pass Luhn checksum")
            case .company:
                try require(value.hasSuffix("公司") && value.count >= 8,
                            "Generated company name must look like a complete Chinese enterprise name")
            case .domain:
                try require(value.hasPrefix("https://") && value.hasSuffix(".example.com"),
                            "Generated domain URL must use safe example.com host")
            case .timestamp:
                try require(value.count == 10 && value.allSatisfy(\.isNumber),
                            "Generated Unix timestamp must contain 10 digits")
            case .uuid:
                try require(UUID(uuidString: value) != nil, "Generated UUID must be valid")
            case .password:
                try require(value.count == 16 &&
                            value.contains(where: \.isLowercase) &&
                            value.contains(where: \.isUppercase) &&
                            value.contains(where: \.isNumber) &&
                            value.contains { !$0.isLetter && !$0.isNumber },
                            "Generated password must include every character class")
            case .name:
                try require(value.count >= 2, "Generated name must contain at least two characters")
            }
        }
    }

    static func utoolsLauncherEnhancements() async throws {
        // Custom quick actions: template placeholders render fresh random values.
        let rendered = QuickActionTemplate.render("账号 ${姓名} ${手机号} ${邮箱}")
        try require(rendered.hasPrefix("账号 ") && !rendered.contains("${"),
                    "Every known placeholder must be replaced: \(rendered)")
        try require(QuickActionTemplate.variableNames(in: "a ${姓名} b ${手机号} ${/x/}") == ["姓名", "手机号"],
                    "Placeholder scanning must ignore regex tokens")
        try require(QuickActionTemplate.unknownVariables(in: "${姓名} ${不存在}") == ["不存在"],
                    "Unknown placeholders must be reported for the editor")
        try require(QuickActionTemplate.render("$${姓名} ${不存在}") == "${姓名} ${不存在}",
                    "Escaped and unknown placeholders must stay verbatim")
        try require(QuickActionTemplate.render("手机 ${/1[3-9]\\d{9}/}").range(
            of: #"^手机 1[3-9]\d{9}$"#, options: .regularExpression) != nil,
                    "Regex placeholders must expand to a matching sample")
        try require(QuickActionTemplate.render("${/^(a|b)+$/}").range(
            of: #"^(a|b)+$"#, options: .regularExpression) != nil,
                    "Anchored alternation must expand to a matching sample")
        try require(RegexSampleGenerator.generate("(?=x)") == nil,
                    "Unsupported regex syntax must yield nil instead of a wrong value")

        // User-defined variables: candidate lists and regex samples.
        let department = CustomQuickActionVariable(name: "科室", kind: .list, values: "内科\n外科, 急诊科，儿科")
        try require(department.isValid && department.candidates == ["内科", "外科", "急诊科", "儿科"],
                    "Candidate lists must split on newlines, ASCII and full-width commas")
        try require(["内科", "外科", "急诊科", "儿科"].contains(department.generate() ?? ""),
                    "A list variable must only ever produce one of its candidates")
        let order = CustomQuickActionVariable(name: "订单号", kind: .regex, pattern: "ZY-[0-9]{4}")
        try require(order.isValid, "A supported regex variable must be valid")
        try require((order.generate() ?? "").range(of: #"^ZY-\d{4}$"#, options: .regularExpression) != nil,
                    "A regex variable must produce a matching sample")
        try require(!CustomQuickActionVariable(name: "坏 名字", kind: .list, values: "a").isValid,
                    "Variable names must stay a single placeholder token")
        try require(!CustomQuickActionVariable(name: "科室", kind: .list, values: "  ").isValid,
                    "A list variable without candidates must be rejected")
        try require(!CustomQuickActionVariable(name: "订单号", kind: .regex, pattern: "(?=x)").isValid,
                    "An unsupported regex must be rejected")
        let withDepartment = QuickActionTemplate.render("患者 ${姓名} 就诊于 ${科室}", variables: [department])
        try require(withDepartment.hasPrefix("患者 ") && withDepartment.contains(" 就诊于 ") &&
                    !withDepartment.contains("${"),
                    "Custom variables must render inside a template: \(withDepartment)")
        try require(department.candidates.contains { withDepartment.hasSuffix("就诊于 \($0)") },
                    "The rendered value must be one of the custom candidates")
        try require(QuickActionTemplate.unknownVariables(in: "${科室} ${未知}", variables: [department]) == ["未知"],
                    "Custom variables must not be reported as unknown")
        let encodedVariable = try JSONEncoder().encode([department, order])
        let decodedVariable = try JSONDecoder().decode([CustomQuickActionVariable].self, from: encodedVariable)
        try require(decodedVariable == [department, order], "Custom variables must survive JSON round trips")
        let partialVariable = try JSONDecoder().decode(
            [CustomQuickActionVariable].self,
            from: Data(#"[{"name":"科室","values":"内科"}]"#.utf8)
        )
        try require(partialVariable.count == 1 && partialVariable[0].kind == .list &&
                    partialVariable[0].pattern.isEmpty && partialVariable[0].isValid,
                    "Backups without kind or id must still decode")
        for variable in QuickActionVariable.all {
            let value = variable.generate()
            try require(!value.isEmpty, "Variable \(variable.name) must render a value")
        }
        let action = CustomQuickAction(title: " 测试账号 ", keyword: " TestUser ", template: " ${姓名} ")
        try require(action.isValid && action.normalizedTitle == "测试账号" &&
                    action.normalizedKeyword == "testuser" && action.normalizedTemplate == "${姓名}",
                    "Custom actions must normalize whitespace and keyword case")
        try require(!CustomQuickAction(title: "  ", keyword: "", template: "${姓名}").isValid,
                    "A custom action without a title must be rejected")
        let encoded = try JSONEncoder().encode([action])
        let decoded = try JSONDecoder().decode([CustomQuickAction].self, from: encoded)
        try require(decoded == [action], "Custom actions must survive JSON round trips")
        let partial = try JSONDecoder().decode(
            [CustomQuickAction].self,
            from: Data(#"[{"title":"仅标题","template":"${姓名}"}]"#.utf8)
        )
        try require(partial.count == 1 && partial[0].keyword.isEmpty && !partial[0].id.uuidString.isEmpty,
                    "Backups without keyword or id must still decode")

        let hexColor = try requireValue(LauncherColorPreview.parse("#0C6EF3"), "6-digit HEX must parse")
        try require(hexColor.hexString == "#0C6EF3" &&
                    hexColor.rgbString == "rgb(12, 110, 243)" &&
                    hexColor.hslString == "hsl(215, 91%, 50%)",
                    "HEX color must convert accurately to RGB and HSL")
        let shortHex = try requireValue(LauncherColorPreview.parse("#0cf"), "3-digit HEX must parse")
        try require(shortHex.hexString == "#00CCFF" && shortHex.rgbString == "rgb(0, 204, 255)",
                    "3-digit HEX shorthand must expand cleanly")
        let rgbaColor = try requireValue(LauncherColorPreview.parse("rgba(255, 87, 51, 0.5)"), "rgba() must parse")
        try require(rgbaColor.hexString == "#FF573380" && rgbaColor.rgbString == "rgba(255, 87, 51, 0.5)",
                    "Alpha channel must survive RGBA to HEX8 conversion")
        let hslColor = try requireValue(LauncherColorPreview.parse("hsl(215, 91%, 50%)"), "hsl() must parse")
        try require(abs(hslColor.red - 12) <= 2 && abs(hslColor.green - 110) <= 2 && abs(hslColor.blue - 243) <= 2,
                    "HSL input must round-trip back to RGB")
        for nonColor in ["xt 用户登录", "#12", "#GGGGGG", "rgb(300, 0, 0)", "https://example.com"] {
            try require(LauncherColorPreview.parse(nonColor) == nil, "Non-color query '\(nonColor)' must not match color helper")
        }

        let shanghai = TimeZone(identifier: "Asia/Shanghai")!
        let secTS = try requireValue(LauncherTimestampPreview.parse("1700000000", timeZone: shanghai),
                                     "10-digit Unix timestamp must parse")
        try require(secTS.localDateTime == "2023-11-15 06:13:20" &&
                    secTS.iso8601UTC == "2023-11-14T22:13:20Z" &&
                    secTS.unixMilliseconds == "1700000000000",
                    "10-digit timestamp must decode to local time, UTC, and ms")
        let msTS = try requireValue(LauncherTimestampPreview.parse("1700000000000", timeZone: shanghai),
                                    "13-digit Unix timestamp must parse")
        try require(msTS.unixSeconds == "1700000000" && msTS.localDateTime == secTS.localDateTime,
                    "13-digit timestamp must decode identically to seconds")
        for nonTS in ["13800138000", "6222021234567890", "440106199001011234", "url"] {
            try require(LauncherTimestampPreview.parse(nonTS) == nil,
                        "Phone/bank/ID numbers ('\(nonTS)') must not be mistaken for Unix timestamps")
        }
    }

    static func draftCancellationDismissesWindows() async throws {
        let suite = "NookBox.DraftCancellationChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        defaults.set(false, forKey: "autoTranslate")
        defaults.set(true, forKey: "keepHistory")

        for mode: AppModel.EditorMode in [.annotation, .recognition, .text] {
            for useEscape in [false, true] {
                let model = AppModel(historyDirectory: folder, preferences: defaults)
                model.acceptImage(sample(), title: "Unconfirmed screenshot")
                model.editorMode = mode
                var editorVisible = true
                var overlayVisible = true
                var dismissedBeforeReset = true
                var reopenedWindows = 0
                model.hideEditor = { [unowned model] in
                    editorVisible = false
                    dismissedBeforeReset = dismissedBeforeReset && model.image != nil
                }
                model.closeCaptureOverlay = { [unowned model] in
                    overlayVisible = false
                    dismissedBeforeReset = dismissedBeforeReset && model.image != nil
                }
                model.showEditor = { reopenedWindows += 1 }
                model.showWorkspace = { reopenedWindows += 1 }

                if useEscape { model.closeEditor() }
                else { model.discardDraft() }

                try require(!editorVisible && !overlayVisible,
                            "Cancel and Esc must dismiss both editor windows, including text mode")
                try require(dismissedBeforeReset,
                            "Dismiss windows before clearing the screenshot so translation UI cannot flash")
                try require(reopenedWindows == 0 && model.editorMode == .annotation,
                            "Cancel must not open another workspace or switch to text translation")
                try require(model.image == nil && model.draftImage == nil && model.sourceText.isEmpty &&
                            model.translatedText.isEmpty && model.translationJob == nil && !model.isBusy,
                            "Cancel must clear the entire draft")
                let saved = try model.store!.load()
                try require(model.records.isEmpty && saved.isEmpty,
                            "A canceled screenshot must not be saved to history")
            }
        }
    }

    static func textTranslationRequiresExplicitEntry() async throws {
        let suite = "NookBox.TextEntryChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        defaults.set(false, forKey: "autoTranslate")
        let model = AppModel(historyDirectory: folder, preferences: defaults)
        try require(model.image == nil && model.editorMode == .annotation,
                    "An empty model must not implicitly select text translation")
        var opened = 0
        model.showEditor = { opened += 1 }
        model.newText()
        try require(opened == 1 && model.image == nil && model.editorMode == .text,
                    "New text must explicitly open text translation")
        model.acceptImage(sample(), title: "Screenshot")
        try require(model.editorMode == .annotation, "A new screenshot must return to image editing")
        model.startTextTranslation()
        try require(model.image == nil && model.draftImage == nil && model.editorMode == .text,
                    "The translation menu must open text mode without retaining a screenshot draft")
    }

    static func recordingDimensions() async throws {
        let size = RecordingExport.videoSize(CGSize(width: 5119, height: 2879))
        try require(size.width <= 2560 && Int(size.width) % 2 == 0 && Int(size.height) % 2 == 0,
                    "H.264 output must use bounded, even pixel dimensions")
        let small = RecordingExport.videoSize(CGSize(width: 3, height: 5))
        try require(small.width == 2 && small.height == 4, "Small valid regions must remain encodable")
    }

    static func recordingDraftRecovery() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("source.mp4")
        let bytes = Data("recording fixture".utf8)
        try bytes.write(to: source)
        let store = RecordingDraftStore(directory: folder.appendingPathComponent("Pending"))
        let saved = try store.preserve(source, format: .gif)
        let second = try store.preserve(source, format: .gif)
        let third = try store.preserve(source, format: .video)
        try require(Set(store.loadAll().map { $0.url.resolvingSymlinksInPath() }) == Set([saved, second, third].map { $0.resolvingSymlinksInPath() }),
                    "New MP4 and GIF recordings must preserve every unsaved draft")
        try FileManager.default.removeItem(at: source)
        let reopened = RecordingDraftStore(directory: store.directory)
        let drafts = reopened.loadAll()
        try require(!drafts.isEmpty && drafts.contains(where: { $0.url.resolvingSymlinksInPath() == saved.resolvingSymlinksInPath() && $0.format == .gif }),
                    "Cancelled saves must remain available after relaunch")
        let recoveredBytes = try Data(contentsOf: saved)
        try require(recoveredBytes == bytes, "Recovered recording must retain its contents")
        try store.removeExported(saved)
        try require(Set(store.loadAll().map { $0.url.resolvingSymlinksInPath() }) == Set([second, third].map { $0.resolvingSymlinksInPath() }), "Successful export must clear only its own pending draft")
    }

    static func draftCommitIsTransactional() async throws {
        let suite = "NookBox.ConfirmationChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        defaults.set(true, forKey: "keepHistory")
        let model = AppModel(historyDirectory: folder, preferences: defaults)
        var copied = 0
        var pinned = 0
        var copiedImage: NSImage?
        var pinnedImage: NSImage?
        var pinnedRect: CGRect?
        var pinSawActiveDraft = false
        model.publishImage = { copied += 1; copiedImage = $0 }
        model.pinImage = { image, rect in
            pinned += 1
            pinnedImage = image
            pinnedRect = rect
            pinSawActiveDraft = model.draftImage != nil
        }
        model.acceptImage(sample(), title: "Existing")
        model.sourceText = "Original history"
        model.confirmDraft()
        let original = try model.store!.load()
        model.acceptImage(sample(), title: "Draft")
        model.sourceEdited("Unconfirmed text")
        let mark = Mark(tool: .text, points: [UnitPoint(x: 0.1, y: 0.1)], colorHex: "111111", text: "Draft mark")
        model.addMark(mark)
        let unchanged = try model.store!.load()
        try require(unchanged.count == 1 && unchanged.first?.text == "Original history",
                    "Draft recognition and marks must not mutate the previously selected history record")
        model.exportImage()
        model.requestPin()
        try require(copied == 1 && pinned == 1 && model.draftImage == nil && !pinSawActiveDraft && pinnedRect == nil &&
                    pinnedImage?.pngData == ImageRenderer.render(sample(), marks: [mark]).pngData,
                    "Pin must dismiss the draft first, then immediately publish the annotated image without copying it")
        let pinnedHistory = try model.store!.load()
        try require(pinnedHistory.count == original.count &&
                    pinnedHistory.first?.text == original.first?.text,
                    "Pinning directly must not add or overwrite a PNG/history record")
        model.acceptImage(sample(), title: "Cancelled")
        model.discardDraft()
        try require(copied == 1 && pinned == 1,
                    "Cancel must not copy or pin a discarded draft")
        let cancelled = try model.store!.load()
        try require(cancelled.count == original.count && cancelled.first?.text == original.first?.text,
                    "Cancel must not add or overwrite a PNG/history record")
        model.acceptImage(sample(), title: "Confirmed")
        model.sourceText = "Confirmed text"
        model.translatedText = "Confirmed translation"
        model.addMark(mark)
        var closed = false
        model.closeCaptureOverlay = { closed = true }
        model.confirmDraft()
        let saved = try model.store!.load()
        try require(closed && model.draftImage == nil && saved.count == 2 &&
                    saved.first?.text == "Confirmed text" && saved.first?.translation == "Confirmed translation" &&
                    saved.first?.marks == [mark], "Confirmation must commit all draft content once, then close the editor")
        try require(copied == 2 && pinned == 1 &&
                    copiedImage?.pngData == ImageRenderer.render(sample(), marks: [mark]).pngData,
                    "Checkmark must copy the fully annotated image by default")
        model.requestPin()
        try require(pinned == 2 && pinnedRect == nil,
                    "Pin must be available immediately for an already confirmed image")
        model.confirmDraft()
        try require(model.records.count == 2 && copied == 2, "Repeated confirmation must not duplicate history or clipboard writes")
        model.keepHistory = false
        model.acceptImage(sample(), title: "Clipboard only")
        model.confirmDraft()
        try require(copied == 3 && model.draftImage == nil && model.records.count == 2,
                    "History disabled must still copy immediately without a save dialog")
        let region = CGRect(x: 100, y: 150, width: 300, height: 200)
        model.acceptImage(sample(), title: "Pinned region", inlineRect: region)
        model.requestPin()
        try require(pinned == 3 && pinnedRect == region && model.draftImage == nil && copied == 3,
                    "Pinning a screen selection must place the pin over the captured area without copying it")
        var recordingRegion: CGRect?
        model.beginRecording = { _, selected in recordingRegion = selected }
        model.acceptImage(sample(), title: "Selected region", inlineRect: region)
        model.record(.gif)
        try require(recordingRegion == region && model.draftImage == nil && copied == 3,
                    "Recording must reuse the edited selection without saving the image or selecting again")
        var scrollingRegion: CGRect?
        model.beginScrollCapture = { _, selected in scrollingRegion = selected }
        model.acceptImage(sample(), title: "Scrolling region", inlineRect: region)
        model.captureScrolling(.manual)
        try require(scrollingRegion == region && copied == 3, "Long capture must receive the existing selection")
    }

    static func recordingConfirmation() async throws {
        for format in RecordingFormat.allCases {
            let session = RecordingSession(format: format)
            try require(!session.requestConfirmation() && session.begin(), "Selecting a region alone cannot save a recording")
            session.didStart()
            try require(session.stop() && !session.confirmRequested, "Stopping must enter preview without confirmation")
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("draft.mp4")
            session.didFinish(url)
            try require(session.phase == .review && session.movieURL == url && !session.confirmRequested,
                        "A finished MP4/GIF must remain an unconfirmed draft")
            session.cancel()
            session.didFinish(url)
            try require(session.cancelled && session.movieURL == nil && !session.requestConfirmation(),
                        "Cancel must invalidate late finish callbacks and prevent persistence")
            let confirmed = RecordingSession(format: format)
            _ = confirmed.begin()
            confirmed.didStart()
            try require(confirmed.requestConfirmation() && confirmed.stop(), "Checkmark while recording must request save then stop")
            confirmed.didFinish(url)
            try require(confirmed.beginCopy() && !confirmed.requestConfirmation(), "Copying must be a single confirmed transaction")
            confirmed.didCommit()
            try require(confirmed.phase == .confirmed, "Only a confirmed finished movie can be committed")
            let paused = RecordingSession(format: format)
            _ = paused.begin(); paused.didStart()
            try require(paused.pause() && !paused.requestConfirmation(), "Wait for a pause to finalize before confirmation")
            paused.didPause()
            try require(paused.phase == .paused && paused.resume(), "A paused recording must resume the same draft")
            paused.didStart()
            _ = paused.pause(); paused.didPause()
            try require(paused.requestConfirmation() && paused.stop(), "Confirming while paused must finalize and copy")
            paused.didFinish(url)
            try require(paused.beginCopy(), "A paused recording must use the same confirmation transaction")
            paused.cancel(); paused.didPause(); paused.didFinish(url)
            try require(paused.cancelled && paused.movieURL == nil && !paused.resume(), "Late pause callbacks must not revive cancellation")
        }
    }

    static func screenSelectionGeometry() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let secondary = CGRect(x: -800, y: -100, width: 800, height: 600)
        let window = CaptureSelectionGeometry.windowRect(CGRect(x: -750, y: 350, width: 400, height: 300),
            primaryTop: 700, screenFrame: secondary)
        try require(window == CGRect(x: 50, y: 150, width: 400, height: 300),
                    "Window snapping must convert global CG coordinates on offset displays")
        let initial = CGRect(x: 100, y: 150, width: 300, height: 200)
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: initial.midX, y: initial.maxY + 6),
                in: initial
            ) == .top,
            "Any point along the top edge must start a resize"
        )
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: initial.minX + 4, y: initial.minY + 5),
                in: initial
            ) == .bottomLeft,
            "The inside corner band must also be draggable"
        )
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: initial.maxX - 5, y: initial.midY),
                in: initial
            ) == .right,
            "Any point along the right edge must start a resize"
        )
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: initial.midX, y: initial.minY + 3),
                in: initial
            ) == .bottom,
            "Any point along the bottom edge must start a resize"
        )
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: initial.maxX - 3, y: initial.maxY - 4),
                in: initial
            ) == .topRight,
            "Every selection corner must start a two-axis resize"
        )
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: initial.midX, y: initial.midY),
                in: initial
            ) == nil,
            "The selection centre must remain available for moving or annotating"
        )
        let resized = CaptureSelectionGeometry.resized(initial, handle: .topLeft,
            delta: CGSize(width: -40, height: 50), bounds: bounds)
        try require(resized == CGRect(x: 60, y: 150, width: 340, height: 250), "Resize must retain the opposite corner in screen coordinates")
        let crossed = CaptureSelectionGeometry.resized(initial, handle: .left,
            delta: CGSize(width: 1000, height: 0), bounds: bounds)
        try require(crossed.width == 8 && crossed.maxX == initial.maxX, "Crossing a handle must keep a valid crop")
        let moved = CaptureSelectionGeometry.clamped(initial.offsetBy(dx: 1000, dy: -1000), to: bounds)
        try require(bounds.contains(moved) && moved.size == initial.size, "Moving must preserve size and remain on the original display")
        let barSize = CGSize(width: 600, height: 46)
        let below = CaptureSelectionGeometry.toolbarFrame(selection: initial, size: barSize, visible: bounds)
        try require(abs(below.maxY - (initial.minY - 10)) < 0.01 && bounds.contains(below),
                    "Toolbar must default to a 10pt gap below the selection")
        let low = CGRect(x: 800, y: 0, width: 100, height: 80)
        let above = CaptureSelectionGeometry.toolbarFrame(selection: low, size: barSize, visible: bounds)
        try require(above.minY == low.maxY + 10 && bounds.contains(above),
                    "A bottom-edge crop must attach above with the same 10pt gap")
        let tall = CGRect(x: 280, y: 0, width: 180, height: 700)
        let side = CaptureSelectionGeometry.toolbarFrame(
            selection: tall, size: CGSize(width: 220, height: 46), visible: bounds)
        try require(side.minX == tall.maxX + 10 && bounds.contains(side),
                    "A full-height selection must attach to the nearest horizontal edge")

        let pinned = PinnedWindowGeometry.resizedContentSize(
            current: CGSize(width: 400, height: 200), imageAspectRatio: 0.5,
            scale: 1.25, chromeHeight: 28, visibleFrameSize: CGSize(width: 1000, height: 700))
        try require(pinned == CGSize(width: 500, height: 250),
                    "Pinned image zoom must scale both dimensions proportionally")
        let pinnedMaximum = PinnedWindowGeometry.resizedContentSize(
            current: pinned, imageAspectRatio: 0.5, scale: 10,
            chromeHeight: 28, visibleFrameSize: CGSize(width: 1000, height: 700))
        try require(pinnedMaximum.width * 0.5 + 28 <= 700 * 0.92 &&
                    pinnedMaximum.width <= 1000 * 0.92,
                    "Pinned image zoom must remain inside the visible screen")
        let pinnedFrame = PinnedWindowGeometry.anchoredFrame(
            currentFrame: CGRect(x: 300, y: 250, width: 400, height: 228),
            currentContentSize: CGSize(width: 400, height: 200),
            targetContentSize: CGSize(width: 500, height: 250),
            anchorInContent: CGPoint(x: 100, y: 50), chromeHeight: 28, visibleFrame: bounds)
        try require(abs(pinnedFrame.minX - 275) < 0.01 && abs(pinnedFrame.minY - 237.5) < 0.01 &&
                    bounds.contains(pinnedFrame),
                    "Pinned image zoom must keep the point under the pointer stable")

        let pinControls = [CGRect(x: 362, y: 162, width: 28, height: 28),
                           CGRect(x: 266, y: 122, width: 124, height: 34)]
        try require(!PinnedWindowGeometry.shouldCloseOnClick(
            clickCount: 1, modifiers: [], point: CGPoint(x: 120, y: 90), protectedRects: pinControls
        ), "Single-clicking a pinned image must not close it")
        try require(PinnedWindowGeometry.shouldCloseOnClick(
            clickCount: 2, modifiers: [], point: CGPoint(x: 120, y: 90), protectedRects: pinControls
        ), "Double-clicking the pinned image body must close it")
        try require(!PinnedWindowGeometry.shouldCloseOnClick(
            clickCount: 2, modifiers: [.control], point: CGPoint(x: 120, y: 90), protectedRects: pinControls
        ), "Control-clicking a pinned image must keep opening the context menu")
        try require(!PinnedWindowGeometry.shouldCloseOnClick(
            clickCount: 2, modifiers: [], point: CGPoint(x: 300, y: 136), protectedRects: pinControls
        ), "Double-clicking inside the opacity controls must not close the pinned image")
    }

    static func retinaCropAndMarkAnchors() async throws {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 4, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let red = NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1)
        let blue = NSColor(deviceRed: 0, green: 0, blue: 1, alpha: 1)
        for y in 0..<4 { for x in 0..<8 { bitmap.setColor(y < 2 ? red : blue, atX: x, y: y) } }
        let image = NSImage(cgImage: bitmap.cgImage!, size: CGSize(width: 4, height: 2))
        let crop = CaptureSelectionGeometry.crop(image, rect: CGRect(x: 0, y: 0, width: 2, height: 1), displaySize: image.size)!
        let pixels = NSBitmapImageRep(data: crop.pngData!)!
        try require(pixels.pixelsWide == 4 && pixels.pixelsHigh == 2, "Retina cropping must retain source pixel density")
        try require(pixels.colorAt(x: 0, y: 0)!.usingColorSpace(.deviceRGB)!.blueComponent > 0.9,
                    "AppKit bottom-left selections must crop the correct CG image rows")
        let old = CGRect(x: 10, y: 20, width: 100, height: 80), next = CGRect(x: 30, y: 30, width: 50, height: 40)
        let mark = Mark(tool: .text, points: [UnitPoint(x: 0.1, y: 0.2)], colorHex: "111111", text: "Anchor", fontSize: 0.1)
        let mapped = CaptureSelectionGeometry.remap(mark, from: old, to: next)
        let p = mapped.points[0]
        try require(abs(next.minX + p.x * next.width - (old.minX + 10)) < 0.001 &&
                    abs(next.maxY - p.y * next.height - (old.maxY - 16)) < 0.001,
                    "Changing crop bounds must preserve annotation screen anchors, including clipped marks")
        try require(p.x < 0 && mapped.fontSize == 0.2, "Clipped marks must remain recoverable and retain their absolute font size")
    }

    static func adjustedSelectionStaysDraft() async throws {
        let suite = "NookBox.SelectionChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        let model = AppModel(historyDirectory: folder, preferences: defaults)
        model.acceptImage(sample(), title: "Selected screen", inlineRect: CGRect(x: 0, y: 0, width: 200, height: 100))
        let mark = Mark(tool: .rectangle, points: [UnitPoint(x: 0.3, y: 0.3), UnitPoint(x: 0.7, y: 0.7)], colorHex: "E45F3C")
        model.addMark(mark)
        let adjusted = CGRect(x: 25, y: 20, width: 100, height: 60)
        model.updateCaptureRegion(sample(), rect: adjusted) { CaptureSelectionGeometry.remap($0,
            from: CGRect(x: 0, y: 0, width: 200, height: 100), to: adjusted) }
        try require(model.captureRect == adjusted && model.draftImage != nil && model.records.isEmpty,
                    "Moving and resizing must not confirm or write screenshot history")
        var usedRegion: CGRect?
        model.beginRecording = { _, rect in usedRegion = rect }
        model.record(.video)
        try require(usedRegion == adjusted && model.draftImage == nil && model.records.isEmpty,
                    "Recording must inherit the adjusted screen region without committing the screenshot")
    }

    static func textWindowsAndLanguageDefaults() async throws {
        let suite = "NookBox.TextWindowChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        let model = AppModel(historyDirectory: folder, preferences: defaults, recognizeImage: { _ in "Hello world" })
        var overlays = 0, editors = 0
        model.showCaptureOverlay = { _, _ in overlays += 1 }
        model.showEditor = { editors += 1 }
        model.acceptImage(sample(), title: "Translate", translate: true,
                          inlineRect: CGRect(x: 0, y: 0, width: 200, height: 100))
        try require(overlays == 0 && editors == 1 && model.editorMode == .text,
                    "Capture-and-translate must never display an image editor, including during OCR")
        try await Task.sleep(for: .milliseconds(50))
        try require(model.translationJob?.target == "zh-Hans", "English source must default to Chinese")
        model.cancelTranslation()
        model.sourceText = "这是用于测试语言自动识别的一段中文。"
        model.sourceLanguage = "auto"
        model.requestTranslation()
        try require(model.translationJob?.target == "en", "Chinese source must default to English")
        model.cancelTranslation()
        model.languageEdited(target: "ja")
        model.requestTranslation()
        try require(model.translationJob?.target == "ja", "An explicit target choice must be respected after detection")
        model.cancelTranslation()
        model.discardDraft()
        model.acceptImage(sample(), title: "OCR")
        model.recognizeInWindow()
        try require(model.editorMode == .recognition, "OCR must use the dedicated recognition window")
        model.closeEditor()
    }

    static func annotationToolkitAndLanguageSwap() async throws {
        let suite = "NookBox.AnnotationToolkitChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        let model = AppModel(historyDirectory: folder, preferences: defaults)
        model.acceptImage(sample(), title: "Toolkit")
        let ellipse = Mark(tool: .ellipse, points: [UnitPoint(x: 0.1, y: 0.1), UnitPoint(x: 0.4, y: 0.5)],
                           colorHex: "E45F3C", filled: true)
        let line = Mark(tool: .line, points: [UnitPoint(x: 0.6, y: 0.2), UnitPoint(x: 0.9, y: 0.2)],
                        colorHex: "347A64")
        let highlighter = Mark(tool: .highlighter,
                               points: [UnitPoint(x: 0.6, y: 0.6), UnitPoint(x: 0.9, y: 0.6)],
                               colorHex: "3975B7")
        let number = Mark(tool: .number, points: [UnitPoint(x: 0.5, y: 0.8)],
                          colorHex: "1C2723", filled: nil, text: "1", fontSize: nil)
        for mark in [ellipse, line, highlighter, number] { model.addMark(mark) }
        try require(model.marks.count == 4 && model.canUndo, "New annotation tools must enter the undo stack")
        func coloredPixelCount(_ mark: Mark, where predicate: (NSColor) -> Bool) -> Int {
            let bitmap = NSBitmapImageRep(data: ImageRenderer.render(sample(), marks: [mark]).pngData!)!
            var count = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), predicate(color) {
                        count += 1
                    }
                }
            }
            return count
        }
        let ellipsePixels = coloredPixelCount(ellipse) {
            $0.redComponent > 0.7 && $0.greenComponent < 0.6
        }
        let linePixels = coloredPixelCount(line) {
            $0.greenComponent > $0.redComponent + 0.1
        }
        let highlighterPixels = coloredPixelCount(highlighter) {
            $0.blueComponent > $0.redComponent + 0.1 && $0.greenComponent > 0.7
        }
        let numberPixels = coloredPixelCount(number) {
            $0.redComponent < 0.3 && $0.greenComponent < 0.3 && $0.blueComponent < 0.3
        }
        try require(ellipsePixels > 500, "Ellipse fill must paint the selected interior")
        try require(linePixels > 20 && highlighterPixels > 100 && numberPixels > 100,
                    "Line, highlighter and numbered marker must render onto the image " +
                    "(line=\(linePixels), highlighter=\(highlighterPixels), number=\(numberPixels))")
        model.undo()
        try require(model.marks.count == 3 && model.canRedo, "Undo must be reversible")
        model.redo()
        try require(model.marks.count == 4 && !model.canRedo, "Redo must restore the annotation")
        model.discardDraft()
        model.newText()
        model.sourceText = "Hello"
        model.sourceLanguage = "en"
        model.targetLanguage = "zh-Hans"
        model.swapTranslationLanguages()
        try require(model.sourceLanguage == "zh-Hans" && model.targetLanguage == "en" && model.translatedText.isEmpty,
                    "Language swap must reverse the current pair and clear stale translation")
        model.closeEditor()
        model.translateClipboardContent(image: nil, text: "A clipboard sentence for translation.")
        try require(model.editorMode == .text && model.sourceText == "A clipboard sentence for translation." &&
                    model.translationJob?.target == "zh-Hans",
                    "Clipboard translation failed: mode=\(model.editorMode) source=\(model.sourceText) " +
                    "target=\(model.translationJob?.target ?? "nil") busy=\(model.isBusy)")
        model.cancelTranslation()
    }

    static func movieAndGIF() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = folder.appendingPathComponent("test.mp4")
        let writer = try AVAssetWriter(outputURL: movie, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 48
        ])
        writer.add(input)
        try require(writer.startWriting(), "Start video encoder: \(writer.error?.localizedDescription ?? "")")
        writer.startSession(atSourceTime: .zero)
        let deadline = Date().addingTimeInterval(20)
        for frame in 0..<12 {
            while !input.isReadyForMoreMediaData {
                if Date() > deadline { throw FeatureFailure(message: "Video encoder timed out") }
                try await Task.sleep(for: .milliseconds(5))
            }
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 64, 48, kCVPixelFormatType_32ARGB, nil, &buffer)
            guard let buffer else { throw FeatureFailure(message: "Could not allocate video frame") }
            CVPixelBufferLockBaseAddress(buffer, [])
            let data = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            for y in 0..<48 {
                for x in 0..<64 {
                    let p = y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
                    data[p] = 255; data[p + 1] = UInt8(frame * 20); data[p + 2] = UInt8(x * 3); data[p + 3] = 40
                }
            }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            try require(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(frame), timescale: 10)), "Append video frame")
        }
        input.markAsFinished()
        await writer.finishWriting()
        try require(writer.status == .completed, "Video must finalize successfully")
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration)
        try require(duration.seconds > 1, "MP4 must have a playable duration")
        let gif = folder.appendingPathComponent("test.gif")
        try await RecordingExport.gif(from: movie, to: gif)
        guard let source = CGImageSourceCreateWithURL(gif as CFURL, nil) else { throw FeatureFailure(message: "GIF must be readable") }
        let count = CGImageSourceGetCount(source)
        try require(count >= 10, "GIF must contain animation frames")
        let first = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        let last = CGImageSourceCreateImageAtIndex(source, count - 1, nil)!
        try require(first.width == 64 && first.height == 48, "GIF must preserve capture aspect ratio")
        let firstColor = NSBitmapImageRep(cgImage: first).colorAt(x: 10, y: 10)!.usingColorSpace(.deviceRGB)!
        let lastColor = NSBitmapImageRep(cgImage: last).colorAt(x: 10, y: 10)!.usingColorSpace(.deviceRGB)!
        try require(abs(firstColor.redComponent - lastColor.redComponent) > 0.3, "GIF must animate changing video content")
        let joined = folder.appendingPathComponent("resumed.mp4")
        try await RecordingExport.concatenate([movie, movie], to: joined)
        let joinedDuration = try await AVURLAsset(url: joined).load(.duration)
        try require(abs(joinedDuration.seconds - duration.seconds * 2) < 0.15,
                    "Resumed segments must join into one playable timeline with no pause interval")
        let resumedGIF = folder.appendingPathComponent("resumed.gif")
        try await RecordingExport.gif(from: joined, to: resumedGIF)
        let resumedSource = CGImageSourceCreateWithURL(resumedGIF as CFURL, nil)!
        try require(CGImageSourceGetCount(resumedSource) >= count * 2 - 1,
                    "GIF conversion must include every resumed segment")
    }

    static func imageTranslationLayoutAndPlan() async throws {
        let size = CGSize(width: 1000, height: 500)
        func block(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) -> OCRTextBlock {
            OCRTextBlock(text: text, box: CGRect(x: x / size.width, y: y / size.height,
                                                 width: width / size.width, height: 20 / size.height))
        }
        let segments = ImageTextLayout.segments(from: [
            block("the next line of the paragraph.", 40, 414, 420),
            block("This is a long sentence that wraps onto", 40, 440, 600),
            block("Check for updates", 700, 440, 150),
            block("Download automatically", 700, 414, 190),
            block("• First item that is long enough to wrap", 40, 300, 600),
            block("• Second item", 40, 274, 200),
            block("Name", 40, 200, 80),
            block("Status", 500, 200, 100),
            block("这是一个很长的中文句子需要换行显示在", 40, 120, 380),
            block("下一行继续。", 40, 94, 120),
            block("   ", 40, 20, 100)
        ], imageSize: size)
        try require(segments.map(\.text) == [
            "This is a long sentence that wraps onto the next line of the paragraph.",
            "Check for updates", "Download automatically",
            "• First item that is long enough to wrap", "• Second item",
            "Name", "Status",
            "这是一个很长的中文句子需要换行显示在下一行继续。"
        ], "Wrapped lines must join while labels, list items and columns stay apart: \(segments.map(\.text))")
        try require(segments[0].lines.count == 2 && abs(segments[0].bounds.minY - 414) < 0.01 &&
                    abs(segments[0].bounds.maxX - 640) < 0.01 && !segments[0].centered,
                    "A paragraph must cover every one of its lines")
        let centered = ImageTextLayout.segments(from: [
            block("A centered title that is long enough", 200, 440, 600),
            block("and its second line", 350, 414, 300)
        ], imageSize: size)
        try require(centered.count == 1 && centered[0].centered,
                    "Centered wrapped lines must stay one centered paragraph")
        try require(ImageTextLayout.joined(["inter-", "national", "trade"]) == "international trade" &&
                    ImageTextLayout.startsListItem("1. Item") && ImageTextLayout.startsListItem("(2) Item") &&
                    !ImageTextLayout.startsListItem("3.14 is pi") && !ImageTextLayout.startsListItem("Apple"),
                    "Hyphenated words must rejoin, and only real list markers start an item")

        func plainSegments(_ texts: [String]) -> [ImageTextSegment] {
            texts.map { ImageTextSegment(text: $0, lines: [CGRect(x: 0, y: 0, width: 200, height: 20)]) }
        }
        let toChinese = ImageTranslationPlanner.plan(
            plainSegments(["Check for updates automatically", "Download in the background", "Settings"]),
            preferredTarget: "zh-Hans")
        try require(toChinese.target == "zh-Hans" &&
                    toChinese.groups == [ImageTranslationGroup(source: "en", indices: [0, 1, 2])],
                    "English must go to the preferred language: \(toChinese)")
        let toEnglish = ImageTranslationPlanner.plan(plainSegments(["检查更新", "自动下载更新", "设置"]),
                                                     preferredTarget: "zh-Hans")
        try require(toEnglish.target == "en" && toEnglish.groups.map(\.indices) == [[0, 1, 2]] &&
                    toEnglish.groups.first?.source.hasPrefix("zh") == true,
                    "Chinese must go to English: \(toEnglish)")
        let partial = ImageTranslationPlanner.plan(
            plainSegments(["Check for updates automatically", "检查更新", "2026-12-07 42%"]), preferredTarget: "zh-Hans")
        try require(partial.target == "zh-Hans" &&
                    partial.groups == [ImageTranslationGroup(source: "en", indices: [0])],
                    "Text already in the target language and numbers must stay as they are: \(partial)")
        try require(ImageTranslationPlanner.plan(plainSegments(["2026-12-07", "42%"]), preferredTarget: "zh-Hans").isEmpty,
                    "An image with only numbers has nothing to translate")
        try require(ImageTranslationPlanner.script(of: "設定を開く") == .kana &&
                    ImageTranslationPlanner.script(of: "설정") == .hangul &&
                    ImageTranslationPlanner.script(of: "42%") == nil,
                    "Kana, Hangul and digits must be told apart")
    }

    static func imageTranslationAIBatches() async throws {
        let items = [ImageTranslationItem(index: 3, text: "Hello\nworld"), ImageTranslationItem(index: 7, text: "Menu")]
        try require(ImageTranslationAI.prompt(items) == "[[1]] Hello world\n[[2]] Menu",
                    "Segments must be numbered in order, one line each")
        let parsed = ImageTranslationAI.parse("[[1]] 你好 世界\n[[2]]: 菜单\n续行\n\n[[ 3 ]] 好")
        try require(parsed == [1: "你好 世界", 2: "菜单 续行", 3: "好"],
                    "Markers, stray punctuation and wrapped answers must parse: \(parsed)")
        let many = (0..<45).map { ImageTranslationItem(index: $0, text: "Item \($0)") }
        let long = (0..<3).map { ImageTranslationItem(index: $0, text: String(repeating: "a", count: 1_000)) }
        try require(ImageTranslationAI.chunks(many).map(\.count) == [40, 5] &&
                    ImageTranslationAI.chunks(long).map(\.count) == [1, 1, 1],
                    "Requests must stay within the item and character limits")

        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [MockAIURLProtocol.self]
        var bodies: [String] = []
        MockAIURLProtocol.handler = { request in
            bodies.append(String(data: requestBodyData(request), encoding: .utf8) ?? "")
            // The first answer drops segment 2, so it is asked for on its own.
            let content = bodies.count == 1 ? "[[1]] 检查更新\n[[3]] 菜单" : "自动下载"
            let data = try! JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["role": "assistant", "content": content]]]
            ])
            return (200, data)
        }
        defer { MockAIURLProtocol.handler = nil }
        let output = try await ImageTranslationAI.translate(
            [ImageTranslationItem(index: 0, text: "Check for updates"),
             ImageTranslationItem(index: 1, text: "Download automatically"),
             ImageTranslationItem(index: 4, text: "Menu")],
            source: "en", target: "zh-Hans",
            configuration: AITranslationConfiguration(baseURL: "https://api.example.com/v1", model: "test-model",
                                                       instructions: "Keep product names"),
            apiKey: "test-key", service: AITranslationService(session: URLSession(configuration: sessionConfiguration)))
        try require(output.translations == [0: "检查更新", 1: "自动下载", 4: "菜单"] && output.api == .openAIChat,
                    "Every segment must come back under its own index: \(output.translations)")
        try require(bodies.count == 2 && bodies[0].contains("[[1]] Check for updates") &&
                    bodies[0].contains("[[3]] Menu") && bodies[0].contains("numbered segments") &&
                    bodies[0].contains("Keep product names"),
                    "One request must carry the markers, the batch rules and the user's instructions")
        try require(!bodies[1].contains("[[") && bodies[1].contains("Download automatically"),
                    "A dropped segment must be asked for on its own, without markers")
    }

    static func imageTranslationRendererPixels() async throws {
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        let light = translationFixture(background: white, ink: CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        let lightColors = try requireValue(
            ImageTranslationRenderer.colors(in: light.text.insetBy(dx: -3, dy: -3), of: light.image),
            "Colours must be sampled")
        try require(lightColors.background.luminance > 0.95 && lightColors.text.luminance < 0.05,
                    "A light screenshot must get a light cover and dark ink")
        let dark = translationFixture(background: CGColor(red: 0.12, green: 0.12, blue: 0.13, alpha: 1), ink: white)
        let darkColors = try requireValue(
            ImageTranslationRenderer.colors(in: dark.text.insetBy(dx: -3, dy: -3), of: dark.image),
            "Colours must be sampled")
        try require(darkColors.background.luminance < 0.05 && darkColors.text.luminance > 0.8,
                    "A dark screenshot must get a dark cover and light ink")

        let segment = ImageTextSegment(text: "Hello world", lines: [light.text])
        let output = try requireValue(ImageTranslationRenderer.render(
            light.image, patches: [ImageTranslationPatch(segment: segment, translation: "你好世界")],
            language: "zh-Hans"), "The translation must render")
        try require(output.width == light.image.width && output.height == light.image.height,
                    "Rendering must keep the pixel size")
        let before = rgbaBytes(light.image), after = rgbaBytes(output)
        let width = output.width, height = output.height
        let nearby = light.text.insetBy(dx: -8, dy: -8)
        var changedElsewhere = 0, changedInText = 0, inkInText = 0, lightInText = 0, textPixels = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = ((height - 1 - y) * width + x) * 4
                let changed = before[offset..<offset + 4] != after[offset..<offset + 4]
                let point = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)
                guard nearby.contains(point) else {
                    if changed { changedElsewhere += 1 }
                    continue
                }
                guard light.text.contains(point) else { continue }
                textPixels += 1
                if changed { changedInText += 1 }
                let sum = Int(after[offset]) + Int(after[offset + 1]) + Int(after[offset + 2])
                if sum < 200 { inkInText += 1 }
                if sum > 720 { lightInText += 1 }
            }
        }
        let squareOffset = ((height - 1 - Int(light.square.midY)) * width + Int(light.square.midX)) * 4
        let squareColor = after[squareOffset..<squareOffset + 3].map(Int.init)
        try require(changedElsewhere == 0 && squareColor[0] > 200 && squareColor[1] < 80 && squareColor[2] < 80,
                    "Pixels away from the text, such as the red square, must not change (\(changedElsewhere))")
        try require(changedInText > 20 && inkInText > 10 && lightInText * 2 > textPixels,
                    "The original words must be covered with the background and the translation drawn in ink")
        let untouched = try requireValue(ImageTranslationRenderer.render(light.image, patches: [], language: "en"),
                                         "An image without patches must still render")
        try require(rgbaBytes(untouched) == before, "Rendering without patches must not change any pixel")
    }

    static func imageTranslationInkMetrics() async throws {
        // The size comes from the glyphs, however tightly or loosely Vision boxed them.
        let hello = translationFixture(background: CGColor(red: 1, green: 1, blue: 1, alpha: 1),
                                       ink: CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        let boxes = [
            hello.text,
            CGRect(x: hello.text.minX - 3, y: hello.text.minY - 6,
                   width: hello.text.width + 6, height: hello.text.height + 16),
            hello.text.insetBy(dx: 1, dy: 2)
        ]
        var ems: [CGFloat] = []
        for box in boxes {
            let line = try requireValue(ImageTranslationRenderer.inkLine(box, text: "Hello world", of: hello.image),
                                        "The glyphs must be found from the box \(box)")
            ems.append(line.em)
            try require(abs(line.ink.minX - hello.text.minX) <= 2 && abs(line.ink.maxX - hello.text.maxX) <= 2
                        && abs(line.ink.minY - hello.text.minY) <= 2 && abs(line.ink.maxY - hello.text.maxY) <= 2,
                        "The cover must hug the glyphs: \(line.ink) for glyphs \(hello.text)")
            try require(!line.bold, "Regular Helvetica must not be read as bold")
        }
        try require(ems.allSatisfy { abs($0 - 22) <= 2.5 } && (ems.max() ?? 0) - (ems.min() ?? 0) <= 1.5,
                    "22 px text must measure about 22 px however it is boxed: \(ems)")

        // Weight: regular and bold Helvetica.
        let regular = CTFontCreateWithName("Helvetica" as CFString, 24, nil)
        let bold = CTFontCreateCopyWithSymbolicTraits(regular, 24, nil, .traitBold, .traitBold) ?? regular
        try require(CTFontGetSymbolicTraits(bold).contains(.traitBold), "The fixture needs a bold Helvetica")
        let weights = inkFixture(width: 320, height: 140, lines: [
            ("Ocean lookout", regular, CGPoint(x: 20, y: 90)),
            ("Ocean lookout", bold, CGPoint(x: 20, y: 30))
        ])
        let measured = try weights.glyphs.map { glyphs in
            try requireValue(ImageTranslationRenderer.inkLine(glyphs.insetBy(dx: -3, dy: -4), text: "Ocean lookout",
                                                              of: weights.image), "Each weight must be measured")
        }
        try require(!measured[0].bold && measured[1].bold,
                    "Bold text must be told from regular text: \(measured.map(\.bold))")
        try require(measured.allSatisfy { abs($0.em - 24) <= 2.5 }, "24 px text must measure about 24 px: \(measured.map(\.em))")

        // CJK characters reach from below the baseline to near the top of the em.
        let cjkFont = CTFontCreateUIFontForLanguage(.system, 30, "zh-Hans" as CFString) ?? regular
        let cjk = inkFixture(width: 240, height: 90, lines: [("海洋瞭望", cjkFont, CGPoint(x: 20, y: 30))])
        let cjkLine = try requireValue(ImageTranslationRenderer.inkLine(cjk.glyphs[0].insetBy(dx: -3, dy: -4),
                                                                        text: "海洋瞭望", of: cjk.image),
                                       "Chinese text must be measured")
        try require(cjkLine.wide && abs(cjkLine.em - 30) <= 3, "30 px Chinese text must measure about 30 px: \(cjkLine.em)")

        // A red frame around the words stays, even where Vision's box overlaps it.
        let red = CGColor(red: 0.85, green: 0.25, blue: 0.18, alpha: 1)
        let frame = CGRect(x: 24, y: 40, width: 260, height: 40)
        let framed = inkFixture(width: 320, height: 120, lines: [("Ocean lookout", regular, CGPoint(x: 32, y: 52))],
                                strokes: [(frame, red)])
        let words = framed.glyphs[0]
        let looseBox = CGRect(x: words.minX - 4, y: 38, width: words.width + 8, height: words.maxY + 3 - 38)
        let framedOutput = try requireValue(ImageTranslationRenderer.render(
            framed.image, patches: [ImageTranslationPatch(
                segment: ImageTextSegment(text: "Ocean lookout", lines: [looseBox], lineTexts: ["Ocean lookout"]),
                translation: "海洋瞭望")], language: "zh-Hans"), "The framed label must render")
        let framedBefore = rgbaBytes(framed.image), framedAfter = rgbaBytes(framedOutput)
        var borderPixels = 0, changedBorder = 0, changed = 0
        for offset in stride(from: 0, to: framedBefore.count, by: 4) {
            if framedBefore[offset..<offset + 4] != framedAfter[offset..<offset + 4] { changed += 1 }
            guard framedBefore[offset] > 150, framedBefore[offset + 1] < 150, framedBefore[offset + 2] < 130 else { continue }
            borderPixels += 1
            if framedBefore[offset..<offset + 4] != framedAfter[offset..<offset + 4] { changedBorder += 1 }
        }
        try require(borderPixels > 500 && changedBorder == 0 && changed > 200,
                    "Only the words may change, never the frame (\(changedBorder) of \(borderPixels) frame pixels changed)")

        // A label centred in a button stays centred; a left-aligned one keeps its left edge.
        let labelFont = CTFontCreateWithName("Helvetica" as CFString, 20, nil)
        let button = CGRect(x: 80, y: 30, width: 160, height: 44)
        let cancel = glyphBounds("Cancel", font: labelFont)
        let buttonImage = inkFixture(width: 320, height: 110, lines: [
            ("Cancel", labelFont, CGPoint(x: (button.midX - cancel.midX).rounded(), y: (button.midY - cancel.midY).rounded()))
        ], strokes: [(button, CGColor(red: 0.55, green: 0.58, blue: 0.62, alpha: 1))])
        let settings = inkFixture(width: 320, height: 100, lines: [("Settings", labelFont, CGPoint(x: 40, y: 40))])
        for (fixture, original, translation, centered) in [(buttonImage, "Cancel", "取消", true),
                                                           (settings, "Settings", "设置", false)] {
            let glyphs = fixture.glyphs[0]
            let output = try requireValue(ImageTranslationRenderer.render(
                fixture.image, patches: [ImageTranslationPatch(
                    segment: ImageTextSegment(text: original, lines: [glyphs.insetBy(dx: -3, dy: -4)],
                                              lineTexts: [original]),
                    translation: translation)], language: "zh-Hans"), "\(original) must render")
            let region = centered ? button.insetBy(dx: 4, dy: 4) : glyphs.insetBy(dx: -30, dy: -12)
            let before = try requireValue(darkBounds(fixture.image, in: region), "\(original) must be drawn")
            let after = try requireValue(darkBounds(output, in: region), "\(translation) must be drawn")
            if centered {
                try require(abs(after.midX - before.midX) <= 3 && abs(after.midY - before.midY) <= 3,
                            "A centred label must stay centred: \(after) for \(before)")
            } else {
                try require(abs(after.minX - before.minX) <= 3 && abs(after.midY - before.midY) <= 3,
                            "A left-aligned label must keep its left edge: \(after) for \(before)")
            }
        }

        // How far letters reach, in ems.
        let ocean = try requireValue(ImageTranslationRenderer.reach(of: "Ocean"), "Letters must have a reach")
        let lower = try requireValue(ImageTranslationRenderer.reach(of: "mmm"), "Letters must have a reach")
        let descending = try requireValue(ImageTranslationRenderer.reach(of: "gap"), "Letters must have a reach")
        let chinese = try requireValue(ImageTranslationRenderer.reach(of: "你好"), "Characters must have a reach")
        try require(ocean.top == 0.72 && ocean.bottom == 0 && !ocean.wide && lower.top == 0.52
                    && descending.bottom == 0.19 && chinese.wide && ImageTranslationRenderer.reach(of: "...") == nil,
                    "Reach must follow capitals, x-height, descenders and CJK")
    }

    static func imageTranslationRowStyles() async throws {
        func helvetica(_ size: CGFloat) -> CTFont { CTFontCreateWithName("Helvetica" as CFString, size, nil) }
        let bold = CTFontCreateCopyWithSymbolicTraits(helvetica(22), 22, nil, .traitBold, .traitBold) ?? helvetica(22)
        let lines: [(text: String, font: CTFont, origin: CGPoint)] = [
            // A header row whose cells measure slightly differently.
            ("Waypoint", helvetica(20), CGPoint(x: 20, y: 110)),
            ("Distance", helvetica(21), CGPoint(x: 200, y: 110)),
            ("Note", helvetica(22), CGPoint(x: 380, y: 110)),
            // A body row with a bold first column.
            ("North gate", bold, CGPoint(x: 20, y: 40)),
            ("0.0 km", helvetica(22), CGPoint(x: 200, y: 40)),
            ("Trailhead", helvetica(22), CGPoint(x: 380, y: 40)),
            // A much larger label on the header's baseline.
            ("Total", helvetica(32), CGPoint(x: 520, y: 110))
        ]
        let fixture = inkFixture(width: 640, height: 170, lines: lines)
        let segments = zip(lines, fixture.glyphs).map { line, glyphs in
            ImageTextSegment(text: line.text, lines: [glyphs.insetBy(dx: -3, dy: -4)], lineTexts: [line.text])
        }
        let styles = try ImageTranslationRenderer.styles(of: segments, in: fixture.image).map {
            try requireValue($0, "Every label must be measured")
        }
        try require(styles[0].em == styles[1].em && styles[1].em == styles[2].em && abs(styles[0].em - 21) <= 2
                    && !styles[0].bold && !styles[1].bold && !styles[2].bold,
                    "Cells of one row must share one size: \(styles.map(\.em))")
        try require(styles[3].bold && !styles[4].bold && !styles[5].bold && styles[4].em == styles[5].em,
                    "A bold column must stay bold beside regular cells: \(styles.map(\.bold))")
        try require(abs(styles[6].em - 32) <= 3, "A larger label must keep its own size: \(styles[6].em)")
    }

    static func imageTranslationEditorFlow() async throws {
        let suite = "NookBox.ImageTranslationChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        let probe = ImageTranslationProbe()
        let english = [OCRTextBlock(text: "Check for updates", box: CGRect(x: 0.1, y: 0.55, width: 0.6, height: 0.2))]
        probe.blocks = english
        let model = AppModel(historyDirectory: folder, preferences: defaults, recognizeTextBlocks: { image in
            probe.recognizedImages.append(image)
            return probe.blocks
        })
        model.translationProvider = .apple
        let host = UUID()

        // Languages that are not installed go to the toolbar that started the
        // run, whose session can show the system download prompt.
        model.translateInstalledAppleBatch = { _ in nil }
        model.acceptImage(sample(), title: "Translate")
        let original = try requireValue(model.image, "The draft must have an image")
        model.translateImageInPlace(hostID: host)
        try require(model.isTranslatingImage && model.activity == AppModel.imageTranslationActivity,
                    "原图翻译 must show progress while it runs")
        try await waitUntil("Uninstalled languages must reach the toolbar") { model.imageTranslationBatch != nil }
        let batch = try requireValue(model.imageTranslationBatch, "The batch must be published")
        try require(batch.hostID == host && batch.source == "en" && batch.target == "zh-Hans" &&
                    batch.items.map(\.text) == ["Check for updates"],
                    "English must be sent as one Simplified Chinese batch: \(batch)")
        model.completeImageTranslationBatch(UUID(), translations: [0: "旧结果"])
        try require(model.imageTranslationBatch?.id == batch.id, "A result for another batch must be ignored")
        model.completeImageTranslationBatch(batch.id, translations: [0: "检查更新"])
        try await waitUntil("The translated image must replace the draft") { !model.isTranslatingImage }
        let result = try requireValue(model.imageTranslation, "The translation must be kept with the original")
        try require(result.original === original && result.showsTranslation &&
                    model.image === result.translated && model.draftImage === result.translated &&
                    model.activity == nil && model.imageTranslationFeedback == nil,
                    "The draft must show the translated image and keep the original")
        try require(result.translated.pngData != original.pngData, "The translation must be painted into the image")
        try require(model.sourceText == "Check for updates" && model.translatedText == "检查更新" &&
                    model.sourceLanguage == "en" && model.targetLanguage == "zh-Hans",
                    "The recognized and translated text must stay with the capture")
        model.setImageTranslationVisible(false)
        try require(model.image === original && model.draftImage === original &&
                    model.imageTranslation?.showsTranslation == false, "显示原图 must bring back the original")
        model.translateImageInPlace(hostID: host)
        try require(!model.isTranslatingImage && model.image === result.translated &&
                    model.draftImage === result.translated, "Translating again must reuse the result")
        var copied: NSImage?
        model.publishImage = { copied = $0 }
        model.confirmDraft()
        try require(copied?.pngData == ImageRenderer.render(result.translated, marks: []).pngData,
                    "✅ must copy the translated image")

        model.acceptImage(sample(), title: "Cancel")
        let pending = try requireValue(model.image, "The draft must have an image")
        try require(model.imageTranslation == nil, "A new capture must drop the previous translation")
        model.translateImageInPlace(hostID: host)
        try await waitUntil("The run must wait for the toolbar") { model.imageTranslationBatch != nil }
        model.cancelImageTranslation()
        try require(!model.isTranslatingImage && model.imageTranslationBatch == nil && model.activity == nil &&
                    model.imageTranslation == nil && model.image === pending,
                    "Cancel must stop the run and leave the draft unchanged")
        try await Task.sleep(for: .milliseconds(30))
        try require(model.imageTranslationFeedback == nil && model.errorMessage == nil, "Cancelling must be silent")
        model.translateImageInPlace(hostID: host)
        try await waitUntil("The run must wait for the toolbar") { model.imageTranslationBatch != nil }
        model.discardDraft()
        try require(!model.isTranslatingImage && model.imageTranslationBatch == nil && model.activity == nil &&
                    model.image == nil, "Esc must stop the run together with the draft")

        // Installed languages are translated straight away.
        model.translateInstalledAppleBatch = { batch in
            probe.appleBatches.append(batch)
            return Dictionary(uniqueKeysWithValues: batch.items.map { ($0.index, "检查更新") })
        }
        model.acceptImage(sample(), title: "Installed", inlineRect: CGRect(x: 0, y: 0, width: 200, height: 100))
        model.translateImageInPlace(hostID: host)
        try await waitUntil("Installed languages must not need the toolbar") { !model.isTranslatingImage }
        try require(model.imageTranslation != nil && probe.appleBatches.count == 1 &&
                    model.imageTranslationBatch == nil, "Installed languages must be translated directly")
        model.updateCaptureRegion(sample(), rect: CGRect(x: 10, y: 10, width: 200, height: 100)) { $0 }
        try require(model.imageTranslation == nil, "Changing the selection must drop the old translation")

        // Mosaic keeps hiding its area from recognition; the marks stay editable.
        model.acceptImage(sample(pattern: true), title: "Private")
        let mosaic = Mark(tool: .mosaic, points: [UnitPoint(x: 0, y: 0), UnitPoint(x: 1, y: 1)], colorHex: "000000")
        model.addMark(mosaic)
        let clean = try requireValue(model.image?.cgImageValue, "The draft must have pixels")
        model.translateImageInPlace(hostID: host)
        try await waitUntil("Recognition must finish") { !model.isTranslatingImage }
        let recognized = try requireValue(probe.recognizedImages.last, "Recognition must run")
        try require(rgbaBytes(recognized) != rgbaBytes(clean) && model.marks == [mosaic] &&
                    model.imageTranslation != nil,
                    "Mosaic must hide its area from recognition and stay an editable mark")

        // A failed direct session falls back to the toolbar; a failed batch is reported.
        model.translateInstalledAppleBatch = { _ in throw URLError(.cannotLoadFromNetwork) }
        model.acceptImage(sample(), title: "Fallback")
        model.translateImageInPlace(hostID: host)
        try await waitUntil("A failed direct session must fall back to the toolbar") {
            model.imageTranslationBatch != nil
        }
        model.failImageTranslationBatch(try requireValue(model.imageTranslationBatch?.id, "Batch"),
                                        error: URLError(.notConnectedToInternet))
        try await waitUntil("A failed batch must end the run") { !model.isTranslatingImage }
        try require(model.imageTranslation == nil && model.activity == nil &&
                    model.imageTranslationFeedback?.hasPrefix(L("原图翻译失败")) == true,
                    "A failure must be reported over the translate button")

        let numbers = [OCRTextBlock(text: "2026-12-07 42%", box: CGRect(x: 0.1, y: 0.4, width: 0.5, height: 0.2))]
        for (blocks, message) in [([OCRTextBlock](), L("没有识别到文字")), (numbers, L("图片中的文字无需翻译"))] {
            probe.blocks = blocks
            model.acceptImage(sample(), title: "Feedback")
            model.translateImageInPlace(hostID: host)
            try await waitUntil("Recognition must finish") { !model.isTranslatingImage }
            try require(model.imageTranslation == nil && model.activity == nil &&
                        model.imageTranslationFeedback == message, "\(message) must appear over the button")
        }

        // AI translation needs a usable service, then sends one request.
        let sessionConfiguration = URLSessionConfiguration.ephemeral
        sessionConfiguration.protocolClasses = [MockAIURLProtocol.self]
        var bodies: [String] = []
        MockAIURLProtocol.handler = { request in
            bodies.append(String(data: requestBodyData(request), encoding: .utf8) ?? "")
            let data = try! JSONSerialization.data(withJSONObject: [
                "choices": [["message": ["role": "assistant", "content": "[[1]] 检查更新\n[[2]] 自动下载"]]]
            ])
            return (200, data)
        }
        defer { MockAIURLProtocol.handler = nil }
        model.translationProvider = .ai
        model.applyImportedAIConfiguration(api: .openAIChat, baseURL: "https://api.example.com/v1",
                                           model: "test-model", instructions: "")
        model.acceptImage(sample(), title: "AI")
        model.translateImageInPlace(hostID: host)
        try require(!model.isTranslatingImage && model.imageTranslationFeedback == L("请先填写 AI 服务的 API Key。"),
                    "AI translation without a key must ask for one instead of starting")
        model.applyLocalAIConfiguration(LocalAIConfiguration(api: .openAIChat, baseURL: "http://127.0.0.1:8765/v1",
                                                             model: "test-model", key: ""), from: .magpie)
        model.imageTranslationService = AITranslationService(session: URLSession(configuration: sessionConfiguration))
        probe.blocks = english + [OCRTextBlock(text: "Download automatically",
                                               box: CGRect(x: 0.1, y: 0.2, width: 0.7, height: 0.2))]
        model.translateImageInPlace(hostID: host)
        try await waitUntil("AI 原图翻译 must finish") { !model.isTranslatingImage }
        try require(bodies.count == 1 && bodies[0].contains("[[2]] Download automatically") &&
                    model.imageTranslation != nil && model.translatedText == "检查更新\n自动下载" &&
                    model.imageTranslationBatch == nil,
                    "AI must translate every paragraph in one request: \(bodies.count) \(model.translatedText)")
    }

    @MainActor
    static func msnipFeatureParityChecks() throws {
        let cjkMerged = OCRTools.mergeLineBreaks("第一行中文字\n第二行接着写\n\n新段落开始\n继续这一段")
        try require(cjkMerged == "第一行中文字第二行接着写\n\n新段落开始继续这一段",
                    "CJK line merge failed: \(cjkMerged)")

        let englishMerged = OCRTools.mergeLineBreaks("trans-\nlation tool\nworks offline\n\nSecond line")
        try require(englishMerged == "translation tool works offline\n\nSecond line",
                    "Latin/hyphenated line merge failed: \(englishMerged)")

        let previousGlobalAppearance = UserDefaults.standard.string(forKey: "appearanceMode")
        UserDefaults.standard.removeObject(forKey: "appearanceMode")
        let suite = "NookBox.MSnipParity.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer {
            if let previousGlobalAppearance {
                UserDefaults.standard.set(previousGlobalAppearance, forKey: "appearanceMode")
            } else {
                UserDefaults.standard.removeObject(forKey: "appearanceMode")
            }
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: folder)
        }
        let model = AppModel(historyDirectory: folder, preferences: defaults)

        try require(model.appearanceMode == .system, "Default appearance mode should follow system")
        model.appearanceMode = .dark
        try require(model.isEffectiveDarkMode, "Dark mode should report effective dark")
        model.toggleAppearanceMode()
        try require(model.appearanceMode == .light && !model.isEffectiveDarkMode,
                    "Toggle from dark should switch to light")

        try require(!model.hasDuplicateHotkeys, "Default hotkeys must have no duplicates")
        model.translateHotkey = model.captureHotkey
        try require(model.hasDuplicateHotkeys, "Duplicate hotkeys must be detected")
        model.resetDefaultHotkeys()
        try require(
            !model.hasDuplicateHotkeys &&
            model.captureHotkey.symbol == "⌥A" &&
            model.ocrCaptureHotkey.symbol == "⌥S" &&
            model.translateHotkey.symbol == "⌥T" &&
            model.clipboardTranslateHotkey.symbol == "⌥C" &&
            model.selectionTranslateHotkey.symbol == "⌥D" &&
            model.clipboardHotkey.symbol == "⌥V" &&
            model.variableNamingHotkey.symbol == "⇧SPACE",
            "resetDefaultHotkeys must restore conflict-free defaults"
        )

        model.startTextTranslation()
        model.sourceEdited("Hello\nworld")
        model.mergeSourceLineBreaks()
        try require(model.sourceText == "Hello world", "mergeSourceLineBreaks should update sourceText")

        model.languageEdited(source: "en", target: "zh-Hans")
        model.swapTranslationLanguages()
        try require(model.sourceLanguage == "zh-Hans" && model.targetLanguage == "en",
                    "swapTranslationLanguages should swap source and target")
    }

    static func toolboxJSONSyntaxAndSearch() throws {
        let sample = """
        {
            // 用户信息
            "fullName": "邓刚",
            "sex": 1,
            "active": true,
            "remark": null,
            "tags": ["vip", "河南省汝南县xx路"]
        }
        """
        let ns = sample as NSString
        let tokens = JSONSyntaxLexer.tokenize(sample)

        func texts(_ kind: JSONTokenKind) -> [String] {
            tokens.filter { $0.kind == kind }.map { ns.substring(with: $0.range) }
        }

        try require(texts(.key) == ["\"fullName\"", "\"sex\"", "\"active\"", "\"remark\"", "\"tags\""],
                    "JSON keys must be distinguished from string values: \(texts(.key))")
        try require(texts(.string) == ["\"邓刚\"", "\"vip\"", "\"河南省汝南县xx路\""],
                    "JSON string values must be tokenized cleanly: \(texts(.string))")
        try require(texts(.number) == ["1"], "JSON numbers must be tokenized: \(texts(.number))")
        try require(texts(.boolean) == ["true"], "JSON booleans must be tokenized: \(texts(.boolean))")
        try require(texts(.null) == ["null"], "JSON null must be tokenized: \(texts(.null))")
        try require(texts(.comment) == ["// 用户信息"], "JSON comments must be tokenized: \(texts(.comment))")
        try require(texts(.brace) == ["{", "[", "]", "}"], "JSON braces/brackets must be tokenized: \(texts(.brace))")

        try require(JSONSyntaxLexer.detectIndentUnit(in: sample) == 4,
                    "4-space indented JSON must detect indent unit 4")
        let formattedTwoSpace = try JSONTool.format("{\"a\":{\"b\":1}}")
        try require(JSONSyntaxLexer.detectIndentUnit(in: formattedTwoSpace) == 2,
                    "2-space formatted JSON must detect indent unit 2")

        let ciMatches = JSONSearchEngine.findMatches(in: sample, query: "fullname", matchCase: false)
        try require(ciMatches.count == 1 && ns.substring(with: ciMatches[0]) == "fullName",
                    "Case-insensitive JSON search failed: \(ciMatches)")
        let csMiss = JSONSearchEngine.findMatches(in: sample, query: "fullname", matchCase: true)
        try require(csMiss.isEmpty, "Case-sensitive JSON search must reject wrong case")
        let cjkMatches = JSONSearchEngine.findMatches(in: sample, query: "邓刚", matchCase: true)
        try require(cjkMatches.count == 1 && ns.substring(with: cjkMatches[0]) == "邓刚",
                    "Chinese JSON search failed: \(cjkMatches)")

        let multiMatches = JSONSearchEngine.findMatches(in: sample, query: "\"", matchCase: false)
        try require(multiMatches.count == 16, "Expected 16 quote matches, got \(multiMatches.count)")
        try require(JSONSearchEngine.stepIndex(current: 15, count: multiMatches.count, forward: true) == 0,
                    "Forward search step must wrap around to 0")
        try require(JSONSearchEngine.stepIndex(current: 0, count: multiMatches.count, forward: false) == 15,
                    "Backward search step must wrap around to count - 1")

        // Fullwidth / halfwidth insensitive matching in case-insensitive mode
        let medicalJSON = """
        {
          "title": "院前急救预警（ATMIST）",
          "data": [
            {
              "label": "完成",
              "value": 1
            },
            {
              "label": "未完成",
              "value": -1
            }
          ]
        }
        """
        let fwMatches = JSONSearchEngine.findMatches(in: medicalJSON, query: "(atmist)", matchCase: false)
        try require(fwMatches.count == 1, "Case-insensitive JSON search must match fullwidth parentheses: \(fwMatches)")
        let labelMatches = JSONSearchEngine.findMatches(in: medicalJSON, query: "完成", matchCase: false)
        try require(labelMatches.count == 2, "Must find all 2 occurrences of 完成 including inside 未完成")

        // JSON object & array folding detection (ignores brackets inside strings & comments)
        let blocks = JSONFoldEngine.foldableBlocks(in: medicalJSON)
        try require(blocks.count == 4, "Expected root object + data array + 2 item objects (got \(blocks.count))")
        try require(blocks[0].kind == .object && blocks[0].itemCount == 2 && blocks[0].openLine == 1,
                    "Root block metadata mismatch: \(blocks[0])")
        try require(blocks[1].kind == .array && blocks[1].itemCount == 2 && blocks[1].openLine == 3,
                    "Array block metadata mismatch: \(blocks[1])")
        let effective = JSONFoldEngine.effectiveFoldedBlocks(
            allBlocks: blocks,
            foldedOpenIndices: Set([blocks[1].openIndex, blocks[2].openIndex])
        )
        try require(effective == [blocks[1]], "Nested folded block inside folded array must collapse to ancestor")

        let starts = JSONFoldEngine.lineStarts(in: medicalJSON)
        try require(JSONFoldEngine.lineNumber(forLocation: blocks[1].openIndex, lineStarts: starts) == 3,
                    "Line start binary search must return line 3 for data array")

        // One-click JSON desensitization preserves key order & non-sensitive values while masking PII/secrets
        let sensitiveJSON = """
        {
          "patientName": "刘路军",
          "phone": "13812345678",
          "mobileNum": 13987654321,
          "idCard": "410802199001011234",
          "email": "doctor@hospital.cn",
          "serverIp": "172.16.2.9",
          "password": "hnxyj",
          "address": "河南省焦作市解放中路88号",
          "inpatId": "ZY2026001234",
          "fileName": "report.pdf",
          "score": "1",
          "note": "紧急联系 13600001111 或 test@demo.org"
        }
        """
        let masked = JSONTool.desensitize(sensitiveJSON)
        try require(masked.maskedCount == 10, "Expected 10 sensitive fields masked, got \(masked.maskedCount): \(masked.output)")
        try require(masked.output.contains("\"patientName\": \"刘*军\""), "Chinese name should mask middle")
        try require(masked.output.contains("\"phone\": \"138****5678\""), "Mobile string should mask middle 4")
        try require(masked.output.contains("\"mobileNum\": \"139****4321\""), "Mobile number should mask middle 4")
        try require(masked.output.contains("\"idCard\": \"4108**********1234\""), "ID card should keep first/last 4")
        try require(masked.output.contains("\"email\": \"do***@hospital.cn\""), "Email should mask local part")
        try require(masked.output.contains("\"serverIp\": \"172.16.*.*\""), "IPv4 should mask last two octets")
        try require(masked.output.contains("\"password\": \"******\""), "Password should become ******")
        try require(masked.output.contains("\"address\": \"河南省焦作市******\""), "Address should keep prefix only")
        try require(masked.output.contains("\"fileName\": \"report.pdf\""), "Non-person fileName must not be masked")
        try require(masked.output.contains("\"score\": \"1\""), "Non-sensitive score must stay untouched")
        try require(masked.output.contains("136****1111") && masked.output.contains("te***@demo.org"),
                    "Embedded phone and email in free-text note must be masked")
        _ = try JSONTool.parse(masked.output)
        let anchor = (sample as NSString).range(of: "\"sex\"").location
        let initialIdx = JSONSearchEngine.initialMatchIndex(matches: multiMatches, anchorLocation: anchor)
        try require(multiMatches[initialIdx].location == anchor,
                    "initialMatchIndex must jump to nearest match at or after cursor")
    }

    static func launcherWindowDragGeometryChecks() throws {
        let suite = "NookBox.LauncherDrag.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let mainVisible = CGRect(x: 0, y: 40, width: 1680, height: 985)
        let collapsedSize = CGSize(width: 640, height: 66)

        try require(LauncherWindowGeometry.storedAnchor(in: defaults) == nil,
                    "Fresh preferences should not have a custom launcher anchor")
        let defaultPlacement = LauncherWindowGeometry.initialFrame(
            size: collapsedSize,
            defaultVisibleFrame: mainVisible,
            allVisibleFrames: [mainVisible],
            savedAnchor: nil
        )
        try require(abs(defaultPlacement.frame.midX - mainVisible.midX) < 0.5 &&
                    abs(defaultPlacement.topEdge - (mainVisible.maxY - 24)) < 0.5,
                    "Default launcher placement should sit centered near top: \(defaultPlacement)")

        let draggedFrame = CGRect(x: 220, y: 610, width: 640, height: 66)
        LauncherWindowGeometry.saveAnchor(for: draggedFrame, in: defaults)
        let restoredAnchor = LauncherWindowGeometry.storedAnchor(in: defaults)
        try require(restoredAnchor == LauncherWindowGeometry.Anchor(midX: 540, topY: 676),
                    "Saved launcher anchor mismatch: \(String(describing: restoredAnchor))")

        let restoredPlacement = LauncherWindowGeometry.initialFrame(
            size: collapsedSize,
            defaultVisibleFrame: mainVisible,
            allVisibleFrames: [mainVisible],
            savedAnchor: restoredAnchor
        )
        try require(restoredPlacement.frame.equalTo(draggedFrame) && restoredPlacement.topEdge == 676,
                    "Reopening launcher must restore user's dragged position: \(restoredPlacement)")

        let disconnectedPlacement = LauncherWindowGeometry.initialFrame(
            size: collapsedSize,
            defaultVisibleFrame: mainVisible,
            allVisibleFrames: [mainVisible],
            savedAnchor: LauncherWindowGeometry.Anchor(midX: 3400, topY: 800)
        )
        try require(abs(disconnectedPlacement.frame.midX - mainVisible.midX) < 0.5,
                    "Disconnected display anchor must fall back to active screen: \(disconnectedPlacement)")

        let expanded = LauncherWindowGeometry.resizedFrame(
            currentFrame: draggedFrame,
            targetSize: CGSize(width: 640, height: 320),
            pinnedTopEdge: 676,
            visibleFrame: mainVisible
        )
        try require(expanded.midX == draggedFrame.midX && expanded.maxY == 676,
                    "Expanding results must keep dragged top edge and midX pinned: \(expanded)")

        let lowDragged = CGRect(x: 220, y: 120, width: 640, height: 66)
        let clampedExpanded = LauncherWindowGeometry.resizedFrame(
            currentFrame: lowDragged,
            targetSize: CGSize(width: 640, height: 360),
            pinnedTopEdge: lowDragged.maxY,
            visibleFrame: mainVisible
        )
        try require(clampedExpanded.minY == mainVisible.minY + 8,
                    "Expanding near bottom of screen must clamp above dock/screen bottom: \(clampedExpanded)")
    }

    @MainActor
    static func launcherApplicationOpenChecks() throws {
        let selfApp = LauncherEntry(
            kind: .application,
            title: "NookBox",
            subtitle: "/Applications",
            url: URL(fileURLWithPath: "/Applications/NookBox.app")
        )
        let otherApp = LauncherEntry(
            kind: .application,
            title: "OtherApp",
            subtitle: "/Applications",
            url: URL(fileURLWithPath: "/Applications/OtherApp.app")
        )
        try require(
            LauncherAction.isCurrentApplication(
                selfApp,
                currentBundleURL: URL(fileURLWithPath: "/Applications/NookBox.app"),
                currentBundleIdentifier: "dev.nookbox.screenshot"
            ),
            "Launcher must recognize opening the current NookBox bundle"
        )
        try require(
            !LauncherAction.isCurrentApplication(
                otherApp,
                currentBundleURL: URL(fileURLWithPath: "/Applications/NookBox.app"),
                currentBundleIdentifier: "dev.nookbox.screenshot"
            ),
            "Other applications must not be treated as the current app"
        )
        let missingApp = LauncherEntry(
            kind: .application,
            title: "MissingApp",
            subtitle: "/tmp",
            url: URL(fileURLWithPath: "/tmp/nonexistent-nookbox-app-\(UUID().uuidString).app")
        )
        try require(LauncherAction.open(missingApp) != nil,
                    "Opening a nonexistent application bundle must report an error")

        // Newly installed apps in Applications and unzipped apps in Downloads must be
        // detected by directory modification signature and indexed immediately.
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("nookbox-apps-scan-\(UUID().uuidString)", isDirectory: true)
        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let downloadsDir = tempRoot.appendingPathComponent("Downloads", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)

        let existingApp = appsDir.appendingPathComponent("ExistingApp.app", isDirectory: true)
        try FileManager.default.createDirectory(at: existingApp, withIntermediateDirectories: true)
        let initialScan = LauncherIndex.scanApplications(roots: [appsDir], topLevelAppFolders: [downloadsDir])
        try require(initialScan.map(\.title) == ["ExistingApp"], "Initial scan must find existing app")
        let initialSig = LauncherIndex.directoryModificationSignature(for: [appsDir, downloadsDir])

        // Simulate installing a new multi-word app into Applications and unzipping one in Downloads.
        Thread.sleep(forTimeInterval: 0.05)
        let newInstalled = appsDir.appendingPathComponent("Cherry Studio.app", isDirectory: true)
        let newDownloaded = downloadsDir.appendingPathComponent("FreshTool.app", isDirectory: true)
        try FileManager.default.createDirectory(at: newInstalled, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newDownloaded, withIntermediateDirectories: true)
        let updatedSig = LauncherIndex.directoryModificationSignature(for: [appsDir, downloadsDir])
        try require(updatedSig != initialSig, "Adding new apps must change directory modification signature")

        let rescan = LauncherIndex.scanApplications(roots: [appsDir], topLevelAppFolders: [downloadsDir])
        try require(rescan.contains(where: { $0.title == "Cherry Studio" && $0.searchTerms.contains("cherrystudio") }),
                    "Rescan must index newly installed app with space-stripped search term")
        try require(rescan.contains(where: { $0.title == "FreshTool" }),
                    "Rescan must index newly downloaded top-level .app bundle in Downloads")
    }

    static func googleTranslationServiceChecks() async throws {
        try require(GoogleTranslationService.languageCode(for: "auto") == "auto",
                    "Auto source language must stay auto")
        try require(GoogleTranslationService.languageCode(for: "zh-Hans") == "zh-CN",
                    "Simplified Chinese must map to zh-CN")
        try require(GoogleTranslationService.languageCode(for: "zh-Hant") == "zh-TW",
                    "Traditional Chinese must map to zh-TW")
        try require(GoogleTranslationService.languageCode(for: "en-US") == "en",
                    "English region tags must normalize to en")
        try require(GoogleTranslationService.languageCode(for: "ja") == "ja",
                    "Japanese must map to ja")
        try require(GoogleTranslationService.formEncoded("a+b&c=d") == "a%2Bb%26c%3Dd",
                    "Form encoding must escape +, &, and =")
        let split = GoogleTranslationService.chunks(for: "line1\nline2\nline3", maxLength: 8)
        try require(split.joined() == "line1\nline2\nline3" && split.count > 1,
                    "Long text chunking must preserve exact content when rejoined")

        try require(
            GoogleTranslationService.parseTranslateTResponse(Data(#"["你好","世界"]"#.utf8), expectedCount: 2) == ["你好", "世界"],
            "Explicit-source translate_a/t array must parse"
        )
        try require(
            GoogleTranslationService.parseTranslateTResponse(Data(#"[["你好","en"],["世界","en"]]"#.utf8), expectedCount: 2) == ["你好", "世界"],
            "Auto-source translate_a/t tuple array must parse"
        )
        try require(
            GoogleTranslationService.parseTranslateSingleResponse(
                Data(#"[[["第一句。","First. ",null,null,3],["第二句！","Second!",null,null,3]],null,"en"]"#.utf8)
            ) == "第一句。第二句！",
            "translate_a/single must concatenate every translated sentence"
        )

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockAIURLProtocol.self]
        let session = URLSession(configuration: config)
        let service = GoogleTranslationService(session: session)

        // 1. Primary endpoint fails with 429 captcha -> falls back cleanly to translate_a/single
        var seenHosts: [String] = []
        MockAIURLProtocol.handler = { request in
            let host = request.url?.host ?? ""
            seenHosts.append(host)
            if host == "clients5.google.com" {
                return (429, Data("<html><title>Sorry...</title></html>".utf8))
            }
            return (200, Data(#"[[["你好世界","Hello world",null,null,10]],null,"en"]"#.utf8))
        }
        defer { MockAIURLProtocol.handler = nil }
        let fallbackResult = try await service.translate(text: "Hello world", source: "auto", target: "zh-Hans")
        try require(fallbackResult == "你好世界" &&
                    seenHosts == ["clients5.google.com", "translate.googleapis.com"],
                    "Rate-limited primary endpoint must fall back to translate_a/single: \(seenHosts)")

        // 2. Batch translation sends one request and maps every item in order
        var batchRequests = 0
        MockAIURLProtocol.handler = { _ in
            batchRequests += 1
            return (200, Data(#"["设置","取消"]"#.utf8))
        }
        let batch = try await service.translateBatch(["Settings", "Cancel"], source: "en", target: "zh-Hans")
        try require(batch == ["设置", "取消"] && batchRequests == 1,
                    "Batch Google translation must translate items in one request: \(batch)")

        // 3. AppModel integrates .google provider cleanly
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "NookBox.GoogleModel.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = await MainActor.run {
            let m = AppModel(historyDirectory: folder, preferences: defaults)
            m.googleTranslationService = service
            m.translationProvider = .google
            m.sourceLanguage = "en"
            m.targetLanguage = "zh-Hans"
            m.sourceText = "Hello"
            return m
        }
        MockAIURLProtocol.handler = { _ in (200, Data(#"["你好"]"#.utf8)) }
        await MainActor.run { model.requestTranslation() }
        for _ in 0..<40 {
            let done = await MainActor.run { !model.translatedText.isEmpty && model.translationJob == nil }
            if done { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let translated = await MainActor.run { (model.translatedText, model.errorMessage) }
        try require(translated.0 == "你好" && translated.1 == nil,
                    "AppModel with .google provider must populate translatedText: \(translated)")
    }

    static func ownWindowCaptureCandidateChecks() throws {
        let bounds = CGRect(x: 100, y: 100, width: 920, height: 640)
        try require(
            CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                layer: 0, alpha: 1, ownerPID: 42, ownPID: 42,
                ownerName: "NookBox", windowNumber: 10, excludedWindowIDs: [], bounds: bounds
            ),
            "NookBox normal windows (such as Settings) must be selectable during screenshot capture"
        )
        try require(
            !CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                layer: 3, alpha: 1, ownerPID: 42, ownPID: 42,
                ownerName: "NookBox", windowNumber: 11, excludedWindowIDs: [], bounds: bounds
            ),
            "Unlisted NookBox floating panels must stay excluded from hover window-snap"
        )
        try require(
            CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                layer: 3, alpha: 1, ownerPID: 42, ownPID: 42,
                ownerName: "NookBox", windowNumber: 11, excludedWindowIDs: [],
                capturableOwnFloatingWindowIDs: [11], bounds: bounds
            ),
            "Explicitly capturable NookBox floating panels (such as Launcher or pinned windows) must be selectable"
        )
        try require(
            CaptureSelectionGeometry.shouldKeepOwnAppActiveForSelection(
                frontmostIsOwnApp: true, hasVisibleOwnCapturableWindow: true
            ) &&
            !CaptureSelectionGeometry.shouldKeepOwnAppActiveForSelection(
                frontmostIsOwnApp: false, hasVisibleOwnCapturableWindow: true
            ) &&
            !CaptureSelectionGeometry.shouldKeepOwnAppActiveForSelection(
                frontmostIsOwnApp: true, hasVisibleOwnCapturableWindow: false
            ),
            "NookBox should stay active for capture only when frontmost with a visible capturable window"
        )
        try require(
            !CaptureSelectionGeometry.shouldDismissLauncherOnResignKey(
                isPinned: false, isCaptureSessionActive: true
            ) &&
            !CaptureSelectionGeometry.shouldDismissLauncherOnResignKey(
                isPinned: true, isCaptureSessionActive: false
            ) &&
            CaptureSelectionGeometry.shouldDismissLauncherOnResignKey(
                isPinned: false, isCaptureSessionActive: false
            ),
            "Unpinned launcher must stay visible during capture sessions and dismiss when switching to other NookBox windows"
        )
        try require(
            TranslationProvider.allCases == [.google, .youdao, .baidu, .tencent, .ai, .apple],
            "Translation providers must follow Google, Youdao, Baidu, Tencent, AI, Apple order"
        )
        try require(
            AppModel.defaultCacheRetentionDays == 3 &&
            AppModel.clampedCacheRetentionDays(0) == 1 &&
            AppModel.clampedCacheRetentionDays(-5) == 1 &&
            AppModel.clampedCacheRetentionDays(14) == 14 &&
            AppModel.clampedCacheRetentionDays(999) == 365,
            "Default cache auto-cleanup retention must be 3 days and clamp custom values to 1...365"
        )
        let retentionSuite = "dev.nookbox.test.retention.\(UUID().uuidString)"
        if let suiteDefaults = UserDefaults(suiteName: retentionSuite) {
            defer { suiteDefaults.removePersistentDomain(forName: retentionSuite) }
            let tempHistory = FileManager.default.temporaryDirectory
                .appendingPathComponent("nookbox-retention-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempHistory) }
            let defaultModel = AppModel(historyDirectory: tempHistory, preferences: suiteDefaults)
            try require(
                defaultModel.cacheRetentionDays == 3 && !defaultModel.menuBarCollapseEnabled,
                "Fresh model must default to 3-day cache retention and disabled menu bar collapse"
            )
            defaultModel.cacheRetentionDays = 14
            defaultModel.menuBarCollapseEnabled = true
            defaultModel.menuBarAutoCollapse = true
            defaultModel.menuBarAutoCollapseSeconds = 20
            defaultModel.menuBarCollapseIsCollapsed = true
            let reloadedModel = AppModel(historyDirectory: tempHistory, preferences: suiteDefaults)
            try require(
                reloadedModel.cacheRetentionDays == 14 &&
                reloadedModel.menuBarCollapseEnabled &&
                reloadedModel.menuBarAutoCollapse &&
                reloadedModel.menuBarAutoCollapseSeconds == 20 &&
                reloadedModel.menuBarCollapseIsCollapsed,
                "Custom cache retention and menu bar collapse settings must persist"
            )
            reloadedModel.cacheRetentionDays = 0
            try require(
                reloadedModel.cacheRetentionDays == 1,
                "Cache retention setter must clamp values below 1"
            )
            reloadedModel.menuBarCollapseEnabled = false
            try require(
                !reloadedModel.menuBarCollapseIsCollapsed,
                "Disabling menu bar collapse must reset collapsed state"
            )
        }
        var collapseState = MenuBarCollapseState(
            isEnabled: false,
            isCollapsed: true,
            autoCollapseEnabled: true,
            autoCollapseSeconds: 1
        )
        try require(
            !collapseState.isCollapsed &&
            collapseState.autoCollapseSeconds == 3 &&
            collapseState.separatorLength == MenuBarCollapseState.expandedSeparatorLength &&
            !collapseState.shouldScheduleAutoCollapse,
            "Disabled MenuBarCollapseState must stay expanded, clamp delay, and skip auto-collapse"
        )
        collapseState.setEnabled(true)
        try require(
            collapseState.shouldScheduleAutoCollapse &&
            collapseState.toggleSymbolName == "chevron.right" &&
            collapseState.toggleMenuTitleKey == "收起菜单栏图标",
            "Enabled expanded MenuBarCollapseState must schedule auto-collapse and show collapse chevron"
        )
        collapseState.toggle()
        try require(
            collapseState.isCollapsed &&
            collapseState.separatorLength == MenuBarCollapseState.collapsedSeparatorLength &&
            collapseState.toggleSymbolName == "chevron.left" &&
            collapseState.toggleMenuTitleKey == "展开菜单栏图标" &&
            !collapseState.shouldScheduleAutoCollapse,
            "Collapsed MenuBarCollapseState must expand separator, flip chevron, and stop auto-collapse"
        )
        collapseState.setEnabled(false)
        try require(
            !collapseState.isCollapsed &&
            collapseState.separatorLength == MenuBarCollapseState.expandedSeparatorLength,
            "Disabling MenuBarCollapseState must restore expanded separator length"
        )
        try require(
            MenuBarCollapseState.fittedCollapsedSeparatorLength(
                toggleMinX: 1040, screenMinX: 0
            ) == 776 &&
            MenuBarCollapseState.fittedCollapsedSeparatorLength(
                toggleMinX: 1200, screenMinX: 0, rightAreaMinX: 820
            ) == 356 &&
            MenuBarCollapseState.fittedCollapsedSeparatorLength(
                toggleMinX: 200, screenMinX: 0
            ) == 120,
            "Dynamic macOS 26+ separator length must respect screen edge, notch right area, and minimum width"
        )
        // Measured window frames from the layout that broke collapsing: the
        // separator and toggle are adjacent to each other at the far left,
        // while the NookBox icon sits ~185 pt to their right.
        let interleaved = MenuBarCollapseState.arrangement(
            separator: CGRect(x: 1044, y: 1020, width: 26, height: 30),
            toggle: CGRect(x: 1070, y: 1020, width: 36, height: 30),
            main: CGRect(x: 1291, y: 1020, width: 30, height: 30)
        )
        try require(
            interleaved == .needsRearrangement && interleaved.needsGuidance,
            "Interleaved icons between toggle and main icon must require rearrangement"
        )
        try require(
            MenuBarCollapseState.arrangement(
                separator: CGRect(x: 1225, y: 1020, width: 26, height: 30),
                toggle: CGRect(x: 1251, y: 1020, width: 36, height: 30),
                main: CGRect(x: 1287, y: 1020, width: 30, height: 30)
            ) == .ready,
            "Adjacent separator, toggle, and main icon must be ready"
        )
        try require(
            MenuBarCollapseState.arrangement(
                separator: CGRect(x: 1287, y: 1020, width: 26, height: 30),
                toggle: CGRect(x: 1251, y: 1020, width: 36, height: 30),
                main: CGRect(x: 1225, y: 1020, width: 30, height: 30)
            ) == .needsRearrangement,
            "Separator to the right of the main icon must require rearrangement"
        )
        try require(
            MenuBarCollapseState.arrangement(separator: nil, toggle: nil, main: nil) == .unavailable &&
            MenuBarCollapseState.arrangement(
                separator: CGRect(x: 1225, y: 1020, width: 0, height: 30),
                toggle: CGRect(x: 1251, y: 1020, width: 36, height: 30),
                main: CGRect(x: 1287, y: 1020, width: 30, height: 30)
            ) == .unavailable,
            "Missing or not-yet-laid-out status items must report unavailable"
        )
        // While collapsed the wide separator is ignored, but an interleaved
        // main icon must still be caught so guidance shows on launch-collapsed.
        try require(
            MenuBarCollapseState.arrangement(
                separator: CGRect(x: 100, y: 1020, width: 900, height: 30),
                toggle: CGRect(x: 1070, y: 1020, width: 36, height: 30),
                main: CGRect(x: 1291, y: 1020, width: 30, height: 30),
                ignoringSeparator: true
            ) == .needsRearrangement &&
            MenuBarCollapseState.arrangement(
                separator: nil,
                toggle: CGRect(x: 1251, y: 1020, width: 36, height: 30),
                main: CGRect(x: 1287, y: 1020, width: 30, height: 30),
                ignoringSeparator: true
            ) == .ready,
            "Collapsed layout must judge only the toggle to main icon gap"
        )
        // Dual-engine selection: macOS <= 26 always uses separator; macOS 27+ uses
        // native allow-list only when MenuBarClientCore is available.
        try require(
            MenuBarCollapseState.engineKind(osMajorVersion: 15, nativeAllowListAvailable: true) == .separator &&
            MenuBarCollapseState.engineKind(osMajorVersion: 26, nativeAllowListAvailable: true) == .separator &&
            MenuBarCollapseState.engineKind(osMajorVersion: 27, nativeAllowListAvailable: true) == .nativeAllowList &&
            MenuBarCollapseState.engineKind(osMajorVersion: 27, nativeAllowListAvailable: false) == .separator,
            "Engine selection must keep separator engine on macOS <= 26 and use native allow-list on macOS 27+ when available"
        )
        try require(
            MenuBarCollapseState.separatorCollapsedLength(screenWidths: [1440]) == 2880 &&
            MenuBarCollapseState.separatorCollapsedLength(screenWidths: [1440, 2560]) == 5120 &&
            MenuBarCollapseState.separatorCollapsedLength(screenWidths: [6000]) == 10_000 &&
            MenuBarCollapseState.separatorCollapsedLength(screenWidths: [180]) == 500,
            "Separator collapsed length must cover the widest display bounded to 500...10000"
        )
        try require(
            MenuBarCollapseState.isInApplicationsFolder(URL(fileURLWithPath: "/Applications/NookBox.app")) &&
            MenuBarCollapseState.isInApplicationsFolder(URL(fileURLWithPath: "/System/Applications/Test.app")) &&
            !MenuBarCollapseState.isInApplicationsFolder(URL(fileURLWithPath: "/Users/test/dist/NookBox.app")),
            "Applications folder check must accept /Applications and reject build directories"
        )
        let nestedRefusal = NSError(
            domain: "WrapperDomain",
            code: 99,
            userInfo: [
                NSUnderlyingErrorKey: NSError(
                    domain: "MenuBarClientCore.VisibilityRestrictionError",
                    code: 1
                )
            ]
        )
        try require(
            MenuBarCollapseState.isPermanentNativeRefusal(domain: "MenuBarClientCore.VisibilityRestrictionError", code: 1) &&
            MenuBarCollapseState.isPermanentNativeRefusal(domain: "MenuBarCore.VisibilityRestrictionXPCServerError", code: 2) &&
            MenuBarCollapseState.isPermanentNativeRefusal(nestedRefusal) &&
            !MenuBarCollapseState.isPermanentNativeRefusal(domain: "MenuBarClientCore.VisibilityRestrictionError", code: 99),
            "Permanent refusal detection must match direct and nested macOS 27.4+ entitlement errors"
        )
        let iconEntries: [MenuBarIconEntry] = [
            MenuBarIconEntry(bundleID: "com.left.app", frame: CGRect(x: 1100, y: 0, width: 24, height: 24)),
            MenuBarIconEntry(bundleID: "com.right.app", frame: CGRect(x: 1320, y: 0, width: 24, height: 24)),
            MenuBarIconEntry(bundleID: "com.straddle.app", frame: CGRect(x: 1150, y: 0, width: 24, height: 24)),
            MenuBarIconEntry(bundleID: "com.straddle.app", frame: CGRect(x: 1360, y: 0, width: 24, height: 24)),
            MenuBarIconEntry(bundleID: "com.otherdisplay.app", frame: CGRect(x: 2100, y: 0, width: 24, height: 24)),
            MenuBarIconEntry(bundleID: "com.apple.controlcenter", frame: CGRect(x: 1050, y: 0, width: 24, height: 24)),
            MenuBarIconEntry(bundleID: "dev.nookbox.screenshot", frame: CGRect(x: 1080, y: 0, width: 24, height: 24))
        ]
        let hiddenSet = MenuBarCollapseState.hiddenBundleIDs(
            items: iconEntries,
            boundaryMinX: 1290,
            screenMinX: 0,
            screenMaxX: 1680,
            ownBundleID: "dev.nookbox.screenshot"
        )
        let allowedList = MenuBarCollapseState.allowedBundleIDs(
            runningBundles: ["com.left.app", "com.right.app", "com.straddle.app", "com.noicon.app"],
            hiddenBundles: hiddenSet,
            ownBundleID: "dev.nookbox.screenshot"
        )
        try require(
            hiddenSet == ["com.left.app"] &&
            !allowedList.contains("com.left.app") &&
            allowedList.contains("com.right.app") &&
            allowedList.contains("com.straddle.app") &&
            allowedList.contains("com.noicon.app") &&
            allowedList.contains("dev.nookbox.screenshot") &&
            allowedList.contains("com.apple.controlcenter"),
            "Native allow-list filtering must hide only apps strictly left of NookBox on the same display"
        )
        let axRect = MenuBarCollapseState.cocoaRectToAXRect(
            CGRect(x: 1200, y: 1050, width: 44, height: 24),
            primaryScreenHeight: 1080
        )
        let unreadSummary = MenuBarCollapseState.unreadSummaryText([
            MenuBarUnreadItem(bundleID: "com.electron.lark", appName: "飞书", badgeLabel: "3"),
            MenuBarUnreadItem(bundleID: "com.tencent.xinWeChat", appName: "微信", badgeLabel: "•")
        ])
        try require(
            axRect == CGRect(x: 1200, y: 6, width: 44, height: 24) &&
            MenuBarCollapseState.isArrowSlotClick(localX: 8, buttonWidth: 52) &&
            !MenuBarCollapseState.isArrowSlotClick(localX: 34, buttonWidth: 52) &&
            MenuBarCollapseState.normalizedAppPath(URL(fileURLWithPath: "/Applications/WeChat.app/")) == "/Applications/WeChat.app" &&
            unreadSummary == "飞书 (3)、微信" &&
            MenuBarCollapseState.extractStatusLabel(["label": "2"]) == "2" &&
            MenuBarCollapseState.extractStatusLabel(["label": "99+"]) == "99+" &&
            MenuBarCollapseState.extractStatusLabel(["label": 5 as NSNumber]) == "5" &&
            MenuBarCollapseState.extractStatusLabel(["label": ""]) == nil &&
            MenuBarCollapseState.extractStatusLabel(["label": "0"]) == nil &&
            MenuBarCollapseState.parseMenuBarUnreadLabel("2") == "2" &&
            MenuBarCollapseState.parseMenuBarUnreadLabel("99+") == "99+" &&
            MenuBarCollapseState.parseMenuBarUnreadLabel("•") == "•" &&
            MenuBarCollapseState.parseMenuBarUnreadLabel("WeChat 2") == "2" &&
            MenuBarCollapseState.parseMenuBarUnreadLabel("微信 (3)") == "3" &&
            MenuBarCollapseState.parseMenuBarUnreadLabel("0") == nil &&
            MenuBarCollapseState.parseMenuBarUnreadLabel("7°C") == nil &&
            MenuBarCollapseState.parseMenuBarUnreadLabel("100%") == nil &&
            MenuBarCollapseState.parseMenuBarUnreadLabel("12:17") == nil &&
            MenuBarCollapseState.messagingBundleIDs.contains("com.tencent.xinWeChat") &&
            MenuBarCollapseState.messagingBundleIDs.contains("com.electron.lark") &&
            MenuBarCollapseState.isMessagingBundle("com.bytedance.macos.feishu") &&
            MenuBarCollapseState.isMessagingBundle("com.larksuite.larkApp") &&
            !MenuBarCollapseState.isMessagingBundle("com.bytedance.macos.feishu.helper") &&
            !MenuBarCollapseState.isMessagingBundle("com.tencent.inputmethod.wetype"),
            "Coordinate conversion, paired arrow hit-testing, path normalization, LaunchServices/menu-bar unread parsing, and summary formatting must be exact"
        )
        // iDock-style Dock window preview pure state and geometry checks.
        let previewState = DockPreviewState(
            isEnabled: true,
            hoverDelay: 0.01,
            thumbnailSize: .large,
            showMinimizedWindows: true,
            showWindowControls: true
        )
        try require(
            previewState.hoverDelay == 0.05 &&
            DockPreviewState.clampedHoverDelay(.nan) == DockPreviewState.defaultHoverDelay &&
            DockPreviewState.clampedHoverDelay(9.0) == 1.5,
            "DockPreviewState must clamp hover delays safely"
        )
        let screenFrame = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let bottomVisible = CGRect(x: 0, y: 70, width: 1440, height: 800)
        let leftVisible = CGRect(x: 68, y: 0, width: 1372, height: 870)
        let rightVisible = CGRect(x: 0, y: 0, width: 1372, height: 870)
        let hiddenVisible = CGRect(x: 0, y: 0, width: 1440, height: 870)
        try require(
            DockPreviewGeometry.detectEdge(screenFrame: screenFrame, visibleFrame: bottomVisible) == .bottom &&
            DockPreviewGeometry.detectEdge(screenFrame: screenFrame, visibleFrame: leftVisible) == .left &&
            DockPreviewGeometry.detectEdge(screenFrame: screenFrame, visibleFrame: rightVisible) == .right &&
            DockPreviewGeometry.detectEdge(screenFrame: screenFrame, visibleFrame: hiddenVisible) == nil &&
            DockPreviewGeometry.isCursorNearDock(cursor: CGPoint(x: 500, y: 30), screenFrame: screenFrame, visibleFrame: bottomVisible) &&
            !DockPreviewGeometry.isCursorNearDock(cursor: CGPoint(x: 500, y: 400), screenFrame: screenFrame, visibleFrame: bottomVisible) &&
            DockPreviewGeometry.isCursorNearDock(cursor: CGPoint(x: 500, y: 6), screenFrame: screenFrame, visibleFrame: hiddenVisible),
            "Dock edge detection and cursor proximity pre-filter must support bottom, left, right, and auto-hidden Dock"
        )
        let compactSizing = DockPreviewGeometry.panelSize(
            windowCount: 2, thumbnailSize: .medium, availableWidth: 1440, availableHeight: 800
        )
        let overflowSizing = DockPreviewGeometry.panelSize(
            windowCount: 12, thumbnailSize: .large, availableWidth: 1440, availableHeight: 800
        )
        try require(
            !compactSizing.usesScroll && overflowSizing.usesScroll && overflowSizing.size.width <= 1440 - 16,
            "Dock preview panel sizing must fit few windows cleanly and enable horizontal scrolling on overflow"
        )
        let originBottom = DockPreviewGeometry.panelOrigin(
            dockItemFrame: CGRect(x: 10, y: 4, width: 56, height: 56),
            panelSize: CGSize(width: 506, height: 230),
            screenVisibleFrame: bottomVisible,
            edge: .bottom
        )
        let originLeft = DockPreviewGeometry.panelOrigin(
            dockItemFrame: CGRect(x: 4, y: 300, width: 56, height: 56),
            panelSize: CGSize(width: 260, height: 230),
            screenVisibleFrame: leftVisible,
            edge: .left
        )
        try require(
            originBottom.x >= bottomVisible.minX + 8 &&
            originBottom.y >= bottomVisible.minY + 10 &&
            originLeft.x >= leftVisible.minX + 10 &&
            DockPreviewGeometry.axRectToCocoaRect(CGRect(x: 100, y: 840, width: 50, height: 50), primaryScreenHeight: 900) == CGRect(x: 100, y: 10, width: 50, height: 50) &&
            DockPreviewGeometry.aspectFitSize(content: CGSize(width: 1920, height: 1080), max: CGSize(width: 240, height: 150)) == CGSize(width: 240, height: 135) &&
            DockPreviewGeometry.shouldIncludeWindow(bounds: CGRect(x: 0, y: 0, width: 800, height: 600), layer: 0) &&
            !DockPreviewGeometry.shouldIncludeWindow(bounds: CGRect(x: 0, y: 0, width: 24, height: 24), layer: 0) &&
            !DockPreviewGeometry.shouldIncludeWindow(bounds: CGRect(x: 0, y: 0, width: 800, height: 600), layer: 25),
            "Dock preview panel placement, coordinate conversion, aspect fit, and window filtering must be exact"
        )
        // Quick URL launcher helper checks.
        try require(
            LauncherURLHelper.parse("github.com")?.absoluteString == "https://github.com" &&
            LauncherURLHelper.parse("https://docs.swift.org/swift-book")?.absoluteString == "https://docs.swift.org/swift-book" &&
            LauncherURLHelper.parse("localhost:3000")?.absoluteString == "http://localhost:3000" &&
            LauncherURLHelper.parse("127.0.0.1:8080/health")?.absoluteString == "http://127.0.0.1:8080/health" &&
            LauncherURLHelper.parse("notes.txt") == nil &&
            LauncherURLHelper.parse("AppModel.swift") == nil &&
            LauncherURLHelper.parse("/Users/test/file.txt") == nil &&
            LauncherURLHelper.parse("hello world") == nil &&
            LauncherURLHelper.displayHost(for: URL(string: "http://localhost:3000/api")!) == "localhost:3000",
            "LauncherURLHelper must recognize URLs, domains, and localhost while rejecting local filenames and plain text"
        )
        // Desktop organizer classification, collision handling, and searchable hotkey checks.
        try require(
            DesktopFileCategory.classify(fileName: "photo.PNG", isDirectory: false) == .images &&
            DesktopFileCategory.classify(fileName: "report.pdf", isDirectory: false) == .documents &&
            DesktopFileCategory.classify(fileName: "demo.mp4", isDirectory: false) == .media &&
            DesktopFileCategory.classify(fileName: "backup.zip", isDirectory: false) == .archives &&
            DesktopFileCategory.classify(fileName: "main.swift", isDirectory: false) == .code &&
            DesktopFileCategory.classify(fileName: "NookBox.app", isDirectory: true) == .apps &&
            DesktopFileCategory.classify(fileName: "Projects", isDirectory: true) == .folders &&
            !DesktopOrganizerLogic.shouldIncludeItem(name: ".DS_Store") &&
            !DesktopOrganizerLogic.shouldIncludeItem(name: DesktopOrganizerLogic.archiveRootFolderName) &&
            !DesktopOrganizerLogic.shouldIncludeItem(name: "file.crdownload") &&
            DesktopOrganizerLogic.shouldIncludeItem(name: "notes.txt") &&
            DesktopOrganizerLogic.uniqueDestinationURL(
                for: "notes.txt",
                in: URL(fileURLWithPath: "/tmp/archive"),
                existingNames: ["notes.txt", "notes (2).txt"]
            ).lastPathComponent == "notes (3).txt",
            "Desktop organizer classification, filtering, and collision-safe naming must be exact"
        )
        let screenVisible = NSRect(x: 100, y: 40, width: 1200, height: 800)
        let panelSize = NSSize(width: 390, height: 560)
        let leftOrb = NSRect(x: 112, y: 420, width: 44, height: 44)
        let rightOrb = NSRect(x: 1242, y: 420, width: 44, height: 44)
        let topLeftOrb = NSRect(x: 112, y: 790, width: 44, height: 44)
        let bottomRightOrb = NSRect(x: 1242, y: 50, width: 44, height: 44)
        let boardForLeftOrb = DesktopOrganizerLogic.boardFrame(
            relativeTo: leftOrb, panelSize: panelSize, within: screenVisible, gap: 10, edgePadding: 8
        )
        let boardForRightOrb = DesktopOrganizerLogic.boardFrame(
            relativeTo: rightOrb, panelSize: panelSize, within: screenVisible, gap: 10, edgePadding: 8
        )
        let boardForTopLeft = DesktopOrganizerLogic.boardFrame(
            relativeTo: topLeftOrb, panelSize: panelSize, within: screenVisible, gap: 10, edgePadding: 8
        )
        let boardForBottomRight = DesktopOrganizerLogic.boardFrame(
            relativeTo: bottomRightOrb, panelSize: panelSize, within: screenVisible, gap: 10, edgePadding: 8
        )
        try require(
            boardForLeftOrb.minX == leftOrb.maxX + 10 &&
            abs(boardForLeftOrb.midY - leftOrb.midY) < 0.01 &&
            boardForRightOrb.maxX == rightOrb.minX - 10 &&
            abs(boardForRightOrb.midY - rightOrb.midY) < 0.01 &&
            boardForTopLeft.maxY == screenVisible.maxY - 8 &&
            boardForTopLeft.minX == topLeftOrb.maxX + 10 &&
            boardForBottomRight.minY == screenVisible.minY + 8 &&
            boardForBottomRight.maxX == bottomRightOrb.minX - 10,
            "Desktop organizer board must follow the orb side (left->right, right->left) and clamp vertically inside visibleFrame"
        )
        let hotkeyHits = CustomHotkeyAction.matching("桌面", in: CustomHotkeyAction.allCases)
        let dockHits = CustomHotkeyAction.matching("dock", in: CustomHotkeyAction.allCases)
        let menuHits = CustomHotkeyAction.matching("菜单栏", in: CustomHotkeyAction.allCases)
        try require(
            hotkeyHits.contains(.toggleDesktopOrganizer) &&
            hotkeyHits.contains(.organizeDesktopNow) &&
            hotkeyHits.contains(.toggleDesktopIcons) &&
            dockHits.contains(.toggleDockPreview) &&
            menuHits.contains(.toggleMenuBarCollapse) &&
            Set(CustomHotkeyAction.allCases.map(\.hotkeyID)).count == CustomHotkeyAction.allCases.count,
            "All custom hotkey actions must have unique IDs and be searchable across newly added features"
        )
        try require(
            QuickLauncherTranslation.effectiveProvider(configured: .google, aiConfigured: false, aiHasCredentials: false) == .google &&
            QuickLauncherTranslation.effectiveProvider(configured: .youdao, aiConfigured: false, aiHasCredentials: false, youdaoReady: false) == .google &&
            QuickLauncherTranslation.effectiveProvider(configured: .youdao, aiConfigured: false, aiHasCredentials: false, youdaoReady: true) == .youdao &&
            QuickLauncherTranslation.effectiveProvider(configured: .baidu, aiConfigured: false, aiHasCredentials: false, baiduReady: false) == .google &&
            QuickLauncherTranslation.effectiveProvider(configured: .baidu, aiConfigured: false, aiHasCredentials: false, baiduReady: true) == .baidu &&
            QuickLauncherTranslation.effectiveProvider(configured: .tencent, aiConfigured: false, aiHasCredentials: false, tencentReady: false) == .google &&
            QuickLauncherTranslation.effectiveProvider(configured: .tencent, aiConfigured: false, aiHasCredentials: false, tencentReady: true) == .tencent &&
            QuickLauncherTranslation.effectiveProvider(configured: .ai, aiConfigured: true, aiHasCredentials: true) == .ai &&
            QuickLauncherTranslation.effectiveProvider(configured: .ai, aiConfigured: false, aiHasCredentials: false) == .google &&
            QuickLauncherTranslation.effectiveProvider(configured: .ai, aiConfigured: true, aiHasCredentials: false) == .google &&
            QuickLauncherTranslation.effectiveProvider(configured: .apple, aiConfigured: false, aiHasCredentials: false) == .apple,
            "Launcher variable-naming translation must follow configured provider order and fall back to Google when unconfigured"
        )
        // Youdao v3 input digest, SHA-256 signing, and response parsing
        try require(
            YoudaoTranslationService.inputDigest(for: "hello") == "hello" &&
            YoudaoTranslationService.inputDigest(for: "1234567890abcdefghijK") == "123456789021bcdefghijK",
            "Youdao input digest must preserve <=20 char strings and abbreviate longer strings"
        )
        let youdaoSig = YoudaoTranslationService.signature(
            appKey: "ak", appSecret: "as", text: "hello", salt: "salt", curtime: "1700000000"
        )
        try require(youdaoSig.count == 64 && youdaoSig == youdaoSig.lowercased(),
                    "Youdao v3 signature must be lowercase SHA-256 hex")
        let youdaoParsed = try YoudaoTranslationService.parseResponse(Data(#"{"errorCode":"0","translation":["你好"]}"#.utf8))
        try require(
            youdaoParsed == "你好" &&
            YoudaoTranslationService.languageCode(for: "zh-Hans") == "zh-CHS" &&
            YoudaoTranslationService.languageCode(for: "zh-Hant") == "zh-CHT",
            "Youdao language mapping and response parsing must work"
        )
        // Baidu MD5 signing and response parsing
        let baiduSig = BaiduTranslationService.signature(appID: "id", secretKey: "sk", text: "hello", salt: "12345")
        try require(baiduSig.count == 32 && baiduSig == baiduSig.lowercased(),
                    "Baidu signature must be lowercase MD5 hex")
        let baiduParsed = try BaiduTranslationService.parseResponse(Data(#"{"trans_result":[{"src":"Hello","dst":"你好"}]}"#.utf8))
        try require(
            baiduParsed == "你好" &&
            BaiduTranslationService.languageCode(for: "ja") == "jp" &&
            BaiduTranslationService.languageCode(for: "ko") == "kor" &&
            BaiduTranslationService.languageCode(for: "zh-Hant") == "cht",
            "Baidu language mapping and response parsing must work"
        )
        // Tencent TC3-HMAC-SHA256 authorization header and response parsing
        let tencentAuth = TencentTranslationService.authorizationHeader(
            secretID: "AKIDtest",
            secretKey: "secret",
            payload: Data(#"{"SourceText":"Hello","Source":"en","Target":"zh","ProjectId":0}"#.utf8),
            timestamp: 1_700_000_000
        )
        let tencentParsed = try TencentTranslationService.parseResponse(Data(#"{"Response":{"TargetText":"你好"}}"#.utf8))
        try require(
            tencentAuth.hasPrefix("TC3-HMAC-SHA256 Credential=AKIDtest/2023-11-14/tmt/tc3_request, SignedHeaders=content-type;host;x-tc-action, Signature=") &&
            tencentParsed == "你好" &&
            TencentTranslationService.languageCode(for: "zh-Hans") == "zh" &&
            TencentTranslationService.languageCode(for: "zh-Hant") == "zh-TW",
            "Tencent TC3 header, language mapping, and response parsing must work"
        )
        try require(
            !CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                layer: 0, alpha: 1, ownerPID: 42, ownPID: 42,
                ownerName: "NookBox", windowNumber: 12, excludedWindowIDs: [12], bounds: bounds
            ),
            "Explicitly excluded overlay window IDs must be rejected"
        )
        try require(
            CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                layer: 0, alpha: 1, ownerPID: 99, ownPID: 42,
                ownerName: "Safari", windowNumber: 13, excludedWindowIDs: [], bounds: bounds
            ),
            "Other app windows must remain selectable"
        )
        try require(
            !CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                layer: 0, alpha: 1, ownerPID: 1, ownPID: 42,
                ownerName: "Dock", windowNumber: 14, excludedWindowIDs: [], bounds: bounds
            ),
            "System chrome windows such as Dock must stay excluded"
        )
    }

    static func progressiveImageTranslationChecks() async throws {
        // 1. Streaming line parser must emit completed lines immediately and hold back trailing incomplete lines.
        let partial = ImageTranslationAI.parseCompletedLines("[[1]] 第一行\n[[2]] 第二")
        try require(partial == [1: "第一行"],
                    "Completed line 1 must emit while line 2 is still streaming: \(partial)")
        let twoLines = ImageTranslationAI.parseCompletedLines("[[1]] 第一行\n[[2]] 第二行\n[[3]] 第")
        try require(twoLines == [1: "第一行", 2: "第二行"],
                    "Completed lines 1 and 2 must both emit before line 3 finishes: \(twoLines)")

        // 2. AI SSE streaming must invoke onSegment row-by-row.
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockAIURLProtocol.self]
        let service = AITranslationService(session: URLSession(configuration: config))
        defer { MockAIURLProtocol.streamHandler = nil; MockAIURLProtocol.handler = nil }
        MockAIURLProtocol.streamHandler = { _ in
            let sse1 = "data: {\"choices\":[{\"delta\":{\"content\":\"[[1]] 第一行\\n\"}}]}\n\n"
            let sse2 = "data: {\"choices\":[{\"delta\":{\"content\":\"[[2]] 第二行\\n\"}}]}\n\n"
            let done = "data: [DONE]\n\n"
            return (200, "text/event-stream", [Data(sse1.utf8), Data(sse2.utf8), Data(done.utf8)])
        }
        let items = [
            ImageTranslationItem(index: 0, text: "First line"),
            ImageTranslationItem(index: 1, text: "Second line")
        ]
        let aiConfig = AITranslationConfiguration(
            baseURL: "https://api.example.com/v1", model: "test-model", instructions: "", api: .openAIChat
        )
        actor OrderRecorder {
            var entries: [(Int, String)] = []
            func record(_ index: Int, _ text: String) { entries.append((index, text)) }
        }
        let recorder = OrderRecorder()
        let aiResult = try await ImageTranslationAI.translate(
            items, source: "en", target: "zh-Hans",
            configuration: aiConfig, apiKey: "sk-test", service: service
        ) { index, text in
            await recorder.record(index, text)
        }
        let emitted = await recorder.entries
        try require(emitted.count == 2 && emitted[0] == (0, "第一行") && emitted[1] == (1, "第二行"),
                    "AI SSE streaming must emit rows in order: \(emitted)")
        try require(aiResult.translations == [0: "第一行", 1: "第二行"],
                    "AI progressive result map must contain both rows: \(aiResult)")

        // 3. Google progressive translation must invoke onItem per row.
        MockAIURLProtocol.streamHandler = nil
        MockAIURLProtocol.handler = { request in
            let url = request.url?.absoluteString ?? ""
            if url.contains("First") { return (200, Data(#"[[["第一行","First",null,null,10]]]"#.utf8)) }
            return (200, Data(#"[[["第二行","Second",null,null,10]]]"#.utf8))
        }
        let google = GoogleTranslationService(session: URLSession(configuration: config))
        let googleRecorder = OrderRecorder()
        let googleMap = try await google.translateProgressively(
            [(0, "First"), (1, "Second")], source: "en", target: "zh-Hans"
        ) { index, text in
            await googleRecorder.record(index, text)
        }
        let googleEmitted = await googleRecorder.entries
        try require(googleEmitted.count == 2 && googleMap == [0: "第一行", 1: "第二行"],
                    "Google progressive translation must emit each completed row: \(googleMap)")

        // 4. ProgressiveSession must update row 0 pixels before row 1, then update row 1.
        let twoRowFixture = translationFixture(
            background: CGColor(red: 1, green: 1, blue: 1, alpha: 1),
            ink: CGColor(red: 0, green: 0, blue: 0, alpha: 1)
        )
        let imgW = CGFloat(twoRowFixture.image.width)
        let imgH = CGFloat(twoRowFixture.image.height)
        let seg0 = ImageTextSegment(
            text: "Hello",
            lines: [CGRect(x: imgW * 0.05, y: imgH * 0.55, width: imgW * 0.45, height: imgH * 0.35)],
            lineTexts: ["Hello"]
        )
        let seg1 = ImageTextSegment(
            text: "World",
            lines: [CGRect(x: imgW * 0.05, y: imgH * 0.05, width: imgW * 0.45, height: imgH * 0.35)],
            lineTexts: ["World"]
        )
        let baseBytes = rgbaBytes(twoRowFixture.image)
        let session = try requireValue(
            ImageTranslationRenderer.ProgressiveSession(
                image: twoRowFixture.image, segments: [seg0, seg1], language: "zh-Hans"
            ),
            "ProgressiveSession must initialize"
        )
        let afterRow0 = try requireValue(session.apply(index: 0, translation: "你好"),
                                         "Applying row 0 must produce an image")
        let row0Bytes = rgbaBytes(afterRow0)
        try require(row0Bytes != baseBytes, "Row 0 render must update pixels immediately")
        let afterRow1 = try requireValue(session.apply(index: 1, translation: "世界"),
                                         "Applying row 1 must produce an image")
        let row1Bytes = rgbaBytes(afterRow1)
        try require(row1Bytes != row0Bytes, "Row 1 render must layer on top of row 0")

        // 5. AppModel.receiveImageTranslationSegment updates image live before batch finishes,
        // and cancelImageTranslation restores the original image.
        let suite = "NookBox.ProgressiveChecks.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        defaults.set(false, forKey: "autoOCR.v2")
        let blocks = [
            OCRTextBlock(text: "First row", box: CGRect(x: 0.1, y: 0.65, width: 0.6, height: 0.18)),
            OCRTextBlock(text: "Second row", box: CGRect(x: 0.1, y: 0.25, width: 0.6, height: 0.18))
        ]
        let model = AppModel(historyDirectory: folder, preferences: defaults, recognizeTextBlocks: { _ in blocks })
        model.translationProvider = .apple
        model.translateInstalledAppleBatch = { _ in nil }
        model.acceptImage(sample(), title: "Progressive")
        let original = try requireValue(model.image, "Original image required")
        let host = UUID()
        model.translateImageInPlace(hostID: host)
        try await waitUntil("Batch must arrive") { model.imageTranslationBatch != nil }
        let batch = try requireValue(model.imageTranslationBatch, "Batch required")
        model.receiveImageTranslationSegment(batch.id, index: 0, translation: "第一行")
        try await waitUntil("First row must render onto draft before batch completes") {
            model.image !== original && model.isTranslatingImage
        }
        model.cancelImageTranslation()
        let restored = (model.image === original, model.imageTranslation == nil, !model.isTranslatingImage)
        try require(restored.0 && restored.1 && restored.2,
                    "Cancelling mid-stream must restore the original image cleanly: \(restored)")
    }

    static func qrCodeEdgeCaseRecognitionChecks() throws {
        let url = "https://yyzk.jk366.net:8109/signContract/"
        // 1. Tight-cropped QR code (zero quiet zone)
        let tightOptions = QRCodeGenerator.Options(
            content: url, errorCorrection: .high, moduleStyle: .square, eyeStyle: .square,
            foregroundHex: "000000", backgroundHex: "FFFFFF", quietZoneModules: 0, exportSize: 320
        )
        let tightImage = try requireValue(QRCodeGenerator.render(options: tightOptions),
                                          "Tight QR code must render")
        let tightDecoded = QRCodeTools.codes(in: tightImage)
        try require(tightDecoded.contains(url),
                    "Tightly cropped QR without quiet zone must decode: \(tightDecoded)")

        // 2. Center logo + colored outer border (matching user's real-world QR code)
        let logoImg = NSImage(size: NSSize(width: 64, height: 64))
        logoImg.lockFocus()
        NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 64, height: 64).fill()
        NSColor.systemRed.setFill()
        NSRect(x: 24, y: 10, width: 16, height: 44).fill()
        NSRect(x: 10, y: 24, width: 44, height: 16).fill()
        logoImg.unlockFocus()
        let logoQR = try requireValue(QRCodeGenerator.render(options: QRCodeGenerator.Options(
            content: url, errorCorrection: .high, moduleStyle: .square, eyeStyle: .square,
            foregroundHex: "111827", backgroundHex: "FFFFFF", quietZoneModules: 1,
            exportSize: 336, logo: logoImg.cgImageValue, logoScale: 0.22
        )), "Logo QR must render")
        let logoDecoded = QRCodeTools.codes(in: logoQR)
        try require(logoDecoded.contains(url),
                    "Center-logo QR with tight margin must decode: \(logoDecoded)")

        // 3. Inverted luminance (white modules on dark background)
        let invertedQR = try requireValue(QRCodeGenerator.render(options: QRCodeGenerator.Options(
            content: url, errorCorrection: .medium, moduleStyle: .square, eyeStyle: .square,
            foregroundHex: "FFFFFF", backgroundHex: "111827", quietZoneModules: 2, exportSize: 320
        )), "Inverted QR must render")
        let invertedDecoded = QRCodeTools.codes(in: invertedQR)
        try require(invertedDecoded.contains(url),
                    "Inverted-color QR must decode: \(invertedDecoded)")

        // 4. Plain solid image has no QR code
        let blank = try requireValue(sample().cgImageValue, "Sample CGImage required")
        try require(QRCodeTools.codes(in: blank).isEmpty, "Plain non-QR image must return empty")
    }

    static func qrCodeGeneratorChecks() throws {
        let target = "https://github.com/youcanyoudonocannobb/NookBox"
        let matrix = try requireValue(QRCodeGenerator.matrix(for: target, correctionLevel: .high),
                                      "QR matrix must be generated")
        try require(matrix.count >= 21 && matrix.allSatisfy { $0.count == matrix.count },
                    "QR matrix dimensions must be valid: \(matrix.count)")

        // All module styles & eye styles must render and round-trip scan cleanly.
        for moduleStyle in QRCodeGenerator.ModuleStyle.allCases {
            for eyeStyle in QRCodeGenerator.EyeStyle.allCases {
                let opts = QRCodeGenerator.Options(
                    content: target, errorCorrection: .high,
                    moduleStyle: moduleStyle, eyeStyle: eyeStyle,
                    foregroundHex: "0C6EF3", backgroundHex: "FFFFFF",
                    quietZoneModules: 3, exportSize: 512
                )
                let rendered = try requireValue(QRCodeGenerator.render(options: opts),
                                                "Style \(moduleStyle)/\(eyeStyle) must render")
                try require(rendered.width == 512 && rendered.height == 512,
                            "Rendered PNG must match requested exportSize")
                let decoded = QRCodeTools.codes(in: rendered)
                try require(decoded.contains(target),
                            "Generated \(moduleStyle)/\(eyeStyle) QR must be scannable: \(decoded)")
            }
        }

        // Caption + embedded PNG logo + vector SVG export
        let badgeLogo = NSImage(size: NSSize(width: 48, height: 48))
        badgeLogo.lockFocus()
        NSColor.systemBlue.setFill(); NSRect(x: 0, y: 0, width: 48, height: 48).fill()
        badgeLogo.unlockFocus()
        let decorated = QRCodeGenerator.Options(
            content: target, errorCorrection: .high, moduleStyle: .rounded, eyeStyle: .rounded,
            foregroundHex: "111827", backgroundHex: "FFFFFF", quietZoneModules: 3, exportSize: 512,
            logo: badgeLogo.cgImageValue, logoPNGData: badgeLogo.pngData, logoScale: 0.2,
            caption: "扫码查看 <NookBox>"
        )
        let withCaption = try requireValue(QRCodeGenerator.render(options: decorated),
                                           "Caption + logo QR must render")
        try require(withCaption.width == 512 && withCaption.height > 512,
                    "Caption must extend output height cleanly")
        try require(QRCodeTools.codes(in: withCaption).contains(target),
                    "Logo + caption QR must stay scannable")
        let svg = try requireValue(QRCodeGenerator.svg(options: decorated),
                                   "Vector SVG must generate")
        try require(svg.contains("<svg ") && svg.contains("data:image/png;base64,") &&
                    svg.contains("扫码查看 &lt;NookBox&gt;") && svg.hasSuffix("</svg>"),
                    "SVG must include embedded base64 logo and escaped caption")

        // Contrast & URL suggestion helpers
        let highContrast = QRCodeGenerator.contrastRatio(foregroundHex: "000000", backgroundHex: "FFFFFF")
        let lowContrast = QRCodeGenerator.contrastRatio(foregroundHex: "DDDDDD", backgroundHex: "FFFFFF")
        try require(highContrast > 20.0 && lowContrast < 2.0,
                    "Contrast helper must separate dark vs washed-out combos: \(highContrast), \(lowContrast)")
        try require(QRCodeGenerator.normalizedURLSuggestion(for: "cli.im/url") == "https://cli.im/url" &&
                    QRCodeGenerator.normalizedURLSuggestion(for: "https://cli.im") == nil &&
                    QRCodeGenerator.normalizedURLSuggestion(for: "plain text words") == nil,
                    "URL suggestion must only prompt for scheme-less domains")
    }

    static func launcherLocalFileSearchChecks() async throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("NookBoxFileSearch.\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }
        let fm = FileManager.default
        try fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let docsDir = tempRoot.appendingPathComponent("设计素材", isDirectory: true)
        let nodeModules = tempRoot.appendingPathComponent("node_modules", isDirectory: true)
        let gitDir = tempRoot.appendingPathComponent(".git", isDirectory: true)
        try fm.createDirectory(at: docsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: nodeModules, withIntermediateDirectories: true)
        try fm.createDirectory(at: gitDir, withIntermediateDirectories: true)
        try Data("pdf".utf8).write(to: tempRoot.appendingPathComponent("ProjectReport_2026.pdf"))
        try Data("xlsx".utf8).write(to: docsDir.appendingPathComponent("项目预算表.xlsx"))
        try Data("junk".utf8).write(to: nodeModules.appendingPathComponent("ProjectReport_junk.js"))
        try Data("junk".utf8).write(to: gitDir.appendingPathComponent("ProjectReport_git"))

        // English substring + exclusion of node_modules / .git
        let englishHits = await LauncherIndex.searchFiles("ProjectReport", limit: 10, scopes: [tempRoot])
        try require(englishHits.map(\.title) == ["ProjectReport_2026.pdf"],
                    "Must find matching file and skip node_modules/.git: \(englishHits.map(\.title))")

        // Multi-token query
        let multiToken = await LauncherIndex.searchFiles("project 2026", limit: 10, scopes: [tempRoot])
        try require(multiToken.first?.title == "ProjectReport_2026.pdf",
                    "Multi-token filename search must match: \(multiToken.map(\.title))")

        // Single-character Chinese query
        try require(LauncherIndex.shouldSearchFiles(for: "预") && !LauncherIndex.shouldSearchFiles(for: "a") &&
                    LauncherIndex.shouldSearchFiles(for: "a", allowSingleCharacter: true),
                    "Single CJK character and file-mode 1-char query must trigger file search")
        let cjkHits = await LauncherIndex.searchFiles("预", limit: 10, scopes: [tempRoot])
        try require(cjkHits.first?.title == "项目预算表.xlsx",
                    "Single Chinese character must find Chinese filename: \(cjkHits.map(\.title))")

        // Pinyin and initials query for Chinese filename
        let pinyinHits = await LauncherIndex.searchFiles("yusuan", limit: 10, scopes: [tempRoot])
        try require(pinyinHits.first?.title == "项目预算表.xlsx",
                    "Pinyin query must find Chinese filename: \(pinyinHits.map(\.title))")
        let initialHits = await LauncherIndex.searchFiles("xmysb", limit: 10, scopes: [tempRoot])
        try require(initialHits.first?.title == "项目预算表.xlsx",
                    "Pinyin initials query must find Chinese filename: \(initialHits.map(\.title))")

        // Folder search
        let folderHits = await LauncherIndex.searchFiles("设计", limit: 10, scopes: [tempRoot])
        try require(folderHits.first?.title == "设计素材" && folderHits.first?.kind == .folder,
                    "Local search must also return matching folders: \(folderHits)")

        // Spotlight predicate escaping, exclusion filter & path abbreviation
        let pred = LauncherIndex.spotlightPredicate(for: "a'b*c report")
        try require(pred == "kMDItemFSName == '*a\\'b\\*c*'cd && kMDItemFSName == '*report*'cd",
                    "Spotlight predicate must escape metacharacters and join tokens: \(String(describing: pred))")
        try require(LauncherIndex.isExcludedFilePath("/Users/demo/Library/Caches/a", homePath: "/Users/demo") &&
                    LauncherIndex.isExcludedFilePath("/System/Library/CoreServices/x", homePath: "/Users/demo") &&
                    LauncherIndex.isExcludedFilePath("/Users/demo/app/node_modules/x.js", homePath: "/Users/demo") &&
                    !LauncherIndex.isExcludedFilePath("/Users/demo/Documents/a.pdf", homePath: "/Users/demo"),
                    "Exclusion filter must reject system/Library/node_modules and keep user docs")
        try require(LauncherIndex.abbreviatedPath("/Users/demo/Desktop/Work", homePath: "/Users/demo") == "~/Desktop/Work" &&
                    LauncherIndex.abbreviatedPath("/Users/demo", homePath: "/Users/demo") == "~",
                    "Path abbreviation must shorten home directory to ~")
    }

    static func rightClickSelectionCaptureChecks() throws {
        let popupLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let menuBounds = CGRect(x: 300, y: 200, width: 190, height: 240)
        try require(
            CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                layer: popupLayer, alpha: 1, ownerPID: 99, ownPID: 42,
                ownerName: "Finder", windowNumber: 20, excludedWindowIDs: [], bounds: menuBounds
            ),
            "External app right-click popup menus must be selectable as window candidates"
        )
        try require(
            !CaptureSelectionGeometry.shouldIncludeWindowCandidate(
                layer: popupLayer, alpha: 1, ownerPID: 42, ownPID: 42,
                ownerName: "NookBox", windowNumber: 21, excludedWindowIDs: [], bounds: menuBounds
            ),
            "NookBox's own popup menu must stay excluded from window candidates"
        )
        try require(
            CaptureSelectionGeometry.shouldFreezeScreenForSelection(hasRegionCallback: false) &&
            !CaptureSelectionGeometry.shouldFreezeScreenForSelection(hasRegionCallback: true),
            "Screenshot/OCR/translate must freeze displays while recording/scroll stays live"
        )
        try require(
            !CaptureSelectionGeometry.shouldActivateAppForSelection(
                hasFrozenSnapshots: true, targetApplicationIsNil: false, hasExternalPopupMenu: false
            ) &&
            CaptureSelectionGeometry.shouldActivateAppForSelection(
                hasFrozenSnapshots: true, targetApplicationIsNil: false, hasExternalPopupMenu: true
            ) &&
            CaptureSelectionGeometry.shouldActivateAppForSelection(
                hasFrozenSnapshots: false, targetApplicationIsNil: false, hasExternalPopupMenu: true
            ) &&
            CaptureSelectionGeometry.shouldActivateAppForSelection(
                hasFrozenSnapshots: false, targetApplicationIsNil: true, hasExternalPopupMenu: false
            ) &&
            !CaptureSelectionGeometry.shouldActivateAppForSelection(
                hasFrozenSnapshots: false, targetApplicationIsNil: false, hasExternalPopupMenu: false
            ),
            "Normal frozen screenshots must stay non-activating for Stage Manager, activating only for NookBox windows or open external popup menus"
        )

        // Focus must be handed back before hiding the fullscreen capture overlay
        // on both confirm (✓) and user cancel (Esc/✕), but skipped when pinning.
        let model = AppModel()
        var events: [String] = []
        model.publishImage = { _ in }
        model.didCopyCapture = { events.append("restoreCopy") }
        model.didDiscardCapture = { events.append("restoreDiscard") }
        model.closeCaptureOverlay = { events.append("closeOverlay") }
        model.pinImage = { _, _ in events.append("pin") }
        let sample = NSImage(size: NSSize(width: 40, height: 40))
        model.acceptImage(sample, title: "test", inlineRect: CGRect(x: 10, y: 10, width: 40, height: 40), presentEditor: false)
        model.confirmDraft()
        try require(events == ["restoreCopy", "closeOverlay"],
                    "Confirming a capture must restore focus before ordering out the overlay, got \(events)")
        events.removeAll()
        model.acceptImage(sample, title: "test", inlineRect: CGRect(x: 10, y: 10, width: 40, height: 40), presentEditor: false)
        model.discardDraft()
        try require(events == ["restoreDiscard", "closeOverlay"],
                    "Cancelling a capture must restore focus before ordering out the overlay, got \(events)")
        events.removeAll()
        model.acceptImage(sample, title: "test", inlineRect: CGRect(x: 10, y: 10, width: 40, height: 40), presentEditor: false)
        model.requestPin()
        try require(events == ["closeOverlay", "pin"],
                    "Pinning a capture must not steal focus back to the previous app, got \(events)")
    }

    static func launcherMultiMonitorPlacementChecks() throws {
        let primaryFrame = CGRect(x: 0, y: 0, width: 1680, height: 1050)
        let primaryVisible = CGRect(x: 0, y: 40, width: 1680, height: 985)
        let rightFrame = CGRect(x: 1680, y: 0, width: 2560, height: 1440)
        let rightVisible = CGRect(x: 1680, y: 0, width: 2560, height: 1415)
        let leftFrame = CGRect(x: -1920, y: -120, width: 1920, height: 1080)
        let leftVisible = CGRect(x: -1920, y: -120, width: 1920, height: 1055)
        let allFrames = [primaryFrame, rightFrame, leftFrame]
        let allVisible = [primaryVisible, rightVisible, leftVisible]
        let size = CGSize(width: 640, height: 66)

        // Screen lookup: interior, negative display, inclusive right/top edges, and nearest fallback.
        try require(
            LauncherWindowGeometry.screenFrame(containing: CGPoint(x: 2400, y: 700), in: allFrames) == rightFrame,
            "Cursor on right monitor must resolve to right display"
        )
        try require(
            LauncherWindowGeometry.screenFrame(containing: CGPoint(x: -500, y: 200), in: allFrames) == leftFrame,
            "Cursor on negative-coordinate left monitor must resolve to left display"
        )
        try require(
            LauncherWindowGeometry.screenFrame(containing: CGPoint(x: rightFrame.maxX, y: rightFrame.maxY), in: allFrames) == rightFrame,
            "Cursor on inclusive top-right boundary must still resolve to right display"
        )
        try require(
            LauncherWindowGeometry.screenFrame(containing: CGPoint(x: 4250, y: 700), in: allFrames) == rightFrame,
            "Slightly out-of-bounds cursor must fall back to nearest display instead of primary"
        )

        // Dragged anchor on primary screen must NOT pull the launcher away when cursor is on right/left monitor.
        let primaryAnchor = LauncherWindowGeometry.Anchor(midX: 540, topY: 676)
        let onRight = LauncherWindowGeometry.initialFrame(
            size: size,
            defaultVisibleFrame: rightVisible,
            allVisibleFrames: allVisible,
            savedAnchor: primaryAnchor
        )
        try require(
            abs(onRight.frame.midX - rightVisible.midX) < 0.5 &&
            abs(onRight.topEdge - (rightVisible.maxY - 24)) < 0.5,
            "Launcher must open on cursor's secondary monitor instead of primary's saved anchor: \(onRight)"
        )

        // Even when primary's saved anchor is within 120px of the seam with the right monitor,
        // opening on the right monitor must not leak across the seam.
        let nearSeamAnchor = LauncherWindowGeometry.Anchor(midX: 1620, topY: 676)
        let onRightNearSeam = LauncherWindowGeometry.initialFrame(
            size: size,
            defaultVisibleFrame: rightVisible,
            allVisibleFrames: allVisible,
            savedAnchor: nearSeamAnchor
        )
        try require(
            abs(onRightNearSeam.frame.midX - rightVisible.midX) < 0.5,
            "Saved anchor near primary's right edge must not bleed onto adjacent monitor: \(onRightNearSeam)"
        )

        // Returning to primary screen still restores primary's saved drag anchor.
        let backOnPrimary = LauncherWindowGeometry.initialFrame(
            size: size,
            defaultVisibleFrame: primaryVisible,
            allVisibleFrames: allVisible,
            savedAnchor: primaryAnchor
        )
        try require(
            abs(backOnPrimary.frame.midX - primaryAnchor.midX) < 0.5 &&
            abs(backOnPrimary.topEdge - primaryAnchor.topY) < 0.5,
            "Opening back on primary monitor should still restore its saved anchor: \(backOnPrimary)"
        )

        // Opening on negative-coordinate monitor centers on that monitor.
        let onLeft = LauncherWindowGeometry.initialFrame(
            size: size,
            defaultVisibleFrame: leftVisible,
            allVisibleFrames: allVisible,
            savedAnchor: primaryAnchor
        )
        try require(
            abs(onLeft.frame.midX - leftVisible.midX) < 0.5 &&
            abs(onLeft.topEdge - (leftVisible.maxY - 24)) < 0.5,
            "Launcher must open on negative-coordinate monitor under cursor: \(onLeft)"
        )
    }

    static func launcherSystemPowerActionChecks() throws {
        let expectedTop: [(String, SystemPowerAction)] = [
            ("睡眠", .sleep),
            ("休眠", .sleep),
            ("sleep", .sleep),
            ("sm", .sleep),
            ("睡", .sleep),
            ("关机", .shutDown),
            ("shutdown", .shutDown),
            ("shut down", .shutDown),
            ("gj", .shutDown),
            ("关", .shutDown),
            ("重启", .restart),
            ("restart", .restart),
            ("reboot", .restart),
            ("cq", .restart),
            ("锁屏", .lockScreen),
            ("lock", .lockScreen),
            ("lock screen", .lockScreen),
            ("sp", .lockScreen),
            ("息屏", .sleepDisplay),
            ("熄屏", .sleepDisplay),
            ("xp", .sleepDisplay),
            ("注销", .logOut),
            ("退出登录", .logOut),
            ("logout", .logOut),
            ("log out", .logOut),
            ("zx", .logOut),
            ("屏保", .screenSaver),
            ("screensaver", .screenSaver),
            ("pb", .screenSaver),
            ("废纸篓", .emptyTrash),
            ("清空废纸篓", .emptyTrash),
            ("trash", .emptyTrash),
            ("empty trash", .emptyTrash),
            ("fzl", .emptyTrash)
        ]
        for (query, expected) in expectedTop {
            let matches = SystemPowerAction.matches(for: query)
            try require(
                matches.first?.action == expected && matches.first?.isHighPriority == true,
                "Query '\(query)' must match \(expected) with high priority, got \(matches)"
            )
        }

        // Power group query surfaces sleep, shutDown, and restart together.
        let powerGroup = Set(SystemPowerAction.matching("电源"))
        try require(
            powerGroup.isSuperset(of: [.sleep, .shutDown, .restart]),
            "Query '电源' must surface sleep, shutDown, and restart: \(powerGroup)"
        )

        // Single ASCII letters must stay free for normal app search (Safari, Chrome, etc.),
        // and `xm` must stay free for RandomDataType.name (`姓名`).
        for ignored in ["", " ", "s", "g", "l", "r", "xm"] {
            try require(
                SystemPowerAction.matching(ignored).isEmpty,
                "Query '\(ignored)' must not trigger system power commands"
            )
        }

        // Two-letter ASCII prefix matches exist but stay below apps (not high priority).
        let slMatches = SystemPowerAction.matches(for: "sl")
        try require(
            slMatches.first?.action == .sleep && slMatches.first?.isHighPriority == false,
            "Prefix 'sl' should match sleep at low priority so apps like Slack stay first: \(slMatches)"
        )

        // Destructive commands require confirmation; reversible ones execute immediately.
        let safeActions: [SystemPowerAction] = [.sleep, .lockScreen, .sleepDisplay, .screenSaver]
        let destructiveActions: [SystemPowerAction] = [.shutDown, .restart, .logOut, .emptyTrash]
        for action in safeActions {
            try require(!action.requiresConfirmation && !action.isDestructive,
                        "\(action) should not require confirmation")
        }
        for action in destructiveActions {
            try require(action.requiresConfirmation && action.isDestructive,
                        "\(action) must require confirmation")
        }
    }

    static func screenColorPickerFormatterChecks() throws {
        let brandBlue = NSColor(srgbRed: 12.0 / 255.0, green: 110.0 / 255.0, blue: 243.0 / 255.0, alpha: 1.0)
        try require(ScreenColorPickerFormatter.hexString(from: brandBlue) == "#0C6EF3",
                    "sRGB color should format as uppercase #RRGGBB")
        try require(ScreenColorPickerFormatter.rgbString(from: brandBlue) == "rgb(12, 110, 243)",
                    "sRGB color should format as rgb(r, g, b)")

        let white = NSColor(white: 1.0, alpha: 1.0)
        try require(ScreenColorPickerFormatter.hexString(from: white) == "#FFFFFF",
                    "grayscale white should convert cleanly to #FFFFFF")
        let black = NSColor(white: 0.0, alpha: 1.0)
        try require(ScreenColorPickerFormatter.hexString(from: black) == "#000000",
                    "grayscale black should convert cleanly to #000000")

        let wideGamutRed = NSColor(displayP3Red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)
        let p3Hex = ScreenColorPickerFormatter.hexString(from: wideGamutRed) ?? ""
        try require(!p3Hex.isEmpty, "Display P3 color should convert into sRGB hex")
        try require(p3Hex.hasPrefix("#") && p3Hex.count == 7,
                    "Display P3 color should clamp into a valid 7-char #RRGGBB string, got \(p3Hex)")

        // Compact loupe stays nimble and flips cleanly near screen edges.
        try require(ScreenColorLoupeGeometry.cardSize.width <= 110 && ScreenColorLoupeGeometry.cardSize.height <= 140,
                    "Screen color picker loupe should stay compact (got \(ScreenColorLoupeGeometry.cardSize))")
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let nearRightBottom = ScreenColorLoupeGeometry.loupeRect(for: CGPoint(x: 1420, y: 20), in: bounds)
        try require(nearRightBottom.maxX <= bounds.maxX - 8 && nearRightBottom.minY >= bounds.minY + 8,
                    "Loupe must flip inside bounds near right/bottom edges (got \(nearRightBottom))")
        let topLeftPixel = ScreenColorLoupeGeometry.pixelCoordinate(
            for: CGPoint(x: 0, y: 900), viewSize: CGSize(width: 1440, height: 900),
            bitmapWidth: 2880, bitmapHeight: 1800
        )
        try require(topLeftPixel.x == 0 && topLeftPixel.y == 0,
                    "AppKit top-left point must map to bitmap (0, 0), got \(topLeftPixel)")

        // Overlay panel must stay transparent, non-activating, and animation-free
        // so launching the eyedropper never shakes or steals focus from other apps.
        let dirty = ScreenColorLoupeGeometry.loupeDirtyRect(for: CGPoint(x: 700, y: 450), in: bounds)
        try require(bounds.contains(dirty) && dirty.width < 220 && dirty.height < 240,
                    "Loupe dirty rect should stay bounded around the card (got \(dirty))")
        let overlayPanel = ScreenColorPickerController.makeOverlayPanel(for: bounds)
        try require(overlayPanel.styleMask.contains(.nonactivatingPanel),
                    "Color picker overlay must be a non-activating panel")
        try require(!overlayPanel.isOpaque && overlayPanel.backgroundColor == .clear,
                    "Color picker overlay must stay transparent so live windows never redraw or flash")
        try require(overlayPanel.animationBehavior == .none && !overlayPanel.hasShadow && !overlayPanel.isMovable,
                    "Color picker overlay must disable window animations, shadow, and dragging")
        try require(!overlayPanel.ignoresMouseEvents,
                    "Color picker overlay must still intercept clicks across the screen")
    }

    static func qrResultPopoverPlacementChecks() throws {
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let panelSize = CGSize(width: 420, height: 112)
        let selection = CGRect(x: 340, y: 160, width: 420, height: 420)
        let toolbar = CGRect(x: 240, y: 100, width: 760, height: 46)

        // Plenty of room on the right -> must sit right of selection without overlapping it or toolbar.
        let rightOrigin = CaptureSelectionGeometry.qrResultOrigin(
            panelSize: panelSize, selection: selection, toolbar: toolbar,
            visible: visible, mouse: CGPoint(x: 750, y: 170)
        )
        let rightRect = CGRect(origin: rightOrigin, size: panelSize)
        try require(rightRect.minX >= selection.maxX + 10,
                    "QR popover should sit to the right of selection when room exists (got \(rightRect))")
        try require(!rightRect.intersects(selection) && !rightRect.intersects(toolbar),
                    "QR popover must not overlap selection or toolbar (got \(rightRect))")

        // Selection near right edge -> flips to the left of selection.
        let rightEdgeSelection = CGRect(x: 980, y: 160, width: 420, height: 420)
        let leftOrigin = CaptureSelectionGeometry.qrResultOrigin(
            panelSize: panelSize, selection: rightEdgeSelection, toolbar: toolbar,
            visible: visible, mouse: CGPoint(x: 1380, y: 170)
        )
        let leftRect = CGRect(origin: leftOrigin, size: panelSize)
        try require(leftRect.maxX <= rightEdgeSelection.minX - 10 && !leftRect.intersects(rightEdgeSelection),
                    "QR popover should flip left when selection is near right edge (got \(leftRect))")
    }

    static func pdfToolboxConvertAndEditChecks() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nookbox-pdf-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Convert Markdown + PNG image into a multi-page PDF.
        let mdURL = tempDir.appendingPathComponent("notes.md")
        try "# NookBox PDF\n\n- 文件转 PDF\n- 修改 PDF\n".write(to: mdURL, atomically: true, encoding: .utf8)

        let pngURL = tempDir.appendingPathComponent("sample.png")
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 320, pixelsHigh: 200,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
        )!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.systemBlue.setFill()
        NSRect(x: 0, y: 0, width: 320, height: 200).fill()
        NSGraphicsContext.restoreGraphicsState()
        try rep.representation(using: .png, properties: [:])!.write(to: pngURL)

        let combined = try PDFToolbox.convertFiles([mdURL, pngURL], pageSize: .a4Portrait)
        try require(combined.pageCount == 2, "Markdown + PNG should produce 2 pages (got \(combined.pageCount))")
        try require((combined.page(at: 0)?.string ?? "").contains("NookBox PDF"),
                    "Converted Markdown PDF should keep searchable text")

        // 2. Rotate, reorder, text annotation, watermark, metadata.
        PDFToolbox.rotatePage(in: combined, at: 0, deltaDegrees: 90)
        try require(combined.page(at: 0)?.rotation == 90, "Page 0 should rotate to 90 degrees")
        PDFToolbox.movePage(in: combined, from: 0, to: 1)
        try require(combined.page(at: 1)?.rotation == 90, "Moved page should carry its 90-degree rotation")

        let note = PDFToolbox.addTextAnnotation(
            to: combined, pageIndex: 0, text: "已审阅", fontSize: 18,
            color: .systemRed, anchor: .topRight
        )
        try require(note != nil && (combined.page(at: 0)?.annotations.count ?? 0) >= 1,
                    "FreeText annotation should attach to target page")

        let watermarked = try PDFToolbox.applyWatermark(
            to: combined, text: "CONFIDENTIAL", pageIndices: [0, 1]
        )
        try require(watermarked.pageCount == 2, "Watermarking must preserve page count")

        PDFToolbox.updateMetadata(of: watermarked, title: "Demo Title", author: "NookBox", subject: "Testing")
        let attrs = watermarked.documentAttributes ?? [:]
        try require(attrs[PDFDocumentAttribute.titleAttribute] as? String == "Demo Title",
                    "Metadata title should persist on PDFDocument")

        // 3. Page range parsing + extraction + delete protection.
        let indices = try PDFToolbox.parsePageRanges("1-2, 2", totalPages: 2)
        try require(indices == [0, 1], "Page range parser should deduplicate and convert to 0-based indices")
        let extracted = try PDFToolbox.extractPages(from: watermarked, zeroBasedIndices: [1])
        try require(extracted.pageCount == 1, "Extracting page 2 should yield a 1-page PDF")
        var threwLastPageError = false
        do {
            try PDFToolbox.deletePage(in: extracted, at: 0)
        } catch PDFToolboxError.cannotDeleteLastPage {
            threwLastPageError = true
        }
        try require(threwLastPageError, "Deleting the only remaining page must fail safely")
    }

    static func pdfContentEditChecks() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nookbox-pdf-content-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        func makePNG(_ color: NSColor, width: Int, height: Int) throws -> Data {
            let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
            )!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            color.setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
            NSGraphicsContext.restoreGraphicsState()
            return try requireValue(rep.representation(using: .png, properties: [:]), "PNG encoding failed")
        }

        func rasterContainsColor(
            _ raster: PDFPageRaster,
            in rect: CGRect,
            step: CGFloat = 0.6,
            match: (CGFloat, CGFloat, CGFloat) -> Bool
        ) -> Bool {
            let area = rect.intersection(raster.box)
            guard area.width > 1, area.height > 1 else { return false }
            var y = area.minY
            while y <= area.maxY {
                var x = area.minX
                while x <= area.maxX {
                    if let c = raster.color(at: CGPoint(x: x, y: y)), match(c.r, c.g, c.b) {
                        return true
                    }
                    x += step
                }
                y += step
            }
            return false
        }

        let mdURL = tempDir.appendingPathComponent("content.md")
        try "# Alpha Heading\n\nBeta body line for editing.\n".write(to: mdURL, atomically: true, encoding: .utf8)
        let redData = try makePNG(NSColor(srgbRed: 0.82, green: 0.15, blue: 0.15, alpha: 1), width: 240, height: 160)
        let greenData = try makePNG(NSColor(srgbRed: 0.10, green: 0.72, blue: 0.22, alpha: 1), width: 240, height: 160)
        let blueData = try makePNG(NSColor(srgbRed: 0.10, green: 0.30, blue: 0.85, alpha: 1), width: 80, height: 60)
        let redURL = tempDir.appendingPathComponent("red.png")
        let greenURL = tempDir.appendingPathComponent("green.png")
        try redData.write(to: redURL)
        try greenData.write(to: greenURL)

        let document = try PDFToolbox.convertFiles([mdURL, redURL, greenURL], pageSize: .a4Portrait)
        try require(document.pageCount == 3, "Expected 3 converted pages, got \(document.pageCount)")
        let textPage = try requireValue(document.page(at: 0), "Missing text page")
        let imagePage = try requireValue(document.page(at: 1), "Missing image page")
        let untouchedPage = try requireValue(document.page(at: 2), "Missing untouched page")

        // 1. Detect text lines and image XObjects with usable bounds/colors.
        var session = PDFEditSession()
        session.ensureDetected(page: textPage, pageIndex: 0)
        session.ensureDetected(page: imagePage, pageIndex: 1)
        let textState = session.pageState(0)
        try require(!textState.texts.isEmpty, "Markdown page should expose detected text lines")
        try require(textState.texts.contains { $0.text.contains("Alpha") },
                    "Detected text should include Alpha heading: \(textState.texts.map(\.text))")
        for text in textState.texts {
            try require(text.originalBounds != nil && text.bounds.width > 1 && text.bounds.height > 1,
                        "Detected text must carry original bounds: \(text.text)")
            try require(text.fontSize > 0 && text.originalFontSize > 0,
                        "Detected text must carry font size: \(text.text)")
            try require(text.backgroundHex.count == 6 && text.colorHex.count == 6,
                        "Detected text must carry sampled colors: \(text.backgroundHex) / \(text.colorHex)")
        }

        let imageState = session.pageState(1)
        let detectedImage = try requireValue(
            imageState.images.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }),
            "Image page should expose a detected image"
        )
        try require(detectedImage.originalBounds != nil, "Detected image must keep original bounds")
        try require(detectedImage.bounds.width > 40 && detectedImage.bounds.height > 40,
                    "Detected image bounds look too small: \(detectedImage.bounds)")
        try require(detectedImage.pixelSize?.width == 240 && detectedImage.pixelSize?.height == 160,
                    "Detected image pixel size mismatch: \(String(describing: detectedImage.pixelSize))")
        try require(detectedImage.pixelSize != nil, "Detected image should know pixel dimensions")

        // 2. Session page remapping keeps edits attached to the right pages.
        var remapped = session
        remapped.insertPages(count: 1, at: 0)
        try require(remapped.pageState(0).texts.isEmpty, "Inserted page should not inherit page 0 state")
        try require(!remapped.pageState(1).texts.isEmpty && !remapped.pageState(2).images.isEmpty,
                    "Inserted pages must shift existing page states")
        remapped.removePage(at: 0)
        try require(!remapped.pageState(0).texts.isEmpty && !remapped.pageState(1).images.isEmpty,
                    "Removing page state must shift keys back")
        var swapped = remapped
        swapped.movePage(from: 0, to: 1)
        try require(!swapped.pageState(1).texts.isEmpty && !swapped.pageState(0).images.isEmpty,
                    "Moving page state must swap with original pages")

        // 3. Modify existing text and insert new text.
        var editedText = textState
        guard let headingIndex = editedText.texts.firstIndex(where: { $0.text.contains("Alpha") }) else {
            throw FeatureFailure(message: "Missing Alpha heading element")
        }
        editedText.texts[headingIndex].text = "Updated Heading 内容"
        editedText.texts[headingIndex].fontSize = 26
        editedText.texts[headingIndex].colorHex = "E11D48"
        editedText.texts[headingIndex].isBold = true
        try require(editedText.texts[headingIndex].isModified, "Edited text should be marked modified")
        let insertedText = PDFEditableText(
            id: UUID(),
            bounds: CGRect(x: 60, y: 150, width: 260, height: 30),
            originalText: nil,
            originalBounds: nil,
            originalFontSize: 18,
            originalColorHex: "0C6EF3",
            originalBold: false,
            originalItalic: false,
            fontName: nil,
            text: "插入的新文字 Inserted",
            fontSize: 18,
            colorHex: "0C6EF3",
            isBold: false,
            isItalic: false,
            backgroundHex: "FFFFFF",
            isDeleted: false
        )
        editedText.texts.append(insertedText)
        session.pages[0] = editedText

        // Long text should wrap inside the page and grow vertically.
        let pageBounds = textPage.bounds(for: .mediaBox)
        let longText = String(repeating: "换行测试 Long paragraph ", count: 14)
        let longLayout = try requireValue(
            PDFEditRenderer.layoutText(
                text: longText,
                bounds: CGRect(x: 60, y: 380, width: 120, height: 20),
                fontSize: 16, colorHex: "111827", bold: false, italic: false,
                fontName: nil, pageBounds: pageBounds, isInserted: false
            ),
            "Long text layout should succeed"
        )
        try require(longLayout.frameRect.height > 40,
                    "Long text should grow vertically when wrapped: \(longLayout.frameRect)")
        try require(longLayout.frameRect.maxX <= pageBounds.maxX,
                    "Wrapped text must stay inside page bounds: \(longLayout.frameRect)")

        // Zooming in above 1x must still map the full page into the target rect.
        let zoomRect = CGRect(x: 15, y: 25, width: pageBounds.width * 1.8, height: pageBounds.height * 1.8)
        let zoomTransform = PDFEditRenderer.pageToRectTransform(for: textPage, rect: zoomRect)
        let mappedCorners = [
            CGPoint(x: pageBounds.minX, y: pageBounds.minY),
            CGPoint(x: pageBounds.maxX, y: pageBounds.minY),
            CGPoint(x: pageBounds.maxX, y: pageBounds.maxY),
            CGPoint(x: pageBounds.minX, y: pageBounds.maxY)
        ].map { $0.applying(zoomTransform) }
        let mappedXs: [CGFloat] = mappedCorners.map { $0.x }
        let mappedYs: [CGFloat] = mappedCorners.map { $0.y }
        let mappedBounds = CGRect(
            x: mappedXs.min() ?? 0, y: mappedYs.min() ?? 0,
            width: (mappedXs.max() ?? 0) - (mappedXs.min() ?? 0),
            height: (mappedYs.max() ?? 0) - (mappedYs.min() ?? 0)
        )
        try require(abs(mappedBounds.minX - zoomRect.minX) < 0.5
                        && abs(mappedBounds.minY - zoomRect.minY) < 0.5
                        && abs(mappedBounds.width - zoomRect.width) < 0.5
                        && abs(mappedBounds.height - zoomRect.height) < 0.5,
                    "Zoomed page transform should fill target rect above 1x: \(mappedBounds) vs \(zoomRect)")

        // 4. Replace/move an existing image and insert another image.
        var editedImagePage = imageState
        guard let imageIndex = editedImagePage.images.firstIndex(where: { $0.id == detectedImage.id }) else {
            throw FeatureFailure(message: "Missing detected image element")
        }
        let originalImageBounds = detectedImage.bounds
        editedImagePage.images[imageIndex].imageData = greenData
        editedImagePage.images[imageIndex].contentMode = .fill
        let shiftedBounds = originalImageBounds.offsetBy(
            dx: min(18, max(0, pageBounds.maxX - originalImageBounds.maxX - 4)),
            dy: -min(14, max(0, originalImageBounds.minY - pageBounds.minY - 4))
        )
        editedImagePage.images[imageIndex].bounds = shiftedBounds
        try require(editedImagePage.images[imageIndex].isModified, "Replaced image should be marked modified")
        let insertedImage = PDFEditableImage(
            id: UUID(),
            bounds: CGRect(x: 50, y: 50, width: 90, height: 68),
            originalBounds: nil,
            pixelSize: CGSize(width: 80, height: 60),
            originalPixelSize: nil,
            backgroundHex: "FFFFFF",
            imageData: blueData,
            originalData: nil,
            imageName: "blue.png",
            contentMode: .fit,
            isDeleted: false
        )
        editedImagePage.images.append(insertedImage)
        session.pages[1] = editedImagePage

        try require(session.hasChanges, "Session with edits should report changes")
        try require(session.modificationCount >= 4,
                    "Session should count edited/inserted elements, got \(session.modificationCount)")

        let greenNote = try requireValue(
            PDFToolbox.addTextAnnotation(
                to: document, pageIndex: 0, text: "批注", fontSize: 20,
                color: .systemGreen, anchor: .topRight
            ),
            "Adding a FreeText annotation to the edited page failed"
        )
        let greenNoteBounds = greenNote.bounds.insetBy(dx: -6, dy: -6)

        // 5. Flatten and verify rendered output.
        let flattened = try requireValue(PDFEditRenderer.flatten(document: document, session: session),
                                         "Flattening edited document failed")
        try require(flattened.pageCount == document.pageCount, "Flatten must preserve page count")
        let flatTextPage = try requireValue(flattened.page(at: 0), "Missing flattened text page")
        let flatImagePage = try requireValue(flattened.page(at: 1), "Missing flattened image page")
        let flatUntouchedPage = try requireValue(flattened.page(at: 2), "Missing untouched page")
        try require(flatUntouchedPage.string == untouchedPage.string,
                    "Untouched page should keep its text content")

        let flatTextString = flatTextPage.string ?? ""
        try require(flatTextString.contains("Updated Heading"),
                    "Flattened page should expose replacement text: \(flatTextString.prefix(160))")
        try require(flatTextString.contains("Inserted") || flatTextString.contains("插入的新文字"),
                    "Flattened page should expose inserted text: \(flatTextString.prefix(160))")

        let textRaster = try requireValue(PDFPageRaster.make(page: flatTextPage, requestedScale: 2.0),
                                          "Failed to rasterize flattened text page")
        let headingRect = PDFEditRenderer.displayBounds(
            for: editedText.texts[headingIndex], pageBounds: pageBounds
        ).insetBy(dx: -4, dy: -4)
        try require(rasterContainsColor(textRaster, in: headingRect) { r, g, b in
            r > 0.55 && r - g > 0.25 && r - b > 0.15
        }, "Replacement text should render in the chosen red color inside \(headingRect)")
        let insertedRect = PDFEditRenderer.displayBounds(for: insertedText, pageBounds: pageBounds).insetBy(dx: -4, dy: -4)
        try require(rasterContainsColor(textRaster, in: insertedRect) { r, g, b in
            b > 0.5 && b - r > 0.25
        }, "Inserted text should render in the chosen blue color inside \(insertedRect)")
        try require(rasterContainsColor(textRaster, in: greenNoteBounds) { r, g, b in
            g > 0.45 && g - r > 0.2 && g - b > 0.15
        }, "Flattened edited page should preserve annotations visually inside \(greenNoteBounds)")
        // Old heading area should be covered with background, not left as dark ink.
        let originalHeadingRect = try requireValue(editedText.texts[headingIndex].originalBounds, "Missing original heading bounds")
        let oldInk = try requireValue(
            PDFPageRaster.make(page: textPage, requestedScale: 2.0),
            "Failed to rasterize original text page"
        )
        try require(rasterContainsColor(oldInk, in: originalHeadingRect) { r, g, b in
            r < 0.35 && g < 0.35 && b < 0.35
        }, "Original heading should contain dark ink before editing")

        let imageRaster = try requireValue(PDFPageRaster.make(page: flatImagePage, requestedScale: 2.0),
                                           "Failed to rasterize flattened image page")
        let shiftedCenter = CGPoint(x: shiftedBounds.midX, y: shiftedBounds.midY)
        let centerColor = try requireValue(imageRaster.color(at: shiftedCenter),
                                           "Could not sample flattened image center")
        try require(centerColor.g > 0.45 && centerColor.g > centerColor.r + 0.2 && centerColor.g > centerColor.b + 0.2,
                    "Replaced image should render green at its new position, got \(centerColor)")
        let insertedImageCenter = CGPoint(x: insertedImage.bounds.midX, y: insertedImage.bounds.midY)
        let insertedImageColor = try requireValue(imageRaster.color(at: insertedImageCenter),
                                                  "Could not sample inserted image center")
        try require(insertedImageColor.b > 0.45 && insertedImageColor.b > insertedImageColor.r + 0.2,
                    "Inserted image should render blue, got \(insertedImageColor)")
        if shiftedBounds != originalImageBounds {
            let uncoveredPoint: CGPoint
            if shiftedBounds.minX > originalImageBounds.minX + 1 {
                uncoveredPoint = CGPoint(
                    x: (originalImageBounds.minX + shiftedBounds.minX) / 2,
                    y: originalImageBounds.midY
                )
            } else {
                uncoveredPoint = CGPoint(
                    x: originalImageBounds.midX,
                    y: (shiftedBounds.maxY + originalImageBounds.maxY) / 2
                )
            }
            let oldImageColor = try requireValue(imageRaster.color(at: uncoveredPoint),
                                                 "Could not sample old image position")
            try require(oldImageColor.r > 0.75 && oldImageColor.g > 0.75 && oldImageColor.b > 0.75,
                        "Old image position should be covered with sampled background, got \(oldImageColor)")
        }

        // Thumbnail preview should render edits too.
        let thumbnail = try requireValue(
            PDFEditRenderer.thumbnailImage(page: imagePage, pageState: editedImagePage, maxSize: CGSize(width: 200, height: 280)),
            "Edited thumbnail rendering failed"
        )
        try require(thumbnail.size.width > 0 && thumbnail.size.height > 0, "Thumbnail should have a valid size")

        // 6. Rotated pages keep rotation after flattening.
        guard let documentData = document.dataRepresentation(),
              let rotatedDocument = PDFDocument(data: documentData) else {
            throw FeatureFailure(message: "Could not duplicate document for rotation checks")
        }
        PDFToolbox.rotatePage(in: rotatedDocument, at: 1, deltaDegrees: 90)
        let rotatedPage = try requireValue(rotatedDocument.page(at: 1), "Missing rotated page")
        var rotatedSession = PDFEditSession()
        rotatedSession.ensureDetected(page: rotatedPage, pageIndex: 1)
        var rotatedState = rotatedSession.pageState(1)
        let rotatedImage = try requireValue(
            rotatedState.images.max(by: { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }),
            "Rotated page should still detect image bounds in unrotated page coordinates"
        )
        guard let rotatedImageIndex = rotatedState.images.firstIndex(where: { $0.id == rotatedImage.id }) else {
            throw FeatureFailure(message: "Missing rotated image element")
        }
        rotatedState.images[rotatedImageIndex].imageData = greenData
        rotatedSession.pages[1] = rotatedState
        let rotatedFlattened = try requireValue(
            PDFEditRenderer.flatten(document: rotatedDocument, session: rotatedSession),
            "Flattening a rotated page failed"
        )
        try require(rotatedFlattened.page(at: 1)?.rotation == 90,
                    "Flattened rotated page must keep 90-degree rotation")
        try require(rotatedFlattened.page(at: 1)?.bounds(for: .mediaBox).size == rotatedPage.bounds(for: .mediaBox).size,
                    "Flattened rotated page must keep its media box size")
        let flattenedRotatedPage = try requireValue(rotatedFlattened.page(at: 1), "Missing flattened rotated page")
        let rotatedDisplay = PDFEditRenderer.displaySize(for: flattenedRotatedPage)
        let rotatedWidth = max(1, Int(rotatedDisplay.width.rounded()))
        let rotatedHeight = max(1, Int(rotatedDisplay.height.rounded()))
        let rotatedTarget = CGRect(x: 0, y: 0, width: CGFloat(rotatedWidth), height: CGFloat(rotatedHeight))
        let rotatedTransform = PDFEditRenderer.pageToRectTransform(for: flattenedRotatedPage, rect: rotatedTarget)
        var rotatedPixels = [UInt8](repeating: 0, count: rotatedWidth * rotatedHeight * 4)
        let rotatedDrawn: Bool = rotatedPixels.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let context = CGContext(
                    data: base, width: rotatedWidth, height: rotatedHeight,
                    bitsPerComponent: 8, bytesPerRow: rotatedWidth * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ),
                  let cgPage = flattenedRotatedPage.pageRef else { return false }
            context.setFillColor(NSColor.white.cgColor)
            context.fill(rotatedTarget)
            context.concatenate(rotatedTransform)
            context.drawPDFPage(cgPage)
            return true
        }
        try require(rotatedDrawn, "Could not render flattened rotated page")
        let rotatedImageCenter = CGPoint(x: rotatedImage.bounds.midX, y: rotatedImage.bounds.midY)
            .applying(rotatedTransform)
        let rotatedPixelX = min(rotatedWidth - 1, max(0, Int(rotatedImageCenter.x)))
        let rotatedPixelY = min(rotatedHeight - 1, max(0, Int(rotatedImageCenter.y)))
        let rotatedRow = rotatedHeight - 1 - rotatedPixelY
        let rotatedOffset = (rotatedRow * rotatedWidth + rotatedPixelX) * 4
        let rotatedR = CGFloat(rotatedPixels[rotatedOffset]) / 255
        let rotatedG = CGFloat(rotatedPixels[rotatedOffset + 1]) / 255
        let rotatedB = CGFloat(rotatedPixels[rotatedOffset + 2]) / 255
        try require(rotatedG > 0.45 && rotatedG > rotatedR + 0.2 && rotatedG > rotatedB + 0.2,
                    "Replacement image on rotated page should render green at rotated display position: (\(rotatedR), \(rotatedG), \(rotatedB))")

        // 7. Deleting an original element fades it to background instead of keeping content.
        var deleteSession = PDFEditSession()
        deleteSession.ensureDetected(page: imagePage, pageIndex: 1)
        var deleteState = deleteSession.pageState(1)
        guard let deleteIndex = deleteState.images.firstIndex(where: { $0.bounds == detectedImage.bounds }) else {
            throw FeatureFailure(message: "Missing image to delete")
        }
        deleteState.images[deleteIndex].isDeleted = true
        deleteSession.pages[1] = deleteState
        let deletedFlattened = try requireValue(
            PDFEditRenderer.flatten(document: document, session: deleteSession),
            "Flattening a deleted image failed"
        )
        let deletedPage = try requireValue(deletedFlattened.page(at: 1), "Missing page after deletion flatten")
        let deletedRaster = try requireValue(PDFPageRaster.make(page: deletedPage, requestedScale: 2.0),
                                             "Failed to rasterize deleted image page")
        let deletedCenter = try requireValue(deletedRaster.color(at: CGPoint(x: originalImageBounds.midX, y: originalImageBounds.midY)),
                                             "Could not sample deleted image position")
        try require(deletedCenter.r > 0.75 && deletedCenter.g > 0.75 && deletedCenter.b > 0.75,
                    "Deleted image region should be covered with background, got \(deletedCenter)")
    }

    static func main() async {
        var checks: [(String, () async throws -> Void)] = [
            ("legacy_history_and_text_roundtrip", legacyMarks),
            ("annotation_sizes_use_points", annotationPointSizes),
            ("annotation_marks_can_be_moved", annotationMarksCanBeMoved),
            ("selected_marks_delete_nudge_restyle_and_reedit", selectedAnnotationEditing),
            ("selecting_a_mark_adopts_its_style", selectingMarkAdoptsItsStyle),
            ("typed_size_applies_before_canvas_click", typedSizeAppliesBeforeCanvasClick),
            ("hovering_marks_shows_edit_pointer", hoveringMarksShowsEditPointer),
            ("freehand_tools_draw_over_existing_marks", freehandToolsDrawOverExistingMarks),
            ("eyedropper_samples_clicked_pixel", eyedropperSamplesClickedPixel),
            ("portrait_text_size_matches_points", textSizeMatchesPointsInPortraitImages),
            ("status_menu_key_equivalents", menuKeyEquivalents),
            ("toolbar_popover_keys_reach_canvas", toolbarPopoverKeysReachCanvas),
            ("tool_shortcuts_follow_toolbar_order", toolShortcutsFollowToolbarOrder),
            ("text_field_grows_with_content", textFieldGrowsWithContent),
            ("text_editor_matches_committed_look", textEditorMatchesCommittedLook),
            ("text_size_steps_with_keyboard_and_wheel", textSizeStepsWithKeyboardAndWheel),
            ("scroll_capture_uses_theme_blue_border", scrollCaptureUsesThemeBlueBorder),
            ("text_annotation_export_pixels", textPixels),
            ("mosaic_changes_only_selected_pixels", mosaicPixels),
            ("advanced_annotation_styles", advancedAnnotationStyles),
            ("fixed_ratio_selection_geometry", fixedAspectSelection),
            ("cursor_anchored_zoom_and_limits", zoomGeometry),
            ("editor_close_translation_undo_and_record_actions", editorActions),
            ("apple_translation_and_menu_bar_defaults", defaultPreferences),
            ("cancel_and_escape_dismiss_draft_windows", draftCancellationDismissesWindows),
            ("text_translation_requires_explicit_entry", textTranslationRequiresExplicitEntry),
            ("draft_commits_only_after_confirmation", draftCommitIsTransactional),
            ("recording_stop_review_cancel_and_confirmation", recordingConfirmation),
            ("selection_handles_bounds_and_toolbar_placement", screenSelectionGeometry),
            ("retina_crop_and_annotation_screen_anchors", retinaCropAndMarkAnchors),
            ("adjusted_selection_remains_draft_and_reaches_recording", adjustedSelectionStaysDraft),
            ("text_only_windows_and_detected_language_defaults", textWindowsAndLanguageDefaults),
            ("annotation_toolkit_redo_and_language_swap", annotationToolkitAndLanguageSwap),
            ("recording_dimensions_are_encodable", recordingDimensions),
            ("unsaved_recording_survives_relaunch", recordingDraftRecovery),
            ("manual_hotkey_input_parser", manualHotkeyInput),
            ("selected_text_translation", selectedTextTranslation),
            ("ocr_copy_closes_after_success", ocrCopyClosesAfterSuccess),
            ("ai_translation_request_contract", aiTranslationRequests),
            ("ai_model_discovery", aiModelDiscovery),
            ("local_ai_settings", localAISettings),
            ("ai_protocol_auto_fallback", aiProtocolAutoFallback),
            ("ai_translation_server_error", aiTranslationErrors),
            ("ai_protocol_compatibility", aiProtocolCompatibility),
            ("image_translation_layout_and_language_plan", imageTranslationLayoutAndPlan),
            ("image_translation_ai_batches", imageTranslationAIBatches),
            ("image_translation_renderer_pixels", imageTranslationRendererPixels),
            ("image_translation_ink_metrics", imageTranslationInkMetrics),
            ("image_translation_row_styles", imageTranslationRowStyles),
            ("image_translation_editor_flow", imageTranslationEditorFlow),
            ("toolbox_encoding_and_decoding", toolboxEncodingAndDecoding),
            ("qr_code_recognition", qrCodeRecognition),
            ("launcher_codec_commands", launcherCodecCommands),
            ("variable_names_and_random_test_data", textToolboxGeneration),
            ("utools_launcher_color_timestamp_and_variable_styles", utoolsLauncherEnhancements),
            ("msnip_line_merge_appearance_and_hotkey_checks", msnipFeatureParityChecks),
            ("toolbox_json_syntax_highlighting_and_search", toolboxJSONSyntaxAndSearch),
            ("launcher_window_drag_anchor_and_resize_geometry", launcherWindowDragGeometryChecks),
            ("launcher_application_open_checks", launcherApplicationOpenChecks),
            ("google_translation_service_and_fallback", googleTranslationServiceChecks),
            ("own_window_capture_candidate_checks", ownWindowCaptureCandidateChecks),
            ("progressive_image_translation_checks", progressiveImageTranslationChecks),
            ("qr_code_edge_case_recognition_checks", qrCodeEdgeCaseRecognitionChecks),
            ("qr_code_generator_checks", qrCodeGeneratorChecks),
            ("launcher_local_file_search_checks", launcherLocalFileSearchChecks),
            ("right_click_selection_capture_checks", rightClickSelectionCaptureChecks),
            ("launcher_multi_monitor_placement_checks", launcherMultiMonitorPlacementChecks),
            ("launcher_system_power_action_checks", launcherSystemPowerActionChecks),
            ("screen_color_picker_formatter_checks", screenColorPickerFormatterChecks),
            ("qr_result_popover_placement_checks", qrResultPopoverPlacementChecks),
            ("pdf_toolbox_convert_and_edit_checks", pdfToolboxConvertAndEditChecks),
            ("pdf_content_edit_checks", pdfContentEditChecks),
            ("text_diff_and_json_repair_checks", textDiffAndJSONRepairChecks),
            ("code_converter_and_json_model_checks", codeConverterAndJSONModelChecks),
            ("image_watermark_add_and_remove_checks", imageWatermarkAddAndRemoveChecks),
            ("selection_pixel_alignment_checks", selectionPixelAlignmentChecks),
            ("selection_translation_outside_dismiss_checks", selectionTranslationOutsideDismissChecks),
            ("selection_ux_enhancement_checks", selectionUXEnhancementChecks),
            ("selection_resize_ergonomics_checks", selectionResizeErgonomicsChecks),
            ("launcher_system_settings_search_checks", launcherSystemSettingsSearchChecks),
            ("recording_audio_and_live_annotation_checks", recordingAudioAndLiveAnnotationChecks)
        ]
        if !ProcessInfo.processInfo.arguments.contains("--skip-video") { checks.append(("playable_mp4_and_animated_gif_export", movieAndGIF)) }
        var failures = 0
        for (name, run) in checks {
            do { try await run(); print("PASS \(name)") }
            catch { failures += 1; print("FAIL \(name): \(error.localizedDescription)") }
        }
        print("\(checks.count - failures)/\(checks.count) editor feature checks passed")
        exit(failures == 0 ? 0 : 1)
    }

    static func textDiffAndJSONRepairChecks() async throws {
        let diff = TextDiffTool.diff(left: "line1\nline2\nline3", right: "line1\nline2-edited\nline3\nline4")
        try require(diff.hasDifferences, "Diff must detect line changes")
        try require(diff.removedCount == 1 && diff.addedCount == 2 && diff.unchangedCount == 2,
                    "Diff counts mismatch: +\(diff.addedCount) -\(diff.removedCount) =\(diff.unchangedCount)")

        let wsDiff = TextDiffTool.diff(left: "  foo  \nbar", right: "foo\nbar", ignoreWhitespace: true)
        try require(!wsDiff.hasDifferences, "ignoreWhitespace should treat trimmed equal lines as unchanged")

        // Inline character-level diff highlights exact changed suffix
        let inline = TextDiffTool.inlineDiff(left: "line2", right: "line2-edited")
        try require(inline.left == [TextDiffSpan(text: "line2", isChanged: false)],
                    "Unchanged left prefix must not be marked changed: \(inline.left)")
        try require(inline.right == [
            TextDiffSpan(text: "line2", isChanged: false),
            TextDiffSpan(text: "-edited", isChanged: true)
        ], "Added suffix '-edited' must be marked changed: \(inline.right)")

        // 2-column side-by-side diff pairs modified rows and tracks hunks
        let sbs = TextDiffTool.sideBySideDiff(left: "line1\nline2\nline3", right: "line1\nline2-edited\nline3\nline4")
        try require(sbs.modifiedCount == 1 && sbs.addedCount == 1 && sbs.removedCount == 0 && sbs.unchangedCount == 2,
                    "Side-by-side counts mismatch: ~\(sbs.modifiedCount) +\(sbs.addedCount) -\(sbs.removedCount)")
        try require(sbs.hunks.count == 2, "Expected 2 navigable hunks, got \(sbs.hunks.count)")
        try require(sbs.hunks[0].locationSummary == "左 L2 ↔ 右 L2" && sbs.hunks[1].locationSummary == "右 L4",
                    "Unexpected hunk summaries: \(sbs.hunks.map(\.locationSummary))")

        // 3-column diff detects left change, right change, both-same change, and conflicts
        let threeWay = TextDiffTool.threeWayDiff(
            left: "same\nleft-edit\nbase-right\nboth-same\nconflict-L",
            middle: "same\nbase-left\nbase-right\nboth-orig\nconflict-base",
            right: "same\nbase-left\nright-edit\nboth-same\nconflict-R"
        )
        try require(threeWay.unchangedCount == 1, "Expected 1 unchanged row in 3-way diff, got \(threeWay.unchangedCount)")
        try require(threeWay.conflictCount == 1, "Expected 1 conflict row in 3-way diff, got \(threeWay.conflictCount)")
        try require(threeWay.rows.contains(where: { $0.kind == .leftChanged && $0.leftText == "left-edit" }),
                    "3-way diff must identify left-only change")
        try require(threeWay.rows.contains(where: { $0.kind == .rightChanged && $0.rightText == "right-edit" }),
                    "3-way diff must identify right-only change")
        try require(threeWay.rows.contains(where: { $0.kind == .bothSameChange && $0.leftText == "both-same" }),
                    "3-way diff must identify matching change on both sides")
        try require(threeWay.rows.contains(where: { $0.kind == .conflict && $0.leftText == "conflict-L" && $0.rightText == "conflict-R" }),
                    "3-way diff must flag divergent edits as conflict")
        try require(!threeWay.hunks.isEmpty && threeWay.hunks.last?.kindLabel == "三方冲突",
                    "3-way hunks must report conflict label")

        let fenced = "```json\n{\n  // trailing comma and smart quotes\n  “name”: \"NookBox\",\n  \"items\": [1, 2,],\n}\n```"
        let repaired = try requireValue(JSONTool.localRepair(fenced), "localRepair should fix fenced/commented/trailing-comma JSON")
        _ = try JSONTool.parse(repaired)
        try require(repaired.contains("\"NookBox\""), "Repaired JSON must preserve values")
    }

    static func codeConverterAndJSONModelChecks() async throws {
        let sample = """
        {
          "user_name": "Ada",
          "age": 30,
          "active": true,
          "tags": ["swift", "go"],
          "profile": { "score": 9.5 }
        }
        """
        let ts = try JSONToCodeGenerator.generate(json: sample, target: .typescript)
        try require(ts.contains("export interface Root") && ts.contains("tags: string[];") && ts.contains("export interface Profile"),
                    "TypeScript model generation failed: \(ts)")

        let go = try JSONToCodeGenerator.generate(json: sample, target: .go)
        try require(go.contains("type Root struct") && go.contains("UserName string `json:\"user_name\"`") && go.contains("Tags []string"),
                    "Go struct generation failed: \(go)")

        let java = try JSONToCodeGenerator.generate(json: sample, target: .java)
        try require(java.contains("public class Root") && java.contains("private String userName;") && java.contains("List<String>"),
                    "Java class generation failed: \(java)")

        let offline = try await CodeConverterService.convert(
            code: sample,
            from: .json,
            to: .typescript,
            configuration: AITranslationConfiguration(),
            apiKey: ""
        )
        try require(!offline.usedAI && offline.code.contains("export interface Root"),
                    "JSON -> TS should succeed offline without AI key")
    }

    static func imageWatermarkAddAndRemoveChecks() async throws {
        // Build a 120x120 uniform blue image with a bright red watermark patch in the center.
        let width = 120
        let height = 120
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let isMark = (x >= 48 && x < 72 && y >= 48 && y < 72)
                rgba[idx] = isMark ? 245 : 30
                rgba[idx + 1] = isMark ? 20 : 120
                rgba[idx + 2] = isMark ? 20 : 220
                rgba[idx + 3] = 255
            }
        }
        let builtCG: CGImage? = rgba.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            return ctx.makeImage()
        }
        let cgImage = try requireValue(builtCG, "Failed to build test CGImage")
        let source = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))

        // 1. Opaque sticker inpaint mode removes a solid red box and restores surrounding blue.
        let mask = WatermarkMaskShape.rect(rect: CGRect(x: 44.0 / 120.0, y: 44.0 / 120.0, width: 32.0 / 120.0, height: 32.0 / 120.0))
        let cleaned = try requireValue(ImageWatermarkEngine.removeWatermark(from: source, shapes: [mask], mode: .inpaint),
                                       "removeWatermark returned nil")
        let cleanedCG = try requireValue(cleaned.cgImage(forProposedRect: nil, context: nil, hints: nil),
                                         "cleaned CGImage missing")
        var outPixels = [UInt8](repeating: 0, count: width * height * 4)
        _ = outPixels.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: width,
                    height: height,
                    bitsPerComponent: 8,
                    bytesPerRow: width * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.draw(cleanedCG, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        let centerIdx = (60 * width + 60) * 4
        try require(outPixels[centerIdx] < 60 && outPixels[centerIdx + 2] > 180,
                    "Center pixel was not repaired toward blue background: R=\(outPixels[centerIdx]) G=\(outPixels[centerIdx + 1]) B=\(outPixels[centerIdx + 2])")

        // 2. Apply tiled text watermark and verify output differs from clean image.
        var cfg = ImageWatermarkConfig()
        cfg.text = "TEST"
        cfg.opacity = 0.85
        cfg.placement = .center
        let marked = try requireValue(ImageWatermarkEngine.applyWatermark(to: cleaned, config: cfg),
                                      "applyWatermark returned nil")
        try require(marked.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width == width,
                    "Watermarked output dimensions changed")

        // 3. Smart lossless mode removes semi-transparent tiled watermark while preserving
        //    sharp blue/white window edges, crisp dark original text, and colored icons.
        let w2 = 240, h2 = 200
        var docRGBA = [UInt8](repeating: 0, count: w2 * h2 * 4)
        for y in 0..<h2 {
            for x in 0..<w2 {
                let idx = (y * w2 + x) * 4
                if y < 50 {
                    // Top blue wallpaper
                    docRGBA[idx] = 95; docRGBA[idx + 1] = 165; docRGBA[idx + 2] = 205; docRGBA[idx + 3] = 255
                } else {
                    // White document window
                    docRGBA[idx] = 255; docRGBA[idx + 1] = 255; docRGBA[idx + 2] = 255; docRGBA[idx + 3] = 255
                }
                // Crisp original dark text bar inside white window (x: 30..<140, y: 120..<126)
                if x >= 30 && x < 140 && y >= 120 && y < 126 {
                    docRGBA[idx] = 25; docRGBA[idx + 1] = 25; docRGBA[idx + 2] = 30; docRGBA[idx + 3] = 255
                }
                // Red macOS traffic light dot (center (24, 66), radius 6)
                let dx = x - 24, dy = y - 66
                if dx * dx + dy * dy <= 36 {
                    docRGBA[idx] = 245; docRGBA[idx + 1] = 80; docRGBA[idx + 2] = 75; docRGBA[idx + 3] = 255
                }
            }
        }
        let docCG: CGImage? = docRGBA.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base, width: w2, height: h2, bitsPerComponent: 8, bytesPerRow: w2 * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            return ctx.makeImage()
        }
        let docImage = NSImage(cgImage: try requireValue(docCG, "docCG"), size: NSSize(width: w2, height: h2))

        var wmCfg = ImageWatermarkConfig()
        wmCfg.text = "NookBox"
        wmCfg.colorHex = "111827"
        wmCfg.opacity = 0.28
        wmCfg.fontSize = 24
        wmCfg.tileSpacing = 90
        wmCfg.placement = .tiled
        let watermarkedDoc = try requireValue(ImageWatermarkEngine.applyWatermark(to: docImage, config: wmCfg),
                                              "watermarkedDoc")

        let fullMask = WatermarkMaskShape.rect(rect: CGRect(x: 0, y: 0, width: 1, height: 1))
        let restoredDoc = try requireValue(
            ImageWatermarkEngine.removeWatermark(from: watermarkedDoc, shapes: [fullMask], mode: .smartAlpha),
            "restoredDoc"
        )
        let restoredCG = try requireValue(restoredDoc.cgImage(forProposedRect: nil, context: nil, hints: nil), "restoredCG")
        var restoredPixels = [UInt8](repeating: 0, count: w2 * h2 * 4)
        _ = restoredPixels.withUnsafeMutableBytes { raw -> Bool in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base, width: w2, height: h2, bitsPerComponent: 8, bytesPerRow: w2 * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.draw(restoredCG, in: CGRect(x: 0, y: 0, width: w2, height: h2))
            return true
        }

        // Verify sharp blue/white boundary (no blue smear into white window at y = 52)
        let edgeWhiteIdx = (52 * w2 + 120) * 4
        try require(restoredPixels[edgeWhiteIdx] > 240 && restoredPixels[edgeWhiteIdx + 1] > 240 && restoredPixels[edgeWhiteIdx + 2] > 240,
                    "Window boundary smeared: R=\(restoredPixels[edgeWhiteIdx]) G=\(restoredPixels[edgeWhiteIdx + 1]) B=\(restoredPixels[edgeWhiteIdx + 2])")
        // Verify original dark text preserved at (80, 122)
        let textIdx = (122 * w2 + 80) * 4
        try require(restoredPixels[textIdx] < 60 && restoredPixels[textIdx + 1] < 60 && restoredPixels[textIdx + 2] < 65,
                    "Original dark text was damaged: R=\(restoredPixels[textIdx]) G=\(restoredPixels[textIdx + 1]) B=\(restoredPixels[textIdx + 2])")
        // Verify red traffic light dot preserved at (24, 66)
        let dotIdx = (66 * w2 + 24) * 4
        try require(restoredPixels[dotIdx] > 200 && restoredPixels[dotIdx + 1] < 110 && restoredPixels[dotIdx + 2] < 110,
                    "Colored UI icon was damaged: R=\(restoredPixels[dotIdx]) G=\(restoredPixels[dotIdx + 1]) B=\(restoredPixels[dotIdx + 2])")
        // Verify watermark pixels on white area were genuinely cleaned (>= 95% of clean white area is > 245)
        var whiteTotal = 0, whiteClean = 0
        for y in 85..<112 {
            for x in 40..<210 {
                let i = (y * w2 + x) * 4
                whiteTotal += 1
                if restoredPixels[i] > 245 && restoredPixels[i + 1] > 245 && restoredPixels[i + 2] > 245 {
                    whiteClean += 1
                }
            }
        }
        try require(Double(whiteClean) / Double(whiteTotal) > 0.95,
                    "Semi-transparent watermark was not cleanly removed: \(whiteClean)/\(whiteTotal) clean white pixels")

        // 4. High-res Retina (ds >= 2) dark-mode UI with white tiled watermark verifies
        //    full-resolution lattice refinement and clean-envelope clamp with zero halo.
        let w3 = 1000, h3 = 700
        var darkRGBA = [UInt8](repeating: 0, count: w3 * h3 * 4)
        for y in 0..<h3 {
            for x in 0..<w3 {
                let idx = (y * w3 + x) * 4
                if x < 200 {
                    darkRGBA[idx] = 24; darkRGBA[idx + 1] = 27; darkRGBA[idx + 2] = 35; darkRGBA[idx + 3] = 255
                } else {
                    darkRGBA[idx] = 32; darkRGBA[idx + 1] = 36; darkRGBA[idx + 2] = 46; darkRGBA[idx + 3] = 255
                }
                if x >= 260 && x < 760 && (y % 64) >= 24 && (y % 64) < 32 {
                    darkRGBA[idx] = 240; darkRGBA[idx + 1] = 242; darkRGBA[idx + 2] = 246; darkRGBA[idx + 3] = 255
                }
                if x >= 260 && x < 440 && y >= 50 && y < 92 {
                    darkRGBA[idx] = 56; darkRGBA[idx + 1] = 130; darkRGBA[idx + 2] = 246; darkRGBA[idx + 3] = 255
                }
            }
        }
        let darkCG: CGImage? = darkRGBA.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress,
                  let ctx = CGContext(
                    data: base, width: w3, height: h3, bitsPerComponent: 8, bytesPerRow: w3 * 4,
                    space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            return ctx.makeImage()
        }
        let darkImage = NSImage(cgImage: try requireValue(darkCG, "darkCG"), size: NSSize(width: w3, height: h3))
        var lightWmCfg = ImageWatermarkConfig()
        lightWmCfg.text = "NookBox"
        lightWmCfg.colorHex = "FFFFFF"
        lightWmCfg.opacity = 0.28
        lightWmCfg.fontSize = 34
        lightWmCfg.tileSpacing = 150
        lightWmCfg.placement = .tiled
        let markedDark = try requireValue(ImageWatermarkEngine.applyWatermark(to: darkImage, config: lightWmCfg), "markedDark")
        let restoredDark = try requireValue(
            ImageWatermarkEngine.removeWatermark(from: markedDark, shapes: [fullMask], mode: .smartAlpha),
            "restoredDark"
        )
        let markedDarkCG = try requireValue(markedDark.cgImage(forProposedRect: nil, context: nil, hints: nil), "markedDarkCG")
        let restoredDarkCG = try requireValue(restoredDark.cgImage(forProposedRect: nil, context: nil, hints: nil), "restoredDarkCG")
        var markedDarkPx = [UInt8](repeating: 0, count: w3 * h3 * 4)
        var restoredDarkPx = [UInt8](repeating: 0, count: w3 * h3 * 4)
        for (srcCG, dst) in [(markedDarkCG, 0), (restoredDarkCG, 1)] {
            if dst == 0 {
                _ = markedDarkPx.withUnsafeMutableBytes { raw -> Bool in
                    guard let base = raw.baseAddress,
                          let ctx = CGContext(data: base, width: w3, height: h3, bitsPerComponent: 8, bytesPerRow: w3 * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    else { return false }
                    ctx.draw(srcCG, in: CGRect(x: 0, y: 0, width: w3, height: h3))
                    return true
                }
            } else {
                _ = restoredDarkPx.withUnsafeMutableBytes { raw -> Bool in
                    guard let base = raw.baseAddress,
                          let ctx = CGContext(data: base, width: w3, height: h3, bitsPerComponent: 8, bytesPerRow: w3 * 4,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                    else { return false }
                    ctx.draw(srcCG, in: CGRect(x: 0, y: 0, width: w3, height: h3))
                    return true
                }
            }
        }
        var wmCount = 0, wmCleaned = 0, nonWmCount = 0, nonWmDamaged = 0
        for i in 0..<(w3 * h3) {
            let b = i * 4
            let diffM = abs(Int(markedDarkPx[b]) - Int(darkRGBA[b])) +
                        abs(Int(markedDarkPx[b + 1]) - Int(darkRGBA[b + 1])) +
                        abs(Int(markedDarkPx[b + 2]) - Int(darkRGBA[b + 2]))
            let diffR = abs(Int(restoredDarkPx[b]) - Int(darkRGBA[b])) +
                        abs(Int(restoredDarkPx[b + 1]) - Int(darkRGBA[b + 1])) +
                        abs(Int(restoredDarkPx[b + 2]) - Int(darkRGBA[b + 2]))
            if diffM > 15 {
                wmCount += 1
                if diffR <= 18 { wmCleaned += 1 }
            } else {
                nonWmCount += 1
                if diffR > 12 { nonWmDamaged += 1 }
            }
        }
        try require(wmCount > 1000, "Expected tiled watermark pixels on high-res dark UI")
        try require(Double(wmCleaned) / Double(wmCount) > 0.94,
                    "High-res tiled watermark not cleanly removed: \(wmCleaned)/\(wmCount)")
        try require(Double(nonWmDamaged) / Double(max(1, nonWmCount)) < 0.005,
                    "Non-watermark pixels damaged on high-res dark UI: \(nonWmDamaged)/\(nonWmCount)")

        // 5. Bold single center semi-transparent watermark overlapping text rows must be
        // removed cleanly without leaving a hollow stroke outline or eroding real text.
        let w4 = 640, h4 = 420
        let singleBaseCtx = try requireValue(
            CGContext(data: nil, width: w4, height: h4, bitsPerComponent: 8, bytesPerRow: w4 * 4,
                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            "singleBaseCtx"
        )
        singleBaseCtx.setFillColor(red: 252.0 / 255.0, green: 252.0 / 255.0, blue: 253.0 / 255.0, alpha: 1)
        singleBaseCtx.fill(CGRect(x: 0, y: 0, width: w4, height: h4))
        singleBaseCtx.setFillColor(red: 56.0 / 255.0, green: 130.0 / 255.0, blue: 246.0 / 255.0, alpha: 1)
        singleBaseCtx.fill(CGRect(x: 40, y: h4 - 74, width: 160, height: 36))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: singleBaseCtx, flipped: false)
        let rowAttrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16, weight: .medium),
            .foregroundColor: NSColor(calibratedWhite: 0.12, alpha: 1)
        ]
        for r in 0..<6 {
            NSAttributedString(string: "Row \(r + 1): Keep crisp text intact Codex NookBox 2026", attributes: rowAttrs)
                .draw(at: NSPoint(x: 64, y: CGFloat(44 + r * 52)))
        }
        NSGraphicsContext.restoreGraphicsState()
        let singleBaseCG = try requireValue(singleBaseCtx.makeImage(), "singleBaseCG")
        let singleCleanImg = NSImage(cgImage: singleBaseCG, size: NSSize(width: w4, height: h4))

        func readRGBA(_ img: NSImage, w: Int, h: Int) throws -> [UInt8] {
            let cg = try requireValue(img.cgImage(forProposedRect: nil, context: nil, hints: nil), "cg")
            var buf = [UInt8](repeating: 0, count: w * h * 4)
            _ = buf.withUnsafeMutableBytes { raw -> Bool in
                guard let base = raw.baseAddress,
                      let ctx = CGContext(data: base, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                return true
            }
            return buf
        }
        let singleCleanPx = try readRGBA(singleCleanImg, w: w4, h: h4)

        var singleCfg = ImageWatermarkConfig()
        singleCfg.text = "NookBox"
        singleCfg.fontSize = 48
        singleCfg.opacity = 0.28
        singleCfg.colorHex = "111827"
        singleCfg.placement = .center
        singleCfg.angleDegrees = -28
        let markedSingle = try requireValue(ImageWatermarkEngine.applyWatermark(to: singleCleanImg, config: singleCfg), "markedSingle")
        let centerMask = WatermarkMaskShape.rect(rect: CGRect(x: 0.22, y: 0.28, width: 0.56, height: 0.44))
        let restoredSingle = try requireValue(
            ImageWatermarkEngine.removeWatermark(from: markedSingle, shapes: [centerMask], mode: .smartAlpha),
            "restoredSingle"
        )
        let markedSinglePx = try readRGBA(markedSingle, w: w4, h: h4)
        let restoredSinglePx = try readRGBA(restoredSingle, w: w4, h: h4)
        var sWmCount = 0, sWmCleaned = 0, sNonWm = 0, sNonWmDmg = 0
        for i in 0..<(w4 * h4) {
            let b = i * 4
            let dM = max(abs(Int(markedSinglePx[b]) - Int(singleCleanPx[b])),
                         max(abs(Int(markedSinglePx[b + 1]) - Int(singleCleanPx[b + 1])),
                             abs(Int(markedSinglePx[b + 2]) - Int(singleCleanPx[b + 2]))))
            let dR = max(abs(Int(restoredSinglePx[b]) - Int(singleCleanPx[b])),
                         max(abs(Int(restoredSinglePx[b + 1]) - Int(singleCleanPx[b + 1])),
                             abs(Int(restoredSinglePx[b + 2]) - Int(singleCleanPx[b + 2]))))
            if dM > 8 {
                sWmCount += 1
                if dR <= 12 { sWmCleaned += 1 }
            } else {
                sNonWm += 1
                if dR > 8 { sNonWmDmg += 1 }
            }
        }
        try require(sWmCount > 400, "Expected bold single watermark pixels, got \(sWmCount)")
        try require(Double(sWmCleaned) / Double(sWmCount) > 0.90,
                    "Single bold watermark left hollow outline or residue: \(sWmCleaned)/\(sWmCount)")
        try require(Double(sNonWmDmg) / Double(max(1, sNonWm)) < 0.002,
                    "Single watermark removal damaged non-watermark content: \(sNonWmDmg)/\(sNonWm)")

        // 6. Colored (#EF4444) tiled watermark alongside repeating 1D text rows must still
        // lock onto the true 2D watermark lattice (not the 1D text-row period) and unblend cleanly.
        var redCfg = ImageWatermarkConfig()
        redCfg.text = "NookBox"
        redCfg.fontSize = 24
        redCfg.opacity = 0.26
        redCfg.colorHex = "EF4444"
        redCfg.placement = .tiled
        redCfg.angleDegrees = -30
        redCfg.tileSpacing = 90
        let markedRed = try requireValue(ImageWatermarkEngine.applyWatermark(to: singleCleanImg, config: redCfg), "markedRed")
        let restoredRed = try requireValue(
            ImageWatermarkEngine.removeWatermark(from: markedRed, shapes: [fullMask], mode: .smartAlpha),
            "restoredRed"
        )
        let markedRedPx = try readRGBA(markedRed, w: w4, h: h4)
        let restoredRedPx = try readRGBA(restoredRed, w: w4, h: h4)
        var rWmCount = 0, rWmCleaned = 0, rNonWm = 0, rNonWmDmg = 0
        for i in 0..<(w4 * h4) {
            let b = i * 4
            let dM = max(abs(Int(markedRedPx[b]) - Int(singleCleanPx[b])),
                         max(abs(Int(markedRedPx[b + 1]) - Int(singleCleanPx[b + 1])),
                             abs(Int(markedRedPx[b + 2]) - Int(singleCleanPx[b + 2]))))
            let dR = max(abs(Int(restoredRedPx[b]) - Int(singleCleanPx[b])),
                         max(abs(Int(restoredRedPx[b + 1]) - Int(singleCleanPx[b + 1])),
                             abs(Int(restoredRedPx[b + 2]) - Int(singleCleanPx[b + 2]))))
            if dM > 8 {
                rWmCount += 1
                if dR <= 15 { rWmCleaned += 1 }
            } else {
                rNonWm += 1
                if dR > 8 { rNonWmDmg += 1 }
            }
        }
        try require(rWmCount > 1000, "Expected colored tiled watermark pixels")
        try require(Double(rWmCleaned) / Double(rWmCount) > 0.90,
                    "Colored tiled watermark not cleanly removed: \(rWmCleaned)/\(rWmCount)")
        try require(Double(rNonWmDmg) / Double(max(1, rNonWm)) < 0.005,
                    "Colored tiled watermark removal damaged clean content: \(rNonWmDmg)/\(rNonWm)")

        // 7. Faint (5%) tiled dark watermark over repeating text rows must still
        // separate cleanly without locking onto the 1D text-row period.
        var faintCfg = ImageWatermarkConfig()
        faintCfg.text = "NookBox 2026"
        faintCfg.fontSize = 22
        faintCfg.opacity = 0.05
        faintCfg.colorHex = "111827"
        faintCfg.placement = .tiled
        faintCfg.angleDegrees = -28
        faintCfg.tileSpacing = 130
        let markedFaint = try requireValue(ImageWatermarkEngine.applyWatermark(to: singleCleanImg, config: faintCfg), "markedFaint")
        let restoredFaintOutcome = try requireValue(
            ImageWatermarkEngine.removeWatermarkWithOutcome(from: markedFaint, shapes: [fullMask], mode: .smartAlpha),
            "restoredFaint"
        )
        let restoredFaint = restoredFaintOutcome.image
        try require(restoredFaintOutcome.didRemove, "Faint 5% tiled watermark must be detected and removed")
        let markedFaintPx = try readRGBA(markedFaint, w: w4, h: h4)
        let restoredFaintPx = try readRGBA(restoredFaint, w: w4, h: h4)
        var fWmCount = 0, fWmCleaned = 0, fNonWm = 0, fNonWmDmg = 0
        for i in 0..<(w4 * h4) {
            let b = i * 4
            let dM = max(abs(Int(markedFaintPx[b]) - Int(singleCleanPx[b])),
                         max(abs(Int(markedFaintPx[b + 1]) - Int(singleCleanPx[b + 1])),
                             abs(Int(markedFaintPx[b + 2]) - Int(singleCleanPx[b + 2]))))
            let dR = max(abs(Int(restoredFaintPx[b]) - Int(singleCleanPx[b])),
                         max(abs(Int(restoredFaintPx[b + 1]) - Int(singleCleanPx[b + 1])),
                             abs(Int(restoredFaintPx[b + 2]) - Int(singleCleanPx[b + 2]))))
            if dM > 6 {
                fWmCount += 1
                if dR <= 8 { fWmCleaned += 1 }
            } else {
                fNonWm += 1
                if dR > 8 { fNonWmDmg += 1 }
            }
        }
        try require(fWmCount > 500, "Expected faint 5% watermark pixels, got \(fWmCount)")
        try require(Double(fWmCleaned) / Double(fWmCount) > 0.90,
                    "Faint 5% tiled watermark not cleanly removed: \(fWmCleaned)/\(fWmCount)")
        try require(Double(fNonWmDmg) / Double(max(1, fNonWm)) < 0.005,
                    "Faint 5% watermark removal damaged clean content: \(fNonWmDmg)/\(fNonWm)")

        // 8. Brushing over clean body text (no watermark) in smartAlpha mode must
        // leave the text untouched and report didRemoveWatermark == false.
        let cleanBrush: [WatermarkMaskShape] = [.brush(
            points: [CGPoint(x: 0.20, y: 0.50), CGPoint(x: 0.70, y: 0.50)],
            normalizedRadius: 0.08
        )]
        let cleanAfterBrushOutcome = try requireValue(
            ImageWatermarkEngine.removeWatermarkWithOutcome(from: singleCleanImg, shapes: cleanBrush, mode: .smartAlpha),
            "cleanAfterBrush"
        )
        let cleanAfterBrush = cleanAfterBrushOutcome.image
        try require(!cleanAfterBrushOutcome.didRemove, "Clean text image must not report false watermark removal")
        let cleanAfterPx = try readRGBA(cleanAfterBrush, w: w4, h: h4)
        var falseEdits = 0
        for i in 0..<(w4 * h4) {
            let b = i * 4
            if abs(Int(cleanAfterPx[b]) - Int(singleCleanPx[b])) > 2 ||
               abs(Int(cleanAfterPx[b + 1]) - Int(singleCleanPx[b + 1])) > 2 ||
               abs(Int(cleanAfterPx[b + 2]) - Int(singleCleanPx[b + 2])) > 2 {
                falseEdits += 1
            }
        }
        try require(falseEdits == 0, "SmartAlpha brush on clean text must modify 0 pixels, got \(falseEdits)")

        // 9. Dual-polarity watermark (white text + dark drop-shadow on mid-tone sky/photo)
        // must clean both the white core and the adjacent dark shadow without leaving a ghost outline.
        let sw = 320, sh = 200
        let skyClean = NSImage(size: NSSize(width: sw, height: sh), flipped: false) { rect in
            let grad = NSGradient(starting: NSColor(calibratedRed: 0.42, green: 0.56, blue: 0.72, alpha: 1),
                                  ending: NSColor(calibratedRed: 0.50, green: 0.64, blue: 0.78, alpha: 1))
            grad?.draw(in: rect, angle: 90)
            return true
        }
        let skyMarked = NSImage(size: NSSize(width: sw, height: sh), flipped: false) { rect in
            skyClean.draw(in: rect)
            let shadow = NSShadow()
            shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.45)
            shadow.shadowOffset = NSSize(width: 1.5, height: -1.5)
            shadow.shadowBlurRadius = 1.5
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 28, weight: .bold),
                .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.55),
                .shadow: shadow
            ]
            NSString(string: "WATERMARK").draw(at: NSPoint(x: 68, y: 84), withAttributes: attrs)
            return true
        }
        let skyMask = WatermarkMaskShape.rect(rect: CGRect(x: 0.14, y: 0.25, width: 0.72, height: 0.50))
        let skyRestored = try requireValue(
            ImageWatermarkEngine.removeWatermark(from: skyMarked, shapes: [skyMask], mode: .smartAlpha),
            "skyRestored"
        )
        let skyCleanPx = try readRGBA(skyClean, w: sw, h: sh)
        let skyMarkedPx = try readRGBA(skyMarked, w: sw, h: sh)
        let skyRestoredPx = try readRGBA(skyRestored, w: sw, h: sh)
        var skyWm = 0, skyCleaned = 0
        for i in 0..<(sw * sh) {
            let b = i * 4
            let dM = max(abs(Int(skyMarkedPx[b]) - Int(skyCleanPx[b])),
                         max(abs(Int(skyMarkedPx[b + 1]) - Int(skyCleanPx[b + 1])),
                             abs(Int(skyMarkedPx[b + 2]) - Int(skyCleanPx[b + 2]))))
            let dR = max(abs(Int(skyRestoredPx[b]) - Int(skyCleanPx[b])),
                         max(abs(Int(skyRestoredPx[b + 1]) - Int(skyCleanPx[b + 1])),
                             abs(Int(skyRestoredPx[b + 2]) - Int(skyCleanPx[b + 2]))))
            if dM > 10 {
                skyWm += 1
                if dR <= 16 { skyCleaned += 1 }
            }
        }
        try require(skyWm > 200, "Expected shadowed watermark pixels, got \(skyWm)")
        try require(Double(skyCleaned) / Double(skyWm) > 0.88,
                    "Shadowed white watermark left too much residue: \(skyCleaned)/\(skyWm)")

        // 10. Textured background + opaque solid badge repaired via PatchMatch `.inpaint`
        // must preserve surrounding texture stripes instead of collapsing to a flat blur.
        let tw = 160, th = 120
        let texClean = NSImage(size: NSSize(width: tw, height: th), flipped: false) { rect in
            NSColor(calibratedRed: 0.22, green: 0.28, blue: 0.36, alpha: 1).setFill()
            rect.fill()
            NSColor(calibratedRed: 0.58, green: 0.66, blue: 0.74, alpha: 1).setFill()
            for y in stride(from: 0, to: th, by: 10) {
                NSRect(x: 0, y: y, width: tw, height: 4).fill()
            }
            return true
        }
        let texMarked = NSImage(size: NSSize(width: tw, height: th), flipped: false) { rect in
            texClean.draw(in: rect)
            NSColor(calibratedRed: 0.96, green: 0.22, blue: 0.28, alpha: 1).setFill()
            NSRect(x: 62, y: 46, width: 36, height: 28).fill()
            return true
        }
        let texMask = WatermarkMaskShape.rect(rect: CGRect(x: 62.0 / Double(tw), y: 46.0 / Double(th), width: 36.0 / Double(tw), height: 28.0 / Double(th)))
        let texRestored = try requireValue(
            ImageWatermarkEngine.removeWatermark(from: texMarked, shapes: [texMask], mode: .inpaint),
            "texRestored"
        )
        let texCleanPx = try readRGBA(texClean, w: tw, h: th)
        let texRestoredPx = try readRGBA(texRestored, w: tw, h: th)
        var texErrSum = 0
        var texPixels = 0
        for y in 46..<74 {
            for x in 62..<98 {
                let b = (y * tw + x) * 4
                let err = (abs(Int(texRestoredPx[b]) - Int(texCleanPx[b]))
                         + abs(Int(texRestoredPx[b + 1]) - Int(texCleanPx[b + 1]))
                         + abs(Int(texRestoredPx[b + 2]) - Int(texCleanPx[b + 2]))) / 3
                texErrSum += err
                texPixels += 1
            }
        }
        let meanTexErr = Double(texErrSum) / Double(max(1, texPixels))
        try require(meanTexErr < 14.0, "PatchMatch textured inpaint failed to reconstruct stripes cleanly: meanErr=\(meanTexErr)")
    }

    static func selectionPixelAlignmentChecks() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let fractional = CGRect(x: 100.37, y: 200.68, width: 320.29, height: 180.44)
        let aligned = CaptureSelectionGeometry.pixelAligned(fractional, scale: 2.0, bounds: bounds)
        try require((aligned.minX * 2.0).rounded() == aligned.minX * 2.0, "minX must align to 0.5pt display pixel")
        try require((aligned.minY * 2.0).rounded() == aligned.minY * 2.0, "minY must align to 0.5pt display pixel")
        try require((aligned.width * 2.0).rounded() == aligned.width * 2.0, "width must align to display pixels")
        try require((aligned.height * 2.0).rounded() == aligned.height * 2.0, "height must align to display pixels")
        try require(bounds.contains(aligned), "Aligned rect must stay inside bounds")

        let tiny = CaptureSelectionGeometry.pixelAligned(CGRect(x: 1438, y: 898, width: 2, height: 2), scale: 2.0, bounds: bounds)
        try require(tiny.width >= 8 && tiny.height >= 8 && bounds.contains(tiny), "Tiny edge rect must clamp to minimum size inside bounds")
    }

    static func selectionTranslationOutsideDismissChecks() async throws {
        try require(
            CaptureSelectionGeometry.shouldDismissSelectionTranslation(
                isPinned: false,
                isCaptureSessionActive: false
            ),
            "Unpinned selection translation must dismiss on outside click or app switch"
        )
        try require(
            !CaptureSelectionGeometry.shouldDismissSelectionTranslation(
                isPinned: true,
                isCaptureSessionActive: false
            ),
            "Pinned selection translation must stay open on outside click"
        )
        try require(
            !CaptureSelectionGeometry.shouldDismissSelectionTranslation(
                isPinned: false,
                isCaptureSessionActive: true
            ),
            "Selection translation must stay visible while a screenshot capture is active"
        )
        try require(
            !CaptureSelectionGeometry.shouldDismissSelectionTranslation(
                isPinned: false,
                isCaptureSessionActive: false,
                clickedInsidePanel: true
            ),
            "Clicking inside the translation panel must not dismiss it"
        )
        try require(
            !CaptureSelectionGeometry.shouldDismissSelectionTranslation(
                isPinned: false,
                isCaptureSessionActive: false,
                clickedPopupMenu: true
            ),
            "Clicking the language picker popup menu must not dismiss the translation panel"
        )
    }

    static func selectionUXEnhancementChecks() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)

        // 1. Shift square lock & Option center expansion during drag
        let square = CaptureSelectionGeometry.dragSelectionRect(
            from: CGPoint(x: 200, y: 200),
            to: CGPoint(x: 340, y: 260),
            bounds: bounds,
            lockSquare: true,
            fromCenter: false
        )
        try require(abs(square.width - square.height) < 0.01 && abs(square.width - 140) < 0.01,
                    "Shift drag must lock a 1:1 square: \(square)")

        let centered = CaptureSelectionGeometry.dragSelectionRect(
            from: CGPoint(x: 500, y: 400),
            to: CGPoint(x: 620, y: 480),
            bounds: bounds,
            lockSquare: false,
            fromCenter: true
        )
        try require(abs(centered.midX - 500) < 0.01 && abs(centered.midY - 400) < 0.01 &&
                    abs(centered.width - 240) < 0.01 && abs(centered.height - 160) < 0.01,
                    "Option drag must expand symmetrically from start center: \(centered)")

        let centeredSquare = CaptureSelectionGeometry.dragSelectionRect(
            from: CGPoint(x: 500, y: 400),
            to: CGPoint(x: 620, y: 430),
            bounds: bounds,
            lockSquare: true,
            fromCenter: true
        )
        try require(abs(centeredSquare.midX - 500) < 0.01 && abs(centeredSquare.midY - 400) < 0.01 &&
                    abs(centeredSquare.width - centeredSquare.height) < 0.01 &&
                    abs(centeredSquare.width - 240) < 0.01,
                    "Shift+Option drag must expand a centered square: \(centeredSquare)")

        // 2. Space pan translation clamped within screen bounds
        let panned = CaptureSelectionGeometry.translatedDrag(
            start: CGPoint(x: 100, y: 100),
            current: CGPoint(x: 300, y: 250),
            by: CGSize(width: -500, height: 40),
            bounds: bounds
        )
        try require(abs(panned.start.x) < 0.01 && abs(panned.current.x - 200) < 0.01 &&
                    abs(panned.start.y - 140) < 0.01 && abs(panned.current.y - 290) < 0.01,
                    "Space pan must preserve selection size while clamping inside bounds: \(panned)")

        // 3. Option symmetric handle resize & Shift+Option locked-ratio center resize
        let initial = CGRect(x: 400, y: 300, width: 200, height: 100)
        let symResized = CaptureSelectionGeometry.resized(
            initial,
            handle: .topRight,
            delta: CGSize(width: 40, height: 20),
            bounds: bounds,
            aspectRatio: nil,
            fromCenter: true
        )
        try require(abs(symResized.midX - initial.midX) < 0.01 && abs(symResized.midY - initial.midY) < 0.01 &&
                    abs(symResized.width - 280) < 0.01 && abs(symResized.height - 140) < 0.01,
                    "Option handle resize must scale symmetrically around center: \(symResized)")

        let ratioSym = CaptureSelectionGeometry.resized(
            initial,
            handle: .right,
            delta: CGSize(width: 50, height: 0),
            bounds: bounds,
            aspectRatio: 2.0,
            fromCenter: true
        )
        try require(abs(ratioSym.midX - initial.midX) < 0.01 && abs(ratioSym.midY - initial.midY) < 0.01 &&
                    abs(ratioSym.width / ratioSym.height - 2.0) < 0.01 &&
                    abs(ratioSym.width - 300) < 0.01,
                    "Shift+Option edge resize must keep center and aspect ratio: \(ratioSym)")

        // 4. Smart size badge placement stays inside bounds even for full-screen selections
        let fullBadge = CaptureSelectionGeometry.sizeBadgeRect(
            for: bounds,
            badgeSize: CGSize(width: 140, height: 22),
            bounds: bounds
        )
        try require(bounds.contains(fullBadge), "Full-screen size badge must fall back inside bounds: \(fullBadge)")

        // 5. Last selection region persistence & multi-screen local projection
        let suiteName = "dev.nookbox.tests.selectionMemory.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let savedGlobal = CGRect(x: 1500, y: 120, width: 420, height: 280)
        SelectionRegionMemory.save(savedGlobal, in: defaults)
        let loaded = try requireValue(SelectionRegionMemory.load(in: defaults), "Last region must persist")
        try require(loaded == savedGlobal, "Loaded last region must match saved rect")
        let secondScreen = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let projected = try requireValue(
            SelectionRegionMemory.localRect(on: secondScreen, savedRect: loaded),
            "Saved region on secondary display must project into local screen coordinates"
        )
        try require(projected == CGRect(x: 60, y: 120, width: 420, height: 280),
                    "Unexpected projected local rect: \(projected)")
        try require(SelectionRegionMemory.localRect(on: bounds, savedRect: loaded) == nil,
                    "Saved region on another display must not project onto non-intersecting screen")
    }

    static func selectionResizeErgonomicsChecks() async throws {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let selection = CGRect(x: 200, y: 200, width: 400, height: 260)

        // 1. Toolbar interactive frame excludes transparent hoverSpace (30pt) so
        // the bottom edge & bottom corners of the selection stay completely unobstructed.
        let barSize = CGSize(width: 600, height: 46)
        var toolbarFrame = CaptureSelectionGeometry.toolbarFrame(
            selection: selection, size: barSize, visible: bounds
        )
        let hoverSpace: CGFloat = 30
        toolbarFrame.size.height += hoverSpace
        try require(toolbarFrame.contains(CGPoint(x: selection.midX, y: selection.minY)),
                    "Raw toolbar frame with hoverSpace overlaps the bottom selection edge")
        let interactive = CaptureSelectionGeometry.toolbarInteractiveFrame(
            toolbarFrame: toolbarFrame, hoverSpace: hoverSpace
        )
        try require(!interactive.contains(CGPoint(x: selection.midX, y: selection.minY)),
                    "Interactive toolbar frame must not swallow the selection bottom edge: \(interactive)")
        try require(abs(interactive.maxY - (selection.minY - 10)) < 0.01,
                    "Interactive toolbar frame must preserve the 10pt gap below selection")

        // 2. Ergonomic outer grab band & generous corner span
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: selection.midX, y: selection.minY - 12),
                in: selection, tolerance: 8, outerTolerance: 14, cornerSpan: 16
            ) == .bottom,
            "Outer grab zone (12pt outside) must capture the bottom edge handle"
        )
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: selection.minX + 12, y: selection.minY - 6),
                in: selection, tolerance: 8, outerTolerance: 14, cornerSpan: 16
            ) == .bottomLeft,
            "Corner catch zone (12pt along edge from corner) must snap to diagonal corner handle"
        )
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: selection.minX + 12, y: selection.minY + 12),
                in: selection, tolerance: 8, outerTolerance: 14, cornerSpan: 16
            ) == nil,
            "Interior point outside inner tolerance must remain free for moving/annotating"
        )

        // 3. Tiny selections keep their center free to move while outer edges stay grabbable
        let tiny = CGRect(x: 300, y: 300, width: 16, height: 16)
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: tiny.midX, y: tiny.midY),
                in: tiny, tolerance: 8, outerTolerance: 14, cornerSpan: 16
            ) == nil,
            "Center of a small 16×16 selection must stay grabbable for moving"
        )
        try require(
            CaptureSelectionGeometry.handle(
                at: CGPoint(x: tiny.maxX + 8, y: tiny.midY),
                in: tiny, tolerance: 8, outerTolerance: 14, cornerSpan: 16
            ) == .right,
            "Outer band of a small selection must still grab resize handles cleanly"
        )

        // 4. Visual handle positions on full-screen / screen-edge selections clamp inside bounds
        let flushPoint = CaptureSelectionGeometry.visibleHandlePoint(
            for: .bottomLeft, in: bounds, bounds: bounds, inset: 5
        )
        try require(flushPoint == CGPoint(x: 5, y: 5),
                    "Bottom-left handle on full-screen selection must inset inside bounds: \(flushPoint)")
        let topRightFlush = CaptureSelectionGeometry.visibleHandlePoint(
            for: .topRight, in: bounds, bounds: bounds, inset: 5
        )
        try require(topRightFlush == CGPoint(x: bounds.maxX - 5, y: bounds.maxY - 5),
                    "Top-right handle on full-screen selection must inset inside bounds: \(topRightFlush)")
    }

    static func launcherSystemSettingsSearchChecks() async throws {
        // 1. Catalog integrity: unique IDs, valid x-apple.systempreferences URLs, non-empty search terms
        let builtIn = SystemSettingsCatalog.builtInEntries
        try require(builtIn.count >= 40, "Expected comprehensive built-in System Settings catalog, got \(builtIn.count)")
        let uniqueIDs = Set(builtIn.map(\.id))
        try require(uniqueIDs.count == builtIn.count, "System Settings entry IDs must be unique")
        for entry in builtIn {
            try require(entry.urlString.hasPrefix("x-apple.systempreferences:") && URL(string: entry.urlString) != nil,
                        "Invalid System Settings URL for \(entry.id): \(entry.urlString)")
            try require(!entry.searchTerms.isEmpty && !entry.symbol.isEmpty,
                        "System Settings entry must have search terms and symbol: \(entry.id)")
        }

        // 2. Chinese, English, Pinyin, initials & deep-link privacy queries
        let bt = SystemSettingsCatalog.matches(for: "蓝牙")
        try require(bt.first?.entry.id == "sys.bluetooth" && bt.first?.isHighPriority == true,
                    "Query '蓝牙' must rank Bluetooth #1 with high priority: \(bt.map(\.entry.id))")

        let wifi = SystemSettingsCatalog.matches(for: "wifi")
        try require(wifi.first?.entry.id == "sys.wifi" && wifi.first?.isHighPriority == true,
                    "Query 'wifi' must rank Wi-Fi #1: \(wifi.map(\.entry.id))")

        let resolution = SystemSettingsCatalog.matches(for: "分辨率")
        try require(resolution.first?.entry.id == "sys.displays",
                    "Query '分辨率' must find Displays: \(resolution.map(\.entry.id))")

        let darkMode = SystemSettingsCatalog.matches(for: "深色模式")
        try require(darkMode.first?.entry.id == "sys.appearance",
                    "Query '深色模式' must find Appearance: \(darkMode.map(\.entry.id))")

        let screenRec = SystemSettingsCatalog.matches(for: "录屏权限")
        try require(screenRec.first?.entry.id == "sys.privacyScreenRecording" &&
                    screenRec.first?.entry.urlString == "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
                    "Query '录屏权限' must deep-link to Screen Recording privacy: \(screenRec.map(\.entry.id))")

        let loginItems = SystemSettingsCatalog.matches(for: "开机自启")
        try require(loginItems.first?.entry.id == "sys.loginItems",
                    "Query '开机自启' must find Login Items: \(loginItems.map(\.entry.id))")

        let pinyin = SystemSettingsCatalog.matches(for: "chukongban")
        try require(pinyin.first?.entry.id == "sys.trackpad",
                    "Pinyin query 'chukongban' must find Trackpad: \(pinyin.map(\.entry.id))")

        let initials = SystemSettingsCatalog.matches(for: "xsq")
        try require(initials.first?.entry.id == "sys.displays",
                    "Initials query 'xsq' must find Displays: \(initials.map(\.entry.id))")

        let multiToken = SystemSettingsCatalog.matches(for: "keyboard shortcuts")
        try require(multiToken.first?.entry.id == "sys.keyboard",
                    "Multi-token English query 'keyboard shortcuts' must find Keyboard: \(multiToken.map(\.entry.id))")

        // 3. Explicit browse prefixes ("系统设置 键盘", "settings wifi", "系统设置")
        let prefixedZh = SystemSettingsCatalog.matches(for: "系统设置 键盘")
        try require(prefixedZh.first?.entry.id == "sys.keyboard" && prefixedZh.first?.isHighPriority == true,
                    "Prefixed query '系统设置 键盘' must rank Keyboard #1: \(prefixedZh.map(\.entry.id))")

        let prefixedEn = SystemSettingsCatalog.matches(for: "settings wifi")
        try require(prefixedEn.first?.entry.id == "sys.wifi" && prefixedEn.first?.isHighPriority == true,
                    "Prefixed query 'settings wifi' must rank Wi-Fi #1: \(prefixedEn.map(\.entry.id))")

        let browseAll = SystemSettingsCatalog.matches(for: "系统设置", limit: 5)
        try require(browseAll.count == 5 && browseAll.allSatisfy { !$0.isHighPriority },
                    "Bare '系统设置' must return browse suggestions without hijacking exact app match")

        // 4. Single ASCII letters must never hijack app searches ("s" -> Safari, "c" -> Chrome)
        try require(SystemSettingsCatalog.matches(for: "s").isEmpty &&
                    SystemSettingsCatalog.matches(for: "c").isEmpty,
                    "Single ASCII letter must not match System Settings")

        // 5. Dynamic third-party .prefPane discovery
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nookbox-prefpane-test-\(UUID().uuidString)", isDirectory: true)
        let paneDir = tempDir.appendingPathComponent("DemoCustom.prefPane/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: paneDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let plist: [String: Any] = [
            "CFBundleIdentifier": "com.example.democustom.prefpane",
            "CFBundleDisplayName": "自定义驱动设置"
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: paneDir.appendingPathComponent("Info.plist"))

        let scanned = SystemSettingsCatalog.scanThirdPartyPreferencePanes(directories: [tempDir])
        try require(scanned.count == 1 && scanned[0].title == "自定义驱动设置" && scanned[0].prefPaneURL != nil,
                    "Third-party .prefPane scanner must discover custom preference panes: \(scanned)")
        let combined = SystemSettingsCatalog.allEntries(extraPreferencePanes: scanned)
        let customHits = SystemSettingsCatalog.matches(for: "驱动", in: combined)
        try require(customHits.first?.entry.title == "自定义驱动设置",
                    "Discovered third-party .prefPane must be searchable by Chinese title: \(customHits.map(\.entry.title))")
        let customPinyin = SystemSettingsCatalog.matches(for: "zidingyiqudong", in: combined)
        try require(customPinyin.first?.entry.title == "自定义驱动设置",
                    "Discovered third-party .prefPane must be searchable by Pinyin: \(customPinyin.map(\.entry.title))")
    }

    static func recordingAudioAndLiveAnnotationChecks() async throws {
        // 1. RecordingAudioOptions defaults, persistence, and effective format/permission rules
        let suite = "dev.nookbox.tests.recordingAudio.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let initial = RecordingAudioOptions.load(from: defaults)
        try require(initial.captureSystemAudio && !initial.captureMicrophone,
                    "Default audio options must enable system audio and disable microphone: \(initial)")

        let saved = RecordingAudioOptions(captureSystemAudio: true, captureMicrophone: true)
        saved.save(to: defaults)
        let reloaded = RecordingAudioOptions.load(from: defaults)
        try require(reloaded == saved, "Saved recording audio options must round-trip cleanly")

        let gifEffective = saved.effective(for: .gif, microphoneAuthorized: true)
        try require(!gifEffective.captureSystemAudio && !gifEffective.captureMicrophone,
                    "GIF recordings must disable both system audio and microphone")

        let mp4DeniedMic = saved.effective(for: .video, microphoneAuthorized: false)
        try require(mp4DeniedMic.captureSystemAudio && !mp4DeniedMic.captureMicrophone,
                    "Unauthorized microphone must fall back to system audio only")

        let mp4Full = saved.effective(for: .video, microphoneAuthorized: true)
        try require(mp4Full.captureSystemAudio && mp4Full.captureMicrophone,
                    "Authorized MP4 recording must preserve both system audio and microphone")

        // 2. RecordingAnnotationState live drawing workflow
        let state = await MainActor.run { RecordingAnnotationState() }
        try await MainActor.run {
            try require(!state.isToolbarVisible && !state.isDrawingEnabled && !state.canUndo,
                        "Annotation state must start click-through with hidden drawer")

            try require(RecordingAnnotationTool.allCases == [.pen, .arrow, .rectangle, .ellipse],
                        "Live recording annotation bar must expose only Pen, Arrow, Rectangle, and Ellipse")

            state.toggleAnnotationDrawer()
            try require(state.isToolbarVisible && state.activeTool == .pen && state.isDrawingEnabled,
                        "Opening annotation drawer must activate pen tool immediately")

            state.selectTool(.pen)
            try require(state.isToolbarVisible && !state.isDrawingEnabled,
                        "Clicking active pen tool again must toggle to click-through while keeping drawer visible")

            state.selectColor("0C6EF3")
            try require(state.colorHex == "0C6EF3" && state.activeTool == .pen,
                        "Picking a color while click-through must re-enter pen drawing mode")

            let beforeWidth = state.lineWidth
            state.cycleLineWidth()
            try require(state.lineWidth != beforeWidth, "Cycling stroke width must change width preset")

            // Single-point taps are ignored; real strokes are recorded and undo/redoable
            state.appendStroke(RecordingAnnotationStroke(tool: .pen, colorHex: "F05A52", lineWidth: 4, points: [.zero]))
            try require(!state.hasAnnotations, "Single-point tap must not create a stroke")

            let stroke1 = RecordingAnnotationStroke(
                tool: .pen, colorHex: "F05A52", lineWidth: 4,
                points: [CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 40)]
            )
            let stroke2 = RecordingAnnotationStroke(
                tool: .arrow, colorHex: "0C6EF3", lineWidth: 4,
                points: [CGPoint(x: 50, y: 50), CGPoint(x: 120, y: 90)]
            )
            state.appendStroke(stroke1)
            state.appendStroke(stroke2)
            try require(state.strokes.count == 2 && state.canUndo && !state.canRedo,
                        "Committed strokes must append and clear redo stack")

            state.undo()
            try require(state.strokes.count == 1 && state.canRedo, "Undo must pop latest stroke to redo stack")
            state.redo()
            try require(state.strokes.count == 2 && !state.canRedo, "Redo must restore popped stroke")

            state.exitDrawingMode()
            try require(!state.isDrawingEnabled && state.strokes.count == 2,
                        "Exiting drawing mode (Esc) must restore click-through while keeping drawn strokes visible")

            state.clear()
            try require(!state.hasAnnotations && !state.canUndo && !state.canRedo,
                        "Clear must remove all strokes and reset undo/redo history")

            state.toggleAnnotationDrawer()
            try require(!state.isToolbarVisible && !state.isDrawingEnabled,
                        "Toggling drawer off must hide toolbar and disable drawing")
        }

        // 3. Multi-segment concatenation preserves audio tracks alongside video
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nookbox-audio-concat-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let seg1 = tempDir.appendingPathComponent("seg1.mp4")
        let seg2 = tempDir.appendingPathComponent("seg2.mp4")
        let joined = tempDir.appendingPathComponent("joined.mp4")
        try await writeVideoWithAudioFixture(to: seg1, durationSeconds: 0.3)
        try await writeVideoWithAudioFixture(to: seg2, durationSeconds: 0.3)
        try await RecordingExport.concatenate([seg1, seg2], to: joined)

        let joinedAsset = AVURLAsset(url: joined)
        let videoTracks = try await joinedAsset.loadTracks(withMediaType: .video)
        let audioTracks = try await joinedAsset.loadTracks(withMediaType: .audio)
        let joinedDuration = try await joinedAsset.load(.duration).seconds
        try require(!videoTracks.isEmpty && !audioTracks.isEmpty,
                    "Concatenated recording must preserve both video and audio tracks")
        try require(joinedDuration >= 0.45,
                    "Concatenated recording duration must span both segments, got \(joinedDuration)")
    }

    private static func writeVideoWithAudioFixture(to url: URL, durationSeconds: Double) async throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: 64,
            AVVideoHeightKey: 64
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: videoInput,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: 64,
                kCVPixelBufferHeightKey as String: 64
            ]
        )
        let audioSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderBitRateKey: 64000
        ]
        let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
        writer.add(videoInput)
        writer.add(audioInput)
        guard writer.startWriting() else { throw FeatureFailure(message: "Failed to start AVAssetWriter") }
        writer.startSession(atSourceTime: .zero)

        // Append 2 video frames across durationSeconds
        for idx in 0..<2 {
            while !videoInput.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var pb: CVPixelBuffer?
            CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &pb)
            guard let buffer = pb else { throw FeatureFailure(message: "Failed to allocate pixel buffer") }
            let pts = CMTime(seconds: idx == 0 ? 0 : durationSeconds * 0.5, preferredTimescale: 600)
            adaptor.append(buffer, withPresentationTime: pts)
        }
        videoInput.markAsFinished()

        // Append silent PCM audio buffer matching durationSeconds
        let sampleRate: Double = 44100
        let frameCount = Int(sampleRate * durationSeconds)
        var asbd = AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 2,
            mFramesPerPacket: 1,
            mBytesPerFrame: 2,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 16,
            mReserved: 0
        )
        var formatDesc: CMAudioFormatDescription?
        CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault,
            asbd: &asbd,
            layoutSize: 0,
            layout: nil,
            magicCookieSize: 0,
            magicCookie: nil,
            extensions: nil,
            formatDescriptionOut: &formatDesc
        )
        var blockBuffer: CMBlockBuffer?
        let byteCount = frameCount * 2
        CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        if let blockBuffer {
            CMBlockBufferFillDataBytes(with: 0, blockBuffer: blockBuffer, offsetIntoDestination: 0, dataLength: byteCount)
        }
        var sampleBuffer: CMSampleBuffer?
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: Int32(sampleRate)),
            presentationTimeStamp: .zero,
            decodeTimeStamp: .invalid
        )
        var sampleSize = 2
        CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: frameCount,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        if let sampleBuffer {
            while !audioInput.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            audioInput.append(sampleBuffer)
        }
        audioInput.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw FeatureFailure(message: "Audio+video fixture write failed: \(writer.error?.localizedDescription ?? "unknown")")
        }
    }
}

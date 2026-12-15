import AppKit
import Foundation

// MARK: - JSON

enum JSONToolError: LocalizedError {
    case invalid(String?)

    var errorDescription: String? {
        switch self {
        case .invalid(let detail): return [L("不是有效的 JSON"), detail].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

enum JSONTool {
    static func format(_ text: String) throws -> String {
        try render(parse(text), pretty: true, ascending: nil)
    }

    static func minify(_ text: String) throws -> String {
        try render(parse(text), pretty: false, ascending: nil)
    }

    static func reorder(_ text: String, ascending: Bool) throws -> String {
        try render(parse(text), pretty: true, ascending: ascending)
    }

    static func parse(_ text: String) throws -> Any {
        let data = Data(text.utf8)
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw JSONToolError.invalid((error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String)
        }
    }

    static func render(_ value: Any, pretty: Bool, ascending: Bool?) -> String {
        var output = ""
        write(value, into: &output, level: 0, pretty: pretty, ascending: ascending)
        return output
    }

    private static func write(_ value: Any, into output: inout String,
                              level: Int, pretty: Bool, ascending: Bool?) {
        let indent = pretty ? String(repeating: "  ", count: level) : ""
        let newline = pretty ? "\n" : ""
        let nextIndent = pretty ? String(repeating: "  ", count: level + 1) : ""

        if let dictionary = value as? [String: Any] {
            if dictionary.isEmpty {
                output += "{}"
                return
            }
            var keys = Array(dictionary.keys)
            if let ascending {
                keys.sort { ascending ? $0 < $1 : $0 > $1 }
            } else {
                keys.sort()
            }
            output += "{" + newline
            for (index, key) in keys.enumerated() {
                output += nextIndent + quote(key) + (pretty ? ": " : ":")
                write(dictionary[key] as Any, into: &output, level: level + 1, pretty: pretty, ascending: ascending)
                if index < keys.count - 1 { output += "," }
                output += newline
            }
            output += indent + "}"
        } else if let array = value as? [Any] {
            if array.isEmpty {
                output += "[]"
                return
            }
            output += "[" + newline
            for (index, item) in array.enumerated() {
                output += nextIndent
                write(item, into: &output, level: level + 1, pretty: pretty, ascending: ascending)
                if index < array.count - 1 { output += "," }
                output += newline
            }
            output += indent + "]"
        } else if let string = value as? String {
            output += quote(string)
        } else if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                output += number.boolValue ? "true" : "false"
            } else {
                output += number.stringValue
            }
        } else if value is NSNull {
            output += "null"
        } else {
            output += quote(String(describing: value))
        }
    }

    private static func quote(_ value: String) -> String {
        var result = "\""
        for character in value.unicodeScalars {
            switch character {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if character.value < 0x20 {
                    result += String(format: "\\u%04x", character.value)
                } else {
                    result.unicodeScalars.append(character)
                }
            }
        }
        return result + "\""
    }

    static func escape(_ text: String) -> String {
        quote(text)
    }

    static func unescape(_ text: String) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("\"") && trimmed.hasSuffix("\""),
           let data = trimmed.data(using: .utf8),
           let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? String {
            return value
        }
        return trimmed
            .replacingOccurrences(of: "\\n", with: "\n")
            .replacingOccurrences(of: "\\r", with: "\r")
            .replacingOccurrences(of: "\\t", with: "\t")
            .replacingOccurrences(of: "\\\"", with: "\"")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    /// Removes // and /* */ comments while leaving string literals untouched.
    static func stripComments(_ text: String) -> String {
        var result = ""
        var index = text.startIndex
        var inString = false
        var escaped = false
        while index < text.endIndex {
            let character = text[index]
            let next = text.index(after: index)
            if inString {
                result.append(character)
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false }
                index = next
                continue
            }
            if character == "\"" {
                inString = true
                result.append(character)
                index = next
                continue
            }
            if character == "/", next < text.endIndex, text[next] == "/" {
                var cursor = next
                while cursor < text.endIndex, text[cursor] != "\n" {
                    cursor = text.index(after: cursor)
                }
                index = cursor
                continue
            }
            if character == "/", next < text.endIndex, text[next] == "*" {
                var cursor = text.index(after: next)
                while cursor < text.endIndex {
                    let after = text.index(after: cursor)
                    if text[cursor] == "*", after < text.endIndex, text[after] == "/" {
                        cursor = text.index(after: after)
                        break
                    }
                    cursor = after
                }
                index = cursor
                continue
            }
            result.append(character)
            index = next
        }
        return result
    }

    /// Strips surrounding markdown code fences (e.g. ```json ... ```) from AI output.
    static func stripCodeFences(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("```") else { return trimmed }
        var lines = trimmed.components(separatedBy: .newlines)
        if !lines.isEmpty, lines[0].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            lines.removeFirst()
        }
        if let last = lines.last, last.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
            lines.removeLast()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Fast local heuristic repair for common JSON typos (BOM, code fences,
    /// comments, trailing commas, smart punctuation).
    static func localRepair(_ input: String) -> String? {
        var text = stripCodeFences(input)
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .replacingOccurrences(of: "“", with: "\"")
            .replacingOccurrences(of: "”", with: "\"")
            .replacingOccurrences(of: "，", with: ",")
            .replacingOccurrences(of: "：", with: ":")
        text = stripComments(text)
        text = removeTrailingCommas(text)
        return try? format(text)
    }

    private static func removeTrailingCommas(_ input: String) -> String {
        let chars = Array(input)
        var output = ""
        output.reserveCapacity(chars.count)
        var inString = false
        var escaped = false
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inString {
                output.append(ch)
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                i += 1
                continue
            }
            if ch == "\"" {
                inString = true
                output.append(ch)
                i += 1
                continue
            }
            if ch == "," {
                var j = i + 1
                while j < chars.count, chars[j].isWhitespace { j += 1 }
                if j < chars.count, chars[j] == "}" || chars[j] == "]" {
                    i += 1
                    continue
                }
            }
            output.append(ch)
            i += 1
        }
        return output
    }
}

// MARK: - JSON Syntax Highlighting & Search

enum JSONTokenKind: Equatable {
    case brace       // { } [ ]
    case delimiter   // : ,
    case key         // "fieldName" followed by :
    case string      // "stringValue"
    case number      // -12.34e+5
    case boolean     // true, false
    case null        // null
    case comment     // // or /* */
}

struct JSONSyntaxToken: Equatable {
    let kind: JSONTokenKind
    let range: NSRange
}

enum JSONSyntaxLexer {
    static func tokenize(_ text: String) -> [JSONSyntaxToken] {
        let units = Array(text.utf16)
        let count = units.count
        guard count > 0 else { return [] }

        var tokens: [JSONSyntaxToken] = []
        tokens.reserveCapacity(min(count / 4, 4096))
        var index = 0

        while index < count {
            let u = units[index]
            if u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D {
                index += 1
                continue
            }
            if u == 0x7B || u == 0x7D || u == 0x5B || u == 0x5D {
                tokens.append(JSONSyntaxToken(kind: .brace, range: NSRange(location: index, length: 1)))
                index += 1
                continue
            }
            if u == 0x3A || u == 0x2C {
                tokens.append(JSONSyntaxToken(kind: .delimiter, range: NSRange(location: index, length: 1)))
                index += 1
                continue
            }
            if u == 0x22 {
                let start = index
                index += 1
                while index < count {
                    let ch = units[index]
                    if ch == 0x5C {
                        index = min(index + 2, count)
                        continue
                    }
                    if ch == 0x22 {
                        index += 1
                        break
                    }
                    if ch == 0x0A || ch == 0x0D {
                        break
                    }
                    index += 1
                }
                let isKey = followedByColon(units: units, from: index)
                tokens.append(JSONSyntaxToken(
                    kind: isKey ? .key : .string,
                    range: NSRange(location: start, length: index - start)
                ))
                continue
            }
            if u == 0x2F, index + 1 < count {
                let next = units[index + 1]
                if next == 0x2F {
                    let start = index
                    index += 2
                    while index < count, units[index] != 0x0A, units[index] != 0x0D {
                        index += 1
                    }
                    tokens.append(JSONSyntaxToken(kind: .comment, range: NSRange(location: start, length: index - start)))
                    continue
                }
                if next == 0x2A {
                    let start = index
                    index += 2
                    while index < count {
                        if units[index] == 0x2A, index + 1 < count, units[index + 1] == 0x2F {
                            index += 2
                            break
                        }
                        index += 1
                    }
                    tokens.append(JSONSyntaxToken(kind: .comment, range: NSRange(location: start, length: index - start)))
                    continue
                }
            }
            if u == 0x2D || (u >= 0x30 && u <= 0x39) {
                let start = index
                index += 1
                while index < count {
                    let ch = units[index]
                    let isNumPart = (ch >= 0x30 && ch <= 0x39)
                        || ch == 0x2E || ch == 0x65 || ch == 0x45
                        || ch == 0x2B || ch == 0x2D
                    if isNumPart {
                        index += 1
                    } else {
                        break
                    }
                }
                if index > start + 1 || (u >= 0x30 && u <= 0x39) {
                    tokens.append(JSONSyntaxToken(kind: .number, range: NSRange(location: start, length: index - start)))
                }
                continue
            }
            if matchKeyword([0x74, 0x72, 0x75, 0x65], in: units, at: index) {
                tokens.append(JSONSyntaxToken(kind: .boolean, range: NSRange(location: index, length: 4)))
                index += 4
                continue
            }
            if matchKeyword([0x66, 0x61, 0x6C, 0x73, 0x65], in: units, at: index) {
                tokens.append(JSONSyntaxToken(kind: .boolean, range: NSRange(location: index, length: 5)))
                index += 5
                continue
            }
            if matchKeyword([0x6E, 0x75, 0x6C, 0x6C], in: units, at: index) {
                tokens.append(JSONSyntaxToken(kind: .null, range: NSRange(location: index, length: 4)))
                index += 4
                continue
            }

            index += 1
        }
        return tokens
    }

    /// Detects whether a formatted JSON document uses 2-space or 4-space indentation
    /// so vertical indent guides render one clean line per nesting level.
    static func detectIndentUnit(in text: String) -> Int {
        var minPositiveIndent = Int.max
        var inspectedLines = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            var spaces = 0
            for ch in line {
                if ch == " " { spaces += 1 }
                else if ch == "\t" { spaces += 4 }
                else { break }
            }
            if spaces > 0 {
                minPositiveIndent = min(minPositiveIndent, spaces)
            }
            inspectedLines += 1
            if inspectedLines >= 64 { break }
        }
        if minPositiveIndent >= 4 && minPositiveIndent != Int.max {
            return 4
        }
        return 2
    }

    private static func followedByColon(units: [UInt16], from start: Int) -> Bool {
        var cursor = start
        let count = units.count
        while cursor < count {
            let u = units[cursor]
            if u == 0x20 || u == 0x09 || u == 0x0A || u == 0x0D {
                cursor += 1
                continue
            }
            if u == 0x2F, cursor + 1 < count {
                if units[cursor + 1] == 0x2F {
                    cursor += 2
                    while cursor < count, units[cursor] != 0x0A, units[cursor] != 0x0D { cursor += 1 }
                    continue
                }
                if units[cursor + 1] == 0x2A {
                    cursor += 2
                    while cursor < count {
                        if units[cursor] == 0x2A, cursor + 1 < count, units[cursor + 1] == 0x2F {
                            cursor += 2
                            break
                        }
                        cursor += 1
                    }
                    continue
                }
            }
            return u == 0x3A
        }
        return false
    }

    private static func matchKeyword(_ word: [UInt16], in units: [UInt16], at start: Int) -> Bool {
        let end = start + word.count
        guard end <= units.count else { return false }
        for offset in 0..<word.count where units[start + offset] != word[offset] {
            return false
        }
        if start > 0 && isIdentifierUnit(units[start - 1]) { return false }
        if end < units.count && isIdentifierUnit(units[end]) { return false }
        return true
    }

    private static func isIdentifierUnit(_ u: UInt16) -> Bool {
        (u >= 0x30 && u <= 0x39) || (u >= 0x41 && u <= 0x5A) || (u >= 0x61 && u <= 0x7A) || u == 0x5F
    }
}

enum JSONSearchEngine {
    static func findMatches(in text: String, query: String, matchCase: Bool) -> [NSRange] {
        guard !query.isEmpty, !text.isEmpty else { return [] }
        let nsText = text as NSString
        let totalLength = nsText.length
        let options: NSString.CompareOptions = matchCase ? [.literal] : [.caseInsensitive]
        var results: [NSRange] = []
        var searchRange = NSRange(location: 0, length: totalLength)
        while searchRange.location < totalLength {
            let found = nsText.range(of: query, options: options, range: searchRange)
            guard found.location != NSNotFound, found.length > 0 else { break }
            results.append(found)
            let nextLocation = found.location + found.length
            guard nextLocation <= totalLength else { break }
            searchRange = NSRange(location: nextLocation, length: totalLength - nextLocation)
        }
        return results
    }

    static func initialMatchIndex(matches: [NSRange], anchorLocation: Int) -> Int {
        guard !matches.isEmpty else { return 0 }
        if let index = matches.firstIndex(where: { $0.location >= anchorLocation }) {
            return index
        }
        return 0
    }

    static func stepIndex(current: Int, count: Int, forward: Bool) -> Int {
        guard count > 0 else { return 0 }
        let clamped = min(max(current, 0), count - 1)
        if forward {
            return (clamped + 1) % count
        }
        return (clamped - 1 + count) % count
    }
}

// MARK: - Encoding

enum EncodingMode: String, CaseIterable, Identifiable {
    case base64
    case url
    case unicode
    case hex

    var id: String { rawValue }

    var title: String {
        switch self {
        case .base64: return "Base64"
        case .url: return "URL"
        case .unicode: return "Unicode"
        case .hex: return "Hex"
        }
    }
}

enum EncodingToolError: LocalizedError {
    case invalid(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let message): return L(message)
        }
    }
}

struct LauncherCodecRequest: Equatable {
    let mode: EncodingMode
    let input: String

    init?(_ query: String) {
        let text = query.drop(while: { $0.isWhitespace })
        let word = text.prefix(while: { !$0.isWhitespace })
        switch word.lowercased() {
        case "base64", "b64": mode = .base64
        case "url", "urlencode": mode = .url
        case "unicode", "uni": mode = .unicode
        case "hex": mode = .hex
        default: return nil
        }
        // Only the first space separates the command. Later spaces belong to the input.
        input = String(text[word.endIndex...].dropFirst())
    }

    func preview() -> (encoded: String, decoded: Result<String, Error>) {
        // The two supported encoders accept any Swift string.
        let encoded = (try? EncodingTool.convert(input, mode: mode, decoding: false)) ?? ""
        return (encoded, Result { try EncodingTool.convert(input, mode: mode, decoding: true) })
    }
}

// MARK: - Launcher Color & Timestamp Helpers

struct LauncherColorPreview: Equatable {
    struct Item: Equatable, Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    let red: Int
    let green: Int
    let blue: Int
    let alpha: Double

    var redFraction: Double { Double(red) / 255.0 }
    var greenFraction: Double { Double(green) / 255.0 }
    var blueFraction: Double { Double(blue) / 255.0 }

    var hexString: String {
        if alpha < 0.999 {
            let alphaByte = Int((alpha * 255.0).rounded()).clamped(to: 0...255)
            return String(format: "#%02X%02X%02X%02X", red, green, blue, alphaByte)
        }
        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    var rgbString: String {
        if alpha < 0.999 {
            return "rgba(\(red), \(green), \(blue), \(Self.formatAlpha(alpha)))"
        }
        return "rgb(\(red), \(green), \(blue))"
    }

    var hslString: String {
        let (h, s, l) = Self.rgbToHSL(r: red, g: green, b: blue)
        if alpha < 0.999 {
            return "hsla(\(h), \(s)%, \(l)%, \(Self.formatAlpha(alpha)))"
        }
        return "hsl(\(h), \(s)%, \(l)%)"
    }

    var items: [Item] {
        [
            Item(label: "HEX", value: hexString),
            Item(label: "RGB", value: rgbString),
            Item(label: "HSL", value: hslString)
        ]
    }

    static func parse(_ raw: String) -> Self? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("#") {
            return parseHex(String(trimmed.dropFirst()))
        }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("rgb(") || lower.hasPrefix("rgba(") {
            return parseRGBFunction(lower)
        }
        if lower.hasPrefix("hsl(") || lower.hasPrefix("hsla(") {
            return parseHSLFunction(lower)
        }
        return nil
    }

    private static func parseHex(_ digits: String) -> Self? {
        let expanded: String
        switch digits.count {
        case 3:
            expanded = digits.map { "\($0)\($0)" }.joined() + "FF"
        case 6:
            expanded = digits + "FF"
        case 8:
            expanded = digits
        default:
            return nil
        }
        guard expanded.unicodeScalars.allSatisfy({
            (0x30...0x39).contains($0.value) ||
            (0x41...0x46).contains($0.value) ||
            (0x61...0x66).contains($0.value)
        }) else { return nil }
        let chars = Array(expanded)
        guard let r = Int(String(chars[0...1]), radix: 16),
              let g = Int(String(chars[2...3]), radix: 16),
              let b = Int(String(chars[4...5]), radix: 16),
              let a = Int(String(chars[6...7]), radix: 16) else { return nil }
        return Self(red: r, green: g, blue: b, alpha: Double(a) / 255.0)
    }

    private static func parseRGBFunction(_ lower: String) -> Self? {
        guard let open = lower.firstIndex(of: "("),
              lower.hasSuffix(")") else { return nil }
        let hasAlpha = lower.hasPrefix("rgba(")
        let body = lower[lower.index(after: open)..<lower.index(before: lower.endIndex)]
        let tokens = body.split { $0 == "," || $0 == "/" || $0.isWhitespace }
            .map(String.init)
            .filter { !$0.isEmpty }
        guard tokens.count == (hasAlpha ? 4 : 3),
              let r = Int(tokens[0]), (0...255).contains(r),
              let g = Int(tokens[1]), (0...255).contains(g),
              let b = Int(tokens[2]), (0...255).contains(b) else { return nil }
        var alpha = 1.0
        if hasAlpha {
            guard let parsedAlpha = parseAlphaToken(tokens[3]) else { return nil }
            alpha = parsedAlpha
        }
        return Self(red: r, green: g, blue: b, alpha: alpha)
    }

    private static func parseHSLFunction(_ lower: String) -> Self? {
        guard let open = lower.firstIndex(of: "("),
              lower.hasSuffix(")") else { return nil }
        let hasAlpha = lower.hasPrefix("hsla(")
        let body = lower[lower.index(after: open)..<lower.index(before: lower.endIndex)]
        let tokens = body.split { $0 == "," || $0 == "/" || $0.isWhitespace }
            .map(String.init)
            .filter { !$0.isEmpty }
        guard tokens.count == (hasAlpha ? 4 : 3),
              let h = Double(tokens[0].replacingOccurrences(of: "deg", with: "")),
              (0...360).contains(h),
              tokens[1].hasSuffix("%"),
              let s = Double(tokens[1].dropLast()), (0...100).contains(s),
              tokens[2].hasSuffix("%"),
              let l = Double(tokens[2].dropLast()), (0...100).contains(l) else { return nil }
        var alpha = 1.0
        if hasAlpha {
            guard let parsedAlpha = parseAlphaToken(tokens[3]) else { return nil }
            alpha = parsedAlpha
        }
        let (r, g, b) = hslToRGB(h: h, s: s / 100.0, l: l / 100.0)
        return Self(red: r, green: g, blue: b, alpha: alpha)
    }

    private static func parseAlphaToken(_ token: String) -> Double? {
        if token.hasSuffix("%"), let pct = Double(token.dropLast()), (0...100).contains(pct) {
            return pct / 100.0
        }
        guard let value = Double(token), (0...1).contains(value) else { return nil }
        return value
    }

    private static func formatAlpha(_ alpha: Double) -> String {
        let rounded = (alpha * 100).rounded() / 100
        if rounded == rounded.rounded() {
            return String(Int(rounded))
        }
        var text = String(format: "%.2f", rounded)
        while text.hasSuffix("0") { text.removeLast() }
        return text
    }

    private static func rgbToHSL(r: Int, g: Int, b: Int) -> (Int, Int, Int) {
        let rf = Double(r) / 255.0
        let gf = Double(g) / 255.0
        let bf = Double(b) / 255.0
        let maxC = max(rf, gf, bf)
        let minC = min(rf, gf, bf)
        let delta = maxC - minC
        let l = (maxC + minC) / 2.0
        guard delta > 0.00001 else {
            return (0, 0, Int((l * 100.0).rounded()))
        }
        let s = delta / (1.0 - abs(2.0 * l - 1.0))
        var hue: Double
        if maxC == rf {
            hue = ((gf - bf) / delta).truncatingRemainder(dividingBy: 6.0)
        } else if maxC == gf {
            hue = ((bf - rf) / delta) + 2.0
        } else {
            hue = ((rf - gf) / delta) + 4.0
        }
        hue *= 60.0
        if hue < 0 { hue += 360.0 }
        return (
            Int(hue.rounded()) % 360,
            Int((s * 100.0).rounded()).clamped(to: 0...100),
            Int((l * 100.0).rounded()).clamped(to: 0...100)
        )
    }

    private static func hslToRGB(h: Double, s: Double, l: Double) -> (Int, Int, Int) {
        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let hPrime = (h.truncatingRemainder(dividingBy: 360.0)) / 60.0
        let x = c * (1.0 - abs(hPrime.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let (r1, g1, b1): (Double, Double, Double)
        switch hPrime {
        case 0..<1: (r1, g1, b1) = (c, x, 0)
        case 1..<2: (r1, g1, b1) = (x, c, 0)
        case 2..<3: (r1, g1, b1) = (0, c, x)
        case 3..<4: (r1, g1, b1) = (0, x, c)
        case 4..<5: (r1, g1, b1) = (x, 0, c)
        default:    (r1, g1, b1) = (c, 0, x)
        }
        let m = l - c / 2.0
        return (
            Int(((r1 + m) * 255.0).rounded()).clamped(to: 0...255),
            Int(((g1 + m) * 255.0).rounded()).clamped(to: 0...255),
            Int(((b1 + m) * 255.0).rounded()).clamped(to: 0...255)
        )
    }
}

enum ScreenColorPickerFormatter {
    static func preview(from color: NSColor) -> LauncherColorPreview? {
        guard let rgb = color.usingColorSpace(.sRGB) ?? color.usingColorSpace(.deviceRGB) else {
            return nil
        }
        let red = Int((min(max(rgb.redComponent, 0), 1) * 255.0).rounded())
        let green = Int((min(max(rgb.greenComponent, 0), 1) * 255.0).rounded())
        let blue = Int((min(max(rgb.blueComponent, 0), 1) * 255.0).rounded())
        return LauncherColorPreview(red: red, green: green, blue: blue, alpha: 1.0)
    }

    static func hexString(from color: NSColor) -> String? {
        preview(from: color)?.hexString
    }

    static func rgbString(from color: NSColor) -> String? {
        preview(from: color)?.rgbString
    }
}

// MARK: - Line-by-Line Code & Text Diff

struct TextDiffLine: Identifiable, Equatable {
    enum Kind: Equatable {
        case unchanged
        case added
        case removed
    }

    let id: Int
    let kind: Kind
    let leftLineNumber: Int?
    let rightLineNumber: Int?
    let text: String
}

struct TextDiffSummary: Equatable {
    let lines: [TextDiffLine]
    let addedCount: Int
    let removedCount: Int
    let unchangedCount: Int

    var hasDifferences: Bool { addedCount > 0 || removedCount > 0 }
}

enum TextDiffTool {
    static func diff(left: String, right: String, ignoreWhitespace: Bool = false) -> TextDiffSummary {
        let leftLines = left.isEmpty ? [] : left.components(separatedBy: .newlines)
        let rightLines = right.isEmpty ? [] : right.components(separatedBy: .newlines)

        let normLeft = ignoreWhitespace ? leftLines.map { $0.trimmingCharacters(in: .whitespaces) } : leftLines
        let normRight = ignoreWhitespace ? rightLines.map { $0.trimmingCharacters(in: .whitespaces) } : rightLines

        let m = normLeft.count
        let n = normRight.count

        var prefix = 0
        while prefix < m && prefix < n && normLeft[prefix] == normRight[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < (m - prefix) && suffix < (n - prefix) &&
              normLeft[m - 1 - suffix] == normRight[n - 1 - suffix] {
            suffix += 1
        }

        var output: [TextDiffLine] = []
        output.reserveCapacity(max(m, n) + 16)
        var nextID = 0
        var added = 0
        var removed = 0
        var unchanged = 0

        for i in 0..<prefix {
            output.append(TextDiffLine(id: nextID, kind: .unchanged, leftLineNumber: i + 1, rightLineNumber: i + 1, text: leftLines[i]))
            nextID += 1
            unchanged += 1
        }

        let midLeftCount = m - prefix - suffix
        let midRightCount = n - prefix - suffix

        if midLeftCount > 0 && midRightCount > 0 && midLeftCount * midRightCount <= 250_000 {
            var dp = Array(repeating: Array(repeating: 0, count: midRightCount + 1), count: midLeftCount + 1)
            for i in stride(from: midLeftCount - 1, through: 0, by: -1) {
                for j in stride(from: midRightCount - 1, through: 0, by: -1) {
                    if normLeft[prefix + i] == normRight[prefix + j] {
                        dp[i][j] = dp[i + 1][j + 1] + 1
                    } else {
                        dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                    }
                }
            }
            var i = 0
            var j = 0
            while i < midLeftCount && j < midRightCount {
                if normLeft[prefix + i] == normRight[prefix + j] {
                    output.append(TextDiffLine(
                        id: nextID, kind: .unchanged,
                        leftLineNumber: prefix + i + 1,
                        rightLineNumber: prefix + j + 1,
                        text: leftLines[prefix + i]
                    ))
                    nextID += 1
                    unchanged += 1
                    i += 1
                    j += 1
                } else if dp[i + 1][j] >= dp[i][j + 1] {
                    output.append(TextDiffLine(
                        id: nextID, kind: .removed,
                        leftLineNumber: prefix + i + 1,
                        rightLineNumber: nil,
                        text: leftLines[prefix + i]
                    ))
                    nextID += 1
                    removed += 1
                    i += 1
                } else {
                    output.append(TextDiffLine(
                        id: nextID, kind: .added,
                        leftLineNumber: nil,
                        rightLineNumber: prefix + j + 1,
                        text: rightLines[prefix + j]
                    ))
                    nextID += 1
                    added += 1
                    j += 1
                }
            }
            while i < midLeftCount {
                output.append(TextDiffLine(
                    id: nextID, kind: .removed,
                    leftLineNumber: prefix + i + 1, rightLineNumber: nil,
                    text: leftLines[prefix + i]
                ))
                nextID += 1
                removed += 1
                i += 1
            }
            while j < midRightCount {
                output.append(TextDiffLine(
                    id: nextID, kind: .added,
                    leftLineNumber: nil, rightLineNumber: prefix + j + 1,
                    text: rightLines[prefix + j]
                ))
                nextID += 1
                added += 1
                j += 1
            }
        } else {
            for i in 0..<midLeftCount {
                output.append(TextDiffLine(
                    id: nextID, kind: .removed,
                    leftLineNumber: prefix + i + 1, rightLineNumber: nil,
                    text: leftLines[prefix + i]
                ))
                nextID += 1
                removed += 1
            }
            for j in 0..<midRightCount {
                output.append(TextDiffLine(
                    id: nextID, kind: .added,
                    leftLineNumber: nil, rightLineNumber: prefix + j + 1,
                    text: rightLines[prefix + j]
                ))
                nextID += 1
                added += 1
            }
        }

        for s in 0..<suffix {
            let li = m - suffix + s
            let ri = n - suffix + s
            output.append(TextDiffLine(
                id: nextID, kind: .unchanged,
                leftLineNumber: li + 1, rightLineNumber: ri + 1,
                text: leftLines[li]
            ))
            nextID += 1
            unchanged += 1
        }

        return TextDiffSummary(lines: output, addedCount: added, removedCount: removed, unchangedCount: unchanged)
    }
}

struct LauncherTimestampPreview: Equatable {
    let localDateTime: String
    let iso8601UTC: String
    let unixSeconds: String
    let unixMilliseconds: String

    static func parse(_ raw: String, timeZone: TimeZone = .current) -> Self? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.count == 10 || trimmed.count == 13),
              trimmed.allSatisfy(\.isNumber),
              let number = Int64(trimmed) else { return nil }
        let seconds: TimeInterval
        let secInt: Int64
        let msInt: Int64
        if trimmed.count == 10 {
            guard (946_684_800...4_102_444_800).contains(number) else { return nil }
            seconds = TimeInterval(number)
            secInt = number
            msInt = number * 1000
        } else {
            guard (946_684_800_000...4_102_444_800_000).contains(number) else { return nil }
            seconds = TimeInterval(number) / 1000.0
            secInt = number / 1000
            msInt = number
        }
        let date = Date(timeIntervalSince1970: seconds)
        return from(date: date, secInt: secInt, msInt: msInt, timeZone: timeZone)
    }

    /// Parses either a Unix timestamp (10/13 digits) or common local date/time strings (`yyyy-MM-dd`, `yyyy-MM-dd HH:mm:ss`).
    static func parseFlexible(_ raw: String, timeZone: TimeZone = .current) -> Self? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let direct = parse(trimmed, timeZone: timeZone) { return direct }
        let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy/MM/dd HH:mm:ss", "yyyy-MM-dd", "yyyy/MM/dd"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return from(date: date, timeZone: timeZone)
            }
        }
        let iso = ISO8601DateFormatter()
        if let date = iso.date(from: trimmed) {
            return from(date: date, timeZone: timeZone)
        }
        return nil
    }

    static func current(now: Date = Date(), timeZone: TimeZone = .current) -> Self {
        from(date: now, timeZone: timeZone)
    }

    private static func from(date: Date, secInt: Int64? = nil, msInt: Int64? = nil,
                             timeZone: TimeZone = .current) -> Self {
        let seconds = secInt ?? Int64(date.timeIntervalSince1970)
        let millis = msInt ?? Int64((date.timeIntervalSince1970 * 1000.0).rounded())
        let localFormatter = DateFormatter()
        localFormatter.locale = Locale(identifier: "en_US_POSIX")
        localFormatter.timeZone = timeZone
        localFormatter.dateFormat = "yyyy-MM-dd HH:mm:ss"

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        isoFormatter.formatOptions = [.withInternetDateTime]

        return Self(
            localDateTime: localFormatter.string(from: date),
            iso8601UTC: isoFormatter.string(from: date),
            unixSeconds: String(seconds),
            unixMilliseconds: String(millis)
        )
    }
}

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

enum EncodingTool {
    static func convert(_ input: String, mode: EncodingMode, decoding: Bool) throws -> String {
        switch (mode, decoding) {
        case (.base64, false):
            return Data(input.utf8).base64EncodedString()
        case (.base64, true):
            return try decodeBase64(input)
        case (.url, false):
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._~")
            return input.addingPercentEncoding(withAllowedCharacters: allowed) ?? input
        case (.url, true):
            guard let text = input.removingPercentEncoding else {
                throw EncodingToolError.invalid("不是有效的 URL 编码")
            }
            return text
        case (.unicode, false):
            return input.unicodeScalars.map { scalar in
                scalar.value > 0xFFFF
                    ? String(format: "\\u%04x\\u%04x",
                             (scalar.value - 0x10000) / 0x400 + 0xD800,
                             (scalar.value - 0x10000) % 0x400 + 0xDC00)
                    : String(format: "\\u%04x", scalar.value)
            }.joined()
        case (.unicode, true):
            return try decodeUnicode(input)
        case (.hex, false):
            return Data(input.utf8).map { String(format: "%02x", $0) }.joined()
        case (.hex, true):
            return try decodeHex(input)
        }
    }

    private static func decodeBase64(_ input: String) throws -> String {
        if input.isEmpty { return "" }
        let compact = input.filter { !$0.isWhitespace }
        guard !compact.isEmpty else {
            throw EncodingToolError.invalid("不是有效的 Base64")
        }
        // Accept both standard and URL-safe Base64, plus unpadded payloads like JWT segments.
        var normalized = compact
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        var sawPadding = false
        var paddingCount = 0
        for scalar in normalized.unicodeScalars {
            let value = scalar.value
            let isBase64Digit = (value >= 0x41 && value <= 0x5A)
                || (value >= 0x61 && value <= 0x7A)
                || (value >= 0x30 && value <= 0x39)
                || value == 0x2B
                || value == 0x2F
            if isBase64Digit {
                if sawPadding {
                    throw EncodingToolError.invalid("不是有效的 Base64")
                }
            } else if value == 0x3D {
                sawPadding = true
                paddingCount += 1
                if paddingCount > 2 {
                    throw EncodingToolError.invalid("不是有效的 Base64")
                }
            } else {
                throw EncodingToolError.invalid("不是有效的 Base64")
            }
        }

        if !sawPadding {
            switch normalized.count % 4 {
            case 0: break
            case 2: normalized += "=="
            case 3: normalized += "="
            default: throw EncodingToolError.invalid("不是有效的 Base64")
            }
        } else if normalized.count % 4 != 0 {
            throw EncodingToolError.invalid("不是有效的 Base64")
        }

        guard let data = Data(base64Encoded: normalized) else {
            throw EncodingToolError.invalid("不是有效的 Base64")
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw EncodingToolError.invalid("解码结果不是有效的 UTF-8")
        }
        return text
    }

    private static func decodeHex(_ input: String) throws -> String {
        if input.isEmpty { return "" }
        let tokens = input.split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else {
            throw EncodingToolError.invalid("包含非十六进制字符")
        }
        var digits = ""
        for token in tokens {
            if token.hasPrefix("0x") || token.hasPrefix("0X") {
                let stripped = token.dropFirst(2)
                if stripped.isEmpty {
                    throw EncodingToolError.invalid("包含非十六进制字符")
                }
                digits += stripped
            } else {
                digits += token
            }
        }
        guard digits.count % 2 == 0 else {
            throw EncodingToolError.invalid("十六进制长度必须是偶数")
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(digits.count / 2)
        var index = digits.startIndex
        while index < digits.endIndex {
            let next = digits.index(index, offsetBy: 2)
            guard let byte = UInt8(digits[index..<next], radix: 16) else {
                throw EncodingToolError.invalid("包含非十六进制字符")
            }
            bytes.append(byte)
            index = next
        }
        guard let text = String(bytes: bytes, encoding: .utf8) else {
            throw EncodingToolError.invalid("解码结果不是有效的 UTF-8")
        }
        return text
    }

    private static func decodeUnicode(_ input: String) throws -> String {
        var result = ""
        var index = input.startIndex
        while index < input.endIndex {
            let character = input[index]
            let next = input.index(after: index)
            guard character == "\\", next < input.endIndex, input[next] == "u" else {
                result.append(character)
                index = next
                continue
            }
            let afterU = input.index(after: next)
            if afterU < input.endIndex, input[afterU] == "{" {
                let hexStart = input.index(after: afterU)
                guard let closeBrace = input[hexStart...].firstIndex(of: "}"),
                      closeBrace > hexStart,
                      let value = UInt32(input[hexStart..<closeBrace], radix: 16),
                      let scalar = Unicode.Scalar(value) else {
                    throw EncodingToolError.invalid("Unicode 转义格式不正确")
                }
                result.unicodeScalars.append(scalar)
                index = input.index(after: closeBrace)
                continue
            }
            guard let end = input.index(afterU, offsetBy: 4, limitedBy: input.endIndex),
                  let value = UInt32(input[afterU..<end], radix: 16) else {
                throw EncodingToolError.invalid("Unicode 转义格式不正确")
            }
            if value >= 0xD800 && value <= 0xDBFF {
                guard end < input.endIndex, input[end] == "\\" else {
                    throw EncodingToolError.invalid("Unicode 转义格式不正确")
                }
                let lowU = input.index(after: end)
                guard lowU < input.endIndex, input[lowU] == "u" else {
                    throw EncodingToolError.invalid("Unicode 转义格式不正确")
                }
                let lowStart = input.index(after: lowU)
                guard let lowEnd = input.index(lowStart, offsetBy: 4, limitedBy: input.endIndex),
                      let low = UInt32(input[lowStart..<lowEnd], radix: 16),
                      low >= 0xDC00 && low <= 0xDFFF else {
                    throw EncodingToolError.invalid("Unicode 转义格式不正确")
                }
                let scalarValue = 0x10000 + (value - 0xD800) * 0x400 + (low - 0xDC00)
                guard let scalar = Unicode.Scalar(scalarValue) else {
                    throw EncodingToolError.invalid("Unicode 转义格式不正确")
                }
                result.unicodeScalars.append(scalar)
                index = lowEnd
                continue
            }
            guard let scalar = Unicode.Scalar(value) else {
                throw EncodingToolError.invalid("Unicode 转义格式不正确")
            }
            result.unicodeScalars.append(scalar)
            index = end
        }
        return result
    }
}

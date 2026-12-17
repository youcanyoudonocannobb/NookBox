import Foundation

enum CodeLanguage: String, CaseIterable, Identifiable, Hashable {
    case javascript
    case typescript
    case java
    case go
    case python
    case swift
    case kotlin
    case rust
    case csharp
    case json

    var id: String { rawValue }

    var title: String {
        switch self {
        case .javascript: return "JavaScript"
        case .typescript: return "TypeScript"
        case .java: return "Java"
        case .go: return "Go"
        case .python: return "Python"
        case .swift: return "Swift"
        case .kotlin: return "Kotlin"
        case .rust: return "Rust"
        case .csharp: return "C#"
        case .json: return "JSON"
        }
    }

    var shortName: String {
        switch self {
        case .javascript: return "JS"
        case .typescript: return "TS"
        case .java: return "Java"
        case .go: return "Go"
        case .python: return "Py"
        case .swift: return "Swift"
        case .kotlin: return "Kt"
        case .rust: return "Rust"
        case .csharp: return "C#"
        case .json: return "JSON"
        }
    }

    var fileExtension: String {
        switch self {
        case .javascript: return "js"
        case .typescript: return "ts"
        case .java: return "java"
        case .go: return "go"
        case .python: return "py"
        case .swift: return "swift"
        case .kotlin: return "kt"
        case .rust: return "rs"
        case .csharp: return "cs"
        case .json: return "json"
        }
    }
}

struct CodeConversionPreset: Identifiable, Equatable {
    let source: CodeLanguage
    let target: CodeLanguage

    var id: String { "\(source.rawValue)->\(target.rawValue)" }
    var label: String { "\(source.shortName) → \(target.shortName)" }

    static let defaults: [CodeConversionPreset] = [
        .init(source: .javascript, target: .typescript),
        .init(source: .typescript, target: .javascript),
        .init(source: .java, target: .go),
        .init(source: .go, target: .java),
        .init(source: .python, target: .go),
        .init(source: .json, target: .typescript),
        .init(source: .json, target: .go),
        .init(source: .json, target: .java)
    ]
}

enum CodeConverterError: LocalizedError {
    case emptyInput
    case sameLanguage
    case aiNotConfigured
    case invalidJSON

    var errorDescription: String? {
        switch self {
        case .emptyInput:
            return L("请先输入需要转换的代码。")
        case .sameLanguage:
            return L("源语言和目标语言相同，请切换其中一个。")
        case .aiNotConfigured:
            return L("尚未配置 AI 服务，请先在「偏好设置 → 识字与翻译 → AI 翻译」填写接口与 API Key。")
        case .invalidJSON:
            return L("输入的 JSON 格式无效，请先检查或使用 AI 修复 JSON。")
        }
    }
}

struct CodeConversionOutput {
    let code: String
    let usedAI: Bool
}

enum CodeConverterService {
    /// Repairs malformed JSON using the user's configured AI provider, falling
    /// back to local syntax cleanup when it can fix the JSON immediately.
    static func repairJSON(
        _ raw: String,
        configuration: AITranslationConfiguration,
        apiKey: String,
        service: AITranslationService = AITranslationService()
    ) async throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CodeConverterError.emptyInput }

        let hasAI = configuration.isConfigured && (!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || configuration.allowsEmptyAPIKey)
        if !hasAI {
            if let local = JSONTool.localRepair(trimmed) {
                return local
            }
            throw CodeConverterError.aiNotConfigured
        }

        let systemPrompt = """
        You are a strict JSON repair engine. Fix all syntax errors in the user's malformed JSON \
        (missing quotes, single quotes, trailing commas, unescaped newlines/quotes, comments, missing brackets or braces, JS object literals). \
        Preserve all original keys and values faithfully. \
        Return ONLY valid, parseable JSON with no Markdown code fences and no explanation.
        """
        let response = try await service.completeWithProtocolFallback(
            systemPrompt: systemPrompt,
            userPrompt: trimmed,
            temperature: 0.0,
            configuration: configuration,
            apiKey: apiKey
        )
        let cleaned = JSONTool.stripCodeFences(response.text)
        if let formatted = try? JSONTool.format(cleaned) {
            return formatted
        }
        if let local = JSONTool.localRepair(cleaned) {
            return local
        }
        return cleaned
    }

    /// Converts code between programming languages (JS <-> TS, Java <-> Go, etc.).
    /// Uses instant offline struct/interface generation for JSON -> typed models
    /// when `preferOfflineForJSON` is true, and routes general code conversion
    /// through the user's configured AI provider.
    static func convert(
        code: String,
        from source: CodeLanguage,
        to target: CodeLanguage,
        preferOfflineForJSON: Bool = true,
        configuration: AITranslationConfiguration,
        apiKey: String,
        service: AITranslationService = AITranslationService()
    ) async throws -> CodeConversionOutput {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CodeConverterError.emptyInput }
        guard source != target else { throw CodeConverterError.sameLanguage }

        if source == .json, preferOfflineForJSON,
           let generated = try? JSONToCodeGenerator.generate(json: trimmed, target: target) {
            return CodeConversionOutput(code: generated, usedAI: false)
        }

        let hasAI = configuration.isConfigured && (!apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || configuration.allowsEmptyAPIKey)
        guard hasAI else {
            if source == .json, let generated = try? JSONToCodeGenerator.generate(json: trimmed, target: target) {
                return CodeConversionOutput(code: generated, usedAI: false)
            }
            throw CodeConverterError.aiNotConfigured
        }

        let systemPrompt = """
        You are a senior polyglot software engineer. Convert the user's \(source.title) code into clean, \
        idiomatic, production-ready \(target.title) code. \
        Preserve behavior, edge cases, types, naming conventions, and comments appropriately for \(target.title). \
        Return ONLY the converted \(target.title) code without Markdown fences and without commentary.
        """
        let result = try await service.completeWithProtocolFallback(
            systemPrompt: systemPrompt,
            userPrompt: trimmed,
            temperature: 0.15,
            configuration: configuration,
            apiKey: apiKey
        )
        return CodeConversionOutput(code: JSONTool.stripCodeFences(result.text), usedAI: true)
    }
}

// MARK: - Offline JSON -> Typed Model Generator

enum JSONToCodeGenerator {
    static func generate(json: String, target: CodeLanguage, rootName: String = "Root") throws -> String {
        guard let data = json.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            throw CodeConverterError.invalidJSON
        }
        let rootObject: [String: Any]
        if let dict = parsed as? [String: Any] {
            rootObject = dict
        } else if let array = parsed as? [Any], let first = array.first as? [String: Any] {
            rootObject = first
        } else {
            throw CodeConverterError.invalidJSON
        }

        var declarations: [String] = []
        var usedNames = Set<String>()
        try emitObject(name: rootName, dict: rootObject, target: target, usedNames: &usedNames, declarations: &declarations)
        return declarations.joined(separator: "\n\n")
    }

    private static func emitObject(
        name: String,
        dict: [String: Any],
        target: CodeLanguage,
        usedNames: inout Set<String>,
        declarations: inout [String]
    ) throws {
        let typeName = uniqueTypeName(base: pascalCase(name), used: &usedNames)
        let sortedKeys = dict.keys.sorted()
        var fields: [(key: String, type: String)] = []

        for key in sortedKeys {
            let value = dict[key]!
            let fieldType = try resolveType(
                for: value,
                fieldName: key,
                target: target,
                usedNames: &usedNames,
                declarations: &declarations
            )
            fields.append((key: key, type: fieldType))
        }

        switch target {
        case .typescript:
            let body = fields.map { "  \(safeTSKey($0.key)): \($0.type);" }.joined(separator: "\n")
            declarations.insert("export interface \(typeName) {\n\(body)\n}", at: 0)
        case .go:
            let body = fields.map { "    \(pascalCase($0.key)) \($0.type) `json:\"\($0.key)\"`" }.joined(separator: "\n")
            declarations.insert("type \(typeName) struct {\n\(body)\n}", at: 0)
        case .java:
            let body = fields.map { "    private \($0.type) \(camelCase($0.key));" }.joined(separator: "\n")
            declarations.insert("public class \(typeName) {\n\(body)\n}", at: 0)
        case .swift:
            let body = fields.map { "    let \(camelCase($0.key)): \($0.type)" }.joined(separator: "\n")
            declarations.insert("struct \(typeName): Codable {\n\(body)\n}", at: 0)
        case .kotlin:
            let body = fields.map { "    val \(camelCase($0.key)): \($0.type)" }.joined(separator: ",\n")
            declarations.insert("data class \(typeName)(\n\(body)\n)", at: 0)
        case .rust:
            let body = fields.map { "    pub \(snakeCase($0.key)): \($0.type)," }.joined(separator: "\n")
            declarations.insert("#[derive(Debug, Serialize, Deserialize)]\npub struct \(typeName) {\n\(body)\n}", at: 0)
        case .csharp:
            let body = fields.map { "    public \($0.type) \(pascalCase($0.key)) { get; set; }" }.joined(separator: "\n")
            declarations.insert("public class \(typeName)\n{\n\(body)\n}", at: 0)
        case .python:
            let body = fields.map { "    \(snakeCase($0.key)): \($0.type)" }.joined(separator: "\n")
            declarations.insert("@dataclass\nclass \(typeName):\n\(body.isEmpty ? "    pass" : body)", at: 0)
        case .javascript:
            let body = fields.map { " * @property {\($0.type)} \($0.key)" }.joined(separator: "\n")
            declarations.insert("/**\n * @typedef {Object} \(typeName)\n\(body)\n */", at: 0)
        case .json:
            throw CodeConverterError.sameLanguage
        }
    }

    private static func resolveType(
        for value: Any,
        fieldName: String,
        target: CodeLanguage,
        usedNames: inout Set<String>,
        declarations: inout [String]
    ) throws -> String {
        if value is NSNull {
            return anyType(for: target)
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return boolType(for: target)
            }
            let isInteger = floor(number.doubleValue) == number.doubleValue
            return numberType(isInteger: isInteger, for: target)
        }
        if value is String {
            return stringType(for: target)
        }
        if let dict = value as? [String: Any] {
            let childName = pascalCase(fieldName)
            try emitObject(name: childName, dict: dict, target: target, usedNames: &usedNames, declarations: &declarations)
            return childName
        }
        if let array = value as? [Any] {
            let elementType: String
            if let first = array.first {
                elementType = try resolveType(
                    for: first,
                    fieldName: singularize(fieldName),
                    target: target,
                    usedNames: &usedNames,
                    declarations: &declarations
                )
            } else {
                elementType = anyType(for: target)
            }
            return arrayType(element: elementType, for: target)
        }
        return anyType(for: target)
    }

    private static func stringType(for target: CodeLanguage) -> String {
        switch target {
        case .typescript, .javascript, .go, .csharp: return "string"
        case .java, .swift, .kotlin, .rust: return "String"
        case .python: return "str"
        case .json: return "string"
        }
    }

    private static func boolType(for target: CodeLanguage) -> String {
        switch target {
        case .typescript, .javascript, .java: return "boolean"
        case .go, .rust, .csharp: return "bool"
        case .python: return "bool"
        case .swift: return "Bool"
        case .kotlin: return "Boolean"
        case .json: return "boolean"
        }
    }

    private static func numberType(isInteger: Bool, for target: CodeLanguage) -> String {
        switch target {
        case .typescript, .javascript: return "number"
        case .go: return isInteger ? "int64" : "float64"
        case .java: return isInteger ? "long" : "double"
        case .swift: return isInteger ? "Int" : "Double"
        case .kotlin: return isInteger ? "Long" : "Double"
        case .rust: return isInteger ? "i64" : "f64"
        case .csharp: return isInteger ? "long" : "double"
        case .python: return isInteger ? "int" : "float"
        case .json: return "number"
        }
    }

    private static func anyType(for target: CodeLanguage) -> String {
        switch target {
        case .typescript: return "unknown"
        case .javascript: return "*"
        case .go: return "any"
        case .java: return "Object"
        case .swift: return "String?"
        case .kotlin: return "Any?"
        case .rust: return "serde_json::Value"
        case .csharp: return "object"
        case .python: return "Any"
        case .json: return "any"
        }
    }

    private static func arrayType(element: String, for target: CodeLanguage) -> String {
        switch target {
        case .typescript: return "\(element)[]"
        case .javascript: return "Array<\(element)>"
        case .go: return "[]\(element)"
        case .java: return "List<\(element)>"
        case .swift: return "[\(element)]"
        case .kotlin: return "List<\(element)>"
        case .rust: return "Vec<\(element)>"
        case .csharp: return "List<\(element)>"
        case .python: return "list[\(element)]"
        case .json: return "[\(element)]"
        }
    }

    private static func words(from raw: String) -> [String] {
        let split = raw
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .split(separator: "_")
            .map(String.init)
        var out: [String] = []
        for token in split {
            var current = ""
            for ch in token {
                if ch.isUppercase && !current.isEmpty && current.last?.isLowercase == true {
                    out.append(current)
                    current = String(ch)
                } else {
                    current.append(ch)
                }
            }
            if !current.isEmpty { out.append(current) }
        }
        return out.isEmpty ? ["Item"] : out
    }

    private static func pascalCase(_ raw: String) -> String {
        words(from: raw).map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    private static func camelCase(_ raw: String) -> String {
        let parts = words(from: raw)
        guard let first = parts.first else { return "field" }
        return first.lowercased() + parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }

    private static func snakeCase(_ raw: String) -> String {
        words(from: raw).map { $0.lowercased() }.joined(separator: "_")
    }

    private static func singularize(_ raw: String) -> String {
        if raw.lowercased().hasSuffix("ies"), raw.count > 3 {
            return String(raw.dropLast(3)) + "y"
        }
        if raw.lowercased().hasSuffix("s"), raw.count > 1 {
            return String(raw.dropLast())
        }
        return raw + "Item"
    }

    private static func safeTSKey(_ key: String) -> String {
        let valid = key.range(of: "^[A-Za-z_$][A-Za-z0-9_$]*$", options: .regularExpression) != nil
        return valid ? key : "\"\(key)\""
    }

    private static func uniqueTypeName(base: String, used: inout Set<String>) -> String {
        var candidate = base.isEmpty ? "Item" : base
        var suffix = 2
        while !used.insert(candidate).inserted {
            candidate = "\(base)\(suffix)"
            suffix += 1
        }
        return candidate
    }
}

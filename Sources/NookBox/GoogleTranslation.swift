import Foundation

enum GoogleTranslationError: LocalizedError {
    case rateLimited
    case invalidResponse
    case emptyResponse
    case server(Int)

    var errorDescription: String? {
        switch self {
        case .rateLimited:
            return L("谷歌翻译暂时限流，请稍后重试或切换网络节点。")
        case .invalidResponse:
            return L("谷歌翻译返回了无法识别的数据，请检查网络连接或稍后重试。")
        case .emptyResponse:
            return L("谷歌翻译没有返回译文，请稍后重试。")
        case .server(let status):
            return String(format: L("谷歌翻译请求失败（HTTP %d）。"), status)
        }
    }
}

struct GoogleTranslationService {
    var session: URLSession = .shared

    private static let browserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"
    private static let formAllowedCharacters =
        CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))

    /// Maps NookBox / BCP-47 language identifiers to Google Translate codes.
    static func languageCode(for identifier: String) -> String {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.isEmpty || lower == "auto" { return "auto" }
        if lower.hasPrefix("zh-hant") || lower == "zh-tw" || lower == "zh-hk" || lower == "zh-mo" {
            return "zh-TW"
        }
        if lower.hasPrefix("zh") {
            return "zh-CN"
        }
        let primary = lower.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? lower
        return primary.isEmpty ? "auto" : primary
    }

    /// Strictly percent-encodes a form field value, including `&`, `+`, and `=`.
    static func formEncoded(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: formAllowedCharacters) ?? value
    }

    /// Splits long inputs along paragraph or line boundaries while preserving
    /// separators when joined back together.
    static func chunks(for text: String, maxLength: Int = 4000) -> [String] {
        guard text.count > maxLength else { return [text] }
        var results: [String] = []
        var current = ""

        func flush() {
            if !current.isEmpty {
                results.append(current)
                current = ""
            }
        }

        let lines = text.components(separatedBy: "\n")
        for (index, line) in lines.enumerated() {
            let piece = index + 1 < lines.count ? line + "\n" : line
            if piece.count > maxLength {
                flush()
                var start = piece.startIndex
                while start < piece.endIndex {
                    let end = piece.index(start, offsetBy: maxLength, limitedBy: piece.endIndex) ?? piece.endIndex
                    results.append(String(piece[start..<end]))
                    start = end
                }
            } else if current.count + piece.count > maxLength {
                flush()
                current = piece
            } else {
                current += piece
            }
        }
        flush()
        return results
    }

    func translate(text: String, source: String, target: String) async throws -> String {
        let sourceCode = Self.languageCode(for: source)
        let targetCode = Self.languageCode(for: target)
        let parts = Self.chunks(for: text)
        var output: [String] = []
        output.reserveCapacity(parts.count)
        for part in parts {
            try Task.checkCancellation()
            let translated = try await translateSingleChunk(part, sourceCode: sourceCode, targetCode: targetCode)
            output.append(translated)
        }
        let combined = output.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { throw GoogleTranslationError.emptyResponse }
        return combined
    }

    /// Translates multiple short segments (e.g., OCR image blocks) in batches,
    /// falling back to per-item translation if a batch endpoint fails.
    func translateBatch(_ texts: [String], source: String, target: String) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        let sourceCode = Self.languageCode(for: source)
        let targetCode = Self.languageCode(for: target)

        var results: [String] = []
        results.reserveCapacity(texts.count)

        var index = 0
        while index < texts.count {
            try Task.checkCancellation()
            var batch: [String] = []
            var chars = 0
            while index < texts.count && batch.count < 20 {
                let next = texts[index]
                if !batch.isEmpty && chars + next.count > 2500 { break }
                batch.append(next)
                chars += next.count
                index += 1
            }
            if batch.count > 1,
               let translated = try? await requestTranslateT(batch, sourceCode: sourceCode, targetCode: targetCode),
               translated.count == batch.count {
                results.append(contentsOf: translated)
                continue
            }
            for item in batch {
                try Task.checkCancellation()
                let translated = try await translateSingleChunk(item, sourceCode: sourceCode, targetCode: targetCode)
                results.append(translated)
            }
        }
        return results
    }

    /// Translates segments progressively row-by-row (with small bounded
    /// concurrency to stay friendly to rate limits) and invokes `onItem`
    /// immediately as each single row finishes.
    func translateProgressively(
        _ items: [(index: Int, text: String)],
        source: String,
        target: String,
        maxConcurrency: Int = 2,
        onItem: @escaping @Sendable (Int, String) async -> Void
    ) async throws -> [Int: String] {
        guard !items.isEmpty else { return [:] }
        let sourceCode = Self.languageCode(for: source)
        let targetCode = Self.languageCode(for: target)
        let limit = max(1, min(maxConcurrency, items.count))

        var results: [Int: String] = [:]
        var firstError: Error?
        var nextCursor = 0

        try await withThrowingTaskGroup(of: (Int, Result<String, Error>).self) { group in
            func enqueueNext() {
                guard nextCursor < items.count else { return }
                let item = items[nextCursor]
                nextCursor += 1
                group.addTask {
                    do {
                        let translated = try await self.translateSingleChunk(
                            item.text, sourceCode: sourceCode, targetCode: targetCode
                        )
                        return (item.index, .success(translated))
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        return (item.index, .failure(error))
                    }
                }
            }

            for _ in 0..<limit { enqueueNext() }

            while let (index, outcome) = try await group.next() {
                try Task.checkCancellation()
                switch outcome {
                case .success(let translated):
                    let normalized = translated.components(separatedBy: .newlines).joined(separator: " ")
                    results[index] = normalized
                    await onItem(index, normalized)
                case .failure(let error):
                    if firstError == nil { firstError = error }
                    if case GoogleTranslationError.rateLimited = error {
                        group.cancelAll()
                        break
                    }
                }
                enqueueNext()
            }
        }

        if results.isEmpty, let firstError { throw firstError }
        return results
    }

    private func translateSingleChunk(_ text: String, sourceCode: String, targetCode: String) async throws -> String {
        var lastError: Error = GoogleTranslationError.invalidResponse

        do {
            let list = try await requestTranslateT([text], sourceCode: sourceCode, targetCode: targetCode)
            if let first = list.first, !first.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return first
            }
            lastError = GoogleTranslationError.emptyResponse
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            lastError = error
        }

        for client in ["dict-chrome-ex", "gtx"] {
            try Task.checkCancellation()
            do {
                let translated = try await requestTranslateSingle(
                    text,
                    sourceCode: sourceCode,
                    targetCode: targetCode,
                    client: client
                )
                if !translated.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return translated
                }
                lastError = GoogleTranslationError.emptyResponse
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private func requestTranslateT(_ texts: [String], sourceCode: String, targetCode: String) async throws -> [String] {
        var components = URLComponents(string: "https://clients5.google.com/translate_a/t")!
        components.queryItems = [
            URLQueryItem(name: "client", value: "dict-chrome-ex"),
            URLQueryItem(name: "sl", value: sourceCode),
            URLQueryItem(name: "tl", value: targetCode)
        ]
        guard let url = components.url else { throw GoogleTranslationError.invalidResponse }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        let body = texts.map { "q=\(Self.formEncoded($0))" }.joined(separator: "&")
        request.httpBody = Data(body.utf8)

        let (data, response) = try await session.data(for: request)
        try validateHTTP(response: response, data: data)
        guard let parsed = Self.parseTranslateTResponse(data, expectedCount: texts.count) else {
            throw GoogleTranslationError.invalidResponse
        }
        return parsed
    }

    private func requestTranslateSingle(_ text: String, sourceCode: String, targetCode: String,
                                        client: String) async throws -> String {
        let encoded = Self.formEncoded(text)
        var base = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        base.queryItems = [
            URLQueryItem(name: "client", value: client),
            URLQueryItem(name: "sl", value: sourceCode),
            URLQueryItem(name: "tl", value: targetCode),
            URLQueryItem(name: "dt", value: "t")
        ]
        var request: URLRequest
        if encoded.count <= 1500, let query = base.percentEncodedQuery,
           let url = URL(string: "https://translate.googleapis.com/translate_a/single?\(query)&q=\(encoded)") {
            request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "GET"
        } else {
            guard let url = base.url else { throw GoogleTranslationError.invalidResponse }
            request = URLRequest(url: url, timeoutInterval: 20)
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data("q=\(encoded)".utf8)
        }
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")

        let (data, response) = try await session.data(for: request)
        try validateHTTP(response: response, data: data)
        guard let parsed = Self.parseTranslateSingleResponse(data) else {
            throw GoogleTranslationError.invalidResponse
        }
        return parsed
    }

    private func validateHTTP(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw GoogleTranslationError.invalidResponse
        }
        if http.statusCode == 429 || Self.looksLikeCaptchaHTML(data) {
            throw GoogleTranslationError.rateLimited
        }
        guard (200..<300).contains(http.statusCode) else {
            throw GoogleTranslationError.server(http.statusCode)
        }
    }

    private static func looksLikeCaptchaHTML(_ data: Data) -> Bool {
        guard let prefix = String(data: data.prefix(256), encoding: .utf8)?.lowercased() else { return false }
        return prefix.contains("<html") && (prefix.contains("sorry") || prefix.contains("captcha"))
    }

    /// Parses `translate_a/t` JSON responses:
    /// - Explicit `sl`: `["translated1", "translated2"]`
    /// - Auto `sl`: `[["translated1", "en"], ["translated2", "en"]]`
    /// - Single string: `"translated"`
    static func parseTranslateTResponse(_ data: Data, expectedCount: Int) -> [String]? {
        guard expectedCount > 0,
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return nil
        }
        if let single = object as? String, expectedCount == 1 {
            return [single]
        }
        guard let array = object as? [Any], array.count == expectedCount else { return nil }
        if let strings = array as? [String] {
            return strings
        }
        var pairs: [String] = []
        pairs.reserveCapacity(array.count)
        for item in array {
            if let tuple = item as? [Any], let first = tuple.first as? String {
                pairs.append(first)
            } else if let text = item as? String {
                pairs.append(text)
            } else {
                return nil
            }
        }
        return pairs
    }

    /// Parses `translate_a/single` JSON responses (`[[[translated, original, ...], ...], ...]`).
    static func parseTranslateSingleResponse(_ data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any],
              let sentences = root.first as? [Any] else {
            return nil
        }
        var pieces: [String] = []
        for sentence in sentences {
            if let entry = sentence as? [Any], let translated = entry.first as? String {
                pieces.append(translated)
            }
        }
        let result = pieces.joined()
        return result.isEmpty ? nil : result
    }
}

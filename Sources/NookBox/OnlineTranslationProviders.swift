import CryptoKit
import Foundation

enum OnlineTranslationError: LocalizedError, Equatable {
    case missingCredentials(String)
    case invalidResponse(String)
    case emptyResponse(String)
    case rateLimited(String)
    case server(String, Int)
    case apiError(String, String, String)

    var errorDescription: String? {
        switch self {
        case .missingCredentials(let provider):
            return String(format: L("请先在设置中填写%@的密钥信息。"), provider)
        case .invalidResponse(let provider):
            return String(format: L("%@返回了无法识别的数据，请稍后重试。"), provider)
        case .emptyResponse(let provider):
            return String(format: L("%@没有返回译文，请稍后重试。"), provider)
        case .rateLimited(let provider):
            return String(format: L("%@请求过于频繁，请稍后重试。"), provider)
        case .server(let provider, let status):
            return String(format: L("%@请求失败（HTTP %d）。"), provider, status)
        case .apiError(let provider, let code, let message):
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return String(format: L("%@返回错误（%@）。"), provider, code)
            }
            return String(format: L("%@返回错误（%@）：%@"), provider, code, trimmed)
        }
    }
}

struct YoudaoTranslationCredentials: Equatable, Sendable {
    var appKey: String
    var appSecret: String

    var trimmedAppKey: String { appKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedAppSecret: String { appSecret.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isConfigured: Bool { !trimmedAppKey.isEmpty && !trimmedAppSecret.isEmpty }
}

struct BaiduTranslationCredentials: Equatable, Sendable {
    var appID: String
    var secretKey: String

    var trimmedAppID: String { appID.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedSecretKey: String { secretKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isConfigured: Bool { !trimmedAppID.isEmpty && !trimmedSecretKey.isEmpty }
}

struct TencentTranslationCredentials: Equatable, Sendable {
    static let defaultRegion = "ap-guangzhou"
    static let commonRegions: [(id: String, title: String)] = [
        ("ap-guangzhou", "广州 (ap-guangzhou)"),
        ("ap-shanghai", "上海 (ap-shanghai)"),
        ("ap-beijing", "北京 (ap-beijing)"),
        ("ap-chengdu", "成都 (ap-chengdu)"),
        ("ap-hongkong", "中国香港 (ap-hongkong)"),
        ("ap-singapore", "新加坡 (ap-singapore)"),
        ("na-siliconvalley", "硅谷 (na-siliconvalley)")
    ]

    var secretID: String
    var secretKey: String
    var region: String

    var trimmedSecretID: String { secretID.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedSecretKey: String { secretKey.trimmingCharacters(in: .whitespacesAndNewlines) }
    var normalizedRegion: String {
        let trimmed = region.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Self.defaultRegion : trimmed
    }
    var isConfigured: Bool { !trimmedSecretID.isEmpty && !trimmedSecretKey.isEmpty }
}

private enum OnlineTranslationCoding {
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func md5Hex(_ data: Data) -> String {
        Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func hmacSHA256(key: Data, data: Data) -> Data {
        let symmetric = SymmetricKey(data: key)
        return Data(HMAC<SHA256>.authenticationCode(for: data, using: symmetric))
    }

    static func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    static func formBody(_ pairs: [(String, String)]) -> Data {
        let encoded = pairs
            .map { "\(GoogleTranslationService.formEncoded($0.0))=\(GoogleTranslationService.formEncoded($0.1))" }
            .joined(separator: "&")
        return Data(encoded.utf8)
    }

    static func validateHTTP(_ response: URLResponse, provider: String) throws {
        guard let http = response as? HTTPURLResponse else {
            throw OnlineTranslationError.invalidResponse(provider)
        }
        if http.statusCode == 429 {
            throw OnlineTranslationError.rateLimited(provider)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw OnlineTranslationError.server(provider, http.statusCode)
        }
    }

    static func translateProgressively(
        _ items: [(index: Int, text: String)],
        maxConcurrency: Int = 2,
        translateSingle: @escaping @Sendable (String) async throws -> String,
        onItem: @escaping @Sendable (Int, String) async -> Void
    ) async throws -> [Int: String] {
        guard !items.isEmpty else { return [:] }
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
                        let translated = try await translateSingle(item.text)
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
                    if case OnlineTranslationError.rateLimited = error {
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
}

struct YoudaoTranslationService: Sendable {
    var session: URLSession = .shared

    static func languageCode(for identifier: String) -> String {
        let lower = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower == "auto" { return "auto" }
        if lower.hasPrefix("zh-hant") || lower == "zh-tw" || lower == "zh-hk" || lower == "zh-mo" {
            return "zh-CHT"
        }
        if lower.hasPrefix("zh") { return "zh-CHS" }
        let primary = lower.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? lower
        switch primary {
        case "en", "ja", "ko", "fr", "es", "de", "ru", "pt", "it", "vi", "th", "id", "ar":
            return primary
        default:
            return primary.isEmpty ? "auto" : primary
        }
    }

    static func inputDigest(for text: String) -> String {
        guard text.count > 20 else { return text }
        return "\(text.prefix(10))\(text.count)\(text.suffix(10))"
    }

    static func signature(appKey: String, appSecret: String, text: String, salt: String, curtime: String) -> String {
        let raw = appKey + inputDigest(for: text) + salt + curtime + appSecret
        return OnlineTranslationCoding.sha256Hex(Data(raw.utf8))
    }

    static func parseResponse(_ data: Data) throws -> String {
        let provider = L("有道翻译")
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OnlineTranslationError.invalidResponse(provider)
        }
        let code: String
        if let stringCode = root["errorCode"] as? String {
            code = stringCode
        } else if let intCode = root["errorCode"] as? Int {
            code = String(intCode)
        } else {
            code = ""
        }
        if !code.isEmpty && code != "0" {
            if code == "411" || code == "412" {
                throw OnlineTranslationError.rateLimited(provider)
            }
            let message = youdaoErrorMessage(for: code)
            throw OnlineTranslationError.apiError(provider, code, message)
        }
        guard let list = root["translation"] as? [String] else {
            throw OnlineTranslationError.invalidResponse(provider)
        }
        let joined = list.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { throw OnlineTranslationError.emptyResponse(provider) }
        return joined
    }

    private static func youdaoErrorMessage(for code: String) -> String {
        switch code {
        case "101": return L("缺少必填参数")
        case "102": return L("不支持的语言类型")
        case "108": return L("应用 ID 无效")
        case "202": return L("签名校验失败，请检查应用密钥")
        case "401": return L("账户余额不足")
        default: return ""
        }
    }

    func translate(text: String, source: String, target: String, credentials: YoudaoTranslationCredentials) async throws -> String {
        guard credentials.isConfigured else {
            throw OnlineTranslationError.missingCredentials(L("有道翻译"))
        }
        let sourceCode = Self.languageCode(for: source)
        let targetCode = Self.languageCode(for: target)
        let parts = GoogleTranslationService.chunks(for: text, maxLength: 3500)
        var output: [String] = []
        output.reserveCapacity(parts.count)
        for part in parts {
            try Task.checkCancellation()
            output.append(try await translateChunk(part, sourceCode: sourceCode, targetCode: targetCode, credentials: credentials))
        }
        let combined = output.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { throw OnlineTranslationError.emptyResponse(L("有道翻译")) }
        return combined
    }

    func translateProgressively(
        _ items: [(index: Int, text: String)],
        source: String,
        target: String,
        credentials: YoudaoTranslationCredentials,
        maxConcurrency: Int = 2,
        onItem: @escaping @Sendable (Int, String) async -> Void
    ) async throws -> [Int: String] {
        guard credentials.isConfigured else {
            throw OnlineTranslationError.missingCredentials(L("有道翻译"))
        }
        let sourceCode = Self.languageCode(for: source)
        let targetCode = Self.languageCode(for: target)
        return try await OnlineTranslationCoding.translateProgressively(
            items,
            maxConcurrency: maxConcurrency,
            translateSingle: { text in
                try await self.translateChunk(text, sourceCode: sourceCode, targetCode: targetCode, credentials: credentials)
            },
            onItem: onItem
        )
    }

    private func translateChunk(_ text: String, sourceCode: String, targetCode: String,
                                credentials: YoudaoTranslationCredentials) async throws -> String {
        let appKey = credentials.trimmedAppKey
        let appSecret = credentials.trimmedAppSecret
        let salt = UUID().uuidString
        let curtime = String(Int(Date().timeIntervalSince1970))
        let sign = Self.signature(appKey: appKey, appSecret: appSecret, text: text, salt: salt, curtime: curtime)

        var request = URLRequest(url: URL(string: "https://openapi.youdao.com/api")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = OnlineTranslationCoding.formBody([
            ("q", text),
            ("from", sourceCode),
            ("to", targetCode),
            ("appKey", appKey),
            ("salt", salt),
            ("sign", sign),
            ("signType", "v3"),
            ("curtime", curtime)
        ])

        let (data, response) = try await session.data(for: request)
        try OnlineTranslationCoding.validateHTTP(response, provider: L("有道翻译"))
        return try Self.parseResponse(data)
    }
}

struct BaiduTranslationService: Sendable {
    var session: URLSession = .shared

    static func languageCode(for identifier: String) -> String {
        let lower = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower == "auto" { return "auto" }
        if lower.hasPrefix("zh-hant") || lower == "zh-tw" || lower == "zh-hk" || lower == "zh-mo" {
            return "cht"
        }
        if lower.hasPrefix("zh") { return "zh" }
        let primary = lower.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? lower
        switch primary {
        case "ja": return "jp"
        case "ko": return "kor"
        case "fr": return "fra"
        case "es": return "spa"
        case "vi": return "vie"
        case "ar": return "ara"
        case "en", "de", "ru", "pt", "it", "th", "id":
            return primary
        default:
            return primary.isEmpty ? "auto" : primary
        }
    }

    static func signature(appID: String, secretKey: String, text: String, salt: String) -> String {
        let raw = appID + text + salt + secretKey
        return OnlineTranslationCoding.md5Hex(Data(raw.utf8))
    }

    static func parseResponse(_ data: Data) throws -> String {
        let provider = L("百度翻译")
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw OnlineTranslationError.invalidResponse(provider)
        }
        if let rawCode = root["error_code"] {
            let code = "\(rawCode)"
            if code != "52000" {
                if code == "54003" {
                    throw OnlineTranslationError.rateLimited(provider)
                }
                let message = root["error_msg"] as? String ?? ""
                throw OnlineTranslationError.apiError(provider, code, message)
            }
        }
        guard let results = root["trans_result"] as? [[String: Any]] else {
            throw OnlineTranslationError.invalidResponse(provider)
        }
        let lines = results.compactMap { $0["dst"] as? String }
        let joined = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { throw OnlineTranslationError.emptyResponse(provider) }
        return joined
    }

    func translate(text: String, source: String, target: String, credentials: BaiduTranslationCredentials) async throws -> String {
        guard credentials.isConfigured else {
            throw OnlineTranslationError.missingCredentials(L("百度翻译"))
        }
        let sourceCode = Self.languageCode(for: source)
        let targetCode = Self.languageCode(for: target)
        // Stay below Baidu's 6000-byte per-request cap even for 3-byte CJK text.
        let parts = GoogleTranslationService.chunks(for: text, maxLength: 1800)
        var output: [String] = []
        output.reserveCapacity(parts.count)
        for part in parts {
            try Task.checkCancellation()
            output.append(try await translateChunk(part, sourceCode: sourceCode, targetCode: targetCode, credentials: credentials))
        }
        let combined = output.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { throw OnlineTranslationError.emptyResponse(L("百度翻译")) }
        return combined
    }

    func translateProgressively(
        _ items: [(index: Int, text: String)],
        source: String,
        target: String,
        credentials: BaiduTranslationCredentials,
        maxConcurrency: Int = 1,
        onItem: @escaping @Sendable (Int, String) async -> Void
    ) async throws -> [Int: String] {
        guard credentials.isConfigured else {
            throw OnlineTranslationError.missingCredentials(L("百度翻译"))
        }
        let sourceCode = Self.languageCode(for: source)
        let targetCode = Self.languageCode(for: target)
        return try await OnlineTranslationCoding.translateProgressively(
            items,
            maxConcurrency: maxConcurrency,
            translateSingle: { text in
                try await self.translateChunk(text, sourceCode: sourceCode, targetCode: targetCode, credentials: credentials)
            },
            onItem: onItem
        )
    }

    private func translateChunk(_ text: String, sourceCode: String, targetCode: String,
                                credentials: BaiduTranslationCredentials) async throws -> String {
        let appID = credentials.trimmedAppID
        let secretKey = credentials.trimmedSecretKey
        let salt = String(Int.random(in: 100_000...999_999_999))
        let sign = Self.signature(appID: appID, secretKey: secretKey, text: text, salt: salt)

        var request = URLRequest(url: URL(string: "https://fanyi-api.baidu.com/api/trans/vip/translate")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = OnlineTranslationCoding.formBody([
            ("q", text),
            ("from", sourceCode),
            ("to", targetCode),
            ("appid", appID),
            ("salt", salt),
            ("sign", sign)
        ])

        let (data, response) = try await session.data(for: request)
        try OnlineTranslationCoding.validateHTTP(response, provider: L("百度翻译"))
        return try Self.parseResponse(data)
    }
}

struct TencentTranslationService: Sendable {
    var session: URLSession = .shared

    private static let host = "tmt.tencentcloudapi.com"
    private static let service = "tmt"
    private static let action = "TextTranslate"
    private static let version = "2018-03-21"
    private static let contentType = "application/json; charset=utf-8"

    static func languageCode(for identifier: String) -> String {
        let lower = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.isEmpty || lower == "auto" { return "auto" }
        if lower.hasPrefix("zh-hant") || lower == "zh-tw" || lower == "zh-hk" || lower == "zh-mo" {
            return "zh-TW"
        }
        if lower.hasPrefix("zh") { return "zh" }
        let primary = lower.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? lower
        switch primary {
        case "en", "ja", "ko", "fr", "es", "de", "ru", "pt", "it", "vi", "th", "id", "ar":
            return primary
        default:
            return primary.isEmpty ? "auto" : primary
        }
    }

    static func authorizationHeader(secretID: String, secretKey: String, payload: Data, timestamp: Int) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let date = dateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))

        let canonicalHeaders = "content-type:\(contentType)\nhost:\(host)\nx-tc-action:\(action.lowercased())\n"
        let signedHeaders = "content-type;host;x-tc-action"
        let hashedPayload = OnlineTranslationCoding.sha256Hex(payload)
        let canonicalRequest = "POST\n/\n\n\(canonicalHeaders)\n\(signedHeaders)\n\(hashedPayload)"

        let algorithm = "TC3-HMAC-SHA256"
        let credentialScope = "\(date)/\(service)/tc3_request"
        let hashedCanonical = OnlineTranslationCoding.sha256Hex(Data(canonicalRequest.utf8))
        let stringToSign = "\(algorithm)\n\(timestamp)\n\(credentialScope)\n\(hashedCanonical)"

        let secretDate = OnlineTranslationCoding.hmacSHA256(key: Data(("TC3" + secretKey).utf8), data: Data(date.utf8))
        let secretService = OnlineTranslationCoding.hmacSHA256(key: secretDate, data: Data(service.utf8))
        let secretSigning = OnlineTranslationCoding.hmacSHA256(key: secretService, data: Data("tc3_request".utf8))
        let signature = OnlineTranslationCoding.hex(
            OnlineTranslationCoding.hmacSHA256(key: secretSigning, data: Data(stringToSign.utf8))
        )

        return "\(algorithm) Credential=\(secretID)/\(credentialScope), SignedHeaders=\(signedHeaders), Signature=\(signature)"
    }

    static func parseResponse(_ data: Data) throws -> String {
        let provider = L("腾讯翻译")
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let body = root["Response"] as? [String: Any] else {
            throw OnlineTranslationError.invalidResponse(provider)
        }
        if let error = body["Error"] as? [String: Any] {
            let code = error["Code"] as? String ?? "Error"
            let message = error["Message"] as? String ?? ""
            if code.localizedCaseInsensitiveContains("RequestLimitExceeded") {
                throw OnlineTranslationError.rateLimited(provider)
            }
            throw OnlineTranslationError.apiError(provider, code, message)
        }
        guard let translated = body["TargetText"] as? String else {
            throw OnlineTranslationError.invalidResponse(provider)
        }
        let trimmed = translated.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw OnlineTranslationError.emptyResponse(provider) }
        return trimmed
    }

    func translate(text: String, source: String, target: String, credentials: TencentTranslationCredentials) async throws -> String {
        guard credentials.isConfigured else {
            throw OnlineTranslationError.missingCredentials(L("腾讯翻译"))
        }
        let sourceCode = Self.languageCode(for: source)
        let targetCode = Self.languageCode(for: target)
        let parts = GoogleTranslationService.chunks(for: text, maxLength: 1800)
        var output: [String] = []
        output.reserveCapacity(parts.count)
        for part in parts {
            try Task.checkCancellation()
            output.append(try await translateChunk(part, sourceCode: sourceCode, targetCode: targetCode, credentials: credentials))
        }
        let combined = output.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !combined.isEmpty else { throw OnlineTranslationError.emptyResponse(L("腾讯翻译")) }
        return combined
    }

    func translateProgressively(
        _ items: [(index: Int, text: String)],
        source: String,
        target: String,
        credentials: TencentTranslationCredentials,
        maxConcurrency: Int = 2,
        onItem: @escaping @Sendable (Int, String) async -> Void
    ) async throws -> [Int: String] {
        guard credentials.isConfigured else {
            throw OnlineTranslationError.missingCredentials(L("腾讯翻译"))
        }
        let sourceCode = Self.languageCode(for: source)
        let targetCode = Self.languageCode(for: target)
        return try await OnlineTranslationCoding.translateProgressively(
            items,
            maxConcurrency: maxConcurrency,
            translateSingle: { text in
                try await self.translateChunk(text, sourceCode: sourceCode, targetCode: targetCode, credentials: credentials)
            },
            onItem: onItem
        )
    }

    private func translateChunk(_ text: String, sourceCode: String, targetCode: String,
                                credentials: TencentTranslationCredentials) async throws -> String {
        let secretID = credentials.trimmedSecretID
        let secretKey = credentials.trimmedSecretKey
        let payloadObject: [String: Any] = [
            "SourceText": text,
            "Source": sourceCode,
            "Target": targetCode,
            "ProjectId": 0
        ]
        let payload = try JSONSerialization.data(withJSONObject: payloadObject)
        let timestamp = Int(Date().timeIntervalSince1970)
        let authorization = Self.authorizationHeader(
            secretID: secretID,
            secretKey: secretKey,
            payload: payload,
            timestamp: timestamp
        )

        var request = URLRequest(url: URL(string: "https://\(Self.host)/")!, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue(Self.contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(Self.host, forHTTPHeaderField: "Host")
        request.setValue(Self.action, forHTTPHeaderField: "X-TC-Action")
        request.setValue(Self.version, forHTTPHeaderField: "X-TC-Version")
        request.setValue(credentials.normalizedRegion, forHTTPHeaderField: "X-TC-Region")
        request.setValue(String(timestamp), forHTTPHeaderField: "X-TC-Timestamp")
        request.setValue(authorization, forHTTPHeaderField: "Authorization")

        let (data, response) = try await session.data(for: request)
        try OnlineTranslationCoding.validateHTTP(response, provider: L("腾讯翻译"))
        return try Self.parseResponse(data)
    }
}

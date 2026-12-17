import Foundation

struct LocalAIConfiguration {
    let api: AITranslationAPI
    let baseURL: String
    let model: String
    let key: String
}

enum LocalAISource: String, CaseIterable {
    case magpie, claudeCode

    var title: String {
        switch self {
        case .magpie: return "Magpie"
        case .claudeCode: return "Claude Code / CC Switch"
        }
    }

    func load(home: URL = FileManager.default.homeDirectoryForCurrentUser,
              environment: [String: String] = ProcessInfo.processInfo.environment) throws -> LocalAIConfiguration {
        switch self {
        case .magpie:
            let directory = home.appendingPathComponent(".config/magpie")
            let baseURL = try Self.magpieGatewayURL(home: home)
            let applied = try? Self.read(directory.appendingPathComponent("applied.json"))
            func appliedModel(_ agent: String) -> String? {
                let entry = applied?[agent] as? [String: Any]
                return Self.literal((entry?["fields"] as? [String: Any])?["model"])
            }
            return LocalAIConfiguration(api: .openAIChat, baseURL: baseURL,
                                        model: appliedModel("claude") ?? appliedModel("codex") ?? "", key: "")
        case .claudeCode:
            let directory: URL
            if let path = environment["CLAUDE_CONFIG_DIR"], path.hasPrefix("/") {
                directory = URL(fileURLWithPath: path)
            } else {
                directory = home.appendingPathComponent(".claude")
            }
            let settings = try Self.read(directory.appendingPathComponent("settings.json"))
            let env = settings["env"] as? [String: Any] ?? [:]
            let cloudFlags = ["CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY"]
            guard !cloudFlags.contains(where: { ["1", "true"].contains(String(describing: env[$0] ?? "").lowercased()) })
            else { throw ReadError.credentials }

            let baseURL = try Self.claudeEndpoint(env["ANTHROPIC_BASE_URL"])
            let token = Self.literal(env["ANTHROPIC_AUTH_TOKEN"])
            let key = token ?? Self.literal(env["ANTHROPIC_API_KEY"]) ?? ""
            guard !key.isEmpty || AITranslationService.isLoopbackBaseURL(baseURL) else {
                throw ReadError.credentials
            }
            let setting = Self.literal(env["ANTHROPIC_MODEL"]) ?? Self.literal(settings["model"])
                ?? Self.literal(env["ANTHROPIC_DEFAULT_MODEL"]) ?? "sonnet"
            // Context-window suffixes and tier names belong to the CLI, not the Messages API.
            let model = setting.replacingOccurrences(of: #"(?i)\[1m\]$"#, with: "", options: .regularExpression)
            let tiers = ["opusplan": "SONNET", "opus": "OPUS", "sonnet": "SONNET", "haiku": "HAIKU", "fable": "FABLE"]
            let resolved = tiers[model.lowercased()].map { Self.literal(env["ANTHROPIC_DEFAULT_\($0)_MODEL"]) ?? "" } ?? model
            return LocalAIConfiguration(api: token == nil ? .anthropicMessages : .anthropicBearer,
                                        baseURL: baseURL, model: resolved.replacingOccurrences(
                                            of: #"(?i)\[1m\]$"#, with: "", options: .regularExpression), key: key)
        }
    }

    static func magpieGatewayURL(home: URL = FileManager.default.homeDirectoryForCurrentUser) throws -> String {
        let gateway = try read(home.appendingPathComponent(".config/magpie/gateway.json"))
        guard let address = gateway["addr"] as? String,
              var components = URLComponents(string: "http://" + address),
              let host = components.host?.lowercased(),
              ["127.0.0.1", "localhost", "[::1]", "::1", "0.0.0.0"].contains(host),
              let port = components.port, (1...65535).contains(port),
              components.path.isEmpty, components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil else { throw ReadError.address }
        if host == "0.0.0.0" { components.host = "127.0.0.1" }
        components.path = "/v1"
        guard let baseURL = components.url?.absoluteString else { throw ReadError.address }
        return baseURL
    }

    private static func literal(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("$"), !text.contains("${"),
              text.rangeOfCharacter(from: .controlCharacters) == nil
        else { return nil }
        return text
    }

    private static func claudeEndpoint(_ value: Any?) throws -> String {
        guard let value else { return AITranslationAPI.anthropicMessages.defaultBaseURL }
        guard let raw = literal(value), var parts = URLComponents(string: raw),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, AITranslationService.endpoint(for: raw) != nil
        else { throw ReadError.address }
        var path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.hasSuffix("/v1/messages") || path == "v1/messages" { path.removeLast("/messages".count) }
        if path != "v1" && !path.hasSuffix("/v1") { path = path.isEmpty ? "v1" : path + "/v1" }
        parts.path = "/" + path
        guard let url = parts.url else { throw ReadError.address }
        return url.absoluteString
    }

    private static func read(_ file: URL) throws -> [String: Any] {
        guard let data = try? Data(contentsOf: file) else { throw ReadError.file }
        guard let json = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any]
        else { throw ReadError.format }
        return json
    }

    enum ReadError: LocalizedError {
        case file, format, address, credentials

        var errorDescription: String? {
            switch self {
            case .file: return L("无法读取配置文件，请先在所选工具中配置服务。")
            case .format: return L("配置文件格式有误，请检查后重试。")
            case .address: return L("配置中的接口地址无效。")
            case .credentials: return L("此配置没有可直接用于翻译的 API 密钥。")
            }
        }
    }
}

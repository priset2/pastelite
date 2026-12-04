import Foundation

// MARK: - 服务商

/// 任意 OpenAI 兼容的服务商。自定义项允许填本地 Ollama、vLLM、公司内网网关。
public enum AIProvider: String, Codable, CaseIterable, Sendable, Identifiable {
    case openAI
    case deepSeek
    case moonshot
    case zhipu
    case ollama
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .openAI: return "OpenAI"
        case .deepSeek: return "DeepSeek"
        case .moonshot: return "Moonshot"
        case .zhipu: return "智谱 GLM"
        case .ollama: return "Ollama（本地）"
        case .custom: return "自定义"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .openAI: return "https://api.openai.com/v1"
        case .deepSeek: return "https://api.deepseek.com/v1"
        case .moonshot: return "https://api.moonshot.cn/v1"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .ollama: return "http://localhost:11434/v1"
        case .custom: return ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .openAI: return "gpt-4o-mini"
        case .deepSeek: return "deepseek-chat"
        case .moonshot: return "moonshot-v1-8k"
        case .zhipu: return "glm-4-flash"
        case .ollama: return "llama3.2"
        case .custom: return ""
        }
    }

    public var requiresKey: Bool {
        switch self {
        case .ollama, .custom: return false
        default: return true
        }
    }
}

// MARK: - 配置

public struct AIConfiguration: Codable, Equatable, Sendable {
    public var provider: AIProvider
    public var baseURL: String
    public var model: String
    public var temperature: Double
    public var maxTokens: Int
    public var systemPrompt: String
    public var isEnabled: Bool

    public init(provider: AIProvider = .deepSeek,
                baseURL: String = AIProvider.deepSeek.defaultBaseURL,
                model: String = AIProvider.deepSeek.defaultModel,
                temperature: Double = 0.3,
                maxTokens: Int = 1024,
                systemPrompt: String = AIConfiguration.defaultSystemPrompt,
                isEnabled: Bool = true) {
        self.provider = provider
        self.baseURL = baseURL
        self.model = model
        self.temperature = temperature
        self.maxTokens = maxTokens
        self.systemPrompt = systemPrompt
        self.isEnabled = isEnabled
    }

    public static let defaultSystemPrompt = "你是 PasteLite 内置的 AI 助手，回答简洁、直接、可执行。中文提问用中文回答。"

    public static let `default` = AIConfiguration()

    /// 切换服务商时同步填好默认地址与模型（用户改过的自定义值不覆盖）
    public mutating func applyProviderDefaults() {
        let base = provider.defaultBaseURL
        let model = provider.defaultModel
        if !base.isEmpty { baseURL = base }
        if !model.isEmpty { self.model = model }
    }

    /// 是否已经能发请求
    public var isReady: Bool {
        isEnabled && !model.trimmingCharacters(in: .whitespaces).isEmpty && AIRequestBuilder.endpoint(baseURL: baseURL) != nil
    }
}

// MARK: - 消息

public struct AIChatMessage: Identifiable, Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case system
        case user
        case assistant
    }

    public let id: UUID
    public var role: Role
    public var text: String
    public let createdAt: Date
    public var isError: Bool

    public init(id: UUID = UUID(), role: Role, text: String, createdAt: Date = Date(), isError: Bool = false) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.isError = isError
    }
}

// MARK: - 预设提示词

/// 入口卡片与内容卡右键菜单共用的提示词模板
public enum AIPromptTemplate: String, CaseIterable, Codable, Sendable, Identifiable {
    case explain
    case translateZh
    case translateEn
    case summarize
    case polish
    case keyPoints

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .explain: return "解释"
        case .translateZh: return "译成中文"
        case .translateEn: return "译成英文"
        case .summarize: return "总结"
        case .polish: return "润色"
        case .keyPoints: return "提炼要点"
        }
    }

    public var symbol: String {
        switch self {
        case .explain: return "questionmark.bubble"
        case .translateZh: return "character.book.closed"
        case .translateEn: return "character.book.closed.fill"
        case .summarize: return "text.alignleft"
        case .polish: return "wand.and.stars"
        case .keyPoints: return "list.bullet.rectangle"
        }
    }

    public var instruction: String {
        switch self {
        case .explain: return "解释下面的内容，说明它是什么、关键点在哪："
        case .translateZh: return "把下面的内容翻译成自然、准确的中文，只输出译文："
        case .translateEn: return "把下面的内容翻译成自然、地道的英文，只输出译文："
        case .summarize: return "用三句话总结下面的内容："
        case .polish: return "润色下面的文字，保持原意，让表达更清晰流畅，只输出改写结果："
        case .keyPoints: return "把下面的内容提炼为要点列表："
        }
    }

    /// 拼出发给模型的用户消息
    public func prompt(for content: String) -> String {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return instruction }
        return instruction + "\n\n" + trimmed
    }
}

// MARK: - 请求构造与流式解析（纯函数，便于测试）

public enum AIRequestBuilder {
    /// 允许用户填 `https://host/v1`、`https://host/v1/` 或完整的 `.../chat/completions`
    public static func endpoint(baseURL: String) -> URL? {
        var trimmed = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        while trimmed.hasSuffix("/") { trimmed.removeLast() }
        if !trimmed.hasSuffix("/chat/completions") { trimmed += "/chat/completions" }
        guard let url = URL(string: trimmed), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else { return nil }
        return url
    }

    public static func body(messages: [AIChatMessage], model: String,
                            temperature: Double, maxTokens: Int, stream: Bool = true) throws -> Data {
        let payloadMessages: [[String: String]] = messages
            .filter { !$0.text.isEmpty }
            .map { ["role": $0.role.rawValue, "content": $0.text] }
        let payload: [String: Any] = [
            "model": model,
            "messages": payloadMessages,
            "temperature": temperature,
            "max_tokens": maxTokens,
            "stream": stream
        ]
        return try JSONSerialization.data(withJSONObject: payload, options: [])
    }

    /// 解析一行 SSE：`data: {"choices":[{"delta":{"content":"你"}}]}`
    public static func decodeDelta(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("data:") else { return nil }
        let payload = String(trimmed.dropFirst(5)).trimmingCharacters(in: .whitespaces)
        guard !payload.isEmpty, payload != "[DONE]" else { return nil }
        guard let data = payload.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = object["choices"] as? [[String: Any]],
              let delta = choices.first?["delta"] as? [String: Any],
              let content = delta["content"] as? String
        else { return nil }
        return content
    }

    /// 从错误响应体里取可读信息
    public static func errorMessage(from body: Data) -> String? {
        guard !body.isEmpty else { return nil }
        if let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            if let error = object["error"] as? [String: Any] {
                if let message = error["message"] as? String { return message }
            }
            if let message = object["message"] as? String { return message }
        }
        return String(data: body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// 累积式 SSE 解析器：喂进网络回来的行，吐出增量文本
public struct AIChatStreamParser {
    private var finished = false

    public init() {}

    public var isFinished: Bool { finished }

    public mutating func consume(line: String) -> String? {
        if line.trimmingCharacters(in: .whitespaces) == "data: [DONE]" {
            finished = true
            return nil
        }
        return AIRequestBuilder.decodeDelta(line)
    }
}

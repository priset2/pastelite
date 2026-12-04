import Foundation
import PasteCore

public enum AIClientError: LocalizedError {
    case notConfigured
    case missingKey(String)
    case badStatus(Int, String)
    case emptyReply
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "AI 还没配置好：请在 设置 ▸ AI 里填写接口地址与模型。"
        case .missingKey(let provider):
            return "\(provider) 需要 API Key：请在 设置 ▸ AI 里填写。"
        case .badStatus(let code, let message):
            let hint: String
            switch code {
            case 401, 403: hint = "API Key 无效或没有权限"
            case 404: hint = "接口地址或模型名不对"
            case 429: hint = "请求太频繁或额度用尽"
            case 400...499: hint = "请求被拒绝"
            default: hint = "服务端异常"
            }
            let detail = message.isEmpty ? "" : "：\(message.prefix(200))"
            return "请求失败（\(code)，\(hint)）\(detail)"
        case .emptyReply:
            return "模型没有返回内容，请换个模型或重试。"
        case .cancelled:
            return "已停止"
        }
    }
}

/// OpenAI 兼容的流式对话客户端
public final class AIClient: @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func stream(configuration: AIConfiguration, apiKey: String?,
                       messages: [AIChatMessage]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard let url = AIRequestBuilder.endpoint(baseURL: configuration.baseURL) else {
                        throw AIClientError.notConfigured
                    }
                    if configuration.provider.requiresKey,
                       (apiKey ?? "").trimmingCharacters(in: .whitespaces).isEmpty {
                        throw AIClientError.missingKey(configuration.provider.title)
                    }

                    var request = URLRequest(url: url)
                    request.httpMethod = "POST"
                    request.timeoutInterval = 90
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    if let apiKey, !apiKey.isEmpty {
                        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                    }
                    request.httpBody = try AIRequestBuilder.body(
                        messages: messages,
                        model: configuration.model,
                        temperature: configuration.temperature,
                        maxTokens: configuration.maxTokens
                    )

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw AIClientError.badStatus(-1, "无 HTTP 响应")
                    }
                    guard (200..<300).contains(http.statusCode) else {
                        var data = Data()
                        for try await byte in bytes {
                            data.append(byte)
                            if data.count > 16_384 { break }
                        }
                        throw AIClientError.badStatus(http.statusCode,
                                                       AIRequestBuilder.errorMessage(from: data) ?? "")
                    }

                    var parser = AIChatStreamParser()
                    for try await line in bytes.lines {
                        if Task.isCancelled { throw AIClientError.cancelled }
                        if let delta = parser.consume(line: line) {
                            continuation.yield(delta)
                        }
                        if parser.isFinished { break }
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish(throwing: AIClientError.cancelled)
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// AI 配置落盘（JSON），API Key 单独进钥匙串
public final class AIConfigurationStore: @unchecked Sendable {
    private let url: URL
    private let lock = NSLock()
    private var cached: AIConfiguration

    public init(directory: URL = AppPaths.applicationSupport) {
        self.url = directory.appendingPathComponent("ai.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(AIConfiguration.self, from: data) {
            cached = decoded
        } else {
            cached = .default
        }
    }

    public var configuration: AIConfiguration {
        lock.lock()
        defer { lock.unlock() }
        return cached
    }

    public func save(_ configuration: AIConfiguration) {
        lock.lock()
        cached = configuration
        let data = try? JSONEncoder().encode(configuration)
        lock.unlock()
        guard let data else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            Log.storage.error("保存 AI 配置失败：\(error.localizedDescription, privacy: .public)")
        }
    }
}

/// 钥匙串 + 配置的薄封装
@MainActor
public final class AISettingsStore: ObservableObject {
    public static let shared = AISettingsStore()

    private let configStore: AIConfigurationStore
    private let keychain: KeychainStore

    public init(configStore: AIConfigurationStore = AIConfigurationStore(),
                keychain: KeychainStore = KeychainStore()) {
        self.configStore = configStore
        self.keychain = keychain
        self.configuration = configStore.configuration
    }

    public private(set) var configuration: AIConfiguration

    public func save(_ configuration: AIConfiguration) {
        self.configuration = configuration
        configStore.save(configuration)
    }

    public func apiKey(for provider: AIProvider) -> String? {
        keychain.get(provider.rawValue)
    }

    public func setAPIKey(_ key: String?, for provider: AIProvider) {
        keychain.set(key, for: provider.rawValue)
    }

    public func hasKey(for provider: AIProvider) -> Bool {
        !(keychain.get(provider.rawValue) ?? "").isEmpty
    }
}

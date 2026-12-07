import AppKit
import Combine
import SwiftUI
import PasteCore
import PasteInfra

/// AI 对话窗口状态：消息流、配置、流式请求
@MainActor
public final class AIChatViewModel: ObservableObject {
    @Published public private(set) var messages: [AIChatMessage] = []
    @Published public var input: String = ""
    @Published public private(set) var isStreaming = false
    @Published public private(set) var errorText: String?
    @Published public private(set) var configuration: AIConfiguration
    @Published public private(set) var hasAPIKey: Bool
    @Published public var testResult: String?
    @Published public private(set) var isTesting = false

    private let store: AISettingsStore
    private let client: AIClient
    private var task: Task<Void, Never>?

    /// 由 AppContainer 注入：打开设置窗口
    public var onOpenSettings: (() -> Void)?
    /// 关闭窗口
    public var onClose: (() -> Void)?

    public init(store: AISettingsStore = MainActor.assumeIsolated { AISettingsStore.shared },
                client: AIClient = AIClient()) {
        self.store = store
        self.client = client
        self.configuration = store.configuration
        self.hasAPIKey = store.hasKey(for: store.configuration.provider)
    }

    // MARK: - 配置

    public func update(_ configuration: AIConfiguration) {
        var next = configuration
        next.baseURL = next.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        next.model = next.model.trimmingCharacters(in: .whitespacesAndNewlines)
        self.configuration = next
        store.save(next)
        hasAPIKey = store.hasKey(for: next.provider)
    }

    public func apiKey(for provider: AIProvider? = nil) -> String? {
        store.apiKey(for: provider ?? configuration.provider)
    }

    public func setAPIKey(_ key: String?, for provider: AIProvider? = nil) {
        store.setAPIKey(key, for: provider ?? configuration.provider)
        hasAPIKey = store.hasKey(for: configuration.provider)
    }

    /// 供设置界面双向绑定
    public func binding<Value>(_ keyPath: WritableKeyPath<AIConfiguration, Value>) -> Binding<Value> {
        Binding(
            get: { self.configuration[keyPath: keyPath] },
            set: { value in
                var next = self.configuration
                next[keyPath: keyPath] = value
                self.update(next)
            }
        )
    }

    public var modelLabel: String {
        configuration.model.isEmpty ? "未配置模型" : configuration.model
    }

    // MARK: - 发送

    public func sendCurrent() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        input = ""
        send(text)
    }

    /// 预设模板 + 内容（来自剪贴板或某张卡片）
    public func ask(_ template: AIPromptTemplate, content: String) {
        send(template.prompt(for: content))
    }

    public func send(_ text: String) {
        guard !isStreaming else { return }
        errorText = nil

        guard configuration.isEnabled else {
            errorText = "AI 助手已关闭，可在 设置 ▸ AI 中开启。"
            return
        }
        guard AIRequestBuilder.endpoint(baseURL: configuration.baseURL) != nil, !configuration.model.isEmpty else {
            errorText = AIClientError.notConfigured.localizedDescription
            return
        }
        if configuration.provider.requiresKey, !hasAPIKey {
            errorText = AIClientError.missingKey(configuration.provider.title).localizedDescription
            return
        }

        messages.append(AIChatMessage(role: .user, text: text))
        let placeholder = AIChatMessage(role: .assistant, text: "")
        messages.append(placeholder)
        isStreaming = true

        var requestMessages: [AIChatMessage] = []
        if !configuration.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            requestMessages.append(AIChatMessage(role: .system, text: configuration.systemPrompt))
        }
        requestMessages.append(contentsOf: messages.filter { $0.id != placeholder.id })

        let client = self.client
        let configuration = self.configuration
        let apiKey = apiKey()

        task = Task { [weak self] in
            var received = false
            do {
                for try await delta in client.stream(configuration: configuration, apiKey: apiKey,
                                                     messages: requestMessages) {
                    received = true
                    self?.append(delta, to: placeholder.id)
                }
                guard let self else { return }
                self.isStreaming = false
                if !received {
                    self.fail(placeholder.id, message: AIClientError.emptyReply.localizedDescription)
                }
            } catch {
                guard let self else { return }
                self.isStreaming = false
                let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                if case AIClientError.cancelled = error {
                    self.fail(placeholder.id, message: "已停止", markError: false)
                    return
                }
                self.fail(placeholder.id, message: message)
            }
        }
    }

    public func stop() {
        task?.cancel()
        task = nil
        isStreaming = false
    }

    public func clear() {
        stop()
        messages.removeAll()
        errorText = nil
    }

    // MARK: - 结果使用

    public func copy(_ message: AIChatMessage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(message.text, forType: .string)
    }

    public var lastAnswer: AIChatMessage? {
        messages.last { $0.role == .assistant && !$0.text.isEmpty }
    }

    // MARK: - 连接测试

    public func testConnection() async {
        guard !isTesting else { return }
        isTesting = true
        testResult = nil
        defer { isTesting = false }

        let probe = AIChatMessage(role: .user, text: "只回复两个字：正常")
        var received = ""
        do {
            for try await delta in client.stream(configuration: configuration, apiKey: apiKey(), messages: [probe]) {
                received += delta
                if received.count > 60 { break }
            }
            testResult = received.isEmpty ? "连接成功，但没有返回内容" : "连接成功：\(received.prefix(40))"
        } catch {
            testResult = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - 私有

    private func append(_ delta: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].text += delta
    }

    private func fail(_ id: UUID, message: String, markError: Bool = true) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else {
            errorText = message
            return
        }
        if messages[index].text.isEmpty {
            messages[index].text = message
            messages[index].isError = markError
        } else if markError {
            errorText = message
        }
    }
}

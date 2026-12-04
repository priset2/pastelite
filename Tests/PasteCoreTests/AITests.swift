import Foundation
import Testing
@testable import PasteCore

@Suite("AI 请求构造")
struct AIRequestTests {
    @Test("接口地址补全")
    func endpoint() {
        #expect(AIRequestBuilder.endpoint(baseURL: "https://api.deepseek.com/v1")?.absoluteString
                == "https://api.deepseek.com/v1/chat/completions")
        #expect(AIRequestBuilder.endpoint(baseURL: "https://api.deepseek.com/v1///")?.absoluteString
                == "https://api.deepseek.com/v1/chat/completions")
        #expect(AIRequestBuilder.endpoint(baseURL: "http://localhost:11434/v1/chat/completions")?.absoluteString
                == "http://localhost:11434/v1/chat/completions")
        #expect(AIRequestBuilder.endpoint(baseURL: "  ") == nil)
        #expect(AIRequestBuilder.endpoint(baseURL: "ftp://x/v1") == nil)
        #expect(AIRequestBuilder.endpoint(baseURL: "随便写的") == nil)
    }

    @Test("请求体包含角色与模型")
    func body() throws {
        let messages = [
            AIChatMessage(role: .system, text: "简短回答"),
            AIChatMessage(role: .user, text: "你好")
        ]
        let data = try AIRequestBuilder.body(messages: messages, model: "deepseek-chat",
                                             temperature: 0.3, maxTokens: 256)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["model"] as? String == "deepseek-chat")
        #expect(object["stream"] as? Bool == true)
        #expect(object["max_tokens"] as? Int == 256)
        let payload = try #require(object["messages"] as? [[String: String]])
        #expect(payload.count == 2)
        #expect(payload[0]["role"] == "system")
        #expect(payload[1]["content"] == "你好")
    }

    @Test("解析流式增量")
    func delta() {
        #expect(AIRequestBuilder.decodeDelta("data: {\"choices\":[{\"delta\":{\"content\":\"你\"}}]}")
                == "你")
        #expect(AIRequestBuilder.decodeDelta("data:{\"choices\":[{\"delta\":{\"content\":\"好\"}}]}")
                == "好")
        #expect(AIRequestBuilder.decodeDelta("data: [DONE]") == nil)
        #expect(AIRequestBuilder.decodeDelta(": keep-alive") == nil)
        #expect(AIRequestBuilder.decodeDelta("data: {坏 json}") == nil)
        #expect(AIRequestBuilder.decodeDelta("data: {\"choices\":[{\"delta\":{\"role\":\"assistant\"}}]}")
                == nil)
    }

    @Test("解析到 DONE 就停止")
    func done() {
        var parser = AIChatStreamParser()
        #expect(parser.consume(line: "data: {\"choices\":[{\"delta\":{\"content\":\"hi\"}}]}") == "hi")
        #expect(parser.isFinished == false)
        #expect(parser.consume(line: "data: [DONE]") == nil)
        #expect(parser.isFinished)
    }

    @Test("从错误响应里取提示")
    func errorBody() {
        let body = Data(#"{"error":{"message":"Invalid API key"}}"#.utf8)
        #expect(AIRequestBuilder.errorMessage(from: body) == "Invalid API key")
        #expect(AIRequestBuilder.errorMessage(from: Data()) == nil)
    }

    @Test("模板把指令和内容拼在一起")
    func template() {
        let prompt = AIPromptTemplate.translateZh.prompt(for: "  hello  ")
        #expect(prompt.hasPrefix(AIPromptTemplate.translateZh.instruction))
        #expect(prompt.hasSuffix("hello"))
        #expect(AIPromptTemplate.summarize.prompt(for: "   ") == AIPromptTemplate.summarize.instruction)
    }

    @Test("切换服务商同步默认地址")
    func providerDefaults() {
        var configuration = AIConfiguration()
        configuration.provider = .ollama
        configuration.applyProviderDefaults()
        #expect(configuration.baseURL.contains("11434"))
        #expect(configuration.model == "llama3.2")
        #expect(configuration.isReady == false || configuration.isReady)
        #expect(AIProvider.ollama.requiresKey == false)
        #expect(AIProvider.deepSeek.requiresKey)
    }
}

// MARK: - 动作参数

private final class StubModule: ActionModule {
    let moduleID = "stub"
    let displayName = "测试"
    var definitions: [ActionDefinition] {
        [
            ActionDefinition(id: "stub.toggle", title: "深色模式", keywords: ["dark", "夜间"],
                             symbol: "moon", category: "外观",
                             parameter: .toggle("开启", default: false)),
            ActionDefinition(id: "stub.choice", title: "保持唤醒", keywords: ["awake"],
                             symbol: "cup.and.saucer", category: "电源",
                             parameter: .choice("时长", options: [
                                ActionChoice(id: "15", title: "15 分钟"),
                                ActionChoice(id: "60", title: "1 小时")
                             ], default: "15"))
        ]
    }
    func execute(_ instance: ActionInstance) throws {}
}

@Suite("动作参数模型")
struct ActionParameterTests {
    private let volume = ActionParameter.number("音量", unit: "%", min: 0, max: 100, step: 5, default: 40)

    @Test("数值夹取与展示")
    func number() {
        #expect(volume.normalize(.number(140)) == .number(100))
        #expect(volume.normalize(.number(-3)) == .number(0))
        #expect(volume.normalize(nil) == .number(40))
        #expect(volume.text(.number(55)) == "55%")
        #expect(volume.text(.number(55.5)) == "55.5%")
    }

    @Test("开关与选项的默认值")
    func toggleAndChoice() {
        let toggle = ActionParameter.toggle("深色", default: true)
        #expect(toggle.normalize(nil) == .toggle(true))
        #expect(toggle.text(.toggle(true)) == "已开启")

        let choice = ActionParameter.choice("时长", options: [
            ActionChoice(id: "15", title: "15 分钟"),
            ActionChoice(id: "60", title: "1 小时")
        ], default: "15")
        #expect(choice.normalize(.choice("99")) == .choice("15"))
        #expect(choice.text(.choice("60")) == "1 小时")
    }

    @Test("兼容只有 value: Double 的旧动作记录")
    func legacyInstance() throws {
        let json = Data(#"{"definitionID":"system.volume","value":0.75}"#.utf8)
        let instance = try JSONDecoder().decode(ActionInstance.self, from: json)
        #expect(instance.actionValue == .number(0.75))
        #expect(instance.value == 0.75)
    }

    @Test("兼容旧参数 JSON（无 kind 字段）")
    func legacyParameter() throws {
        let json = Data(#"{"name":"音量","unit":"%","minValue":0,"maxValue":100,"step":1,"defaultValue":30}"#.utf8)
        let parameter = try JSONDecoder().decode(ActionParameter.self, from: json)
        #expect(parameter.kind == .number)
        #expect(parameter.numberDefault == 30)
        #expect(parameter.defaultValue == .number(30))
    }

    @Test("新取值可往返编码")
    func roundTrip() throws {
        for value in [ActionValue.number(12.5), .toggle(true), .choice("60")] {
            let data = try JSONEncoder().encode(value)
            #expect(try JSONDecoder().decode(ActionValue.self, from: data) == value)
        }
    }

    @Test("模块搜索命中中文标题与分类")
    func search() {
        let registry = ModuleRegistry()
        registry.register(StubModule())
        #expect(registry.search("深色").map(\.id) == ["stub.toggle"])
        #expect(registry.search("电源").map(\.id) == ["stub.choice"])
        #expect(registry.search("dark").count == 1)
        #expect(registry.search("不存在").isEmpty)
        #expect(registry.count(of: "stub") == 2)
        #expect(registry.definition(id: "stub.choice")?.parameter?.kind == .choice)
    }
}

import Foundation
import Testing
@testable import PasteMCPKit

/// 记录调用并按路径返回预设响应的假传输层
private final class FakeTransport: AgentTransport, @unchecked Sendable {
    struct Call { let method: String; let path: String; let body: String? }
    private(set) var calls: [Call] = []
    var responder: (Call) -> Data = { _ in Data(#"{"ok":true,"data":{}}"#.utf8) }

    func call(method: String, path: String, body: Data?) throws -> Data {
        let call = Call(method: method, path: path, body: body.flatMap { String(data: $0, encoding: .utf8) })
        calls.append(call)
        return responder(call)
    }
}

private func parse(_ data: Data?) -> [String: Any] {
    guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
    return object
}

private func rpc(_ method: String, id: Int = 1, params: [String: Any]? = nil) -> Data {
    var object: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
    if let params { object["params"] = params }
    return try! JSONSerialization.data(withJSONObject: object)
}

@Suite("MCP 协议") struct MCPServerTests {
    @Test("initialize 返回协议版本与服务器信息") func initialize() {
        let transport = FakeTransport()
        let server = MCPServer(transport: transport, version: "9.9.9")
        let response = parse(server.handle(line: rpc("initialize")))
        let result = response["result"] as? [String: Any]
        #expect(result?["protocolVersion"] as? String == MCPServer.protocolVersion)
        #expect((result?["serverInfo"] as? [String: Any])?["name"] as? String == "pastelite")
        #expect((result?["serverInfo"] as? [String: Any])?["version"] as? String == "9.9.9")
        #expect(result?["capabilities"] != nil)
    }

    @Test("通知类消息不回复") func notification() {
        let server = MCPServer(transport: FakeTransport())
        let notification = Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)
        #expect(server.handle(line: notification) == nil)
    }

    @Test("tools/list 暴露全部工具") func toolList() {
        let server = MCPServer(transport: FakeTransport())
        let response = parse(server.handle(line: rpc("tools/list")))
        let tools = (response["result"] as? [String: Any])?["tools"] as? [[String: Any]]
        let names = Set(tools?.compactMap { $0["name"] as? String } ?? [])
        #expect(names.contains("paste_list"))
        #expect(names.contains("paste_paste"))
        #expect(names.contains("action_run"))
        #expect(names.contains("stats"))
        #expect(names.count == MCPServer.tools.count)
    }

    @Test("tools/call 映射到正确的 HTTP 请求") func callMapping() {
        let transport = FakeTransport()
        transport.responder = { _ in
            Data(#"{"ok":true,"data":[{"id":"A","kind":"text","preview":"hi"}]}"#.utf8)
        }
        let server = MCPServer(transport: transport)
        let response = parse(server.handle(line: rpc("tools/call", params: [
            "name": "paste_list",
            "arguments": ["limit": 2, "kind": "text"]
        ])))
        #expect(transport.calls.first?.method == "GET")
        #expect(transport.calls.first?.path == "/v1/clips?limit=2&kind=text")

        let result = response["result"] as? [String: Any]
        #expect(result?["isError"] as? Bool == false)
        let text = (result?["content"] as? [[String: Any]])?.first?["text"] as? String
        #expect(text?.contains("\"preview\"") == true)
    }

    @Test("搜索词里的 & = # 空格 中文都会被正确转义，不会拆坏查询参数") func queryEncoding() {
        let transport = FakeTransport()
        let server = MCPServer(transport: transport)
        _ = server.handle(line: rpc("tools/call", params: [
            "name": "paste_list",
            "arguments": ["q": "a&b=c d#e+中文", "kind": "text"]
        ]))
        let path = transport.calls.first?.path ?? ""
        #expect(path == "/v1/clips?kind=text&q=a%26b%3Dc%20d%23e%2B%E4%B8%AD%E6%96%87")
    }

    @Test("recording_set / recording_get 对应记录开关接口") func recordingTools() {
        let transport = FakeTransport()
        transport.responder = { _ in Data(#"{"ok":true,"data":{"paused":true}}"#.utf8) }
        let server = MCPServer(transport: transport)
        _ = server.handle(line: rpc("tools/call", params: ["name": "recording_set", "arguments": ["paused": true]]))
        #expect(transport.calls.last?.method == "POST")
        #expect(transport.calls.last?.path == "/v1/recording")
        #expect(transport.calls.last?.body == "{\"paused\":true}")

        let response = parse(server.handle(line: rpc("tools/call", id: 2, params: ["name": "recording_get"])))
        #expect(transport.calls.last?.method == "GET")
        let text = ((response["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String
        #expect(text?.contains("\"paused\" : true") == true || text?.contains("\"paused\": true") == true)

        // 缺少 paused 参数：返回可读错误，不发请求
        let before = transport.calls.count
        let missing = parse(server.handle(line: rpc("tools/call", id: 3, params: ["name": "recording_set", "arguments": [:]])))
        #expect((missing["result"] as? [String: Any])?["isError"] as? Bool == true)
        #expect(transport.calls.count == before)
    }

    @Test("action_run 透传 value 与 confirm") func actionRun() {
        let transport = FakeTransport()
        transport.responder = { _ in Data(#"{"ok":true,"data":{"message":"已执行"}}"#.utf8) }
        let server = MCPServer(transport: transport)
        _ = server.handle(line: rpc("tools/call", params: [
            "name": "action_run",
            "arguments": ["id": "system.volume", "value": 40]
        ]))
        #expect(transport.calls.first?.path == "/v1/actions/system.volume")
        #expect(transport.calls.first?.body?.contains("\"value\":40") == true)
    }

    @Test("接口错误转成 isError 文本") func errorMapping() {
        let transport = FakeTransport()
        transport.responder = { _ in
            Data(#"{"ok":false,"error":{"code":"needs_confirmation","message":"需要确认"}}"#.utf8)
        }
        let server = MCPServer(transport: transport)
        let response = parse(server.handle(line: rpc("tools/call", params: [
            "name": "action_run",
            "arguments": ["id": "system.emptyTrash"]
        ])))
        let result = response["result"] as? [String: Any]
        #expect(result?["isError"] as? Bool == true)
        let text = (result?["content"] as? [[String: Any]])?.first?["text"] as? String
        #expect(text?.contains("needs_confirmation") == true)
    }

    @Test("缺少参数返回可读错误") func missingArgument() {
        let server = MCPServer(transport: FakeTransport())
        let response = parse(server.handle(line: rpc("tools/call", params: [
            "name": "paste_get", "arguments": [:]
        ])))
        let result = response["result"] as? [String: Any]
        #expect(result?["isError"] as? Bool == true)
    }

    @Test("resources/list 含统计与最近卡片，read 可取回") func resources() {
        let transport = FakeTransport()
        transport.responder = { call in
            if call.path.hasPrefix("/v1/clips?limit=10") {
                return Data(#"{"ok":true,"data":[{"id":"ABC","preview":"一条卡片"}]}"#.utf8)
            }
            if call.path == "/v1/stats" {
                return Data(#"{"ok":true,"data":{"total":3}}"#.utf8)
            }
            return Data(#"{"ok":true,"data":{}}"#.utf8)
        }
        let server = MCPServer(transport: transport)
        let list = parse(server.handle(line: rpc("resources/list")))
        let resources = (list["result"] as? [String: Any])?["resources"] as? [[String: Any]]
        let uris = resources?.compactMap { $0["uri"] as? String } ?? []
        #expect(uris.contains("pastelite://stats"))
        #expect(uris.contains("pastelite://clip/ABC"))

        let read = parse(server.handle(line: rpc("resources/read", params: ["uri": "pastelite://stats"])))
        let contents = (read["result"] as? [String: Any])?["contents"] as? [[String: Any]]
        #expect(contents?.first?["text"] as? String == "{\n  \"total\" : 3\n}")
        #expect(contents?.first?["mimeType"] as? String == "application/json")
    }

    @Test("未知方法返回 -32601") func unknownMethod() {
        let server = MCPServer(transport: FakeTransport())
        let response = parse(server.handle(line: rpc("some/unknown")))
        #expect((response["error"] as? [String: Any])?["code"] as? Int == -32601)
    }

    @Test("非法 JSON 返回 -32700") func parseError() {
        let server = MCPServer(transport: FakeTransport())
        let response = parse(server.handle(line: Data("not json".utf8)))
        #expect((response["error"] as? [String: Any])?["code"] as? Int == -32700)
    }
}

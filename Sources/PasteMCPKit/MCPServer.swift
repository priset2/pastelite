import Foundation

/// MCP（Model Context Protocol）服务端：把 PasteLite 的本地 HTTP 接口包装成 tools / resources。
///
/// 传输层假设是 stdio，一行一个 JSON-RPC 2.0 消息；这里只负责「一行 → 一行」的纯逻辑，
/// 方便在测试里直接喂 JSON 断言。
public final class MCPServer: @unchecked Sendable {
    public static let protocolVersion = "2025-06-18"
    public static let serverName = "pastelite"

    private let transport: AgentTransport
    private let version: String

    public init(transport: AgentTransport, version: String = "0.2.0") {
        self.transport = transport
        self.version = version
    }

    // MARK: - 入口

    /// 处理一行输入；通知类消息返回 nil（不回复）
    public func handle(line: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
            return errorResponse(id: NSNull(), code: -32700, message: "Parse error")
        }
        let id = object["id"]
        guard let method = object["method"] as? String else {
            return id == nil ? nil : errorResponse(id: id ?? NSNull(), code: -32600, message: "Invalid Request")
        }
        let params = object["params"] as? [String: Any] ?? [:]

        // 通知：没有 id 就不回复
        guard let id else { return nil }

        switch method {
        case "initialize":
            return resultResponse(id: id, result: [
                "protocolVersion": Self.protocolVersion,
                "capabilities": [
                    "tools": ["listChanged": false],
                    "resources": ["subscribe": false, "listChanged": false]
                ],
                "serverInfo": ["name": Self.serverName, "version": version],
                "instructions": "PasteLite 的剪贴板与系统动作。查列表用 paste_list，读内容用 paste_get，写剪贴板用 paste_create/paste_copy，粘贴到前台应用用 paste_paste，执行系统动作（音量、深色模式等）用 action_run，暂停 / 恢复剪贴板记录用 recording_set。标记为 Secret 的卡片不会出现在任何接口里。"
            ])
        case "ping":
            return resultResponse(id: id, result: [:])
        case "tools/list":
            return resultResponse(id: id, result: ["tools": Self.tools])
        case "tools/call":
            return toolsCall(id: id, params: params)
        case "resources/list":
            return resourcesList(id: id)
        case "resources/read":
            return resourcesRead(id: id, params: params)
        default:
            return errorResponse(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: - tools

    static let tools: [[String: Any]] = [
        tool("paste_list", "列出剪贴板卡片（最新在前）。可按类型、关键词筛选。",
             properties: [
                "limit": ["type": "integer", "description": "返回条数，默认 20，最大 200"],
                "kind": ["type": "string", "enum": ["text", "link", "richText", "color", "image", "pdf", "file"]],
                "q": ["type": "string", "description": "按正文关键词过滤"]
             ]),
        tool("paste_get", "读取一张卡片的完整内容。",
             properties: ["id": ["type": "string", "description": "卡片 id"]],
             required: ["id"]),
        tool("paste_create", "新建一张卡片（默认同时写入系统剪贴板）。",
             properties: [
                "text": ["type": "string", "description": "卡片正文"],
                "copy": ["type": "boolean", "description": "是否同时写入剪贴板，默认 true"]
             ],
             required: ["text"]),
        tool("paste_copy", "把某张卡片写入系统剪贴板，不粘贴。",
             properties: ["id": ["type": "string"]], required: ["id"]),
        tool("paste_paste", "把某张卡片粘贴到当前前台应用（需要辅助功能权限）。",
             properties: ["id": ["type": "string"]], required: ["id"]),
        tool("paste_delete", "删除一张卡片。",
             properties: ["id": ["type": "string"]], required: ["id"]),
        tool("actions_list", "列出所有可执行动作（深色模式、音量、锁屏…）及其参数。"),
        tool("action_run", "执行一个动作。数值动作传 value=40，开关动作传 value=true，选择型传 value=\"选项 id\"。破坏性动作需要 confirm=true。",
             properties: [
                "id": ["type": "string", "description": "动作 id，例如 system.volume"],
                "value": ["description": "数字、布尔或选项 id"],
                "confirm": ["type": "boolean", "description": "破坏性动作必须显式确认"]
             ],
             required: ["id"]),
        tool("categories_list", "列出卡片分类。"),
        tool("category_create", "新建一个分类。",
             properties: ["name": ["type": "string"]], required: ["name"]),
        tool("stats", "读取使用统计（累计/今日/近 7 天、类型分布、来源、排行）。"),
        tool("recording_get", "查询剪贴板记录是否处于暂停状态。"),
        tool("recording_set", "暂停或恢复剪贴板记录。暂停期间复制的内容不会进入历史；重启应用后总是恢复记录。",
             properties: ["paused": ["type": "boolean", "description": "true 暂停，false 恢复"]],
             required: ["paused"])
    ]

    /// 查询参数的值里允许原样出现的字符（RFC 3986 未保留字符）。
    /// 不能用 `.urlQueryAllowed`：它不转义 `&`、`=`、`+`，搜索词里带一个 `&` 就会把参数拆坏
    static let queryValueAllowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    static func queryValue(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: queryValueAllowed) ?? ""
    }

    private static func tool(_ name: String, _ description: String,
                             properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
        var schema: [String: Any] = ["type": "object", "properties": properties]
        if !required.isEmpty { schema["required"] = required }
        return ["name": name, "description": description, "inputSchema": schema]
    }

    private func toolsCall(id: Any, params: [String: Any]) -> Data? {
        guard let name = params["name"] as? String else {
            return errorResponse(id: id, code: -32602, message: "缺少 name")
        }
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        do {
            let (data, isError) = try run(tool: name, arguments: arguments)
            let text = Self.prettyText(data)
            var result: [String: Any] = [
                "content": [["type": "text", "text": text]],
                "isError": isError
            ]
            // 同时给出结构化结果，能解析的客户端可以直接拿对象
            if let object = try? JSONSerialization.jsonObject(with: data) {
                result["structuredContent"] = object
            }
            return resultResponse(id: id, result: result)
        } catch let failure as ToolFailure {
            return resultResponse(id: id, result: [
                "content": [["type": "text", "text": failure.message]],
                "isError": true
            ])
        } catch {
            return resultResponse(id: id, result: [
                "content": [["type": "text", "text": error.localizedDescription]],
                "isError": true
            ])
        }
    }

    struct ToolFailure: Error { let message: String }

    private func run(tool: String, arguments: [String: Any]) throws -> (Data, Bool) {
        func string(_ key: String) throws -> String {
            guard let value = arguments[key] as? String, !value.isEmpty else {
                throw ToolFailure(message: "缺少参数 \(key)")
            }
            return value
        }

        switch tool {
        case "paste_list":
            var query: [String] = []
            if let limit = arguments["limit"] as? Int { query.append("limit=\(max(1, min(limit, 200)))") }
            if let kind = arguments["kind"] as? String, !kind.isEmpty {
                query.append("kind=\(Self.queryValue(kind))")
            }
            if let q = arguments["q"] as? String, !q.isEmpty {
                query.append("q=\(Self.queryValue(q))")
            }
            return try fetch("GET", "/v1/clips" + (query.isEmpty ? "" : "?" + query.joined(separator: "&")))
        case "paste_get":
            return try fetch("GET", "/v1/clips/\(try string("id"))")
        case "paste_create":
            var body: [String: Any] = ["text": try string("text")]
            if let copy = arguments["copy"] as? Bool { body["copy"] = copy }
            return try fetch("POST", "/v1/clips", body: body)
        case "paste_copy":
            return try fetch("GET", "/v1/clips/\(try string("id"))/copy")
        case "paste_paste":
            return try fetch("GET", "/v1/clips/\(try string("id"))/paste")
        case "paste_delete":
            return try fetch("DELETE", "/v1/clips/\(try string("id"))")
        case "actions_list":
            return try fetch("GET", "/v1/actions")
        case "action_run":
            var body: [String: Any] = [:]
            if let value = arguments["value"] { body["value"] = value }
            if let confirm = arguments["confirm"] as? Bool { body["confirm"] = confirm }
            return try fetch("POST", "/v1/actions/\(try string("id"))", body: body)
        case "categories_list":
            return try fetch("GET", "/v1/categories")
        case "category_create":
            return try fetch("POST", "/v1/categories", body: ["name": try string("name")])
        case "stats":
            return try fetch("GET", "/v1/stats")
        case "recording_get":
            return try fetch("GET", "/v1/recording")
        case "recording_set":
            guard let paused = arguments["paused"] as? Bool else {
                throw ToolFailure(message: "缺少参数 paused（true 暂停 / false 恢复）")
            }
            return try fetch("POST", "/v1/recording", body: ["paused": paused])
        default:
            throw ToolFailure(message: "未知工具：\(tool)")
        }
    }

    // MARK: - resources

    private func resourcesList(id: Any) -> Data? {
        var resources: [[String: Any]] = [[
            "uri": "pastelite://stats",
            "name": "PasteLite 使用统计",
            "mimeType": "application/json"
        ]]
        if let (data, _) = try? fetch("GET", "/v1/clips?limit=10"),
           let clips = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            for clip in clips {
                guard let clipID = clip["id"] as? String else { continue }
                let preview = (clip["preview"] as? String ?? "").prefix(40)
                resources.append([
                    "uri": "pastelite://clip/\(clipID)",
                    "name": preview.isEmpty ? clipID : String(preview),
                    "mimeType": "application/json"
                ])
            }
        }
        return resultResponse(id: id, result: ["resources": resources])
    }

    private func resourcesRead(id: Any, params: [String: Any]) -> Data? {
        guard let uri = params["uri"] as? String else {
            return errorResponse(id: id, code: -32602, message: "缺少 uri")
        }
        let path: String
        if uri == "pastelite://stats" {
            path = "/v1/stats"
        } else if uri.hasPrefix("pastelite://clip/") {
            path = "/v1/clips/" + String(uri.dropFirst("pastelite://clip/".count))
        } else {
            return errorResponse(id: id, code: -32602, message: "不认识的 uri：\(uri)")
        }
        guard let (data, isError) = try? fetch("GET", path) else {
            return errorResponse(id: id, code: -32603, message: "读取失败")
        }
        if isError {
            return errorResponse(id: id, code: -32603, message: Self.prettyText(data))
        }
        return resultResponse(id: id, result: [
            "contents": [[
                "uri": uri,
                "mimeType": "application/json",
                "text": Self.prettyText(data)
            ]]
        ])
    }

    // MARK: - HTTP 调用与信封拆解

    private func fetch(_ method: String, _ path: String, body: [String: Any]? = nil) throws -> (Data, Bool) {
        let payload = body.flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        let data: Data
        do {
            data = try transport.call(method: method, path: path, body: payload)
        } catch {
            throw ToolFailure(message: error.localizedDescription)
        }
        // 拆信封：把 data 摊平成结果，失败转成可读错误
        guard let envelope = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (data, false)
        }
        if envelope["ok"] as? Bool == false,
           let error = envelope["error"] as? [String: Any] {
            let message = error["message"] as? String ?? "未知错误"
            let code = error["code"] as? String ?? ""
            throw ToolFailure(message: code.isEmpty ? message : "[\(code)] \(message)")
        }
        if let inner = envelope["data"],
           let normalized = try? JSONSerialization.data(withJSONObject: inner, options: [.sortedKeys]) {
            return (normalized, false)
        }
        return (data, false)
    }

    static func prettyText(_ data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let pretty = try? JSONSerialization.data(withJSONObject: object,
                                                       options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let text = String(data: pretty, encoding: .utf8) else {
            return String(data: data, encoding: .utf8) ?? ""
        }
        return text
    }

    // MARK: - JSON-RPC

    private func resultResponse(id: Any, result: [String: Any]) -> Data? {
        encode(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func errorResponse(id: Any, code: Int, message: String) -> Data? {
        encode(["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]])
    }

    private func encode(_ object: [String: Any]) -> Data? {
        try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
    }
}

import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra

private func tempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("AgentTests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// 假动作模块：记录被执行的动作，用来验证路由确实走到了模块
private final class SpyModule: ActionModule, @unchecked Sendable {
    let moduleID = "test"
    let displayName = "测试模块"
    private(set) var executed: [ActionInstance] = []

    let definitions: [ActionDefinition] = [
        ActionDefinition(id: "test.toggle", title: "测试开关", keywords: ["test"],
                         symbol: "switch.2", category: "测试",
                         parameter: ActionParameter(kind: .toggle, name: "开关"),
                         isDestructive: false, hint: nil, stateNeedsConsent: false),
        ActionDefinition(id: "test.wipe", title: "测试清空", keywords: ["wipe"],
                         symbol: "trash", category: "测试", parameter: nil,
                         isDestructive: true, hint: nil, stateNeedsConsent: false)
    ]

    func execute(_ instance: ActionInstance) throws {
        executed.append(instance)
    }
}

@MainActor
private func makeRouter() -> (AgentRouter, HistoryRepository, SpyModule) {
    let dir = tempDir()
    let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
    let repository = HistoryRepository(
        store: JSONHistoryStore(directory: dir),
        actionStore: JSONActionStore(directory: dir),
        tombstoneStore: TombstoneStore(directory: dir),
        imageStore: imageStore,
        limit: 100
    )
    let spy = SpyModule()
    let registry = ModuleRegistry()
    registry.register(spy)
    let router = AgentRouter(repository: repository, registry: registry,
                            categoryStore: CategoryStore(directory: dir),
                            pasteService: PasteService(imageStore: imageStore))
    return (router, repository, spy)
}

private func json(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

private func request(_ method: String, _ path: String, query: [String: String] = [:], body: String? = nil) -> AgentRequest {
    AgentRequest(method: method, path: path, query: query, body: body.map { Data($0.utf8) } ?? Data())
}

@Suite("Agent 接口", .serialized) struct AgentRouterTests {
    @Test("health 返回版本与计数") @MainActor func health() async {
        let (router, repository, _) = makeRouter()
        repository.add(ClipItem(id: UUID(), createdAt: Date(), kind: .text, text: "hi"))
        let response = await router.handle(request("GET", "/v1/health"))
        #expect(response.status == 200)
        let body = json(response.body)
        #expect(body["ok"] as? Bool == true)
        let data = body["data"] as? [String: Any]
        #expect(data?["clips"] as? Int == 1)
        #expect(data?["app"] as? String == "PasteLite")
    }

    @Test("列表按最新在前，支持 limit 与 kind 过滤") @MainActor func listClips() async {
        let (router, repository, _) = makeRouter()
        let old = ClipItem(id: UUID(), createdAt: Date(timeIntervalSinceNow: -100), kind: .text, text: "old")
        let new = ClipItem(id: UUID(), createdAt: Date(), kind: .text, text: "new")
        let link = ClipItem(id: UUID(), createdAt: Date(), kind: .link, text: "https://x.dev", urlString: "https://x.dev")
        repository.add(old); repository.add(new); repository.add(link)

        let all = json(await router.handle(request("GET", "/v1/clips")).body)["data"] as? [[String: Any]]
        #expect(all?.count == 3)
        #expect(all?.first?["text"] as? String == "https://x.dev")

        let limited = json(await router.handle(request("GET", "/v1/clips", query: ["limit": "1"])).body)["data"] as? [[String: Any]]
        #expect(limited?.count == 1)

        let onlyText = json(await router.handle(request("GET", "/v1/clips", query: ["kind": "text"])).body)["data"] as? [[String: Any]]
        #expect(onlyText?.count == 2)
    }

    @Test("创建卡片：默认不写系统剪贴板时只入历史") @MainActor func createClip() async {
        let (router, repository, _) = makeRouter()
        let response = await router.handle(request("POST", "/v1/clips",
                                                  body: #"{"text":"agent 写入","copy":false}"#))
        #expect(response.status == 200)
        #expect(repository.items.count == 1)
        #expect(repository.items.first?.text == "agent 写入")
    }

    @Test("新建卡片：kind 只接受不依赖附件的类型，其余按内容识别") @MainActor func createClipKind() async {
        let (router, repository, _) = makeRouter()
        // 传 image / pdf / file 不会造出只有文字的「图片卡」，而是按内容识别
        let weird = await router.handle(request("POST", "/v1/clips", body: #"{"text":"https://a.com","kind":"image","copy":false}"#))
        #expect(weird.status == 200)
        #expect(repository.items.first?.kind == .link)

        // 颜色值里的 "# 会提前结束原始字符串，这里用转义写法
        let forced = await router.handle(request("POST", "/v1/clips", body: "{\"text\":\"#FF8800\",\"kind\":\"color\",\"copy\":false}"))
        #expect(forced.status == 200)
        #expect(repository.items.first?.kind == .color)

        let plain = await router.handle(request("POST", "/v1/clips", body: #"{"text":"只是文字","kind":"text","copy":false}"#))
        #expect(plain.status == 200)
        #expect(repository.items.first?.kind == .text)
    }

    @Test("非法请求体返回 bad_request") @MainActor func badBody() async {
        let (router, _, _) = makeRouter()
        let response = await router.handle(request("POST", "/v1/clips", body: "not json"))
        #expect(response.status == 400)
        #expect((json(response.body)["error"] as? [String: Any])?["code"] as? String == "bad_request")
    }

    @Test("不存在的卡片返回 404") @MainActor func missingClip() async {
        let (router, _, _) = makeRouter()
        let response = await router.handle(request("GET", "/v1/clips/\(UUID().uuidString)"))
        #expect(response.status == 404)
    }

    @Test("执行动作并落一张动作卡片") @MainActor func runAction() async {
        let (router, repository, spy) = makeRouter()
        let response = await router.handle(request("POST", "/v1/actions/test.toggle", body: #"{"value":true}"#))
        #expect(response.status == 200)
        #expect(spy.executed.count == 1)
        #expect(spy.executed.first?.actionValue?.boolValue == true)
        #expect(repository.actionCards.count == 1)
    }

    @Test("破坏性动作必须先确认") @MainActor func destructiveNeedsConfirm() async {
        let (router, _, spy) = makeRouter()
        let blocked = await router.handle(request("POST", "/v1/actions/test.wipe", body: "{}"))
        #expect(blocked.status == 409)
        #expect(spy.executed.isEmpty)

        let confirmed = await router.handle(request("POST", "/v1/actions/test.wipe", body: #"{"confirm":true}"#))
        #expect(confirmed.status == 200)
        #expect(spy.executed.count == 1)
    }

    @Test("未知动作返回 404") @MainActor func unknownAction() async {
        let (router, _, _) = makeRouter()
        let response = await router.handle(request("POST", "/v1/actions/not.exists", body: "{}"))
        #expect(response.status == 404)
    }

    @Test("新建分类并归类") @MainActor func categories() async {
        let (router, repository, _) = makeRouter()
        let item = ClipItem(id: UUID(), createdAt: Date(), kind: .text, text: "x")
        repository.add(item)

        let created = await router.handle(request("POST", "/v1/categories", body: #"{"name":"本周素材"}"#))
        #expect(created.status == 200)
        let data = json(created.body)["data"] as? [String: Any]
        let id = data?["id"] as? String
        #expect(id?.isEmpty == false)

        let assigned = await router.handle(request("POST", "/v1/cards/\(item.id.uuidString)/categories",
                                                   body: #"{"ids":["\#(id ?? "")"]}"#))
        #expect(assigned.status == 200)
        #expect(repository.items.first?.categoryList == [id ?? ""])
    }
}

@Suite("Agent HTTP 解析") struct AgentHTTPParserTests {
    @Test("解析请求行、查询参数与 Authorization") func parseRequest() {
        let raw = "GET /v1/clips?limit=5&kind=text HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer abc\r\nContent-Length: 0\r\n\r\n"
        guard case .success(let request) = HTTPParser.parse(Data(raw.utf8)) else {
            Issue.record("应当解析成功"); return
        }
        #expect(request.method == "GET")
        #expect(request.path == "/v1/clips")
        #expect(request.query["limit"] == "5")
        #expect(request.query["__authorization"] == "Bearer abc")
    }

    @Test("带 body 的 POST 按 Content-Length 读取") func parseBody() {
        let payload = #"{"text":"hi"}"#
        let raw = "POST /v1/clips HTTP/1.1\r\nContent-Length: \(payload.utf8.count)\r\n\r\n\(payload)"
        guard case .success(let request) = HTTPParser.parse(Data(raw.utf8)) else {
            Issue.record("应当解析成功"); return
        }
        #expect(String(data: request.body, encoding: .utf8) == payload)
    }

    @Test("请求未收全时继续等待") func partial() {
        guard case .needMore = HTTPParser.parse(Data("GET /v1/health HTTP/1.1\r\n".utf8)) else {
            Issue.record("应当需要更多数据"); return
        }
    }
}

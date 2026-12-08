import AppKit
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import PasteCore
@testable import PasteInfra

private func makeDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteServices-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makePNGData(width: Int = 8, height: Int = 6) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    return rep.representation(using: .png, properties: [:])!
}

private func json(_ data: Data) -> [String: Any] {
    (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
}

private func request(_ method: String, _ path: String, query: [String: String] = [:], body: String? = nil) -> AgentRequest {
    AgentRequest(method: method, path: path, query: query, body: body.map { Data($0.utf8) } ?? Data())
}

/// 假动作模块：能报状态，并记下哪些动作被读了状态
private final class StateModule: ActionModule, ActionStateProviding, @unchecked Sendable {
    let moduleID = "state"
    let displayName = "状态测试"
    private let lock = NSLock()
    private var readIDs: [String] = []

    let definitions = [
        ActionDefinition(id: "state.number", title: "数值", keywords: [], symbol: "number", category: "测试",
                         parameter: ActionParameter(kind: .number, name: "数值"),
                         isDestructive: false, hint: nil, stateNeedsConsent: false),
        ActionDefinition(id: "state.consent", title: "需要授权", keywords: [], symbol: "lock", category: "测试",
                         parameter: .toggle("开关"),
                         isDestructive: false, hint: nil, stateNeedsConsent: true),
        ActionDefinition(id: "state.none", title: "没有参数", keywords: [], symbol: "circle", category: "测试",
                         parameter: nil, isDestructive: false, hint: nil, stateNeedsConsent: false),
    ]

    var reads: [String] {
        lock.lock()
        defer { lock.unlock() }
        return readIDs
    }

    func execute(_ instance: ActionInstance) throws {}

    func currentValue(for definition: ActionDefinition) async -> ActionValue? {
        lock.lock()
        readIDs.append(definition.id)
        lock.unlock()
        return definition.id == "state.number" ? .number(42) : nil
    }
}

private final class Flag: @unchecked Sendable {
    var paused = false
}

@MainActor
@Suite("Agent 接口：Secret 隔离、状态、记录开关", .serialized) struct AgentRegressionTests {
    private func makeRouter() -> (router: AgentRouter, repository: HistoryRepository, module: StateModule) {
        let dir = makeDir()
        let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
        let repository = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
            tombstoneStore: TombstoneStore(directory: dir),
            imageStore: imageStore, limit: 100
        )
        let module = StateModule()
        let registry = ModuleRegistry()
        registry.register(module)
        let router = AgentRouter(repository: repository, registry: registry,
                                categoryStore: CategoryStore(directory: dir),
                                pasteService: PasteService(imageStore: imageStore))
        return (router, repository, module)
    }

    @Test("Secret 卡片对 Agent 不可见：列表、详情、复制、粘贴、删除、归类都拿不到") func secretsInvisible() async {
        let (router, repository, _) = makeRouter()
        let secret = repository.add(ClipItem(kind: .text, text: "TOPSECRET-接口泄漏测试", isSecret: true))
        repository.add(ClipItem(kind: .text, text: "普通卡片"))
        let id = secret.id.uuidString

        let list = json(await router.handle(request("GET", "/v1/clips")).body)["data"] as? [[String: Any]] ?? []
        #expect(list.map { $0["text"] as? String } == ["普通卡片"])

        let detail = await router.handle(request("GET", "/v1/clips/\(id)"))
        #expect(detail.status == 404)
        let copy = await router.handle(request("GET", "/v1/clips/\(id)/copy"))
        #expect(copy.status == 404)
        let paste = await router.handle(request("GET", "/v1/clips/\(id)/paste"))
        #expect(paste.status == 404)
        let assign = await router.handle(request("POST", "/v1/cards/\(id)/categories", body: #"{"ids":["x"]}"#))
        #expect(assign.status == 404)
        let delete = await router.handle(request("DELETE", "/v1/clips/\(id)"))
        #expect(delete.status == 404)
        #expect(repository.items.count == 2)
        #expect(repository.items.first { $0.id == secret.id }?.categoryList.isEmpty == true)
    }

    @Test("关键字搜索也搜不到 Secret 的正文") func searchSkipsSecrets() async {
        let (router, repository, _) = makeRouter()
        repository.add(ClipItem(kind: .text, text: "TOPSECRET-接口泄漏测试", isSecret: true))
        repository.add(ClipItem(kind: .text, text: "普通的 TOPSECRET 讲解"))

        let hit = json(await router.handle(request("GET", "/v1/clips", query: ["q": "TOPSECRET"])).body)["data"] as? [[String: Any]] ?? []
        #expect(hit.count == 1)
        #expect(hit.first?["text"] as? String == "普通的 TOPSECRET 讲解")
        let miss = json(await router.handle(request("GET", "/v1/clips", query: ["q": "接口泄漏"])).body)["data"] as? [[String: Any]] ?? []
        #expect(miss.isEmpty)
    }

    @Test("关键字搜索支持多个词") func searchMatchesAllTerms() async {
        let (router, repository, _) = makeRouter()
        repository.add(ClipItem(kind: .text, text: "2026年发票"))
        repository.add(ClipItem(kind: .text, text: "2026年合同"))
        let found = json(await router.handle(request("GET", "/v1/clips", query: ["q": "发票 2026"])).body)["data"] as? [[String: Any]] ?? []
        #expect(found.map { $0["text"] as? String } == ["2026年发票"])
    }

    @Test("health 与 stats 的计数不含 Secret") func countsExcludeSecrets() async {
        let (router, repository, _) = makeRouter()
        repository.add(ClipItem(kind: .text, text: "TOPSECRET-接口泄漏测试", isSecret: true))
        repository.add(ClipItem(kind: .text, text: "普通卡片"))
        let health = json(await router.handle(request("GET", "/v1/health")).body)["data"] as? [String: Any]
        #expect(health?["clips"] as? Int == 1)
        let stats = json(await router.handle(request("GET", "/v1/stats")).body)["data"] as? [String: Any]
        #expect(stats?["total"] as? Int == 1)
    }

    @Test("actions?state=1 带上系统当前状态；需要授权的动作不读") func actionsWithState() async {
        let (router, _, module) = makeRouter()
        let body = json(await router.handle(request("GET", "/v1/actions", query: ["state": "1"])).body)
        let actions = body["data"] as? [[String: Any]] ?? []
        #expect(actions.count == 3)
        let number = actions.first { ($0["id"] as? String) == "state.number" }
        #expect((number?["currentValue"] as? [String: Any])?["number"] as? Double == 42)
        let consent = actions.first { ($0["id"] as? String) == "state.consent" }
        #expect(consent?["currentValue"] == nil || consent?["currentValue"] is NSNull)
        #expect(module.reads == ["state.number"])
    }

    @Test("不带 state 参数只列模板，不读系统状态") func actionsWithoutState() async {
        let (router, _, module) = makeRouter()
        let body = json(await router.handle(request("GET", "/v1/actions")).body)
        let actions = body["data"] as? [[String: Any]] ?? []
        #expect(actions.count == 3)
        #expect(actions.allSatisfy { $0["currentValue"] == nil || $0["currentValue"] is NSNull })
        #expect(module.reads.isEmpty)
    }

    @Test("记录开关：查询、暂停、恢复；health 同步反映") func recording() async {
        let (router, _, _) = makeRouter()
        let flag = Flag()
        router.recording = { value in
            if let value { flag.paused = value }
            return flag.paused
        }

        let initial = json(await router.handle(request("GET", "/v1/recording")).body)["data"] as? [String: Any]
        #expect(initial?["paused"] as? Bool == false)

        let paused = json(await router.handle(request("POST", "/v1/recording", body: #"{"paused":true}"#)).body)["data"] as? [String: Any]
        #expect(paused?["paused"] as? Bool == true)
        #expect(flag.paused)
        let health = json(await router.handle(request("GET", "/v1/health")).body)["data"] as? [String: Any]
        #expect(health?["recordingPaused"] as? Bool == true)

        let resumed = json(await router.handle(request("POST", "/v1/recording", body: #"{"paused":false}"#)).body)["data"] as? [String: Any]
        #expect(resumed?["paused"] as? Bool == false)
        #expect(!flag.paused)
    }

    @Test("带 id 的子路径不会被「列出全部」接走") func subresourcesRouteCorrectly() async {
        let (router, repository, _) = makeRouter()
        let item = repository.add(ClipItem(kind: .text, text: "普通卡片"))
        let unknown = await router.handle(request("GET", "/v1/clips/\(item.id.uuidString)/unknown-verb"))
        #expect(unknown.status == 404)
        // 单个动作的详情（不是整张列表）
        let detail = json(await router.handle(request("GET", "/v1/actions/state.number")).body)["data"] as? [String: Any]
        #expect(detail?["id"] as? String == "state.number")
        let missingAction = await router.handle(request("GET", "/v1/actions/nope"))
        #expect(missingAction.status == 404)
        // POST /v1/actions 缺 id
        let noID = await router.handle(request("POST", "/v1/actions", body: "{}"))
        #expect(noID.status == 404)
    }

    @Test("没有接入剪贴板监听时，切换记录返回 unsupported") func recordingUnavailable() async {
        let (router, _, _) = makeRouter()
        let response = await router.handle(request("POST", "/v1/recording", body: #"{"paused":true}"#))
        #expect(response.status == 422)
        let query = await router.handle(request("GET", "/v1/recording"))
        #expect((json(query.body)["data"] as? [String: Any])?["paused"] as? Bool == false)
    }
}

// MARK: - 二维码

@Suite("二维码") struct QRCodeTests {
    @Test("生成的二维码能识别回原文") func roundTrip() async {
        for text in ["https://example.com/路径?q=1&b=2", "你好，二维码", "hello pastelite"] {
            guard let image = QRCode.generate(text) else {
                Issue.record("生成失败")
                continue
            }
            let found = await QRCode.scan(image)
            #expect(found == [text])
        }
    }

    @Test("长文本自动选更大的版本，仍可识别") func longText() async throws {
        let text = String(repeating: "pastelite-", count: 20)
        let image = try #require(QRCode.generate(text))
        let found = await QRCode.scan(image)
        #expect(found == [text])
    }

    @Test("空内容不生成") func empty() {
        #expect(QRCode.generate("") == nil)
    }

    @Test("没有二维码的图片识别为空") func blank() async throws {
        let image = try #require(NSBitmapImageRep(data: makePNGData(width: 64, height: 64))?.cgImage)
        let found = await QRCode.scan(image)
        #expect(found.isEmpty)
    }
}

// MARK: - 粘贴为文件

@MainActor
@Suite("粘贴为文件") struct PasteAsFileTests {
    /// 文件承诺在剪贴板上声明的「文件内容类型」
    private let contentType = NSPasteboard.PasteboardType("com.apple.pasteboard.promised-file-content-type")

    private func freshPasteboard() -> NSPasteboard {
        let board = NSPasteboard(name: .init("PasteLitePromiseTests-\(UUID().uuidString)"))
        board.clearContents()
        return board
    }

    // 剪贴板层面只看声明的类型。不要读承诺的文件名、也不要 readObjects：
    // 那会让系统回主线程向文件承诺的代理要文件名，而测试自己正占着主线程，只会互相等到超时。

    @Test("文本 / 富文本 → TXT") func textBecomesTXT() {
        let service = PasteService(imageStore: ImageStore(directory: makeDir()))
        // 带格式但没留下格式数据（旧卡片、同步来的卡片）：退回纯文本
        let rich = ClipItem(kind: .richText, text: "带格式的文字")
        let proposal = service.fileProposal(for: rich)
        #expect(proposal?.type == UTType.plainText.identifier)
        #expect(proposal?.name.hasPrefix("PasteLite-") == true)
        #expect(proposal?.name.hasSuffix(".txt") == true)
        #expect(proposal?.data == Data("带格式的文字".utf8))

        var notified = false
        service.onWrite = { notified = true }
        let board = freshPasteboard()
        #expect(service.writeFile(rich, to: board))
        #expect(board.types?.contains(contentType) == true)
        #expect(board.string(forType: contentType) == UTType.plainText.identifier)
        // 自己写入的变化要通知监听器跳过，否则会被记成一张新卡片
        #expect(notified)
    }

    @Test("图片 → PNG，内容就是存下来的那份") func imageBecomesPNG() throws {
        let images = ImageStore(directory: makeDir())
        let png = makePNGData(width: 12, height: 5)
        let name = try images.save(png)
        let service = PasteService(imageStore: images)
        let item = ClipItem(kind: .image, imageFileName: name, imageWidth: 12, imageHeight: 5)
        let proposal = service.fileProposal(for: item)
        #expect(proposal?.type == UTType.png.identifier)
        #expect(proposal?.name.hasSuffix(".png") == true)
        #expect(proposal?.data == png)

        let board = freshPasteboard()
        #expect(service.writeFile(item, to: board))
        #expect(board.string(forType: contentType) == UTType.png.identifier)
    }

    @Test("富文本 → RTF（只有 HTML 时存 HTML）") func richKeepsFormat() {
        let service = PasteService(imageStore: ImageStore(directory: makeDir()))
        let rtf = Data("rtf".utf8), html = Data("<b>x</b>".utf8)
        let both = service.fileProposal(for: ClipItem(kind: .richText, text: "x", richTextData: rtf, htmlData: html))
        #expect(both?.type == UTType.rtf.identifier)
        #expect(both?.data == rtf)
        let onlyHTML = service.fileProposal(for: ClipItem(kind: .richText, text: "x", htmlData: html))
        #expect(onlyHTML?.name.hasSuffix(".html") == true)
        #expect(onlyHTML?.data == html)
    }

    @Test("链接 → 双击能打开的网页快捷方式；PDF → 原文件") func linkAndPDF() throws {
        let images = ImageStore(directory: makeDir())
        let service = PasteService(imageStore: images)
        let link = service.fileProposal(for: ClipItem(kind: .link, text: "https://a.com/x?a=1&b=2", urlString: "https://a.com/x?a=1&b=2"))
        #expect(link?.name.hasSuffix(".webloc") == true)
        let data = try #require(link?.data)
        let object = try PropertyListSerialization.propertyList(from: data, format: nil)
        let plist = try #require(object as? [String: String])
        #expect(plist["URL"] == "https://a.com/x?a=1&b=2")

        let pdf = try #require(images.url(for: "doc.pdf") as URL?)
        try Data("%PDF-1.4".utf8).write(to: pdf)
        let proposal = service.fileProposal(for: ClipItem(kind: .pdf, text: "doc", pdfFileName: "doc.pdf"))
        #expect(proposal?.name.hasSuffix(".pdf") == true)
        #expect(proposal?.data == Data("%PDF-1.4".utf8))
        // 文件已经不在了（从别的设备同步来的卡片）：没有文件形态
        #expect(service.fileProposal(for: ClipItem(kind: .pdf, text: "doc", pdfFileName: "gone.pdf")) == nil)
    }

    @Test("颜色、空白文本、文件卡、丢了文件的卡片没有文件形态") func unsupportedKinds() {
        let service = PasteService(imageStore: ImageStore(directory: makeDir()))
        let items = [ClipItem(kind: .color, colorHex: "#FFFFFF"),
                     ClipItem(kind: .text, text: "   \n"),
                     ClipItem(kind: .file, filePaths: ["/tmp/a"]),
                     ClipItem(kind: .image, imageFileName: "missing.png")]
        for item in items {
            #expect(service.fileProposal(for: item) == nil, "\(item.kind)")
            let board = freshPasteboard()
            #expect(!service.writeFile(item, to: board), "\(item.kind)")
            #expect(board.types?.contains(contentType) != true, "\(item.kind)")
        }
    }

    @Test("文件名带时间戳，形如 PasteLite-yyyyMMdd-HHmmss.txt") func nameFormat() {
        let service = PasteService(imageStore: ImageStore(directory: makeDir()))
        let name = service.fileProposal(for: ClipItem(kind: .text, text: "a"))?.name ?? ""
        // PasteLite- + 8 位日期 + "-" + 6 位时间 + ".txt"
        #expect(name.count == "PasteLite-yyyyMMdd-HHmmss.txt".count)
        #expect(name.hasPrefix("PasteLite-") && name.hasSuffix(".txt"))
        let stamp = name.dropFirst("PasteLite-".count).dropLast(".txt".count)
        #expect(stamp.count == 15 && stamp.allSatisfy { $0.isNumber || $0 == "-" })
    }
}

// MARK: - 命令执行

@Suite("命令执行", .serialized) struct CommandRunnerTests {
    /// 运行命令，返回错误信息；成功返回 nil
    private func failureMessage(_ body: () throws -> String) -> String? {
        do {
            _ = try body()
            return nil
        } catch {
            return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    @Test("输出超过管道缓冲区（64 KB）也不会卡死") func largeOutput() throws {
        let started = Date()
        let output = try CommandRunner.run("/bin/sh", ["-c", "head -c 300000 /dev/zero | tr '\\0' a"], timeout: 15)
        #expect(output.count == 300_000)
        #expect(output.allSatisfy { $0 == "a" })
        #expect(Date().timeIntervalSince(started) < 15)
    }

    @Test("stderr 输出很多且正常退出时不丢 stdout") func largeStderr() throws {
        let output = try CommandRunner.run("/bin/sh", ["-c", "head -c 200000 /dev/zero | tr '\\0' b >&2; echo done"], timeout: 15)
        #expect(output == "done\n")
    }

    @Test("失败时把 stderr 作为错误信息") func failureMessage() {
        let message = failureMessage { try CommandRunner.run("/bin/sh", ["-c", "echo boom from stderr >&2; exit 3"]) }
        #expect(message?.contains("boom from stderr") == true)
    }

    @Test("超时后终止命令并报错，不理会 SIGTERM 也照样结束") func timeout() {
        let started = Date()
        let message = failureMessage { try CommandRunner.run("/bin/sh", ["-c", "trap '' TERM; echo start; sleep 30"], timeout: 1) }
        #expect(message?.contains("命令执行超时") == true)
        #expect(Date().timeIntervalSince(started) < 10)
    }

    @Test("命令退出后留下握着管道的子进程，也不会一直等") func orphanHoldsPipe() throws {
        let started = Date()
        let output = try CommandRunner.run("/bin/sh", ["-c", "sleep 20 & echo done"], timeout: 10)
        #expect(output == "done\n")
        #expect(Date().timeIntervalSince(started) < 10)
    }
}

// MARK: - 保持唤醒

@Suite("保持唤醒的时长参数") struct KeepAwakeTests {
    @Test("选项是分钟，caffeinate -t 要的是秒") func minutesBecomeSeconds() {
        let quarter = PowerModule.caffeinateArguments(for: "15", processID: 4321)
        #expect(quarter.contains("-t"))
        #expect(quarter[quarter.firstIndex(of: "-t")! + 1] == "900")
        let twoHours = PowerModule.caffeinateArguments(for: "120", processID: 4321)
        #expect(twoHours.contains("7200"))
        #expect(twoHours.contains("4321"))
    }

    @Test("「不限时」不带 -t，由 -w 盯着本进程") func foreverHasNoTimeout() {
        let forever = PowerModule.caffeinateArguments(for: "forever", processID: 4321)
        #expect(!forever.contains("-t"))
        #expect(forever == ["-dims", "-w", "4321"])
    }
}

// MARK: - 粘贴队列改挂

@MainActor
@Suite("粘贴队列改挂") struct StackRelinkTests {
    @Test("去重后队列指向新卡片并落盘，位置不变") func relinkPersists() {
        let dir = makeDir()
        let store = StackStore(directory: dir)
        let first = UUID(), replaced = UUID(), last = UUID(), new = UUID()
        store.push(first)
        store.push(replaced)
        store.push(last)
        store.relink(from: replaced, to: new)
        #expect(store.stack.entries.map(\.clipID) == [first, new, last])
        #expect(StackStore(directory: dir).stack.entries.map(\.clipID) == [first, new, last])
    }

    @Test("不在队列里的卡片不写盘") func relinkIgnoresUnknown() {
        let dir = makeDir()
        let store = StackStore(directory: dir)
        store.relink(from: UUID(), to: UUID())
        #expect(store.stack.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: dir.appendingPathComponent("stack.json").path))
    }
}

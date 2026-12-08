import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

/// 记录验证请求的假门禁：可设定放行或拒绝，不弹系统的 Touch ID
private final class Gate: @unchecked Sendable {
    var allowed = true
    var reasons: [String] = []
}

@MainActor
@Suite("面板：Secret 验证、粘贴为文件、批量删除") struct PanelSecretTests {
    private func makeViewModel() -> (viewModel: PanelViewModel, gate: Gate) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-panel-secret-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
        let repository = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
            tombstoneStore: TombstoneStore(directory: dir), imageStore: imageStore, limit: 100
        )
        let defaults = UserDefaults(suiteName: "pastelite.tests.\(UUID().uuidString)")!
        // 「粘贴为文件」写出来的文件指到临时目录，不去碰用户真正的数据目录
        let service = PasteService(imageStore: imageStore)
        service.exportDirectory = dir.appendingPathComponent("Exported")
        let viewModel = PanelViewModel(
            repository: repository,
            settings: AppSettings(defaults: defaults),
            registry: ModuleRegistry(),
            pasteService: service,
            categoryStore: CategoryStore(directory: dir),
            stackStore: StackStore(directory: dir)
        )
        let gate = Gate()
        viewModel.secretGate = { reason in
            gate.reasons.append(reason)
            return gate.allowed
        }
        return (viewModel, gate)
    }

    // 测试里绝不接 onPaste 之外的写出路径：copy、copyMerged 会写真实的系统剪贴板

    /// 等到条件满足或超时。验证走的是异步任务，要等的是「结果出现了」，而不是「门禁被调用了」——
    /// 门禁返回和后续处理之间还隔一次调度，看门禁的调用记录会抢在结果前一步
    private func wait(timeout: TimeInterval = 3, until condition: @MainActor () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    @Test("粘贴 Secret 卡片前要验证；没通过就不粘贴，并给出提示") func secretPasteNeedsAuth() async {
        let (viewModel, gate) = makeViewModel()
        let secret = viewModel.repository.add(ClipItem(kind: .text, text: "hunter2", isSecret: true))
        var pasted: [String] = []
        viewModel.onPaste = { item, _ in pasted.append(item.text ?? "") }

        gate.allowed = false
        viewModel.paste(secret)
        await wait { viewModel.notice != nil }
        #expect(pasted.isEmpty)
        #expect(viewModel.notice?.contains("未通过验证") == true)
        #expect(gate.reasons.contains { $0.contains("粘贴") })

        gate.allowed = true
        viewModel.paste(secret)
        await wait { !pasted.isEmpty }
        #expect(pasted == ["hunter2"])
        #expect(gate.reasons.count == 2)
    }

    @Test("普通卡片不经过验证，直接粘贴") func plainPasteSkipsAuth() {
        let (viewModel, gate) = makeViewModel()
        let plain = viewModel.repository.add(ClipItem(kind: .text, text: "hello"))
        var pasted: [String] = []
        var plainTextFlags: [Bool] = []
        viewModel.onPaste = { item, plain in
            pasted.append(item.text ?? "")
            plainTextFlags.append(plain)
        }
        viewModel.paste(plain, plainText: true)
        #expect(pasted == ["hello"])
        #expect(plainTextFlags == [true])
        #expect(gate.reasons.isEmpty)
    }

    @Test("从粘贴队列粘贴 Secret 同样要验证；没通过时卡片留在队列里") func stackSecretNeedsAuth() async {
        let (viewModel, gate) = makeViewModel()
        let secret = viewModel.repository.add(ClipItem(kind: .text, text: "s3cret", isSecret: true))
        let plain = viewModel.repository.add(ClipItem(kind: .text, text: "plain"))
        viewModel.addToStack(.clip(secret))
        viewModel.addToStack(.clip(plain))
        var pasted: [String] = []
        viewModel.onPaste = { item, _ in pasted.append(item.text ?? "") }

        gate.allowed = false
        viewModel.pasteNextFromStack()
        await wait { viewModel.notice != nil }
        #expect(pasted.isEmpty)
        // 队列原样保留，下一张不会被跳过去
        #expect(viewModel.stackCount == 2)
        #expect(viewModel.stackItems.map(\.id) == [secret.id, plain.id])

        gate.allowed = true
        viewModel.pasteNextFromStack()
        await wait { !pasted.isEmpty }
        #expect(pasted == ["s3cret"])
        #expect(viewModel.stackItems.map(\.id) == [plain.id])
    }

    @Test("粘贴为文件：没有文件形态的卡片给出提示，Secret 先验证才生成文件卡片") func pasteAsFile() async {
        let (viewModel, gate) = makeViewModel()
        let color = viewModel.repository.add(ClipItem(kind: .color, text: "#FFFFFF", colorHex: "#FFFFFF"))
        let secret = viewModel.repository.add(ClipItem(kind: .text, text: "秘密文件内容", isSecret: true))
        func fileCards() -> Int { viewModel.repository.items.filter { $0.kind == .file }.count }

        viewModel.pasteAsFile(color)
        #expect(fileCards() == 0)
        #expect(viewModel.notice?.contains("不能以文件形式粘贴") == true)

        gate.allowed = false
        viewModel.pasteAsFile(secret)
        await wait { viewModel.notice?.contains("未通过验证") == true }
        #expect(fileCards() == 0)

        gate.allowed = true
        viewModel.pasteAsFile(secret)
        await wait { fileCards() == 1 }
        if case .clip(let selected)? = viewModel.selectedEntry {
            #expect(selected.kind == .file)
            #expect(FileManager.default.fileExists(atPath: selected.filePaths[0]))
        } else {
            Issue.record("生成的文件卡片没有被选中")
        }
    }

    @Test("⌘⌫ 删除多选的卡片要按两次确认") func batchDeleteNeedsTwoPresses() {
        let (viewModel, _) = makeViewModel()
        let items = (1...3).map { viewModel.repository.add(ClipItem(kind: .text, text: "card \($0)")) }
        for item in items { viewModel.select("clip:\(item.id.uuidString)", extending: true) }
        #expect(viewModel.markedIDs.count == 3)

        viewModel.requestDeleteMarked()
        #expect(viewModel.repository.items.count == 3)
        #expect(viewModel.isConfirmingBatchDelete)
        #expect(viewModel.notice?.contains("再按一次") == true)
        #expect(viewModel.notice?.contains("3 张") == true)

        viewModel.requestDeleteMarked()
        #expect(viewModel.repository.items.isEmpty)
        #expect(viewModel.markedIDs.isEmpty)
        #expect(!viewModel.isConfirmingBatchDelete)
        #expect(viewModel.notice == "已删除 3 张卡片")
    }

    @Test("没有多选时 ⌘⌫ 只删当前选中的一张") func deleteWithoutMarks() {
        let (viewModel, _) = makeViewModel()
        let first = viewModel.repository.add(ClipItem(kind: .text, text: "first"))
        let second = viewModel.repository.add(ClipItem(kind: .text, text: "second"))
        viewModel.select("clip:\(second.id.uuidString)")
        viewModel.requestDeleteMarked()
        #expect(viewModel.repository.items.map(\.id) == [first.id])
        #expect(!viewModel.isConfirmingBatchDelete)
    }

    @Test("右键菜单的「删除已选 N 张」直接删，不用再确认；队列里的引用一并清掉") func menuDeleteIsImmediate() {
        let (viewModel, _) = makeViewModel()
        let a = viewModel.repository.add(ClipItem(kind: .text, text: "a"))
        let b = viewModel.repository.add(ClipItem(kind: .text, text: "b"))
        let keep = viewModel.repository.add(ClipItem(kind: .text, text: "keep"))
        viewModel.addToStack(.clip(a))
        viewModel.select("clip:\(a.id.uuidString)", extending: true)
        viewModel.select("clip:\(b.id.uuidString)", extending: true)

        viewModel.deleteMarked()
        #expect(viewModel.repository.items.map(\.id) == [keep.id])
        #expect(viewModel.markedIDs.isEmpty)
        #expect(viewModel.stackCount == 0)
    }

    @Test("筛选项计数跟着历史变化，不会读到缓存里的旧值") func countsFollowChanges() {
        let (viewModel, _) = makeViewModel()
        #expect(viewModel.count(for: .kind(.text)) == 0)
        let text = viewModel.repository.add(ClipItem(kind: .text, text: "a"))
        viewModel.repository.add(ClipItem(kind: .link, text: "https://x.dev", urlString: "https://x.dev"))
        #expect(viewModel.count(for: .all) == 2)
        #expect(viewModel.count(for: .kind(.text)) == 1)
        #expect(viewModel.count(for: .kind(.link)) == 1)
        #expect(viewModel.count(for: .snippets) == 0)

        viewModel.repository.remove(text)
        #expect(viewModel.count(for: .all) == 1)
        #expect(viewModel.count(for: .kind(.text)) == 0)

        let snippet = viewModel.repository.add(ClipItem(kind: .text, text: "亲爱的 {name}："))
        #expect(viewModel.count(for: .kind(.text)) == 1)
        viewModel.toggleSnippet(snippet)
        #expect(viewModel.count(for: .snippets) == 1)
    }

    @Test("OCR / 二维码识别出的链接存成链接卡片") func savedTextIsClassified() {
        let (viewModel, _) = makeViewModel()
        viewModel.createTextCard("  https://example.com/a?b=1  ")
        viewModel.createTextCard("只是一段文字")
        let items = viewModel.repository.items
        #expect(items.map(\.kind) == [.text, .link])
        #expect(items.last?.urlString == "https://example.com/a?b=1")
    }

    @Test("打开面板时并发读取动作状态，结果写回卡片") func refreshStatesFillsValues() async throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-panel-state-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
        let registry = ModuleRegistry()
        let module = BatchStateModule()
        registry.register(module)
        let viewModel = PanelViewModel(
            repository: HistoryRepository(store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
                                          imageStore: imageStore, limit: 100),
            settings: AppSettings(defaults: UserDefaults(suiteName: "pastelite.tests.\(UUID().uuidString)")!),
            registry: registry,
            pasteService: PasteService(imageStore: imageStore),
            categoryStore: CategoryStore(directory: dir),
            stackStore: StackStore(directory: dir)
        )
        await viewModel.refreshStatesAndApply()
        #expect(viewModel.states["batch.a"]?.numberValue == 1)
        #expect(viewModel.states["batch.b"]?.numberValue == 2)
        // 同一个模块的两个动作只触发一次批量读取
        #expect(module.batchReads == 1)
        // 需要授权的动作不会被打开面板时的批量读取碰到
        #expect(viewModel.states["batch.consent"] == nil)
    }
}

/// 几个动作共用一次批量读取的假模块
private final class BatchStateModule: ActionModule, ActionStateProviding, @unchecked Sendable {
    let moduleID = "batch"
    let displayName = "批量状态"
    private let lock = NSLock()
    private var reads = 0

    var batchReads: Int {
        lock.lock()
        defer { lock.unlock() }
        return reads
    }

    let definitions = [
        ActionDefinition(id: "batch.a", title: "A", keywords: [], symbol: "a", category: "测试",
                         parameter: .number("数值"), isDestructive: false, hint: nil, stateNeedsConsent: false),
        ActionDefinition(id: "batch.b", title: "B", keywords: [], symbol: "b", category: "测试",
                         parameter: .number("数值"), isDestructive: false, hint: nil, stateNeedsConsent: false),
        ActionDefinition(id: "batch.consent", title: "C", keywords: [], symbol: "c", category: "测试",
                         parameter: .toggle("开关"), isDestructive: false, hint: nil, stateNeedsConsent: true),
    ]

    func execute(_ instance: ActionInstance) throws {}

    func currentValue(for definition: ActionDefinition) async -> ActionValue? { nil }

    func currentValues(for definitions: [ActionDefinition]) async -> [String: ActionValue] {
        lock.lock()
        reads += 1
        lock.unlock()
        return ["batch.a": .number(1), "batch.b": .number(2)]
    }
}

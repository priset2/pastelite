import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

/// 不建真窗口的假窗口：只记录协调者对它做了什么
@MainActor
private final class FakePinnedWindow: PinnedCardsWindow {
    var itemID: UUID
    var frame: NSRect = .zero
    var onFrameChange: (() -> Void)?
    /// 和真窗口一样：关掉的时候通知协调者
    var onClose: ((UUID) -> Void)?

    private(set) var shown = false
    private(set) var focusCount = 0
    private(set) var updated: [ClipItem] = []
    private(set) var closed = false

    init(itemID: UUID) { self.itemID = itemID }

    func show(at frame: NSRect) {
        self.frame = frame
        shown = true
    }

    func update(_ item: ClipItem) {
        itemID = item.id
        updated.append(item)
    }

    func focus() { focusCount += 1 }

    func close() {
        guard !closed else { return }
        closed = true
        onClose?(itemID)
    }
}

/// 测试里可以拨动的开关：验证闭包是 @Sendable 的，不能直接捕获一个 var
private final class Switch: @unchecked Sendable {
    var on = false
}

@MainActor
@Suite("悬浮置顶卡片：落位、跟随历史、重启恢复") struct PinnedCardsTests {
    @MainActor
    private final class Fixture {
        let dir: URL
        let store: JSONFileStore<PinnedCardRecord>
        let repository: HistoryRepository
        /// 每次建协调者都换一批假窗口，模拟重启
        var fakes: [FakePinnedWindow] = []

        init() {
            dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("pastelite-pinned-tests-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            store = JSONFileStore(fileURL: dir.appendingPathComponent("pinned.json"))
            repository = HistoryRepository(
                store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
                imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 100
            )
        }

        func launch() -> PinnedCardsController {
            fakes = []
            return PinnedCardsController(repository: repository, store: store) { item, onClose in
                let window = FakePinnedWindow(itemID: item.id)
                window.onClose = onClose
                self.fakes.append(window)
                return window
            }
        }
    }

    private let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)

    // MARK: - 落位

    @Test("新卡片从右上角起往左排、排到头换行，互不重叠，和屏幕边缘留距离") func placement() {
        let size = NSSize(width: 300, height: 200)
        let first = PinnedCardLayout.frame(size: size, avoiding: [], inVisible: screen)
        #expect(first.origin == NSPoint(x: 1440 - 16 - 300, y: 900 - 16 - 200))

        // 第二张排在左边，隔 12 点
        let second = PinnedCardLayout.frame(size: size, avoiding: [first], inVisible: screen)
        #expect(second.origin == NSPoint(x: first.minX - 300 - 12, y: first.minY))
        let third = PinnedCardLayout.frame(size: size, avoiding: [first, second], inVisible: screen)
        #expect(third.origin == NSPoint(x: second.minX - 300 - 12, y: first.minY))
        let fourth = PinnedCardLayout.frame(size: size, avoiding: [first, second, third], inVisible: screen)
        #expect(fourth.origin == NSPoint(x: third.minX - 300 - 12, y: first.minY))

        // 这一行放满了：下一张换到下面一行，还是靠右
        let fifth = PinnedCardLayout.frame(size: size, avoiding: [first, second, third, fourth], inVisible: screen)
        #expect(fifth.origin == NSPoint(x: first.minX, y: first.minY - 200 - 12))
        let placed = [first, second, third, fourth, fifth]
        for candidate in placed {
            #expect(screen.contains(candidate))
        }
        for i in placed.indices {
            for j in placed.indices where j > i {
                #expect(!placed[i].intersects(placed[j]))
            }
        }

        // 比屏幕还大的卡片压到屏幕里
        let huge = PinnedCardLayout.frame(size: NSSize(width: 5000, height: 5000), avoiding: [], inVisible: screen)
        #expect(screen.contains(huge))

        // 整块屏幕都被占了：回到起点，宁可叠在一起
        let blockers = [screen.insetBy(dx: 4, dy: 4)]
        #expect(PinnedCardLayout.frame(size: size, avoiding: blockers, inVisible: screen) == first)
    }

    @Test("存下来的位置跑到屏幕外时：整个拉回来，或者判定为看不见") func visibility() {
        let visible = NSRect(x: 0, y: 0, width: 1000, height: 800)
        let inside = NSRect(x: 100, y: 100, width: 200, height: 150)
        #expect(PinnedCardLayout.clamped(inside, toVisible: visible) == inside)

        let offRight = NSRect(x: 1200, y: 100, width: 200, height: 150)
        #expect(PinnedCardLayout.clamped(offRight, toVisible: visible).maxX == visible.maxX)
        #expect(!PinnedCardLayout.isVisibleEnough(offRight, visibleFrames: [visible]))

        // 露出 80 点以上就算还在屏幕上
        let edge = NSRect(x: 920, y: 100, width: 200, height: 150)
        #expect(PinnedCardLayout.isVisibleEnough(edge, visibleFrames: [visible]))
        let barely = NSRect(x: 950, y: 100, width: 200, height: 150)
        #expect(!PinnedCardLayout.isVisibleEnough(barely, visibleFrames: [visible]))

        // 多接了一块显示器：原来的位置在另一块屏上，照样有效
        let other = NSRect(x: 1200, y: 0, width: 1000, height: 800)
        #expect(PinnedCardLayout.isVisibleEnough(offRight, visibleFrames: [visible, other]))
    }

    @Test("初始尺寸：短文本按内容收紧，长文本受限，大图等比缩小、小图不放大，文件多的高一些") func preferredSize() {
        let short = PinnedCardLayout.preferredSize(for: ClipItem(kind: .text, text: "hello"), inVisible: screen)
        #expect(short.width == 180)

        let longText = Array(repeating: "很长的一段文字", count: 400).joined()
        let long = PinnedCardLayout.preferredSize(for: ClipItem(kind: .text, text: longText), inVisible: screen)
        #expect(long.width == min(screen.width * 0.6, 520))
        #expect(long.height == min(screen.height * 0.6, 560))

        let big = PinnedCardLayout.preferredSize(
            for: ClipItem(kind: .image, imageFileName: "a.png", imageWidth: 4000, imageHeight: 2000), inVisible: screen)
        #expect(abs(big.width / big.height - 2) < 0.001)
        #expect(big.height <= min(screen.height * 0.6, 560))

        let small = PinnedCardLayout.preferredSize(
            for: ClipItem(kind: .image, imageFileName: "a.png", imageWidth: 200, imageHeight: 120), inVisible: screen)
        #expect(small == NSSize(width: 200, height: 120))

        let few = PinnedCardLayout.preferredSize(
            for: ClipItem(kind: .file, filePaths: ["/tmp/a.txt"]), inVisible: screen)
        let many = PinnedCardLayout.preferredSize(
            for: ClipItem(kind: .file, filePaths: ["/tmp/a.txt", "/tmp/b.txt", "/tmp/c.txt", "/tmp/d.txt", "/tmp/e.txt"]),
            inVisible: screen)
        #expect(many.height > few.height)

        let tiny = PinnedCardLayout.preferredSize(for: ClipItem(kind: .color, colorHex: "#FFFFFF"),
                                                  inVisible: NSRect(x: 0, y: 0, width: 260, height: 200))
        #expect(tiny.width <= 260 && tiny.height <= 200)
    }

    @Test("记录能把卡片和位置原样存下来再读出来") func recordRoundTrip() throws {
        let id = UUID()
        let frame = NSRect(x: 12.5, y: -300, width: 320, height: 180)
        let record = PinnedCardRecord(itemID: id, frame: frame)
        let data = try JSONEncoder().encode([record])
        let decoded = try JSONDecoder().decode([PinnedCardRecord].self, from: data)
        #expect(decoded == [record])
        #expect(decoded.first?.frame == frame)
    }

    // MARK: - 协调者

    @Test("钉上、重复钉只是提到前面、取消") func pinAndUnpin() {
        let f = Fixture()
        let controller = f.launch()
        let item = f.repository.add(ClipItem(kind: .text, text: "a"))

        #expect(controller.pin(item))
        #expect(controller.isPinned(item.id))
        #expect(f.fakes.count == 1)
        #expect(f.fakes[0].shown)
        // 落位取决于真实接了几块屏，这里只要求确实给了位置
        #expect(f.fakes[0].frame.width > 0 && f.fakes[0].frame.height > 0)

        // 再钉一次：提到前面，不多开一个窗口
        #expect(controller.pin(item))
        #expect(f.fakes.count == 1)
        #expect(f.fakes[0].focusCount == 1)

        controller.unpin(item.id)
        #expect(!controller.isPinned(item.id))
        #expect(f.fakes[0].closed)
        #expect(controller.count == 0)
        // 再取消一次不崩
        controller.unpin(item.id)
    }

    @Test("指定了位置就按指定的放；跑到屏幕外的位置不认") func pinAtFrame() {
        let f = Fixture()
        let controller = f.launch()
        let item = f.repository.add(ClipItem(kind: .text, text: "a"))
        // 屏幕坐标里很远的地方：不算可见，按默认规则重新落位
        let faraway = NSRect(x: 1_000_000, y: 1_000_000, width: 200, height: 150)
        #expect(controller.pin(item, frame: faraway))
        #expect(f.fakes[0].frame != faraway)
    }

    @Test("同时最多 20 张") func limit() {
        let f = Fixture()
        let controller = f.launch()
        for index in 0..<PinnedCardsController.limit {
            let item = f.repository.add(ClipItem(kind: .text, text: "item \(index)"))
            #expect(controller.pin(item))
        }
        let extra = f.repository.add(ClipItem(kind: .text, text: "extra"))
        #expect(!controller.pin(extra))
        #expect(controller.count == PinnedCardsController.limit)

        controller.unpinAll()
        #expect(controller.count == 0)
        #expect(f.fakes.allSatisfy { $0.closed })
    }

    @Test("卡片被删除时窗口收起；内容改了窗口跟着改；粘贴次数变了不用改") func followsHistory() {
        let f = Fixture()
        let controller = f.launch()
        let item = f.repository.add(ClipItem(kind: .text, text: "hello"))
        controller.pin(item)
        let window = f.fakes[0]

        f.repository.markUsed(item.id)
        #expect(window.updated.isEmpty)

        f.repository.updateText(item.id, text: "changed")
        let changed = ["changed"]
        #expect(window.updated.map(\.text) == changed)

        f.repository.remove(item)
        #expect(window.closed)
        #expect(!controller.isPinned(item.id))
    }

    @Test("重新复制同样的内容：窗口换到新卡片上，不收起") func relinksToReplacedItem() {
        let f = Fixture()
        let controller = f.launch()
        let first = f.repository.add(ClipItem(kind: .text, text: "same"))
        controller.pin(first)

        // 同内容的新卡片取代了旧卡片（id 变了）
        let second = f.repository.add(ClipItem(kind: .text, text: "same"))
        #expect(controller.count == 1)
        #expect(!controller.isPinned(first.id))
        #expect(controller.isPinned(second.id))
        #expect(!f.fakes[0].closed)

        f.repository.remove(second)
        #expect(controller.count == 0)
    }

    @Test("重启后恢复卡片和位置；Secret 不落盘；卡片已经不在的不恢复") func persistence() throws {
        let f = Fixture()
        let controller = f.launch()
        let text = f.repository.add(ClipItem(kind: .text, text: "keep"))
        let secret = f.repository.add(ClipItem(kind: .text, text: "hunter2", isSecret: true))

        let saved = NSRect(x: 200, y: 300, width: 320, height: 180)
        controller.pin(text, frame: saved)
        controller.pin(secret)
        controller.flush()

        let records = try f.store.load()
        #expect(records.map(\.itemID) == [text.id])

        // 模拟重启
        let relaunched = f.launch()
        relaunched.restore()
        #expect(relaunched.count == 1)
        #expect(relaunched.isPinned(text.id))
        #expect(!relaunched.isPinned(secret.id))
        #expect(f.fakes.count == 1)
        #expect(f.fakes[0].shown)
        // 位置在屏幕上就原样恢复（没有接屏幕的环境里只要求确实放下了）
        if PinnedCardLayout.isVisibleEnough(saved, visibleFrames: NSScreen.screens.map(\.visibleFrame)) {
            #expect(f.fakes[0].frame == saved)
        }

        // 卡片已经删掉（进了废纸篓）：记录还在也不恢复
        f.repository.remove(text)
        let third = f.launch()
        third.restore()
        #expect(third.count == 0)

        // 记录里的位置跑到屏幕外：卡片还在，换一个位置恢复
        let other = f.repository.add(ClipItem(kind: .text, text: "elsewhere"))
        let faraway = NSRect(x: 1_000_000, y: 1_000_000, width: 200, height: 150)
        try f.store.save([PinnedCardRecord(itemID: other.id, frame: faraway)])
        let fourth = f.launch()
        fourth.restore()
        #expect(fourth.count == 1)
        #expect(f.fakes.last?.frame != faraway)
    }

    @Test("没配置落盘位置时照样能钉，只是不持久化") func inMemory() {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-pinned-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let repository = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
            imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 50
        )
        let controller = PinnedCardsController(repository: repository, store: nil) { item, _ in
            FakePinnedWindow(itemID: item.id)
        }
        let item = repository.add(ClipItem(kind: .text, text: "a"))
        #expect(controller.pin(item))
        controller.flush()
        #expect(controller.count == 1)
    }

    // MARK: - 面板入口

    @Test("右键菜单的悬浮置顶：普通卡片直接钉；已经在屏幕上的取消") func toggleFromPanel() {
        let (viewModel, repository) = makeViewModel()
        var pinned = Set<UUID>()
        viewModel.isFloatingPinned = { pinned.contains($0) }
        viewModel.onPinFloating = { item in pinned.insert(item.id); return true }
        viewModel.onUnpinFloating = { pinned.remove($0.id) }

        let item = repository.add(ClipItem(kind: .text, text: "a"))
        viewModel.toggleFloatingPin(item)
        #expect(pinned == [item.id])
        #expect(viewModel.isFloatingPinned(item.id))

        viewModel.toggleFloatingPin(item)
        #expect(pinned.isEmpty)
    }

    @Test("Secret 卡片悬浮置顶前要验证；没通过就不钉") func secretNeedsAuth() async {
        let (viewModel, repository) = makeViewModel()
        let allowed = Switch()
        viewModel.secretGate = { _ in allowed.on }
        var pinned = Set<UUID>()
        viewModel.onPinFloating = { item in pinned.insert(item.id); return true }
        viewModel.onUnpinFloating = { pinned.remove($0.id) }
        viewModel.isFloatingPinned = { pinned.contains($0) }
        let secret = repository.add(ClipItem(kind: .text, text: "hunter2", isSecret: true))

        viewModel.toggleFloatingPin(secret)
        await settle()
        #expect(pinned.isEmpty)
        let notice = viewModel.notice ?? ""
        let refused = "未通过验证"
        #expect(notice.contains(refused))

        allowed.on = true
        viewModel.toggleFloatingPin(secret)
        await settle()
        #expect(pinned == [secret.id])
    }

    @Test("钉满了给出提示") func limitNotice() {
        let (viewModel, repository) = makeViewModel()
        viewModel.onPinFloating = { _ in false }
        viewModel.toggleFloatingPin(repository.add(ClipItem(kind: .text, text: "a")))
        let notice = viewModel.notice ?? ""
        let full = "最多"
        #expect(notice.contains(full))
    }

    // MARK: - 工具

    private func settle() async {
        try? await Task.sleep(nanoseconds: 50_000_000)
    }

    private func makeViewModel() -> (viewModel: PanelViewModel, repository: HistoryRepository) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-pinned-panel-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
        let repository = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
            tombstoneStore: TombstoneStore(directory: dir), imageStore: imageStore, limit: 100
        )
        let defaults = UserDefaults(suiteName: "pastelite.tests.\(UUID().uuidString)")!
        let viewModel = PanelViewModel(
            repository: repository,
            settings: AppSettings(defaults: defaults),
            registry: ModuleRegistry(),
            pasteService: PasteService(imageStore: imageStore),
            categoryStore: CategoryStore(directory: dir),
            stackStore: StackStore(directory: dir)
        )
        return (viewModel, repository)
    }
}

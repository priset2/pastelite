import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

@MainActor
@Suite("面板粘贴栈") struct PanelStackTests {
    private func makeViewModel() -> (PanelViewModel, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-panel-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
        let historyStore = JSONHistoryStore(directory: dir)
        let repository = HistoryRepository(store: historyStore, imageStore: imageStore, limit: 100)
        let defaults = UserDefaults(suiteName: "pastelite.tests.\(UUID().uuidString)")!
        let viewModel = PanelViewModel(
            repository: repository,
            settings: AppSettings(defaults: defaults),
            registry: ModuleRegistry(),
            pasteService: PasteService(imageStore: imageStore),
            categoryStore: CategoryStore(directory: dir),
            stackStore: StackStore(directory: dir)
        )
        return (viewModel, dir)
    }

    @Test("加入粘贴栈后，栈筛选只显示这些卡片且保持入栈顺序") func addAndFilter() {
        let (viewModel, _) = makeViewModel()
        let a = ClipItem(kind: .text, text: "A")
        let b = ClipItem(kind: .text, text: "B")
        viewModel.repository.add(a)
        viewModel.repository.add(b)

        viewModel.addToStack(.clip(a))
        viewModel.addToStack(.clip(b))
        viewModel.addToStack(.clip(a))   // 重复加入不应再次入栈

        #expect(viewModel.stackCount == 2)
        viewModel.filter = .stack
        #expect(viewModel.filteredEntries.map { $0.id } == ["clip:\(a.id.uuidString)", "clip:\(b.id.uuidString)"])
        #expect(viewModel.stackPosition(for: .clip(b)) == 2)
    }

    @Test("粘贴栈按先进先出取卡片，失败时还原队首") func pasteNextAndRestore() {
        let (viewModel, _) = makeViewModel()
        let a = ClipItem(kind: .text, text: "A")
        let b = ClipItem(kind: .text, text: "B")
        viewModel.repository.add(a)
        viewModel.repository.add(b)
        viewModel.addToStack(.clip(a))
        viewModel.addToStack(.clip(b))

        var pasted: [String] = []
        viewModel.onPaste = { item, _ in pasted.append(item.text ?? "") }

        viewModel.pasteNextFromStack()
        #expect(pasted == ["A"])
        #expect(viewModel.stackCount == 1)

        // 模拟辅助功能失败：队首放回去，不丢卡片
        viewModel.handlePasteFailure(NSError(domain: "test", code: 1))
        #expect(viewModel.stackCount == 2)
        #expect(viewModel.stackItems.map(\.text) == ["A", "B"])

        viewModel.pasteSucceeded()
        #expect(viewModel.pendingStackRestoreID == nil)
    }

    @Test("列表缓存会随仓库与筛选条件失效") func filteredEntriesCacheInvalidates() {
        let (viewModel, _) = makeViewModel()
        let a = ClipItem(kind: .text, text: "alpha")
        let b = ClipItem(kind: .text, text: "beta")
        viewModel.repository.add(a)
        #expect(viewModel.filteredEntries.count == 1)
        #expect(viewModel.filteredEntries.map(\.id) == ["clip:\(a.id.uuidString)"])

        viewModel.repository.add(b)
        #expect(Set(viewModel.filteredEntries.map(\.id)) == Set(["clip:\(a.id.uuidString)", "clip:\(b.id.uuidString)"]))

        viewModel.query = "beta"
        #expect(viewModel.filteredEntries.map(\.id) == ["clip:\(b.id.uuidString)"])
        viewModel.query = ""
        #expect(viewModel.filteredEntries.count == 2)
    }

    @Test("删除卡片会同时移出粘贴栈") func deleteRemovesFromStack() {
        let (viewModel, _) = makeViewModel()
        let a = ClipItem(kind: .text, text: "A")
        viewModel.repository.add(a)
        viewModel.addToStack(.clip(a))
        #expect(viewModel.stackCount == 1)

        viewModel.delete(.clip(a))
        #expect(viewModel.stackCount == 0)
    }
}

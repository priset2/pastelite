import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

/// 面板每次求值都要读卡片列表。2000 张卡片时，现拼 id、重新过滤都不便宜，所以列表连同 id、下标、代次一起缓存
@MainActor
@Suite("面板：卡片列表的缓存") struct PanelListCacheTests {
    private func makeViewModel() -> (viewModel: PanelViewModel, repository: HistoryRepository) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-panel-cache-\(UUID().uuidString)")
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
        // 不弹系统的 Touch ID
        viewModel.secretGate = { _ in false }
        return (viewModel, repository)
    }

    @Test("按 id 找卡片：下标和内容都对得上；不在列表里的返回 nil") func cardAtID() {
        let (viewModel, repository) = makeViewModel()
        let a = repository.add(ClipItem(kind: .text, text: "alpha"))
        let b = repository.add(ClipItem(kind: .text, text: "beta"))

        let ids = viewModel.filteredIDs
        let expectedIDs = [CardEntry.clip(b).id, CardEntry.clip(a).id]
        #expect(ids == expectedIDs)
        #expect(ids == viewModel.filteredEntries.map(\.id))

        let newest = viewModel.card(at: ids[0])
        let oldest = viewModel.card(at: ids[1])
        let missing = viewModel.card(at: "clip:not-there")
        #expect(newest == PanelViewModel.CardSlot(index: 0, entry: .clip(b)))
        #expect(oldest == PanelViewModel.CardSlot(index: 1, entry: .clip(a)))
        #expect(missing == nil)
    }

    @Test("仓库变了、搜索词变了，id 列表和代次跟着变；反复读不会变") func revision() {
        let (viewModel, repository) = makeViewModel()
        let alpha = repository.add(ClipItem(kind: .text, text: "alpha"))
        let beta = repository.add(ClipItem(kind: .text, text: "beta"))
        _ = viewModel.filteredEntries
        _ = viewModel.filteredIDs
        let start = viewModel.listRevision

        _ = viewModel.filteredEntries
        _ = viewModel.filteredIDs
        _ = viewModel.card(at: CardEntry.clip(beta).id)
        let afterReads = viewModel.listRevision
        #expect(afterReads == start)

        repository.add(ClipItem(kind: .text, text: "gamma"))
        _ = viewModel.filteredEntries
        let afterAdd = viewModel.listRevision
        #expect(afterAdd == start + 1)

        viewModel.query = "beta"
        let ids = viewModel.filteredIDs
        let afterSearch = viewModel.listRevision
        #expect(ids == [CardEntry.clip(beta).id])
        #expect(afterSearch == start + 2)
        // 搜索之后被筛掉的卡片找不到了，留下的下标从 0 开始
        let betaSlot = viewModel.card(at: ids[0])
        let alphaSlot = viewModel.card(at: CardEntry.clip(alpha).id)
        #expect(betaSlot == PanelViewModel.CardSlot(index: 0, entry: .clip(beta)))
        #expect(alphaSlot == nil)
    }

    @Test("面板显示 / 收起的状态只由这两个方法改") func presented() {
        let (viewModel, _) = makeViewModel()
        #expect(viewModel.isPresented == false)
        viewModel.markPresented()
        #expect(viewModel.isPresented)
        viewModel.markDismissed()
        #expect(viewModel.isPresented == false)
    }
}

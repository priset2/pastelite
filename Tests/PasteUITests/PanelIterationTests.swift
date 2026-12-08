import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

@MainActor
@Suite("面板：废纸篓、常用、相关度与片段填空") struct PanelIterationTests {
    private func makeViewModel() -> (viewModel: PanelViewModel, repository: HistoryRepository) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-panel-iteration-\(UUID().uuidString)")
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

    // 测试里不接会写系统剪贴板的路径：copy、copyMerged。粘贴只靠 onPaste 回调截获

    private func clipIDs(_ entries: [CardEntry]) -> [UUID] {
        entries.compactMap { entry in
            guard case .clip(let item) = entry else { return nil }
            return item.id
        }
    }

    private func clipTexts(_ entries: [CardEntry]) -> [String] {
        entries.compactMap { entry in
            guard case .clip(let item) = entry else { return nil }
            return item.text
        }
    }

    @Test("删除后 ⌘Z 从废纸篓恢复；Secret 卡片删除后没有可撤销的") func deleteThenUndo() {
        let (viewModel, repository) = makeViewModel()
        let item = repository.add(ClipItem(kind: .text, text: "a"))
        viewModel.delete(.clip(item))
        #expect(repository.items.isEmpty)
        #expect(viewModel.count(for: .trash) == 1)
        let notice = viewModel.notice ?? ""
        #expect(notice.contains("废纸篓"))

        viewModel.undoStackPaste()
        #expect(repository.items.map(\.id) == [item.id])
        #expect(repository.trash.isEmpty)
        #expect(viewModel.count(for: .trash) == 0)

        // Secret 卡片删了就是删了：⌘Z 不会把它找回来，也不会动别的卡片
        let secret = repository.add(ClipItem(kind: .text, text: "hunter2", isSecret: true))
        viewModel.delete(.clip(secret))
        viewModel.undoStackPaste()
        #expect(repository.items.map(\.id) == [item.id])
        #expect(repository.trash.isEmpty)
    }

    @Test("废纸篓筛选：回车恢复；在废纸篓里再删一次是彻底删除") func trashFilter() {
        let (viewModel, repository) = makeViewModel()
        let item = repository.add(ClipItem(kind: .text, text: "a"))
        let other = repository.add(ClipItem(kind: .text, text: "b"))
        viewModel.delete(.clip(item))

        viewModel.select(.trash)
        #expect(viewModel.isShowingTrash)
        #expect(clipIDs(viewModel.filteredEntries) == [item.id])
        // 废纸篓里看不到还在历史里的卡片
        #expect(!clipIDs(viewModel.filteredEntries).contains(other.id))

        // 回车：恢复，回到历史最前面
        viewModel.activateSelected()
        #expect(repository.items.map(\.id) == [item.id, other.id])
        #expect(repository.trash.isEmpty)
        #expect(viewModel.filteredEntries.isEmpty)

        // 废纸篓里按删除：彻底删除，历史里不会冒出来
        viewModel.select(.all)
        viewModel.delete(.clip(other))
        viewModel.select(.trash)
        viewModel.deleteSelected()
        #expect(repository.trash.isEmpty)
        #expect(repository.items.map(\.id) == [item.id])
    }

    @Test("已经在废纸篓里的卡片调用粘贴：恢复，而不是粘出去") func pasteTrashedRestores() {
        let (viewModel, repository) = makeViewModel()
        let item = repository.add(ClipItem(kind: .text, text: "a"))
        viewModel.delete(.clip(item))
        var pasted: [String] = []
        viewModel.onPaste = { item, _ in pasted.append(item.text ?? "") }

        viewModel.paste(item)
        #expect(pasted.isEmpty)
        #expect(repository.items.map(\.id) == [item.id])
    }

    @Test("全选删除后 ⌘Z 一次全部恢复") func batchDeleteUndo() {
        let (viewModel, repository) = makeViewModel()
        let items = (1...3).map { repository.add(ClipItem(kind: .text, text: "item\($0)")) }
        viewModel.markAllVisible()
        viewModel.deleteMarked()
        #expect(repository.items.isEmpty)
        #expect(Set(repository.trash.map(\.id)) == Set(items.map(\.id)))

        viewModel.undoStackPaste()
        #expect(Set(repository.items.map(\.id)) == Set(items.map(\.id)))
        #expect(repository.trash.isEmpty)
    }

    @Test("清空历史后卡片都在废纸篓里，⌘Z 能一次全找回") func clearAllThenUndo() {
        let (viewModel, repository) = makeViewModel()
        let items = (1...3).map { repository.add(ClipItem(kind: .text, text: "item\($0)")) }
        viewModel.clearAll()
        #expect(repository.items.isEmpty)
        #expect(repository.trash.count == 3)

        viewModel.undoStackPaste()
        #expect(Set(repository.items.map(\.id)) == Set(items.map(\.id)))
        #expect(repository.trash.isEmpty)
    }

    @Test("清空废纸篓：先弹确认框；确认之后 ⌘Z 也找不回") func emptyTrashNeedsConfirm() {
        let (viewModel, repository) = makeViewModel()
        viewModel.requestEmptyTrash()
        // 空的就不弹确认
        #expect(!viewModel.isConfirmingEmptyTrash)

        let item = repository.add(ClipItem(kind: .text, text: "a"))
        viewModel.delete(.clip(item))
        viewModel.requestEmptyTrash()
        // 只是打开确认框，废纸篓还没动
        #expect(viewModel.isConfirmingEmptyTrash)
        #expect(repository.trash.count == 1)

        viewModel.emptyTrash()
        #expect(repository.trash.isEmpty)
        viewModel.undoStackPaste()
        #expect(repository.items.isEmpty)
        #expect(repository.trash.isEmpty)
    }

    @Test("常用：按粘贴次数从多到少，没粘贴过的卡片不出现") func frequentlyUsed() {
        let (viewModel, repository) = makeViewModel()
        let a = repository.add(ClipItem(kind: .text, text: "a"))
        let b = repository.add(ClipItem(kind: .text, text: "b"))
        _ = repository.add(ClipItem(kind: .text, text: "never pasted"))
        repository.markUsed(b.id)
        repository.markUsed(b.id)
        repository.markUsed(a.id)

        viewModel.select(.frequentlyUsed)
        #expect(clipIDs(viewModel.filteredEntries) == [b.id, a.id])
        #expect(viewModel.count(for: .frequentlyUsed) == 2)
    }

    @Test("有搜索词时按相关度排：精确命中排在容错命中前面，哪怕它更旧") func searchRanking() {
        let (viewModel, repository) = makeViewModel()
        _ = repository.add(ClipItem(kind: .text, text: "the pasw word"))
        _ = repository.add(ClipItem(kind: .text, text: "a pass word"))

        viewModel.query = "pasw"
        let ranked = ["the pasw word", "a pass word"]
        #expect(clipTexts(viewModel.filteredEntries) == ranked)
        #expect(viewModel.highlightTerms == ["pasw"])

        // 拼音首字母搜中文；多词时每个词都要命中
        viewModel.query = "fp"
        #expect(viewModel.filteredEntries.isEmpty)
        let invoice = repository.add(ClipItem(kind: .text, text: "2026年发票"))
        #expect(clipIDs(viewModel.filteredEntries) == [invoice.id])
        viewModel.query = "fp 发票 nobody"
        #expect(viewModel.filteredEntries.isEmpty)
        let terms = ["fp", "发票", "nobody"]
        #expect(viewModel.highlightTerms == terms)
    }

    @Test("片段填空：先问再粘；取消就不粘") func snippetForm() {
        let (viewModel, repository) = makeViewModel()
        let snippet = repository.add(ClipItem(kind: .text, text: "你好，{ask:名字}", isSnippet: true))
        var asked: [[String]] = []
        var pasted: [String] = []
        viewModel.onPaste = { item, _ in pasted.append(item.text ?? "") }

        viewModel.snippetForm = { fields, completion in
            asked.append(fields)
            completion(["名字": "小明"])
        }
        viewModel.paste(snippet)
        let expectedFields = [["名字"]]
        #expect(asked == expectedFields)
        let expectedText = "你好，小明"
        #expect(pasted == [expectedText])

        // 用户取消：什么都不粘
        viewModel.snippetForm = { _, completion in completion(nil) }
        viewModel.paste(snippet)
        #expect(pasted.count == 1)
    }

    @Test("{cursor}：算出粘贴后光标要往左移几格") func cursorMarker() {
        let (viewModel, repository) = makeViewModel()
        let snippet = repository.add(ClipItem(kind: .text, text: "Regards,{cursor}\nAmy", isSnippet: true))
        var pasted: [String] = []
        viewModel.onPaste = { item, _ in pasted.append(item.text ?? "") }

        viewModel.paste(snippet)
        let expected = "Regards,\nAmy"
        #expect(pasted == [expected])
        // 展开后 12 个字符，光标落在第 8 个：往左 4 格
        #expect(viewModel.pendingCursorBack == 4)

        // 下一张普通卡片粘贴时不带光标回退
        let plain = repository.add(ClipItem(kind: .text, text: "plain"))
        viewModel.paste(plain)
        #expect(viewModel.pendingCursorBack == 0)
    }

    @Test("设置默认值：屏幕共享时默认隐藏；粘贴后面板默认收起") func settingsDefaults() {
        let defaults = UserDefaults(suiteName: "pastelite.tests.settings.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        #expect(settings.hideFromScreenSharing)
        #expect(!settings.keepPanelOpenAfterPaste)

        settings.hideFromScreenSharing = false
        settings.keepPanelOpenAfterPaste = true
        // 写进了自己的 defaults，重读一遍还在
        let reread = AppSettings(defaults: defaults)
        #expect(!reread.hideFromScreenSharing)
        #expect(reread.keepPanelOpenAfterPaste)
    }

    @Test("会议共享、录屏的时候窗口才隐藏；自己截图拍得到") func windowHiddenFromScreenSharing() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100),
                              styleMask: [.titled], backing: .buffered, defer: false)
        // 测试进程里没有调过 WindowPrivacy.configure，默认按「开着的」处理
        #expect(WindowPrivacy.isHidden)
        let real = WindowPrivacy.detectCapturing
        defer { WindowPrivacy.detectCapturing = real }
        WindowPrivacy.detectCapturing = { false }
        WindowPrivacy.refresh()
        // 平时（自己截图的时候）：拍得到
        #expect(!WindowPrivacy.isConcealed)
        WindowPrivacy.apply(window)
        #expect(window.sharingType == .readOnly)
        // 屏幕上开了会议 / 录屏软件：窗口内容是空的
        WindowPrivacy.detectCapturing = { true }
        WindowPrivacy.refresh()
        #expect(WindowPrivacy.isConcealed)
        #expect(window.sharingType == .none)
        // 会议关掉之后恢复
        WindowPrivacy.detectCapturing = { false }
        WindowPrivacy.refresh()
        #expect(window.sharingType == .readOnly)
    }
}

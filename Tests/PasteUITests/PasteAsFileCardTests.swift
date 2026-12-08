import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

/// 「粘贴为文件」：在面板最前面生成一张文件卡片，由用户决定往哪儿粘
@MainActor
@Suite("面板：粘贴为文件") struct PasteAsFileCardTests {
    private func makeViewModel() -> (viewModel: PanelViewModel, repository: HistoryRepository, dir: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteFileCard-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
        let repository = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()), imageStore: imageStore, limit: 20
        )
        let service = PasteService(imageStore: imageStore)
        service.exportDirectory = dir.appendingPathComponent("Exported")
        let viewModel = PanelViewModel(
            repository: repository,
            settings: AppSettings(defaults: UserDefaults(suiteName: "pastelite.tests.\(UUID().uuidString)")!),
            registry: ModuleRegistry(), pasteService: service,
            categoryStore: CategoryStore(directory: dir), stackStore: StackStore(directory: dir)
        )
        viewModel.secretGate = { _ in false }
        return (viewModel, repository, dir)
    }

    @Test("文字卡片变成排在最前面、被选中的文件卡片；文件内容就是那段文字") func textBecomesFileCard() throws {
        let (viewModel, repository, dir) = makeViewModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let text = repository.add(ClipItem(kind: .text, text: "一段文字"))

        viewModel.pasteAsFile(text)

        let first = try #require(repository.items.first)
        #expect(first.kind == .file)
        #expect(first.id != text.id)
        #expect(first.sourceName == "PasteLite")
        let url = try #require(first.filePaths.first)
        #expect(url.hasSuffix(".txt"))
        #expect(try String(contentsOfFile: url, encoding: .utf8) == "一段文字")
        #expect(viewModel.selection == CardEntry.clip(first).id)
        #expect(viewModel.notice?.contains("文件卡片") == true)
    }

    @Test("颜色没有文件形态：提示，不生成卡片") func noFileForm() {
        let (viewModel, repository, dir) = makeViewModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let color = repository.add(ClipItem(kind: .color, text: "#FFFFFF", colorHex: "#FFFFFF"))
        viewModel.pasteAsFile(color)
        #expect(repository.items.count == 1)
        #expect(viewModel.notice?.contains("不能以文件形式粘贴") == true)
    }

    @Test("正在按类型筛选时：切回「全部」，新卡片看得见") func switchesFilter() {
        let (viewModel, repository, dir) = makeViewModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = repository.add(ClipItem(kind: .image, imageFileName: "a.png"))
        let text = repository.add(ClipItem(kind: .text, text: "hello"))
        viewModel.select(.kind(.image))
        let visibleKinds = viewModel.filteredEntries.compactMap { entry -> ClipKind? in
            if case .clip(let item) = entry { return item.kind }
            return nil
        }
        #expect(visibleKinds == [.image])

        viewModel.pasteAsFile(text)
        #expect(viewModel.filteredEntries.first.map { $0.id } == viewModel.selection)
        #expect(viewModel.selectedEntry != nil)
    }

    @Test("同名文件依次加序号，不覆盖已有的") func uniqueNames() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteUnique-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(PasteService.uniqueURL(for: "a.png", in: dir).lastPathComponent == "a.png")
        try Data().write(to: dir.appendingPathComponent("a.png"))
        #expect(PasteService.uniqueURL(for: "a.png", in: dir).lastPathComponent == "a-1.png")
    }

    @Test("保存到指定目录：有文件形态的卡片、文件还在的文件卡片可以；文件丢了的不行；Secret 先验证") func saveToDirectory() async throws {
        let (viewModel, repository, dir) = makeViewModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.png")
        try Data("png".utf8).write(to: file)
        #expect(CardEntry.clip(ClipItem(kind: .text, text: "x")).canSaveToDisk)
        #expect(CardEntry.clip(ClipItem(kind: .file, filePaths: [file.path])).canSaveToDisk)
        #expect(!CardEntry.clip(ClipItem(kind: .file, filePaths: ["/nonexistent/a.txt"])).canSaveToDisk)
        #expect(!CardEntry.clip(ClipItem(kind: .color, text: "#FFFFFF", colorHex: "#FFFFFF")).canSaveToDisk)

        var asked: [String] = []
        viewModel.onSaveToDirectory = { asked.append($0.text ?? "") }
        let text = repository.add(ClipItem(kind: .text, text: "一段文字"))
        viewModel.saveToDirectory(text)
        #expect(asked == ["一段文字"])

        // 没有文件形态：提示，不弹保存框
        let color = repository.add(ClipItem(kind: .color, text: "#FFFFFF", colorHex: "#FFFFFF"))
        viewModel.saveToDirectory(color)
        #expect(asked.count == 1)
        #expect(viewModel.notice?.contains("没有可以保存的文件") == true)
    }
}

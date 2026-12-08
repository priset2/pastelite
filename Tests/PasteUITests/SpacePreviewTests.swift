import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

/// 空格的两个身份：打字打到一半时是词间的空格，停下来之后是「预览」
@MainActor
@Suite("面板：空格预览") struct SpacePreviewTests {
    private func makeViewModel() -> (viewModel: PanelViewModel, repository: HistoryRepository, dir: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteSpace-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
        let repository = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()), imageStore: imageStore, limit: 20
        )
        let viewModel = PanelViewModel(
            repository: repository,
            settings: AppSettings(defaults: UserDefaults(suiteName: "pastelite.tests.\(UUID().uuidString)")!),
            registry: ModuleRegistry(),
            pasteService: PasteService(imageStore: imageStore),
            categoryStore: CategoryStore(directory: dir),
            stackStore: StackStore(directory: dir)
        )
        viewModel.secretGate = { _ in false }
        return (viewModel, repository, dir)
    }

    private func press(_ keyCode: UInt16, characters: String, in viewModel: PanelViewModel) -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                     context: nil, characters: characters, charactersIgnoringModifiers: characters,
                                     isARepeat: false, keyCode: keyCode)!
        return viewModel.handleKey(event)
    }

    @Test("搜索框空着：文字卡片、图片卡片按空格都进预览，再按一次出来") func emptyQuery() throws {
        let (viewModel, repository, dir) = makeViewModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let text = repository.add(ClipItem(kind: .text, text: "一段文字"))
        let image = repository.add(ClipItem(kind: .image, imageFileName: "a.png"))

        for item in [text, image] {
            viewModel.selection = CardEntry.clip(item).id
            #expect(press(49, characters: " ", in: viewModel))
            #expect(viewModel.previewEntry == CardEntry.clip(item))
            #expect(press(49, characters: " ", in: viewModel))
            #expect(viewModel.previewEntry == nil)
        }
    }

    @Test("搜过之后停下来：空格是预览") func afterSearching() {
        let (viewModel, repository, dir) = makeViewModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = repository.add(ClipItem(kind: .text, text: "一段文字"))
        viewModel.query = "一段"
        #expect(viewModel.selection == CardEntry.clip(item).id)
        #expect(!viewModel.isTyping)
        #expect(press(49, characters: " ", in: viewModel))
        #expect(viewModel.previewEntry != nil)
    }

    @Test("正在连续打字：空格留给搜索框当词间的空格") func whileTyping() {
        let (viewModel, _, dir) = makeViewModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        viewModel.query = "发票"
        viewModel.noteTyping()
        #expect(viewModel.isTyping)
        #expect(!press(49, characters: " ", in: viewModel))
        #expect(viewModel.previewEntry == nil)
    }

    @Test("带 ⌘ 的空格不是预览") func commandSpace() {
        let (viewModel, _, dir) = makeViewModel()
        defer { try? FileManager.default.removeItem(at: dir) }
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.command], timestamp: 0,
                                     windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
                                     isARepeat: false, keyCode: 49)!
        #expect(!viewModel.handleKey(event))
    }
}

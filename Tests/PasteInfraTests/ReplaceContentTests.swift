import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra

/// 同一次复制分几步写进剪贴板：后一步读到的内容替换前一张
@MainActor
@Suite("历史仓库：分步写入的内容替换") struct ReplaceContentTests {
    private func makeRepository(tombstones: Bool = false) -> (repository: HistoryRepository, dir: URL, tombstones: TombstoneStore?) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteRefine-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tombstoneStore = tombstones ? TombstoneStore(directory: dir) : nil
        let repository = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
            tombstoneStore: tombstoneStore,
            imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 50
        )
        return (repository, dir, tombstoneStore)
    }

    private let rtf = Data("rtf".utf8)
    private let html = Data("<b>x</b>".utf8)

    @Test("保留 id、复制时间和已有的标记，只换内容") func keepsIdentity() {
        let (repository, dir, _) = makeRepository()
        defer { try? FileManager.default.removeItem(at: dir) }
        var changes = 0
        repository.onChange = { changes += 1 }

        let createdAt = Date(timeIntervalSinceNow: -5)
        let first = repository.add(ClipItem(createdAt: createdAt, kind: .text, text: "合同", isPinned: true, categoryIDs: ["work"]))
        repository.replaceContent(of: first.id, with: ClipItem(kind: .richText, text: "合同", richTextData: rtf, htmlData: html,
                                                                sourceName: "Word"))

        let count = repository.items.count
        let stored = repository.items.first
        let kind = stored?.kind
        let pinned = stored?.isPinned
        let categories = stored?.categoryIDs
        let source = stored?.sourceName
        #expect(count == 1)
        #expect(stored?.id == first.id)
        #expect(stored?.createdAt == createdAt)
        #expect(kind == .richText)
        #expect(stored?.richTextData == rtf)
        #expect(stored?.htmlData == html)
        #expect(pinned == true)
        #expect(categories == ["work"])
        #expect(source == "Word")
        // 加进来一次、替换一次
        #expect(changes == 2)
    }

    @Test("内容没变就不算一次修改") func unchangedIsNoop() {
        let (repository, dir, _) = makeRepository()
        defer { try? FileManager.default.removeItem(at: dir) }
        var changes = 0
        repository.onChange = { changes += 1 }

        let item = repository.add(ClipItem(kind: .richText, text: "合同", richTextData: rtf))
        repository.replaceContent(of: item.id, with: ClipItem(kind: .richText, text: "合同", richTextData: rtf))
        #expect(repository.items == [item])
        #expect(changes == 1)
    }

    @Test("图片、PDF 没有「后半截」，不参与替换") func onlyTextKinds() {
        let (repository, dir, _) = makeRepository()
        defer { try? FileManager.default.removeItem(at: dir) }
        let text = repository.add(ClipItem(kind: .text, text: "a"))
        repository.replaceContent(of: text.id, with: ClipItem(kind: .image, imageFileName: "x.png"))
        repository.replaceContent(of: text.id, with: ClipItem(kind: .pdf, pdfFileName: "x.pdf"))
        #expect(repository.items == [text])
    }

    @Test("要替换的那张已经不在了：什么都不做") func missingTarget() {
        let (repository, dir, _) = makeRepository()
        defer { try? FileManager.default.removeItem(at: dir) }
        repository.replaceContent(of: UUID(), with: ClipItem(kind: .text, text: "orphan"))
        #expect(repository.items.isEmpty)
    }

    @Test("补全后的内容是之前删过的：撤掉它的删除记录，重启后不会被删掉") func removesTombstone() async throws {
        let (repository, dir, tombstoneStore) = makeRepository(tombstones: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let deleted = repository.add(ClipItem(kind: .richText, text: "A", richTextData: rtf))
        repository.remove(deleted)
        // 同一段文字先以纯文本的身份被重新复制，随后才补上富文本
        let plain = repository.add(ClipItem(kind: .text, text: "A"))
        repository.replaceContent(of: plain.id, with: ClipItem(kind: .richText, text: "A", richTextData: rtf))
        repository.flush()
        // 墓碑在后台队列上落盘
        try await Task.sleep(nanoseconds: 400_000_000)

        let relaunched = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
            tombstoneStore: tombstoneStore,
            imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 50
        )
        relaunched.load()
        let kinds = relaunched.items.map(\.kind)
        #expect(kinds == [.richText])
    }
}

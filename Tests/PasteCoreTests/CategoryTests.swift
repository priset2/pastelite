import Foundation
import Testing
@testable import PasteCore

@Suite("卡片分类")
struct CategoryTests {
    @Test("分类可编码解码")
    func roundTrip() throws {
        let category = ClipCategory(name: "服务器", colorHex: "#FF453A")
        let data = try JSONEncoder().encode([category])
        let decoded = try JSONDecoder().decode([ClipCategory].self, from: data)
        #expect(decoded == [category])
        #expect(decoded[0].name == "服务器")
    }

    @Test("旧历史没有分类字段时解码为空")
    func legacyDecoding() throws {
        let json = """
        [{"id":"3E7B0C4C-0000-0000-0000-000000000001",
          "createdAt":"2026-12-01T02:03:04Z","kind":"text","text":"hello",
          "filePaths":[],"isPinned":false}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let items = try decoder.decode([ClipItem].self, from: Data(json.utf8))
        #expect(items.count == 1)
        #expect(items[0].categoryList.isEmpty)
    }

    @Test("分类字段可往返")
    func categoryPersistence() throws {
        let item = ClipItem(kind: .text, text: "hi", categoryIDs: ["a", "b"])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ClipItem.self, from: encoder.encode(item))
        #expect(decoded.categoryList == ["a", "b"])
    }

    @Test("色板循环取值")
    func palette() {
        #expect(ClipCategory.colorHex(for: 0) == ClipCategory.palette[0])
        #expect(ClipCategory.colorHex(for: ClipCategory.palette.count) == ClipCategory.palette[0])
    }
}

import Foundation
import Testing
@testable import PasteCore

@Suite("文本变换与片段") struct TransformSnippetTests {
    @Test("JSON 格式化与压缩") func json() throws {
        let raw = "{\"b\":2,\"a\":1}"
        let pretty = TextTransform.jsonPretty.apply(to: raw)
        #expect(pretty.contains("\n"))
        // 只调整缩进，不改动键的先后顺序
        #expect(pretty.contains("\"b\""))
        let b = try #require(pretty.range(of: "\"b\""))
        let a = try #require(pretty.range(of: "\"a\""))
        #expect(b.lowerBound < a.lowerBound)
        let minified = TextTransform.jsonMinify.apply(to: pretty)
        #expect(minified == "{\"b\":2,\"a\":1}")
    }

    @Test("HTML 与空白处理") func html() {
        #expect(TextTransform.stripHTML.apply(to: "<b>你好</b>&amp;") == "你好&")
        #expect(TextTransform.collapseWhitespace.apply(to: "a   b\n\n\n\nc") == "a b\n\nc")
    }

    @Test("无效 JSON 原样返回") func invalidJSON() {
        #expect(TextTransform.jsonPretty.apply(to: "not json") == "not json")
    }

    @Test("片段变量展开") func snippet() {
        let item = ClipItem(kind: .text, text: "日期 {date}，剪贴板 {clipboard}，随机 {uuid}", isSnippet: true)
        let expanded = item.expandedSnippetText(clipboard: "ABC")
        #expect(expanded.contains("剪贴板 ABC"))
        #expect(!expanded.contains("{date}"))
        #expect(!expanded.contains("{uuid}"))
    }

    @Test("普通文本不展开变量") func notSnippet() {
        let item = ClipItem(kind: .text, text: "{date}")
        #expect(item.expandedSnippetText(clipboard: nil) == "{date}")
    }
}

import Foundation
import Testing
@testable import PasteCore

@Suite("片段：填空与光标") struct SnippetFormTests {
    @Test("片段里的空位按出现顺序列出，重名的只算一次") func fields() {
        let template = "亲爱的{ask:称呼}：\n关于{ask:事项}，{ask:称呼}请查收。"
        let expected: [String] = ["称呼", "事项"]
        #expect(SnippetExpander.fields(in: template) == expected)
        #expect(SnippetExpander.fields(in: "今天 {date}，单号 {uuid}").isEmpty)
    }

    @Test("填了就代入，没填的展开成空字符串") func expand() {
        let template = "你好，{ask:名字}！单号 {ask:单号}。"
        let filled = SnippetExpander.expand(template, clipboard: nil, answers: ["名字": "小明", "单号": "SF123"])
        let filledExpected = "你好，小明！单号 SF123。"
        #expect(filled == filledExpected)
        let blank = SnippetExpander.expand(template, clipboard: nil)
        let blankExpected = "你好，！单号 。"
        #expect(blank == blankExpected)
    }

    @Test("{cursor} 不出现在结果里，位置换算成字符偏移") func cursor() {
        let template = "Best regards,{cursor}\n{ask:签名}"
        let result = SnippetExpander.expandWithCursor(template, clipboard: nil, answers: ["签名": "Amy"])
        let expected = "Best regards,\nAmy"
        #expect(result.text == expected)
        #expect(result.cursorOffset == 13)
        // 没有 {cursor} 时偏移为 nil，文本照常展开
        let plain = SnippetExpander.expandWithCursor("no marker {date:yyyy}", clipboard: nil)
        #expect(plain.cursorOffset == nil)
    }
}

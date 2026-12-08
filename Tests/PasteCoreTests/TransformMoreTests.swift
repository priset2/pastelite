import Foundation
import Testing
@testable import PasteCore

@Suite("文本变换：链接净化、行、简繁与转义") struct TransformMoreTests {
    @Test("净化链接只去掉跟踪参数，有业务含义的参数留着") func cleanURL() {
        let input = "https://example.com/page?id=7&utm_source=x&spm=1.2&fbclid=abc&keep=1"
        let expected = "https://example.com/page?id=7&keep=1"
        #expect(TextTransform.cleanURL.apply(to: input) == expected)
        let onlyTracking = "https://example.com/a?utm_medium=q"
        #expect(TextTransform.cleanURL.apply(to: onlyTracking) == "https://example.com/a")
        // 不是链接就原样返回
        let notURL = "  hello & world "
        #expect(TextTransform.cleanURL.apply(to: notURL) == notURL)
    }

    @Test("行操作保留按行的结构") func lines() {
        #expect(TextTransform.removeEmptyLines.apply(to: "a\n\n  \nb\n") == "a\nb")
        #expect(TextTransform.uniqueLines.apply(to: "a\nb\na\nc\nb") == "a\nb\nc")
        #expect(TextTransform.joinLines.apply(to: " a \n\nb\n") == "a b")
        #expect(TextTransform.sortLines.apply(to: "b\na\nc") == "a\nb\nc")
    }

    @Test("短横线、词首大写、简繁与全半角") func casing() {
        #expect(TextTransform.kebabCase.apply(to: "hello world again") == "hello-world-again")
        #expect(TextTransform.titleCase.apply(to: "hello world") == "Hello World")
        let simplified = TextTransform.toSimplified.apply(to: "發票與合同")
        #expect(simplified == "发票与合同")
        #expect(TextTransform.toTraditional.apply(to: "发票") == "發票")
        let half = TextTransform.toHalfWidth.apply(to: "ＡＢＣ１２３！")
        #expect(half == "ABC123!")
    }

    @Test("HTML 实体与 Shell 转义") func escaping() {
        let escaped = TextTransform.htmlEscape.apply(to: "a<b & \"c\"")
        #expect(escaped == "a&lt;b &amp; &quot;c&quot;")
        let unescaped = TextTransform.htmlUnescape.apply(to: "a&lt;b &amp; &#39;x&#39; &#x41; &nope;")
        #expect(unescaped == "a<b & 'x' A &nope;")
        let quoted = TextTransform.shellQuote.apply(to: "it's")
        let shellExpected = "'it'\\''s'"
        #expect(quoted == shellExpected)
    }

    @Test("MD5 与 SHA-256 摘要") func hashes() {
        let md5 = TextTransform.md5.apply(to: "abc")
        let sha = TextTransform.sha256.apply(to: "abc")
        #expect(md5 == "900150983cd24fb0d6963f7d28e17f72")
        #expect(sha == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    @Test("每个变换都在菜单里有分组和标题") func menuCoversAll() {
        for transform in TextTransform.allCases {
            #expect(!transform.title.isEmpty)
            #expect(TextTransform.grouped.contains(transform))
        }
    }
}

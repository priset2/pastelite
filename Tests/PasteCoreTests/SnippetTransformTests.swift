import Foundation
import Testing
@testable import PasteCore

@Suite("片段变量") struct SnippetExpanderTests {
    /// 固定的「现在」和时区，结果不随运行机器的时区变化
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    /// 2026-12-07（星期一）09:05:03
    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 9, minute: 5, second: 3))!
    }

    private func expand(_ template: String, clipboard: String? = nil) -> String {
        SnippetExpander.expand(template, clipboard: clipboard, now: now, calendar: calendar)
    }

    @Test("默认的日期、时间、日期时间") func defaults() {
        #expect(expand("{date} {time} {datetime}") == "2026-12-07 09:05 2026-12-07 09:05")
    }

    @Test("天数偏移，跨月也能算对") func offsets() {
        #expect(expand("{date+7}|{date-7}|{datetime+1}|{date-31}") == "2026-12-14|2026-11-30|2026-12-08 09:05|2026-11-06")
    }

    @Test("自定义格式按字面输出") func customFormat() {
        #expect(expand("{date:MM/dd}") == "12/07")
        #expect(expand("{date+7:yyyy年M月d日}") == "2026年12月14日")
        #expect(expand("{time:H:mm}") == "9:05")
        #expect(expand("{date:yyyy-MM-dd}T{time}:{second}") == "2026-12-07T09:05:03")
    }

    @Test("单个分量与星期") func components() {
        #expect(expand("{year} {month} {day} {hour} {minute} {second}") == "2026 12 07 09 05 03")
        #expect(expand("{weekday}") == "星期一")
    }

    @Test("剪贴板变量") func clipboard() {
        #expect(expand("前 {clipboard} 后", clipboard: "ABC") == "前 ABC 后")
        #expect(expand("前 {clipboard} 后") == "前  后")
    }

    @Test("UUID 的三种写法") func uuid() {
        let raw = expand("{uuid}")
        #expect(UUID(uuidString: raw) != nil)
        let lower = expand("{uuid:lower}")
        #expect(UUID(uuidString: lower) != nil && lower == lower.lowercased())
        let hex = expand("{uuid:hex}")
        #expect(hex.count == 32 && hex == hex.lowercased() && !hex.contains("-"))
    }

    @Test("认不出的变量、写错的偏移原样保留") func unknown() {
        #expect(expand("{nope} {} {date+x} {date-}") == "{nope} {} {date+x} {date-}")
    }

    @Test("同一段文字里变量和普通内容混排") func mixed() {
        #expect(expand("周报 {date}，截止 {date+3}。", clipboard: nil) == "周报 2026-12-07，截止 2026-12-10。")
    }
}

@Suite("保序 JSON") struct OrderedJSONTests {
    @Test("格式化保留键的先后，压缩能还原") func prettyKeepsOrder() {
        let raw = #"{"z":1,"a":2,"name":"x","nested":{"y":[true,null,"s"],"b":{}}}"#
        let pretty = TextTransform.jsonPretty.apply(to: raw)
        #expect(pretty == """
        {
          "z": 1,
          "a": 2,
          "name": "x",
          "nested": {
            "y": [
              true,
              null,
              "s"
            ],
            "b": {}
          }
        }
        """)
        #expect(TextTransform.jsonMinify.apply(to: pretty) == raw)
    }

    @Test("数字写法不变：小数、指数、超出 64 位的大整数") func numbers() {
        let raw = #"{"a":1.0,"b":1e5,"c":12345678901234567890,"d":-0.50,"e":0,"f":-12.5E-3}"#
        #expect(TextTransform.jsonMinify.apply(to: raw) == raw)
    }

    @Test("转义：换行、引号、中文、代理对、控制字符、斜杠") func escapes() {
        let raw = #"{"s":"line1\nline2 \"q\" 中文 \uD83D\uDE00 \u0001 \/ \t\\"}"#
        let minified = TextTransform.jsonMinify.apply(to: raw)
        #expect(minified == #"{"s":"line1\nline2 \"q\" 中文 😀 \u0001 / \t\\"}"#)
    }

    @Test("去掉多余空白") func whitespace() {
        let raw = " { \"a\" : [ 1 , 2 ] , \"b\" : { } , \"c\" : [ ] } \n\t "
        #expect(TextTransform.jsonMinify.apply(to: raw) == #"{"a":[1,2],"b":{},"c":[]}"#)
    }

    @Test("顶层是数组或标量") func topLevel() {
        #expect(TextTransform.jsonMinify.apply(to: " [ 1 , 2 ] ") == "[1,2]")
        #expect(TextTransform.jsonMinify.apply(to: " 42 ") == "42")
        #expect(TextTransform.jsonPretty.apply(to: "\"hi\"") == "\"hi\"")
    }

    @Test("不合法的 JSON 原样返回") func invalid() {
        let bad = ["{a:1}", "{\"a\":1,}", "[1,2", "{\"a\":01}", "tru", "\"unterminated",
                   "{\"a\":1}x", "[1 2]", "{'a':1}", "{\"a\":1e}", "{\"a\":\"\\x\"}", "007", "+1", "1.", ""]
        for input in bad {
            #expect(TextTransform.jsonPretty.apply(to: input) == input, "输入：\(input)")
            #expect(TextTransform.jsonMinify.apply(to: input) == input, "输入：\(input)")
        }
    }

    @Test("超深嵌套原样返回，不会把栈打爆") func tooDeep() {
        let deep = String(repeating: "[", count: 2000) + String(repeating: "]", count: 2000)
        #expect(TextTransform.jsonPretty.apply(to: deep) == deep)
        let okay = String(repeating: "[", count: 300) + String(repeating: "]", count: 300)
        #expect(TextTransform.jsonMinify.apply(to: okay) == okay)
    }

    @Test("重复的键、单独的代理项都不丢内容") func oddities() {
        #expect(TextTransform.jsonMinify.apply(to: #"{"a":1,"a":2}"#) == #"{"a":1,"a":2}"#)
        // 单独的代理项不是合法字符，换成替换符号，而不是让整段解析失败
        #expect(TextTransform.jsonMinify.apply(to: #"{"s":"\uD83D"}"#) == "{\"s\":\"\u{FFFD}\"}")
    }
}

@Suite("文本变换扩展") struct TextTransformExtraTests {
    @Test("去掉不可见字符") func stripInvisible() {
        #expect(TextTransform.stripInvisible.apply(to: "a\u{200B}b\u{FEFF}c\u{00AD}d\u{200D}e") == "abcde")
    }

    @Test("驼峰与下划线，逐行处理") func recase() {
        #expect(TextTransform.camelCase.apply(to: "hello world\nHTTP server") == "helloWorld\nhttpServer")
        #expect(TextTransform.camelCase.apply(to: "foo_bar-baz") == "fooBarBaz")
        #expect(TextTransform.snakeCase.apply(to: "Hello World") == "hello_world")
        // 空格、横线、下划线都算词的边界
        #expect(TextTransform.snakeCase.apply(to: "HTTPServer v2Beta") == "http_server_v2_beta")
        // 没有分隔符的一行原样变小写 / 保持
        #expect(TextTransform.snakeCase.apply(to: "你好") == "你好")
    }

    @Test("JSON 字符串转义与还原") func jsonStrings() {
        let escaped = TextTransform.jsonEscapeString.apply(to: "a\"b\nc 中文")
        #expect(escaped == "\"a\\\"b\\nc 中文\"")
        #expect(TextTransform.jsonUnescapeString.apply(to: escaped) == "a\"b\nc 中文")
        // 不是合法的 JSON 字符串就原样返回
        #expect(TextTransform.jsonUnescapeString.apply(to: "a\"b") == "a\"b")
    }

    @Test("URL 编码与解码") func url() {
        let encoded = TextTransform.urlEncode.apply(to: "a b&c=1/中")
        #expect(encoded == "a%20b%26c%3D1%2F%E4%B8%AD")
        #expect(TextTransform.urlDecode.apply(to: encoded) == "a b&c=1/中")
        // 不完整的转义原样返回
        #expect(TextTransform.urlDecode.apply(to: "100%") == "100%")
    }

    @Test("Base64 编解码，解码时忽略换行") func base64() {
        let encoded = TextTransform.base64Encode.apply(to: "你好 world")
        let wrapped = String(encoded.prefix(4)) + "\n" + String(encoded.dropFirst(4))
        #expect(TextTransform.base64Decode.apply(to: wrapped) == "你好 world")
        #expect(TextTransform.base64Decode.apply(to: "不是 base64 !!") == "不是 base64 !!")
    }

    @Test("时间戳转日期：秒与毫秒结果一致，位数不对的原样返回") func timestamp() {
        let fromSeconds = TextTransform.timestampToDate.apply(to: " 1700000000 ")
        #expect(fromSeconds == TextTransform.timestampToDate.apply(to: "1700000000000"))
        #expect(fromSeconds.hasPrefix("2023-11-"))
        #expect(fromSeconds.count == "yyyy-MM-dd HH:mm:ss".count)
        let notTimestamps = ["12345", "17000000001", "17000000000", "abc", ""]
        for input in notTimestamps {
            #expect(TextTransform.timestampToDate.apply(to: input) == input, "输入：\(input)")
        }
    }

    @Test("分组覆盖全部变换，同组相邻") func grouped() {
        #expect(TextTransform.grouped.count == TextTransform.allCases.count)
        #expect(Set(TextTransform.grouped) == Set(TextTransform.allCases))
        let expected = TextTransform.Group.allCases.flatMap { group in
            TextTransform.allCases.filter { $0.group == group }.map(\.group)
        }
        #expect(TextTransform.grouped.map(\.group) == expected)
    }
}

@Suite("多词搜索") struct SearchTermsTests {
    @Test("多个词都要命中，顺序不限") func allTerms() {
        let item = ClipItem(kind: .text, text: "2026年发票 抬头")
        #expect(ClipSearchQuery.parse("发票 2026").matches(item))
        #expect(ClipSearchQuery.parse("抬头 发票 2026").matches(item))
        #expect(!ClipSearchQuery.parse("发票 合同").matches(item))
    }

    @Test("引号里的词组按整体匹配") func phrases() {
        let item = ClipItem(kind: .text, text: "say hello world today")
        #expect(ClipSearchQuery.parse("\"hello world\"").matches(item))
        #expect(!ClipSearchQuery.parse("\"hello today\"").matches(item))
        // 中文引号也一样
        #expect(ClipSearchQuery.parse("“hello world”").matches(item))
    }

    @Test("和操作符组合时，自由文本仍然逐词匹配") func withOperators() {
        let query = ClipSearchQuery.parse("kind:text 豆包 发票")
        #expect(query.text == "豆包 发票")
        #expect(query.matches(ClipItem(kind: .text, text: "豆包给的发票", sourceName: "豆包")))
        #expect(!query.matches(ClipItem(kind: .text, text: "豆包的合同", sourceName: "豆包")))
        #expect(!query.matches(ClipItem(kind: .link, text: "https://x/?q=豆包发票", urlString: "https://x/?q=豆包发票")))
    }

    @Test("Secret 正文不参与多词匹配") func secretStaysHidden() {
        let secret = ClipItem(kind: .text, text: "银行卡密码 123456", isSecret: true)
        #expect(!ClipSearchQuery.parse("银行卡 123456").matches(secret))
    }

    @Test("动作卡片也按多词匹配") func actions() {
        #expect(ClipSearchQuery.parse("音量 65").matchesAction(searchableText: "音量 65%"))
        #expect(!ClipSearchQuery.parse("音量 30").matchesAction(searchableText: "音量 65%"))
    }
}

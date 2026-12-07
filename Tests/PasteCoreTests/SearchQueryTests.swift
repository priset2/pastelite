import Foundation
import Testing
@testable import PasteCore

@Suite("搜索操作符") struct SearchQueryTests {
    private func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    private func date(_ string: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: string)!
    }

    @Test("kind 与应用组合筛选") func kindAndApp() {
        let query = ClipSearchQuery.parse("kind:image app:豆包 发票")
        let item = ClipItem(kind: .image, imageFileName: "a.png", sourceName: "豆包", ocrText: "发票 抬头")
        #expect(query.matches(item))
        #expect(!query.matches(ClipItem(kind: .text, text: "发票", sourceName: "豆包")))
        #expect(!query.matches(ClipItem(kind: .image, imageFileName: "b.png", sourceName: "访达", ocrText: "发票")))
    }

    @Test("日期区间") func dates() {
        let now = date("2026-12-07 12:00")
        let query = ClipSearchQuery.parse("after:2026-12-01 before:2026-12-05", now: now, calendar: calendar())
        #expect(query.matches(ClipItem(createdAt: date("2026-12-03 09:00"), kind: .text, text: "x")))
        #expect(!query.matches(ClipItem(createdAt: date("2026-11-30 09:00"), kind: .text, text: "x")))
        #expect(!query.matches(ClipItem(createdAt: date("2026-12-06 09:00"), kind: .text, text: "x")))
    }

    @Test("置顶与片段") func flags() {
        let pinned = ClipItem(kind: .text, text: "x", isPinned: true)
        #expect(ClipSearchQuery.parse("pinned:1").matches(pinned))
        #expect(!ClipSearchQuery.parse("pinned:1").matches(ClipItem(kind: .text, text: "x")))
        let snippet = ClipItem(kind: .text, text: "{date}", isSnippet: true)
        #expect(ClipSearchQuery.parse("snippet:1").matches(snippet))
    }

    @Test("未知操作符按普通文本处理") func unknown() {
        let query = ClipSearchQuery.parse("foo:bar")
        #expect(query.text == "foo:bar")
        #expect(query.matches(ClipItem(kind: .text, text: "xx foo:bar xx")))
    }

    @Test("OCR 文本参与搜索；Secret 不泄漏正文") func ocrAndSecret() {
        let image = ClipItem(kind: .image, imageFileName: "a.png", ocrText: "会议纪要")
        #expect(ClipSearchQuery.parse("会议").matches(image))
        let secret = ClipItem(kind: .text, text: "银行卡密码", isSecret: true)
        #expect(!ClipSearchQuery.parse("银行卡").matches(secret))
    }
}

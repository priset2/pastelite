import Foundation
import Testing
@testable import PasteCore

@Suite("类型分类器") struct ClipKindClassifierTests {
    @Test("HTTP URL 识别为链接") func plainHTTPURLIsLink() {
        #expect(ClipKindClassifier.classify("https://github.com/huami-dev/GestaltX") == .link)
    }

    @Test("带查询串和锚点的 URL") func urlWithQuery() {
        #expect(ClipKindClassifier.classify("http://example.com/path?a=1&b=2#top") == .link)
    }

    @Test("首尾空白不影响识别") func surroundingWhitespace() {
        #expect(ClipKindClassifier.classify("  https://example.com\n") == .link)
    }

    @Test("夹在文字中的 URL 不算链接") func textWithSpaces() {
        #expect(ClipKindClassifier.classify("hello https://example.com world") == .text)
    }

    @Test("两个 URL 不算链接") func twoURLs() {
        #expect(ClipKindClassifier.classify("https://a.com https://b.com") == .text)
    }

    @Test("裸域名算文本") func bareDomain() {
        #expect(ClipKindClassifier.classify("www.github.com") == .text)
        #expect(ClipKindClassifier.classify("github.com/huami-dev") == .text)
    }

    @Test("ftp 算链接，mailto 不算") func otherSchemes() {
        #expect(ClipKindClassifier.classify("ftp://files.example.com") == .link)
        #expect(ClipKindClassifier.classify("mailto:a@b.com") == .text)
    }

    @Test("空白内容算文本") func empty() {
        #expect(ClipKindClassifier.classify("") == .text)
        #expect(ClipKindClassifier.classify("   \n") == .text)
    }
}

@Suite("条目展示文本") struct ClipItemDisplayTests {
    @Test("文本页脚显示字数") func textFooter() {
        let item = ClipItem(kind: .text, text: "huami-dev / GestaltX")
        #expect(item.headline == "文本")
        #expect(item.footer == "20 个字符")
        #expect(item.body == "huami-dev / GestaltX")
    }

    @Test("图片页脚显示像素尺寸") func imageFooter() {
        let item = ClipItem(kind: .image, imageFileName: "a.png", imageWidth: 484, imageHeight: 481)
        #expect(item.headline == "图片")
        #expect(item.footer == "484 × 481")
    }

    @Test("单个文件的标题与目录") func singleFile() {
        let item = ClipItem(kind: .file, filePaths: ["/Users/me/Pictures/Photos Library.photoslibrary"])
        #expect(item.headline == "1 个文件")
        #expect(item.body == "Photos Library.photoslibrary")
        #expect(item.footer == "/Users/me/Pictures")
    }

    @Test("多个文件的标题") func multipleFiles() {
        let item = ClipItem(kind: .file, filePaths: ["/a/x.png", "/a/y.png"])
        #expect(item.headline == "2 个文件")
        #expect(item.body == "x.png\ny.png")
    }

    @Test("链接页脚显示主机名") func linkFooter() {
        let item = ClipItem(kind: .link, urlString: "https://example.com/x")
        #expect(item.footer == "example.com")
    }

    @Test("指纹与 ID 无关") func fingerprint() {
        let a = ClipItem(kind: .text, text: "abc")
        let b = ClipItem(kind: .text, text: "abc")
        #expect(a.fingerprint == b.fingerprint)
        #expect(ClipItem(kind: .text, text: "abd").fingerprint != a.fingerprint)
    }
}

@Suite("历史策略") struct HistoryPolicyTests {
    @Test("新条目置顶") func newestFirst() {
        let policy = HistoryPolicy(limit: 10)
        let a = ClipItem(kind: .text, text: "a")
        let b = ClipItem(kind: .text, text: "b")
        #expect(policy.insert(b, into: [a]).map(\.text) == ["b", "a"])
    }

    @Test("插入时移除旧的重复项") func dedup() {
        let policy = HistoryPolicy(limit: 10)
        let a = ClipItem(kind: .text, text: "a")
        let b = ClipItem(kind: .text, text: "b")
        let a2 = ClipItem(kind: .text, text: "a")
        #expect(policy.insert(a2, into: [b, a]).map(\.id) == [a2.id, b.id])
    }

    @Test("淘汰只针对非置顶项") func trimKeepsPinned() {
        let policy = HistoryPolicy(limit: 3)
        let pinnedOld = ClipItem(kind: .text, text: "pinned-old", isPinned: true)
        let items = (1...5).map { ClipItem(kind: .text, text: "t\($0)") } + [pinnedOld]
        let result = policy.trim(items)
        #expect(result.count == 3)
        #expect(result.map(\.text) == ["t1", "t2", "pinned-old"])
    }

    @Test("插入后自动裁剪到限额") func insertTrims() {
        let policy = HistoryPolicy(limit: 2)
        var items: [ClipItem] = []
        for t in ["a", "b", "c"] {
            items = policy.insert(ClipItem(kind: .text, text: t), into: items)
        }
        #expect(items.map(\.text) == ["c", "b"])
    }
}

@Suite("相对时间") struct RelativeTimeTests {
    private let calendar = Calendar(identifier: .gregorian)
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func ago(_ seconds: TimeInterval) -> Date { now.addingTimeInterval(-seconds) }

    @Test("一分钟内显示刚刚") func justNow() {
        #expect(RelativeTime.string(from: ago(5), now: now, calendar: calendar) == "刚刚")
    }

    @Test("38 分钟前") func minutesAgo() {
        #expect(RelativeTime.string(from: ago(38 * 60), now: now, calendar: calendar) == "38 分钟前")
    }

    @Test("同一天显示小时") func hoursAgoSameDay() {
        let sameDay = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: now)!
        #expect(RelativeTime.string(from: sameDay, now: sameDay.addingTimeInterval(3 * 3600 + 60), calendar: calendar) == "3 小时前")
    }

    @Test("昨天带时刻") func yesterday() {
        let d = calendar.date(byAdding: .day, value: -1, to: now)!.addingTimeInterval(-3600)
        #expect(RelativeTime.string(from: d, now: now, calendar: calendar).hasPrefix("昨天 "))
    }

    @Test("更早显示月日") func older() {
        let d = calendar.date(byAdding: .day, value: -10, to: now)!
        let result = RelativeTime.string(from: d, now: now, calendar: calendar)
        #expect(!result.contains("昨天"))
        #expect(result.contains("月") && result.contains("日"))
    }
}

@Suite("序列化") struct CodableRoundTripTests {
    @Test("ClipItem JSON 往返一致") func roundTrip() throws {
        let item = ClipItem(
            kind: .image, imageFileName: "x.png", imageWidth: 10, imageHeight: 20,
            contentDigest: "abc", sourceBundleID: "com.google.Chrome", sourceName: "Google Chrome",
            isPinned: true
        )
        let data = try JSONEncoder().encode([item])
        let decoded = try JSONDecoder().decode([ClipItem].self, from: data)
        #expect(decoded == [item])
        #expect(decoded[0].kind == .image)
    }
}

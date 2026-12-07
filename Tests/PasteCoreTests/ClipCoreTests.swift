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

@Suite("颜色十六进制") struct ColorHexTests {
    @Test("解析与格式化互逆") func roundTrip() {
        let rgb = ColorHex.parse("#FF8800")!
        #expect(abs(rgb.red - 1) < 0.001 && abs(rgb.green - 136.0 / 255) < 0.001 && rgb.blue == 0)
        #expect(ColorHex.format(red: rgb.red, green: rgb.green, blue: rgb.blue) == "#FF8800")
    }

    @Test("非法输入返回 nil") func invalid() {
        #expect(ColorHex.parse("#12345") == nil)
        #expect(ColorHex.parse("zzzzzz") == nil)
    }
}

@Suite("多设备合并") struct SyncMergeTests {
    private func item(_ text: String, daysAgo: Int = 0, pinned: Bool = false) -> ClipItem {
        ClipItem(createdAt: Date(timeIntervalSinceNow: -Double(daysAgo) * 86400), kind: .text, text: text, isPinned: pinned)
    }

    @Test("新条目按时间合入，重复指纹去重") func mergesByFingerprint() {
        let result = SyncMerge.merge(local: [item("a", daysAgo: 1), item("b", daysAgo: 2)],
                                     remote: [item("b"), item("c", daysAgo: 3)],
                                     tombstones: [], limit: 100)
        #expect(result.added == 1)
        #expect(result.items.map(\.text) == ["a", "b", "c"])
    }

    @Test("墓碑中的条目不会回来") func respectsTombstones() {
        let tombstones: Set<String> = [TombstoneKey.compute("text:gone")]
        let result = SyncMerge.merge(local: [], remote: [item("gone")], tombstones: tombstones, limit: 100)
        #expect(result.items.isEmpty && result.added == 0)
    }

    @Test("本地已有条目保留，置顶取或") func keepsLocalAndPins() {
        let result = SyncMerge.merge(local: [item("x", daysAgo: 1)], remote: [item("x", pinned: true)],
                                     tombstones: [], limit: 100)
        #expect(result.added == 0)
        #expect(result.items.first?.isPinned == true)
    }

    @Test("置顶在前且受限额约束") func trimsToLimit() {
        let result = SyncMerge.merge(local: [item("1"), item("2"), item("p", pinned: true)],
                                     remote: [item("3"), item("4")], tombstones: [], limit: 3)
        #expect(result.items.count == 3)
        #expect(result.items.first?.text == "p")
    }

    @Test("新类型可同步，文件不可") func syncableKinds() {
        #expect(ClipKind.richText.isSyncable && ClipKind.color.isSyncable && ClipKind.pdf.isSyncable)
        #expect(!ClipKind.file.isSyncable)
    }
}

@Suite("富内容模型") struct RichItemTests {
    @Test("富文本卡片展示文本") func richDisplay() {
        let item = ClipItem(kind: .richText, text: "hi", richTextData: Data([1]), htmlData: nil)
        #expect(item.headline == "富文本" && item.body == "hi")
        #expect(item.footer.contains("保留格式"))
        #expect(item.fingerprint.hasPrefix("rich:"))
    }

    @Test("颜色与 PDF 卡片") func colorAndPDF() {
        let color = ClipItem(kind: .color, text: "#112233", colorHex: "#112233")
        #expect(color.fingerprint == "color:#112233" && color.body == "#112233")
        let pdf = ClipItem(kind: .pdf, pdfFileName: "a.pdf", pdfPageCount: 3)
        #expect(pdf.footer == "3 页" && pdf.headline == "PDF")
    }

    @Test("JSON 编解码保留格式数据") func codable() throws {
        let item = ClipItem(kind: .richText, text: "hi", richTextData: Data("rtf".utf8), htmlData: Data("<b>".utf8))
        let decoded = try JSONDecoder().decode(ClipItem.self, from: JSONEncoder().encode(item))
        #expect(decoded.richTextData == item.richTextData && decoded.htmlData == item.htmlData)
    }
}

@Suite("URL 拆分") struct URLMinerTests {
    @Test("换行分隔的纯链接列表") func newlineList() {
        let result = URLMiner.extract(from: "https://a.com/x\nhttps://b.com/y\n")
        #expect(result.urls.map(\.absoluteString) == ["https://a.com/x", "https://b.com/y"])
        #expect(result.isLinkList)
        #expect(result.residual.isEmpty)
    }

    @Test("逗号和竖线分隔也算链接列表") func punctuationList() {
        #expect(URLMiner.isLinkList("https://a.com, https://b.com"))
        #expect(URLMiner.isLinkList("https://a.com | https://b.com"))
    }

    @Test("正文里的链接不拆列表，但能取出剩余文字") func prose() {
        let result = URLMiner.extract(from: "看这个 https://a.com/x 很好")
        #expect(result.urls.count == 1)
        #expect(!result.isLinkList)
        #expect(result.residual == "看这个 很好")
    }

    @Test("重复链接只保留一次") func dedupe() {
        let result = URLMiner.extract(from: "https://a.com\nhttps://a.com")
        #expect(result.urls.count == 1)
        #expect(!result.isLinkList)
    }

    @Test("没有链接") func none() {
        let result = URLMiner.extract(from: "只是一段普通文本")
        #expect(result.urls.isEmpty)
        #expect(result.residual == "只是一段普通文本")
    }
}

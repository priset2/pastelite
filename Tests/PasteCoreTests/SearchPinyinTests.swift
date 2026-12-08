import Foundation
import Testing
@testable import PasteCore

@Suite("搜索：拼音、容错与相关度") struct SearchPinyinTests {
    private func text(_ body: String) -> ClipItem { ClipItem(kind: .text, text: body) }

    @Test("拼音索引：全拼与首字母，繁体也能转") func pinyinForm() {
        #expect(Pinyin.form(of: "豆包")?.joined == "doubao")
        #expect(Pinyin.form(of: "豆包")?.initials == "db")
        let year = Pinyin.form(of: "2026年发票")
        #expect(year?.joined == "2026nianfapiao")
        #expect(year?.initials == "2fp")
        let traditional = Pinyin.form(of: "發票")?.initials
        #expect(traditional == "fp")
        // 没有汉字就不做音译，省一次转换
        #expect(Pinyin.form(of: "hello world") == nil)
    }

    @Test("用全拼或首字母搜中文") func pinyinSearch() {
        let item = text("2026年发票已开")
        #expect(ClipSearchQuery.parse("fapiao").matches(item))
        #expect(ClipSearchQuery.parse("fp").matches(item))
        #expect(ClipSearchQuery.parse("fa piao").matches(item))
        // 原来的中文子串照常能搜到
        #expect(ClipSearchQuery.parse("发票").matches(item))
        // 一个字都对不上就搜不到
        #expect(!ClipSearchQuery.parse("zhege").matches(item))
    }

    @Test("来源应用也能用拼音筛：app:db 找到豆包") func appInitials() {
        let item = ClipItem(kind: .text, text: "hello", sourceName: "豆包")
        #expect(ClipSearchQuery.parse("app:db").matches(item))
        #expect(ClipSearchQuery.parse("app:doubao").matches(item))
        #expect(ClipSearchQuery.parse("app:豆包").matches(item))
        #expect(!ClipSearchQuery.parse("app:wx").matches(item))
    }

    @Test("打错一个字也能搜到，但分数低于精确命中；短词不容错") func typoTolerance() {
        let query = ClipSearchQuery.parse("pasw")
        let fuzzy = query.match(for: text("a pass word"))
        #expect(fuzzy != nil)
        #expect(fuzzy?.allExact == false)
        let unrelated = query.match(for: text("something unrelated here"))
        #expect(unrelated == nil)
        let exact = query.match(for: text("the pasw word"))
        let fuzzyScore = fuzzy?.score ?? 0
        let exactScore = exact?.score ?? 0
        #expect(exactScore > fuzzyScore)

        // 三个字以内的词必须完全对上，否则结果里全是噪音
        let short = ClipSearchQuery.parse("pas").match(for: text("pat"))
        #expect(short == nil)
    }

    @Test("多词查询每个词都要命中，可以各用各的方式") func mixedTerms() {
        let item = text("2026年发票 Design")
        #expect(ClipSearchQuery.parse("fapiao design").matches(item))
        #expect(!ClipSearchQuery.parse("fapiao nobody").matches(item))
    }

    @Test("命中的词在正文里有区间，可以拿来高亮；正文以外的命中不算") func highlightRanges() {
        let body = "Design pass check"
        let ranges = ClipSearchQuery.highlightRanges(in: body, terms: ["pass"])
        let highlighted = ranges.first.map { String(body[$0]) }
        #expect(ranges.count == 1)
        #expect(highlighted == "pass")

        // 容错命中也把最接近的那一处标出来
        let fuzzy = ClipSearchQuery.highlightRanges(in: "a pass word", terms: ["pasw"])
        #expect(fuzzy.first.map { String("a pass word"[$0]) } == "pass")

        // 命中在来源应用里：算命中，但正文里没有可高亮的
        let item = ClipItem(kind: .text, text: "hello", sourceName: "Notes")
        let match = ClipSearchQuery.parse("notes").match(for: item)
        #expect(match != nil)
        #expect(match?.ranges.isEmpty == true)
        #expect(ClipSearchQuery.highlightRanges(in: item.body, terms: ["notes"]).isEmpty)
    }

    @Test("索引缓存：正文没改就沿用，改了才重算") func indexCache() {
        let cache = SearchIndexCache()
        var item = text("发票")
        let first = cache.index(for: item)
        #expect(first.chars.starts(with: Array("发票")))
        #expect(first.bodyLength == 2)
        // 只是粘贴次数变了，索引还是原来那份内容
        item.useCount = 3
        #expect(cache.index(for: item).chars == first.chars)
        item.text = "合同"
        let rebuilt = cache.index(for: item)
        #expect(rebuilt.chars.starts(with: Array("合同")))
        #expect(!rebuilt.chars.starts(with: Array("发票")))
    }

    @Test("底部的字数统计不参与搜索：搜「字符」或数字不会把所有卡片翻出来") func footerNotIndexed() {
        let item = text("合同")
        #expect(item.footer == "2 个字符")
        #expect(!ClipSearchQuery.parse("字符").matches(item))
        #expect(!ClipSearchQuery.parse("3 个").matches(item))
        // 域名、所在目录这类有意义的说明照常能搜
        let file = ClipItem(kind: .file, filePaths: ["/Users/me/Pictures/a.png"])
        #expect(ClipSearchQuery.parse("Pictures").matches(file))
        // 富文本的「保留格式」也留着
        #expect(ClipSearchQuery.parse("保留格式").matches(ClipItem(kind: .richText, text: "hi")))
    }
}

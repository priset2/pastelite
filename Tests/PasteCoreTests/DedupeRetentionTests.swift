import Foundation
import Testing
@testable import PasteCore

@Suite("去重保留标记") struct DedupeMergeTests {
    @Test("重新复制 Secret 卡的内容，仍是 Secret") func keepsSecret() {
        let old = ClipItem(kind: .text, text: "hunter2", isSecret: true)
        let result = HistoryPolicy(limit: 10).insert(ClipItem(kind: .text, text: "hunter2"), into: [old])
        #expect(result.count == 1)
        #expect(result[0].secret)
        // 身份用新卡片：调用方拿到的是这次存下的那张
        #expect(result[0].id != old.id)
    }

    @Test("置顶、板块、片段标记沿用旧卡片") func keepsMarks() {
        let old = ClipItem(kind: .text, text: "报价单", isPinned: true, categoryIDs: ["work"], isSnippet: true)
        let result = HistoryPolicy(limit: 10).insert(ClipItem(kind: .text, text: "报价单"), into: [old])
        #expect(result[0].isPinned)
        #expect(result[0].categoryList == ["work"])
        #expect(result[0].snippet)
    }

    @Test("板块取并集：这次规则打的分类不丢，原来的也在") func mergesCategories() {
        let old = ClipItem(kind: .text, text: "x", categoryIDs: ["a"])
        let result = HistoryPolicy(limit: 10).insert(ClipItem(kind: .text, text: "x", categoryIDs: ["b"]), into: [old])
        #expect(result[0].categoryList == ["a", "b"])
    }

    @Test("来源与时间取新卡片，移到最前，识别文字保留") func takesNewSource() {
        let old = ClipItem(kind: .text, text: "x", sourceName: "旧应用", ocrText: "旧识别文字")
        let other = ClipItem(kind: .text, text: "y")
        let new = ClipItem(kind: .text, text: "x", sourceName: "新应用")
        let result = HistoryPolicy(limit: 10).insert(new, into: [other, old])
        #expect(result.map(\.text) == ["x", "y"])
        #expect(result[0].sourceName == "新应用")
        #expect(result[0].ocrText == "旧识别文字")
    }

    @Test("富文本按内容去重") func richText() {
        let data = Data("rtf-a".utf8)
        let old = ClipItem(kind: .richText, text: "加粗", richTextData: data)
        let new = ClipItem(kind: .richText, text: "加粗", richTextData: data)
        #expect(old.hasSameContent(as: new))
        #expect(HistoryPolicy(limit: 10).insert(new, into: [old]).count == 1)
    }

    @Test("hasSameContent 与指纹等价") func sameAsFingerprint() {
        let samePairs: [(ClipItem, ClipItem)] = [
            (ClipItem(kind: .text, text: "a"), ClipItem(kind: .text, text: "a")),
            (ClipItem(kind: .link, text: "https://a.com", urlString: "https://a.com"),
             ClipItem(kind: .link, urlString: "https://a.com")),
            (ClipItem(kind: .richText, text: "t", htmlData: Data("h".utf8)),
             ClipItem(kind: .richText, text: "别的纯文本", htmlData: Data("h".utf8))),
            (ClipItem(kind: .color, colorHex: "#FFFFFF"), ClipItem(kind: .color, colorHex: "#FFFFFF")),
            (ClipItem(kind: .image, imageFileName: "1.png", contentDigest: "d"),
             ClipItem(kind: .image, imageFileName: "2.png", contentDigest: "d")),
            (ClipItem(kind: .pdf, pdfFileName: "1.pdf", contentDigest: "d"),
             ClipItem(kind: .pdf, pdfFileName: "2.pdf", contentDigest: "d")),
            (ClipItem(kind: .file, filePaths: ["/a"]), ClipItem(kind: .file, filePaths: ["/a"])),
        ]
        for (lhs, rhs) in samePairs {
            #expect(lhs.hasSameContent(as: rhs), "\(lhs.kind)")
            #expect(lhs.fingerprint == rhs.fingerprint, "\(lhs.kind)")
        }
        let differentPairs: [(ClipItem, ClipItem)] = [
            (ClipItem(kind: .text, text: "a"), ClipItem(kind: .text, text: "b")),
            // 正文一样但类型不同，是两张不同的卡
            (ClipItem(kind: .text, text: "https://a.com"), ClipItem(kind: .link, urlString: "https://a.com")),
            (ClipItem(kind: .image, imageFileName: "1.png", contentDigest: "d1"),
             ClipItem(kind: .image, imageFileName: "2.png", contentDigest: "d2")),
            (ClipItem(kind: .file, filePaths: ["/a"]), ClipItem(kind: .file, filePaths: ["/b"])),
        ]
        for (lhs, rhs) in differentPairs {
            #expect(!lhs.hasSameContent(as: rhs), "\(lhs.kind)")
            #expect(lhs.fingerprint != rhs.fingerprint, "\(lhs.kind)")
        }
    }
}

@Suite("保留时长") struct RetentionTests {
    @Test("超过保留时长的卡片被淘汰，置顶的留下") func expiresByDays() {
        let now = Date()
        let policy = HistoryPolicy(limit: 100, retentionDays: 30)
        let old = ClipItem(createdAt: now.addingTimeInterval(-31 * 86_400), kind: .text, text: "31 天前")
        let pinned = ClipItem(createdAt: now.addingTimeInterval(-300 * 86_400), kind: .text, text: "置顶", isPinned: true)
        let fresh = ClipItem(createdAt: now.addingTimeInterval(-29 * 86_400), kind: .text, text: "29 天前")
        #expect(policy.trim([old, pinned, fresh], now: now).map(\.text) == ["置顶", "29 天前"])
        #expect(policy.isExpired(old, now: now))
        #expect(!policy.isExpired(pinned, now: now))
        #expect(!policy.isExpired(fresh, now: now))
    }

    @Test("不限时（0 天）什么都不淘汰") func unlimited() {
        let policy = HistoryPolicy(limit: 100, retentionDays: 0)
        let ancient = ClipItem(createdAt: Date(timeIntervalSince1970: 0), kind: .text, text: "很久以前")
        #expect(policy.retentionCutoff() == nil)
        #expect(policy.trim([ancient]).count == 1)
    }

    @Test("同步合并时丢掉早于保留起点的远端卡片，置顶的除外") func mergeAppliesCutoff() {
        let cutoff = Date().addingTimeInterval(-30 * 86_400)
        let ancient = ClipItem(createdAt: cutoff.addingTimeInterval(-86_400), kind: .text, text: "ancient")
        let pinned = ClipItem(createdAt: cutoff.addingTimeInterval(-86_400), kind: .text, text: "pinned", isPinned: true)
        let recent = ClipItem(createdAt: Date(), kind: .text, text: "recent")
        let result = SyncMerge.merge(local: [], remote: [ancient, pinned, recent], tombstones: [], limit: 100, cutoff: cutoff)
        #expect(result.items.map(\.text) == ["pinned", "recent"])
        #expect(result.added == 2)
    }
}

@Suite("墓碑键") struct TombstoneKeyTests {
    @Test("只存指纹的哈希：同内容同键，重复计算不变") func hashed() {
        let item = ClipItem(kind: .text, text: "被删掉的正文")
        let key = item.tombstoneKey
        #expect(key.hasPrefix("sha256:"))
        #expect(key.count == TombstoneKey.prefix.count + 64)
        #expect(!key.contains("被删掉的正文"))
        #expect(key == TombstoneKey.compute(item.fingerprint))
        #expect(TombstoneKey.compute(key) == key)
        #expect(ClipItem(kind: .text, text: "被删掉的正文").tombstoneKey == key)
        #expect(ClipItem(kind: .text, text: "另一段正文").tombstoneKey != key)
    }
}

import Foundation
import Testing
@testable import PasteCore

@Suite("粘贴次数的合并") struct UsageMergeTests {
    @Test("重新复制同样的内容，粘贴次数跟着保留") func policyKeepsCount() {
        let used = Date(timeIntervalSince1970: 1_800_000_000)
        let old = ClipItem(kind: .text, text: "a", useCount: 4, lastUsedAt: used)
        let merged = HistoryPolicy(limit: 10).insert(ClipItem(kind: .text, text: "a"), into: [old]).first
        #expect(merged?.timesUsed == 4)
        #expect(merged?.lastUsedAt == used)
    }

    @Test("同步合并取较大的次数和较晚的使用时间") func syncTakesMax() {
        let early = Date(timeIntervalSince1970: 1_800_000_000)
        let late = early.addingTimeInterval(3600)
        let local = ClipItem(kind: .text, text: "a", useCount: 2, lastUsedAt: late)
        let remote = ClipItem(kind: .text, text: "a", isPinned: true, useCount: 7, lastUsedAt: early)
        let result = SyncMerge.merge(local: [local], remote: [remote], tombstones: [], limit: 10)
        #expect(result.items.first?.timesUsed == 7)
        #expect(result.items.first?.lastUsedAt == late)
        #expect(result.items.first?.isPinned == true)
        #expect(result.added == 0)
    }
}

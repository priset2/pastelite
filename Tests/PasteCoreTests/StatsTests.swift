import Foundation
import Testing
@testable import PasteCore

private func makeCalendar() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar
}

private func date(_ calendar: Calendar, _ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
}

private func clip(_ kind: ClipKind, at when: Date, text: String? = "x",
                  source: String? = nil, categories: [String]? = nil, pinned: Bool = false) -> ClipItem {
    var item = ClipItem(id: UUID(), createdAt: when, kind: kind)
    item.text = text
    item.sourceName = source
    item.categoryIDs = categories
    item.isPinned = pinned
    return item
}

@Suite("使用统计") struct UsageStatsTests {
    @Test("总量、今日与近 7 天按自然日切分") func totals() {
        let cal = makeCalendar()
        let now = date(cal, 2026, 12, 4, 15)
        let items = [
            clip(.text, at: date(cal, 2026, 12, 4, 9)),
            clip(.link, at: date(cal, 2026, 12, 4, 1)),
            clip(.text, at: date(cal, 2026, 12, 1, 20)),
            clip(.text, at: date(cal, 2026, 11, 10, 20)),
            clip(.image, at: date(cal, 2026, 12, 4, 10))
        ]
        let stats = UsageStats.compute(items: items, actionCards: [], now: now, calendar: cal)
        #expect(stats.total == 5)
        #expect(stats.today == 3)
        #expect(stats.last7Days == 4)   // 12/1 也算在最近 7 天内
        #expect(stats.kinds.contains { $0.kind == .text && $0.count == 3 })
        #expect(stats.kindTotal == 5)
    }

    @Test("来源按次数排序，空来源归入未知") func sources() {
        let cal = makeCalendar()
        let now = date(cal, 2026, 12, 4)
        let items = [
            clip(.text, at: now, source: "Xcode"),
            clip(.text, at: now, source: "Xcode"),
            clip(.text, at: now, source: "Chrome"),
            clip(.text, at: now, source: nil)
        ]
        let stats = UsageStats.compute(items: items, actionCards: [], now: now, calendar: cal)
        #expect(stats.sources.first?.name == "Xcode")
        #expect(stats.sources.first?.count == 2)
        #expect(stats.sources.contains { $0.name == "未知来源" })
    }

    @Test("分类只统计已命名的 id") func categories() {
        let cal = makeCalendar()
        let now = date(cal, 2026, 12, 4)
        let items = [
            clip(.text, at: now, categories: ["work"]),
            clip(.text, at: now, categories: ["work", "ghost"])
        ]
        let stats = UsageStats.compute(items: items, actionCards: [],
                                       categoryNames: ["work": "工作"], now: now, calendar: cal)
        #expect(stats.categories.count == 1)
        #expect(stats.categories.first?.name == "工作")
        #expect(stats.categories.first?.count == 2)
    }

    @Test("动作卡片按 definitionID 汇总并使用标题") func actions() {
        let cal = makeCalendar()
        let now = date(cal, 2026, 12, 4)
        let cards = [
            ActionCard(createdAt: now, instance: ActionInstance(definitionID: "system.volume", value: 40)),
            ActionCard(createdAt: now, instance: ActionInstance(definitionID: "system.volume", value: 20)),
            ActionCard(createdAt: now, instance: ActionInstance(definitionID: "system.darkMode"))
        ]
        let stats = UsageStats.compute(items: [], actionCards: cards,
                                       actionTitles: ["system.volume": "音量"], now: now, calendar: cal)
        #expect(stats.actionCount == 3)
        #expect(stats.actions.first?.name == "音量")
        #expect(stats.actions.first?.count == 2)
    }

    @Test("每日柱与小时桶长度固定") func buckets() {
        let cal = makeCalendar()
        let now = date(cal, 2026, 12, 4, 7)
        let items = [clip(.text, at: date(cal, 2026, 12, 4, 0)),
                     clip(.text, at: date(cal, 2026, 12, 4, 23))]
        let stats = UsageStats.compute(items: items, actionCards: [], now: now, calendar: cal, dayWindow: 7)
        #expect(stats.days.count == 7)
        #expect(stats.days.last?.count == 2) // 今天
        #expect(stats.hours.count == 24)
        #expect(stats.hours[0].count == 1)
        #expect(stats.hours[23].count == 1)
        #expect(stats.busiestHour == 0 || stats.busiestHour == 23)
    }

    @Test("空数据不崩溃") func empty() {
        let stats = UsageStats.compute(items: [], actionCards: [])
        #expect(stats.total == 0)
        #expect(stats.kinds.isEmpty)
        #expect(stats.peakDayCount == 0)
        #expect(stats.busiestHour == nil)
    }

    @Test("置顶与字符数统计") func pinnedAndChars() {
        let cal = makeCalendar()
        let now = date(cal, 2026, 12, 4)
        let items = [clip(.text, at: now, text: "12345", pinned: true),
                     clip(.text, at: now, text: "123")]
        let stats = UsageStats.compute(items: items, actionCards: [], now: now, calendar: cal)
        #expect(stats.pinned == 1)
        #expect(stats.totalCharacters == 8)
    }
}

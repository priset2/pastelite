import Foundation

/// 使用统计：全部由纯函数计算，方便测试，也方便 agent 接口复用。
public struct UsageStats: Sendable, Equatable {
    public struct KindSlice: Identifiable, Sendable, Equatable {
        public var id: String { kind.rawValue }
        public let kind: ClipKind
        public let count: Int
    }

    public struct NamedSlice: Identifiable, Sendable, Equatable {
        public let id: String
        public let name: String
        public let count: Int
    }

    public struct DayBucket: Identifiable, Sendable, Equatable {
        public var id: Date { day }
        public let day: Date
        public let count: Int
    }

    public struct HourBucket: Identifiable, Sendable, Equatable {
        public var id: Int { hour }
        public let hour: Int
        public let count: Int
    }

    public let total: Int
    public let today: Int
    public let last7Days: Int
    public let pinned: Int
    public let actionCount: Int
    public let totalCharacters: Int
    public let images: Int

    public let kinds: [KindSlice]
    public let sources: [NamedSlice]
    public let categories: [NamedSlice]
    public let actions: [NamedSlice]
    public let days: [DayBucket]
    public let hours: [HourBucket]

    public var busiestHour: Int? {
        hours.max { $0.count < $1.count }.flatMap { $0.count > 0 ? $0.hour : nil }
    }

    public var peakDayCount: Int { days.map(\.count).max() ?? 0 }
    public var kindTotal: Int { kinds.reduce(0) { $0 + $1.count } }

    /// - Parameters:
    ///   - categoryNames: 分类 id → 显示名，用于把 `categoryIDs` 翻成可读名称
    ///   - actionTitles: 动作 definitionID → 标题
    public static func compute(items: [ClipItem],
                               actionCards: [ActionCard],
                               categoryNames: [String: String] = [:],
                               actionTitles: [String: String] = [:],
                               now: Date = Date(),
                               calendar: Calendar = .current,
                               dayWindow: Int = 14) -> UsageStats {
        let startOfToday = calendar.startOfDay(for: now)
        let today = items.filter { $0.createdAt >= startOfToday }.count
        let weekStart = calendar.date(byAdding: .day, value: -6, to: startOfToday) ?? startOfToday
        let last7 = items.filter { $0.createdAt >= weekStart }.count

        let kindSlices = ClipKind.allCases.compactMap { kind -> KindSlice? in
            let count = items.filter { $0.kind == kind }.count
            return count > 0 ? KindSlice(kind: kind, count: count) : nil
        }

        // 来源应用
        var sourceCounts: [String: Int] = [:]
        for item in items {
            let name = item.sourceName?.trimmingCharacters(in: .whitespaces)
            let key = (name?.isEmpty == false) ? name! : "未知来源"
            sourceCounts[key, default: 0] += 1
        }
        let sources = sourceCounts
            .map { NamedSlice(id: $0.key, name: $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }

        // 分类：只统计已命名的分类
        var categoryCounts: [String: Int] = [:]
        for item in items {
            for id in item.categoryList where categoryNames[id] != nil {
                categoryCounts[id, default: 0] += 1
            }
        }
        let categories = categoryCounts
            .map { NamedSlice(id: $0.key, name: categoryNames[$0.key] ?? $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }

        // 动作：执行过的配置卡片
        var actionCounts: [String: Int] = [:]
        for card in actionCards {
            actionCounts[card.instance.definitionID, default: 0] += 1
        }
        let actions = actionCounts
            .map { NamedSlice(id: $0.key, name: actionTitles[$0.key] ?? $0.key, count: $0.value) }
            .sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }

        // 最近 N 天
        var days: [DayBucket] = []
        for offset in stride(from: dayWindow - 1, through: 0, by: -1) {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: startOfToday) else { continue }
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
            let count = items.filter { $0.createdAt >= day && $0.createdAt < next }.count
            days.append(DayBucket(day: day, count: count))
        }

        // 24 小时分布
        var hourCounts = [Int](repeating: 0, count: 24)
        for item in items {
            let hour = calendar.component(.hour, from: item.createdAt)
            if (0..<24).contains(hour) { hourCounts[hour] += 1 }
        }
        let hours = hourCounts.enumerated().map { HourBucket(hour: $0.offset, count: $0.element) }

        return UsageStats(
            total: items.count,
            today: today,
            last7Days: last7,
            pinned: items.filter(\.isPinned).count,
            actionCount: actionCards.count,
            totalCharacters: items.reduce(0) { $0 + ($1.text?.count ?? $1.urlString?.count ?? 0) },
            images: items.filter { $0.kind == .image || $0.kind == .pdf }.count,
            kinds: kindSlices,
            sources: sources,
            categories: categories,
            actions: actions,
            days: days,
            hours: hours
        )
    }
}

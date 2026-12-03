import Foundation

/// 历史记录的插入、去重与限额策略（纯函数，便于测试）
public struct HistoryPolicy: Sendable {
    public let limit: Int

    public init(limit: Int) {
        self.limit = max(1, limit)
    }

    /// 插入新条目：置顶；移除相同指纹的旧条目；按限额淘汰
    public func insert(_ item: ClipItem, into items: [ClipItem]) -> [ClipItem] {
        var result = items.filter { $0.fingerprint != item.fingerprint }
        result.insert(item, at: 0)
        return trim(result)
    }

    /// 从最旧的非置顶项开始淘汰，直到不超过限额
    public func trim(_ items: [ClipItem]) -> [ClipItem] {
        guard items.count > limit else { return items }
        var result = items
        while result.count > limit, let index = result.lastIndex(where: { !$0.isPinned }) {
            result.remove(at: index)
        }
        return result
    }
}

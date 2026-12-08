import Foundation

/// 多设备历史合并（纯函数，便于测试）。
/// 规则：按 `fingerprint` 去重；墓碑中的指纹不再合并回来；
/// 本地已有同指纹条目时保留本地（置顶取或）；新条目按时间插入；受本机限额与保留时长约束。
public enum SyncMerge {
    public struct Result: Equatable, Sendable {
        public var items: [ClipItem]
        /// 新合入的条数
        public var added: Int
    }

    /// - Parameter cutoff: 本机保留时长的起点。早于它、且没有置顶的卡片不合入——
    ///   保留时长是每台设备自己的策略，所以这里只是不收，不写墓碑（墓碑会传给别的设备）。
    public static func merge(local: [ClipItem], remote: [ClipItem],
                             tombstones: Set<String>, limit: Int, cutoff: Date? = nil) -> Result {
        func kept(_ item: ClipItem) -> Bool {
            if tombstones.contains(item.tombstoneKey) { return false }
            if let cutoff, item.createdAt < cutoff, !item.isPinned { return false }
            return true
        }
        var byFingerprint: [String: ClipItem] = [:]
        var order: [String] = []
        for item in local where kept(item) {
            byFingerprint[item.fingerprint] = item
            order.append(item.fingerprint)
        }
        var added = 0
        for item in remote where kept(item) {
            let key = item.fingerprint
            if let existing = byFingerprint[key] {
                var merged = existing
                if item.isPinned { merged.isPinned = true }
                // 粘贴次数各记各的，合并时取大者：两台设备都粘过也不重复计数
                if (item.useCount ?? 0) > (merged.useCount ?? 0) { merged.useCount = item.useCount }
                if let used = item.lastUsedAt, used > (merged.lastUsedAt ?? .distantPast) { merged.lastUsedAt = used }
                byFingerprint[key] = merged
            } else {
                byFingerprint[key] = item
                order.append(key)
                added += 1
            }
        }
        let all = order.compactMap { byFingerprint[$0] }
        // 置顶在前（保持出现顺序），其余按时间倒序
        let pinned = all.filter(\.isPinned)
        let others = all.filter { !$0.isPinned }.sorted { $0.createdAt > $1.createdAt }
        let result = HistoryPolicy(limit: limit).trim(pinned + others)
        return Result(items: result, added: added)
    }
}

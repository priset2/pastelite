import Foundation

/// 多设备历史合并（纯函数，便于测试）。
/// 规则：按 `fingerprint` 去重；墓碑中的指纹不再合并回来；
/// 本地已有同指纹条目时保留本地（置顶取或）；新条目按时间插入；受本机限额约束。
public enum SyncMerge {
    public struct Result: Equatable, Sendable {
        public var items: [ClipItem]
        /// 新合入的条数
        public var added: Int
    }

    public static func merge(local: [ClipItem], remote: [ClipItem],
                             tombstones: Set<String>, limit: Int) -> Result {
        var byFingerprint: [String: ClipItem] = [:]
        var order: [String] = []
        for item in local where !tombstones.contains(item.fingerprint) {
            byFingerprint[item.fingerprint] = item
            order.append(item.fingerprint)
        }
        var added = 0
        for item in remote {
            let key = item.fingerprint
            if tombstones.contains(key) { continue }
            if let existing = byFingerprint[key] {
                var merged = existing
                if item.isPinned { merged.isPinned = true }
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

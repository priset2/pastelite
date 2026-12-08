import Foundation

/// 历史记录的插入、去重与限额策略（纯函数，便于测试）
public struct HistoryPolicy: Sendable {
    public let limit: Int
    /// 保留天数；0 表示不按时间淘汰。置顶的卡片不受影响。
    public let retentionDays: Int

    public init(limit: Int, retentionDays: Int = 0) {
        self.limit = max(1, limit)
        self.retentionDays = max(0, retentionDays)
    }

    /// 插入新条目：置顶；与已有内容相同的旧条目被它取代；按保留时长与限额淘汰。
    /// 结果的第一项就是最终存下来的条目（可能是与旧条目合并后的结果）。
    public func insert(_ item: ClipItem, into items: [ClipItem]) -> [ClipItem] {
        var result = items
        if let existing = result.first(where: { $0.hasSameContent(as: item) }) {
            result.removeAll { $0.id == existing.id }
            result.insert(Self.merging(existing, into: item), at: 0)
        } else {
            result.insert(item, at: 0)
        }
        return trim(result)
    }

    /// 从最旧的非置顶项开始淘汰，直到不超过限额；超过保留时长的非置顶项一并淘汰
    public func trim(_ items: [ClipItem], now: Date = Date()) -> [ClipItem] {
        var result = retentionDays > 0 ? items.filter { !isExpired($0, now: now) } : items
        while result.count > limit, let index = result.lastIndex(where: { !$0.isPinned }) {
            result.remove(at: index)
        }
        return result
    }

    /// 是否超过了保留时长（置顶的卡片永不超时）
    public func isExpired(_ item: ClipItem, now: Date = Date()) -> Bool {
        guard let cutoff = retentionCutoff(now: now), !item.isPinned else { return false }
        return item.createdAt < cutoff
    }

    /// 保留时长的起点；不按时间淘汰时为 nil
    public func retentionCutoff(now: Date = Date()) -> Date? {
        guard retentionDays > 0 else { return nil }
        return now.addingTimeInterval(-Double(retentionDays) * 86_400)
    }

    /// 重新复制已有内容：内容和来源取新条目，身份用新条目的 id，
    /// 但 Secret / 置顶 / 板块 / 片段这些标记是用户整理的结果，沿用旧条目。
    /// 否则再复制一次密码，Secret 卡就会变成普通卡并被同步上云；板块里的卡片也会悄悄掉出板块。
    static func merging(_ existing: ClipItem, into new: ClipItem) -> ClipItem {
        var categories = existing.categoryList
        for id in new.categoryList where !categories.contains(id) { categories.append(id) }
        let isSecret = new.secret || existing.secret
        let isSnippet = new.snippet || existing.snippet
        return ClipItem(
            id: new.id,
            createdAt: new.createdAt,
            kind: new.kind,
            text: new.text,
            urlString: new.urlString,
            imageFileName: new.imageFileName,
            imageWidth: new.imageWidth,
            imageHeight: new.imageHeight,
            richTextData: new.richTextData,
            htmlData: new.htmlData,
            colorHex: new.colorHex,
            pdfFileName: new.pdfFileName,
            pdfPageCount: new.pdfPageCount,
            filePaths: new.filePaths,
            contentDigest: new.contentDigest,
            sourceBundleID: new.sourceBundleID,
            sourceName: new.sourceName,
            isPinned: new.isPinned || existing.isPinned,
            categoryIDs: categories.isEmpty ? nil : categories,
            ocrText: new.ocrText ?? existing.ocrText,
            isSecret: isSecret ? true : nil,
            isSnippet: isSnippet ? true : nil,
            secretPayload: new.secretPayload ?? existing.secretPayload,
            useCount: new.useCount ?? existing.useCount,
            lastUsedAt: new.lastUsedAt ?? existing.lastUsedAt
        )
    }
}

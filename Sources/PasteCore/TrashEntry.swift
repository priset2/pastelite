import Foundation

/// 废纸篓里的一条：删掉的卡片和删除时间。只存在本机、不参与同步，到期自动清除。
/// Secret 卡片不进废纸篓——删除就是彻底删除，不在任何地方留下痕迹
public struct TrashEntry: Codable, Equatable, Sendable, Identifiable {
    public let item: ClipItem
    public let deletedAt: Date

    public var id: UUID { item.id }

    public init(item: ClipItem, deletedAt: Date = Date()) {
        self.item = item
        self.deletedAt = deletedAt
    }

    public func isExpired(now: Date = Date()) -> Bool {
        now.timeIntervalSince(deletedAt) >= Self.lifetime
    }

    /// 废纸篓保留多久
    public static let lifetime: TimeInterval = 30 * 86_400
    /// 废纸篓最多放多少张，超了先丢最早删掉的
    public static let capacity = 500
}

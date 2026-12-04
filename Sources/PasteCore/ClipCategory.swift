import Foundation

/// 卡片分类（类似 Paste 的「服务器 / 个人信息 / 提示词」）
public struct ClipCategory: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    /// 分类色，卡片头部与分类胶囊都用它
    public var colorHex: String
    public var createdAt: Date

    public init(id: String = UUID().uuidString, name: String, colorHex: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.createdAt = createdAt
    }

    /// 新建分类时轮换取的色板
    public static let palette: [String] = [
        "#FF453A", "#FF9F0A", "#FFD60A", "#32D74B",
        "#0A84FF", "#BF5AF2", "#FF375F", "#64D2FF",
    ]

    public static func colorHex(for index: Int) -> String {
        palette[index % palette.count]
    }
}

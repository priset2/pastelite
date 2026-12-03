import Foundation
import PasteCore

/// 删除记录（内容指纹），避免删除的条目在同步时被其它设备合并回来
public final class TombstoneStore: @unchecked Sendable {
    private let store: JSONFileStore<String>

    public init(directory: URL) {
        store = JSONFileStore(fileURL: directory.appendingPathComponent("tombstones.json"))
    }

    public func load() throws -> Set<String> { Set(try store.load()) }
    public func save(_ tombstones: Set<String>) throws {
        // 只保留最近 2000 条，避免无限增长
        try store.save(Array(tombstones.suffix(2000)))
    }
}

/// 某台设备同步到 iCloud 的历史快照
public struct SyncSnapshot: Codable, Sendable {
    public var deviceID: String
    public var deviceName: String
    public var updatedAt: Date
    public var items: [ClipItem]
    public var tombstones: [String]

    public init(deviceID: String, deviceName: String, updatedAt: Date, items: [ClipItem], tombstones: [String]) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.updatedAt = updatedAt
        self.items = items
        self.tombstones = tombstones
    }
}

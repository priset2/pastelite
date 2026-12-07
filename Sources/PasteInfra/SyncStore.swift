import Foundation
import PasteCore

/// 一条删除记录：内容指纹的哈希 + 删除时间。
/// 只存哈希是因为墓碑会落盘并同步到 iCloud，不能把删掉的原文留在那里。
public struct Tombstone: Codable, Hashable, Sendable {
    public var key: String
    public var deletedAt: Date

    public init(key: String, deletedAt: Date = Date()) {
        self.key = TombstoneKey.compute(key)
        self.deletedAt = deletedAt
    }

    /// 墓碑保留多久。只要覆盖「某台设备最长离线时间」就够了：各设备都同步到这次删除之后，
    /// 它们的快照里已经没有这张卡片，墓碑不再起作用。
    public static let lifetime: TimeInterval = 90 * 86_400
    /// 最多保留多少条，超出后先丢最旧的
    public static let capacity = 2000
}

/// 墓碑持久化（`tombstones.json`）。
/// 兼容旧格式——明文指纹的字符串数组：读到即转成哈希，下次保存后磁盘上就不再有明文。
public final class TombstoneStore: @unchecked Sendable {
    private let store: JSONFileStore<Tombstone>
    private let fileURL: URL

    public init(directory: URL) {
        fileURL = directory.appendingPathComponent("tombstones.json")
        store = JSONFileStore(fileURL: fileURL)
    }

    public func load() throws -> [Tombstone] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let current = try? decoder.decode([Tombstone].self, from: data) {
            return current
        }
        if let legacy = try? decoder.decode([String].self, from: data) {
            return legacy.map { Tombstone(key: $0) }
        }
        let backup = fileURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
        try? FileManager.default.moveItem(at: fileURL, to: backup)
        Log.storage.error("tombstones.json 解析失败，已备份到 \(backup.lastPathComponent, privacy: .public)")
        return []
    }

    public func save(_ tombstones: [Tombstone]) throws {
        try store.save(tombstones)
    }
}

/// 某台设备同步到 iCloud 的历史快照
public struct SyncSnapshot: Codable, Sendable {
    public var deviceID: String
    public var deviceName: String
    public var updatedAt: Date
    public var items: [ClipItem]
    /// 墓碑键（指纹的 SHA-256）。旧版本设备写的是明文指纹，收到后由 `TombstoneKey.compute` 归一化
    public var tombstones: [String]

    public init(deviceID: String, deviceName: String, updatedAt: Date, items: [ClipItem], tombstones: [String]) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.updatedAt = updatedAt
        self.items = items
        self.tombstones = tombstones
    }
}

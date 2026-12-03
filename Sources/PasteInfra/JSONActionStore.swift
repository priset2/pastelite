import Foundation
import PasteCore

/// 动作卡片持久化协议
public protocol ActionCardPersisting: AnyObject, Sendable {
    func load() throws -> [ActionCard]
    func save(_ cards: [ActionCard]) throws
}

/// 通用 JSON 文件存储：原子写入，损坏时备份并返回空
public final class JSONFileStore<Item: Codable>: @unchecked Sendable {
    public let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    /// 去抖保存与 flush 可能并发写同一文件，这里串行化
    private let writeLock = NSLock()

    public init(fileURL: URL) {
        self.fileURL = fileURL
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    public func load() throws -> [Item] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            return try decoder.decode([Item].self, from: Data(contentsOf: fileURL))
        } catch {
            let backup = fileURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            Log.storage.error("\(self.fileURL.lastPathComponent, privacy: .public) 解析失败，已备份: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    public func save(_ items: [Item]) throws {
        let data = try encoder.encode(items)
        writeLock.lock(); defer { writeLock.unlock() }
        try data.write(to: fileURL, options: .atomic)
    }
}

public final class JSONActionStore: ActionCardPersisting, @unchecked Sendable {
    private let store: JSONFileStore<ActionCard>

    public init(directory: URL) {
        store = JSONFileStore(fileURL: directory.appendingPathComponent("actions.json"))
    }

    public func load() throws -> [ActionCard] { try store.load() }
    public func save(_ cards: [ActionCard]) throws { try store.save(cards) }
}

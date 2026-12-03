import Foundation
import PasteCore

/// JSON 文件持久化：原子写入，损坏时自动备份并从空开始。
public final class JSONHistoryStore: HistoryPersisting, @unchecked Sendable {
    public let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let writeLock = NSLock()

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("history.json")
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    public func load() throws -> [ClipItem] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: fileURL)
            return try decoder.decode([ClipItem].self, from: data)
        } catch {
            let backup = fileURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            Log.storage.error("history.json 解析失败，已备份到 \(backup.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    public func save(_ items: [ClipItem]) throws {
        let data = try encoder.encode(items)
        writeLock.lock(); defer { writeLock.unlock() }
        try data.write(to: fileURL, options: .atomic)
    }
}

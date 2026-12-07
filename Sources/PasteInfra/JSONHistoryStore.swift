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
            var items = try decoder.decode([ClipItem].self, from: data)
            for index in items.indices where items[index].secret {
                guard let payload = items[index].secretPayload else { continue }
                if let clear = try? SecretCipher.decrypt(payload),
                   let secret = try? decoder.decode(SecretPayload.self, from: clear) {
                    items[index].text = secret.text
                    items[index].urlString = secret.urlString
                    items[index].richTextData = secret.richTextData
                    items[index].htmlData = secret.htmlData
                    items[index].filePaths = secret.filePaths ?? []
                    items[index].ocrText = secret.ocrText
                    items[index].secretPayload = nil
                }
            }
            return items
        } catch {
            let backup = fileURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            Log.storage.error("history.json 解析失败，已备份到 \(backup.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    public func save(_ items: [ClipItem]) throws {
        var stored = items
        for index in stored.indices where stored[index].secret {
            let secret = SecretPayload(
                text: stored[index].text,
                urlString: stored[index].urlString,
                richTextData: stored[index].richTextData,
                htmlData: stored[index].htmlData,
                filePaths: stored[index].filePaths,
                ocrText: stored[index].ocrText
            )
            let clear = try encoder.encode(secret)
            stored[index].secretPayload = try SecretCipher.encrypt(clear)
            stored[index].text = nil
            stored[index].urlString = nil
            stored[index].richTextData = nil
            stored[index].htmlData = nil
            stored[index].filePaths = []
            stored[index].ocrText = nil
        }
        let data = try encoder.encode(stored)
        writeLock.lock(); defer { writeLock.unlock() }
        try data.write(to: fileURL, options: .atomic)
    }
}

/// 只存在于密文里的字段；明文不落盘。
private struct SecretPayload: Codable {
    var text: String?
    var urlString: String?
    var richTextData: Data?
    var htmlData: Data?
    var filePaths: [String]?
    var ocrText: String?
}

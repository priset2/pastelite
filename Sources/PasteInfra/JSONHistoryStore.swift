import Foundation
import PasteCore

/// JSON 文件持久化：原子写入，损坏时自动备份并从空开始。
public final class JSONHistoryStore: HistoryPersisting, @unchecked Sendable {
    public let fileURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    /// 去抖保存与 flush 可能并发写同一文件，这里串行化
    private let writeLock = NSLock()
    private let cipher: SecretCiphering

    /// - Parameter cipher: Secret 卡片的加解密方式，默认用登录钥匙串里的密钥
    public init(directory: URL, cipher: SecretCiphering = KeychainSecretCipher()) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("history.json")
        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.cipher = cipher
    }

    public func load() throws -> [ClipItem] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: fileURL)
            let items = try decoder.decode([ClipItem].self, from: data)
            return items.map { item in
                // 解不开的 Secret（钥匙串换了）保留密文、正文留空，卡片本身还在
                (try? item.unsealed(using: cipher.decrypt, decoder: decoder)) ?? item
            }
        } catch {
            let backup = fileURL.appendingPathExtension("corrupt-\(Int(Date().timeIntervalSince1970))")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            Log.storage.error("history.json 解析失败，已备份到 \(backup.lastPathComponent, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    public func save(_ items: [ClipItem]) throws {
        let stored = try items.map { try $0.sealed(using: cipher.encrypt) }
        let data = try encoder.encode(stored)
        writeLock.lock(); defer { writeLock.unlock() }
        try data.write(to: fileURL, options: .atomic)
    }
}

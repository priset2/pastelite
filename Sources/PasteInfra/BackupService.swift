import Foundation
import PasteCore

/// 可导入的备份包：解压后的目录、历史、板块与图片目录。
///
/// 包里的 Secret 卡片可能是用口令加密的（`secretPayload` 非空），导入前用 `importableItems(passphrase:)` 解开。
public struct BackupPackage {
    public let items: [ClipItem]
    public let categories: [ClipCategory]
    public let rules: [AutomationRule]
    public let directory: URL

    /// 包里用口令加密的 Secret 卡片数量
    public var sealedSecretCount: Int {
        items.filter { $0.secret && $0.secretPayload != nil }.count
    }

    /// 导入完成后清理临时目录
    public func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// 真正写进历史的卡片。
    ///
    /// - 带口令：解开加密的 Secret；口令不对时整包报错，不会悄悄丢卡片。
    /// - 不带口令：加密的 Secret 被跳过，数量通过 `skippedSecrets` 告知。
    /// - 旧版本导出的明文 Secret 照常按 Secret 导入，落盘时会重新加密。
    public func importableItems(passphrase: String?) throws -> (items: [ClipItem], skippedSecrets: Int) {
        var result: [ClipItem] = []
        var skipped = 0
        let cipher = passphrase.map { BackupCipher(passphrase: $0) }
        for item in items {
            guard item.secret, item.secretPayload != nil else {
                result.append(item)
                continue
            }
            guard let cipher else {
                skipped += 1
                continue
            }
            do {
                result.append(try item.unsealed(using: cipher.open))
            } catch {
                throw BackupError.wrongPassphrase
            }
        }
        return (result, skipped)
    }
}

public enum BackupError: LocalizedError, Equatable {
    case cannotCreate
    case invalidPackage
    case wrongPassphrase
    case passphraseTooShort

    public var errorDescription: String? {
        switch self {
        case .cannotCreate: return "无法创建备份文件"
        case .invalidPackage: return "备份包损坏或格式不兼容"
        case .wrongPassphrase: return "密码不正确，无法解开备份里的 Secret 卡片"
        case .passphraseTooShort: return "备份密码至少 \(BackupCipher.minPassphraseLength) 位"
        }
    }
}

/// 备份格式：zip 包内是 backup.json + Images/。
/// 不依赖第三方库，打包/解包交给系统 ditto。
public enum BackupService {
    private struct Payload: Codable {
        var version: Int
        var exportedAt: Date
        var items: [ClipItem]
        var categories: [ClipCategory]
        var rules: [AutomationRule]
    }

    /// Secret 卡片怎么进备份
    public enum SecretPolicy: Sendable {
        /// 不放进备份
        case exclude
        /// 用口令加密后放进备份；导入时需要同一个口令
        case encrypt(passphrase: String)
    }

    public static func export(to destination: URL,
                              items: [ClipItem],
                              categories: [ClipCategory],
                              rules: [AutomationRule],
                              imagesDirectory: URL,
                              secrets: SecretPolicy = .exclude) throws {
        let fileManager = FileManager.default
        let temp = fileManager.temporaryDirectory
            .appendingPathComponent("PasteLiteBackup-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temp) }

        // Secret 卡片的正文在内存里是明文。不处理直接编码，密码就会明文躺进备份包。
        var exported: [ClipItem]
        switch secrets {
        case .exclude:
            exported = items.filter { !$0.secret }
        case .encrypt(let passphrase):
            guard passphrase.count >= BackupCipher.minPassphraseLength else { throw BackupError.passphraseTooShort }
            let cipher = BackupCipher(passphrase: passphrase)
            let salt = try BackupCipher.newSalt()
            // 只剩密文、解不出正文的 Secret 没法再加密，只能不含进备份
            exported = try items.filter { !$0.isLockedSecret }.map { item in
                guard item.secret else { return item }
                return try item.sealed { try cipher.seal($0, salt: salt) }
            }
        }

        let payload = Payload(version: 1, exportedAt: Date(), items: exported,
                              categories: categories, rules: rules)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(payload).write(to: temp.appendingPathComponent("backup.json"), options: .atomic)

        let images = temp.appendingPathComponent("Images", isDirectory: true)
        try fileManager.createDirectory(at: images, withIntermediateDirectories: true)
        for item in exported {
            for name in [item.imageFileName, item.pdfFileName].compactMap({ $0 }) {
                let source = imagesDirectory.appendingPathComponent(name)
                let target = images.appendingPathComponent(name)
                if fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: target.path) {
                    try? fileManager.copyItem(at: source, to: target)
                }
            }
        }

        try? fileManager.removeItem(at: destination)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", temp.path, destination.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw BackupError.cannotCreate }
    }

    public static func unpack(_ archive: URL) throws -> BackupPackage {
        let fileManager = FileManager.default
        let temp = fileManager.temporaryDirectory
            .appendingPathComponent("PasteLiteImport-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, temp.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? fileManager.removeItem(at: temp)
            throw BackupError.invalidPackage
        }

        let json = temp.appendingPathComponent("backup.json")
        guard let data = try? Data(contentsOf: json) else {
            try? fileManager.removeItem(at: temp)
            throw BackupError.invalidPackage
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(Payload.self, from: data) else {
            try? fileManager.removeItem(at: temp)
            throw BackupError.invalidPackage
        }
        return BackupPackage(items: payload.items, categories: payload.categories,
                             rules: payload.rules, directory: temp)
    }
}

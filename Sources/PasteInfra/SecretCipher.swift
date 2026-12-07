import CryptoKit
import Foundation
import PasteCore
import Security

/// Secret 内容的加解密。抽成协议是为了能在测试里换掉钥匙串实现。
public protocol SecretCiphering: Sendable {
    func encrypt(_ plain: Data) throws -> Data
    func decrypt(_ sealed: Data) throws -> Data
}

enum CipherError: Error {
    case keyUnavailable
    case failed
}

/// AES-GCM，密钥由调用方提供
public struct AESGCMSecretCipher: SecretCiphering {
    private let key: SymmetricKey

    public init(key: SymmetricKey = SymmetricKey(size: .bits256)) {
        self.key = key
    }

    public func encrypt(_ plain: Data) throws -> Data {
        let sealed = try AES.GCM.seal(plain, using: key)
        guard let combined = sealed.combined else { throw CipherError.failed }
        return combined
    }

    public func decrypt(_ sealed: Data) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: sealed)
        return try AES.GCM.open(box, using: key)
    }
}

/// Secret 卡片落盘加密：AES-GCM，密钥存在登录钥匙串，不写进历史文件。
public struct KeychainSecretCipher: SecretCiphering {
    private let storage: KeychainKeyStorage

    public init(service: String = "com.pastelite.app.secret", account: String = "history-key") {
        storage = KeychainKeyStorage(service: service, account: account)
    }

    public func encrypt(_ plain: Data) throws -> Data {
        try AESGCMSecretCipher(key: try storage.key()).encrypt(plain)
    }

    public func decrypt(_ sealed: Data) throws -> Data {
        try AESGCMSecretCipher(key: try storage.key()).decrypt(sealed)
    }
}

/// 钥匙串里的密钥，进程内只取一次。
///
/// 延迟到第一次加解密才碰钥匙串：没有 Secret 卡片时永远不会弹授权框，
/// 历史里全是普通卡片的时候，读写性能也不受钥匙串影响。
private final class KeychainKeyStorage: @unchecked Sendable {
    private let service: String
    private let account: String
    private let lock = NSLock()
    private var cached: SymmetricKey?
    /// 上一次取钥匙失败的时刻。失败后等一会儿再试，免得每次保存都弹一遍授权框
    private var failedAt: Date?

    /// 失败后多久允许再试
    static let retryDelay: TimeInterval = 60

    init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    func key() throws -> SymmetricKey {
        lock.lock()
        defer { lock.unlock() }
        if let cached { return cached }
        if let failedAt, Date().timeIntervalSince(failedAt) < Self.retryDelay {
            throw CipherError.keyUnavailable
        }
        do {
            let key = try Self.loadOrCreateKey(service: service, account: account)
            cached = key
            failedAt = nil
            return key
        } catch {
            failedAt = Date()
            throw error
        }
    }

    /// 取出已有的密钥；确实还没有时才新建一个。
    ///
    /// 只有「条目不存在」才允许新建。读取被拒绝、钥匙串锁着、条目损坏——这些情况下旧密钥都还在，
    /// 绝不能删掉重来：换一把新钥匙，之前所有 Secret 卡片就永远解不开了。
    private static func loadOrCreateKey(service: String, account: String) throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            // 条目在但不是一把 256 位的密钥：宁可报错，也不覆盖
            guard let data = result as? Data, data.count == 32 else { throw CipherError.keyUnavailable }
            return SymmetricKey(data: data)
        case errSecItemNotFound:
            break
        default:
            Log.storage.error("读取 Secret 密钥失败（\(status)），保留钥匙串里的现有条目")
            throw CipherError.keyUnavailable
        }

        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else {
            throw CipherError.keyUnavailable
        }
        let keyData = Data(bytes)
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: keyData,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else {
            throw CipherError.keyUnavailable
        }
        return SymmetricKey(data: keyData)
    }
}

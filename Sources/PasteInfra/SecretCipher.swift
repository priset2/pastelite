import Foundation
import CryptoKit
import Security

/// Secret 卡片落盘加密：AES-GCM，密钥存在登录钥匙串，不写进历史文件。
enum SecretCipher {
    private static let service = "com.pastelite.app.secret"
    private static let account = "history-key"

    static func encrypt(_ data: Data) throws -> Data {
        let sealed = try AES.GCM.seal(data, using: try key())
        guard let combined = sealed.combined else { throw CipherError.failed }
        return combined
    }

    static func decrypt(_ data: Data) throws -> Data {
        let box = try AES.GCM.SealedBox(combined: data)
        return try AES.GCM.open(box, using: try key())
    }

    private static func key() throws -> SymmetricKey {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess, let data = result as? Data, data.count == 32 {
            return SymmetricKey(data: data)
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
        SecItemDelete(add as CFDictionary)
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else {
            throw CipherError.keyUnavailable
        }
        return SymmetricKey(data: keyData)
    }

    enum CipherError: Error {
        case keyUnavailable
        case failed
    }
}

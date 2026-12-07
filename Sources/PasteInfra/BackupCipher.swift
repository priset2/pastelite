import CommonCrypto
import CryptoKit
import Foundation
import Security

/// 备份包里 Secret 卡片的加密：口令经 PBKDF2-HMAC-SHA256 派生出 AES-GCM 密钥。
///
/// 备份是为了换机或留存，所以不能用本机钥匙串里的密钥（另一台机器解不开），
/// 改用用户记得住的口令。同一个备份包共用一个盐，多个 Secret 卡片只做一次 PBKDF2。
public final class BackupCipher {
    public static let minPassphraseLength = 6

    /// 区分本机落盘的密文（没有 magic）：两边的密文都放在 `secretPayload` 里
    private static let magic: UInt8 = 0x50
    private static let saltLength = 16
    private static let nonceLength = 12
    private static let tagLength = 16
    private static let rounds: UInt32 = 120_000

    enum CipherError: Error {
        case invalidFormat
        case derivationFailed
        case randomUnavailable
    }

    private let passphrase: String
    private var keys: [Data: SymmetricKey] = [:]

    init(passphrase: String) {
        self.passphrase = passphrase
    }

    static func newSalt() throws -> Data {
        var salt = Data(count: saltLength)
        let status = salt.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, saltLength, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw CipherError.randomUnavailable }
        return salt
    }

    /// 密文布局：magic(1) + salt(16) + nonce(12) + 内容 + GCM tag(16)。盐同时参与认证。
    func seal(_ clear: Data, salt: Data) throws -> Data {
        let nonce = AES.GCM.Nonce()
        let sealed = try AES.GCM.seal(clear, using: try key(for: salt), nonce: nonce, authenticating: salt)
        var output = Data([Self.magic])
        output += salt
        output += Data(nonce)
        output += sealed.ciphertext
        output += sealed.tag
        return output
    }

    func open(_ sealed: Data) throws -> Data {
        let headerLength = 1 + Self.saltLength + Self.nonceLength
        guard sealed.count >= headerLength + Self.tagLength, sealed.first == Self.magic else {
            throw CipherError.invalidFormat
        }
        let salt = Data(sealed.dropFirst().prefix(Self.saltLength))
        let nonce = Data(sealed.dropFirst(1 + Self.saltLength).prefix(Self.nonceLength))
        let body = sealed.dropFirst(headerLength)
        let box = try AES.GCM.SealedBox(nonce: try AES.GCM.Nonce(data: nonce),
                                        ciphertext: Data(body.dropLast(Self.tagLength)),
                                        tag: Data(body.suffix(Self.tagLength)))
        return try AES.GCM.open(box, using: try key(for: salt), authenticating: salt)
    }

    private func key(for salt: Data) throws -> SymmetricKey {
        if let cached = keys[salt] { return cached }
        let password = Array(passphrase.utf8)
        let derived = UnsafeMutablePointer<UInt8>.allocate(capacity: 32)
        defer { derived.deallocate() }
        let status = salt.withUnsafeBytes { saltBuffer in
            password.withUnsafeBufferPointer { passwordBuffer in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    UnsafeRawPointer(passwordBuffer.baseAddress!).assumingMemoryBound(to: CChar.self),
                    password.count,
                    saltBuffer.baseAddress!, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    Self.rounds,
                    derived, 32
                )
            }
        }
        guard status == kCCSuccess else { throw CipherError.derivationFailed }
        let key = SymmetricKey(data: Data(bytes: derived, count: 32))
        keys[salt] = key
        return key
    }
}

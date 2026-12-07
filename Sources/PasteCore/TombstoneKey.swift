import CryptoKit
import Foundation

/// 墓碑键：内容指纹的 SHA-256。
///
/// 墓碑会落盘（`tombstones.json`）并随快照上传到 iCloud，所以不能存明文指纹——
/// 那等于把删掉的内容原文永久留在磁盘和云端。这里只保留哈希。
public enum TombstoneKey {
    public static let prefix = "sha256:"

    /// 指纹 → 墓碑键。已经是哈希的原样返回，方便兼容旧设备同步过来的数据。
    public static func compute(_ fingerprint: String) -> String {
        guard !fingerprint.hasPrefix(prefix) else { return fingerprint }
        let digest = SHA256.hash(data: Data(fingerprint.utf8))
        return prefix + digest.map { String(format: "%02x", $0) }.joined()
    }
}

public extension ClipItem {
    /// 这张卡片对应的墓碑键
    var tombstoneKey: String { TombstoneKey.compute(fingerprint) }
}

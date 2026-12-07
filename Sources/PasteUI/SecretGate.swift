import Foundation
import LocalAuthentication

/// Secret 卡片粘贴/复制前的本地身份验证；使用系统 Touch ID / 登录密码。
enum SecretGate {
    static func authenticate(reason: String = "验证后访问 Secret 卡片") async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return false
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                continuation.resume(returning: success)
            }
        }
    }
}

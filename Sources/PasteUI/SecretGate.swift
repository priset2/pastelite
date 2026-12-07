import Foundation
import LocalAuthentication

/// Secret 卡片使用前的本地身份验证；使用系统 Touch ID / 登录密码。
public enum SecretGate {
    /// 默认的验证入口：Touch ID / 登录密码。面板、粘贴队列默认用它，测试里替换成直接放行的实现
    public static let system: SecretAuthenticator = { reason in
        await authenticate(reason: reason)
    }

    public static func authenticate(reason: String = "验证后访问 Secret 卡片") async -> Bool {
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

/// Secret 验证入口。面板、粘贴队列都只通过它来验证；
/// 单元测试注入一个直接放行的实现，不会弹出系统的验证框。
public typealias SecretAuthenticator = @MainActor @Sendable (_ reason: String) async -> Bool

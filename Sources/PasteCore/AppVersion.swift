import Foundation

/// 版本号的唯一来源：打包成 .app 后读 Info.plist；裸跑（swift run、测试）时退回这里的默认值。
/// 发版时只改 Resources/Info.plist，这里的默认值只在两次发版之间兜底。
public enum AppVersion {
    /// 与 Resources/Info.plist 的 CFBundleShortVersionString 保持一致
    public static let fallback = "0.4.0"

    public static let current: String = {
        guard let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
              !version.isEmpty else {
            return fallback
        }
        return version
    }()
}

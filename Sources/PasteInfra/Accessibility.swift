import AppKit
import ApplicationServices
import PasteCore

/// 「辅助功能」权限：查询、发起授权、打开系统设置。
///
/// 开发版每次重新构建后二进制签名会变化，系统里旧的授权记录随之失效（界面上开关还是打开的，
/// 但 `AXIsProcessTrusted()` 返回 false）。这时把系统设置里的开关关掉再打开一次，用当前二进制重新登记即可。
public enum AccessibilityPermission {
    public static var isGranted: Bool { AXIsProcessTrusted() }

    @discardableResult
    public static func requestPrompt() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    public static func openSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}

import AppKit
import ApplicationServices
import PasteCore

/// 「辅助功能」权限：查询、发起授权、重置旧记录。
///
/// 开发版每次重新构建后二进制签名会变化，系统里旧的授权记录随之失效（界面上开关还是打开的，
/// 但 `AXIsProcessTrusted()` 返回 false）。`resetRecord()` 会清掉本应用的旧记录，
/// 再 `requestPrompt()` 用当前二进制重新登记，用户勾一次即可。
public enum AccessibilityPermission {
    public static var isGranted: Bool { AXIsProcessTrusted() }

    @discardableResult
    public static func requestPrompt() -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    public static func resetRecord() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        process.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "com.pastelite.app"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            Log.app.error("重置辅助功能记录失败：\(error.localizedDescription)")
        }
    }

    public static func openSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}

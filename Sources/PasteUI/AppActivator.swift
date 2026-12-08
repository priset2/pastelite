import AppKit

/// 把 PasteLite 调到前台。
///
/// 旧的 `NSApp.activate(ignoringOtherApps: true)` 在新系统上可能被直接忽略——而应用只要没真正活跃，
/// 窗口照样能点、能打字，却没有悬停效果、没有提示条（鼠标进入 / 移动这类事件不发给不在前台的应用）。
/// macOS 14 起的正路是「协作激活」：请当前的前台应用把前台让出来；旧系统退回原来的写法
@MainActor
public enum AppActivator {
    public static func activate() {
        if #available(macOS 14.0, *) {
            NSRunningApplication.current.activate(from: .current, options: [])
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        // 协作激活被拒（前台应用不让）时再争取一次
        DispatchQueue.main.async {
            guard !NSApp.isActive else { return }
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}

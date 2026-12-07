import AppKit

/// 窗口落屏策略：默认跟随鼠标，也可以在设置里固定到某块屏幕。
public enum ScreenTargeting {
    /// 首选屏幕：指定名称 → 鼠标所在屏 → 主屏
    public static func screen(preferredName: String?) -> NSScreen {
        if let preferredName, !preferredName.isEmpty,
           let match = NSScreen.screens.first(where: { $0.localizedName == preferredName }) {
            return match
        }
        let mouse = NSEvent.mouseLocation
        if let underMouse = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return underMouse
        }
        return NSScreen.main ?? NSScreen.screens.first!
    }

    /// 让窗口在目标屏幕居中
    public static func center(_ window: NSWindow, preferredName: String?) {
        let visible = screen(preferredName: preferredName).visibleFrame
        let size = window.frame.size
        let origin = NSPoint(x: visible.midX - size.width / 2,
                             y: visible.midY - size.height / 2 + visible.height * 0.05)
        window.setFrameOrigin(origin)
    }

    /// 贴底居中（面板）
    public static func bottomCenter(size: NSSize, preferredName: String?, bottomInset: CGFloat) -> NSRect {
        let visible = screen(preferredName: preferredName).visibleFrame
        let width = min(visible.width - 32, 1480)
        let x = min(max(visible.midX - width / 2, visible.minX + 16),
                    visible.maxX - width - 16)
        return NSRect(origin: NSPoint(x: x, y: visible.minY + bottomInset),
                      size: NSSize(width: width, height: size.height))
    }
}

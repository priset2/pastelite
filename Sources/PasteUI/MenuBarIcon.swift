import AppKit

/// 菜单栏图标：应用图标的单色版——一块剪贴板，里面三行内容。
///
/// 画成模板图，深浅菜单栏都由系统自动上色。三种状态共用同一个轮廓，只换里面的内容：
/// 正常是三行字；暂停记录是一个暂停键；勾了「不记录下一次复制」时右下角多一个点。
/// 不用 SF Symbols 里的 clipboard：那个图标谁都可能在用，一眼认不出是 PasteLite。
public enum MenuBarIcon: Equatable, Sendable {
    case normal
    /// 暂停记录中
    case paused
    /// 已勾选「不记录下一次复制」，下一次复制会被跳过
    case armed

    /// 画布大小（点）。菜单栏图标不要超过 18
    public static let size = NSSize(width: 18, height: 18)

    /// 当前该显示哪一种。暂停时不显示「不记录下一次复制」的点——那时这个开关本来就是灰的
    public static func current(paused: Bool, ignoresNextCopy: Bool) -> MenuBarIcon {
        if paused { return .paused }
        return ignoresNextCopy ? .armed : .normal
    }

    public var image: NSImage {
        let state = self
        let image = NSImage(size: Self.size, flipped: false) { _ in
            Self.draw(state)
            return true
        }
        image.isTemplate = true
        return image
    }

    // MARK: - 绘制

    private static func draw(_ state: MenuBarIcon) {
        // 板身：外轮廓减去内芯，留出一圈均匀的边
        let board = NSRect(x: 2.5, y: 1, width: 13, height: 14)
        let ring = NSBezierPath(roundedRect: board, xRadius: 3, yRadius: 3)
        ring.windingRule = .evenOdd
        ring.append(NSBezierPath(roundedRect: board.insetBy(dx: 1.6, dy: 1.6), xRadius: 1.6, yRadius: 1.6))
        NSColor.black.setFill()
        ring.fill()

        // 顶部的夹子：压在板子的上边上，和边框连成一体
        NSColor.black.setFill()
        NSBezierPath(roundedRect: NSRect(x: 6.5, y: 13, width: 5, height: 4), xRadius: 1.5, yRadius: 1.5).fill()

        switch state {
        case .normal, .armed:
            // 三行内容，宽窄不一。带圆点时右边收一点，别碰到底下的圆点
            let widths: [CGFloat] = state == .armed ? [6.4, 4.4, 5.2] : [6.8, 4.9, 6.0]
            for (index, width) in widths.enumerated() {
                bar(x: 5.6, y: 9.9 - CGFloat(index) * 2.7, width: width, height: 1.5)
            }
        case .paused:
            // 内容换成暂停键：同一个轮廓，一眼看出「现在不记」
            bar(x: 6.55, y: 4.9, width: 1.9, height: 5.6)
            bar(x: 9.55, y: 4.9, width: 1.9, height: 5.6)
        }

        if state == .armed { badge(at: NSPoint(x: 15, y: 3)) }
    }

    private static func bar(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
        NSColor.black.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height),
                     xRadius: height / 2, yRadius: height / 2).fill()
    }

    /// 右下角的圆点。和板身之间抹掉一圈，留出透明的缝，免得粘在一起
    private static func badge(at center: NSPoint) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        // 普通混合下透明色什么都盖不住，要用 .copy 把底下的像素直接换成透明
        context.setBlendMode(.copy)
        context.setFillColor(NSColor.clear.cgColor)
        context.fillEllipse(in: CGRect(x: center.x - 3.7, y: center.y - 3.7, width: 7.4, height: 7.4))
        context.setBlendMode(.normal)
        context.setFillColor(NSColor.black.cgColor)
        context.fillEllipse(in: CGRect(x: center.x - 2.6, y: center.y - 2.6, width: 5.2, height: 5.2))
        context.restoreGState()
    }
}

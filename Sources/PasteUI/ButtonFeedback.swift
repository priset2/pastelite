import SwiftUI

/// 只画内容、没有底色的按钮样式，外观和 `.plain` 一样，但按下去会缩一下、变淡，松手弹回来。
/// `.plain` 在 macOS 上没有任何按压反馈，自己画样式的按钮（图标工具、胶囊、卡片上的小按钮）都该用这个
struct PressFeedbackButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.93

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressedScale : 1)
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(Motion.quick, value: configuration.isPressed)
    }
}

extension View {
    /// 鼠标停在上面时轻轻放大、提亮，移开恢复。用在玻璃胶囊、圆形图标按钮这类本身画不出高光的按钮上
    func hoverLift(scale: CGFloat = 1.045) -> some View {
        modifier(HoverLift(scale: scale))
    }
}

private struct HoverLift: ViewModifier {
    let scale: CGFloat
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(hovering ? scale : 1)
            .brightness(hovering ? 0.07 : 0)
            .onHover { hovering = $0 }
            .animation(Motion.spring, value: hovering)
    }
}

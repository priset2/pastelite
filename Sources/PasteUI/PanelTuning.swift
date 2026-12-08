import SwiftUI

/// 面板的几个渲染开关。平时全是开着的；启动时带上 `PASTELITE_TUNING`（见 `applyLaunchArguments`）
/// 可以逐层关掉，用来定位卡顿出在哪一层
enum PanelTuning {
    /// 顶部一排小件包不包进 GlassEffectContainer
    nonisolated(unsafe) static var glassContainer = true
    /// 预览打开时的压暗、微缩
    nonisolated(unsafe) static var contentEffects = true
    /// 面板玻璃底（关掉后换成一块不透明的底）
    nonisolated(unsafe) static var glassBackground = true
    /// 窗口投影
    nonisolated(unsafe) static var windowShadow = true
    /// 鼠标移到卡片上高亮边缘
    nonisolated(unsafe) static var cardHover = true

    /// 例：`PASTELITE_TUNING=noglass,noshadow` `open build/PasteLite.app`
    static func applyLaunchArguments() {
        guard let raw = ProcessInfo.processInfo.environment["PASTELITE_TUNING"], !raw.isEmpty else { return }
        for item in raw.split(separator: ",") {
            switch item.trimmingCharacters(in: .whitespaces).lowercased() {
            case "noglass": glassContainer = false
            case "nobg": glassBackground = false
            case "noshadow": windowShadow = false
            case "nofx": contentEffects = false
            case "nohover": cardHover = false
            default: break
            }
        }
    }
}

extension View {
    /// `enabled` 为 false 时原样返回，不加修饰符
    @ViewBuilder
    func tuned(_ enabled: Bool, @ViewBuilder _ modifier: (Self) -> some View) -> some View {
        if enabled { modifier(self) } else { self }
    }
}

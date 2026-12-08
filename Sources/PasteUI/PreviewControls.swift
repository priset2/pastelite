import SwiftUI
import PasteCore

/// 预览层的统一按钮：胶囊形、细描边、悬停才提亮，避免一排系统默认按钮铺满底部。
struct PillButton: View {
    enum Kind { case primary, secondary, danger }

    let title: String
    var symbol: String?
    var kind: Kind = .secondary
    var tint: Color = .accentColor
    var isEnabled = true
    var shortcut: KeyEquivalent?
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        if let shortcut {
            control.keyboardShortcut(shortcut)
        } else {
            control
        }
    }

    private var control: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 12, weight: kind == .primary ? .semibold : .medium))
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .primary ? 13 : 10)
            .frame(height: 27)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(stroke, lineWidth: 0.8))
            .contentShape(Capsule())
        }
        .buttonStyle(PressFeedbackButtonStyle())
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .secondary: return Color.primary.opacity(0.82)
        case .danger: return .red
        }
    }

    private var fill: Color {
        switch kind {
        case .primary: return tint.opacity(hovering ? 0.86 : 1)
        case .secondary: return Color.primary.opacity(hovering ? 0.11 : 0.06)
        case .danger: return Color.red.opacity(hovering ? 0.14 : 0.07)
        }
    }

    private var stroke: Color {
        switch kind {
        case .primary: return Color.white.opacity(0.18)
        case .secondary: return Color.white.opacity(0.10)
        case .danger: return Color.red.opacity(0.18)
        }
    }
}

/// 图标工具：默认低调，悬停浮出底色，选中态用淡色块标记。
struct IconToolButton: View {
    let symbol: String
    let help: String
    var active = false
    var tint: Color = .accentColor
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(active ? tint : Color.primary.opacity(hovering ? 1 : 0.70))
                .frame(width: 29, height: 27)
                .background {
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(active ? tint.opacity(0.15)
                              : (hovering ? Color.primary.opacity(0.08) : .clear))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle())
        .help(help)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// 一组图标工具的薄玻璃底，和图片工作台的工具条保持同一语言。
struct ToolStrip<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        HStack(spacing: 2) { content }
            .padding(.horizontal, 3)
            .padding(.vertical, 2)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8))
    }
}

import SwiftUI
import PasteCore

/// 功能卡片的正面（亮度和音量这类）。照系统「控制中心」的做法：
/// 带进度的表盘（读数在环里）、粗轨道加白圆钮的滑条、大的开关、分段式的选项。
/// 选中的时候滑条可以直接拖，方向键也能调，改一下系统那头就生效
struct ActionCardFace: View {
    let definition: ActionDefinition
    /// 系统现在的读数；还没读到的时候用默认值
    let state: ActionValue?
    let isSelected: Bool
    let accent: Color
    /// 拖滑条：0 是最小，1 是最大
    var onSlide: ((Double) -> Void)? = nil

    private var parameter: ActionParameter? { definition.parameter }
    private var value: ActionValue? { state ?? parameter?.defaultValue }
    private var number: Double { parameter?.normalize(value).numberValue ?? parameter?.numberDefault ?? 0 }

    /// 读数在最小到最大之间占了多少
    private var progress: Double {
        guard let parameter, parameter.maxValue > parameter.minValue else { return 0 }
        return min(max((number - parameter.minValue) / (parameter.maxValue - parameter.minValue), 0), 1)
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            switch parameter?.kind {
            case .number:
                dial
                    .padding(.bottom, 14)
                slider
            case .toggle:
                iconBadge(size: 54)
                    .padding(.bottom, 12)
                bigSwitch
            case .choice:
                iconBadge(size: 48)
                    .padding(.bottom, 10)
                segments
            case nil:
                iconBadge(size: 70)
            case .some:
                EmptyView()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        // 顶部一层淡淡的着色光，卡片跟着动作的种类变色，不再是一张白纸上一个小图标
        .background(alignment: .top) {
            LinearGradient(colors: [accent.opacity(0.16), accent.opacity(0.04), .clear],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
        .animation(Motion.quick, value: progress)
    }

    // MARK: - 图标

    /// 一团柔光里一个符号
    private func iconBadge(size: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [accent.opacity(0.34), accent.opacity(0.10)],
                                     center: .center, startRadius: 0, endRadius: size / 2))
            Image(systemName: definition.symbol)
                .font(.system(size: size * 0.42, weight: .medium))
                .foregroundStyle(accent)
                .symbolRenderingMode(.hierarchical)
        }
        .frame(width: size, height: size)
    }

    /// 表盘：外面一圈是进度，中间是读数
    private var dial: some View {
        let side: CGFloat = 84
        let unit = parameter?.unit ?? ""
        return ZStack {
            Circle()
                .fill(RadialGradient(colors: [accent.opacity(0.22), accent.opacity(0.06)],
                                     center: .center, startRadius: 0, endRadius: side / 2))
            Circle()
                .stroke(accent.opacity(0.16), lineWidth: 5)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .strokeBorder(.white.opacity(0.35), lineWidth: 0.5)
                .padding(9)
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(number == number.rounded() ? "\(Int(number))" : String(format: "%.1f", number))
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    if !unit.isEmpty {
                        Text(unit)
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .foregroundStyle(accent)
                    }
                }
                Image(systemName: definition.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.9))
                    .padding(.top, 1)
            }
        }
        .frame(width: side, height: side)
    }

    // MARK: - 滑条

    /// 照系统滑条的做法：粗一点的浅色轨道，走过的一段是着色的，圆钮是白的、带两层影子
    private var slider: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let knob: CGFloat = isSelected ? 22 : 20
            let track: CGFloat = 14
            ZStack(alignment: .leading) {
                // 轨道：浅色，里面一圈很淡的描边
                Capsule()
                    .fill(Color.primary.opacity(0.07))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5))
                    .frame(height: track)
                // 走过的一段
                Capsule()
                    .fill(accent)
                    .overlay(
                        LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)
                            .clipShape(Capsule())
                    )
                    .frame(width: max(track, (width - knob) * progress + knob / 2), height: track)
                // 圆钮
                Circle()
                    .fill(
                        RadialGradient(colors: [.white, Color(white: 0.94)],
                                       center: UnitPoint(x: 0.5, y: 0.35), startRadius: 0, endRadius: knob / 2)
                    )
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
                    .shadow(color: .black.opacity(0.10), radius: 7, y: 3)
                    .frame(width: knob, height: knob)
                    .offset(x: (width - knob) * progress)
            }
            .frame(height: 30)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        onSlide?(min(max(drag.location.x / max(width, 1), 0), 1))
                    }
            )
        }
        .frame(width: 148, height: 30)
        .animation(Motion.quick, value: isSelected)
        .accessibilityLabel(definition.title)
        .accessibilityValue(parameter?.text(value) ?? "")
    }

    // MARK: - 开关

    private var bigSwitch: some View {
        let on = value?.boolValue ?? parameter?.boolDefault ?? false
        return VStack(spacing: 6) {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule()
                    .fill(on ? accent : Color.primary.opacity(0.14))
                    .overlay(Capsule().strokeBorder(.white.opacity(on ? 0.18 : 0.05), lineWidth: 0.5))
                Circle()
                    .fill(
                        RadialGradient(colors: [.white, Color(white: 0.95)],
                                       center: UnitPoint(x: 0.5, y: 0.35), startRadius: 0, endRadius: 14)
                    )
                    .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
                    .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
                    .frame(width: 26, height: 26)
                    .padding(3)
            }
            .frame(width: 54, height: 32)
            Text(parameter?.text(value) ?? "")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .contentTransition(.numericText())
        }
    }

    // MARK: - 选项

    /// 选项不多、字不长的时候是一段原生样式的分段控件；否则退回到「当前选项 + 一排点」
    private var segments: some View {
        let options = parameter?.options ?? []
        let current = parameter?.normalize(value).choiceValue ?? parameter?.choiceDefault
        let fits = (2...5).contains(options.count) && options.allSatisfy { $0.title.count <= 5 }
        return Group {
            if fits {
                HStack(spacing: 2) {
                    ForEach(options) { option in
                        let chosen = option.id == current
                        Text(option.title)
                            .font(.system(size: 11, weight: chosen ? .semibold : .medium))
                            .foregroundStyle(chosen ? Color.primary : Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity)
                            .frame(height: 24)
                            .background {
                                if chosen {
                                    Capsule()
                                        .fill(Color(nsColor: .windowBackgroundColor))
                                        .shadow(color: .black.opacity(0.12), radius: 2, y: 1)
                                }
                            }
                    }
                }
                .padding(3)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
            } else {
                VStack(spacing: 8) {
                    Text(parameter?.text(value) ?? "")
                        .font(.system(size: 17, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .contentTransition(.opacity)
                    HStack(spacing: 5) {
                        ForEach(options) { option in
                            Circle()
                                .fill(option.id == current ? accent : Color.primary.opacity(0.18))
                                .frame(width: 6, height: 6)
                        }
                    }
                }
            }
        }
    }
}

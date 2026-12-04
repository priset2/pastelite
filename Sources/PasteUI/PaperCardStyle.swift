import AppKit
import SwiftUI
import PasteCore

/// 卡片的拟物材质：让每张卡片像一张真实的纸片 / 相纸 / 文件夹，
/// 而不是一块纯色玻璃。纹理与阴影都很轻，避免变成手账贴纸。
enum PaperStyle {
    /// 卡片主体的纸色。按内容类型给一点点材质差异，但整体保持同一种纸。
    static func base(for kind: ClipKind?, dark: Bool) -> Color {
        if dark {
            switch kind {
            case .file: return Color(red: 0.24, green: 0.21, blue: 0.16)
            case .image: return Color(red: 0.16, green: 0.16, blue: 0.17)
            case .none: return Color(red: 0.17, green: 0.18, blue: 0.18)
            default: return Color(red: 0.15, green: 0.15, blue: 0.16)
            }
        }
        switch kind {
        case .file: return Color(red: 0.962, green: 0.925, blue: 0.845)
        case .link: return Color(red: 0.96, green: 0.97, blue: 0.99)
        case .image: return Color(red: 0.99, green: 0.99, blue: 0.98)
        case .pdf: return Color(red: 1.0, green: 1.0, blue: 1.0)
        case .none: return Color(red: 0.95, green: 0.96, blue: 0.96)
        default: return Color(red: 0.985, green: 0.972, blue: 0.945)
        }
    }

    /// 底部信息栏：比纸面略深一点，像印上去的一条底边
    static func footer(dark: Bool) -> Color {
        dark ? Color.black.opacity(0.18) : Color.black.opacity(0.035)
    }

    static func separator(dark: Bool) -> Color {
        dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }

    /// 叠在下面的那张纸
    static func underlay(dark: Bool) -> Color {
        // 底下的那张纸不用分类色，避免看起来像一圈彩色描边
        dark ? Color(white: 0.10) : Color(red: 0.90, green: 0.885, blue: 0.85)
    }
}

/// 纸纤维纹理：离屏生成一次，之后平铺，避免每张卡片实时画噪声。
@MainActor
enum PaperTexture {
    static let grain: NSImage = makeGrain()

    private static func makeGrain(size: Int = 128) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        defer { image.unlockFocus() }

        var seed: UInt64 = 0x9E3779B97F4A7C15
        func random() -> CGFloat {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((seed >> 33) & 0xFFFF) / CGFloat(0xFFFF)
        }

        NSColor.clear.setFill()
        NSRect(x: 0, y: 0, width: size, height: size).fill()

        // 细颗粒
        for _ in 0..<1800 {
            let alpha = 0.018 + random() * 0.04
            NSColor(white: 0.35, alpha: alpha).setFill()
            let x = random() * CGFloat(size)
            let y = random() * CGFloat(size)
            NSRect(x: x, y: y, width: 1, height: 1).fill()
        }
        // 横向纤维
        for _ in 0..<70 {
            NSColor(white: 0.5, alpha: 0.03 + random() * 0.03).setFill()
            let y = random() * CGFloat(size)
            let x = random() * CGFloat(size)
            NSRect(x: x, y: y, width: 4 + random() * 22, height: 0.6).fill()
        }
        return image
    }
}

/// 压在卡片下面的那张纸，制造“一叠纸”的厚度。
struct PaperUnderlay: View {
    let corner: CGFloat
    let index: Int
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let dark = colorScheme == .dark
        RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(PaperStyle.underlay(dark: dark))
            .padding(.horizontal, 7)
            .padding(.top, 7)
            .rotationEffect(.degrees(index.isMultiple(of: 2) ? -0.45 : 0.45))
            .offset(y: 3)
            .shadow(color: .black.opacity(dark ? 0.40 : 0.10), radius: 4, y: 3)
            .allowsHitTesting(false)
    }
}

/// 纸面本身：纸色 + 纤维纹理 + 边缘压印，由外层裁剪成卡片形状。
struct PaperSurface: View {
    let kind: ClipKind?
    @Environment(\.colorScheme) private var colorScheme

    private var isNotePaper: Bool {
        guard let kind else { return false }
        return kind == .text || kind == .link || kind == .richText
    }

    var body: some View {
        let dark = colorScheme == .dark
        ZStack {
            PaperStyle.base(for: kind, dark: dark)
            Image(nsImage: PaperTexture.grain)
                .resizable(resizingMode: .tile)
                .opacity(dark ? 0.28 : 0.34)
                .blendMode(dark ? .softLight : .multiply)

            // 便签纸的浅点阵，像方格本；相纸、文件夹不加
            if isNotePaper {
                Canvas { context, size in
                    let step: CGFloat = 16
                    let color = dark ? Color.white.opacity(0.055) : Color.black.opacity(0.055)
                    var y: CGFloat = 10
                    while y < size.height {
                        var x: CGFloat = 10
                        while x < size.width {
                            context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.2, height: 1.2)),
                                         with: .color(color))
                            x += step
                        }
                        y += step
                    }
                }
                .allowsHitTesting(false)
            }
            // 纸张边缘的细微暗角，让平面有一点点弧度
            LinearGradient(colors: [.white.opacity(dark ? 0.03 : 0.18), .clear],
                           startPoint: .topLeading, endPoint: .center)
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(dark ? Color.white.opacity(0.05) : Color.black.opacity(0.05), lineWidth: 5)
                .blur(radius: 4)
        }
    }
}

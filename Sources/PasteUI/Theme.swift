import AppKit
import ImageIO
import PasteCore
import PasteInfra

/// 类型配色与符号
enum Palette {
    static func color(for kind: ClipKind) -> Color {
        switch kind {
        case .text: return Color(red: 0.95, green: 0.40, blue: 0.36)
        case .link: return Color(red: 0.50, green: 0.40, blue: 0.98)
        case .richText: return Color(red: 0.85, green: 0.30, blue: 0.70)
        case .color: return Color(red: 0.92, green: 0.69, blue: 0.12)
        case .pdf: return Color(red: 0.86, green: 0.26, blue: 0.26)
        case .image: return Color(red: 0.30, green: 0.53, blue: 0.96)
        case .file: return Color(red: 0.98, green: 0.62, blue: 0.20)
        }
    }

    /// 分类色
    static func color(hex: String) -> Color {
        guard let c = ColorHex.parse(hex) else { return .accentColor }
        return Color(red: c.red, green: c.green, blue: c.blue)
    }

    /// 动作卡片（配置 / 状态）统一色
    static let action = Color(red: 0.18, green: 0.66, blue: 0.58)

    /// AI 助手品牌色
    static let ai = Color(red: 0.46, green: 0.38, blue: 0.96)

    /// 粘贴栈（排队待粘的一组卡片）
    static let stack = Color(red: 0.24, green: 0.68, blue: 0.82)

    static func symbol(for kind: ClipKind) -> String {
        switch kind {
        case .text: return "text.alignleft"
        case .link: return "link"
        case .richText: return "textformat"
        case .color: return "paintpalette"
        case .pdf: return "doc.richtext"
        case .image: return "photo"
        case .file: return "doc"
        }
    }
}

/// 来源应用图标缓存
@MainActor
final class SourceIconProvider {
    static let shared = SourceIconProvider()
    private let cache = NSCache<NSString, NSImage>()
    private let fallback = NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil)!
        .withSymbolConfiguration(.init(pointSize: 22, weight: .regular))!

    func icon(for item: ClipItem) -> NSImage {
        guard let bundleID = item.sourceBundleID else { return fallback }
        if let cached = cache.object(forKey: bundleID as NSString) { return cached }
        let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) } ?? fallback
        cache.setObject(image, forKey: bundleID as NSString)
        return image
    }

    func fileIcon(for path: String) -> NSImage {
        let key = "file:\(path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache.setObject(image, forKey: key)
        return image
    }
}

/// 图片缩略图：用 ImageIO 按目标尺寸解码，避免大图占内存
final class ThumbnailProvider: @unchecked Sendable {
    static let shared = ThumbnailProvider()
    private let cache = NSCache<NSString, NSImage>()

    init() {
        cache.countLimit = 160
        cache.totalCostLimit = 32 * 1024 * 1024
    }

    func thumbnail(fileName: String, maxPixel: CGFloat = 400) -> NSImage? {
        let key = "\(fileName)@\(Int(maxPixel))" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let url = AppPaths.images.appendingPathComponent(fileName)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel * 2,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width / 2, height: cgImage.height / 2))
        cache.setObject(image, forKey: key, cost: cgImage.width * cgImage.height * 4)
        return image
    }
}

import SwiftUI

/// 来源应用图标（圆形），贴在卡片右上角
struct SourceAppIcon: View {
    let item: ClipItem
    var size: CGFloat = 38
    /// 已经取好的图标。画成位图时必须当场有图（没有「下一帧再补上」的机会），所以由调用方同步取好传进来
    @State private var icon: NSImage?

    init(item: ClipItem, size: CGFloat = 38, prepared: NSImage? = nil) {
        self.item = item
        self.size = size
        _icon = State(initialValue: prepared)
    }

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().scaledToFit()
            } else {
                Image(systemName: "app.dashed")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(size * 0.1)
        .frame(width: size, height: size)
        // 图标放在卡片头部渐变之上，使用实色圆片而非玻璃，避免与卡片玻璃同层融合
        .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
        .task(id: item.sourceBundleID) {
            if icon == nil { icon = SourceIconProvider.shared.icon(for: item) }
        }
        .help(item.sourceName ?? "未知来源")
    }
}

// MARK: - Liquid Glass

extension View {
    /// macOS 26+ 使用原生 Liquid Glass；旧系统回退到材质。
    /// `glassEffect` 把玻璃锚定在视图边界后方，相当于一个带形状的背景。
    @ViewBuilder
    func liquidGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false,
                                fallback: AnyShapeStyle = AnyShapeStyle(.ultraThinMaterial)) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(Self.makeGlass(tint: tint, interactive: interactive), in: shape)
        } else {
            self.background(shape.fill(fallback))
        }
    }
}

extension View {
    @available(macOS 26.0, *)
    private static func makeGlass(tint: Color?, interactive: Bool) -> Glass {
        var glass = Glass.regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive(true) }
        return glass
    }

    /// macOS 26+ 用 GlassEffectContainer 把相邻玻璃合并采样；旧系统直接返回内容
    @ViewBuilder
    func glassContainer(spacing: CGFloat = 24) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }

    /// 悬浮时的呼吸符号效果（macOS 15+）
    @ViewBuilder
    func breatheSymbol(isActive: Bool) -> some View {
        if #available(macOS 15.0, *) {
            self.symbolEffect(.breathe, isActive: isActive)
        } else {
            self
        }
    }
}

/// 弹性动画，统一面板内的交互手感
enum Motion {
    /// 卡片悬停 / 选中：略带回弹，但不过冲
    static let spring = Animation.spring(response: 0.38, dampingFraction: 0.80)
    /// 预览层这类大块内容进出
    static let softSpring = Animation.spring(response: 0.50, dampingFraction: 0.86)
    /// 小控件（胶囊、开关、数值）
    static let quick = Animation.spring(response: 0.24, dampingFraction: 0.9)
    /// 胶囊选中态滑动
    static let snappy = Animation.spring(response: 0.28, dampingFraction: 0.86)
    /// 环境级渐隐（背景压暗、光晕）
    static let ambient = Animation.easeInOut(duration: 0.5)
}

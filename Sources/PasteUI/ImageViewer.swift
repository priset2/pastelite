import AppKit
import SwiftUI
import PasteInfra

/// 缩放的算法，和界面分开：`zoom` 是相对「刚好放进窗口」的倍数，1 就是适应窗口
struct ImageViewerZoom: Equatable {
    /// 图的点尺寸（排版用）和像素尺寸（算「实际大小」用）
    let imageSize: CGSize
    let pixelSize: CGSize
    let viewSize: CGSize
    /// 屏幕倍率：Retina 是 2。一个图片像素占一个屏幕像素才算「实际大小」
    let screenScale: CGFloat
    var zoom: Double

    static let minZoom = 0.05
    static let maxZoom = 32.0

    /// 刚好放进窗口时的尺寸（`zoom` = 1）
    var fitSize: CGSize {
        guard imageSize.width > 0, imageSize.height > 0, viewSize.width > 0, viewSize.height > 0 else { return .zero }
        let ratio = min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        return CGSize(width: imageSize.width * ratio, height: imageSize.height * ratio)
    }

    var displaySize: CGSize {
        CGSize(width: fitSize.width * zoom, height: fitSize.height * zoom)
    }

    /// 画布不小于窗口：图比窗口小的时候居中，不会贴在左上角
    var canvasSize: CGSize {
        CGSize(width: max(viewSize.width, displaySize.width), height: max(viewSize.height, displaySize.height))
    }

    /// 一个图片像素对一个屏幕像素时的 `zoom`
    var zoomForActualPixels: Double {
        let fit = fitSize
        guard fit.width > 0, pixelSize.width > 0 else { return 1 }
        return Double((pixelSize.width / screenScale) / fit.width)
    }

    /// 显示出来是原尺寸的百分之几：100% 就是一个图片像素对一个屏幕像素
    var percent: Int {
        guard pixelSize.width > 0, screenScale > 0 else { return 100 }
        return Int((displaySize.width * screenScale / pixelSize.width * 100).rounded())
    }

    /// 设成某个倍数，始终夹在允许的范围里
    func zoomed(to value: Double) -> ImageViewerZoom {
        var next = self
        next.zoom = min(max(value, Self.minZoom), Self.maxZoom)
        return next
    }

    func stepped(by factor: Double) -> ImageViewerZoom { zoomed(to: zoom * factor) }
}

/// 大图查看窗：整张图打开在一个独立的大窗口里，捏合缩放、滚动查看，按钮和快捷键也能缩放。
/// 整个程序共用一个窗口；关掉之后，键盘交还给打开它的那个窗口
@MainActor
public enum ImageViewerWindow {
    private static var panel: ViewerPanel?
    private static var openedFrom: NSWindow?

    public static var isShowing: Bool { panel?.isVisible == true }

    public static func show(url: URL) {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        openedFrom = NSApp.keyWindow
        let image = NSImage(contentsOf: url)
        panel.contentView = NSHostingView(rootView: ImageViewerView(url: url))
        // 窗口按图的点尺寸开，最大占屏幕的 86%；小图不留一大圈空边
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 900, height: 600)
        var size = image?.size ?? CGSize(width: visible.width * 0.6, height: visible.height * 0.6)
        let ratio = min(1, (visible.width * 0.86) / max(size.width, 1), (visible.height * 0.86) / max(size.height, 1))
        size = CGSize(width: max(420, size.width * ratio), height: max(320, size.height * ratio))
        panel.setContentSize(size)
        panel.center()
        WindowPrivacy.apply(panel)
        panel.makeKeyAndOrderFront(nil)
    }

    public static func hide(restoreFocus: Bool = true) {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        // 可能是因为点到了别处才关掉的：通知面板，让它自己决定要不要收起
        NotificationCenter.default.post(name: .imageViewerDidClose, object: nil)
        if restoreFocus { openedFrom?.makeKey() }
        openedFrom = nil
    }

    private static func makePanel() -> ViewerPanel {
        let panel = ViewerPanel(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.titled, .resizable, .closable, .fullSizeContentView], backing: .buffered, defer: false
        )
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.minSize = NSSize(width: 420, height: 320)
        panel.collectionBehavior = [.fullScreenAuxiliary]
        return panel
    }
}

public extension Notification.Name {
    /// 大图查看窗关掉了（Esc 关的，或者点到了别处）
    static let imageViewerDidClose = Notification.Name("PasteLite.imageViewerDidClose")
}

final class ViewerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        ImageViewerWindow.hide()
    }

    /// 点到别处、切到别的应用：和面板一样，失去键盘就收起（Esc 关的时候窗口已经不可见，这里什么也不做）
    override func resignKey() {
        super.resignKey()
        ImageViewerWindow.hide(restoreFocus: false)
    }
}

struct ImageViewerView: View {
    let url: URL

    @State private var image: NSImage?
    @State private var screenScale: CGFloat = 2
    @State private var zoom: Double = 1
    @State private var viewSize: CGSize = .zero
    /// 捏合开始时的倍数
    @State private var pinchBase: Double?
    /// 指针在画布上的位置：缩放时以它为中心
    @State private var cursor: CGPoint?

    private var model: ImageViewerZoom {
        let rep = image?.representations.max { $0.pixelsWide * $0.pixelsHigh < $1.pixelsWide * $1.pixelsHigh }
        return ImageViewerZoom(
            imageSize: image?.size ?? .zero,
            pixelSize: rep.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) } ?? image?.size ?? .zero,
            viewSize: viewSize, screenScale: screenScale, zoom: zoom
        )
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                Color(nsColor: .underPageBackgroundColor)
                if let image {
                    canvas(image)
                } else {
                    ProgressView().controlSize(.large)
                }
                toolbar
                    .padding(.bottom, 14)
            }
            .onAppear {
                viewSize = geo.size
                screenScale = NSScreen.main?.backingScaleFactor ?? 2
            }
            .onChange(of: geo.size) { _, size in viewSize = size }
        }
        .task(id: url) {
            // 整张图读进来、解码完再显示，放到后台，大图不卡界面
            let url = url
            image = await Task.detached(priority: .userInitiated) { NSImage(contentsOf: url) }.value
        }
    }

    // MARK: - 画布

    private func canvas(_ image: NSImage) -> some View {
        let model = model
        return ScrollView([.horizontal, .vertical]) {
            ScrollViewReader { proxy in
                ZStack {
                    Color(nsColor: .underPageBackgroundColor)
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: model.displaySize.width, height: model.displaySize.height)
                }
                .frame(width: model.canvasSize.width, height: model.canvasSize.height)
                .contentShape(Rectangle())
                .background {
                    // 看不见的一个点，钉在指针的位置：缩放后把滚动位置对到它上面，指针底下的那一点就不动
                    Color.clear.frame(width: 1, height: 1)
                        .id("zoomAnchor")
                        .position(cursor ?? CGPoint(x: model.canvasSize.width / 2, y: model.canvasSize.height / 2))
                }
                .onTapGesture(count: 2) {
                    // 双击：适应窗口和实际大小之间来回
                    let actual = model.zoomForActualPixels
                    setZoom(abs(model.zoom - actual) < 0.001 ? 1 : actual, proxy: proxy, aroundCursor: false)
                }
                .simultaneousGesture(
                    MagnificationGesture()
                        .onChanged { value in
                            let base = pinchBase ?? zoom
                            pinchBase = base
                            setZoom(base * Double(value), proxy: proxy, aroundCursor: true)
                        }
                        .onEnded { _ in pinchBase = nil }
                )
                .onContinuousHover { phase in
                    if case .active(let point) = phase { cursor = point }
                }
            }
        }
    }

    private func setZoom(_ value: Double, proxy: ScrollViewProxy, aroundCursor: Bool) {
        let clamped = model.zoomed(to: value).zoom
        guard clamped != zoom else { return }
        zoom = clamped
        guard aroundCursor, cursor != nil else { return }
        DispatchQueue.main.async {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { proxy.scrollTo("zoomAnchor", anchor: .center) }
        }
    }

    // MARK: - 工具条

    private var toolbar: some View {
        let model = model
        return HStack(spacing: 2) {
            tool("minus.magnifyingglass", "缩小") { step(1 / 1.5) }
                .keyboardShortcut("-", modifiers: .command)
            Text("\(model.percent)%")
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .frame(width: 50)
                .contentTransition(.numericText())
            tool("plus.magnifyingglass", "放大") { step(1.5) }
                .keyboardShortcut("=", modifiers: .command)
            Divider().frame(height: 14).padding(.horizontal, 4)
            text("适应窗口") { zoom = 1; cursor = nil }
                .keyboardShortcut("0", modifiers: .command)
            text("实际大小") { zoom = model.zoomForActualPixels }
                .keyboardShortcut("1", modifiers: .command)
            Divider().frame(height: 14).padding(.horizontal, 4)
            tool("xmark", "关闭") { ImageViewerWindow.hide() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
    }

    private func tool(_ symbol: String, _ tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle())
        .help(tip)
    }

    private func text(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .frame(height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressFeedbackButtonStyle())
    }

    private func step(_ factor: Double) {
        zoom = model.stepped(by: factor).zoom
    }
}

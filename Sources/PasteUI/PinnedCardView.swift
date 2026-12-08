import AppKit
import PDFKit
import SwiftUI
import PasteCore
import PasteInfra

/// 悬浮置顶卡片的落位和初始尺寸。全是纯几何（传屏幕的可视区域进来），方便测试
public enum PinnedCardLayout {
    public static let minimumSize = NSSize(width: 160, height: 90)
    /// 卡片顶部那条窄头的高度：图钉标记、悬停时出现的工具条，也是拖动的地方
    public static let headerHeight: CGFloat = 34
    /// 窗口和屏幕边缘的距离
    static let margin: CGFloat = 16
    /// 卡片和卡片之间的距离
    static let gap: CGFloat = 12
    static let textInsets: CGFloat = 14
    static let fontSize: CGFloat = 13
    /// 钉在屏幕上的文字最多显示这么多，再长的只显示开头
    public static let maxCharacters = 20_000

    /// 新卡片落在哪里：从屏幕右上角起，按卡片自己的大小往左一格格排，排到头换下一行，
    /// 避开已有的卡片；整块屏幕都放不下就回到起点
    public static func frame(size: NSSize, avoiding existing: [NSRect], inVisible visible: NSRect) -> NSRect {
        let fitted = NSSize(width: min(size.width, max(visible.width - margin * 2, minimumSize.width)),
                            height: min(size.height, max(visible.height - margin * 2, minimumSize.height)))
        let start = NSRect(x: visible.maxX - margin - fitted.width,
                           y: visible.maxY - margin - fitted.height,
                           width: fitted.width, height: fitted.height)
        var origin = start.origin
        for _ in 0..<400 {
            let candidate = NSRect(origin: origin, size: fitted)
            if !existing.contains(where: { $0.insetBy(dx: -gap, dy: -gap).intersects(candidate) }) { return candidate }
            origin.x -= fitted.width + gap
            if origin.x < visible.minX {
                origin.x = start.origin.x
                origin.y -= fitted.height + gap
                if origin.y < visible.minY { break }
            }
        }
        return start
    }

    /// 把卡片整个拉回可视区域内
    public static func clamped(_ frame: NSRect, toVisible visible: NSRect) -> NSRect {
        NSRect(x: min(max(frame.minX, visible.minX), max(visible.minX, visible.maxX - frame.width)),
               y: min(max(frame.minY, visible.minY), max(visible.minY, visible.maxY - frame.height)),
               width: frame.width, height: frame.height)
    }

    /// 存下来的位置还在不在屏幕上：至少露出一角。换了显示器、改了分辨率之后要用它兜底
    public static func isVisibleEnough(_ frame: NSRect, visibleFrames: [NSRect], minEdge: CGFloat = 80) -> Bool {
        visibleFrames.contains { visible in
            guard visible.intersects(frame) else { return false }
            let overlap = visible.intersection(frame)
            return overlap.width >= min(minEdge, frame.width) && overlap.height >= min(minEdge, frame.height)
        }
    }

    /// 一张卡片刚钉上去时的尺寸：短文本按内容收紧，长文本和图片不超过屏幕的六成
    public static func preferredSize(for item: ClipItem, inVisible visible: NSRect) -> NSSize {
        let maxWidth = min(visible.width * 0.6, 520)
        let maxHeight = min(visible.height * 0.6, 560)
        let size: NSSize
        switch item.kind {
        case .text, .richText:
            size = textSize(for: item.text ?? "", maxWidth: maxWidth, maxHeight: maxHeight)
        case .link:
            size = NSSize(width: 320, height: 82)
        case .color:
            size = NSSize(width: 220, height: 92)
        case .image:
            if let width = item.imageWidth, let height = item.imageHeight, width > 0, height > 0 {
                // 小图原尺寸，大图等比缩小
                let scale = min(1, maxWidth / CGFloat(width), maxHeight / CGFloat(height))
                size = NSSize(width: CGFloat(width) * scale, height: CGFloat(height) * scale)
            } else {
                size = NSSize(width: 240, height: 180)
            }
        case .pdf:
            size = NSSize(width: 260, height: 340)
        case .file:
            // 头部 + 标题 + 最多四行文件名（多出来的折成一行「还有 N 个」）+ 上下留白
            let shown = min(item.filePaths.count, 4)
            let overflow = item.filePaths.count > 4 ? 16 : 0
            size = NSSize(width: 320,
                          height: headerHeight + 14 + 18 + CGFloat(shown) * 17 + CGFloat(overflow) + 14)
        }
        return NSSize(width: min(max(size.width, minimumSize.width), maxWidth),
                      height: min(max(size.height, minimumSize.height), maxHeight))
    }

    private static func textSize(for text: String, maxWidth: CGFloat, maxHeight: CGFloat) -> NSSize {
        let shown = String(text.prefix(maxCharacters))
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attributed = NSAttributedString(string: shown, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize), .paragraphStyle: paragraph,
        ])
        let measureWidth = maxWidth - textInsets * 2
        let unbounded = CGFloat.greatestFiniteMagnitude
        let oneLine = attributed.boundingRect(with: NSSize(width: unbounded, height: unbounded),
                                              options: [.usesLineFragmentOrigin, .usesFontLeading])
        let bounds = attributed.boundingRect(with: NSSize(width: measureWidth, height: unbounded),
                                             options: [.usesLineFragmentOrigin, .usesFontLeading])
        // 短文本按内容收紧；会折行的直接撑到最大宽度。行数多时限制高度，卡片里滚动
        let width = ceil(oneLine.width) > measureWidth
            ? maxWidth
            : min(max(ceil(oneLine.width) + textInsets * 2, 180), maxWidth)
        let height = min(ceil(bounds.height) + textInsets * 2 + headerHeight, maxHeight)
        return NSSize(width: width, height: height)
    }
}

/// 一张悬浮卡片的状态
@MainActor
final class PinnedCardModel: ObservableObject {
    enum Action { case copy, paste, close }

    @Published private(set) var item: ClipItem
    /// 鼠标停在卡片上：工具条才出现
    @Published var isHovering = false
    /// 底部一闪而过的提示（已复制 / 已粘贴）
    @Published var toast: String?
    @Published private(set) var image: NSImage?
    @Published private(set) var pdfPage: NSImage?

    /// 复制 / 粘贴 / 关闭，由窗口控制器接上
    var onAction: ((Action) -> Void)?

    private let imageStore: ImageStore
    private var toastTask: Task<Void, Never>?

    init(item: ClipItem, imageStore: ImageStore) {
        self.item = item
        self.imageStore = imageStore
        loadAttachments()
    }

    func update(_ item: ClipItem) {
        let attachmentChanged = item.imageFileName != self.item.imageFileName
            || item.pdfFileName != self.item.pdfFileName
        self.item = item
        if attachmentChanged { loadAttachments() }
    }

    func perform(_ action: Action) { onAction?(action) }

    func show(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// 卡片里显示的文字。超长的只留开头，末尾注明
    var displayText: String {
        let text = item.text ?? ""
        guard text.count > PinnedCardLayout.maxCharacters else { return text }
        let head = text.prefix(PinnedCardLayout.maxCharacters)
        return head + "\n\n…（内容太长，只显示前面 \(PinnedCardLayout.maxCharacters) 个字）"
    }

    private func loadAttachments() {
        image = nil
        pdfPage = nil
        if let name = item.imageFileName {
            image = Self.loadImage(at: imageStore.url(for: name), maxPixel: 1600)
        }
        if let name = item.pdfFileName {
            if let document = PDFDocument(url: imageStore.url(for: name)) {
                pdfPage = document.page(at: 0)?.thumbnail(of: NSSize(width: 520, height: 680), for: .mediaBox)
            }
        }
    }

    /// 按目标尺寸解码，大图不用整张读进内存
    private static func loadImage(at url: URL, maxPixel: CGFloat) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

/// 悬浮卡片的界面
struct PinnedCardView: View {
    @ObservedObject var model: PinnedCardModel
    var onResized: () -> Void = {}

    private let corner: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            header
            PinnedCardContent(model: model)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PinnedCardDragArea())
        .background(HoverTracker(isHovering: $model.isHovering))
        // 接近不透明的纸面：卡片是拿来看内容的，压在杂乱的桌面上也要读得清
        .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor).opacity(0.97)))
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .overlay(alignment: .bottom) { toast }
        .overlay(alignment: .bottomTrailing) {
            ResizeCorner(onResized: onResized).frame(width: 18, height: 18)
        }
        // 悬停靠 HoverTracker 监听，不用 SwiftUI 的 onHover：悬浮卡片不抢 key，onHover 收不到事件
        .animation(Motion.quick, value: model.isHovering)
        .animation(Motion.quick, value: model.toast)
        // 窗口成为 key 之后才生效（比如点过卡片里的文字）：Esc、⌘W 取消悬浮置顶。
        // 平时靠悬停出现的工具条上的 ✕
        .background(
            Group {
                Button("") { model.perform(.close) }.keyboardShortcut(.cancelAction)
                Button("") { model.perform(.close) }.keyboardShortcut("w", modifiers: .command)
            }
            .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        )
    }

    /// 顶部的窄头：左边一个图钉标记，右边是悬停才出现的工具条
    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: "pin.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .help("已悬浮置顶：总在最前。按住卡片拖动可以移动")
            Spacer(minLength: 0)
            if model.isHovering {
                ToolStrip {
                    IconToolButton(symbol: "doc.on.doc", help: "复制") { model.perform(.copy) }
                    IconToolButton(symbol: "arrow.down.doc", help: "粘贴到当前应用") { model.perform(.paste) }
                    IconToolButton(symbol: "xmark", help: "取消悬浮置顶") {
                        model.perform(.close)
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: PinnedCardLayout.headerHeight)
    }

    @ViewBuilder
    private var toast: some View {
        if let text = model.toast {
            Text(text)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color(nsColor: .controlBackgroundColor), in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.8))
                .padding(.bottom, 10)
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - 内容

private struct PinnedCardContent: View {
    @ObservedObject var model: PinnedCardModel

    var body: some View {
        switch model.item.kind {
        case .text: textBody(rich: false)
        case .richText: textBody(rich: true)
        case .link: linkBody
        case .image: imageBody
        case .color: colorBody
        case .pdf: pdfBody
        case .file: fileBody
        }
    }

    /// 文字：可以选中复制；卡片放不下时滚动
    private func textBody(rich: Bool) -> some View {
        ScrollView(.vertical) {
            Text(richTextOrPlain(rich: rich))
                .font(.system(size: PinnedCardLayout.fontSize))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, PinnedCardLayout.textInsets)
                .padding(.bottom, PinnedCardLayout.textInsets)
        }
    }

    private func richTextOrPlain(rich: Bool) -> AttributedString {
        guard rich, let data = model.item.richTextData,
              let attributed = try? NSAttributedString(
                data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                documentAttributes: nil
              ) else {
            return AttributedString(model.displayText)
        }
        return AttributedString(attributed)
    }

    private var linkBody: some View {
        let url = model.item.urlString ?? model.item.text ?? ""
        let host = URL(string: url)?.host ?? url
        return VStack(alignment: .leading, spacing: 4) {
            Text(host)
                .font(.system(size: 15, weight: .semibold))
                .lineLimit(2)
            Text(url)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .truncationMode(.middle)
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, PinnedCardLayout.textInsets)
        .padding(.bottom, PinnedCardLayout.textInsets)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if let target = URL(string: url) { NSWorkspace.shared.open(target) }
        }
        .help("双击打开链接")
    }

    private var imageBody: some View {
        Group {
            if let image = model.image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .padding(8)
            } else {
                Label("图片文件不在了", systemImage: "photo")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var colorBody: some View {
        let hex = model.item.colorHex ?? ""
        return HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(hex: hex))
                .frame(width: 44, height: 44)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
            VStack(alignment: .leading, spacing: 2) {
                Text(hex.uppercased())
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .textSelection(.enabled)
                Text("双击复制").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, PinnedCardLayout.textInsets)
        .padding(.bottom, PinnedCardLayout.textInsets)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.perform(.copy) }
    }

    private var pdfBody: some View {
        VStack(spacing: 6) {
            if let page = model.pdfPage {
                Image(nsImage: page)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: "doc.richtext")
                    .font(.system(size: 30))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text(((model.item.pdfFileName ?? "PDF") as NSString).lastPathComponent)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(10)
    }

    private var fileBody: some View {
        let paths = model.item.filePaths
        let shown = paths.prefix(4)
        return VStack(alignment: .leading, spacing: 4) {
            Label(paths.count == 1 ? "1 个文件" : "\(paths.count) 个文件", systemImage: "doc.on.doc")
                .font(.system(size: 12, weight: .semibold))
            ForEach(Array(shown.enumerated()), id: \.offset) { _, path in
                Text((path as NSString).lastPathComponent)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            if paths.count > shown.count {
                Text("还有 \(paths.count - shown.count) 个…")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, PinnedCardLayout.textInsets)
        .padding(.bottom, PinnedCardLayout.textInsets)
    }
}

// MARK: - 窗口级的零件

/// 监听鼠标进出卡片。悬浮卡片不抢 key（用户可能正在别的应用里打字），
/// SwiftUI 的 onHover 在非 key 窗口里收不到事件；`.activeAlways` 的跟踪区不管窗口是不是 key 都响应
private struct HoverTracker: NSViewRepresentable {
    @Binding var isHovering: Bool

    func makeNSView(context: Context) -> HoverView {
        let view = HoverView()
        view.onHoverChange = { isHovering = $0 }
        return view
    }

    func updateNSView(_ nsView: HoverView, context: Context) {
        nsView.onHoverChange = { isHovering = $0 }
    }

    final class HoverView: NSView {
        var onHoverChange: ((Bool) -> Void)?
        private var tracking: NSTrackingArea?

        override var isOpaque: Bool { false }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero,
                                      options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
        }

        override func mouseEntered(with event: NSEvent) { onHoverChange?(true) }
        override func mouseExited(with event: NSEvent) { onHoverChange?(false) }
    }
}

/// 卡片背景：按住它拖动，移动整张卡片。
/// 不用 `isMovableByWindowBackground`：SwiftUI 的内容不一定把鼠标事件交还给窗口，自己接管更稳
/// （粘贴队列窗口的标题栏也是这么做的）
private struct PinnedCardDragArea: NSViewRepresentable {
    private final class DragView: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// 右下角的拉伸角：按住它改卡片大小，左上角固定不动
struct ResizeCorner: NSViewRepresentable {
    var onResized: () -> Void

    func makeNSView(context: Context) -> ResizeCornerView {
        let view = ResizeCornerView()
        view.onResized = onResized
        return view
    }

    func updateNSView(_ nsView: ResizeCornerView, context: Context) {
        nsView.onResized = onResized
    }
}

final class ResizeCornerView: NSView {
    var onResized: (() -> Void)?
    private var startMouse = NSPoint.zero
    private var startSize = NSSize.zero

    override var isOpaque: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: Self.resizeCursor) }

    /// macOS 15 起才有斜向的拉伸光标；旧系统用横向双箭头凑合
    private static var resizeCursor: NSCursor {
        if #available(macOS 15.0, *) {
            return NSCursor.frameResize(position: .bottomRight, directions: .all)
        }
        return .resizeLeftRight
    }

    override func mouseDown(with event: NSEvent) {
        startMouse = NSEvent.mouseLocation
        startSize = window?.frame.size ?? .zero
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        let size = NSSize(width: max(PinnedCardLayout.minimumSize.width, startSize.width + mouse.x - startMouse.x),
                          height: max(PinnedCardLayout.minimumSize.height, startSize.height + startMouse.y - mouse.y))
        // 左上角不动：拖大时窗口往上长
        let frame = NSRect(x: window.frame.minX, y: window.frame.maxY - size.height,
                           width: size.width, height: size.height)
        window.setFrame(frame, display: true)
        onResized?()
    }
}

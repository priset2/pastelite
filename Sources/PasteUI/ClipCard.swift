import SwiftUI
import PasteCore
import PasteInfra

/// 单张卡片：内容卡片按类型着色，动作卡片统一为青绿色
struct ClipCard: View {
    let entry: CardEntry
    /// 动作卡片的实时系统状态（开关/选项）
    let state: ActionValue?
    let index: Int
    let isSelected: Bool
    let onHover: () -> Void
    let onSelect: (Bool) -> Void
    let onActivate: () -> Void
    let onPreview: () -> Void
    let onCopy: () -> Void
    let onPastePlain: () -> Void
    var onPasteTransform: ((TextTransform) -> Void)? = nil
    let onPin: () -> Void
    let onDelete: () -> Void
    var onAskAI: ((AIPromptTemplate) -> Void)? = nil
    /// 在粘贴栈里的位置（1 起），不在栈里为 nil
    var stackPosition: Int? = nil
    var onAddToStack: (() -> Void)? = nil
    var onRemoveFromStack: (() -> Void)? = nil
    /// 所属分类（决定卡片配色）
    var category: ClipCategory? = nil
    /// 没装进视图树、只用来提前画位图的卡片（见 `CardBitmap.prefetch`）拿不到环境里的搜索词和外观，由这里直接给
    var prefetchTerms: [String]? = nil
    var prefetchIsDark: Bool? = nil
    var allCategories: [ClipCategory] = []
    var onToggleCategory: ((ClipCategory) -> Void)? = nil
    var onToggleSnippet: (() -> Void)? = nil
    var onToggleSecret: (() -> Void)? = nil
    var markedCount: Int = 0
    var onMergeCopy: (() -> Void)? = nil
    var onAddMarkedToStack: (() -> Void)? = nil
    var onDeleteMarked: (() -> Void)? = nil
    var onPasteAsFile: (() -> Void)? = nil
    /// 保存到指定目录…
    var onSaveToDirectory: (() -> Void)? = nil
    /// 设置里开了「单击直接粘贴」
    var singleClickPastes: Bool = false
    /// 废纸篓里的卡片：回车是恢复，右键菜单只有「恢复 / 彻底删除」
    var isTrashed = false
    var onRestore: (() -> Void)? = nil
    var onDeletePermanently: (() -> Void)? = nil
    /// 悬浮置顶 / 取消悬浮置顶（钉在屏幕最前）
    var onToggleFloating: (() -> Void)? = nil
    var isFloatingPinned = false
    /// 拖动功能卡片里的滑条（亮度、音量）：传新的数值，实时生效
    var onAdjustSlider: ((Double) -> Void)? = nil

    /// 这一个实例是不是只用来「被画成位图」（见 `CardBitmap`）：是的话只画纸面和正文，不挂手势、菜单、动画
    var bitmapSource = false
    /// 这张卡片的纸面 + 正文，画好之后存下的位图。卡片流滚动时只是挪这张图
    @State private var face: CGImage?
    @State private var hovering = false
    @State var thumbnail: NSImage?
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.highlightTerms) var highlightTerms

    static let width: CGFloat = 200
    static let height: CGFloat = 262
    static let corner: CGFloat = 18
    private var corner: CGFloat { Self.corner }

    private var accent: Color {
        if let category { return Palette.color(hex: category.colorHex) }
        if entry.isAction { return Palette.action }
        if case .clip(let item) = entry { return Palette.color(for: item.kind) }
        return .accentColor
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    var body: some View {
        if bitmapSource {
            paper
        } else {
            interactive
        }
    }

    private var interactive: some View {
        card
            // 正文成了一张图，读屏软件得有文字可读
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(entry.headline)，\(entry.displayBody)"))
            .contentShape(shape)
            // 默认 Linux 式：单击只选中，双击才复制；动作卡片双击执行。设置里可以改成单击直接粘贴
            .onTapGesture(count: 2) { handleClick(doubleClick: true) }
            .onTapGesture { handleClick(doubleClick: false) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onActivate() }
            .overlay(alignment: .bottom) {
                if hovering, isSelected, !entry.isAction, !isTrashed {
                    pastePill
                        .padding(.bottom, 38)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .animation(Motion.quick, value: hovering)
            .contextMenu {
            if isTrashed {
                Button("恢复到历史最前面") { (onRestore ?? onActivate)() }
                Divider()
                Button("彻底删除", role: .destructive) { (onDeletePermanently ?? onDelete)() }
            } else {
            Button("粘贴") { onActivate() }
            if case .clip = entry {
                Button("以纯文本粘贴") { onPastePlain() }
                if let onPasteTransform {
                    Menu("转换并粘贴") {
                        ForEach(Array(TextTransform.grouped.enumerated()), id: \.element) { offset, transform in
                            // 同一组的变换排在一起，组与组之间加分隔线
                            if offset > 0, transform.group != TextTransform.grouped[offset - 1].group {
                                Divider()
                            }
                            Button(transform.title) { onPasteTransform(transform) }
                        }
                    }
                }
                if entry.canPasteAsFile, let onPasteAsFile {
                    Button("粘贴为文件（生成文件卡片）") { onPasteAsFile() }
                }
                if entry.canSaveToDisk, let onSaveToDirectory {
                    Button("保存到指定目录…") { onSaveToDirectory() }
                }
                Button("复制") { onCopy() }
                if markedCount > 1, let onMergeCopy, let onAddMarkedToStack {
                    Button("合并复制 \(markedCount) 张") { onMergeCopy() }
                    Button("全部加入粘贴队列") { onAddMarkedToStack() }
                }
                if markedCount > 1, let onDeleteMarked {
                    Button("删除已选 \(markedCount) 张", role: .destructive) { onDeleteMarked() }
                }
                if case .clip(let item) = entry, item.kind == .text || item.kind == .richText,
                   let onToggleSnippet {
                    Button(item.snippet ? "取消片段" : "存为片段") { onToggleSnippet() }
                }
                if case .clip(let item) = entry, let onToggleSecret {
                    Button(item.secret ? "取消 Secret" : "标记为 Secret") { onToggleSecret() }
                }
                if stackPosition == nil {
                    if let onAddToStack {
                        Button("加入粘贴栈") { onAddToStack() }
                    }
                } else if let onRemoveFromStack {
                    Button("移出粘贴栈") { onRemoveFromStack() }
                }
            }
            Divider()
            if case .clip(let item) = entry, !allCategories.isEmpty, let onToggleCategory {
                Menu("板块") {
                    ForEach(allCategories) { category in
                        Button {
                            onToggleCategory(category)
                        } label: {
                            if item.categoryList.contains(category.id) {
                                Label(category.name, systemImage: "checkmark")
                            } else {
                                Text(category.name)
                            }
                        }
                    }
                }
            }
            Button("预览") { onPreview() }
            if let onAskAI, case .clip(let item) = entry, !item.secret, !item.body.isEmpty {
                Menu("用 AI 处理") {
                    ForEach(AIPromptTemplate.allCases) { template in
                        Button(template.title) { onAskAI(template) }
                    }
                }
            }
            if case .clip = entry {
                if let onToggleFloating {
                    Button(isFloatingPinned ? "取消悬浮置顶" : "悬浮置顶（总在最前）") { onToggleFloating() }
                }
            }
            if case .actionTemplate = entry {
            } else {
                Button("置顶 / 取消置顶") { onPin() }
            }
            Divider()
            if case .actionTemplate = entry {
            } else {
                Button("删除", role: .destructive) { onDelete() }
            }
            }
        }
        .task(id: imageKey) { await loadThumbnail() }
    }

    private var card: some View {
        let dark = colorScheme == .dark
        return ZStack {
            // 压在卡片下面的那张纸：烘好的位图（见 CardDecor），不占卡片布局
            Color.clear
                .frame(width: Self.width, height: Self.height)
                .background { Image(nsImage: CardDecor.underlay(evenIndex: index.isMultiple(of: 2), dark: dark)) }

            paper
            // 这几层只在看得见的时候才存在（Paste 的行视图只画当前用得上的图层）：
            // 没选中的卡片不挂带模糊的选中环，指针不在上面就不挂边缘高光。
            // 滑动时屏幕上的卡片基本都是这个状态，每张少两三个图层
            .overlay {
                if hovering {
                    edgeLight.transition(.opacity)
                        .animation(Motion.quick, value: hovering)
                }
            }
            .tuned(!PanelTuning.cardHover) { $0.overlay(edgeLight) }
            .overlay {
                if isSelected { selectedRing.transition(.opacity) }
            }
            // 便签纸：一条半透明胶带从卡片顶边贴过来
            .overlay(alignment: .top) {
                if isNoteKind {
                    Image(nsImage: CardTape.image).offset(y: -4).allowsHitTesting(false)
                }
            }
        }
        // 两层投影都是按卡片轮廓预先烘好的位图（见 CardShadow）。卡片选中、悬停时在动，
        // 动的只是位图，不用每一帧重新算一遍高斯模糊；放在 background 里，不占布局。
        // 贴着卡片的接触阴影 + 环境阴影一直在；选中抬起时那层柔影（内缩 2，下移 10）淡入
        .background {
            ZStack {
                Image(nsImage: CardShadow.resting)
                if isSelected {
                    Image(nsImage: CardShadow.lifted).opacity(0.34).transition(.opacity)
                }
            }
            .allowsHitTesting(false)
        }
        .scaleEffect(isSelected ? 1.028 : 1)
        .offset(y: isSelected ? -10 : 0)
        // 悬停本身会选中，抬卡只跟随 isSelected，避免两个动画同时改同一批属性。
        // 选中环、抬起时那层柔影的淡入淡出也归这里管
        .animation(Motion.spring, value: isSelected)
        .onHover { isHovering in
            hovering = isHovering
            if isHovering { onHover() }
        }
        // 进面板时把纸面和正文画成位图（见 CardBitmap）。之后卡片流滚动、这张卡被选中抬起，
        // 都只是在挪一张图，不用每一帧重排文字、重画图标和阴影。
        // 边缘高光、选中环、胶带、「粘贴」按钮在位图外面，照常响应交互
        .task(id: CardBitmap.Key(self)) { face = CardBitmap.render(self) }
    }

    /// 纸面 + 正文：有现成的位图就贴位图，否则（刚出现、还没画好的那一两帧）直接画
    private var paper: some View {
        Group {
            // 先看这张卡自己存的，再查全局缓存：滚进屏幕之前就画好的，第一帧直接贴图
            if let face = face ?? CardBitmap.cached(CardBitmap.Key(self)), !bitmapSource {
                Image(decorative: face, scale: CardBitmap.scale)
                    .frame(width: Self.width, height: Self.height)
            } else {
                VStack(spacing: 0) {
                    header
                    content
                    footer
                }
                .frame(width: Self.width, height: Self.height)
                .background { Image(nsImage: CardDecor.surface(kind: clipKind, dark: colorScheme == .dark)).resizable() }
            }
        }
        .clipShape(shape)
    }

    /// 选中：一圈极细高光边 + 柔和光晕，替换原先 3.5pt 粗描边
    private var selectedRing: some View {
        ZStack {
            shape.strokeBorder(Color.white.opacity(0.55), lineWidth: 1)
            shape.strokeBorder(accent.opacity(0.55), lineWidth: 1).blur(radius: 3)
            shape.strokeBorder(accent.opacity(0.95), lineWidth: 1.5)
        }
        .allowsHitTesting(false)
    }

    /// 玻璃边缘高光：1px 内描边让卡片“立”起来
    private var edgeLight: some View {
        shape
            .strokeBorder(
                LinearGradient(colors: [.white.opacity(hovering ? 0.45 : 0.3), .white.opacity(0.06)],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.75
            )
            .allowsHitTesting(false)
            .animation(Motion.quick, value: hovering)
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(entry.headline)
                    if entry.isPinned {
                        Image(systemName: "pin.fill").font(.system(size: 11))
                            .transition(.scale.combined(with: .opacity))
                    }
                    if let stackPosition {
                        Text("栈 \(stackPosition)")
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.white.opacity(0.24)))
                    }
                }
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .shadow(color: .black.opacity(0.22), radius: 0.5, y: 1)
                Text(entry.subtitle)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .lineLimit(1)
                    .opacity(0.92)
            }
            Spacer(minLength: 0)
            cornerIcon
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            // 页头的彩色卡纸：烘好的贴图。底部 12pt 是投在纸面上的影子，不跟着页头高度拉伸
            Image(nsImage: CardDecor.header(accent: accent, dark: colorScheme == .dark))
                .resizable(capInsets: EdgeInsets(top: 0, leading: 0, bottom: 12, trailing: 0), resizingMode: .stretch)
                .padding(.bottom, -12)
        }
    }

    // MARK: - 正文

    @ViewBuilder
    private var content: some View {
        switch entry {
        case .clip(let item) where item.secret:
            VStack(spacing: 8) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(.secondary)
                Text("Secret")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .clip(let item) where item.kind == .image:
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .padding(10)
                Group {
                    if let thumbnail = thumbnail ?? (bitmapSource ? thumbnailSource() : nil) {
                        Image(nsImage: thumbnail).resizable().scaledToFit()
                            .transition(.opacity)
                    } else {
                        // 不用 ProgressView：原生的控件没法和别的内容画在同一层
                        Image(systemName: "photo")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(14)
            }
            .frame(maxHeight: .infinity)

        case .clip(let item) where item.kind == .color:
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(hex: item.colorHex ?? "#000000"))
                    .frame(maxWidth: .infinity)
                    .frame(height: 92)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                    .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
                Text(item.colorHex ?? "")
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)

        case .clip(let item) where item.kind == .pdf:
            VStack(spacing: 8) {
                Image(systemName: "doc.richtext.fill")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(accent)
                    .symbolRenderingMode(.hierarchical)
                Text(item.footer)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)

        case .clip(let item) where item.kind == .file:
            VStack(spacing: 8) {
                Image(nsImage: icon(for: item))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 64, height: 64)
                Text(item.displayBody)
                    .font(.system(size: 13))
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)

        case .clip(let item):
            // 搜索时把命中的词标出来，一眼能看到这张卡为什么被搜到
            SearchHighlight.text(item.displayBody, terms: highlightTerms)
                .font(.system(size: 15))
                .lineLimit(9)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .textSelection(.disabled)

        case .actionTemplate(let def), .actionCard(_, let def):
            ActionCardFace(definition: def, state: state, isSelected: isSelected, accent: accent) { fraction in
                // 滑条拖到哪就是哪：按范围和步长取整，交给界面实时生效
                guard let parameter = def.parameter else { return }
                let raw = parameter.minValue + fraction * (parameter.maxValue - parameter.minValue)
                let stepped = (raw / parameter.step).rounded() * parameter.step
                onAdjustSlider?(min(max(stepped, parameter.minValue), parameter.maxValue))
            }
        }
    }

    // MARK: - 底部

    /// 功能卡片被选中、上面又有滑条的时候，页脚改成一言操作提示
    private var footerText: String {
        if isSelected, case .actionTemplate = entry, let parameter = entry.definition?.parameter,
           parameter.kind == .number {
            return "↑ ↓ 调整 · ⇧ ×10 · ← → 换卡片"
        }
        return entry.footer
    }

    private var footer: some View {
        HStack(spacing: 6) {
            Text(footerText)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(PaperStyle.footer(dark: colorScheme == .dark))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(PaperStyle.separator(dark: colorScheme == .dark))
                .frame(height: 0.5)
        }
    }

    // MARK: - 右上角

    @ViewBuilder
    private var cornerIcon: some View {
        switch entry {
        case .clip(let item):
            SourceAppIcon(item: item, size: 38, prepared: bitmapSource ? iconSource(item) : nil)
        case .actionTemplate, .actionCard:
            // 功能卡片的符号在正面正中，右上角不再重复一个；位置照旧留着，标题不和别的卡片错位
            Color.clear.frame(width: 38, height: 38)
        }
    }

    // MARK: - 点击

    private func handleClick(doubleClick: Bool) {
        let extending = NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift)
        switch entry.clickIntent(doubleClick: doubleClick, singleClickPastes: singleClickPastes, extending: extending) {
        case .select: onSelect(NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift))
        case .copy: onCopy()
        case .activate: onActivate()
        }
    }

    /// 悬停时出现的「粘贴」小按钮：单击只选中之后，鼠标粘贴从这里走
    private var pastePill: some View {
        Button(action: onActivate) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down.to.line.compact")
                    .font(.system(size: 9.5, weight: .bold))
                Text("粘贴")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .frame(height: 24)
            .background(Capsule().fill(accent.opacity(0.94)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.25), lineWidth: 0.6))
            .shadow(color: accent.opacity(0.28), radius: 6, y: 2)
        }
        .buttonStyle(PressFeedbackButtonStyle())
        .help("粘贴这张卡片（也可以按 ↩）")
    }

    // MARK: - 辅助

    private var isNoteKind: Bool {
        guard case .clip(let item) = entry else { return false }
        return item.kind == .text || item.kind == .link || item.kind == .richText
    }

    /// 便签顶边的那条胶带：撕口形状、旋转、投影都烘进一张位图（四周留 12pt，放投影和旋转后多出来的角）
    @MainActor
    private enum CardTape {
        static let image: NSImage = {
            let size = NSSize(width: 78 + 24, height: 16 + 24)
            let renderer = ImageRenderer(content: Rectangle()
                .fill(LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.09)],
                                     startPoint: .top, endPoint: .bottom))
                .overlay(alignment: .top) {
                    Rectangle().fill(.white.opacity(0.35)).frame(height: 0.6)
                }
                .mask(TornTapeShape())
                .frame(width: 78, height: 16)
                .rotationEffect(.degrees(-5))
                .shadow(color: .black.opacity(0.08), radius: 1.2, y: 0.8)
                .padding(12)
                .frame(width: size.width, height: size.height))
            renderer.scale = 2
            return renderer.cgImage.map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size)
        }()
    }

    private var clipKind: ClipKind? {
        if case .clip(let item) = entry { return item.kind }
        return nil
    }

    /// 缩略图的缓存键：图片文件名。换了文件才重新加载缩略图
    private var imageKey: String? {
        if case .clip(let item) = entry, item.kind == .image { return item.imageFileName }
        return nil
    }

    private func icon(for item: ClipItem) -> NSImage {
        MainActor.assumeIsolated {
            item.filePaths.first.map { SourceIconProvider.shared.fileIcon(for: $0) }
                ?? NSWorkspace.shared.icon(for: .item)
        }
    }

    /// 画位图时同步取来源图标（取过一次就有缓存）
    private func iconSource(_ item: ClipItem) -> NSImage? {
        MainActor.assumeIsolated { SourceIconProvider.shared.icon(for: item) }
    }

    /// 画位图时同步取缩略图（取过一次就有缓存）
    private func thumbnailSource() -> NSImage? {
        guard let imageKey else { return nil }
        return MainActor.assumeIsolated { ThumbnailProvider.shared.thumbnail(fileName: imageKey, maxPixel: Self.width) }
    }

    private func loadThumbnail() async {
        guard let imageKey, case .clip(let item) = entry, item.kind == .image else { return }
        let fileName = imageKey
        let maxPixel = Self.width
        let image = await Task.detached(priority: .userInitiated) {
            ThumbnailProvider.shared.thumbnail(fileName: fileName, maxPixel: maxPixel)
        }.value
        if entry.id == self.entry.id {
            withAnimation(Motion.quick) { thumbnail = image }
        }
    }
}

/// 页头的彩色卡纸：渐变、纸纤维、顶部受光、与纸面的接缝、投在纸面上的影子。
/// 平时不在卡片里直接画它，而是交给 `CardDecor` 烘成一张贴图
private struct HeaderBackdrop: View {
    let accent: Color
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(spacing: 0) {
            LinearGradient(
                stops: [
                    .init(color: accent.opacity(0.92), location: 0),
                    .init(color: accent, location: 0.55),
                    .init(color: accent.opacity(0.88), location: 1),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .overlay {
                // 页头也是纸：同样的纤维，颜色更深一点，像一张彩色卡纸
                Image(nsImage: PaperTexture.grain)
                    .resizable(resizingMode: .tile)
                    .opacity(colorScheme == .dark ? 0.20 : 0.26)
                    .blendMode(.softLight)
            }
            .overlay(alignment: .top) {
                // 顶部受光
                LinearGradient(colors: [.white.opacity(0.16), .clear], startPoint: .top, endPoint: .center)
                    .blendMode(.plusLighter)
            }
            .overlay(alignment: .bottom) {
                // 页头与纸面的接缝：上亮下暗，像压出来的一道槽
                VStack(spacing: 0) {
                    Rectangle().fill(.white.opacity(0.18)).frame(height: 0.8)
                    Rectangle().fill(.black.opacity(0.18)).frame(height: 0.8)
                }
            }
            // 页头投在纸面上的影子，让卡纸有厚度。这 12pt 落在页头外面，
            // 所以整个背景向下多画 12pt（调用处用负的内边距把它挪回页头底下）
            LinearGradient(colors: [.black.opacity(0.16), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 12)
        }
    }
}

/// 卡片上不随交互改变的装饰层：纸面、页头的彩色卡纸、压在下面的那张纸。
/// 按「种类 / 颜色 × 深浅」各烘一张位图（每张不到 3 毫秒，按需烘、之后一直复用）。
/// 原来每一帧都要重新画纸纹、混合、模糊；卡片动的时候现在只是贴几张图
@MainActor
enum CardDecor {
    private struct Key: Hashable {
        let layer: String
        let kind: ClipKind?
        let color: Color?
        let dark: Bool
        /// 底纸有两种：奇偶位置各朝一边微微歪
        let alternates: Bool
    }
    private static var images: [Key: NSImage] = [:]
    /// 烘页头用的高度。实际页头比它高一点或矮一点，由贴图拉伸补齐
    private static let headerHeight: CGFloat = 64
    /// 底纸四周的余量：放得下它的投影
    static let underlayMargin: CGFloat = 10

    static func surface(kind: ClipKind?, dark: Bool) -> NSImage {
        bake(Key(layer: "surface", kind: kind, color: nil, dark: dark, alternates: false),
             size: NSSize(width: ClipCard.width, height: ClipCard.height)) { PaperSurface(kind: kind) }
    }

    static func header(accent: Color, dark: Bool) -> NSImage {
        bake(Key(layer: "header", kind: nil, color: accent, dark: dark, alternates: false),
             size: NSSize(width: ClipCard.width, height: headerHeight)) { HeaderBackdrop(accent: accent) }
    }

    static func underlay(evenIndex: Bool, dark: Bool) -> NSImage {
        let size = NSSize(width: ClipCard.width + underlayMargin * 2, height: ClipCard.height + underlayMargin * 2)
        return bake(Key(layer: "underlay", kind: nil, color: nil, dark: dark, alternates: !evenIndex), size: size) {
            PaperUnderlay(corner: ClipCard.corner, index: evenIndex ? 0 : 1).padding(underlayMargin)
        }
    }

    private static func bake<V: View>(_ key: Key, size: NSSize, _ content: () -> V) -> NSImage {
        if let cached = images[key] { return cached }
        let renderer = ImageRenderer(content: content()
            .environment(\.colorScheme, key.dark ? .dark : .light)
            .frame(width: size.width, height: size.height))
        renderer.scale = 2
        let image = renderer.cgImage.map { NSImage(cgImage: $0, size: size) } ?? NSImage(size: size)
        images[key] = image
        return image
    }
}

/// 卡片的投影。卡片轮廓是固定的（200×262、圆角 18），所以投影可以预先烘成位图：
/// 启动时让 SwiftUI 自己渲染一次（模糊、偏移、浓度和原来挂在卡片上的 .shadow / .blur 一模一样），
/// 之后卡片选中、悬停时动的只是两张位图，不用每一帧重新算高斯模糊
@MainActor
enum CardShadow {
    /// 位图四周留的边：放得下最大的那层柔影（模糊半径 14、下移 10）
    private static let margin: CGFloat = 40
    /// 2 倍图够了：模糊的边缘用不着更高
    private static let scale: CGFloat = 2

    private static var size: NSSize { NSSize(width: ClipCard.width + margin * 2, height: ClipCard.height + margin * 2) }
    private static var cardRect: NSRect { NSRect(x: margin, y: margin, width: ClipCard.width, height: ClipCard.height) }
    private static var outline: RoundedRectangle { RoundedRectangle(cornerRadius: ClipCard.corner, style: .continuous) }

    /// 贴着卡片的接触阴影 + 大范围的环境阴影
    static let resting: NSImage = render(
        outline
            .fill(.white)
            .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
            .shadow(color: .black.opacity(0.08), radius: 8, y: 5),
        knockOut: true
    )

    /// 选中抬起时的柔影：模糊的黑色剪影，内缩 2 免得卡片抗锯齿的边缘漏出黑边
    static let lifted: NSImage = render(
        outline
            .fill(.black)
            .padding(2)
            .blur(radius: 14)
            .offset(y: 10),
        knockOut: false
    )

    /// 把「卡片轮廓 + 投影」画在一张四周留边的位图里，卡片轮廓落在正中
    private static func render<V: View>(_ shape: V, knockOut: Bool) -> NSImage {
        let canvas = size
        let renderer = ImageRenderer(content: shape
            .frame(width: ClipCard.width, height: ClipCard.height)
            .offset(x: cardRect.minX, y: cardRect.minY)
            .frame(width: canvas.width, height: canvas.height, alignment: .topLeading))
        renderer.scale = scale
        guard let image = renderer.cgImage else { return NSImage(size: canvas) }
        guard knockOut, let context = CGContext(data: nil, width: image.width, height: image.height,
                                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return NSImage(cgImage: image, size: canvas)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        // 换成 SwiftUI 的坐标系（原点在左上、单位是 pt），直接用卡片轮廓去抠
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: canvas.height)
        context.scaleBy(x: 1, y: -1)
        context.addPath(outline.path(in: cardRect).cgPath)
        context.clip()
        // 中间那块实心的抠掉：它会被卡片盖住，留着的话圆角处会露出一圈白边
        context.clear(CGRect(origin: .zero, size: canvas))
        guard let knocked = context.makeImage() else { return NSImage(cgImage: image, size: canvas) }
        return NSImage(cgImage: knocked, size: canvas)
    }
}

/// 把卡片的纸面和正文画成位图：每张卡片只画一次，滚动时只挪图层。
///
/// 画一张要几毫秒，所以每张只画一次，之后按内容缓存；内容、外观、搜索高亮变了才重画。
/// 会动的部分（选中环、边缘高光、悬停时的「粘贴」按钮）不在这里，仍然由 `ClipCard` 实时画
@MainActor
enum CardBitmap {
    struct Key: Hashable {
        let entry: CardEntry
        /// 位图里和位置有关的只有压在下面的那张纸（单双数交替），所以只记单双，不记完整序号：
        /// 否则新复制一张、后面全部顺延一位，整条卡片流都得重画
        let evenIndex: Bool
        let terms: [String]
        let dark: Bool
        let hasThumbnail: Bool

        @MainActor
        init(_ card: ClipCard) {
            self.init(entry: card.entry, evenIndex: card.index.isMultiple(of: 2),
                      terms: card.prefetchTerms ?? card.highlightTerms,
                      dark: card.prefetchIsDark ?? (card.colorScheme == .dark),
                      hasThumbnail: card.thumbnail != nil)
        }

        init(entry: CardEntry, evenIndex: Bool, terms: [String], dark: Bool, hasThumbnail: Bool = false) {
            self.entry = entry; self.evenIndex = evenIndex; self.terms = terms; self.dark = dark
            self.hasThumbnail = hasThumbnail
        }
    }

    /// 位图的倍率。2 倍在 Retina 上是原色原样，在普通屏上缩小显示
    static let scale: CGFloat = 2

    private static var cache: [Key: CGImage] = [:]
    /// 一张 400×524 的位图不到 1 MB，留 150 张足够把整条卡片流来回滚
    private static let limit = 150

    /// 这张卡片要不要走位图。动作卡片有实时读数、悬停时符号还会「呼吸」，保持实时画
    static func applies(to entry: CardEntry) -> Bool { !entry.isAction }

    static func cached(_ key: Key) -> CGImage? { cache[key] }

    /// 提前把将要滚进屏幕的卡片画好（`NSTableView` / `NSCollectionView` 也是备好行视图再露出）。
    /// 画在主线程上，一次一张、画完让一拍，不和正在进行的滑动抢时间；范围变了就作废重来
    static func prefetch(_ cards: [ClipCard]) {
        // 离屏幕上那一段越近越先画
        let pending = cards.filter { applies(to: $0.entry) && cache[Key($0)] == nil }
        guard !pending.isEmpty else { return }
        generation += 1
        let mine = generation
        Task { @MainActor in
            for card in pending {
                guard mine == generation else { return }
                _ = CardBitmap.render(card)
                try? await Task.sleep(for: .milliseconds(3))
            }
        }
    }
    private static var generation = 0

    /// 给 `prefetch` 生成「只用来被画」的卡片：回调不会被调用。
    /// 外观、搜索高亮词照屏幕上那些卡片的样子给，缓存键才对得上
    static func prefetchSource(index: Int, entry: CardEntry, category: ClipCategory?,
                               terms: [String], dark: Bool) -> ClipCard {
        ClipCard(entry: entry, state: nil, index: index, isSelected: false,
                 onHover: {}, onSelect: { _ in }, onActivate: {}, onPreview: {}, onCopy: {},
                 onPastePlain: {}, onPin: {}, onDelete: {}, category: category,
                 prefetchTerms: terms, prefetchIsDark: dark)
    }

    static func render(_ card: ClipCard) -> CGImage? {
        guard applies(to: card.entry) else { return nil }
        let key = Key(card)
        if let cached = cache[key] { return cached }
        var source = card
        source.bitmapSource = true
        let renderer = ImageRenderer(content: source
            .frame(width: ClipCard.width, height: ClipCard.height)
            .environment(\.highlightTerms, key.terms)
            .environment(\.colorScheme, key.dark ? .dark : .light))
        renderer.scale = scale
        guard let image = renderer.cgImage else { return nil }
        if cache.count >= limit { cache.removeAll(keepingCapacity: true) }
        cache[key] = image
        return image
    }
}

extension ClipCard: Equatable {
    /// 回调不参与比较：它们只依赖 entry 和同一个视图模型，entry 没变回调就没变。
    ///
    /// 不写这个的话，闭包每次都是新的，SwiftUI 会认定每一张卡片都变了：
    /// 选中项一动（鼠标扫过、按方向键），屏幕上所有卡片全部重新求值、重新排版
    static func == (lhs: ClipCard, rhs: ClipCard) -> Bool {
        lhs.entry == rhs.entry && lhs.state == rhs.state && lhs.index == rhs.index
            && lhs.isSelected == rhs.isSelected && lhs.stackPosition == rhs.stackPosition
            && lhs.category == rhs.category && lhs.allCategories == rhs.allCategories
            && lhs.markedCount == rhs.markedCount && lhs.singleClickPastes == rhs.singleClickPastes
            && lhs.isTrashed == rhs.isTrashed && lhs.isFloatingPinned == rhs.isFloatingPinned
    }
}

/// 按压回弹的按钮样式
/// 卡片上的开关指示：胶囊 + 滑动圆点
struct TogglePill: View {
    let isOn: Bool
    let accent: Color

    var body: some View {
        HStack(spacing: 0) {
            if isOn { Spacer(minLength: 0) }
            Circle()
                .fill(.white)
                .frame(width: 18, height: 18)
                .shadow(color: .black.opacity(0.18), radius: 1.5, y: 0.5)
                .padding(2)
            if !isOn { Spacer(minLength: 0) }
        }
        .frame(width: 46, height: 22)
        .background(Capsule().fill(isOn ? accent : Color.primary.opacity(0.16)))
        .animation(Motion.spring, value: isOn)
    }
}


/// 撕下来的胶带：两端是不规则的断口，不是圆角矩形。
struct TornTapeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let teeth = 5
        let step = rect.height / CGFloat(teeth)
        path.move(to: CGPoint(x: 1.5, y: 0))
        path.addLine(to: CGPoint(x: rect.maxX, y: 0))
        for i in 1...teeth {
            let depth: CGFloat = i.isMultiple(of: 2) ? 2.2 : 0.4
            path.addLine(to: CGPoint(x: rect.maxX - depth, y: step * CGFloat(i)))
        }
        path.addLine(to: CGPoint(x: 1.5, y: rect.maxY))
        for i in stride(from: teeth - 1, through: 0, by: -1) {
            let depth: CGFloat = i.isMultiple(of: 2) ? 2.2 : 0.4
            path.addLine(to: CGPoint(x: 1.5 + depth, y: step * CGFloat(i)))
        }
        path.closeSubpath()
        return path
    }
}

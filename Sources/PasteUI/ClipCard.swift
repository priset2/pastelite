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
    var allCategories: [ClipCategory] = []
    var onToggleCategory: ((ClipCategory) -> Void)? = nil
    var onToggleSnippet: (() -> Void)? = nil
    var onToggleSecret: (() -> Void)? = nil
    var markedCount: Int = 0
    var onMergeCopy: (() -> Void)? = nil
    var onAddMarkedToStack: (() -> Void)? = nil
    var onDeleteMarked: (() -> Void)? = nil
    var onPasteAsFile: (() -> Void)? = nil
    /// 设置里开了「单击直接粘贴」
    var singleClickPastes: Bool = false

    @State private var hovering = false
    @State private var thumbnail: NSImage?
    @Environment(\.colorScheme) private var colorScheme

    static let width: CGFloat = 200
    static let height: CGFloat = 262
    private let corner: CGFloat = 18

    private var accent: Color {
        if let category { return Palette.color(hex: category.colorHex) }
        if entry.isAction { return Palette.action }
        if case .clip(let item) = entry { return Palette.color(for: item.kind) }
        return .accentColor
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    var body: some View {
        card
            .contentShape(shape)
            // 默认 Linux 式：单击只选中，双击才复制；动作卡片双击执行。设置里可以改成单击直接粘贴
            .onTapGesture(count: 2) { handleClick(doubleClick: true) }
            .onTapGesture { handleClick(doubleClick: false) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onActivate() }
            .overlay(alignment: .bottom) {
                if hovering, isSelected, !entry.isAction {
                    pastePill
                        .padding(.bottom, 38)
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }
            }
            .animation(Motion.quick, value: hovering)
            .contextMenu {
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
                    Button("粘贴为文件") { onPasteAsFile() }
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
        .task(id: imageKey) { await loadThumbnail() }
    }

    private var card: some View {
        ZStack {
            // 抬起的投影单独一层：模糊半径固定，只动透明度，避免逐帧重算高斯模糊
            // 柔和落影：模糊的黑色剪影，内缩 2pt 避免卡片抗锯齿边缘漏出黑边
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.black)
                .padding(2)
                .blur(radius: 14)
                .offset(y: 10)
                .opacity(isSelected ? 0.34 : 0)
                .allowsHitTesting(false)

            PaperUnderlay(corner: corner, index: index)

            VStack(spacing: 0) {
                header
                content
                footer
            }
            .frame(width: Self.width, height: Self.height)
            .background(PaperSurface(kind: clipKind))
            .clipShape(shape)
            .overlay(edgeLight)
            .overlay(selectedRing)
            // 便签纸：一条半透明胶带从卡片顶边贴过来
            .overlay(alignment: .top) {
                if isNoteKind {
                    tape.offset(y: -4)
                }
            }
        }
        // 把整张卡先合成一层，缩放动画只重采样一次，不再逐帧重画纸纹与文字
        .compositingGroup()
        // 静态接触阴影 + 静态环境阴影；选中阴影由上面那层淡入
        .shadow(color: .black.opacity(0.06), radius: 2, y: 1)
        .shadow(color: .black.opacity(0.08), radius: 8, y: 5)
        .scaleEffect(isSelected ? 1.028 : 1)
        .offset(y: isSelected ? -10 : 0)
        // 悬停本身会选中，抬卡只跟随 isSelected，避免两个动画同时改同一批属性
        .animation(Motion.spring, value: isSelected)
        .onHover { isHovering in
            hovering = isHovering
            if isHovering { onHover() }
        }
    }

    /// 选中：一圈极细高光边 + 柔和光晕，替换原先 3.5pt 粗描边
    private var selectedRing: some View {
        ZStack {
            shape.strokeBorder(Color.white.opacity(0.55), lineWidth: 1)
            shape.strokeBorder(accent.opacity(0.55), lineWidth: 1).blur(radius: 3)
            shape.strokeBorder(accent.opacity(0.95), lineWidth: 1.5)
        }
        .opacity(isSelected ? 1 : 0)
        .allowsHitTesting(false)
        .animation(Motion.spring, value: isSelected)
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
        .background(
            LinearGradient(
                stops: [
                    .init(color: accent.opacity(0.92), location: 0),
                    .init(color: accent, location: 0.55),
                    .init(color: accent.opacity(0.88), location: 1),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
        )
        .overlay {
            // 页头也是纸：同样的纤维，颜色更深一点，像一张彩色卡纸
            Image(nsImage: PaperTexture.grain)
                .resizable(resizingMode: .tile)
                .opacity(colorScheme == .dark ? 0.20 : 0.26)
                .blendMode(.softLight)
                .allowsHitTesting(false)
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
        .overlay(alignment: .bottom) {
            // 页头投在纸面上的影子，让卡纸有厚度
            LinearGradient(colors: [.black.opacity(0.16), .clear],
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 12)
                .offset(y: 12)
                .allowsHitTesting(false)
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
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFit()
                            .transition(.opacity)
                    } else {
                        ProgressView()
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
            Text(item.displayBody)
                .font(.system(size: 15))
                .lineLimit(9)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .textSelection(.disabled)

        case .actionTemplate(let def), .actionCard(_, let def):
            VStack(spacing: 12) {
                if let parameter = def.parameter {
                    Image(systemName: def.symbol)
                        .font(.system(size: 22, weight: .regular))
                        .foregroundStyle(accent.opacity(0.85))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(accent.opacity(0.10)))
                        .breatheSymbol(isActive: hovering)

                    switch parameter.kind {
                    case .toggle where state == nil && def.stateNeedsConsent:
                        Text("需要授权")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.secondary)
                    case .toggle:
                        Text(parameter.text(state ?? parameter.defaultValue))
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .contentTransition(.numericText())
                        TogglePill(isOn: (state ?? parameter.defaultValue).boolValue ?? false, accent: accent)
                    case .choice:
                        Text(parameter.text(state ?? parameter.defaultValue))
                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .contentTransition(.opacity)
                    case .number:
                        Text(parameter.text(state ?? parameter.defaultValue))
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                    }
                } else {
                    Image(systemName: def.symbol)
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(accent)
                        .symbolRenderingMode(.hierarchical)
                        .breatheSymbol(isActive: hovering)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
        }
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 6) {
            Text(entry.footer)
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
            SourceAppIcon(item: item, size: 38)
        case .actionTemplate(let def), .actionCard(_, let def):
            Image(systemName: def.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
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
        .buttonStyle(.plain)
        .help("粘贴这张卡片（也可以按 ↩）")
    }

    // MARK: - 辅助

    private var isNoteKind: Bool {
        guard case .clip(let item) = entry else { return false }
        return item.kind == .text || item.kind == .link || item.kind == .richText
    }

    private var tape: some View {
        Rectangle()
            .fill(
                LinearGradient(colors: [.white.opacity(0.24), .white.opacity(0.09)],
                               startPoint: .top, endPoint: .bottom)
            )
            .overlay(alignment: .top) {
                Rectangle().fill(.white.opacity(0.35)).frame(height: 0.6)
            }
            .mask(TornTapeShape())
            .frame(width: 78, height: 16)
            .rotationEffect(.degrees(-5))
            .shadow(color: .black.opacity(0.08), radius: 1.2, y: 0.8)
            .allowsHitTesting(false)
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

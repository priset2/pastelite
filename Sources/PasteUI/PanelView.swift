import SwiftUI
import PasteCore
import PasteInfra

/// 底部浮层面板：搜索栏 + 横向卡片流 + 底部提示
/// 滚动几何用引用类型存：滚动过程中每帧都变，不能进 @State 触发整块重绘
private final class ScrollMetrics {
    var offset: CGFloat = 0
    var width: CGFloat = 1200
}

private struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

public struct PanelView: View {
    @ObservedObject var viewModel: PanelViewModel
    @FocusState private var searchFocused: Bool
    @State private var appeared = false
    @State private var metrics = ScrollMetrics()
    private var progress: Double { viewModel.presenceProgress }
    @Namespace private var chipNamespace
    @State private var isCreatingCategory = false
    @State private var newCategoryName = ""
    @FocusState private var newCategoryFocused: Bool
    @State private var renamingCategory: ClipCategory?
    @State private var renameText = ""

    public init(viewModel: PanelViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack(alignment: .top) {
            // 面板玻璃底
            Color.clear
                .liquidGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.04)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: 0.8
                        )
                        .allowsHitTesting(false)
                )
                .ignoresSafeArea()

            content
                .glassContainer(spacing: 6)
                .blur(radius: viewModel.previewEntry == nil ? 0 : 2)
                .scaleEffect(viewModel.previewEntry == nil ? 1 : 0.985)
                .animation(Motion.ambient, value: viewModel.previewEntry?.id)

            if viewModel.previewEntry != nil {
                Color.black.opacity(0.10)
                    .background(.ultraThinMaterial)
                    .ignoresSafeArea()
                    .transition(.opacity)
                    .zIndex(0.5)
                    .onTapGesture { viewModel.closePreview() }
            }

            if let entry = viewModel.previewEntry {
                previewLayer(entry)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
                    .zIndex(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if let notice = viewModel.notice {
                Text(notice)
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .liquidGlass(in: Capsule(), interactive: true, fallback: AnyShapeStyle(.thickMaterial))
                    .shadow(radius: 8, y: 3)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(2)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // 预览遮罩会 ignoresSafeArea 铺满窗口；统一裁成面板圆角，避免露出直角磨砂底
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        // 弹出/收起：缩放 + 上浮 + 清晰度一起插值，窗口本身直接上屏
        .scaleEffect(0.94 + 0.06 * progress, anchor: .bottom)
        .offset(y: (1 - progress) * 26)
        .opacity(min(1, progress * 1.9))
        .blur(radius: (1 - progress) * 8)
        .animation(progress > 0 ? Motion.reveal : Motion.exit, value: progress)
        .onAppear {
            searchFocused = true
            if progress > 0 { withAnimation(Motion.reveal) { appeared = true } }
        }
        .alert("重命名板块", isPresented: Binding(
            get: { renamingCategory != nil },
            set: { if !$0 { renamingCategory = nil } }
        )) {
            TextField("名称", text: $renameText)
            Button("保存") {
                if let category = renamingCategory {
                    viewModel.renameCategory(category, to: renameText)
                }
                renamingCategory = nil
            }
            Button("取消", role: .cancel) { renamingCategory = nil }
        }
        .onChange(of: progress) { _, value in
            if value > 0 {
                withAnimation(Motion.reveal) { appeared = true }
                searchFocused = true
            } else {
                appeared = false
                searchFocused = false
                isCreatingCategory = false
                newCategoryName = ""
            }
        }
    }

    /// 预览层。参数很多，单独拆出来，免得 body 太长拖慢类型检查
    private func previewLayer(_ entry: CardEntry) -> some View {
        PreviewOverlay(
            entry: entry,
            value: $viewModel.previewValue,
            isExecuting: viewModel.isExecuting,
            isPendingConfirmation: viewModel.pendingDestructiveID == entry.definition?.id,
            onClose: { viewModel.closePreview() },
            onConfirm: { viewModel.confirmPreview() },
            onCopy: { if case .clip(let item) = entry { viewModel.copy(item) } },
            onDelete: { viewModel.delete(entry) },
            onSaveText: { text in
                if case .clip(let item) = entry { viewModel.saveText(item, text: text) }
            },
            onSaveImage: { data, width, height in
                if case .clip(let item) = entry { viewModel.saveImage(item, pngData: data, width: width, height: height) }
            },
            onCreateText: { text in viewModel.createTextCard(text) },
            onPolish: { if case .clip(let item) = entry { viewModel.askAI(.polish, item: item) } },
            onSplitLinks: { if case .clip(let item) = entry { viewModel.splitLinks(item) } },
            needsStateRead: viewModel.previewNeedsStateRead,
            onRequestState: { viewModel.readConsentState() },
            onPasteAsFile: {
                if case .clip(let item) = entry { viewModel.pasteAsFile(item) }
            }
        )
    }

    private var content: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                searchBar
                aiEntryButton
                Spacer(minLength: 0)
            }
            categoryBar
                .padding(.horizontal, 32)
            cards
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            if viewModel.stackCount > 0 {
                stackPill
                    .padding(.trailing, 30)
                    .padding(.top, 2)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay(alignment: .topLeading) {
            if viewModel.isRecordingPaused {
                recordingPausedPill
                    .padding(.leading, 30)
                    .padding(.top, 2)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Motion.spring, value: viewModel.stackCount)
    }

    /// 粘贴栈入口：与搜索栏同高，只在栈非空时出现
    private var stackPill: some View {
        Button {
            viewModel.openStackWindow()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 11, weight: .semibold))
                Text("\(viewModel.stackCount)")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
            }
            .foregroundStyle(Palette.stack)
            .padding(.horizontal, 12)
            .frame(height: 46)
            .liquidGlass(in: Capsule(), interactive: true,
                         fallback: AnyShapeStyle(Palette.stack.opacity(0.12)))
            .overlay(Capsule().strokeBorder(Palette.stack.opacity(0.32), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help("粘贴队列")
        .contextMenu {
            Button("粘贴下一张") { viewModel.pasteNextFromStack() }
            Divider()
            Button("清空粘贴栈", role: .destructive) { viewModel.clearStack() }
        }
    }

    /// 暂停记录时的提示：这时候复制的东西不会进历史
    private var recordingPausedPill: some View {
        HStack(spacing: 6) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 11, weight: .semibold))
            Text("已暂停记录")
                .font(.system(size: 12, weight: .semibold))
        }
        .foregroundStyle(.orange)
        .padding(.horizontal, 12)
        .frame(height: 46)
        .liquidGlass(in: Capsule(), interactive: false,
                     fallback: AnyShapeStyle(Color.orange.opacity(0.12)))
        .overlay(Capsule().strokeBorder(Color.orange.opacity(0.32), lineWidth: 1))
        .help("新复制的内容不会进入历史。在菜单栏图标或设置里恢复记录。")
    }

    // MARK: - 搜索栏

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索", text: $viewModel.query)
                .textFieldStyle(.plain)
                .font(.system(size: 17))
                .focused($searchFocused)
            if !viewModel.query.isEmpty {
                Button { viewModel.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .padding(.horizontal, 16)
        .frame(width: 420, height: 46)
        .liquidGlass(in: Capsule(), interactive: true, fallback: AnyShapeStyle(Color.primary.opacity(0.06)))
        .overlay(
            Capsule().strokeBorder(Color.accentColor.opacity(searchFocused ? 0.45 : 0), lineWidth: 1.5)
        )
        .shadow(color: Color.accentColor.opacity(searchFocused ? 0.16 : 0), radius: 10, y: 2)
        .animation(Motion.quick, value: searchFocused)
    }

    private var aiEntryButton: some View {
        Button {
            viewModel.openAIChat()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold))
                Text("AI").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(Palette.ai)
            .padding(.horizontal, 12)
            .frame(height: 46)
            .liquidGlass(in: Capsule(), interactive: true, fallback: AnyShapeStyle(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .help("AI 对话（\(viewModel.settings.aiHotkey.displayString)）")
    }

    // MARK: - 卡片流

    // MARK: - 分类条

    /// 按软件自己的卡片类型分组：全部 / 文本 / 链接 / … / 动作 / 自建分类
    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "全部", color: .accentColor, symbol: "square.grid.2x2",
                     isSelected: viewModel.filter == .all) {
                    viewModel.select(.all)
                }

                ForEach(ClipKind.allCases, id: \.self) { kind in
                    let count = viewModel.count(for: .kind(kind))
                    if count > 0 {
                        chip(title: kind.title, color: Palette.color(for: kind),
                             symbol: Palette.symbol(for: kind),
                             isSelected: viewModel.filter == .kind(kind)) {
                            viewModel.select(.kind(kind))
                        }
                    }
                }

                if viewModel.count(for: .snippets) > 0 {
                    chip(title: "片段", color: Palette.color(for: .text), symbol: "text.badge.plus",
                         isSelected: viewModel.filter == .snippets) {
                        viewModel.select(.snippets)
                    }
                }

                if viewModel.count(for: .actions) > 0 {
                    chip(title: "动作", color: Palette.action, symbol: "slider.horizontal.3",
                         isSelected: viewModel.filter == .actions) {
                        viewModel.select(.actions)
                    }
                }

                if viewModel.stackCount > 0 {
                    chip(title: "队列 \(viewModel.stackCount)", color: Palette.stack,
                         symbol: "square.stack.3d.up.fill",
                         isSelected: false) {
                        viewModel.openStackWindow()
                    }
                    .contextMenu {
                        Button("粘贴下一张") { viewModel.pasteNextFromStack() }
                        Button("清空粘贴栈", role: .destructive) { viewModel.clearStack() }
                    }
                }

                ForEach(viewModel.categories) { category in
                    chip(title: category.name, color: Palette.color(hex: category.colorHex),
                         symbol: nil, isSelected: viewModel.filter == .custom(category.id)) {
                        viewModel.select(.custom(category.id))
                    }
                    .contextMenu {
                        Button("重命名板块") {
                            renamingCategory = category
                            renameText = category.name
                        }
                        Button("删除板块", role: .destructive) { viewModel.deleteCategory(category) }
                    }
                }

                newCategoryControl
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 2)
        }
        .frame(height: 30)
    }

    @ViewBuilder
    private var newCategoryControl: some View {
        if isCreatingCategory {
            TextField("板块名称", text: $newCategoryName)
                .textFieldStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .focused($newCategoryFocused)
                .onSubmit {
                    if let created = viewModel.createCategory(named: newCategoryName) {
                        viewModel.select(.custom(created.id))
                    }
                    newCategoryName = ""
                    isCreatingCategory = false
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .liquidGlass(in: Capsule(), interactive: true, fallback: AnyShapeStyle(Color.primary.opacity(0.06)))
                .frame(width: 132)
                .onExitCommand {
                    newCategoryName = ""
                    isCreatingCategory = false
                    searchFocused = true
                }
        } else {
            Button {
                isCreatingCategory = true
                newCategoryFocused = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 26, height: 26)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .liquidGlass(in: Capsule(), interactive: true, fallback: AnyShapeStyle(Color.primary.opacity(0.06)))
            .help("新建板块")
        }
    }

    private func chip(title: String, color: Color, symbol: String?,
                      isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                } else {
                    Circle().fill(color).frame(width: 8, height: 8)
                }
                Text(title).font(.system(size: 12, weight: isSelected ? .semibold : .regular))
            }
            .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.72))
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background {
                if isSelected {
                    Capsule().fill(color)
                        .matchedGeometryEffect(id: "chipSelection", in: chipNamespace)
                }
            }
            .overlay(Capsule().strokeBorder(Color.primary.opacity(isSelected ? 0 : 0.08), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(Motion.snappy, value: isSelected)
    }

    private var cards: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 22) {
                    if viewModel.filteredEntries.isEmpty {
                        emptyState
                            .transition(.opacity.combined(with: .scale(scale: 0.98)))
                    }
                    ForEach(Array(viewModel.filteredEntries.enumerated()), id: \.element.id) { index, entry in
                        ClipCard(
                            entry: entry,
                            state: viewModel.state(for: entry),
                            index: index,
                            isSelected: viewModel.selection == entry.id,
                            onHover: { viewModel.hoverSelect(entry.id) },
                            onSelect: { extending in viewModel.select(entry.id, extending: extending) },
                            onActivate: { viewModel.activate(entry) },
                            onPreview: { viewModel.select(entry.id); viewModel.openPreview() },
                            onCopy: { if case .clip(let item) = entry { viewModel.copy(item) } },
                            onPastePlain: { if case .clip(let item) = entry { viewModel.paste(item, plainText: true) } },
                            onPasteTransform: { transform in
                                if case .clip(let item) = entry { viewModel.paste(item, transform: transform) }
                            },
                            onPin: { viewModel.togglePin(entry) },
                            onDelete: { viewModel.delete(entry) },
                            onAskAI: { template in
                                if case .clip(let item) = entry { viewModel.askAI(template, item: item) }
                            },
                            stackPosition: viewModel.stackPosition(for: entry),
                            onAddToStack: {
                                viewModel.addToStack(entry)
                            },
                            onRemoveFromStack: {
                                if case .clip(let item) = entry { viewModel.removeFromStack(item) }
                            },
                            category: viewModel.category(for: entry),
                            allCategories: viewModel.categories,
                            onToggleCategory: { category in
                                if case .clip(let item) = entry { viewModel.toggle(category, for: item) }
                            },
                            onToggleSnippet: {
                                if case .clip(let item) = entry { viewModel.toggleSnippet(item) }
                            },
                            onToggleSecret: {
                                if case .clip(let item) = entry { viewModel.toggleSecret(item) }
                            },
                            markedCount: viewModel.markedIDs.count,
                            onMergeCopy: { viewModel.copyMerged() },
                            onAddMarkedToStack: { viewModel.addMarkedToStack() },
                            onDeleteMarked: { viewModel.deleteMarked() },
                            onPasteAsFile: {
                                if case .clip(let item) = entry { viewModel.pasteAsFile(item) }
                            },
                            singleClickPastes: viewModel.settings.singleClickPastes
                        )
                        .id(entry.id)
                        .opacity(appeared ? 1 : 0)
                        .offset(y: appeared ? 0 : 14)
                        .animation(Motion.softSpring.delay(Double(min(index, 8)) * 0.022), value: appeared)
                        .transition(.asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .scale(scale: 0.9).combined(with: .opacity)
                        ))
                    }
                }
                .padding(.horizontal, 32)
                // 选中卡会放大上浮，上下留出舞台，避免被滚动区裁切
                .padding(.top, 20)
                .padding(.bottom, 30)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .preference(key: ScrollOffsetKey.self,
                                        value: geo.frame(in: .named("panelScroll")).minX)
                    }
                )
                .animation(Motion.spring, value: viewModel.filteredEntries.map(\.id))
            }
            .coordinateSpace(name: "panelScroll")
            .background(ScrollOriginReset(token: viewModel.displayToken))
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear { metrics.width = geo.size.width }
                        .onChange(of: geo.size.width) { _, width in metrics.width = width }
                }
            )
            .onPreferenceChange(ScrollOffsetKey.self) { offset in
                metrics.offset = -offset
            }
            .onContinuousHover { phase in
                if case .active = phase { viewModel.allowHoverSelection() }
            }
            .onChange(of: viewModel.selection) { _, id in
                guard let id, !viewModel.isOpening else { return }
                // 悬停扫过卡片时不要一路滚：鼠标只可能停在已经可见的卡上
                guard !viewModel.selectionFollowsHover else { return }
                let entries = viewModel.filteredEntries
                guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
                // 卡片已完整落在窗口内就不滚，避免每按一次方向键整条都平移
                let centerX = 32 + CGFloat(index) * 222 + 100
                let left = metrics.offset
                let right = metrics.offset + metrics.width
                let margin: CGFloat = 150
                if centerX > left + margin && centerX < right - margin { return }
                withAnimation(Motion.quick) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private var emptyState: some View {
        Text(emptyTitle)
            .font(.system(size: 15, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .frame(width: 640, height: 220)
            .transition(.opacity)
    }

    private var emptyTitle: String {
        if !viewModel.query.isEmpty { return "没有匹配的卡片" }
        return viewModel.filter == .stack ? "队列是空的" : "暂无记录"
    }
}


/// 把 SwiftUI ScrollView 的滚动位置强制归零。
/// SwiftUI 的 `scrollTo(anchor: .leading)` 会把内边距算进去，导致首张卡片被裁掉一角；
/// 直接改底层 NSScrollView 的 origin 更可靠，也不需要动画。
private struct ScrollOriginReset: NSViewRepresentable {
    let token: Int

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard context.coordinator.lastToken != token else { return }
        context.coordinator.lastToken = token
        DispatchQueue.main.async {
            guard let scrollView = view.enclosingScrollView else { return }
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: 0))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var lastToken = -1
    }
}

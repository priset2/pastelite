import SwiftUI
import PasteCore
import PasteInfra

/// 底部浮层面板：搜索栏 + 横向卡片流 + 底部提示
/// 滚动几何用引用类型存：滚动过程中每帧都变，不能进 @State 触发整块重绘
private final class ScrollMetrics {
    var offset: CGFloat = 0
    var width: CGFloat = 1200
    /// 屏幕上看得见的是第几张到第几张（按卡片流里的序号）
    var first = -1
    var last = -1
}

private struct ScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

public struct PanelView: View {
    @ObservedObject var viewModel: PanelViewModel
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var searchFocused: Bool
    @State private var metrics = ScrollMetrics()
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
                .tuned(PanelTuning.glassBackground) {
                    $0.liquidGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                }
                .tuned(!PanelTuning.glassBackground) {
                    // 量性能时的替身：不用玻璃，用一块不透明的底
                    $0.background(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .fill(Color(nsColor: .windowBackgroundColor))
                            .ignoresSafeArea()
                    )
                }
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
                // 预览打开时压暗、微缩
                // 只在预览打开时加这些修饰符。常驻一个 blur(radius: 0) 会让整块内容每帧都走一遍离屏渲染，
                // 面板明明静止着也在不停重画
                .tuned(PanelTuning.contentEffects && viewModel.previewEntry != nil) {
                    $0.blur(radius: 2).scaleEffect(0.985)
                }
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
        // 进场、退场（淡入 + 上浮）在窗口层做：只动窗口的透明度和位置，由系统合成，
        // 这里的 SwiftUI 内容一帧都不用重画。以前让内容自己缩放、模糊、逐张错开，每一帧都要整棵树重新光栅化
        .onAppear { searchFocused = true }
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
        .confirmationDialog("确定清空废纸篓？", isPresented: $viewModel.isConfirmingEmptyTrash,
                            titleVisibility: .visible) {
            Button("清空废纸篓", role: .destructive) { viewModel.emptyTrash() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("废纸篓里的卡片会被彻底删除，无法恢复。")
        }
        .onChange(of: viewModel.isPresented) { _, presented in
            if presented {
                searchFocused = true
            } else {
                // 收起时清掉面板里没做完的事，下次打开是干净的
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
            onSaveToDirectory: {
                if case .clip(let item) = entry { viewModel.saveToDirectory(item) }
            },
            onPasteAsFile: {
                if case .clip(let item) = entry { viewModel.pasteAsFile(item) }
            },
            onCopyText: { text in viewModel.copyText(text) },
            onPinFloating: {
                if case .clip(let item) = entry { viewModel.toggleFloatingPin(item) }
            },
            onLiveChange: { viewModel.previewValueChanged() }
        )
    }

    private var content: some View {
        VStack(spacing: 10) {
            // 玻璃容器只包顶部这一排真正是玻璃的小件。以前包的是整块内容：
            // 卡片流每滚一帧，整块内容都得在容器的离屏层里重画一遍
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    mainWindowButton
                    searchBar
                    aiEntryButton
                    Spacer(minLength: 0)
                }
                categoryBar
                    .padding(.horizontal, 32)
            }
            .tuned(PanelTuning.glassContainer) { $0.glassContainer(spacing: 6) }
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
        .buttonStyle(PressFeedbackButtonStyle())
        .hoverLift()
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
                .buttonStyle(PressFeedbackButtonStyle())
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

    /// 主界面入口：和右边的 AI 按钮一左一右，把搜索框夹在中间。按下去先收起面板，再亮出主窗口
    private var mainWindowButton: some View {
        Button {
            viewModel.openMainWindow()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "macwindow").font(.system(size: 12, weight: .semibold))
                Text("主界面").font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(.primary.opacity(0.78))
            .padding(.horizontal, 12)
            .frame(height: 46)
            .liquidGlass(in: Capsule(), interactive: true, fallback: AnyShapeStyle(Color.primary.opacity(0.06)))
        }
        .buttonStyle(PressFeedbackButtonStyle())
        .hoverLift()
        .help("打开主界面：状态、统计、最近记录，以及设置和统计的入口")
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
        .buttonStyle(PressFeedbackButtonStyle())
        .hoverLift()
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

                if viewModel.count(for: .frequentlyUsed) > 0 {
                    chip(title: "常用", color: Palette.ai, symbol: "chart.bar.fill",
                         isSelected: viewModel.filter == .frequentlyUsed) {
                        viewModel.select(.frequentlyUsed)
                    }
                }

                if viewModel.count(for: .actions) > 0 {
                    chip(title: "动作", color: Palette.action, symbol: "slider.horizontal.3",
                         isSelected: viewModel.filter == .actions) {
                        viewModel.select(.actions)
                    }
                }

                // 废纸篓：有东西可找，或者正看着它的时候才出现
                if viewModel.count(for: .trash) > 0 || viewModel.isShowingTrash {
                    chip(title: viewModel.isShowingTrash ? "废纸篓" : "废纸篓 \(viewModel.count(for: .trash))",
                         color: Color(nsColor: .systemGray), symbol: "trash",
                         isSelected: viewModel.isShowingTrash) {
                        viewModel.select(.trash)
                    }
                    .contextMenu {
                        Button("清空废纸篓…", role: .destructive) { viewModel.requestEmptyTrash() }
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
            .buttonStyle(PressFeedbackButtonStyle())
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
        .buttonStyle(PressFeedbackButtonStyle())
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
                    // 只按 id 列表枚举：卡片本身是懒加载的，屏幕外的那一两千张不用每次求值都构造一遍
                    ForEach(viewModel.filteredIDs, id: \.self) { id in
                        card(id)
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
                // 列表变了（新增、删除）时卡片滑动就位。用序号判断，不用每次求值都把全部卡片 id 拼一遍
                .animation(Motion.spring, value: viewModel.listRevision)
                // 搜索时卡片把命中的词标出来
                .environment(\.highlightTerms, viewModel.highlightTerms)
                .onAppear { prefetchAroundVisible(force: true) }
                // 新复制、删除、切换分类之后，屏幕上和屏幕边上的卡片都换人了
                .onChange(of: viewModel.listRevision) { prefetchAroundVisible(force: true) }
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
                let moved = abs(-offset - metrics.offset) > 0.5
                metrics.offset = -offset
                // 卡片从静止的指针底下滑过时不算「鼠标移到了这张卡上」：
                // 否则每滑过一张就换一次选中项、起一轮弹簧动画，滑动就是一顿一顿的
                if moved { viewModel.noteScrolling() }
                prefetchAroundVisible()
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

    /// 卡片间距是 22，卡片宽 200，首张前面留 32；滚过的距离换算成序号，就知道屏幕上是第几张到第几张
    private static let cardPitch: CGFloat = 222
    private static let leadingInset: CGFloat = 32

    /// 屏幕两边各多备几张：还没滚到就画好，滚进来时第一帧直接是现成的位图，不在滑动途中现画
    private func prefetchAroundVisible(force: Bool = false) {
        let count = viewModel.filteredIDs.count
        guard count > 0, metrics.width > 0 else { return }
        let scrolled = metrics.offset - Self.leadingInset
        let first = max(0, Int(scrolled / Self.cardPitch))
        let last = min(count - 1, Int((scrolled + metrics.width) / Self.cardPitch))
        guard force || first != metrics.first || last != metrics.last else { return }
        metrics.first = first
        metrics.last = last

        let lead = 6
        let entries = viewModel.filteredEntries
        // 先屏幕上的，再两边紧挨着的，一层一层往外
        let outside = max(0, first - lead)..<min(count, last + 1 + lead)
        let order = outside.filter { first...last ~= $0 }
            + outside.filter { !(first...last ~= $0) }
                .sorted { abs($0 - (first + last) / 2) < abs($1 - (first + last) / 2) }
        CardBitmap.prefetch(order.map {
            CardBitmap.prefetchSource(index: $0, entry: entries[$0], category: viewModel.category(for: entries[$0]),
                            terms: viewModel.highlightTerms, dark: colorScheme == .dark)
        })
    }

    /// 列表里的一张卡片
    @ViewBuilder
    private func card(_ id: String) -> some View {
        // 这个 id 刚被筛掉：这一帧先不画，列表稳定后它就不会再出现在 id 列表里
        if let slot = viewModel.card(at: id) {
            let index = slot.index
            let entry = slot.entry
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
                onSaveToDirectory: {
                    if case .clip(let item) = entry { viewModel.saveToDirectory(item) }
                },
                singleClickPastes: viewModel.settings.singleClickPastes,
                isTrashed: viewModel.isShowingTrash,
                onRestore: {
                    if case .clip(let item) = entry { viewModel.restore(item) }
                },
                onDeletePermanently: {
                    if case .clip(let item) = entry { viewModel.deletePermanently(item) }
                },
                onToggleFloating: {
                    if case .clip(let item) = entry { viewModel.toggleFloatingPin(item) }
                },
                isFloatingPinned: viewModel.isFloatingPinned(entry),
                onAdjustSlider: { number in
                    // 鼠标拖卡片里的滑条：先选中这张，再实时生效
                    viewModel.select(entry.id)
                    if let def = entry.definition { viewModel.applyLive(definition: def, value: .number(number)) }
                },
            )
            .id(entry.id)
            .transition(.asymmetric(
                insertion: .move(edge: .bottom).combined(with: .opacity),
                removal: .scale(scale: 0.9).combined(with: .opacity)
            ))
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
        switch viewModel.filter {
        case .stack: return "队列是空的"
        case .trash: return "废纸篓是空的"
        case .frequentlyUsed: return "还没有粘贴过的卡片"
        default: return "暂无记录"
        }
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

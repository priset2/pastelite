import SwiftUI
import PasteCore
import PasteInfra

/// 底部浮层面板：搜索栏 + 横向卡片流 + 底部提示
public struct PanelView: View {
    @ObservedObject var viewModel: PanelViewModel
    @FocusState private var searchFocused: Bool
    @State private var appeared = false
    @State private var isCreatingCategory = false
    @State private var newCategoryName = ""
    @FocusState private var newCategoryFocused: Bool

    public init(viewModel: PanelViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        ZStack(alignment: .top) {
            // 面板玻璃底
            Color.clear
                .liquidGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .ignoresSafeArea()

            content.glassContainer(spacing: 6)

            if let entry = viewModel.previewEntry {
                PreviewOverlay(
                    entry: entry,
                    value: $viewModel.previewValue,
                    isExecuting: viewModel.isExecuting,
                    isPendingConfirmation: viewModel.pendingDestructiveID == entry.definition?.id,
                    onClose: { viewModel.closePreview() },
                    onConfirm: { viewModel.confirmPreview() },
                    onCopy: { if case .clip(let item) = entry { viewModel.copy(item) } },
                    onDelete: { viewModel.delete(entry) },
                    needsStateRead: viewModel.previewNeedsStateRead,
                    onRequestState: { viewModel.readConsentState() }
                )
                .transition(.scale(scale: 0.94).combined(with: .opacity))
                .zIndex(1)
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
        .scaleEffect(appeared ? 1 : 0.97, anchor: .bottom)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            searchFocused = true
            withAnimation(Motion.softSpring) { appeared = true }
        }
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
            hints
        }
        .padding(.vertical, 18)
    }

    // MARK: - 搜索栏

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索剪贴板，或输入「音量」等操作", text: $viewModel.query)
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
            Text("ESC")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.08)))
        }
        .padding(.horizontal, 16)
        .frame(width: 420, height: 46)
        .liquidGlass(in: Capsule(), interactive: true, fallback: AnyShapeStyle(Color.primary.opacity(0.06)))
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
        .help("AI 对话（⌥⌘A）")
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

                if viewModel.count(for: .actions) > 0 {
                    chip(title: "动作", color: Palette.action, symbol: "slider.horizontal.3",
                         isSelected: viewModel.filter == .actions) {
                        viewModel.select(.actions)
                    }
                }

                ForEach(viewModel.categories) { category in
                    chip(title: category.name, color: Palette.color(hex: category.colorHex),
                         symbol: nil, isSelected: viewModel.filter == .custom(category.id)) {
                        viewModel.select(.custom(category.id))
                    }
                    .contextMenu {
                        Button("删除分类", role: .destructive) { viewModel.deleteCategory(category) }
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
            TextField("自定义分类", text: $newCategoryName)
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
            .help("新建自定义分类")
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
            .background(Capsule().fill(isSelected ? color : Color.clear))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(isSelected ? 0 : 0.08), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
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
                            onHover: { viewModel.select(entry.id) },
                            onActivate: { viewModel.activate(entry) },
                            onPreview: { viewModel.select(entry.id); viewModel.openPreview() },
                            onCopy: { if case .clip(let item) = entry { viewModel.copy(item) } },
                            onPastePlain: { if case .clip(let item) = entry { viewModel.paste(item, plainText: true) } },
                            onPin: { viewModel.togglePin(entry) },
                            onDelete: { viewModel.delete(entry) },
                            onAskAI: { template in
                                if case .clip(let item) = entry { viewModel.askAI(template, item: item) }
                            },
                            category: viewModel.category(for: entry),
                            allCategories: viewModel.categories,
                            onToggleCategory: { category in
                                if case .clip(let item) = entry { viewModel.toggle(category, for: item) }
                            }
                        )
                        .id(entry.id)
                        .transition(.asymmetric(
                            insertion: .move(edge: .bottom).combined(with: .opacity),
                            removal: .scale(scale: 0.9).combined(with: .opacity)
                        ))
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 14)
                .animation(Motion.spring, value: viewModel.filteredEntries.map(\.id))
            }
            .onChange(of: viewModel.selection) { _, id in
                guard let id else { return }
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: viewModel.query.isEmpty ? "clipboard" : "magnifyingglass")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.secondary)
                .symbolRenderingMode(.hierarchical)
            Text(viewModel.query.isEmpty ? "还没有剪贴板记录" : "没有匹配的卡片")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
            Text(viewModel.query.isEmpty ? "复制任意内容后会出现在这里" : "换个关键词试试")
                .font(.system(size: 13))
                .foregroundStyle(.tertiary)
        }
        .frame(width: 640, height: 256)
    }

    private var hints: some View {
        HStack(spacing: 20) {
            hint("←→", "选择")
            hint("↵", "粘贴 / 执行")
            hint("空格", "预览")
            hint("⌘⌫", "删除")
            hint("⌘1–9", "快速粘贴")
            hint("⇧⌘1–9", "归类")
            hint("⌥⌘A", "AI 对话")
        }
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 5) {
            Text(key)
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.08)))
            Text(label).font(.system(size: 11))
        }
        .foregroundStyle(.secondary)
    }
}

import AppKit
import Carbon
import Combine
import SwiftUI
import PasteCore
import PasteInfra

/// 面板状态：搜索、选中、快捷键动作
@MainActor
public final class PanelViewModel: ObservableObject {
    @Published public var query = "" {
        didSet {
            if query != oldValue {
                selection = filteredEntries.first?.id
                previewEntry = nil
            }
        }
    }
    @Published public var selection: String?
    @Published public var previewEntry: CardEntry?
    /// 预览动作卡片时正在调整的取值
    @Published public var previewValue: ActionValue = .number(0)
    /// 动作卡片对应的系统实时状态（开关 / 选项 / 数值）
    @Published public private(set) var states: [String: ActionValue] = [:]
    /// 破坏性动作的待确认状态（需要再按一次回车）
    @Published public private(set) var pendingDestructiveID: String?
    /// 分类（类似 Paste 的剪贴板/服务器/个人信息/提示词）
    @Published public private(set) var categories: [ClipCategory] = []
    /// 当前筛选：全部 / 按卡片类型 / 动作卡片 / 自建分类
    @Published public var filter: PanelFilter = .all {
        didSet { if filter != oldValue { invalidateFilteredEntries() } }
    }
    @Published public var notice: String?
    /// ⌘ 点选的卡片（多选）；普通点选会清空
    @Published public private(set) var markedIDs: Set<String> = []
    /// 多选删除的确认态：第一次按 ⌘⌫ 只是提示，再按一次才真删
    @Published public private(set) var isConfirmingBatchDelete = false
    /// 剪贴板记录处于暂停状态（由 AppContainer 跟着监听器同步）。面板据此给出提示
    @Published public var isRecordingPaused = false
    @Published public private(set) var isExecuting = false
    /// 从粘贴栈弹出后等待结果；失败时用来还原队首
    public private(set) var pendingStackRestoreID: UUID?
    /// 最近一次从队列粘贴的位置，用于 ⌘Z 撤销
    private var lastStackPaste: (id: UUID, index: Int)?

    private let categoryStore: CategoryStore
    public let stackStore: StackStore
    /// Secret 卡片使用前的身份验证；默认走 Touch ID / 登录密码，测试里换成直接放行
    public var secretGate: SecretAuthenticator = SecretGate.system
    public let repository: HistoryRepository
    public let settings: AppSettings
    public let registry: ModuleRegistry
    let pasteService: PasteService

    public var onClose: (() -> Void)?
    /// 粘贴内容卡片：(条目, 是否纯文本)
    public var onPaste: ((ClipItem, Bool) -> Void)?
    /// 以文件形式粘贴（图片 → PNG，文本 → TXT）
    public var onPasteFile: ((ClipItem) -> Void)?
    /// 打开独立的粘贴队列浮窗
    public var onOpenStack: (() -> Void)?
    public var onError: ((Error) -> Void)?
    /// 打开 AI 对话 / 用模板处理某张卡片（由 AppContainer 注入）
    public var onOpenAIChat: (() -> Void)?
    public var onAskAI: ((AIPromptTemplate, String) -> Void)?

    private var cancellables = Set<AnyCancellable>()
    private var noticeTask: Task<Void, Never>?
    /// 当前提示消失时的收尾（比如取消「再按一次确认」的状态）
    private var noticeExpiry: (() -> Void)?
    /// 状态读取的代次：面板重新打开后，旧一轮的结果不再覆盖新一轮
    private var stateRefreshToken = 0
    private var countCache: [PanelFilter: Int] = [:]
    private var countCacheRevision = -1

    // 面板每次刷新会多次读取 filteredEntries；缓存一次，避免反复排序/过滤整段历史。
    private struct FilterCacheKey: Equatable {
        let query: String
        let filter: PanelFilter
        let revision: Int
    }
    private var filteredCache: [CardEntry]?
    private var filteredCacheKey: FilterCacheKey?
    private var dataRevision = 0

    private func invalidateFilteredEntries() {
        filteredCache = nil
        filteredCacheKey = nil
    }

    public init(repository: HistoryRepository, settings: AppSettings, registry: ModuleRegistry,
                pasteService: PasteService, categoryStore: CategoryStore, stackStore: StackStore) {
        self.categoryStore = categoryStore
        self.stackStore = stackStore
        self.categories = categoryStore.load()
        self.repository = repository
        self.settings = settings
        self.registry = registry
        self.pasteService = pasteService

        // 仓库变化要驱动面板刷新（新复制的内容立即出现在列表里）
        repository.objectWillChange
            .sink { [weak self] _ in
                guard let self else { return }
                self.dataRevision &+= 1
                self.invalidateFilteredEntries()
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        // 粘贴栈：卡片被删除后同步清理栈里的幽灵条目
        stackStore.objectWillChange
            .sink { [weak self] _ in
                self?.dataRevision &+= 1
                self?.invalidateFilteredEntries()
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        repository.$items
            .combineLatest(repository.$actionCards)
            // @Published 在 willSet 发值，此时 repository.items 还是旧数组；
            // 挪到下一轮主线程，确保读到变更后的完整仓库再更新选中项。
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                guard let self else { return }
                // $items 是变更后的新值：先让筛选缓存失效，再重新计算选中项
                self.dataRevision &+= 1
                self.invalidateFilteredEntries()
                // 清理队列要用仓库「此刻」的内容。这个回调晚一拍才到，期间用户可能已经把卡片加进了队列；
                // 拿发出来那一刻的旧列表（尤其是订阅时的空列表）去清，会把刚加的卡片又删掉
                self.stackStore.prune(keeping: Set(self.repository.items.map(\.id)))
                let entries = self.filteredEntries
                if self.justOpened, !entries.isEmpty {
                    // 刚打开时仓库可能还在加载，数据到位后重新定位到最新一张
                    self.selection = entries.first?.id
                    self.displayToken += 1
                    return
                }
                if let selection = self.selection, entries.contains(where: { $0.id == selection }) {
                    // 选中项仍存在，保持
                } else {
                    self.selection = entries.first?.id
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - 卡片列表

    /// 动作模板始终在最前；其余按时间倒序
    public var allEntries: [CardEntry] {
        let templates = registry.definitions.map { CardEntry.actionTemplate($0) }
        let clips = repository.items.map { CardEntry.clip($0) }
        let actions = repository.actionCards.compactMap { card -> CardEntry? in
            guard let def = registry.definition(for: card.instance) else { return nil }
            return .actionCard(card, def)
        }
        let history = (clips + actions).sorted { a, b in
            if a.isPinned != b.isPinned { return a.isPinned }
            return (a.createdAt ?? .distantPast) > (b.createdAt ?? .distantPast)
        }
        // 内容卡片在前（最新在上），动作模板殿后
        return history + templates
    }

    public var filteredEntries: [CardEntry] {
        let keyword = query.trimmingCharacters(in: .whitespaces)
        let key = FilterCacheKey(query: keyword, filter: filter, revision: dataRevision)
        if let filteredCache, filteredCacheKey == key { return filteredCache }

        var base = allEntries
        switch filter {
        case .all:
            break
        case .kind(let kind):
            base = base.filter { entry in
                guard case .clip(let item) = entry else { return false }
                return item.kind == kind
            }
        case .actions:
            base = base.filter { entry in
                if case .clip = entry { return false }
                return true
            }
        case .stack:
            base = stackItems.map { CardEntry.clip($0) }
        case .snippets:
            base = base.filter { entry in
                guard case .clip(let item) = entry else { return false }
                return item.snippet
            }
        case .custom(let id):
            base = base.filter { entry in
                guard case .clip(let item) = entry else { return false }
                return item.categoryList.contains(id)
            }
        }
        let result: [CardEntry]
        if keyword.isEmpty {
            result = base
        } else {
            let search = ClipSearchQuery.parse(keyword)
            result = base.filter { entry in
                switch entry {
                case .clip(let item):
                    return search.matches(item)
                case .actionTemplate, .actionCard:
                    return search.matchesAction(searchableText: entry.searchableText)
                }
            }
        }
        filteredCache = result
        filteredCacheKey = key
        return result
    }

    public var selectedEntry: CardEntry? {
        filteredEntries.first { $0.id == selection }
    }

    public var selectedClip: ClipItem? {
        if case .clip(let item) = selectedEntry { return item }
        return nil
    }

    /// 每次面板打开自增，用于让列表把滚动位置重置到最新一张
    @Published public private(set) var displayToken = 0

    private var justOpened = false

    /// 面板出场进度：0 = 收起，1 = 完全展开。窗口本身直接上屏，观感由 SwiftUI 逐帧插值。
    @Published public var presenceProgress: Double = 0

    /// 面板刚打开的这段时间里，列表不要跟随选中项滚动（否则会把位置拽到上次选中的卡片）
    @Published public private(set) var isOpening = false

    public func prepare() {
        displayToken += 1
        justOpened = true
        isOpening = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 700_000_000)
            self.justOpened = false
            self.isOpening = false
        }
        query = ""
        previewEntry = nil
        pendingDestructiveID = nil
        isConfirmingBatchDelete = false
        selection = allEntries.first?.id
        refreshStates()
    }

    public func openAIChat() {
        onOpenAIChat?()
    }

    public func askAI(_ template: AIPromptTemplate, item: ClipItem) {
        let text = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showNotice("这张卡片没有可交给 AI 的文字")
            return
        }
        onAskAI?(template, text)
    }

    // MARK: - 实时状态

    /// 卡片对应的状态：模板取系统实时值，历史动作取记录值
    public func state(for entry: CardEntry) -> ActionValue? {
        switch entry {
        case .actionTemplate(let def): return states[def.id]
        case .actionCard(let card, _): return card.instance.actionValue
        case .clip: return nil
        }
    }

    /// 异步读取动作的系统当前状态（开关是否开启、音量多少…）。
    ///
    /// 每个状态背后都是一条系统命令（osascript / defaults），一条要一两百毫秒。
    /// 以前是逐个 await，十几个动作要把面板拖上一两秒才显示完；
    /// 现在一次交给注册表：不同模块并发，同一个模块里能合并的系统调用由模块自己合并。
    public func refreshStates() {
        // 需要系统授权才能读状态的（如蓝牙）不在打开面板时批量询问
        let definitions = registry.definitions.filter { $0.parameter != nil && !$0.stateNeedsConsent }
        guard !definitions.isEmpty else { return }
        stateRefreshToken &+= 1
        let token = stateRefreshToken
        Task { [weak self, registry] in
            let result = await Task.detached(priority: .utility) {
                await registry.currentValues(for: definitions)
            }.value
            // 面板已经收起又打开过：这一轮是旧的，丢掉
            guard let self, !result.isEmpty, token == self.stateRefreshToken else { return }
            self.states.merge(result) { _, new in new }
        }
    }

    /// 读取需要系统授权的动作状态（仅用户主动点「读取状态」时调用，避免打开面板就弹权限）
    public func readConsentState() {
        guard let def = previewEntry?.definition, def.stateNeedsConsent else { return }
        refreshState(for: def)
    }

    public var previewNeedsStateRead: Bool {
        guard let def = previewEntry?.definition else { return false }
        return def.stateNeedsConsent && states[def.id] == nil
    }

    /// 读取单个动作的实时状态（用于需要用户授权的动作）
    public func refreshState(for definition: ActionDefinition) {
        Task { [weak self, registry] in
            let value = await Task.detached(priority: .utility) {
                await registry.currentValue(for: definition)
            }.value
            guard let self, let value else { return }
            self.states[definition.id] = value
            if case .actionTemplate(let def) = self.previewEntry, def.id == definition.id {
                self.previewValue = value
            }
        }
    }

    // MARK: - 选择

    /// 最近一次选中是否来自鼠标悬停；悬停不触发滚动动画
    public private(set) var selectionFollowsHover = false

    /// 键盘导航期间先关掉悬停选中，等鼠标真正移动再恢复：
    /// 否则卡片滑到静止的指针下面会反过来改选中，来回打架
    public private(set) var hoverSelectionSuppressed = false

    public func allowHoverSelection() {
        hoverSelectionSuppressed = false
    }

    /// 鼠标扫过卡片：只改选中，不驱动滚动
    public func hoverSelect(_ id: String) {
        guard !hoverSelectionSuppressed else { return }
        selectionFollowsHover = true
        guard selection != id else { return }
        selection = id
        pendingDestructiveID = nil
    }

    public func select(_ id: String) {
        select(id, extending: false)
    }

    /// extending = ⌘ 点选：切换多选；否则恢复单选
    public func select(_ id: String, extending: Bool) {
        selectionFollowsHover = false
        if extending {
            if markedIDs.contains(id) { markedIDs.remove(id) } else { markedIDs.insert(id) }
            selection = id
            pendingDestructiveID = nil
            return
        }
        markedIDs.removeAll()
        if selection != id {
            selection = id
            pendingDestructiveID = nil
            if previewEntry != nil { openPreview() }
        }
    }

    public func isMarked(_ entry: CardEntry) -> Bool { markedIDs.contains(entry.id) }

    /// 当前多选的卡片；没有多选时回落到单张选中
    public var markedEntries: [CardEntry] {
        let ids = markedIDs
        guard !ids.isEmpty else { return selectedEntry.map { [$0] } ?? [] }
        return filteredEntries.filter { ids.contains($0.id) }
    }

    /// 合并复制：多张卡片按面板顺序用换行拼接后写入剪贴板
    public func copyMerged() {
        let entries = markedEntries
        guard !entries.isEmpty else { return }
        if entries.count == 1, case .clip(let item) = entries[0] {
            copy(item)
            return
        }
        let text = entries.compactMap { entry -> String? in
            guard case .clip(let item) = entry, !item.secret else { return nil }
            return item.snippet ? item.expandedSnippetText(clipboard: pasteService.clipboardText) : item.body
        }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        pasteService.writeText(text)
        showNotice("已合并复制 \(entries.count) 张卡片")
    }

    /// 把多选卡片一次加入粘贴队列
    public func addMarkedToStack() {
        let entries = markedEntries
        guard !entries.isEmpty else { return }
        var added = 0
        for entry in entries {
            guard case .clip(let item) = entry else { continue }
            if stackStore.push(item.id).didAdd { added += 1 }
        }
        if added > 0 { showNotice("已加入粘贴队列 \(added) 张") }
    }

    /// ⌘A：把当前筛选下的内容卡片全部标记
    public func markAllVisible() {
        markedIDs = Set(filteredEntries.compactMap { entry in
            guard case .clip = entry else { return nil }
            return entry.id
        })
    }

    public func moveSelection(_ offset: Int) {
        hoverSelectionSuppressed = true
        let list = filteredEntries
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == selection } ?? (offset > 0 ? -1 : 0)
        let next = min(max(current + offset, 0), list.count - 1)
        select(list[next].id)
    }

    // MARK: - 主操作（点击 / 回车）

    /// 内容卡片：粘贴；动作模板：打开调整；动作卡片：按记录执行
    public func activateSelected() {
        guard let entry = selectedEntry else { return }
        activate(entry)
    }

    public func activate(_ entry: CardEntry) {
        switch entry {
        case .clip(let item):
            paste(item, plainText: settings.pastePlainTextByDefault)
        case .actionTemplate:
            select(entry.id)
            openPreview()
        case .actionCard(let card, let def):
            execute(definition: def, value: card.instance.actionValue)
        }
    }

    public func paste(_ item: ClipItem, plainText: Bool = false, transform: TextTransform? = nil) {
        guard !item.secret else {
            Task { [weak self] in
                guard let self, await self.authorize(item, action: "粘贴") else { return }
                self.performPaste(item, plainText: plainText, transform: transform)
            }
            return
        }
        performPaste(item, plainText: plainText, transform: transform)
    }

    /// 跟着剪贴板监听器的暂停状态走（由 AppContainer 调用）
    public func followRecording(of watcher: ClipboardWatcher) {
        isRecordingPaused = watcher.isPaused
        watcher.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] paused in
                if paused != self?.isRecordingPaused { self?.isRecordingPaused = paused }
            }
            .store(in: &cancellables)
    }

    /// 以文件形式粘贴：访达、邮件、聊天软件收到的是一个 PNG / TXT 文件。Secret 卡片同样先验证
    public func pasteAsFile(_ item: ClipItem) {
        guard pasteService.canWriteAsFile(item) else {
            showNotice("这张卡片不能以文件形式粘贴")
            return
        }
        guard item.secret else {
            onPasteFile?(item)
            return
        }
        Task { [weak self] in
            guard let self, await self.authorize(item, action: "粘贴") else { return }
            self.onPasteFile?(item)
        }
    }

    /// Secret 卡片使用前的身份验证；非 Secret 卡片直接放行。没通过时给出提示并返回 false
    private func authorize(_ item: ClipItem, action: String) async -> Bool {
        guard item.secret else { return true }
        guard await secretGate("验证后\(action) Secret 卡片") else {
            showNotice("未通过验证，未\(action)")
            return false
        }
        return true
    }

    private func performPaste(_ item: ClipItem, plainText: Bool, transform: TextTransform?) {
        withAnimation(.easeIn(duration: 0.12)) { previewEntry = nil }
        var output = item
        var plain = plainText
        if item.snippet {
            output.text = item.expandedSnippetText(clipboard: pasteService.clipboardText)
            output.kind = .text
            output.urlString = nil
            output.richTextData = nil
            output.htmlData = nil
            plain = true
        }
        if let transform {
            output.text = transform.apply(to: output.body)
            output.kind = .text
            output.urlString = nil
            output.richTextData = nil
            output.htmlData = nil
            plain = true
        }
        onPaste?(output, plain)
    }

    public func copy(_ item: ClipItem) {
        guard item.secret else {
            pasteService.write(item, plainText: false)
            showNotice("已复制")
            return
        }
        Task { [weak self] in
            guard let self, await self.authorize(item, action: "复制") else { return }
            self.pasteService.write(item, plainText: false)
            self.showNotice("已复制")
        }
    }

    public func toggleSecret(_ item: ClipItem) {
        repository.update(item.id) { $0.isSecret = $0.secret ? nil : true }
        showNotice(item.secret ? "已取消 Secret" : "已标记为 Secret")
    }

    // MARK: - 简单编辑

    /// 文本编辑保存：写回同一条历史，预览同步刷新
    public func saveText(_ item: ClipItem, text: String) {
        repository.updateText(item.id, text: text)
        if let updated = repository.items.first(where: { $0.id == item.id }) {
            previewEntry = .clip(updated)
        }
        showNotice("已保存")
    }

    /// OCR / 识别二维码得到的文字：存成一张新卡片。内容是链接就按链接卡存，可以点开、也会同步
    public func createTextCard(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showNotice("没有可保存的文字")
            return
        }
        let kind = ClipKindClassifier.classify(trimmed)
        repository.add(ClipItem(kind: kind, text: trimmed,
                                urlString: kind == .link ? trimmed : nil))
        showNotice(kind == .link ? "已存为链接卡片" : "已存为文本卡片")
    }

    /// 把文本里的链接拆成独立链接卡：链接去掉后还剩正文就写回原卡，否则删掉原卡
    public func splitLinks(_ item: ClipItem) {
        guard item.kind == .text else { return }
        let extraction = URLMiner.extract(from: item.body)
        guard extraction.hasLinks else {
            showNotice("没有识别到链接")
            return
        }

        let links = extraction.urls.enumerated().map { offset, url in
            ClipItem(
                createdAt: Date().addingTimeInterval(Double(offset) * 0.001),
                kind: .link,
                text: url.absoluteString,
                urlString: url.absoluteString,
                sourceBundleID: item.sourceBundleID,
                sourceName: item.sourceName,
                categoryIDs: item.categoryIDs
            )
        }

        if extraction.residual.isEmpty {
            repository.remove(item)
        } else if extraction.residual != item.body {
            repository.updateText(item.id, text: extraction.residual)
        }
        // 倒序加入，第一张卡对应原文第一个链接
        for link in links.reversed() { repository.add(link) }

        if previewEntry?.id == CardEntry.clip(item).id { closePreview() }
        showNotice("已拆出 \(links.count) 个链接")
    }

    /// 图片编辑保存：旋转/翻转后的 PNG 写回同一条历史
    public func saveImage(_ item: ClipItem, pngData: Data, width: Int, height: Int) {
        do {
            if let updated = try repository.replaceImage(item.id, pngData: pngData, width: width, height: height) {
                previewEntry = .clip(updated)
            }
            showNotice("已保存")
        } catch {
            showNotice("保存失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 粘贴栈

    /// 按入栈顺序解析出卡片；历史里已删除的会自动跳过
    public var stackItems: [ClipItem] {
        let byID = Dictionary(uniqueKeysWithValues: repository.items.map { ($0.id, $0) })
        return stackStore.stack.entries.compactMap { byID[$0.clipID] }
    }

    public var stackCount: Int { stackItems.count }

    public func stackPosition(for entry: CardEntry) -> Int? {
        guard case .clip(let item) = entry else { return nil }
        return stackStore.stack.position(of: item.id)
    }

    public func addToStack(_ entry: CardEntry) {
        guard case .clip(let item) = entry else {
            showNotice("只有内容卡片能加入粘贴栈")
            return
        }
        switch stackStore.push(item.id) {
        case .added(let position):
            showNotice("已加入粘贴栈 · 第 \(position) 张")
        case .duplicate(let position):
            showNotice("已在粘贴栈第 \(position) 张")
        case .full:
            showNotice("粘贴栈已满（\(PasteStack.defaultCapacity) 张）")
        }
    }

    public func removeFromStack(_ item: ClipItem) {
        stackStore.remove(item.id)
        showNotice("已移出粘贴栈")
    }

    public func openStackWindow() {
        onOpenStack?()
    }

    public func clearStack() {
        stackStore.clear()
        if filter == .stack { filter = .all }
        showNotice("已清空粘贴栈")
    }

    /// 粘贴栈：取出队首并粘贴，粘完即出栈；失败时由 PasteController 还原。
    /// 队首是 Secret 时先验证——以前这条路径绕过了验证，队列里的密码不经 Touch ID 就能粘出去
    public func pasteNextFromStack() {
        guard let item = stackItems.first else {
            showNotice("粘贴栈是空的")
            return
        }
        guard item.secret else {
            popAndPaste(item)
            return
        }
        Task { [weak self] in
            guard let self, await self.authorize(item, action: "粘贴") else { return }
            // 验证期间队列可能变了：只认仍然是队首的那张
            guard self.stackItems.first?.id == item.id else { return }
            self.popAndPaste(item)
        }
    }

    private func popAndPaste(_ item: ClipItem) {
        pendingStackRestoreID = item.id
        lastStackPaste = (item.id, 0)
        stackStore.popNext()
        onPaste?(item, false)
    }

    /// 撤销最近一次队列粘贴：放回队首
    public func undoStackPaste() {
        guard let last = lastStackPaste else { return }
        stackStore.restore(last.id, at: last.index)
        lastStackPaste = nil
        showNotice("已撤销队列粘贴")
    }

    public func pasteSucceeded() {
        pendingStackRestoreID = nil
    }

    public func handlePasteFailure(_ error: Error) {
        if let id = pendingStackRestoreID { stackStore.restore(id) }
        pendingStackRestoreID = nil
        onError?(error)
    }

    // MARK: - 分类

    public func category(for entry: CardEntry) -> ClipCategory? {
        guard case .clip(let item) = entry else { return nil }
        return category(for: item)
    }

    public func category(for item: ClipItem) -> ClipCategory? {
        item.categoryList.first.flatMap { id in categories.first { $0.id == id } }
    }

    public func categoryCount(_ category: ClipCategory) -> Int {
        repository.items.filter { $0.categoryList.contains(category.id) }.count
    }

    /// Agent 接口改了分类后，让面板重新读取
    public func reloadCategories() {
        categories = categoryStore.load()
    }

    public func createCategory(named rawName: String) -> ClipCategory? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let existing = categories.first(where: { $0.name == name }) { return existing }
        let category = ClipCategory(name: name, colorHex: ClipCategory.colorHex(for: categories.count))
        categories.append(category)
        categoryStore.save(categories)
        return category
    }

    public func renameCategory(_ category: ClipCategory, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != category.name else { return }
        guard let index = categories.firstIndex(where: { $0.id == category.id }) else { return }
        categories[index].name = name
        categoryStore.save(categories)
        showNotice("已重命名为「\(name)」")
    }

    public func deleteCategory(_ category: ClipCategory) {
        categories.removeAll { $0.id == category.id }
        categoryStore.save(categories)
        if filter == .custom(category.id) { filter = .all }
        for item in repository.items where item.categoryList.contains(category.id) {
            repository.setCategories(item.categoryList.filter { $0 != category.id }, for: item.id)
        }
    }

    /// 文本卡片存为片段 / 取消片段
    public func toggleSnippet(_ item: ClipItem) {
        guard item.kind == .text || item.kind == .richText else {
            showNotice("只有文本卡片可以存为片段")
            return
        }
        repository.update(item.id) { $0.isSnippet = $0.snippet ? nil : true }
        showNotice(item.snippet ? "已取消片段" : "已存为片段")
    }

    public func toggle(_ category: ClipCategory, for item: ClipItem) {
        var ids = item.categoryList
        if let index = ids.firstIndex(of: category.id) {
            ids.remove(at: index)
        } else {
            ids.append(category.id)
        }
        repository.setCategories(ids, for: item.id, pinIfNonEmpty: true)
    }

    /// 把当前选中的内容卡片加入 / 移出第 N 个分类（⇧⌘1–9）
    public func assignCategory(index: Int) {
        guard categories.indices.contains(index) else { return }
        guard case .clip(let item)? = selectedEntry else {
            showNotice("请先选中一张内容卡片")
            return
        }
        let category = categories[index]
        let wasMember = item.categoryList.contains(category.id)
        toggle(category, for: item)
        showNotice(wasMember ? "已移出「\(category.name)」" : "已加入「\(category.name)」")
    }

    public func selectCategory(_ id: String?) {
        select(id.map { PanelFilter.custom($0) } ?? .all)
    }

    public func select(_ newFilter: PanelFilter) {
        withAnimation(Motion.quick) {
            filter = newFilter
            query = ""
            selection = filteredEntries.first?.id
            previewEntry = nil
        }
    }

    /// 某类卡片当前有多少张（用于只显示有内容的类型）。
    /// 面板每次重绘都会给每个筛选项各问一次，所以按数据版本缓存：历史没变就不再扫
    public func count(for filter: PanelFilter) -> Int {
        if countCacheRevision != dataRevision {
            countCache = [:]
            countCacheRevision = dataRevision
        }
        if let cached = countCache[filter] { return cached }
        let value = uncachedCount(for: filter)
        countCache[filter] = value
        return value
    }

    private func uncachedCount(for filter: PanelFilter) -> Int {
        switch filter {
        case .all:
            return repository.items.count
        case .kind(let kind):
            return repository.items.filter { $0.kind == kind }.count
        case .actions:
            return repository.actionCards.count
        case .stack:
            return stackItems.count
        case .snippets:
            return repository.items.filter(\.snippet).count
        case .custom(let id):
            return repository.items.filter { $0.categoryList.contains(id) }.count
        }
    }

    // MARK: - 预览

    public func togglePreview() {
        if previewEntry != nil { closePreview() } else { openPreview() }
    }

    public func openPreview() {
        guard let entry = selectedEntry else { return }
        if case .actionTemplate(let def) = entry {
            previewValue = states[def.id] ?? def.parameter?.defaultValue ?? .number(0)
        }
        if case .actionCard(let card, let def) = entry {
            previewValue = card.instance.actionValue ?? def.parameter?.defaultValue ?? .number(0)
        }
        withAnimation(Motion.softSpring) { previewEntry = entry }
    }

    public func closePreview() {
        withAnimation(.easeIn(duration: 0.14)) { previewEntry = nil }
    }

    /// 预览层里按回车：内容 → 粘贴；动作 → 以当前滑块值执行
    public func confirmPreview() {
        guard let entry = previewEntry else { return }
        switch entry {
        case .clip(let item):
            paste(item, plainText: settings.pastePlainTextByDefault)
        case .actionTemplate(let def), .actionCard(_, let def):
            execute(definition: def, value: previewValue)
        }
    }

    // MARK: - 动作执行

    public func execute(definition: ActionDefinition, value: ActionValue?) {
        let normalized = definition.parameter?.normalize(value) ?? value
        // 破坏性动作需要连续两次回车
        if definition.isDestructive, pendingDestructiveID != definition.id {
            pendingDestructiveID = definition.id
            showNotice("再次按回车确认「\(definition.title)」")
            return
        }
        pendingDestructiveID = nil

        let instance = ActionInstance(definitionID: definition.id, actionValue: normalized)
        isExecuting = true
        let registry = self.registry
        Task { [weak self] in
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try registry.execute(instance) } catch { return .failure(error) }
                return .success(())
            }.value
            guard let self else { return }
            self.isExecuting = false
            switch result {
            case .success:
                self.repository.addAction(instance)
                if let normalized { self.states[definition.id] = normalized }
                self.previewEntry = nil
                self.showNotice(Self.successText(definition: definition, value: normalized))
            case .failure(let error):
                self.onError?(error)
            }
        }
    }

    private static func successText(definition: ActionDefinition, value: ActionValue?) -> String {
        guard let parameter = definition.parameter else { return "\(definition.title)已执行" }
        switch parameter.kind {
        case .toggle:
            let on = (value?.boolValue ?? false)
            return "\(definition.title)已\(on ? "开启" : "关闭")"
        case .choice:
            return "\(definition.title)：\(parameter.text(value))"
        case .number:
            return "\(definition.title)已设为 \(parameter.text(value))"
        }
    }

    public func deleteSelected() {
        guard let entry = selectedEntry else { return }
        delete(entry)
    }

    /// ⌘⌫：有多选时需要按两次确认（一次 ⌘A 全选之后手滑删掉整段历史，代价太大）
    public func requestDeleteMarked() {
        let count = markedEntries.count
        guard !markedIDs.isEmpty, count > 0 else {
            deleteSelected()
            return
        }
        guard isConfirmingBatchDelete else {
            isConfirmingBatchDelete = true
            showNotice("再按一次 ⌘⌫ 删除已选的 \(count) 张卡片") { [weak self] in
                self?.isConfirmingBatchDelete = false
            }
            return
        }
        deleteMarked()
    }

    /// 立即删除多选的全部卡片。右键菜单走这里：菜单项上已经写明了张数，本身就是明确意图
    public func deleteMarked() {
        let entries = markedEntries
        guard !markedIDs.isEmpty, !entries.isEmpty else { return }
        isConfirmingBatchDelete = false
        for entry in entries { delete(entry) }
        markedIDs = []
        showNotice("已删除 \(entries.count) 张卡片")
    }

    public func delete(_ entry: CardEntry) {
        if previewEntry?.id == entry.id { previewEntry = nil }
        switch entry {
        case .clip(let item):
            stackStore.remove(item.id)
            repository.remove(item)
        case .actionCard(let card, _): repository.removeAction(card)
        case .actionTemplate: break
        }
    }

    public func togglePin(_ entry: CardEntry) {
        switch entry {
        case .clip(let item): repository.togglePin(item)
        case .actionCard(let card, _): repository.togglePinAction(card)
        case .actionTemplate: break
        }
    }

    public func clearAll() {
        previewEntry = nil
        repository.removeAll()
        showNotice("已清空")
    }

    /// 给面板外部（PanelController）用的提示
    public func notify(_ text: String) {
        showNotice(text)
    }

    /// 显示一条会自动消失的提示。`onExpire` 在提示结束时调用（被新提示顶掉也算结束）
    private func showNotice(_ text: String, onExpire: (() -> Void)? = nil) {
        noticeExpiry?()
        noticeExpiry = onExpire
        withAnimation(Motion.spring) { notice = text }
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            let expiry = self?.noticeExpiry
            self?.noticeExpiry = nil
            withAnimation(.easeIn(duration: 0.2)) { self?.notice = nil }
            expiry?()
        }
    }

    // MARK: - 键盘

    /// 处理面板内的按键事件；返回 true 表示已消费
    public func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)

        switch Int(event.keyCode) {
        case kVK_Escape:
            if previewEntry != nil { closePreview() } else { onClose?() }
            return true
        case kVK_LeftArrow:
            moveSelection(-1)
            return true
        case kVK_RightArrow, kVK_DownArrow:
            moveSelection(1)
            return true
        case kVK_UpArrow:
            moveSelection(-1)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if command {
                pasteNextFromStack()
                return true
            }
            if flags.contains(.option), case .clip(let item)? = selectedEntry {
                paste(item, plainText: true)
                return true
            }
            if previewEntry != nil { confirmPreview() } else { activateSelected() }
            return true
        case kVK_ANSI_S:
            guard command else { return false }
            if !markedIDs.isEmpty {
                addMarkedToStack()
                return true
            }
            guard let entry = selectedEntry else { return true }
            if flags.contains(.shift) {
                if case .clip(let item) = entry { removeFromStack(item) }
            } else {
                addToStack(entry)
            }
            return true
        case kVK_ANSI_C:
            guard command else { return false }
            copyMerged()
            return true
        case kVK_ANSI_A:
            guard command else { return false }
            markAllVisible()
            return true
        case kVK_ANSI_Z:
            guard command else { return false }
            undoStackPaste()
            return true
        case kVK_Space:
            guard !command, query.isEmpty else { return false }
            togglePreview()
            return true
        case kVK_Delete:
            guard command else { return false }
            requestDeleteMarked()
            return true
        default:
            if command, let index = Self.digitKeyCodes.firstIndex(of: event.keyCode) {
                if flags.contains(.shift) {
                    assignCategory(index: index)
                } else {
                    let list = filteredEntries
                    if index < list.count { activate(list[index]) }
                }
                return true
            }
            return false
        }
    }

    /// 1–9 的虚拟键码
    static let digitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
}

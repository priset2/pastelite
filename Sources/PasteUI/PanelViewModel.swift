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
                highlightTerms = ClipSearchQuery.matchingTerms(in: query)
                selection = filteredEntries.first?.id
                previewEntry = nil
            }
        }
    }
    /// 当前搜索拆出来的词；卡片据此把命中的文字加粗。随 query 更新，不单独发布
    public private(set) var highlightTerms: [String] = []
    /// 这次粘贴要把光标往左移几个字符（片段里的 `{cursor}`），由 PanelController 在粘贴时读取
    public private(set) var pendingCursorBack = 0
    /// 片段里有 `{ask:字段}` 时，交给界面收集填写结果；回传 nil 表示用户取消，这次就不粘贴了
    public var snippetForm: (([String], @escaping ([String: String]?) -> Void) -> Void)?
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
    /// 最近一次删掉的卡片，⌘Z 可以从废纸篓恢复
    private var lastTrashedIDs: [UUID] = []

    private let categoryStore: CategoryStore
    public let stackStore: StackStore
    /// Secret 卡片使用前的身份验证；默认走 Touch ID / 登录密码，测试里换成直接放行
    public var secretGate: SecretAuthenticator = SecretGate.system
    public let repository: HistoryRepository
    public let settings: AppSettings
    public let registry: ModuleRegistry
    let pasteService: PasteService

    public var onSaveToDirectory: ((ClipItem) -> Void)?
    public var onClose: (() -> Void)?
    /// 粘贴内容卡片：(条目, 是否纯文本)
    public var onPaste: ((ClipItem, Bool) -> Void)?
    /// 以文件形式粘贴（图片 → PNG，文本 → TXT）

    /// 打开独立的粘贴队列浮窗
    public var onOpenStack: (() -> Void)?
    /// 打开主界面（由 AppContainer 注入：先收起面板，再把主窗口亮出来）
    public var onOpenMainWindow: (() -> Void)?
    /// 悬浮置顶：把卡片钉在屏幕最前。返回 false 表示满了（由 AppContainer 接到 PinnedCardsController）
    public var onPinFloating: ((ClipItem) -> Bool)?
    public var onUnpinFloating: ((ClipItem) -> Void)?
    public var isFloatingPinned: ((UUID) -> Bool)?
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

        // 废纸篓增减时刷新列表；清空废纸篓后退回「全部」
        repository.$trash
            .receive(on: DispatchQueue.main)
            .sink { [weak self] trash in
                guard let self else { return }
                self.dataRevision &+= 1
                self.invalidateFilteredEntries()
                self.objectWillChange.send()
                if self.filter == .trash, trash.isEmpty { self.filter = .all }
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
        case .trash:
            base = repository.trash.map { CardEntry.clip($0.item) }
        case .frequentlyUsed:
            // 按粘贴次数从多到少；次数相同的还是新的在前
            base = base
                .filter { $0.timesUsed > 0 }
                .sorted { lhs, rhs in
                    if lhs.timesUsed != rhs.timesUsed { return lhs.timesUsed > rhs.timesUsed }
                    return (lhs.createdAt ?? .distantPast) > (rhs.createdAt ?? .distantPast)
                }
        }
        let result: [CardEntry]
        if keyword.isEmpty {
            result = base
        } else {
            let search = ClipSearchQuery.parse(keyword)
            var scored: [(entry: CardEntry, match: ClipSearchQuery.Match)] = []
            for entry in base {
                let match: ClipSearchQuery.Match?
                switch entry {
                case .clip(let item):
                    match = search.match(for: item)
                case .actionTemplate, .actionCard:
                    match = search.matchAction(searchableText: entry.searchableText)
                }
                if let match { scored.append((entry, match)) }
            }
            // 有搜索词时按相关度排，而不是按时间：全是精确命中的在前，其次分数高的；
            // 分数一样才轮到新的在前
            scored.sort { lhs, rhs in
                if lhs.match.allExact != rhs.match.allExact { return lhs.match.allExact }
                if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
                return (lhs.entry.createdAt ?? .distantPast) > (rhs.entry.createdAt ?? .distantPast)
            }
            result = scored.map(\.entry)
        }
        filteredCache = result
        filteredCacheKey = key
        // id 列表和下标一起缓存：面板每次求值都要拿 id 列表，2000 张卡片现拼一遍字符串要一两毫秒
        cachedIDs = result.map(\.id)
        filteredIndexes = Dictionary(cachedIDs.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        listRevision &+= 1
        return result
    }

    /// 列表里的一张卡片：它在当前列表里的下标和内容
    public struct CardSlot: Equatable {
        public let index: Int
        public let entry: CardEntry
    }

    /// 卡片列表的 id，和 `filteredEntries` 一起缓存
    public var filteredIDs: [String] {
        // 缓存刚失效（仓库变了、搜索词变了）而列表还没重算：先重算，保证 id 和列表是同一份
        if filteredCache == nil { _ = filteredEntries }
        return cachedIDs
    }
    private var cachedIDs: [String] = []
    private var filteredIndexes: [String: Int] = [:]
    /// 卡片列表的代次：筛选结果每重算一次加一。视图层拿它当「列表变没变」的判断依据
    public private(set) var listRevision = 0

    /// 某张卡片在当前列表里的下标和内容；不在列表里（刚被筛掉）时为 nil
    public func card(at id: String) -> CardSlot? {
        let entries = filteredEntries
        guard let index = filteredIndexes[id] else { return nil }
        return CardSlot(index: index, entry: entries[index])
    }

    /// 当前筛选下是否有废纸篓里的卡片（这时回车、右键的语义都变成「恢复 / 彻底删除」）
    public var isShowingTrash: Bool { filter == .trash }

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

    /// 面板当前是不是显示着。进场、退场动画在窗口层做，这里只用来管视图的状态（搜索框的焦点、没收完的输入）
    @Published public private(set) var isPresented = false

    /// 面板显示之后调用
    public func markPresented() { isPresented = true }

    /// 面板开始收起时调用
    public func markDismissed() {
        flushLiveAdjustment()
        isPresented = false
    }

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
        // 刚实时调过的值优先于卡片上记的旧值：同一个动作的几张卡片显示的都是系统现在的值
        case .actionCard(let card, let def): return states[def.id] ?? card.instance.actionValue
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
        Task { [weak self] in
            await self?.refreshStates(token: self?.nextStateRefreshToken() ?? 0, definitions: definitions)
        }
    }

    private func nextStateRefreshToken() -> Int {
        stateRefreshToken &+= 1
        return stateRefreshToken
    }

    /// 取状态并写回卡片，做完了才返回。面板打开时用的是不等它的 `refreshStates()`；
    /// 测试里用这个，等的就是「结果写回来了」这件事本身，不靠轮询猜时间
    public func refreshStatesAndApply() async {
        let definitions = registry.definitions.filter { $0.parameter != nil && !$0.stateNeedsConsent }
        guard !definitions.isEmpty else { return }
        await refreshStates(token: nextStateRefreshToken(), definitions: definitions)
    }

    private func refreshStates(token: Int, definitions: [ActionDefinition]) async {
        let registry = self.registry
        let result = await Task.detached(priority: .utility) {
            await registry.currentValues(for: definitions)
        }.value
        // 面板已经收起又打开过：这一轮是旧的，丢掉
        guard !result.isEmpty, token == stateRefreshToken else { return }
        states.merge(result) { _, new in new }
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

    /// 卡片流正在滚动：滚动期间不响应悬停选中。
    /// 鼠标真的再动一下（`allowHoverSelection`）才恢复——指针停在原地时卡片从它底下滑过，不该改选中
    public func noteScrolling() {
        hoverSelectionSuppressed = true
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
            // 废纸篓里按回车是把卡片找回来，不是把它粘出去
            if isShowingTrash {
                restore(item)
                return
            }
            paste(item, plainText: settings.pastePlainTextByDefault)
        case .actionTemplate:
            select(entry.id)
            openPreview()
        case .actionCard(let card, let def):
            execute(definition: def, value: card.instance.actionValue)
        }
    }

    public func paste(_ item: ClipItem, plainText: Bool = false, transform: TextTransform? = nil) {
        if isTrashed(item) {
            restore(item)
            return
        }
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
    /// 「保存到指定目录…」：弹系统的保存框（贴在面板上），选好地方再写文件。Secret 先验证
    public func saveToDirectory(_ item: ClipItem) {
        guard CardEntry.clip(item).canSaveToDisk else {
            showNotice("这张卡片没有可以保存的文件")
            return
        }
        guard item.secret else {
            onSaveToDirectory?(item)
            return
        }
        Task { [weak self] in
            guard let self, await self.authorize(item, action: "保存") else { return }
            self.onSaveToDirectory?(item)
        }
    }

    /// 「粘贴为文件」：把卡片写成文件，在面板最前面新建一张文件卡片并选中它。
    /// 之后由用户决定往哪儿粘：回车、⌘V 到访达、邮件这类接收文件的窗口。
    /// Secret 先验证；没有文件形态的卡片（链接、颜色）给出提示
    public func pasteAsFile(_ item: ClipItem) {
        guard pasteService.fileData(for: item) != nil else {
            showNotice("这张卡片不能以文件形式粘贴")
            return
        }
        guard item.secret else {
            makeFileCard(from: item)
            return
        }
        Task { [weak self] in
            guard let self, await self.authorize(item, action: "保存为文件") else { return }
            self.makeFileCard(from: item)
        }
    }

    private func makeFileCard(from item: ClipItem) {
        guard let card = pasteService.exportAsFileCard(item) else {
            showNotice("没能写出文件，请稍后再试")
            return
        }
        let stored = repository.add(card)
        let id = CardEntry.clip(stored).id
        // 正在筛选或搜索、新卡片不在当前列表里时，切回「全部」，保证用户看得到它
        if !filteredEntries.contains(where: { $0.id == id }) { select(.all) }
        if !filteredEntries.contains(where: { $0.id == id }) { query = "" }
        selection = id
        previewEntry = nil
        showNotice("已在最前面生成文件卡片 · 回车粘贴到访达、邮件等窗口")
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

    /// - Parameter formAsked: 片段里的空位已经问过用户了。填空回调会带着答案再进来一次，这次不能再问，
    ///   否则表单会一遍遍地重新弹出来
    private func performPaste(_ item: ClipItem, plainText: Bool, transform: TextTransform?,
                              answers: [String: String] = [:], formAsked: Bool = false) {
        withAnimation(.easeIn(duration: 0.12)) { previewEntry = nil }
        var output = item
        var plain = plainText
        pendingCursorBack = 0
        if item.snippet {
            let template = item.text ?? ""
            // 片段里留了空位：先让界面问一遍，用户填了再粘。用户全部留空也照常展开
            let fields = SnippetExpander.fields(in: template)
            if !fields.isEmpty, !formAsked, let snippetForm {
                snippetForm(fields) { [weak self] filled in
                    guard let self, let filled else { return }
                    self.performPaste(item, plainText: plainText, transform: transform,
                                      answers: filled, formAsked: true)
                }
                return
            }
            let expanded = SnippetExpander.expandWithCursor(template, clipboard: pasteService.clipboardText,
                                                            answers: answers)
            output.text = expanded.text
            if let offset = expanded.cursorOffset { pendingCursorBack = expanded.text.count - offset }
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

    /// 只复制一小段文字（识别出的验证码、快递单号）。声明成「保密、瞬态」：
    /// 这几个数字本来就排在「不记录」的位置，不该再单独成一张卡片进历史
    public func copyText(_ text: String) {
        pasteService.writeSensitiveText(text)
        showNotice("已复制")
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

    /// 面板左上角的「主界面」：收起预览，交给外面去开窗口
    public func openMainWindow() {
        guard let onOpenMainWindow else { return }
        closePreview()
        onOpenMainWindow()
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

    /// ⌘Z：先撤销最近一次队列粘贴（放回队首）；没有的话再撤销最近一次删除（从废纸篓恢复）
    public func undoStackPaste() {
        if let last = lastStackPaste {
            stackStore.restore(last.id, at: last.index)
            lastStackPaste = nil
            showNotice("已撤销队列粘贴")
        } else if !lastTrashedIDs.isEmpty {
            let count = lastTrashedIDs.count
            for id in lastTrashedIDs { repository.restore(fromTrash: id) }
            lastTrashedIDs = []
            showNotice("已恢复 \(count) 张卡片")
        }
    }

    // MARK: - 废纸篓

    public func isTrashed(_ item: ClipItem) -> Bool {
        repository.trash.contains { $0.id == item.id }
    }

    /// 从废纸篓恢复到历史最前面
    public func restore(_ item: ClipItem) {
        guard isTrashed(item) else { return }
        repository.restore(fromTrash: item.id)
        lastTrashedIDs.removeAll { $0 == item.id }
        showNotice("已恢复到历史最前面")
    }

    /// 彻底删除废纸篓里的一张卡片。右键菜单走这里：菜单项上已经写明了「彻底删除」
    public func deletePermanently(_ item: ClipItem) {
        guard isTrashed(item) else { return }
        repository.deletePermanently(fromTrash: item.id)
        lastTrashedIDs.removeAll { $0 == item.id }
        showNotice("已彻底删除")
    }

    /// 弹出确认框；确认后由界面调用 `emptyTrash()`
    public func requestEmptyTrash() {
        guard !repository.trash.isEmpty else {
            showNotice("废纸篓是空的")
            return
        }
        isConfirmingEmptyTrash = true
    }

    public func emptyTrash() {
        repository.emptyTrash()
        lastTrashedIDs = []
        showNotice("已清空废纸篓")
    }

    /// 「清空废纸篓」确认框是否打开
    @Published public var isConfirmingEmptyTrash = false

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
        case .trash:
            return repository.trash.count
        case .frequentlyUsed:
            return repository.items.filter { $0.timesUsed > 0 }.count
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

    /// 预览层里按回车：内容 → 粘贴；带取值的动作（亮度、开关、选项）→ 已经实时生效了，直接收起；
    /// 不带取值的动作 → 执行
    public func confirmPreview() {
        guard let entry = previewEntry else { return }
        switch entry {
        case .clip(let item):
            paste(item, plainText: settings.pastePlainTextByDefault)
        case .actionTemplate(let def), .actionCard(_, let def):
            if def.parameter != nil, !def.isDestructive {
                closePreview()
            } else {
                execute(definition: def, value: previewValue)
            }
        }
    }

    // MARK: - 实时调整

    /// 还有没打到系统上的调整时，记着是哪个动作；面板收起的那一刻补上
    private var liveDefinition: ActionDefinition?
    private var liveBusy = false
    private var livePending: Double?
    private var liveFlush: Task<Void, Never>?
    private var liveLastRun = Date.distantPast

    /// 调整功能卡片的取值，实时生效。`steps` 为负是调小。
    ///
    /// - 卡片流里（没开预览）：只调数值卡片（亮度、音量），由 `↑` `↓` 触发；`←` `→` 永远是换卡片
    /// - 预览里：数值增减，开关拨一下，选项换到下一个 / 上一个，四个方向键都归它
    ///
    /// 返回 false 表示这张卡片没什么可调的，或者已经到头了、调不动，按键另作他用
    public func adjustSelected(steps: Int) -> Bool {
        guard let entry = previewEntry ?? selectedEntry,
              let def = entry.definition, let parameter = def.parameter, !def.isDestructive else { return false }
        let inPreview = previewEntry != nil
        let shown = parameter.normalize(inPreview ? previewValue : (state(for: entry) ?? parameter.defaultValue))
        let next: ActionValue
        switch parameter.kind {
        case .number:
            let current = shown.numberValue ?? parameter.numberDefault
            next = .number(min(max(current + Double(steps) * parameter.step, parameter.minValue), parameter.maxValue))
        case .toggle:
            // 不在预览里不拨开关：卡片流里的回车、空格才是打开它的方式，免得路过时误触
            guard inPreview else { return false }
            next = .toggle(!(shown.boolValue ?? parameter.boolDefault))
        case .choice:
            guard inPreview, !parameter.options.isEmpty else { return false }
            let current = shown.choiceValue ?? parameter.choiceDefault
            let index = parameter.options.firstIndex { $0.id == current } ?? 0
            let target = min(max(index + (steps >= 0 ? 1 : -1), 0), parameter.options.count - 1)
            guard target != index else { return false }
            next = .choice(parameter.options[target].id)
        }
        guard parameter.normalize(next) != shown else { return false }
        if inPreview {
            withAnimation(Motion.quick) { previewValue = next }
        }
        applyLive(definition: def, value: next)
        return true
    }

    /// 预览里的滑块、开关、选项拖动时实时生效，不用等回车
    public func previewValueChanged() {
        guard let def = previewEntry?.definition else { return }
        applyLive(definition: def, value: previewValue)
    }

    /// 立刻把动作做一遍（设定亮度、音量这类「设成多少」的动作，做几遍都一样，适合边拖边生效）。
    /// 卡片上的读数马上变；系统那头按住连发时节流：刚打过的不重复打，停手一小会儿后补上最后一个值。
    /// 「清空废纸篓」这类做一遍就够、做几遍会出事的动作不走这里
    public func applyLive(definition: ActionDefinition, value: ActionValue) {
        guard let parameter = definition.parameter, !definition.isDestructive else { return }
        let normalized = parameter.normalize(value)
        liveDefinition = definition
        states[definition.id] = normalized
        guard let number = normalized.numberValue else {
            // 开关、选项：直接做
            livePending = nil
            runLive(definition, normalized)
            return
        }
        livePending = number
        if !liveBusy, Date().timeIntervalSince(liveLastRun) >= 0.08 {
            runLive(definition, normalized)
        } else if liveFlush == nil {
            // 刚打过、或者上一发还没做完：停手 0.12 秒后补上最后的值
            liveFlush = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 120_000_000)
                guard let self, !Task.isCancelled else { return }
                self.liveFlush = nil
                if !self.liveBusy, let pending = self.livePending { self.runLive(definition, .number(pending)) }
            }
        }
    }

    private func runLive(_ definition: ActionDefinition, _ value: ActionValue) {
        liveFlush?.cancel()
        liveFlush = nil
        livePending = nil
        liveBusy = true
        liveLastRun = Date()
        let instance = ActionInstance(definitionID: definition.id, actionValue: value)
        let registry = self.registry
        Task { [weak self] in
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try registry.execute(instance) } catch { return .failure(error) }
                return .success(())
            }.value
            guard let self else { return }
            self.liveBusy = false
            if let pending = self.livePending {
                self.runLive(definition, .number(pending))
            } else {
                self.liveDefinition = nil
                if case .failure(let error) = result { self.onError?(error) }
            }
        }
    }

    /// 面板收起：还有没打出去的值，现在补上
    public func flushLiveAdjustment() {
        guard let def = liveDefinition, !liveBusy, let pending = livePending else { return }
        runLive(def, .number(pending))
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

    /// ⌘⌫：有多选时需要按两次确认（一次 ⌘A 全选之后手滑删掉整段历史，代价太大）。
    /// 在废纸篓里是彻底删除，同样按两次
    public func requestDeleteMarked() {
        let count = markedEntries.count
        guard !markedIDs.isEmpty, count > 0 else {
            deleteSelected()
            return
        }
        guard isConfirmingBatchDelete else {
            isConfirmingBatchDelete = true
            showNotice(isShowingTrash
                       ? "再按一次 ⌘⌫ 彻底删除已选的 \(count) 张卡片，不能恢复"
                       : "再按一次 ⌘⌫ 删除已选的 \(count) 张卡片") { [weak self] in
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
        var trashed: [UUID] = []
        for entry in entries {
            if case .clip(let item) = entry, !item.secret, !isTrashed(item) { trashed.append(item.id) }
            delete(entry)
        }
        markedIDs = []
        lastTrashedIDs = trashed
        showNotice("已删除 \(entries.count) 张卡片")
    }

    public func delete(_ entry: CardEntry) {
        if previewEntry?.id == entry.id { previewEntry = nil }
        switch entry {
        case .clip(let item):
            // 已经在废纸篓里的：这次是彻底删除
            if isTrashed(item) {
                deletePermanently(item)
                return
            }
            stackStore.remove(item.id)
            repository.remove(item)
            // Secret 卡片不进废纸篓，删了就是删了，没什么可撤销的
            lastTrashedIDs = item.secret ? [] : [item.id]
            if !item.secret { showNotice("已移到废纸篓 · ⌘Z 撤销") }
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

    /// 悬浮置顶 / 取消：卡片钉在屏幕最前，所有桌面都可见。Secret 卡片先验证
    public func toggleFloatingPin(_ item: ClipItem) {
        if isFloatingPinned(item.id) {
            onUnpinFloating?(item)
            showNotice("已取消悬浮置顶")
            return
        }
        guard !item.secret else {
            Task { [weak self] in
                guard let self, await self.authorize(item, action: "悬浮置顶") else { return }
                self.pinFloating(item)
            }
            return
        }
        pinFloating(item)
    }

    /// 这张卡片是不是正钉在屏幕上
    public func isFloatingPinned(_ itemID: UUID) -> Bool { isFloatingPinned?(itemID) == true }

    /// 右键菜单用：动作卡片没有悬浮置顶
    public func isFloatingPinned(_ entry: CardEntry) -> Bool {
        guard case .clip(let item) = entry else { return false }
        return isFloatingPinned(item.id)
    }

    private func pinFloating(_ item: ClipItem) {
        if onPinFloating?(item) == false {
            showNotice("悬浮卡片最多 \(PinnedCardsController.limit) 张，先取消几张")
        } else {
            showNotice("已悬浮置顶 · 鼠标移到卡片上，点 ✕ 取消")
        }
    }

    public func clearAll() {
        previewEntry = nil
        repository.removeAll()
        // 清空的卡片都在废纸篓里，⌘Z 可以一次全找回来
        lastTrashedIDs = repository.trash.map(\.id)
        showNotice("已清空，卡片在废纸篓里保留 30 天")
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

    /// 最近一次往搜索框 / 板块输入框里打字的时间
    private var lastTypedAt = Date.distantPast
    /// 这么久之内接着按的空格算「还在打字」
    public var typingBurst: TimeInterval = 0.9

    /// 用户刚才（不到一秒）往输入框里打了一个字
    public var isTyping: Bool { Date().timeIntervalSince(lastTypedAt) < typingBurst }

    /// 每次有按键没被面板消费、交给输入框去打字之后调用（PanelController）
    public func noteTyping() {
        lastTypedAt = Date()
    }

    /// 处理面板内的按键事件；返回 true 表示已消费
    public func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)

        switch Int(event.keyCode) {
        case kVK_Escape:
            if previewEntry != nil { closePreview() } else { onClose?() }
            return true
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow:
            // 预览开着：方向键调预览里的取值（数值、开关、选项），实时生效
            let right = event.keyCode == kVK_RightArrow
            let up = event.keyCode == kVK_UpArrow
            let step = flags.contains(.shift) ? 10 : 1
            if !command, previewEntry != nil,
               adjustSelected(steps: (right || up) ? step : -step) { return true }
            // 卡片流里：横向键永远换卡片。纵向键先看选中的是不是亮度、音量这类数值卡片，
            // 是就调它（↑ 调大，⇧ 一次 10 格），到头了或者不是数值卡片，再拿来换卡片
            let vertical = up || event.keyCode == kVK_DownArrow
            if !command, vertical, previewEntry == nil,
               adjustSelected(steps: (up ? 1 : -1) * (flags.contains(.shift) ? 10 : 1)) { return true }
            moveSelection(right || event.keyCode == kVK_DownArrow ? 1 : -1)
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
            // 空格有两个身份：打字打到一半时是词之间的空格（「发票 2026」），停下来之后是「预览」。
            // 搜索框空着的时候永远算预览；有字的时候看用户是不是还在连续输入（见 noteTyping）
            guard !command, query.isEmpty || !isTyping else { return false }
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

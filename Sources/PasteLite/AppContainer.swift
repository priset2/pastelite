import AppKit
import Combine
import PasteCore
import PasteInfra
import PasteUI

/// 依赖组装：整个应用只有这里知道具体实现。
/// 替换存储实现、注册新模块都只改这里。
@MainActor
final class AppContainer {
    let settings: AppSettings
    let imageStore: ImageStore
    let categoryStore: CategoryStore
    let ruleStore: RuleStore
    let stackStore: StackStore
    let historyStore: HistoryPersisting
    let actionStore: ActionCardPersisting
    let repository: HistoryRepository
    let pasteService: PasteService
    let watcher: ClipboardWatcher
    let hotkeyManager: HotkeyManager
    let factory: ClipItemFactory
    let registry: ModuleRegistry
    let tombstoneStore: TombstoneStore
    let syncService: ICloudSyncService
    let aiStore: AISettingsStore
    let settingsRouter = SettingsRouter()
    private var cancellables = Set<AnyCancellable>()

    init() {
        let support = AppPaths.applicationSupport
        settings = AppSettings()
        imageStore = ImageStore(directory: AppPaths.images)
        let categories = CategoryStore(directory: support)
        categoryStore = categories
        stackStore = StackStore(directory: support)
        ruleStore = RuleStore(directory: support) { name, colorHex in
            var all = categories.load()
            if let existing = all.first(where: { $0.name == name }) { return existing.id }
            let category = ClipCategory(name: name, colorHex: colorHex)
            all.append(category)
            categories.save(all)
            return category.id
        }
        historyStore = JSONHistoryStore(directory: support)
        actionStore = JSONActionStore(directory: support)
        tombstoneStore = TombstoneStore(directory: support)
        repository = HistoryRepository(store: historyStore, actionStore: actionStore, tombstoneStore: tombstoneStore,
                                       trashStore: JSONFileStore(fileURL: support.appendingPathComponent("trash.json")),
                                       imageStore: imageStore, limit: settings.historyLimit,
                                       retentionDays: settings.retentionDays, managedFiles: .standard)
        pasteService = PasteService(imageStore: imageStore)
        watcher = ClipboardWatcher()
        hotkeyManager = HotkeyManager()
        factory = ClipItemFactory(imageStore: imageStore)
        registry = ModuleRegistry()
        aiStore = AISettingsStore()

        // 功能模块注册处：新模块在这里加一行
        registry.register(AppearanceModule())
        registry.register(AudioModule())
        registry.register(PowerModule())
        registry.register(StorageModule())
        registry.register(ConnectivityModule())
        registry.register(SystemSettingsModule())
        syncService = ICloudSyncService(settings: settings, repository: repository, imageStore: imageStore, factory: factory)

        // AI 卡片模块：执行时打开对话窗口（在主线程）
        registry.register(AIChatModule { [weak self] template, content in
            Task { @MainActor in
                self?.aiChatController.show(template: template, content: content)
            }
        })

        // 场景卡片：复用已注册动作，按顺序执行
        registry.register(SceneModule(registry: registry))

        pasteService.onWrite = { [watcher] in watcher.sync() }
        // 每次 ⌘V 真正发出去之后记一次使用，「常用」排序靠它
        pasteService.onPasteCompleted = { [repository] id in repository.markUsed(id) }

        // 屏幕共享、录屏时不显示窗口内容（设置 → 隐私）
        WindowPrivacy.configure(settings)

        settings.$historyLimit
            .dropFirst()
            .removeDuplicates()
            .sink { [repository] limit in repository.setLimit(limit) }
            .store(in: &cancellables)
        // 按天保留：改了设置立即生效，过期的卡片马上淘汰
        settings.$retentionDays
            .dropFirst()
            .removeDuplicates()
            .sink { [repository] days in repository.setRetention(days: days) }
            .store(in: &cancellables)

        // 重新复制已有内容时，旧卡片会被同内容的新卡片取代（id 变了）。
        // 粘贴队列只存 id，要把位置让给新卡片，否则队列里这一格会悄悄消失
        repository.onReplace = { [stackStore] old, new in
            stackStore.relink(from: old.id, to: new.id)
        }
    }

    // MARK: - 统计

    private(set) lazy var statsViewModel = StatsViewModel(
        repository: repository, registry: registry,
        categoryStore: categoryStore, imageDirectory: AppPaths.images
    )
    private(set) lazy var statsWindow = StatsWindowController(viewModel: statsViewModel, settings: settings)

    // MARK: - Agent 接口

    /// agentToken 只在启用时生成，避免无谓地在磁盘上留文件
    private(set) lazy var agentRouter: AgentRouter = {
        let router = AgentRouter(repository: repository, registry: registry,
                                 categoryStore: categoryStore, pasteService: pasteService)
        router.onCategoriesChanged = { [weak self] in
            Task { @MainActor in self?.panelViewModel.reloadCategories() }
        }
        // Agent 接口的记录开关：接到剪贴板监听器上
        router.recording = { [watcher] paused in
            if let paused { watcher.isPaused = paused }
            return watcher.isPaused
        }
        return router
    }()

    private(set) lazy var agentServer: AgentServer = {
        let router = agentRouter
        return AgentServer(token: AgentTokenStore.loadOrCreate()) { request in
            await router.handle(request)
        }
    }()

    var agentToken: String { AgentTokenStore.loadOrCreate() }

    func startAgentServerIfNeeded() {
        settings.onAgentAPIChanged = { [weak self] enabled in
            Task { @MainActor in self?.applyAgentSetting(enabled: enabled) }
        }
        applyAgentSetting(enabled: settings.agentAPIEnabled)
    }

    func restartAgentServer() {
        agentServer.stop()
        let router = agentRouter
        agentServer = AgentServer(token: AgentTokenStore.loadOrCreate()) { request in
            await router.handle(request)
        }
        applyAgentSetting(enabled: settings.agentAPIEnabled)
    }

    private func applyAgentSetting(enabled: Bool) {
        guard enabled else {
            agentServer.stop()
            return
        }
        agentServer.stop()
        agentServer.start(port: UInt16(clamping: settings.agentAPIPort))
    }

    // MARK: - 面板

    private(set) lazy var panelViewModel: PanelViewModel = {
        let viewModel = PanelViewModel(
            repository: repository, settings: settings, registry: registry,
            pasteService: pasteService, categoryStore: categoryStore, stackStore: stackStore
        )
        viewModel.onOpenAIChat = { [weak self] in self?.aiChatController.show() }
        viewModel.onOpenStack = { [weak self] in self?.stackWindow.show() }
        viewModel.onOpenMainWindow = { [weak self] in
            // 两个窗口不能叠在一起：面板先走，主窗口再亮出来
            self?.panelController.hide()
            self?.mainWindowController.show()
        }
        viewModel.onPinFloating = { [weak self] item in self?.pinnedCards.pin(item) ?? false }
        viewModel.onUnpinFloating = { [weak self] item in self?.pinnedCards.unpin(item.id) }
        viewModel.isFloatingPinned = { [weak self] id in self?.pinnedCards.isPinned(id) ?? false }
        viewModel.onAskAI = { [weak self] template, content in
            self?.aiChatController.show(template: template, content: content)
        }
        viewModel.followRecording(of: watcher)
        return viewModel
    }()
    private(set) lazy var panelController: PanelController = {
        let controller = PanelController(viewModel: panelViewModel, pasteService: pasteService, ruleStore: ruleStore)
        controller.onWillShow = { [watcher] in watcher.captureNow() }
        return controller
    }()

    // MARK: - 悬浮置顶

    /// 钉在屏幕最前的卡片。位置和卡片 id 存在 pinned.json，重启后恢复（Secret 卡片除外）
    private(set) lazy var pinnedCards: PinnedCardsController = {
        PinnedCardsController(
            repository: repository,
            store: JSONFileStore(fileURL: AppPaths.applicationSupport.appendingPathComponent("pinned.json")),
            makeWindow: PinnedCardsController.windowFactory(pasteService: pasteService, ruleStore: ruleStore,
                                                            settings: settings, imageStore: imageStore)
        )
    }()

    // MARK: - 粘贴队列

    private(set) lazy var stackWindowViewModel = StackWindowViewModel(
        repository: repository, stackStore: stackStore
    )
    private(set) lazy var stackWindow: StackWindowController = {
        StackWindowController(viewModel: stackWindowViewModel, pasteService: pasteService,
                              ruleStore: ruleStore, settings: settings)
    }()

    // MARK: - AI

    private(set) lazy var aiChatViewModel: AIChatViewModel = {
        let viewModel = AIChatViewModel(store: aiStore)
        viewModel.onOpenSettings = { [weak self] in
            self?.aiChatController.hide()
            self?.settingsWindow.show(tab: .ai)
        }
        return viewModel
    }()
    private(set) lazy var aiChatController: AIChatController = AIChatController(
        viewModel: aiChatViewModel, settings: settings
    )

    // MARK: - 设置

    lazy var settingsViewModel: SettingsViewModel = {
        let viewModel = SettingsViewModel(
            settings: settings, repository: repository, registry: registry,
            sync: syncService, ai: aiChatViewModel,
            ruleStore: ruleStore, categoryStore: categoryStore, pasteService: pasteService
        )
        viewModel.onAgentTokenRegenerated = { [weak self] in self?.restartAgentServer() }
        viewModel.onCategoriesChanged = { [weak self] in self?.panelViewModel.reloadCategories() }
        // 设置里的「记录剪贴板」开关，以及别处（菜单栏、Agent、快捷指令）暂停时的状态同步
        viewModel.onSetRecording = { [watcher] paused in watcher.isPaused = paused }
        viewModel.recordingPaused = watcher.isPaused
        watcher.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak viewModel] paused in viewModel?.recordingPaused = paused }
            .store(in: &cancellables)
        return viewModel
    }()

    lazy var settingsWindow = SettingsWindowController(viewModel: settingsViewModel, router: settingsRouter)

    // MARK: - 主界面

    private(set) lazy var homeViewModel: HomeViewModel = {
        let vm = HomeViewModel(settings: settings, repository: repository, registry: registry, sync: syncService,
                               categoryStore: categoryStore, watcher: watcher)
        vm.openPanel = { [weak self] in self?.panelController.toggle() }
        vm.openSettings = { [weak self] in self?.onOpenSettings?() }
        vm.openStats = { [weak self] in self?.statsWindow.show() }
        return vm
    }()
    private(set) lazy var mainWindowController = MainWindowController(
        content: HomeView(viewModel: homeViewModel), settings: settings
    )

    /// 由 AppDelegate 注入：打开「设置」窗口
    var onOpenSettings: (() -> Void)?
}

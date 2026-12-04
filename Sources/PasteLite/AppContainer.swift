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
        categoryStore = CategoryStore(directory: support)
        historyStore = JSONHistoryStore(directory: support)
        actionStore = JSONActionStore(directory: support)
        tombstoneStore = TombstoneStore(directory: support)
        repository = HistoryRepository(store: historyStore, actionStore: actionStore, tombstoneStore: tombstoneStore,
                                       imageStore: imageStore, limit: settings.historyLimit)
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

        pasteService.onWrite = { [watcher] in watcher.sync() }

        settings.$historyLimit
            .dropFirst()
            .removeDuplicates()
            .sink { [repository] limit in repository.setLimit(limit) }
            .store(in: &cancellables)
    }

    // MARK: - 面板

    private(set) lazy var panelViewModel: PanelViewModel = {
        let viewModel = PanelViewModel(
            repository: repository, settings: settings, registry: registry,
            pasteService: pasteService, categoryStore: categoryStore
        )
        viewModel.onOpenAIChat = { [weak self] in self?.aiChatController.show() }
        viewModel.onAskAI = { [weak self] template, content in
            self?.aiChatController.show(template: template, content: content)
        }
        return viewModel
    }()
    private(set) lazy var panelController: PanelController = {
        let controller = PanelController(viewModel: panelViewModel, pasteService: pasteService)
        controller.onWillShow = { [watcher] in watcher.captureNow() }
        return controller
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

    lazy var settingsViewModel = SettingsViewModel(
        settings: settings, repository: repository, registry: registry,
        sync: syncService, ai: aiChatViewModel
    )

    lazy var settingsWindow = SettingsWindowController(viewModel: settingsViewModel, router: settingsRouter)

    // MARK: - 主界面

    private(set) lazy var homeViewModel: HomeViewModel = {
        let vm = HomeViewModel(settings: settings, repository: repository, registry: registry, sync: syncService)
        vm.openPanel = { [weak self] in self?.panelController.toggle() }
        vm.openSettings = { [weak self] in self?.onOpenSettings?() }
        return vm
    }()
    private(set) lazy var mainWindowController = MainWindowController(
        content: HomeView(viewModel: homeViewModel), settings: settings
    )

    /// 由 AppDelegate 注入：打开「设置」窗口
    var onOpenSettings: (() -> Void)?
}

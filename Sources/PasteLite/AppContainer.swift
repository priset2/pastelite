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
    private var cancellables = Set<AnyCancellable>()

    init() {
        let support = AppPaths.applicationSupport
        settings = AppSettings()
        imageStore = ImageStore(directory: AppPaths.images)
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

        // 功能模块注册处：新模块在这里加一行
        registry.register(SystemActionsModule())
        syncService = ICloudSyncService(settings: settings, repository: repository, imageStore: imageStore, factory: factory)

        pasteService.onWrite = { [watcher] in watcher.sync() }

        settings.$historyLimit
            .dropFirst()
            .removeDuplicates()
            .sink { [repository] limit in repository.setLimit(limit) }
            .store(in: &cancellables)
    }

    // MARK: - 面板

    private(set) lazy var panelViewModel: PanelViewModel = PanelViewModel(
        repository: repository, settings: settings, registry: registry, pasteService: pasteService
    )
    private(set) lazy var panelController: PanelController = PanelController(
        viewModel: panelViewModel, pasteService: pasteService
    )

    // MARK: - 设置

    lazy var settingsViewModel = SettingsViewModel(settings: settings, repository: repository, registry: registry, sync: syncService)

    // MARK: - 主界面

    private(set) lazy var homeViewModel: HomeViewModel = {
        let vm = HomeViewModel(settings: settings, repository: repository, registry: registry, sync: syncService)
        vm.openPanel = { [weak self] in self?.panelController.toggle() }
        vm.openSettings = { [weak self] in self?.onOpenSettings?() }
        return vm
    }()
    private(set) lazy var mainWindowController = MainWindowController(content: HomeView(viewModel: homeViewModel))

    /// 由 AppDelegate 注入：打开「设置」窗口
    var onOpenSettings: (() -> Void)?
}

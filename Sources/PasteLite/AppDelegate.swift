import AppKit
import Combine
import PasteCore
import PasteInfra
import PasteUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let container = AppContainer()
    private var statusItem: NSStatusItem!
    /// 菜单栏右键菜单。条目的样子在 `StatusMenuModel` 里，这里只接动作
    private lazy var statusMenu = StatusMenuModel.build()
    /// 菜单栏图标当前是哪一种（正常 / 暂停 / 不记录下一次复制）；nil 表示还没设置过
    private var statusIcon: MenuBarIcon?
    /// 面板当前是否可见。只为了菜单里「显示 / 收起面板」的文案，不去碰懒加载的面板控制器
    private var panelIsVisible = false
    /// 按天保留：应用常驻，过期卡片不能等到下次重启才淘汰
    private var retentionTimer: Timer?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 常驻菜单栏：在 AppKit 完成启动前就定型，否则“没有窗口”会被自动回收
        ProcessInfo.processInfo.disableAutomaticTermination("PasteLite 常驻菜单栏")
        ProcessInfo.processInfo.disableSuddenTermination()
        NSApp.setActivationPolicy(.accessory)
        PanelController.applyLaunchArguments()
        setupStatusItem()
    }

    /// 清理 PasteLite 自己生成的、已经没有任何卡片引用的文件：启动一次，之后每天一次
    private func startFileCleanup() {
        let repository = container.repository
        let removed = repository.purgeUnreferencedFiles()
        if removed > 0 { Log.storage.notice("清理了 \(removed) 个没有卡片引用的文件") }
        fileCleanupTask = Task { @MainActor [weak repository] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 86_400_000_000_000)
                guard !Task.isCancelled, let repository else { return }
                repository.purgeUnreferencedFiles()
            }
        }
    }

    private var fileCleanupTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        container.repository.load()
        startFileCleanup()
        // 上次钉在屏幕上的卡片（和它们的位置）一起恢复
        container.pinnedCards.restore()
        // 趁面板还没打开，先在后台把搜索用的拼音索引算好，第一次敲字不用现算
        SearchIndexCache.shared.prewarm(container.repository.items)

        container.settings.onHotkeyChanged = { [weak self] hotkey in
            guard let self else { return }
            _ = self.registerHotkey(hotkey)
            self.refreshMenu()
        }
        registerHotkey(container.settings.hotkey)

        container.settings.onAIHotkeyChanged = { [weak self] hotkey in
            guard let self else { return }
            _ = self.registerAIHotkey(hotkey)
            self.refreshMenu()
        }
        registerAIHotkey(container.settings.aiHotkey)
        registerStackHotkey()

        container.watcher.onCapture = { [weak self] capture in
            self?.capture(capture)
        }
        container.watcher.start()
        container.syncService.start()
        container.startAgentServerIfNeeded()

        container.onOpenSettings = { [weak self] in
            self?.container.settingsWindow.show()
        }

        // 菜单栏图标和菜单要跟着暂停状态、「不记录下一次复制」变
        container.watcher.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMenu() }
            .store(in: &cancellables)
        container.watcher.$ignoresNextCopy
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMenu() }
            .store(in: &cancellables)
        // 改了「左键点击做什么」，图标的提示语也要跟着改
        container.settings.$statusItemLeftClick
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMenu() }
            .store(in: &cancellables)

        // 面板开着的时候，菜单栏图标保持高亮，看得出面板是从这里打开的
        container.panelController.onVisibilityChanged = { [weak self] visible in
            self?.panelIsVisible = visible
            self?.statusItem?.button?.highlight(visible)
            self?.refreshMenu()
        }

        startRetentionTimer()
        startOCRBackfill()
        // 面板第一次布局要上百毫秒：趁启动后的空闲先做掉，第一次按热键就不用等这一下
        DispatchQueue.main.async { [weak self] in self?.container.panelController.prewarm() }
    }

    private var cancellables = Set<AnyCancellable>()

    /// URL scheme：pastelite://ai、pastelite://panel、pastelite://settings?tab=ai、pastelite://recording?paused=1
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handle(url)
        }
    }

    private func handle(_ url: URL) {
        guard url.scheme == "pastelite" else { return }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
        switch url.host {
        case "ai":
            container.aiChatController.show()
        case "panel":
            container.panelController.show()
        case "filter":
            container.panelController.show()
            if let kind = query?.first(where: { $0.name == "kind" })?.value,
               let clipKind = ClipKind(rawValue: kind) {
                container.panelViewModel.select(.kind(clipKind))
            } else if query?.first(where: { $0.name == "actions" }) != nil {
                container.panelViewModel.select(.actions)
            } else if query?.first(where: { $0.name == "stack" }) != nil {
                container.panelViewModel.select(.stack)
            } else {
                let id = query?.first { $0.name == "id" }?.value
                container.panelViewModel.selectCategory(id?.isEmpty == true ? nil : id)
            }
        case "assign":
            let index = query?.first { $0.name == "index" }?.value.flatMap(Int.init) ?? 0
            container.panelController.show()
            container.panelViewModel.assignCategory(index: index)
        case "authorize":
            container.settingsViewModel.reauthorizeAccessibility()
        case "recording":
            // pastelite://recording?paused=1 暂停，paused=0 恢复，不带参数切换。快捷指令里可以直接调
            let paused = query?.first { $0.name == "paused" }?.value
                .map { $0 == "1" || $0.lowercased() == "true" }
            container.watcher.isPaused = paused ?? !container.watcher.isPaused
        case "stack":
            container.stackWindow.show()
        case "stats":
            container.statsWindow.show()
        case "settings":
            let tab = query?.first { $0.name == "tab" }?.value
            container.settingsWindow.show(tab: tab.flatMap(SettingsTab.init(rawValue:)) ?? .general)
        default:
            container.mainWindowController.show()
        }
    }

    /// 再次打开应用（例如在访达里双击）时显示主界面
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        container.mainWindowController.show()
        return true
    }

    /// 退出前落盘。
    ///
    /// 这里不拦 `applicationShouldTerminate`。以前只有从菜单点「退出」才放行，其余终止请求一律取消——
    /// 结果是注销、重启、关机时系统请求退出也会被挡掉，用户只能看着「PasteLite 中断了注销」再强退一次。
    /// 菜单栏应用本来就不会因为没有窗口被系统回收（启动时也关掉了自动回收），不需要这层守卫。
    func applicationWillTerminate(_ notification: Notification) {
        retentionTimer?.invalidate()
        container.pinnedCards.flush()
        container.repository.flush()
    }

    func quit() {
        NSApp.terminate(nil)
    }

    @discardableResult
    private func registerHotkey(_ hotkey: Hotkey) -> Bool {
        container.hotkeyManager.register(hotkey) { [weak self] in
            self?.container.panelController.toggle()
        }
    }

    /// 粘贴队列：固定 ⇧⌘C，不跟设置联动
    private func registerStackHotkey() {
        container.hotkeyManager.register(.stack, id: HotkeyManager.ID.stack) { [weak self] in
            self?.container.stackWindow.toggle()
        }
    }

    @discardableResult
    private func registerAIHotkey(_ hotkey: Hotkey) -> Bool {
        container.hotkeyManager.register(hotkey, id: HotkeyManager.ID.ai) { [weak self] in
            self?.container.aiChatController.show()
        }
    }

    // MARK: - 剪贴板捕获

    /// 最近一次采集：复制的编号 → 落库后的那张卡片。
    /// 同一次复制分几步写进剪贴板时，后半截靠它找到要更新的卡片
    private var lastCapture: (captureID: UUID, itemID: UUID)?

    private func capture(_ capture: ClipboardCapture) {
        guard !container.settings.isExcluded(bundleID: capture.sourceBundleID) else { return }
        let rules = container.ruleStore.rules
        do {
            let items = try container.factory.makeItems(from: capture.payload, sourceBundleID: capture.sourceBundleID,
                                                        sourceName: capture.sourceName)
            if capture.refines != nil {
                refine(items, capture: capture, rules: rules)
                return
            }
            // 倒序加入：先加最后一条，最终第一张卡对应原文第一条链接
            var firstStored: UUID?
            for var item in items.reversed() {
                // 「不记录」规则命中的内容（比如验证码）根本不进历史
                guard !RuleEngine.isIgnored(item, bundleID: capture.sourceBundleID, appName: capture.sourceName, rules: rules) else { continue }
                // 复制时规则：例如从豆包复制的内容自动归入「豆包」分类、终端里复制的密钥自动标成 Secret
                item = RuleEngine.applyCapture(item, bundleID: capture.sourceBundleID, appName: capture.sourceName, rules: rules)
                // add 返回最终存下的那张：内容和已有卡片相同时，它是合并了旧标记的新条目。
                // OCR 和粘贴队列都要认这一张，否则队列会指向一张已经不存在的卡片
                let stored = container.repository.add(item)
                if firstStored == nil { firstStored = stored.id }
                if container.settings.autoCollectStack { _ = container.stackStore.push(stored.id) }
                indexImageText(for: stored)
            }
            // 一串链接拆成了好几张：说不好后半截对应哪一张，不做补充
            if items.count == 1, let firstStored { lastCapture = (capture.id, firstStored) } else { lastCapture = nil }
        } catch {
            Log.clipboard.error("保存条目失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// 同一次复制的后半截（先只有纯文本，随后才有富文本）：更新刚加进去的那张，不新增
    private func refine(_ items: [ClipItem], capture: ClipboardCapture, rules: [AutomationRule]) {
        guard items.count == 1, let last = lastCapture, last.captureID == capture.id,
              let previous = container.repository.items.first(where: { $0.id == last.itemID }) else { return }
        var item = items[0]
        // 完整内容是不该记录的（比如命中了「不记录」规则）：刚才那半张也撤掉，而且不进废纸篓
        guard !RuleEngine.isIgnored(item, bundleID: capture.sourceBundleID, appName: capture.sourceName, rules: rules) else {
            container.repository.remove(previous)
            container.repository.deletePermanently(fromTrash: previous.id)
            lastCapture = nil
            return
        }
        item = RuleEngine.applyCapture(item, bundleID: capture.sourceBundleID, appName: capture.sourceName, rules: rules)
        container.repository.replaceContent(of: last.itemID, with: item)
    }

    // MARK: - 快捷指令 / 外部入口

    func showPanel(search query: String? = nil) {
        container.panelController.show()
        if let query {
            container.panelViewModel.query = query
        }
    }

    @discardableResult
    func addTextToHistory(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let kind = ClipKindClassifier.classify(trimmed)
        container.repository.add(ClipItem(kind: kind, text: trimmed,
                                          urlString: kind == .link ? trimmed : nil, sourceName: "快捷指令"))
        return true
    }

    /// 直接粘贴最新一张非 Secret 卡片到当前前台应用
    func pasteLatest() {
        guard let item = container.repository.items.first(where: { !$0.secret }) else { return }
        let target = NSWorkspace.shared.frontmostApplication
        let prepared = RuleEngine.preparePaste(
            item, plainText: container.settings.pastePlainTextByDefault,
            bundleID: target?.bundleIdentifier, appName: target?.localizedName,
            rules: container.ruleStore.rules
        )
        container.pasteService.write(prepared.item, plainText: prepared.plainText)
        Task {
            try? await container.pasteService.paste(into: target)
        }
    }

    // MARK: - 图片文字索引

    /// 复制进来的图片在后台跑一次 Vision OCR，结果写回条目并参与搜索
    private func indexImageText(for item: ClipItem) {
        guard item.kind == .image, item.ocrText == nil,
              let fileName = item.imageFileName else { return }
        let url = container.imageStore.url(for: fileName)
        let repository = container.repository
        Task { [weak self] in
            let text = await Task.detached(priority: .utility) {
                await ImageOCR.recognizeFile(at: url)
            }.value
            guard self != nil else { return }
            repository.setOCRText(text, for: item.id)
        }
    }

    /// 启动后空闲回填旧图片，一次最多 80 张，避免抢占前台资源
    private func startOCRBackfill() {
        let repository = container.repository
        let store = container.imageStore
        Task { [weak self] in
            let pending = repository.items
                .filter { $0.kind == .image && $0.ocrText == nil && $0.imageFileName != nil }
                .prefix(80)
            for item in pending {
                guard self != nil, let fileName = item.imageFileName else { return }
                let url = store.url(for: fileName)
                let text = await Task.detached(priority: .background) {
                    await ImageOCR.recognizeFile(at: url)
                }.value
                guard self != nil else { return }
                repository.setOCRText(text, for: item.id)
                try? await Task.sleep(nanoseconds: 120_000_000)
            }
        }
    }

    // MARK: - 保留时长

    private func startRetentionTimer() {
        let timer = Timer(timeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.container.repository.purgeExpired() }
        }
        RunLoop.main.add(timer, forMode: .common)
        retentionTimer = timer
    }

    // MARK: - 状态栏

    private func setupStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "PasteLiteStatusItem"
        item.isVisible = true
        // 不把菜单直接挂在图标上——那样左键只能弹菜单。左键留给面板，菜单在右键（或 ⌥ 点击）时自己弹
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            // 菜单没有直接挂在图标上，读屏软件得有一个明确的入口
            button.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "显示菜单") { [weak self] in
                self?.showStatusMenu(from: button)
                return true
            }])
        }

        statusMenu.delegate = self
        for menuItem in statusMenu.items where StatusMenuModel.action(for: menuItem) != nil {
            menuItem.target = self
            menuItem.action = #selector(statusMenuAction(_:))
        }
        statusItem = item
        refreshMenu()
        Log.app.info("状态栏图标已创建")
    }

    /// 左键：打开 / 收起面板（设置里可以改成显示菜单）。右键、或按住 ⌥ 点：显示菜单
    @objc private func statusItemClicked(_ button: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let secondaryClick = event?.type == .rightMouseUp || event?.type == .rightMouseDown
        let optionClick = event?.modifierFlags.contains(.option) == true
        if container.settings.statusItemLeftClick == .menu || secondaryClick || optionClick {
            showStatusMenu(from: button)
        } else {
            container.panelController.toggle()
        }
    }

    /// 菜单的顶边贴着菜单栏底边、左缘对齐图标，和系统自己的菜单栏菜单一个位置
    private func showStatusMenu(from button: NSStatusBarButton) {
        refreshMenu()
        var anchor = NSPoint.zero
        if let window = button.window {
            anchor = NSPoint(x: window.convertToScreen(button.convert(button.bounds, to: nil)).minX,
                             y: window.frame.minY)
        }
        // 弹出期间图标保持按下去的样子，和系统菜单一致
        button.highlight(true)
        statusMenu.popUp(positioning: nil, at: anchor, in: nil)
        button.highlight(false)
    }

    /// 菜单里的条目都走这里，按标签分派
    @objc private func statusMenuAction(_ sender: NSMenuItem) {
        switch StatusMenuModel.action(for: sender) {
        case .mainWindow: showMainWindow()
        case .stats: openStats()
        case .panel: togglePanel()
        case .stack: showStack()
        case .ai: showAI()
        case .toggleRecording: toggleRecording()
        case .toggleIgnoreNext: toggleIgnoreNextCopy()
        case .clearHistory: clearHistory()
        case .settings: openSettings()
        case .quit: quitFromMenu()
        case nil: break
        }
    }

    /// 菜单每次弹出前刷新：热键文案、记录开关的状态、清空是否可用
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshMenu()
    }

    private func refreshMenu() {
        let paused = container.watcher.isPaused
        let ignoresNextCopy = container.watcher.ignoresNextCopy
        StatusMenuModel.update(statusMenu, with: .init(
            panelHotkey: container.settings.hotkey.displayString,
            aiHotkey: container.settings.aiHotkey.displayString,
            stackHotkey: Hotkey.stack.displayString,
            paused: paused,
            ignoresNextCopy: ignoresNextCopy,
            hasHistory: !container.repository.items.isEmpty,
            panelVisible: panelIsVisible
        ))

        // 图标跟着状态换：这是一眼就能看出来的提醒，不然很容易忘了自己暂停过
        let icon = MenuBarIcon.current(paused: paused, ignoresNextCopy: ignoresNextCopy)
        if let button = statusItem?.button, icon != statusIcon {
            statusIcon = icon
            button.image = icon.image
        }
        statusItem?.button?.toolTip = toolTip(paused: paused)
    }

    private func toolTip(paused: Bool) -> String {
        let state = paused ? "已暂停记录" : "剪贴板历史"
        let click = container.settings.statusItemLeftClick == .panel ? "点击打开面板，右键菜单" : "点击打开菜单"
        return "PasteLite · \(state) · \(click)"
    }

    @objc private func showMainWindow() {
        container.mainWindowController.show()
    }

    @objc private func showStack() {
        container.stackWindow.show()
    }

    @objc private func togglePanel() {
        container.panelController.toggle()
    }

    @objc private func showAI() {
        container.aiChatController.show()
    }

    /// 暂停 / 恢复剪贴板记录。暂停只到退出应用为止，重启后总是恢复记录
    @objc private func toggleRecording() {
        container.watcher.isPaused.toggle()
    }

    /// 只跳过下一次复制：复制之前先点一下，比如马上要复制一个口令或证件号
    @objc private func toggleIgnoreNextCopy() {
        container.watcher.ignoresNextCopy.toggle()
        refreshMenu()
    }

    /// 供快捷指令调用：返回设置后是否处于暂停状态
    func setRecording(paused: Bool) -> Bool {
        container.watcher.isPaused = paused
        refreshMenu()
        return paused
    }

    /// 清空会把全部内容卡片移到废纸篓，并把删除同步到其它设备，先确认一次
    @objc private func clearHistory() {
        let count = container.repository.items.count
        guard count > 0 else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "清空全部历史记录？"
        alert.informativeText = "将把 \(count) 张内容卡片移到废纸篓（保留 30 天，可以恢复），置顶的卡片也会一并移走；Secret 卡片直接删除。其它设备上的副本同样会被删除。"
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            container.repository.removeAll()
        }
    }

    @objc private func openStats() {
        container.statsWindow.show()
    }

    @objc private func openSettings() {
        container.settingsWindow.show()
    }

    @objc private func quitFromMenu() {
        quit()
    }
}

import AppKit
import Combine
import PasteCore
import PasteInfra
import PasteUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    let container = AppContainer()
    private var statusItem: NSStatusItem!
    private var panelMenuItem: NSMenuItem?
    private var aiMenuItem: NSMenuItem?
    private var recordingMenuItem: NSMenuItem?
    private var clearHistoryMenuItem: NSMenuItem?
    /// 按天保留：应用常驻，过期卡片不能等到下次重启才淘汰
    private var retentionTimer: Timer?
    /// 菜单栏图标当前是不是「已暂停」的样子；nil 表示还没设置过
    private var statusShowsPaused: Bool?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 常驻菜单栏：在 AppKit 完成启动前就定型，否则“没有窗口”会被自动回收
        ProcessInfo.processInfo.disableAutomaticTermination("PasteLite 常驻菜单栏")
        ProcessInfo.processInfo.disableSuddenTermination()
        NSApp.setActivationPolicy(.accessory)
        setupStatusItem()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        container.repository.load()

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

        container.watcher.onCapture = { [weak self] payload, bundleID, name in
            self?.capture(payload, bundleID: bundleID, name: name)
        }
        container.watcher.start()
        container.syncService.start()
        container.startAgentServerIfNeeded()

        container.onOpenSettings = { [weak self] in
            self?.container.settingsWindow.show()
        }

        // 菜单栏图标要跟着暂停状态变
        container.watcher.$isPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshMenu() }
            .store(in: &cancellables)

        startRetentionTimer()
        startOCRBackfill()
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

    private func capture(_ payload: ClipPayload, bundleID: String?, name: String?) {
        guard !container.settings.isExcluded(bundleID: bundleID) else { return }
        let rules = container.ruleStore.rules
        do {
            let items = try container.factory.makeItems(from: payload, sourceBundleID: bundleID, sourceName: name)
            // 倒序加入：先加最后一条，最终第一张卡对应原文第一条链接
            for var item in items.reversed() {
                // 「不记录」规则命中的内容（比如验证码）根本不进历史
                guard !RuleEngine.isIgnored(item, bundleID: bundleID, appName: name, rules: rules) else { continue }
                // 复制时规则：例如从豆包复制的内容自动归入「豆包」分类、终端里复制的密钥自动标成 Secret
                item = RuleEngine.applyCapture(item, bundleID: bundleID, appName: name, rules: rules)
                // add 返回最终存下的那张：内容和已有卡片相同时，它是合并了旧标记的新条目。
                // OCR 和粘贴队列都要认这一张，否则队列会指向一张已经不存在的卡片
                let stored = container.repository.add(item)
                if container.settings.autoCollectStack { _ = container.stackStore.push(stored.id) }
                indexImageText(for: stored)
            }
        } catch {
            Log.clipboard.error("保存条目失败: \(error.localizedDescription, privacy: .public)")
        }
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
        if let button = item.button {
            button.imagePosition = .imageOnly
        }

        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(NSMenuItem(title: "主界面…", action: #selector(showMainWindow), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "统计…", action: #selector(openStats), keyEquivalent: ""))
        menu.addItem(.separator())
        let panel = NSMenuItem(title: "", action: #selector(togglePanel), keyEquivalent: "")
        menu.addItem(panel)
        panelMenuItem = panel
        menu.addItem(NSMenuItem(title: "粘贴队列  \(Hotkey.stack.displayString)", action: #selector(showStack), keyEquivalent: ""))
        let ai = NSMenuItem(title: "", action: #selector(showAI), keyEquivalent: "")
        menu.addItem(ai)
        aiMenuItem = ai
        let recording = NSMenuItem(title: "暂停记录", action: #selector(toggleRecording), keyEquivalent: "")
        menu.addItem(recording)
        recordingMenuItem = recording
        menu.addItem(.separator())
        let clear = NSMenuItem(title: "清空历史记录…", action: #selector(clearHistory), keyEquivalent: "")
        menu.addItem(clear)
        clearHistoryMenuItem = clear
        menu.addItem(NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 PasteLite", action: #selector(quitFromMenu), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
        refreshMenu()
        Log.app.info("状态栏图标已创建")
    }

    /// 菜单每次弹出前刷新：热键文案、记录开关的状态、清空是否可用
    func menuNeedsUpdate(_ menu: NSMenu) {
        refreshMenu()
    }

    private func refreshMenu() {
        panelMenuItem?.title = "显示面板  \(container.settings.hotkey.displayString)"
        aiMenuItem?.title = "AI 对话  \(container.settings.aiHotkey.displayString)"
        let paused = container.watcher.isPaused
        recordingMenuItem?.title = paused ? "恢复记录" : "暂停记录"
        recordingMenuItem?.state = paused ? .on : .off
        recordingMenuItem?.image = Self.symbol(paused ? "pause.circle.fill" : "record.circle")
        clearHistoryMenuItem?.isEnabled = !container.repository.items.isEmpty
        // 暂停时连菜单栏图标一起换掉：这是一眼就能看出来的提醒，不然很容易忘了自己暂停过
        if let button = statusItem?.button, statusShowsPaused != paused {
            statusShowsPaused = paused
            button.image = Self.symbol(paused ? "pause.circle" : "clipboard", size: NSSize(width: 17, height: 17))
        }
        statusItem?.button?.toolTip = paused ? "PasteLite · 已暂停记录" : "PasteLite · 剪贴板历史"

    }

    private static func symbol(_ name: String, size: NSSize = NSSize(width: 16, height: 16)) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image?.size = size
        image?.isTemplate = true
        return image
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

    /// 供快捷指令调用：返回设置后是否处于暂停状态
    func setRecording(paused: Bool) -> Bool {
        container.watcher.isPaused = paused
        refreshMenu()
        return paused
    }

    /// 清空会删掉全部内容卡片和图片，并且会把删除同步到其它设备，先确认一次
    @objc private func clearHistory() {
        let count = container.repository.items.count
        guard count > 0 else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "清空全部历史记录？"
        alert.informativeText = "将删除 \(count) 张内容卡片及其图片，无法撤销；置顶的卡片也会一并删除，其它设备上的副本同样会被删除。"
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

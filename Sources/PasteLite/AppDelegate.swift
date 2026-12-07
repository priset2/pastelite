import AppKit
import PasteCore
import PasteInfra
import PasteUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let container = AppContainer()
    /// 只有用户点「退出」才真的退出；系统隐藏菜单栏图标时不要自杀
    private var isQuitting = false
    private var statusItem: NSStatusItem!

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
            self?.registerHotkey(hotkey) ?? false
        }
        registerHotkey(container.settings.hotkey)

        container.settings.onAIHotkeyChanged = { [weak self] hotkey in
            self?.registerAIHotkey(hotkey) ?? false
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

        startOCRBackfill()
    }

    /// URL scheme：pastelite://ai、pastelite://panel、pastelite://settings?tab=ai
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handle(url)
        }
    }

    private func handle(_ url: URL) {
        guard url.scheme == "pastelite" else { return }
        switch url.host {
        case "ai":
            container.aiChatController.show()
        case "panel":
            container.panelController.show()
        case "filter":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            container.panelController.show()
            if let kind = items?.first(where: { $0.name == "kind" })?.value,
               let clipKind = ClipKind(rawValue: kind) {
                container.panelViewModel.select(.kind(clipKind))
            } else if items?.first(where: { $0.name == "actions" }) != nil {
                container.panelViewModel.select(.actions)
            } else if items?.first(where: { $0.name == "stack" }) != nil {
                container.panelViewModel.select(.stack)
            } else {
                let id = items?.first { $0.name == "id" }?.value
                container.panelViewModel.selectCategory(id?.isEmpty == true ? nil : id)
            }
        case "assign":
            let index = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "index" }?.value.flatMap(Int.init) ?? 0
            container.panelController.show()
            container.panelViewModel.assignCategory(index: index)
        case "authorize":
            container.settingsViewModel.reauthorizeAccessibility()
        case "stack":
            container.stackWindow.show()
        case "stats":
            container.statsWindow.show()
        case "settings":
            let tab = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "tab" }?.value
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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        isQuitting ? .terminateNow : .terminateCancel
    }

    func quit() {
        isQuitting = true
        NSApp.terminate(nil)
    }

    func applicationWillTerminate(_ notification: Notification) {
        container.repository.flush()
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
        do {
            let items = try container.factory.makeItems(from: payload, sourceBundleID: bundleID, sourceName: name)
            // 倒序加入：先加最后一条，最终第一张卡对应原文第一条链接
            for var item in items.reversed() {
                // 复制时规则：例如从豆包复制的内容自动归入「豆包」分类
                item = RuleEngine.applyCapture(item, bundleID: bundleID, appName: name, rules: container.ruleStore.rules)
                container.repository.add(item)
                if container.settings.autoCollectStack { _ = container.stackStore.push(item.id) }
                indexImageText(for: item)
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
        container.repository.add(ClipItem(kind: .text, text: trimmed, sourceName: "快捷指令"))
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

    // MARK: - 状态栏

    private func setupStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "PasteLiteStatusItem"
        item.isVisible = true
        if let button = item.button {
            let image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: "PasteLite")
                ?? NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: "PasteLite")
            image?.size = NSSize(width: 17, height: 17)
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageOnly
            button.toolTip = "PasteLite · 剪贴板历史"
        }

        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "主界面…", action: #selector(showMainWindow), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "统计…", action: #selector(openStats), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "显示面板  \(container.settings.hotkey.displayString)", action: #selector(togglePanel), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "粘贴队列  \(Hotkey.stack.displayString)", action: #selector(showStack), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "AI 对话  \(container.settings.aiHotkey.displayString)", action: #selector(showAI), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "清空历史记录", action: #selector(clearHistory), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 PasteLite", action: #selector(quitFromMenu), keyEquivalent: "q"))
        menu.items.forEach { $0.target = self }
        item.menu = menu
        statusItem = item
        Log.app.info("状态栏图标已创建")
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

    @objc private func clearHistory() {
        container.repository.removeAll()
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

import AppKit
import PasteCore
import PasteInfra
import PasteUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let container = AppContainer()
    private var statusItem: NSStatusItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        container.repository.load()

        container.settings.onHotkeyChanged = { [weak self] hotkey in
            self?.registerHotkey(hotkey) ?? false
        }
        registerHotkey(container.settings.hotkey)

        container.watcher.onCapture = { [weak self] payload, bundleID, name in
            self?.capture(payload, bundleID: bundleID, name: name)
        }
        container.watcher.start()
        container.syncService.start()

        container.onOpenSettings = { [weak self] in self?.openSettings() }
        setupStatusItem()
        NSApp.setActivationPolicy(.accessory)
    }

    /// 再次打开应用（例如在访达里双击）时显示主界面
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        container.mainWindowController.show()
        return true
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

    // MARK: - 剪贴板捕获

    private func capture(_ payload: ClipPayload, bundleID: String?, name: String?) {
        guard !container.settings.isExcluded(bundleID: bundleID) else { return }
        do {
            let item = try container.factory.makeItem(from: payload, sourceBundleID: bundleID, sourceName: name)
            container.repository.add(item)
        } catch {
            Log.clipboard.error("保存条目失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - 状态栏

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "clipboard", accessibilityDescription: "PasteLite")
            button.image?.isTemplate = true
            button.toolTip = "PasteLite"
        }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(title: "主界面…", action: #selector(showMainWindow), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "显示面板  \(container.settings.hotkey.displayString)", action: #selector(togglePanel), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "清空历史记录", action: #selector(clearHistory), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "设置…", action: #selector(openSettings), keyEquivalent: ","))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 PasteLite", action: #selector(quit), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func showMainWindow() {
        container.mainWindowController.show()
    }

    @objc private func togglePanel() {
        container.panelController.toggle()
    }

    @objc private func clearHistory() {
        container.repository.removeAll()
    }

    @objc private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}

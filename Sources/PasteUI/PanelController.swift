import AppKit
import Carbon
import SwiftUI
import PasteCore
import PasteInfra

/// 可成为 key window 的无边框面板
final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 管理底部浮层面板：显示/隐藏动画、键盘监听、失焦关闭
@MainActor
public final class PanelController: NSObject, NSWindowDelegate {
    private let panel: Panel
    private let viewModel: PanelViewModel
    private let pasteService: PasteService
    private let ruleStore: RuleStore?
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var isHiding = false
    /// 收起动画的代次，重新打开时作废旧的回调
    private var hideToken = 0
    /// 刚显示的短暂窗口期内忽略失焦事件（面板首次抢焦点时可能先收到一次 resignKey）
    private var shownAt = Date.distantPast

    public var isVisible: Bool { panel.isVisible }
    /// 显示前回调（用于补一次剪贴板读取）
    public var onWillShow: (() -> Void)?

    public init(viewModel: PanelViewModel, pasteService: PasteService, ruleStore: RuleStore? = nil) {
        self.viewModel = viewModel
        self.pasteService = pasteService
        self.ruleStore = ruleStore
        panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 470),
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.delegate = self

        let hosting = NSHostingView(rootView: PanelView(viewModel: viewModel))
        hosting.sizingOptions = []
        panel.contentView = hosting

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.panel.isVisible else { return }
                self.layoutPanel()
            }
        }

        viewModel.onClose = { [weak self] in self?.hide() }
        viewModel.onPaste = { [weak self] item, plainText in self?.paste(item, plainText: plainText) }
        viewModel.onPasteFile = { [weak self] item in self?.pasteFile(item) }
        viewModel.onError = { [weak self] error in self?.showError(error) }
    }

    private var screenObserver: NSObjectProtocol?

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    }

    // MARK: - 显示 / 隐藏

    public func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    public func show() {
        guard !panel.isVisible || isHiding else { return }
        hideToken &+= 1
        isHiding = false
        shownAt = Date()
        previousApp = NSWorkspace.shared.frontmostApplication
        onWillShow?()
        viewModel.prepare()
        layoutPanel()

        viewModel.presenceProgress = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.alphaValue = 1
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()

        // 先让窗口上屏、内容以"收起态"渲染一帧，再切到展开态，SwiftUI 才会有可插值的起点
        DispatchQueue.main.async { [weak self] in
            self?.viewModel.presenceProgress = 1
        }
    }

    public func hide() { hide(animated: true) }

    /// 粘贴这类"要马上让位给目标应用"的场景不做退场动画
    private func hide(animated: Bool) {
        guard panel.isVisible, !isHiding else { return }
        isHiding = true
        hideToken &+= 1
        let token = hideToken
        viewModel.previewEntry = nil
        removeKeyMonitor()
        // 收起：内容先做退场动画，窗口随后才下屏（窗口级 alpha 动画在非活跃上下文不可靠）
        viewModel.presenceProgress = 0
        guard animated else {
            panel.orderOut(nil)
            isHiding = false
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24) { [weak self] in
            guard let self, self.hideToken == token else { return }
            self.panel.orderOut(nil)
            self.isHiding = false
        }
    }

    private func layoutPanel() {
        let frame = ScreenTargeting.bottomCenter(
            size: NSSize(width: 1200, height: 470),
            preferredName: viewModel.settings.preferredScreenName,
            bottomInset: 10
        )
        panel.setFrame(frame, display: false)
    }

    // MARK: - 粘贴

    private func paste(_ item: ClipItem, plainText: Bool) {
        let target = previousApp
        hide(animated: false)
        let service = pasteService
        // 目标应用规则：例如 iTerm 里自动转纯文本
        let prepared = RuleEngine.preparePaste(
            item, plainText: plainText,
            bundleID: target?.bundleIdentifier, appName: target?.localizedName,
            rules: ruleStore?.rules ?? []
        )
        service.write(prepared.item, plainText: prepared.plainText)
        Task { [weak self] in
            do {
                try await service.paste(into: target)
                self?.viewModel.pasteSucceeded()
            } catch {
                // 粘贴栈弹出的队首在失败时放回去，避免"按了 ⌘↩ 却丢一张"
                self?.viewModel.handlePasteFailure(error)
            }
        }
    }

    /// 「粘贴为文件」：剪贴板里放的是一个文件承诺，再向目标应用发送 ⌘V。
    /// 访达、邮件等收到的是 PasteLite-时间戳.png / .txt；文件在对方取用时才真正写出来
    private func pasteFile(_ item: ClipItem) {
        let target = previousApp
        guard pasteService.writeFile(item) else {
            viewModel.notify("这张卡片暂时不能以文件形式粘贴")
            return
        }
        hide(animated: false)
        let service = pasteService
        Task { [weak self] in
            do {
                try await service.paste(into: target)
                self?.viewModel.pasteSucceeded()
            } catch {
                self?.viewModel.handlePasteFailure(error)
            }
        }
    }

    private func showError(_ error: Error) {
        let alert = NSAlert(error: error)
        if let pasteError = error as? PasteService.PasteError, case .accessibilityDenied = pasteError {
            alert.messageText = "需要辅助功能权限"
            alert.informativeText = "请在「系统设置 → 隐私与安全性 → 辅助功能」中允许 PasteLite，然后重新粘贴。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "稍后")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                PasteService.openAccessibilitySettings()
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    // MARK: - 键盘

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            // 搜索框 / 板块输入框正在编辑时，⌘A、⌘C、⌘Z 交给文本编辑器
            if event.modifierFlags.contains(.command),
               let editor = self.panel.firstResponder as? NSTextView,
               editor.isEditable,
               [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_Z].contains(Int(event.keyCode)) {
                return event
            }
            guard self.viewModel.handleKey(event) else { return event }
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    // MARK: - NSWindowDelegate

    public func windowDidResignKey(_ notification: Notification) {
        // 失去焦点即收起（例如 ⌘Tab 切换应用、点击其它窗口）
        // 刚弹出 0.35s 内的失焦不算：首次抢焦点时系统会先发一次 resignKey
        guard Date().timeIntervalSince(shownAt) > 0.35 else { return }
        if panel.isVisible, !isHiding {
            hide()
        }
    }
}

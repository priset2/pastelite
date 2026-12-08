import AppKit
import SwiftUI
import PasteCore
import PasteInfra

/// 可成为 key、但不会激活 App 的浮窗（粘贴时焦点要留在目标应用）
final class StackPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 「粘贴队列」独立浮窗：⌘⇧C 呼出，点击粘贴、拖动排序，粘完自动出队。
@MainActor
public final class StackWindowController: NSObject {
    private let panel: StackPanel
    private let viewModel: StackWindowViewModel
    private let pasteService: PasteService
    private let ruleStore: RuleStore?
    private let settings: AppSettings

    private var hasPositioned = false
    private var lastTarget: NSRunningApplication?
    /// Secret 卡片粘贴前的身份验证；默认走 Touch ID / 登录密码
    public var secretGate: SecretAuthenticator = SecretGate.system
    private var activationObserver: NSObjectProtocol?
    private var mouseMonitor: Any?

    private let width: CGFloat = 312
    private let rowHeight: CGFloat = 46
    private let chromeHeight: CGFloat = 42 + 26 + 28 + 1

    public var isVisible: Bool { panel.isVisible }

    public init(viewModel: StackWindowViewModel, pasteService: PasteService,
                ruleStore: RuleStore?, settings: AppSettings) {
        self.viewModel = viewModel
        self.pasteService = pasteService
        self.ruleStore = ruleStore
        self.settings = settings

        panel = StackPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 200),
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false          // 阴影由 SwiftUI 画，窗口裁切才不会切掉
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        WindowPrivacy.apply(panel)

        let root = StackWindowView(
            viewModel: viewModel,
            onClose: { [weak self] in self?.hide() },
            onPaste: { [weak self] row in self?.paste(row) },
            onPasteAll: { [weak self] in self?.pasteAll() },
            onUndo: { [weak self] in self?.viewModel.undoLastPaste() }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        panel.contentView = hosting

        viewModel.onLayoutChange = { [weak self] in self?.resize() }

        // 记录用户最后一次真正在用的应用，作为粘贴目标
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
            Task { @MainActor in self?.lastTarget = app }
        }
        setFrameSize()
    }

    deinit {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
    }

    // MARK: - 显示 / 隐藏

    public func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    public func show() {
        viewModel.refresh()
        setFrameSize()
        if !hasPositioned {
            ScreenTargeting.center(panel, preferredName: settings.preferredScreenName)
            hasPositioned = true
        }
        rememberTargetApp()
        // 让窗口成为 key（拖拽 / 键盘需要），但不激活 PasteLite
        panel.makeKeyAndOrderFront(nil)
        panel.makeKey()
        installMouseMonitor()
    }

    public func hide() {
        removeMouseMonitor()
        panel.orderOut(nil)
    }

    private func rememberTargetApp() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier != Bundle.main.bundleIdentifier else { return }
        lastTarget = front
    }

    private func installMouseMonitor() {
        removeMouseMonitor()
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            // 点窗口其他位置时，前台仍是目标应用；顺手刷新一次
            if NSApp.isActive == false { self.rememberTargetApp() }
            return event
        }
    }

    private func removeMouseMonitor() {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
            self.mouseMonitor = nil
        }
    }

    // MARK: - 尺寸

    private func listHeight() -> CGFloat {
        viewModel.rows.isEmpty ? 78 : rowHeight * CGFloat(min(viewModel.rows.count, 7))
    }

    private func setFrameSize() {
        let height = chromeHeight + listHeight()
        var frame = panel.frame
        let top = frame.maxY
        frame.size = NSSize(width: width + 28, height: height)
        if top > 0 { frame.origin.y = top - frame.height }
        panel.setFrame(frame, display: true)
    }

    private func resize() {
        guard panel.isVisible else { return }
        var frame = panel.frame
        let top = frame.maxY
        frame.size = NSSize(width: width + 28, height: chromeHeight + listHeight())
        frame.origin.y = top - frame.height
        panel.setFrame(frame, display: true, animate: true)
    }

    // MARK: - 粘贴

    /// 依次粘贴队列里的全部卡片，每张之间留出系统处理的间隔。
    /// 队列里有 Secret 时先验证一次（而不是每张都弹），验证期间队列变了就不再继续
    private func pasteAll() {
        guard !viewModel.rows.isEmpty else { return }
        Task { [weak self] in
            guard let self else { return }
            let snapshot = self.viewModel.rows
            if snapshot.contains(where: { $0.item.secret }) {
                guard await self.secretGate("验证后粘贴队列里的 Secret 卡片") else { return }
            }
            for row in snapshot {
                // 用户在验证窗口弹出期间可能已经删掉或调整了队列：只粘贴仍在队列里的
                guard self.viewModel.rows.contains(where: { $0.id == row.id }) else { continue }
                let target = lastTarget ?? NSWorkspace.shared.frontmostApplication
                guard let index = viewModel.take(row.id) else { continue }
                let prepared = RuleEngine.preparePaste(
                    row.item, plainText: false,
                    bundleID: target?.bundleIdentifier, appName: target?.localizedName,
                    rules: ruleStore?.rules ?? []
                )
                pasteService.write(prepared.item, plainText: prepared.plainText)
                do {
                    try await pasteService.paste(into: target)
                } catch {
                    viewModel.restore(row.id, at: index)
                    viewModel.clearUndo()
                    showError(error)
                    return
                }
                try? await Task.sleep(nanoseconds: 260_000_000)
            }
        }
    }

    private func paste(_ row: StackRow) {
        // 以前这条路径不经过验证：队列里的 Secret 卡片点一下就粘出去了
        guard !row.item.secret else {
            Task { [weak self] in
                guard let self else { return }
                guard await self.secretGate("验证后粘贴 Secret 卡片"),
                      self.viewModel.rows.contains(where: { $0.id == row.id }) else { return }
                self.paste(row)
            }
            return
        }
        let target = lastTarget ?? NSWorkspace.shared.frontmostApplication
        guard let index = viewModel.take(row.id) else { return }

        let prepared = RuleEngine.preparePaste(
            row.item, plainText: false,
            bundleID: target?.bundleIdentifier, appName: target?.localizedName,
            rules: ruleStore?.rules ?? []
        )
        pasteService.write(prepared.item, plainText: prepared.plainText)

        Task { [weak self] in
            guard let self else { return }
            do {
                try await pasteService.paste(into: target)
            } catch {
                viewModel.restore(row.id, at: index)
                viewModel.clearUndo()
                showError(error)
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
}

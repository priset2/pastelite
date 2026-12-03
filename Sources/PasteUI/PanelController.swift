import AppKit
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
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var isHiding = false

    public var isVisible: Bool { panel.isVisible }

    public init(viewModel: PanelViewModel, pasteService: PasteService) {
        self.viewModel = viewModel
        self.pasteService = pasteService
        panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 400),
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
        panel.collectionBehavior = [.fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.delegate = self

        let hosting = NSHostingView(rootView: PanelView(viewModel: viewModel))
        hosting.sizingOptions = []
        panel.contentView = hosting

        viewModel.onClose = { [weak self] in self?.hide() }
        viewModel.onPaste = { [weak self] item, plainText in self?.paste(item, plainText: plainText) }
        viewModel.onError = { [weak self] error in self?.showError(error) }
    }

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    }

    // MARK: - 显示 / 隐藏

    public func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    public func show() {
        guard !panel.isVisible else { return }
        previousApp = NSWorkspace.shared.frontmostApplication
        viewModel.prepare()
        layoutPanel()

        let final = panel.frame
        var start = final
        start.origin.y -= 30
        panel.setFrame(start, display: false)
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.45
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().setFrame(final, display: true)
            panel.animator().alphaValue = 1
        }
    }

    public func hide() {
        guard panel.isVisible, !isHiding else { return }
        isHiding = true
        viewModel.previewEntry = nil
        removeKeyMonitor()
        let final = panel.frame
        var target = final
        target.origin.y -= 24
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
            panel.animator().setFrame(target, display: true)
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1
                self.panel.setFrame(final, display: false)
                self.isHiding = false
            }
        })
    }

    private func layoutPanel() {
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let visible = screen.visibleFrame
        let width = min(visible.width - 32, 1480)
        let height: CGFloat = 400
        let origin = NSPoint(x: visible.midX - width / 2, y: visible.minY + 10)
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: width, height: height)), display: false)
    }

    // MARK: - 粘贴

    private func paste(_ item: ClipItem, plainText: Bool) {
        let target = previousApp
        hide()
        let service = pasteService
        service.write(item, plainText: plainText)
        Task { [weak self] in
            do {
                try await service.paste(into: target)
            } catch {
                self?.showError(error)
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
            guard let self, self.panel.isKeyWindow, self.viewModel.handleKey(event) else { return event }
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
        if panel.isVisible, !isHiding {
            hide()
        }
    }
}

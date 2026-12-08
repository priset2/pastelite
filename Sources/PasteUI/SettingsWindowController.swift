import AppKit
import SwiftUI
import PasteInfra

/// 设置窗口的页签，供程序化跳转（例如 AI 卡片直接打开 AI 配置）
public enum SettingsTab: String, Hashable, CaseIterable {
    case general
    case hotkey
    case rules
    case privacy
    case sync
    case modules
    case ai
    case about
}

@MainActor
public final class SettingsRouter: ObservableObject {
    @Published public var tab: SettingsTab = .general
    public init() {}
}

/// 自管理的设置窗口。
/// LSUIElement 应用没有主菜单，SwiftUI 的 Settings 场景在这里不可靠，因此用 NSWindow 托管。
@MainActor
public final class SettingsWindowController {
    private let viewModel: SettingsViewModel
    private let router: SettingsRouter
    private var window: NSWindow?

    public init(viewModel: SettingsViewModel, router: SettingsRouter) {
        self.viewModel = viewModel
        self.router = router
    }

    public func show(tab: SettingsTab = .general) {
        router.tab = tab
        let window = ensureWindow()
        NSApp.activate(ignoringOtherApps: true)
        ScreenTargeting.center(window, preferredName: viewModel.settings.preferredScreenName)
        window.makeKeyAndOrderFront(nil)
    }

    public func close() {
        window?.orderOut(nil)
    }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let hosting = NSHostingController(rootView: SettingsView(viewModel: viewModel, router: router))
        let window = NSWindow(contentViewController: hosting)
        window.title = "PasteLite 设置"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.setContentSize(NSSize(width: 720, height: 560))
        WindowPrivacy.apply(window)
        self.window = window
        return window
    }
}

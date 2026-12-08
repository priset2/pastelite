import AppKit
import SwiftUI
import PasteInfra

/// 主界面窗口（普通标题栏窗口，可关闭、可最小化）
@MainActor
public final class MainWindowController {
    private let window: NSWindow
    private let settings: AppSettings?

    public init<Content: View>(content: Content, title: String = "PasteLite", settings: AppSettings? = nil) {
        self.settings = settings
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false
        )
        window.title = title
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.tabbingMode = .disallowed
        window.toolbarStyle = .unified
        let hosting = NSHostingView(rootView: content.ignoresSafeArea(.container, edges: .top))
        hosting.sizingOptions = []
        window.contentView = hosting
        WindowPrivacy.apply(window)
        ScreenTargeting.center(window, preferredName: settings?.preferredScreenName)
    }

    public var isVisible: Bool { window.isVisible }

    public func show() {
        if !window.isVisible {
            ScreenTargeting.center(window, preferredName: settings?.preferredScreenName)
            window.alphaValue = 0
            window.makeKeyAndOrderFront(nil)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                window.animator().alphaValue = 1
            }
        } else {
            window.makeKeyAndOrderFront(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
    }
}

import SwiftUI
import AppKit
import PasteUI

@main
struct PasteLiteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // 应用是 LSUIElement，设置窗口由 SettingsWindowController 管理。
        // 这里放一个空 Scene，避免启动时提前构造整套设置视图与 ViewModel。
        Settings { EmptyView() }
    }
}

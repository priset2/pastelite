import SwiftUI
import AppKit
import PasteUI

@main
struct PasteLiteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(viewModel: appDelegate.makeSettingsViewModel(),
                         router: appDelegate.settingsRouter)
        }
    }
}

extension AppDelegate {
    func makeSettingsViewModel() -> SettingsViewModel {
        container.settingsViewModel
    }

    var settingsRouter: SettingsRouter {
        container.settingsRouter
    }
}

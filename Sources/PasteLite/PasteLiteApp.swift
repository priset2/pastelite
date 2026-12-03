import SwiftUI
import PasteUI

@main
struct PasteLiteApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            SettingsView(viewModel: appDelegate.makeSettingsViewModel())
        }
    }
}

extension AppDelegate {
    func makeSettingsViewModel() -> SettingsViewModel {
        container.settingsViewModel
    }
}

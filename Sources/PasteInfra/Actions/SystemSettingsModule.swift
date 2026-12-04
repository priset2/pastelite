import AppKit
import Foundation
import PasteCore

/// 系统设置：一键跳到某个设置面板（显示器、声音、网络…）
public final class SystemSettingsModule: ActionModule, @unchecked Sendable {
    public static let openPaneID = "system.settingsPane"

    public let moduleID = "settings"
    public let displayName = "系统设置"

    /// 选项 → 设置面板 URL
    static let panes: [(id: String, title: String, url: String)] = [
        ("displays", "显示器", "x-apple.systempreferences:com.apple.Displays-Settings.extension"),
        ("sound", "声音", "x-apple.systempreferences:com.apple.Sound-Settings.extension"),
        ("network", "网络", "x-apple.systempreferences:com.apple.Network-Settings.extension"),
        ("bluetooth", "蓝牙", "x-apple.systempreferences:com.apple.Bluetooth-Settings.extension"),
        ("battery", "电池", "x-apple.systempreferences:com.apple.Battery-Settings.extension"),
        ("appearance", "外观", "x-apple.systempreferences:com.apple.Appearance-Settings.extension"),
        ("desktop", "桌面与程序坞", "x-apple.systempreferences:com.apple.Desktop-Settings.extension"),
        ("privacy", "隐私与安全性", "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension"),
        ("keyboard", "键盘", "x-apple.systempreferences:com.apple.Keyboard-Settings.extension"),
    ]

    public init() {}

    public var definitions: [ActionDefinition] {
        [
            ActionDefinition(
                id: Self.openPaneID, title: "打开系统设置",
                keywords: ["系统设置", "偏好设置", "settings", "preferences", "显示器", "声音", "网络", "电池", "隐私"],
                symbol: "gearshape.2", category: "系统",
                parameter: .choice("设置面板", options: Self.panes.map { ActionChoice(id: $0.id, title: $0.title) }, default: "displays")
            ),
        ]
    }

    public func execute(_ instance: ActionInstance) throws {
        guard instance.definitionID == Self.openPaneID else { throw ActionError.unknown(instance.definitionID) }
        let choice = instance.actionValue?.choiceValue ?? "displays"
        guard let pane = Self.panes.first(where: { $0.id == choice }),
              let url = URL(string: pane.url) else {
            throw ActionError.failed("未知的设置面板：\(choice)")
        }
        DispatchQueue.main.async { NSWorkspace.shared.open(url) }
    }
}

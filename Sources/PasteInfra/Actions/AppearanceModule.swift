import AppKit
import Foundation
import PasteCore

/// 外观与桌面：深色模式、桌面图标、程序坞自动隐藏、夜览
public final class AppearanceModule: ActionModule, ActionStateProviding, @unchecked Sendable {
    public static let darkModeID = "system.darkMode"
    public static let desktopIconsID = "system.desktopIcons"
    public static let dockAutohideID = "system.dockAutohide"
    public static let nightShiftID = "system.nightShift"

    public let moduleID = "appearance"
    public let displayName = "外观与桌面"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var definitions: [ActionDefinition] {
        [
            ActionDefinition(
                id: Self.darkModeID, title: "深色模式",
                keywords: ["深色模式", "暗色", "夜间模式", "dark", "dark mode", "appearance", "外观"],
                symbol: "moon.stars", category: "外观",
                parameter: .toggle("深色模式"),
                hint: "首次使用需允许 PasteLite 控制「系统事件」"
            ),
            ActionDefinition(
                id: Self.desktopIconsID, title: "桌面图标",
                keywords: ["桌面图标", "隐藏图标", "desktop", "icons", "桌面"],
                symbol: "menubar.dock.rectangle", category: "外观",
                parameter: .toggle("显示桌面图标", default: true),
                hint: "切换后访达会重新启动，窗口不会丢失"
            ),
            ActionDefinition(
                id: Self.dockAutohideID, title: "程序坞自动隐藏",
                keywords: ["程序坞", "dock", "自动隐藏", "autohide", "任务栏"],
                symbol: "dock.rectangle", category: "外观",
                parameter: .toggle("自动隐藏程序坞"),
                hint: "切换后程序坞会重新启动"
            ),
            ActionDefinition(
                id: Self.nightShiftID, title: "夜览",
                keywords: ["夜览", "护眼", "色温", "night shift", "nightshift", "暖色"],
                symbol: "sun.horizon", category: "外观",
                parameter: .toggle("夜览"),
                hint: "使用系统私有接口，部分 Mac 可能不支持"
            ),
        ]
    }

    public func execute(_ instance: ActionInstance) throws {
        guard let definition = definitions.first(where: { $0.id == instance.definitionID }),
              let parameter = definition.parameter else {
            throw ActionError.unknown(instance.definitionID)
        }
        let on = parameter.normalize(instance.actionValue).boolValue ?? false

        switch instance.definitionID {
        case Self.darkModeID:
            let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)"
            do {
                try CommandRunner.appleScript(script)
            } catch {
                throw ActionError.unsupported("无法切换深色模式。请在「系统设置 → 隐私与安全性 → 自动化」中允许 PasteLite 控制「系统事件」。")
            }

        case Self.desktopIconsID:
            try CommandRunner.writeDefault("com.apple.finder", "CreateDesktop", bool: on, appDomain: true)
            CommandRunner.restart("Finder")

        case Self.dockAutohideID:
            try CommandRunner.writeDefault("com.apple.dock", "autohide", bool: on)
            CommandRunner.restart("Dock")

        case Self.nightShiftID:
            guard PrivateAPI.setNightShift(on) else {
                throw ActionError.unsupported("这台 Mac 不支持通过 PasteLite 控制夜览。")
            }
            defaults.set(on, forKey: "nightShiftEnabled")

        default:
            throw ActionError.unknown(instance.definitionID)
        }
    }

    public func currentValue(for definition: ActionDefinition) async -> ActionValue? {
        switch definition.id {
        case Self.darkModeID:
            let style = CommandRunner.readDefault("-g", "AppleInterfaceStyle")
            return .toggle(style?.lowercased() == "dark")

        case Self.desktopIconsID:
            return .toggle(CommandRunner.readDefaultBool("com.apple.finder", "CreateDesktop", appDomain: true, fallback: true))

        case Self.dockAutohideID:
            return .toggle(CommandRunner.readDefaultBool("com.apple.dock", "autohide", fallback: false))

        case Self.nightShiftID:
            return .toggle(defaults.bool(forKey: "nightShiftEnabled"))

        default:
            return nil
        }
    }
}

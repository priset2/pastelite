import AppKit
import Carbon
import ServiceManagement
import Combine
import PasteCore

/// 全局热键（keyCode 为虚拟键码，modifiers 为 Carbon 修饰键位）
public struct Hotkey: Codable, Hashable, Sendable {
    public var keyCode: UInt32
    public var modifiers: UInt32

    public init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    public static let `default` = Hotkey(
        keyCode: UInt32(kVK_ANSI_V),
        modifiers: UInt32(cmdKey | shiftKey)
    )

    /// 粘贴队列浮窗：固定 ⇧⌘C
    public static let stack = Hotkey(
        keyCode: UInt32(kVK_ANSI_C),
        modifiers: UInt32(cmdKey | shiftKey)
    )

    /// AI 对话默认 ⌥⌘A
    public static let defaultAI = Hotkey(
        keyCode: UInt32(kVK_ANSI_A),
        modifiers: UInt32(cmdKey | optionKey)
    )

    /// 修饰键符号（⌃⌥⇧⌘），纯函数
    public var modifierString: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result
    }

    /// 完整显示，如 "⇧⌘V"。依赖当前键盘布局，需在有窗口服务的应用进程中调用。
    public var displayString: String {
        modifierString + KeyCharacter.string(for: keyCode)
    }

    /// 至少需要 ⌘/⌃/⌥ 之一，避免与普通打字冲突
    public var isValid: Bool {
        modifiers & UInt32(cmdKey | controlKey | optionKey) != 0
    }
}

/// 左键点击菜单栏图标做什么。右键（或按住 ⌥ 点击）始终是菜单
public enum StatusItemClickAction: String, CaseIterable, Identifiable, Sendable {
    /// 打开 / 收起面板
    case panel
    /// 显示菜单
    case menu

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .panel: return "打开 / 收起面板"
        case .menu: return "显示菜单"
        }
    }
}

@MainActor
public final class AppSettings: ObservableObject {
    private enum Keys {
        static let hotkey = "hotkey"
        static let aiHotkey = "aiHotkey"
        static let preferredScreen = "preferredScreen"
        static let historyLimit = "historyLimit"
        static let launchAtLogin = "launchAtLogin"
        static let excludedApps = "excludedApps"
        static let syncEnabled = "syncEnabled"
        static let agentAPIEnabled = "agentAPIEnabled"
        static let agentAPIPort = "agentAPIPort"
        static let pastePlainTextByDefault = "pastePlainTextByDefault"
        static let autoCollectStack = "autoCollectStack"
        static let singleClickPastes = "singleClickPastes"
        static let retentionDays = "retentionDays"
        static let hideFromScreenSharing = "hideFromScreenSharing"
        static let keepPanelOpenAfterPaste = "keepPanelOpenAfterPaste"
        static let statusItemLeftClick = "statusItemLeftClick"
    }

    private let defaults: UserDefaults

    @Published public var hotkey: Hotkey {
        didSet {
            defaults.set(try? JSONEncoder().encode(hotkey), forKey: Keys.hotkey)
            if oldValue != hotkey { onHotkeyChanged?(hotkey) }
        }
    }
    @Published public var historyLimit: Int {
        didSet { defaults.set(historyLimit, forKey: Keys.historyLimit) }
    }
    @Published public var launchAtLogin: Bool {
        didSet {
            defaults.set(launchAtLogin, forKey: Keys.launchAtLogin)
            do { try LaunchAtLogin.set(launchAtLogin) } catch {
                Log.app.error("设置开机启动失败: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
    /// 排除应用：bundleID → 显示名
    @Published public var excludedApps: [String: String] {
        didSet { defaults.set(excludedApps, forKey: Keys.excludedApps) }
    }

    /// iCloud 同步开关（iCloud 云盘不可用时自动视为关闭）
    @Published public var syncEnabled: Bool {
        didSet { defaults.set(syncEnabled, forKey: Keys.syncEnabled) }
    }
    /// 允许本地 AI agent 通过 HTTP 调用（只监听 127.0.0.1）
    @Published public var agentAPIEnabled: Bool {
        didSet {
            defaults.set(agentAPIEnabled, forKey: Keys.agentAPIEnabled)
            if oldValue != agentAPIEnabled { onAgentAPIChanged?(agentAPIEnabled) }
        }
    }
    /// 粘贴时默认只写字，不带富文本格式
    @Published public var pastePlainTextByDefault: Bool {
        didSet { defaults.set(pastePlainTextByDefault, forKey: Keys.pastePlainTextByDefault) }
    }
    /// 复制到支持粘贴队列的应用时自动入队（默认关闭）
    @Published public var autoCollectStack: Bool {
        didSet { defaults.set(autoCollectStack, forKey: Keys.autoCollectStack) }
    }
    /// 单击卡片直接粘贴。默认关闭：单击只选中，粘贴走回车、悬停胶囊或右键
    @Published public var singleClickPastes: Bool {
        didSet { defaults.set(singleClickPastes, forKey: Keys.singleClickPastes) }
    }
    /// 屏幕共享、录屏时不显示 PasteLite 的窗口内容（自己截图时拍得到）。默认开启：面板里的历史不适合给会议里的人看
    @Published public var hideFromScreenSharing: Bool {
        didSet {
            defaults.set(hideFromScreenSharing, forKey: Keys.hideFromScreenSharing)
            if oldValue != hideFromScreenSharing { onScreenSharingPrivacyChanged?(hideFromScreenSharing) }
        }
    }
    /// 粘贴后面板不收起，方便连着往几个地方粘
    @Published public var keepPanelOpenAfterPaste: Bool {
        didSet { defaults.set(keepPanelOpenAfterPaste, forKey: Keys.keepPanelOpenAfterPaste) }
    }
    /// 左键点击菜单栏图标的行为。默认打开 / 收起面板——这是用得最多的动作，不该每次都先过一遍菜单
    @Published public var statusItemLeftClick: StatusItemClickAction {
        didSet { defaults.set(statusItemLeftClick.rawValue, forKey: Keys.statusItemLeftClick) }
    }
    /// 历史保留天数；0 表示不限。置顶的卡片不受影响。
    @Published public var retentionDays: Int {
        didSet { defaults.set(retentionDays, forKey: Keys.retentionDays) }
    }
    /// Agent 接口端口
    @Published public var agentAPIPort: Int {
        didSet {
            defaults.set(agentAPIPort, forKey: Keys.agentAPIPort)
            if oldValue != agentAPIPort, agentAPIEnabled { onAgentAPIChanged?(true) }
        }
    }

    public var onAgentAPIChanged: ((Bool) -> Void)?

    /// 窗口固定显示在哪块屏幕；空 = 跟随鼠标
    @Published public var preferredScreenName: String {
        didSet { defaults.set(preferredScreenName, forKey: Keys.preferredScreen) }
    }

    /// AI 对话热键
    @Published public var aiHotkey: Hotkey {
        didSet {
            defaults.set(try? JSONEncoder().encode(aiHotkey), forKey: Keys.aiHotkey)
            if oldValue != aiHotkey { onAIHotkeyChanged?(aiHotkey) }
        }
    }

    /// 热键变化时回调，由 AppDelegate 重新注册
    public var onHotkeyChanged: ((Hotkey) -> Void)?
    public var onAIHotkeyChanged: ((Hotkey) -> Void)?
    /// 「屏幕共享时隐藏窗口」开关变化时回调，由各窗口控制器重新应用
    public var onScreenSharingPrivacyChanged: ((Bool) -> Void)?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Keys.hotkey), let hotkey = try? JSONDecoder().decode(Hotkey.self, from: data), hotkey.isValid {
            self.hotkey = hotkey
        } else {
            self.hotkey = .default
        }
        self.preferredScreenName = defaults.string(forKey: Keys.preferredScreen) ?? ""
        if let data = defaults.data(forKey: Keys.aiHotkey),
           let hotkey = try? JSONDecoder().decode(Hotkey.self, from: data), hotkey.isValid {
            self.aiHotkey = hotkey
        } else {
            self.aiHotkey = .defaultAI
        }
        let storedLimit = defaults.integer(forKey: Keys.historyLimit)
        self.historyLimit = storedLimit > 0 ? storedLimit : 500
        self.launchAtLogin = defaults.bool(forKey: Keys.launchAtLogin)
        self.excludedApps = defaults.dictionary(forKey: Keys.excludedApps) as? [String: String] ?? [:]
        self.pastePlainTextByDefault = defaults.bool(forKey: Keys.pastePlainTextByDefault)
        self.autoCollectStack = defaults.bool(forKey: Keys.autoCollectStack)
        self.singleClickPastes = defaults.bool(forKey: Keys.singleClickPastes)
        // 从没设置过按「隐藏」算：这个开关是保护性的，老用户升级后也该默认受益
        self.hideFromScreenSharing = defaults.object(forKey: Keys.hideFromScreenSharing) == nil
            || defaults.bool(forKey: Keys.hideFromScreenSharing)
        self.keepPanelOpenAfterPaste = defaults.bool(forKey: Keys.keepPanelOpenAfterPaste)
        self.statusItemLeftClick = StatusItemClickAction(rawValue: defaults.string(forKey: Keys.statusItemLeftClick) ?? "")
            ?? .panel
        let storedRetention = defaults.integer(forKey: Keys.retentionDays)
        self.retentionDays = Self.retentionChoices.contains(storedRetention) ? storedRetention : 0
        self.agentAPIEnabled = defaults.bool(forKey: Keys.agentAPIEnabled)
        let storedPort = defaults.integer(forKey: Keys.agentAPIPort)
        self.agentAPIPort = storedPort > 0 ? storedPort : 47820
        if defaults.object(forKey: Keys.syncEnabled) == nil {
            self.syncEnabled = ICloudSyncService.iCloudRoot() != nil   // 首次：有 iCloud 云盘即默认开启
        } else {
            self.syncEnabled = defaults.bool(forKey: Keys.syncEnabled)
        }
    }

    public func isExcluded(bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        return excludedApps[bundleID] != nil
    }

    public static let limitChoices = [100, 200, 500, 1000, 2000]
    /// 历史保留时长的可选项（天）；0 表示不限
    public static let retentionChoices = [0, 7, 30, 90, 180, 365]

    public static func retentionTitle(_ days: Int) -> String {
        switch days {
        case 0: return "不限"
        case 365: return "1 年"
        default: return "\(days) 天"
        }
    }
}

enum LaunchAtLogin {
    static func set(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
        } else {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
        }
    }
}

/// 应用数据目录
public enum AppPaths {
    public static var applicationSupport: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return base.appendingPathComponent("PasteLite", isDirectory: true)
    }
    public static var images: URL { applicationSupport.appendingPathComponent("Images", isDirectory: true) }
}

import AppKit

/// 菜单栏菜单的内容：条目的顺序、图标、文案，以及文案怎么跟着状态变。
/// 只管长什么样；每个条目的动作由 AppDelegate 按标签接上。
///
/// 这里不放剪贴板内容：菜单是系统画的，没法像面板那样对屏幕共享隐藏。
public enum StatusMenuModel {
    /// 菜单里的每个动作。顺序就是「动作 → 标签」的对照表，不是菜单里的排列顺序
    public enum Action: Int, CaseIterable, Sendable {
        case mainWindow, stats, panel, stack, ai
        case toggleRecording, toggleIgnoreNext, clearHistory, settings, quit
    }

    /// 菜单弹出那一刻的状态
    public struct Snapshot: Equatable, Sendable {
        public var panelHotkey: String
        public var aiHotkey: String
        public var stackHotkey: String
        public var paused: Bool
        public var ignoresNextCopy: Bool
        public var hasHistory: Bool
        /// 面板正开着：这时那一条是「收起面板」
        public var panelVisible: Bool

        public init(panelHotkey: String, aiHotkey: String, stackHotkey: String = "⇧⌘C",
                    paused: Bool, ignoresNextCopy: Bool = false, hasHistory: Bool = true,
                    panelVisible: Bool = false) {
            self.panelHotkey = panelHotkey
            self.aiHotkey = aiHotkey
            self.stackHotkey = stackHotkey
            self.paused = paused
            self.ignoresNextCopy = ignoresNextCopy
            self.hasHistory = hasHistory
            self.panelVisible = panelVisible
        }
    }

    /// 菜单项的标签 = 这个偏移 + Action 的 rawValue（菜单项默认标签是 0，不能直接用）
    private static let tagBase = 100
    /// 顶部那行状态的标签：它不是动作，按了也不做事
    private static let statusTag = tagBase - 1

    public static func build() -> NSMenu {
        let menu = NSMenu()

        let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        status.tag = statusTag
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        add(menu, .panel, title: "", image: "rectangle.bottomthird.inset.filled")
        add(menu, .stack, title: "", image: "square.stack.3d.up")
        add(menu, .ai, title: "", image: "sparkles")
        menu.addItem(.separator())

        add(menu, .mainWindow, title: "主界面…", image: "macwindow")
        add(menu, .stats, title: "统计…", image: "chart.bar")
        add(menu, .settings, title: "设置…", image: "gearshape", key: ",")
        menu.addItem(.separator())

        add(menu, .toggleRecording, title: "暂停记录", image: "record.circle")
        add(menu, .toggleIgnoreNext, title: "不记录下一次复制", image: "eye.slash")
        menu.addItem(.separator())

        add(menu, .clearHistory, title: "清空历史记录…", image: "trash")
        menu.addItem(.separator())

        add(menu, .quit, title: "退出 PasteLite", image: "power", key: "q")
        return menu
    }

    public static func item(for action: Action, in menu: NSMenu) -> NSMenuItem? {
        menu.items.first { $0.tag == tagBase + action.rawValue }
    }

    /// 菜单项对应的动作；分隔线和顶部那行状态返回 nil
    public static func action(for item: NSMenuItem) -> Action? {
        Action(rawValue: item.tag - tagBase)
    }

    /// 菜单弹出前刷新：热键文案、记录开关的状态、清空是否可用、顶部那行状态
    public static func update(_ menu: NSMenu, with snapshot: Snapshot) {
        if let line = menu.items.first(where: { $0.tag == statusTag }) {
            line.attributedTitle = statusTitle(paused: snapshot.paused)
        }
        item(for: .panel, in: menu)?.title = snapshot.panelVisible
            ? "收起面板  \(snapshot.panelHotkey)" : "显示面板  \(snapshot.panelHotkey)"
        item(for: .stack, in: menu)?.title = "粘贴队列  \(snapshot.stackHotkey)"
        item(for: .ai, in: menu)?.title = "AI 对话  \(snapshot.aiHotkey)"

        let recording = item(for: .toggleRecording, in: menu)
        recording?.title = snapshot.paused ? "恢复记录" : "暂停记录"
        recording?.state = snapshot.paused ? .on : .off
        recording?.image = symbol(snapshot.paused ? "pause.circle" : "record.circle")

        let ignoreNext = item(for: .toggleIgnoreNext, in: menu)
        ignoreNext?.state = snapshot.ignoresNextCopy ? .on : .off
        ignoreNext?.isEnabled = !snapshot.paused

        item(for: .clearHistory, in: menu)?.isEnabled = snapshot.hasHistory
    }

    /// 顶部那行：记录中是灰的，暂停是橙色的。暂停是一眼要能看出来的状态
    private static func statusTitle(paused: Bool) -> NSAttributedString {
        NSAttributedString(string: paused ? "● 已暂停记录" : "● 记录中", attributes: [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: paused ? NSColor.systemOrange : NSColor.secondaryLabelColor,
        ])
    }

    private static func add(_ menu: NSMenu, _ action: Action, title: String, image: String, key: String = "") {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: key)
        item.tag = tagBase + action.rawValue
        item.image = symbol(image)
        menu.addItem(item)
    }

    private static func symbol(_ name: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        image?.size = NSSize(width: 16, height: 16)
        image?.isTemplate = true
        return image
    }
}

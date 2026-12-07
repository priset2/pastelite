import AppIntents
import AppKit

@available(macOS 14.0, *)
struct OpenPasteLiteIntent: AppIntent {
    static var title: LocalizedStringResource = "打开 PasteLite"
    static var description = IntentDescription("打开剪贴板面板")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            (NSApp.delegate as? AppDelegate)?.showPanel()
        }
        return .result()
    }
}

@available(macOS 14.0, *)
struct SearchPasteLiteIntent: AppIntent {
    static var title: LocalizedStringResource = "搜索 PasteLite"
    static var description = IntentDescription("打开面板并搜索剪贴板历史")
    static var openAppWhenRun = true

    @Parameter(title: "关键词")
    var query: String

    init() {}
    init(query: String) { self.query = query }

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            (NSApp.delegate as? AppDelegate)?.showPanel(search: query)
        }
        return .result()
    }
}

@available(macOS 14.0, *)
struct AddTextToPasteLiteIntent: AppIntent {
    static var title: LocalizedStringResource = "存入 PasteLite"
    static var description = IntentDescription("把一段文字存进剪贴板历史")
    static var openAppWhenRun = false

    @Parameter(title: "文本")
    var text: String

    init() {}
    init(text: String) { self.text = text }

    func perform() async throws -> some IntentResult {
        let added = await MainActor.run {
            (NSApp.delegate as? AppDelegate)?.addTextToHistory(text) ?? false
        }
        return .result(value: added)
    }
}

@available(macOS 14.0, *)
struct PasteLatestIntent: AppIntent {
    static var title: LocalizedStringResource = "粘贴最新剪贴板"
    static var description = IntentDescription("把 PasteLite 最新一张卡片粘贴到当前应用")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult {
        await MainActor.run {
            (NSApp.delegate as? AppDelegate)?.pasteLatest()
        }
        return .result()
    }
}

@available(macOS 14.0, *)
struct SetRecordingIntent: AppIntent {
    static var title: LocalizedStringResource = "暂停或恢复记录"
    static var description = IntentDescription("暂停期间复制的内容不会进入 PasteLite 历史；重启应用后总是恢复记录")
    static var openAppWhenRun = false

    @Parameter(title: "暂停", default: true)
    var paused: Bool

    init() {}
    init(paused: Bool) { self.paused = paused }

    /// 返回当前是否处于暂停状态
    func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        let nowPaused = await MainActor.run {
            (NSApp.delegate as? AppDelegate)?.setRecording(paused: paused) ?? false
        }
        return .result(value: nowPaused)
    }
}

@available(macOS 14.0, *)
struct PasteLiteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: OpenPasteLiteIntent(),
                    phrases: ["打开 \(.applicationName)", "显示 \(.applicationName) 剪贴板"],
                    shortTitle: "打开 PasteLite", systemImageName: "clipboard")
        AppShortcut(intent: SearchPasteLiteIntent(),
                    phrases: ["在 \(.applicationName) 里搜索"],
                    shortTitle: "搜索 PasteLite", systemImageName: "magnifyingglass")
        AppShortcut(intent: AddTextToPasteLiteIntent(),
                    phrases: ["存入 \(.applicationName)"],
                    shortTitle: "存入 PasteLite", systemImageName: "plus.square.on.square")
        AppShortcut(intent: PasteLatestIntent(),
                    phrases: ["粘贴 \(.applicationName) 最新内容"],
                    shortTitle: "粘贴最新卡片", systemImageName: "doc.on.clipboard")
        AppShortcut(intent: SetRecordingIntent(),
                    phrases: ["暂停 \(.applicationName) 记录"],
                    shortTitle: "暂停或恢复记录", systemImageName: "pause.circle")
    }
}

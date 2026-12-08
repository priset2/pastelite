import AppKit
import Combine
import SwiftUI
import PasteCore
import PasteInfra

/// 悬浮置顶卡片的记录：重启后把卡片和它的位置一起恢复。Secret 卡片不记录
public struct PinnedCardRecord: Codable, Equatable, Sendable {
    public var itemID: UUID
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(itemID: UUID, frame: NSRect) {
        self.itemID = itemID
        x = frame.origin.x
        y = frame.origin.y
        width = frame.size.width
        height = frame.size.height
    }

    public var frame: NSRect { NSRect(x: x, y: y, width: width, height: height) }
}

/// 一张悬浮卡片的窗口。真窗口是 `PinnedCardWindow`，测试里换成不建窗口的假实现
@MainActor
public protocol PinnedCardsWindow: AnyObject {
    /// 卡片当前的 id。被同内容的新卡片取代后会变
    var itemID: UUID { get }
    var frame: NSRect { get }
    /// 拖动或缩放之后调用，协调者据此延后落盘
    var onFrameChange: (() -> Void)? { get set }
    func show(at frame: NSRect)
    func update(_ item: ClipItem)
    func focus()
    /// 关掉窗口。实现要在关掉时（按钮、Esc、系统）调用创建时传入的 `onClose`
    func close()
}

/// 可成为 key（选中文字、按 Esc 要用），但不激活 App：粘贴时前台仍然是目标应用
final class PinnedPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

/// 一张悬浮置顶的卡片：总在最前的独立窗口，所有桌面都可见
@MainActor
final class PinnedCardWindow: NSObject, PinnedCardsWindow, NSWindowDelegate {
    private let panel: PinnedPanel
    private let model: PinnedCardModel
    private let pasteService: PasteService
    private let ruleStore: RuleStore?
    private let settings: AppSettings
    private let onClose: (UUID) -> Void
    private var didClose = false

    var onFrameChange: (() -> Void)?

    var itemID: UUID { model.item.id }
    var frame: NSRect { panel.frame }

    init(item: ClipItem, imageStore: ImageStore, pasteService: PasteService, ruleStore: RuleStore?,
         settings: AppSettings, onClose: @escaping (UUID) -> Void) {
        model = PinnedCardModel(item: item, imageStore: imageStore)
        self.pasteService = pasteService
        self.ruleStore = ruleStore
        self.settings = settings
        self.onClose = onClose
        panel = PinnedPanel(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 120),
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        // 拖动由卡片背景自己接管
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        // 点按钮不抢 key（用户正在别的应用里打字），点可选中的文字才成为 key
        panel.becomesKeyOnlyIfNeeded = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.isRestorable = false
        panel.minSize = PinnedCardLayout.minimumSize
        panel.delegate = self
        panel.onCancel = { [weak self] in self?.close() }
        // 屏幕共享、录屏时不显示
        WindowPrivacy.apply(panel)

        model.onAction = { [weak self] in self?.handle($0) }
        let root = PinnedCardView(model: model, onResized: { [weak self] in self?.onFrameChange?() })
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        panel.contentView = hosting
    }

    /// 给 `PinnedCardsController` 用的窗口工厂
    static func factory(pasteService: PasteService, ruleStore: RuleStore?, settings: AppSettings,
                        imageStore: ImageStore) -> PinnedCardsController.WindowFactory {
        { item, onClose in
            PinnedCardWindow(item: item, imageStore: imageStore, pasteService: pasteService,
                             ruleStore: ruleStore, settings: settings, onClose: onClose)
        }
    }

    // MARK: - PinnedCardsWindow

    func show(at frame: NSRect) {
        panel.setFrame(frame, display: false)
        // 不激活 PasteLite 也能上屏
        panel.orderFrontRegardless()
    }

    func update(_ item: ClipItem) { model.update(item) }

    func focus() {
        panel.orderFrontRegardless()
        model.show("已经在屏幕上了")
    }

    func close() {
        guard !didClose else { return }
        didClose = true
        panel.close()
        onClose(model.item.id)
    }

    // MARK: - NSWindowDelegate

    func windowDidMove(_ notification: Notification) { onFrameChange?() }
    func windowDidResize(_ notification: Notification) { onFrameChange?() }

    /// 被系统关掉（注销、Mission Control 之类）也要通知协调者
    func windowWillClose(_ notification: Notification) {
        guard !didClose else { return }
        didClose = true
        onClose(model.item.id)
    }

    // MARK: - 动作

    private func handle(_ action: PinnedCardModel.Action) {
        switch action {
        case .copy:
            pasteService.write(model.item, plainText: false)
            model.show("已复制")
        case .paste:
            paste()
        case .close:
            close()
        }
    }

    private func paste() {
        // 窗口不激活 App，前台仍然是用户正在用的应用
        let target = NSWorkspace.shared.frontmostApplication
        guard let target, target.bundleIdentifier != Bundle.main.bundleIdentifier else {
            model.show("先点一下要粘贴到的应用")
            return
        }
        let prepared = RuleEngine.preparePaste(
            model.item, plainText: settings.pastePlainTextByDefault,
            bundleID: target.bundleIdentifier, appName: target.localizedName,
            rules: ruleStore?.rules ?? []
        )
        pasteService.write(prepared.item, plainText: prepared.plainText)
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.pasteService.paste(into: target)
                self.model.show("已粘贴")
            } catch {
                self.showError(error)
            }
        }
    }

    private func showError(_ error: Error) {
        let alert = NSAlert(error: error)
        if let pasteError = error as? PasteService.PasteError, case .accessibilityDenied = pasteError {
            alert.messageText = "需要辅助功能权限"
            alert.informativeText = "请在「系统设置 → 隐私与安全性 → 辅助功能」中允许 PasteLite，然后重新粘贴。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "稍后")
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn {
                PasteService.openAccessibilitySettings()
            }
        } else {
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }
}

/// 管理所有悬浮置顶的卡片：去重、落位、跟着历史变化、重启后恢复
@MainActor
public final class PinnedCardsController {
    /// 同时最多钉这么多张，再多屏幕就没法看了
    public static let limit = 20

    public typealias WindowFactory = (_ item: ClipItem, _ onClose: @escaping (UUID) -> Void) -> PinnedCardsWindow

    private var windows: [UUID: PinnedCardsWindow] = [:]
    /// 每个窗口当前显示的卡片，用来判断有没有变
    private var shownItems: [UUID: ClipItem] = [:]
    private let repository: HistoryRepository
    private let store: JSONFileStore<PinnedCardRecord>?
    private let makeWindow: WindowFactory
    private var cancellables = Set<AnyCancellable>()
    private var pendingSave: DispatchWorkItem?
    private let saveQueue = DispatchQueue(label: "pastelite.pinned", qos: .utility)

    public init(repository: HistoryRepository, store: JSONFileStore<PinnedCardRecord>?,
                makeWindow: @escaping WindowFactory) {
        self.repository = repository
        self.store = store
        self.makeWindow = makeWindow

        // 历史变了：卡片被改 → 窗口跟着变；被删 → 窗口收起；被同内容的新卡片取代 → 窗口跟着换过去
        repository.$items
            .sink { [weak self] items in self?.reconcile(with: items) }
            .store(in: &cancellables)
    }

    public var count: Int { windows.count }

    public func isPinned(_ itemID: UUID) -> Bool { windows[itemID] != nil }

    /// 钉一张卡片。已经在屏幕上的提到前面；满了返回 false
    @discardableResult
    public func pin(_ item: ClipItem, frame: NSRect? = nil) -> Bool {
        if let window = windows[item.id] {
            window.focus()
            return true
        }
        guard windows.count < Self.limit else { return false }

        let window = makeWindow(item) { [weak self] id in self?.closed(id) }
        let target: NSRect
        if let frame, Self.isVisibleEnough(frame) {
            target = frame
        } else {
            let screen = ScreenTargeting.screen(preferredName: nil)
            let size = PinnedCardLayout.preferredSize(for: item, inVisible: screen.visibleFrame)
            target = PinnedCardLayout.frame(size: size, avoiding: windows.values.map(\.frame),
                                            inVisible: screen.visibleFrame)
        }
        windows[item.id] = window
        shownItems[item.id] = item
        window.onFrameChange = { [weak self] in self?.scheduleSave() }
        window.show(at: target)
        scheduleSave()
        return true
    }

    public func unpin(_ itemID: UUID) {
        guard let window = windows.removeValue(forKey: itemID) else { return }
        shownItems.removeValue(forKey: itemID)
        window.close()
        scheduleSave()
    }

    public func unpinAll() {
        for id in Array(windows.keys) { unpin(id) }
    }

    /// 重启后恢复：读上次的记录，卡片还在历史里的才恢复；位置跑到屏幕外的重新落位
    public func restore() {
        guard windows.isEmpty, let store, let records = try? store.load() else { return }
        let visibleFrames = NSScreen.screens.map(\.visibleFrame)
        for record in records where windows.count < Self.limit {
            guard let item = repository.items.first(where: { $0.id == record.itemID }) else { continue }
            pin(item, frame: PinnedCardLayout.isVisibleEnough(record.frame, visibleFrames: visibleFrames) ? record.frame : nil)
        }
        // 恢复本身不用再写一遍盘
        pendingSave?.cancel()
        pendingSave = nil
    }

    /// 退出前立即落盘
    public func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        guard let store else { return }
        let records = recordsToSave()
        saveQueue.sync { try? store.save(records) }
    }

    // MARK: - 内部

    /// 窗口自己关掉了（按钮、Esc、系统）
    private func closed(_ itemID: UUID) {
        guard windows.removeValue(forKey: itemID) != nil else { return }
        shownItems.removeValue(forKey: itemID)
        scheduleSave()
    }

    private func reconcile(with items: [ClipItem]) {
        for (id, window) in Array(windows) {
            if let item = items.first(where: { $0.id == id }) {
                if Self.differsInContent(item, from: shownItems[id]) {
                    shownItems[id] = item
                    window.update(item)
                }
            } else if let shown = shownItems[id],
                      // 重新复制了同样的内容：旧卡片被新卡片取代，窗口跟着换到新卡片上
                      let replacement = items.first(where: { $0.hasSameContent(as: shown) && windows[$0.id] == nil }) {
                windows.removeValue(forKey: id)
                shownItems.removeValue(forKey: id)
                windows[replacement.id] = window
                shownItems[replacement.id] = replacement
                window.update(replacement)
            } else {
                window.close()
            }
        }
    }

    /// 粘贴次数变了不算内容变了，不用重画卡片
    private static func differsInContent(_ item: ClipItem, from shown: ClipItem?) -> Bool {
        guard var previous = shown else { return true }
        var current = item
        current.useCount = nil
        current.lastUsedAt = nil
        previous.useCount = nil
        previous.lastUsedAt = nil
        return current != previous
    }

    private func recordsToSave() -> [PinnedCardRecord] {
        windows.values.compactMap { window in
            // Secret 卡片不落盘：重启后恢复出来就等于把它的明文直接摆在屏幕上
            guard let item = shownItems[window.itemID], !item.secret else { return nil }
            return PinnedCardRecord(itemID: window.itemID, frame: window.frame)
        }
    }

    private func scheduleSave() {
        guard let store else { return }
        pendingSave?.cancel()
        let records = recordsToSave()
        let work = DispatchWorkItem { try? store.save(records) }
        pendingSave = work
        saveQueue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// 存下来的位置还在不在屏幕上
    private static func isVisibleEnough(_ frame: NSRect) -> Bool {
        PinnedCardLayout.isVisibleEnough(frame, visibleFrames: NSScreen.screens.map(\.visibleFrame))
    }

    /// 真窗口的工厂。`PinnedCardWindow` 是模块内部类型，AppContainer 通过这个拿到它
    public static func windowFactory(pasteService: PasteService, ruleStore: RuleStore?,
                                     settings: AppSettings, imageStore: ImageStore) -> WindowFactory {
        PinnedCardWindow.factory(pasteService: pasteService, ruleStore: ruleStore,
                                 settings: settings, imageStore: imageStore)
    }
}

import AppKit
import Carbon
import Combine
import SwiftUI
import PasteCore
import PasteInfra

/// 面板状态：搜索、选中、快捷键动作
@MainActor
public final class PanelViewModel: ObservableObject {
    @Published public var query = "" {
        didSet {
            if query != oldValue {
                selection = filteredEntries.first?.id
                previewEntry = nil
            }
        }
    }
    @Published public var selection: String?
    @Published public var previewEntry: CardEntry?
    /// 预览动作卡片时正在调整的取值
    @Published public var previewValue: ActionValue = .number(0)
    /// 动作卡片对应的系统实时状态（开关 / 选项 / 数值）
    @Published public private(set) var states: [String: ActionValue] = [:]
    /// 破坏性动作的待确认状态（需要再按一次回车）
    @Published public private(set) var pendingDestructiveID: String?
    @Published public var notice: String?
    @Published public private(set) var isExecuting = false

    public let repository: HistoryRepository
    public let settings: AppSettings
    public let registry: ModuleRegistry
    let pasteService: PasteService

    public var onClose: (() -> Void)?
    /// 粘贴内容卡片：(条目, 是否纯文本)
    public var onPaste: ((ClipItem, Bool) -> Void)?
    public var onError: ((Error) -> Void)?
    /// 打开 AI 对话 / 用模板处理某张卡片（由 AppContainer 注入）
    public var onOpenAIChat: (() -> Void)?
    public var onAskAI: ((AIPromptTemplate, String) -> Void)?

    private var cancellables = Set<AnyCancellable>()
    private var noticeTask: Task<Void, Never>?

    public init(repository: HistoryRepository, settings: AppSettings, registry: ModuleRegistry, pasteService: PasteService) {
        self.repository = repository
        self.settings = settings
        self.registry = registry
        self.pasteService = pasteService

        repository.$items
            .combineLatest(repository.$actionCards)
            .sink { [weak self] _, _ in
                guard let self else { return }
                let entries = self.filteredEntries
                if let selection = self.selection, entries.contains(where: { $0.id == selection }) {
                    // 选中项仍存在，保持
                } else {
                    self.selection = entries.first?.id
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - 卡片列表

    /// 动作模板始终在最前；其余按时间倒序
    public var allEntries: [CardEntry] {
        let templates = registry.definitions.map { CardEntry.actionTemplate($0) }
        let clips = repository.items.map { CardEntry.clip($0) }
        let actions = repository.actionCards.compactMap { card -> CardEntry? in
            guard let def = registry.definition(for: card.instance) else { return nil }
            return .actionCard(card, def)
        }
        let history = (clips + actions).sorted { a, b in
            (a.isPinned ? 1 : 0, b.createdAt ?? .distantPast) > (b.isPinned ? 1 : 0, a.createdAt ?? .distantPast)
        }
        return templates + history
    }

    public var filteredEntries: [CardEntry] {
        let keyword = query.trimmingCharacters(in: .whitespaces)
        guard !keyword.isEmpty else { return allEntries }
        return allEntries.filter { $0.searchableText.localizedCaseInsensitiveContains(keyword) }
    }

    public var selectedEntry: CardEntry? {
        filteredEntries.first { $0.id == selection }
    }

    public var selectedClip: ClipItem? {
        if case .clip(let item) = selectedEntry { return item }
        return nil
    }

    public func prepare() {
        query = ""
        previewEntry = nil
        pendingDestructiveID = nil
        selection = allEntries.first?.id
        refreshStates()
    }

    public func openAIChat() {
        onOpenAIChat?()
    }

    public func askAI(_ template: AIPromptTemplate, item: ClipItem) {
        let text = item.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            showNotice("这张卡片没有可交给 AI 的文字")
            return
        }
        onAskAI?(template, text)
    }

    // MARK: - 实时状态

    /// 卡片对应的状态：模板取系统实时值，历史动作取记录值
    public func state(for entry: CardEntry) -> ActionValue? {
        switch entry {
        case .actionTemplate(let def): return states[def.id]
        case .actionCard(let card, _): return card.instance.actionValue
        case .clip: return nil
        }
    }

    /// 异步读取动作的系统当前状态（开关是否开启、音量多少…）
    public func refreshStates() {
        // 需要系统授权才能读状态的（如蓝牙）不在打开面板时批量询问
        let definitions = registry.definitions.filter { $0.parameter != nil && !$0.stateNeedsConsent }
        guard !definitions.isEmpty else { return }
        Task { [weak self, registry] in
            var result: [String: ActionValue] = [:]
            for definition in definitions {
                let value = await Task.detached(priority: .utility) {
                    await registry.currentValue(for: definition)
                }.value
                if let value { result[definition.id] = value }
            }
            guard let self, !result.isEmpty else { return }
            self.states.merge(result) { _, new in new }
        }
    }

    /// 读取需要系统授权的动作状态（仅用户主动点「读取状态」时调用，避免打开面板就弹权限）
    public func readConsentState() {
        guard let def = previewEntry?.definition, def.stateNeedsConsent else { return }
        refreshState(for: def)
    }

    public var previewNeedsStateRead: Bool {
        guard let def = previewEntry?.definition else { return false }
        return def.stateNeedsConsent && states[def.id] == nil
    }

    /// 读取单个动作的实时状态（用于需要用户授权的动作）
    public func refreshState(for definition: ActionDefinition) {
        Task { [weak self, registry] in
            let value = await Task.detached(priority: .utility) {
                await registry.currentValue(for: definition)
            }.value
            guard let self, let value else { return }
            self.states[definition.id] = value
            if case .actionTemplate(let def) = self.previewEntry, def.id == definition.id {
                self.previewValue = value
            }
        }
    }

    // MARK: - 选择

    public func select(_ id: String) {
        if selection != id {
            selection = id
            pendingDestructiveID = nil
            if previewEntry != nil { openPreview() }
        }
    }

    public func moveSelection(_ offset: Int) {
        let list = filteredEntries
        guard !list.isEmpty else { return }
        let current = list.firstIndex { $0.id == selection } ?? (offset > 0 ? -1 : 0)
        let next = min(max(current + offset, 0), list.count - 1)
        select(list[next].id)
    }

    // MARK: - 主操作（点击 / 回车）

    /// 内容卡片：粘贴；动作模板：打开调整；动作卡片：按记录执行
    public func activateSelected() {
        guard let entry = selectedEntry else { return }
        activate(entry)
    }

    public func activate(_ entry: CardEntry) {
        switch entry {
        case .clip(let item):
            previewEntry = nil
            onPaste?(item, false)
        case .actionTemplate:
            select(entry.id)
            openPreview()
        case .actionCard(let card, let def):
            execute(definition: def, value: card.instance.actionValue)
        }
    }

    public func paste(_ item: ClipItem, plainText: Bool = false) {
        withAnimation(.easeIn(duration: 0.12)) { previewEntry = nil }
        onPaste?(item, plainText)
    }

    public func copy(_ item: ClipItem) {
        pasteService.write(item, plainText: false)
        showNotice("已复制")
    }

    // MARK: - 预览

    public func togglePreview() {
        if previewEntry != nil { closePreview() } else { openPreview() }
    }

    public func openPreview() {
        guard let entry = selectedEntry else { return }
        if case .actionTemplate(let def) = entry {
            previewValue = states[def.id] ?? def.parameter?.defaultValue ?? .number(0)
        }
        if case .actionCard(let card, let def) = entry {
            previewValue = card.instance.actionValue ?? def.parameter?.defaultValue ?? .number(0)
        }
        withAnimation(Motion.softSpring) { previewEntry = entry }
    }

    public func closePreview() {
        withAnimation(.easeIn(duration: 0.14)) { previewEntry = nil }
    }

    /// 预览层里按回车：内容 → 粘贴；动作 → 以当前滑块值执行
    public func confirmPreview() {
        guard let entry = previewEntry else { return }
        switch entry {
        case .clip(let item):
            paste(item)
        case .actionTemplate(let def), .actionCard(_, let def):
            execute(definition: def, value: previewValue)
        }
    }

    // MARK: - 动作执行

    public func execute(definition: ActionDefinition, value: ActionValue?) {
        let normalized = definition.parameter?.normalize(value) ?? value
        // 破坏性动作需要连续两次回车
        if definition.isDestructive, pendingDestructiveID != definition.id {
            pendingDestructiveID = definition.id
            showNotice("再次按回车确认「\(definition.title)」")
            return
        }
        pendingDestructiveID = nil

        let instance = ActionInstance(definitionID: definition.id, actionValue: normalized)
        isExecuting = true
        let registry = self.registry
        Task { [weak self] in
            let result: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
                do { try registry.execute(instance) } catch { return .failure(error) }
                return .success(())
            }.value
            guard let self else { return }
            self.isExecuting = false
            switch result {
            case .success:
                self.repository.addAction(instance)
                if let normalized { self.states[definition.id] = normalized }
                self.previewEntry = nil
                self.showNotice(Self.successText(definition: definition, value: normalized))
            case .failure(let error):
                self.onError?(error)
            }
        }
    }

    private static func successText(definition: ActionDefinition, value: ActionValue?) -> String {
        guard let parameter = definition.parameter else { return "\(definition.title)已执行" }
        switch parameter.kind {
        case .toggle:
            let on = (value?.boolValue ?? false)
            return "\(definition.title)已\(on ? "开启" : "关闭")"
        case .choice:
            return "\(definition.title)：\(parameter.text(value))"
        case .number:
            return "\(definition.title)已设为 \(parameter.text(value))"
        }
    }

    public func deleteSelected() {
        guard let entry = selectedEntry else { return }
        delete(entry)
    }

    public func delete(_ entry: CardEntry) {
        if previewEntry?.id == entry.id { previewEntry = nil }
        switch entry {
        case .clip(let item): repository.remove(item)
        case .actionCard(let card, _): repository.removeAction(card)
        case .actionTemplate: break
        }
    }

    public func togglePin(_ entry: CardEntry) {
        switch entry {
        case .clip(let item): repository.togglePin(item)
        case .actionCard(let card, _): repository.togglePinAction(card)
        case .actionTemplate: break
        }
    }

    public func clearAll() {
        previewEntry = nil
        repository.removeAll()
        showNotice("已清空")
    }

    private func showNotice(_ text: String) {
        withAnimation(Motion.spring) { notice = text }
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            if !Task.isCancelled { withAnimation(.easeIn(duration: 0.2)) { self?.notice = nil } }
        }
    }

    // MARK: - 键盘

    /// 处理面板内的按键事件；返回 true 表示已消费
    public func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = flags.contains(.command)

        switch Int(event.keyCode) {
        case kVK_Escape:
            if previewEntry != nil { closePreview() } else { onClose?() }
            return true
        case kVK_LeftArrow:
            moveSelection(-1)
            return true
        case kVK_RightArrow, kVK_DownArrow:
            moveSelection(1)
            return true
        case kVK_UpArrow:
            moveSelection(-1)
            return true
        case kVK_Return, kVK_ANSI_KeypadEnter:
            if previewEntry != nil { confirmPreview() } else { activateSelected() }
            return true
        case kVK_Space:
            guard !command, query.isEmpty else { return false }
            togglePreview()
            return true
        case kVK_Delete:
            guard command else { return false }
            deleteSelected()
            return true
        default:
            if command, let index = Self.digitKeyCodes.firstIndex(of: event.keyCode) {
                let list = filteredEntries
                if index < list.count { activate(list[index]) }
                return true
            }
            return false
        }
    }

    /// 1–9 的虚拟键码
    static let digitKeyCodes: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
}

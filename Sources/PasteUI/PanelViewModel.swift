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
    /// 预览动作卡片时滑块的当前值
    @Published public var previewValue: Double = 0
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
        selection = allEntries.first?.id
    }

    // MARK: - 选择

    public func select(_ id: String) {
        if selection != id {
            selection = id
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
            execute(definition: def, value: card.instance.value ?? def.parameter?.defaultValue)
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
            previewValue = def.parameter?.defaultValue ?? 0
        }
        if case .actionCard(let card, let def) = entry {
            previewValue = card.instance.value ?? def.parameter?.defaultValue ?? 0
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

    public func execute(definition: ActionDefinition, value: Double?) {
        let clamped = definition.parameter.map { $0.clamp(value ?? $0.defaultValue) }
        let instance = ActionInstance(definitionID: definition.id, value: clamped)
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
                self.previewEntry = nil
                self.showNotice("\(definition.title)已设为 \(definition.parameter?.formatted(clamped ?? 0) ?? "")")
            case .failure(let error):
                self.onError?(error)
            }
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

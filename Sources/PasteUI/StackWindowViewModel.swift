import AppKit
import Combine
import Foundation
import PasteCore
import PasteInfra

/// 队列浮窗里的一行：位置 + 卡片本体
public struct StackRow: Identifiable, Equatable {
    public let item: ClipItem
    public let position: Int

    public var id: UUID { item.id }

    public init(item: ClipItem, position: Int) {
        self.item = item
        self.position = position
    }

    /// 单行标题：优先正文第一行，没有就退回类型名。Secret 卡片显示的是遮罩，不是明文
    public var title: String {
        let first = item.displayBody.split(separator: "\n").first.map(String.init) ?? ""
        let trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? item.headline : trimmed
    }

    /// 次要信息：类型 + 字数 / 尺寸，去掉和标题重复的部分。
    /// Secret 卡片只露类型——链接的域名、文件所在目录也是内容的一部分
    public var detail: String {
        let parts = item.secret ? [item.headline] : [item.headline, item.footer]
        return parts
            .filter { !$0.isEmpty && $0 != title }
            .joined(separator: " · ")
    }
}

/// 独立「粘贴队列」浮窗的状态：顺序、增删、拖拽目标。
@MainActor
public final class StackWindowViewModel: ObservableObject {
    @Published public private(set) var rows: [StackRow] = []
    /// 排序模式：行内出现上移 / 下移按钮，点行不再直接粘贴
    @Published public var reordering = false
    /// 行数变化时通知窗口重新计算高度
    public var onLayoutChange: (() -> Void)?
    /// 最近一次粘贴的卡片，用于撤销
    @Published public private(set) var undoTitle: String?
    private var undoClipID: UUID?
    private var undoIndex: Int?

    private let repository: HistoryRepository
    private let stackStore: StackStore
    private var cancellables = Set<AnyCancellable>()
    private var refreshScheduled = false

    public init(repository: HistoryRepository, stackStore: StackStore) {
        self.repository = repository
        self.stackStore = stackStore

        repository.objectWillChange
            .merge(with: stackStore.objectWillChange)
            .sink { [weak self] _ in self?.scheduleRefresh() }
            .store(in: &cancellables)
        refresh()
    }

    public var count: Int { rows.count }

    /// 重新从仓库解析栈内容；历史里删掉的卡片自动跳过
    public func refresh() {
        let byID = Dictionary(uniqueKeysWithValues: repository.items.map { ($0.id, $0) })
        let resolved = stackStore.stack.entries.compactMap { entry -> ClipItem? in
            byID[entry.clipID]
        }
        let next = resolved.enumerated().map { StackRow(item: $1, position: $0 + 1) }
        guard next != rows else { return }
        rows = next
        onLayoutChange?()
    }

    /// willChange 先于数据更新，推迟一帧再读，拿到的才是新顺序
    private func scheduleRefresh() {
        guard !refreshScheduled else { return }
        refreshScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.refreshScheduled = false
            self?.refresh()
        }
    }

    // MARK: - 顺序

    public func move(_ id: UUID, before target: UUID?) {
        stackStore.move(id, before: target)
    }

    public func moveUp(_ id: UUID) {
        stackStore.move(id, by: -1)
    }

    public func moveDown(_ id: UUID) {
        stackStore.move(id, by: 1)
    }

    /// 拖拽结束后按跨越的行数一次移动到位
    public func move(_ id: UUID, bySteps steps: Int) {
        guard steps != 0, let from = rows.firstIndex(where: { $0.id == id }) else { return }
        stackStore.move(from: from, to: from + steps)
    }

    public func canMoveUp(_ id: UUID) -> Bool {
        (rows.firstIndex { $0.id == id } ?? 0) > 0
    }

    public func canMoveDown(_ id: UUID) -> Bool {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return false }
        return index < rows.count - 1
    }

    // MARK: - 增删

    public func remove(_ id: UUID) {
        stackStore.remove(id)
    }

    public func clear() {
        stackStore.clear()
    }

    /// 粘贴前先出队；失败时用 `restore` 放回原位
    public func take(_ id: UUID) -> Int? {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return nil }
        undoClipID = id
        undoIndex = index
        undoTitle = rows[index].title
        stackStore.remove(id)
        return index
    }

    public var canUndo: Bool { undoClipID != nil }

    /// 撤销最近一次粘贴：按原位置放回队列
    @discardableResult
    public func undoLastPaste() -> Bool {
        guard let id = undoClipID, let index = undoIndex else { return false }
        stackStore.restore(id, at: index)
        clearUndo()
        return true
    }

    public func clearUndo() {
        undoClipID = nil
        undoIndex = nil
        undoTitle = nil
    }

    public func restore(_ id: UUID, at index: Int) {
        stackStore.restore(id, at: index)
    }
}

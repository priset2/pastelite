import Foundation
import Combine
import PasteCore

/// 粘贴栈持久化（stack.json）。只存 id，重启后仍能接着粘。
@MainActor
public final class StackStore: ObservableObject {
    @Published public private(set) var stack: PasteStack

    private let store: JSONFileStore<StackEntry>

    public init(directory: URL, capacity: Int = PasteStack.defaultCapacity) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = JSONFileStore(fileURL: directory.appendingPathComponent("stack.json"))
        let saved = (try? store.load()) ?? []
        stack = PasteStack(entries: saved, capacity: capacity)
    }

    @discardableResult
    public func push(_ clipID: UUID) -> StackPushResult {
        let result = stack.push(clipID)
        if result.didAdd { persist() }
        return result
    }

    public func remove(_ clipID: UUID) {
        guard stack.remove(clipID) else { return }
        persist()
    }

    /// 调整顺序（拖拽 / 上移下移），落盘后立即生效
    public func move(from: Int, to: Int) {
        guard stack.move(from: from, to: to) else { return }
        persist()
    }

    public func move(_ clipID: UUID, before targetID: UUID?) {
        guard stack.move(clipID, before: targetID) else { return }
        persist()
    }

    public func move(_ clipID: UUID, by offset: Int) {
        guard stack.move(clipID, by: offset) else { return }
        persist()
    }

    public func clear() {
        guard !stack.isEmpty else { return }
        stack.clear()
        persist()
    }

    @discardableResult
    public func popNext() -> UUID? {
        guard let id = stack.popFirst() else { return nil }
        persist()
        return id
    }

    /// 队列里的卡片被重新复制的同内容卡片取代（id 变了）时，把位置让给新卡片
    public func relink(from oldID: UUID, to newID: UUID) {
        guard stack.contains(oldID) else { return }
        stack.relink(from: oldID, to: newID)
        persist()
    }

    /// 粘贴失败时把刚弹出的卡片放回队首
    public func restore(_ clipID: UUID) {
        stack.restoreFirst(clipID)
        persist()
    }

    /// 粘贴失败时按原位置放回
    public func restore(_ clipID: UUID, at index: Int) {
        stack.restore(clipID, at: index)
        persist()
    }

    public func prune(keeping validIDs: Set<UUID>) {
        let before = stack.count
        stack.prune(keeping: validIDs)
        if stack.count != before { persist() }
    }

    private func persist() {
        try? store.save(stack.entries)
    }
}

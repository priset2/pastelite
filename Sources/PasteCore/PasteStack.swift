import Foundation

/// 粘贴栈里的一个位置：只记录卡片 id 与加入时间，卡片内容仍以历史仓库为准。
/// 好处是删掉的历史不会在栈里留下幽灵，栈文件也很小。
public struct StackEntry: Identifiable, Hashable, Codable, Sendable {
    public let clipID: UUID
    public var addedAt: Date

    public var id: UUID { clipID }

    public init(clipID: UUID, addedAt: Date = Date()) {
        self.clipID = clipID
        self.addedAt = addedAt
    }
}

public enum StackPushResult: Equatable, Sendable {
    case added(position: Int)
    case duplicate(position: Int)
    case full

    public var didAdd: Bool {
        if case .added = self { return true }
        return false
    }
}

/// 粘贴栈：先进先出的一队卡片，⌘↩ 依次粘贴，粘完自动出栈。
public struct PasteStack: Equatable, Codable, Sendable {
    public static let defaultCapacity = 20

    public private(set) var entries: [StackEntry]
    public let capacity: Int

    public init(entries: [StackEntry] = [], capacity: Int = PasteStack.defaultCapacity) {
        self.capacity = max(1, capacity)
        self.entries = Array(entries.prefix(self.capacity))
    }

    public var count: Int { entries.count }
    public var isEmpty: Bool { entries.isEmpty }
    public var isFull: Bool { entries.count >= capacity }

    /// 1 起的位置；不在栈里为 nil
    public func position(of clipID: UUID) -> Int? {
        entries.firstIndex { $0.clipID == clipID }.map { $0 + 1 }
    }

    public func contains(_ clipID: UUID) -> Bool {
        position(of: clipID) != nil
    }

    /// 首次加入的位置；已在栈里或已满时返回对应结果，不做任何改动
    public mutating func push(_ clipID: UUID, at date: Date = Date()) -> StackPushResult {
        if let position = position(of: clipID) {
            return .duplicate(position: position)
        }
        guard !isFull else { return .full }
        entries.append(StackEntry(clipID: clipID, addedAt: date))
        return .added(position: entries.count)
    }

    @discardableResult
    public mutating func remove(_ clipID: UUID) -> Bool {
        guard let index = entries.firstIndex(where: { $0.clipID == clipID }) else { return false }
        entries.remove(at: index)
        return true
    }

    public mutating func clear() {
        entries.removeAll()
    }

    /// 取出队首（下一张要粘贴的）并出栈
    @discardableResult
    public mutating func popFirst() -> UUID? {
        guard !entries.isEmpty else { return nil }
        return entries.removeFirst().clipID
    }

    /// 把队首放回去（粘贴失败时还原），已在栈里则忽略
    public mutating func restoreFirst(_ clipID: UUID) {
        guard !contains(clipID) else { return }
        entries.insert(StackEntry(clipID: clipID), at: 0)
        if entries.count > capacity { entries.removeLast(entries.count - capacity) }
    }

    /// 丢掉已经不在历史里的卡片
    public mutating func prune(keeping validIDs: Set<UUID>) {
        entries.removeAll { !validIDs.contains($0.clipID) }
    }
}

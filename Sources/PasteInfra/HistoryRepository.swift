import Foundation
import Combine
import PasteCore

/// 运行时历史状态：维护内容卡片与动作卡片、应用策略、去抖保存。
@MainActor
public final class HistoryRepository: ObservableObject {
    /// 剪贴板内容卡片
    @Published public private(set) var items: [ClipItem] = []
    /// 执行过的动作卡片（如「音量 65%」）
    @Published public private(set) var actionCards: [ActionCard] = []

    private let store: HistoryPersisting
    private let actionStore: ActionCardPersisting?
    private let imageStore: ImageStore
    private var policy: HistoryPolicy
    private var pendingSave: DispatchWorkItem?
    private var pendingActionSave: DispatchWorkItem?
    private let saveDelay: TimeInterval

    public init(store: HistoryPersisting, actionStore: ActionCardPersisting? = nil,
                imageStore: ImageStore, limit: Int, saveDelay: TimeInterval = 0.8) {
        self.store = store
        self.actionStore = actionStore
        self.imageStore = imageStore
        self.policy = HistoryPolicy(limit: limit)
        self.saveDelay = saveDelay
    }

    public func load() {
        do {
            items = try store.load()
            imageStore.purgeOrphans(referenced: Set(items.compactMap(\.imageFileName)))
        } catch {
            Log.storage.error("加载历史失败: \(error.localizedDescription, privacy: .public)")
        }
        if let actionStore {
            actionCards = (try? actionStore.load()) ?? []
        }
    }

    // MARK: - 内容卡片

    public func setLimit(_ limit: Int) {
        guard limit != policy.limit else { return }
        policy = HistoryPolicy(limit: limit)
        let trimmed = policy.trim(items)
        guard trimmed.count != items.count else { return }
        let removed = items.filter { old in !trimmed.contains(where: { $0.id == old.id }) }
        items = trimmed
        cleanupImages(for: removed)
        scheduleSave()
    }

    public func add(_ item: ClipItem) {
        let before = items
        items = policy.insert(item, into: items)
        let removed = before.filter { old in !items.contains(where: { $0.id == old.id }) && old.id != item.id }
        cleanupImages(for: removed)
        scheduleSave()
    }

    public func remove(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        if let name = item.imageFileName { imageStore.delete(fileName: name) }
        scheduleSave()
    }

    public func togglePin(_ item: ClipItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isPinned.toggle()
        scheduleSave()
    }

    public func removeAll() {
        items.removeAll()
        imageStore.deleteAll()
        scheduleSave()
    }

    // MARK: - 动作卡片

    public func addAction(_ instance: ActionInstance) {
        actionCards.removeAll { $0.instance == instance }
        actionCards.insert(ActionCard(instance: instance), at: 0)
        scheduleActionSave()
    }

    public func removeAction(_ card: ActionCard) {
        actionCards.removeAll { $0.id == card.id }
        scheduleActionSave()
    }

    public func togglePinAction(_ card: ActionCard) {
        guard let index = actionCards.firstIndex(where: { $0.id == card.id }) else { return }
        actionCards[index].isPinned.toggle()
        scheduleActionSave()
    }

    // MARK: - 落盘

    /// 立即写盘（退出前调用）
    public func flush() {
        pendingSave?.cancel(); pendingSave = nil
        pendingActionSave?.cancel(); pendingActionSave = nil
        let snapshot = items
        let actionSnapshot = actionCards
        let store = self.store
        let actionStore = self.actionStore
        DispatchQueue.global(qos: .utility).sync {
            do { try store.save(snapshot) } catch {
                Log.storage.error("保存历史失败: \(error.localizedDescription, privacy: .public)")
            }
            if let actionStore {
                do { try actionStore.save(actionSnapshot) } catch {
                    Log.storage.error("保存动作卡片失败: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    private func cleanupImages(for removed: [ClipItem]) {
        for item in removed {
            if let name = item.imageFileName {
                imageStore.delete(fileName: name)
            }
        }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let snapshot = items
        let store = self.store
        let work = DispatchWorkItem {
            do { try store.save(snapshot) } catch {
                Log.storage.error("保存历史失败: \(error.localizedDescription, privacy: .public)")
            }
        }
        pendingSave = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    private func scheduleActionSave() {
        guard let actionStore else { return }
        pendingActionSave?.cancel()
        let snapshot = actionCards
        let work = DispatchWorkItem {
            do { try actionStore.save(snapshot) } catch {
                Log.storage.error("保存动作卡片失败: \(error.localizedDescription, privacy: .public)")
            }
        }
        pendingActionSave = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + saveDelay, execute: work)
    }
}

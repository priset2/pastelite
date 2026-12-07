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
    /// 已删除内容指纹：同步时用于阻止其它设备把删掉的条目合并回来
    @Published public private(set) var tombstones: Set<String> = []
    /// 内容发生变化（增删合并）时回调，供同步服务去抖触发
    public var onChange: (() -> Void)?

    private let store: HistoryPersisting
    private let actionStore: ActionCardPersisting?
    private let imageStore: ImageStore
    private let tombstoneStore: TombstoneStore?
    private var policy: HistoryPolicy
    private var pendingSave: DispatchWorkItem?
    private var pendingActionSave: DispatchWorkItem?
    private let saveDelay: TimeInterval

    public init(store: HistoryPersisting, actionStore: ActionCardPersisting? = nil,
                tombstoneStore: TombstoneStore? = nil,
                imageStore: ImageStore, limit: Int, saveDelay: TimeInterval = 0.8) {
        self.store = store
        self.actionStore = actionStore
        self.tombstoneStore = tombstoneStore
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
        if let tombstoneStore {
            tombstones = (try? tombstoneStore.load()) ?? []
            items.removeAll { tombstones.contains($0.fingerprint) }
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
        tombstones.remove(item.fingerprint)   // 重新复制已删除内容 → 视为恢复
        let before = items
        items = policy.insert(item, into: items)
        let removed = before.filter { old in !items.contains(where: { $0.id == old.id }) && old.id != item.id }
        cleanupImages(for: removed)
        scheduleSave()
        onChange?()
    }

    /// 通用局部更新（OCR、Secret、片段标记等），只保存一次
    public func update(_ itemID: UUID, _ mutate: (inout ClipItem) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        var item = items[index]
        mutate(&item)
        guard item != items[index] else { return }
        items[index] = item
        scheduleSave()
        onChange?()
    }

    /// 写入图片 OCR 文本（空结果也记录，避免反复识别）
    public func setOCRText(_ text: String, for itemID: UUID) {
        let trimmed = String(text.prefix(4000)).trimmingCharacters(in: .whitespacesAndNewlines)
        update(itemID) { $0.ocrText = trimmed }
    }

    /// 编辑文本内容（只改正文，类型/分类/置顶保持）
    public func updateText(_ itemID: UUID, text: String) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        guard items[index].text != text else { return }
        items[index].text = text
        if items[index].kind == .link {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            items[index].urlString = URL(string: trimmed) == nil ? items[index].urlString : trimmed
        }
        scheduleSave()
        onChange?()
    }

    /// 用编辑后的 PNG 替换图片：写新文件、删旧文件，返回更新后的条目
    @discardableResult
    public func replaceImage(_ itemID: UUID, pngData: Data, width: Int, height: Int) throws -> ClipItem? {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return nil }
        let fileName = try imageStore.save(pngData)
        let old = items[index].imageFileName
        items[index].imageFileName = fileName
        items[index].imageWidth = width
        items[index].imageHeight = height
        if let old, old != fileName { imageStore.delete(fileName: old) }
        scheduleSave()
        onChange?()
        return items[index]
    }

    /// 设置某条内容的分类（多选）
    public func setCategories(_ ids: [String], for itemID: UUID) {
        setCategories(ids, for: itemID, pinIfNonEmpty: false)
    }

    /// 加入板块时顺手置顶：板块里的卡片不会被历史限额淘汰
    public func setCategories(_ ids: [String], for itemID: UUID, pinIfNonEmpty: Bool) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].categoryIDs = ids.isEmpty ? nil : ids
        if pinIfNonEmpty, !ids.isEmpty { items[index].isPinned = true }
        scheduleSave()
        onChange?()
    }

    public func remove(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        if let name = item.imageFileName { imageStore.delete(fileName: name) }
        if let name = item.pdfFileName { imageStore.delete(fileName: name) }
        if !item.secret { tombstones.insert(item.fingerprint) }
        saveTombstones()
        scheduleSave()
        onChange?()
    }

    /// 合并其它设备同步来的条目，返回新合入的条数
    @discardableResult
    public func mergeSynced(_ remote: [ClipItem], remoteTombstones: Set<String> = []) -> Int {
        let mergedTombstones = tombstones.union(remoteTombstones)
        if mergedTombstones != tombstones {
            tombstones = mergedTombstones
            saveTombstones()
        }
        let result = SyncMerge.merge(local: items, remote: remote, tombstones: tombstones, limit: policy.limit)
        guard result.items != items else { return 0 }
        let removed = items.filter { old in !result.items.contains(where: { $0.id == old.id }) }
        cleanupImages(for: removed)
        items = result.items
        scheduleSave()
        if result.added > 0 { onChange?() }
        return result.added
    }

    public func togglePin(_ item: ClipItem) {
        guard let index = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[index].isPinned.toggle()
        scheduleSave()
    }

    public func removeAll() {
        for item in items { tombstones.insert(item.fingerprint) }
        items.removeAll()
        imageStore.deleteAll()
        saveTombstones()
        scheduleSave()
        onChange?()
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
            // 仍被其它条目（如同步副本）引用的附件不删
            if let name = item.imageFileName, !items.contains(where: { $0.id != item.id && $0.imageFileName == name }) {
                imageStore.delete(fileName: name)
            }
            if let name = item.pdfFileName, !items.contains(where: { $0.id != item.id && $0.pdfFileName == name }) {
                imageStore.delete(fileName: name)
            }
        }
    }

    private func saveTombstones() {
        guard let tombstoneStore else { return }
        let snapshot = tombstones
        DispatchQueue.global(qos: .utility).async {
            do { try tombstoneStore.save(snapshot) } catch {
                Log.storage.error("保存删除记录失败: \(error.localizedDescription, privacy: .public)")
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

import Combine
import Foundation
import PasteCore

/// 运行时历史状态：维护内容卡片与动作卡片、应用策略、去抖保存。
@MainActor
public final class HistoryRepository: ObservableObject {
    /// 剪贴板内容卡片
    @Published public private(set) var items: [ClipItem] = []
    /// 执行过的动作卡片（如「音量 65%」）
    @Published public private(set) var actionCards: [ActionCard] = []
    /// 墓碑：已删除内容的指纹哈希 → 删除时间。
    /// 用于同步时阻止其它设备把删掉的条目合并回来。只存哈希，不落明文；Secret 卡片不写墓碑。
    @Published public private(set) var tombstoneEntries: [String: Date] = [:]
    /// 供合并与同步使用的墓碑键集合
    public var tombstones: Set<String> { Set(tombstoneEntries.keys) }
    /// 内容发生变化（增删合并）时回调，供同步服务去抖触发
    public var onChange: (() -> Void)?
    /// 去重时一张旧卡片被重新复制的内容取代：通知依赖卡片 id 的地方（粘贴队列）改挂到新卡片
    public var onReplace: ((_ old: ClipItem, _ new: ClipItem) -> Void)?

    private let store: HistoryPersisting
    private let actionStore: ActionCardPersisting?
    private let imageStore: ImageStore
    private let tombstoneStore: TombstoneStore?
    private var policy: HistoryPolicy
    private var pendingSave: DispatchWorkItem?
    private var pendingActionSave: DispatchWorkItem?
    private let saveDelay: TimeInterval
    /// 历史、动作卡片、墓碑都写在这条串行队列上：去抖保存和 flush 不会交错，
    /// 退出时最后落盘的一定是最新内容
    private let saveQueue = DispatchQueue(label: "com.pastelite.history-save", qos: .utility)
    private let historySnapshot = SnapshotBox<ClipItem>()
    private let actionSnapshot = SnapshotBox<ActionCard>()

    public init(store: HistoryPersisting, actionStore: ActionCardPersisting? = nil,
                tombstoneStore: TombstoneStore? = nil,
                imageStore: ImageStore, limit: Int, retentionDays: Int = 0, saveDelay: TimeInterval = 0.8) {
        self.store = store
        self.actionStore = actionStore
        self.tombstoneStore = tombstoneStore
        self.imageStore = imageStore
        self.policy = HistoryPolicy(limit: limit, retentionDays: retentionDays)
        self.saveDelay = saveDelay
    }

    public func load() {
        do {
            items = try store.load()
        } catch {
            Log.storage.error("加载历史失败: \(error.localizedDescription, privacy: .public)")
        }
        if let tombstoneStore {
            if let stored = try? tombstoneStore.load() {
                for entry in stored { tombstoneEntries[entry.key] = entry.deletedAt }
            }
            pruneTombstones()
            items.removeAll { tombstoneEntries[$0.tombstoneKey] != nil }
        }
        items = policy.trim(items)
        // 孤儿附件只在历史非空时清理。历史为空但附件还在，多半是 history.json 损坏后被备份成了空列表；
        // 这时保留附件，用户还能从 .corrupt 备份里把内容找回来。
        // 引用集合必须同时包含图片和 PDF——两类附件放在同一个目录，漏掉任何一类都会在启动时被删光。
        guard !items.isEmpty else { return }
        let referenced = Set(items.compactMap(\.imageFileName) + items.compactMap(\.pdfFileName))
        imageStore.purgeOrphans(referenced: referenced)
    }

    // MARK: - 内容卡片

    public func setLimit(_ limit: Int) {
        guard limit != policy.limit else { return }
        policy = HistoryPolicy(limit: limit, retentionDays: policy.retentionDays)
        applyPolicy()
    }

    /// 按天数保留；0 表示不限。置顶的卡片不受影响。
    public func setRetention(days: Int) {
        let days = max(0, days)
        guard days != policy.retentionDays else { return }
        policy = HistoryPolicy(limit: policy.limit, retentionDays: days)
        applyPolicy()
    }

    /// 清掉超过保留时长的卡片。应用常驻时定期调用，不必等重启。
    public func purgeExpired() { applyPolicy() }

    private func applyPolicy(now: Date = Date()) {
        let trimmed = policy.trim(items, now: now)
        guard trimmed.count != items.count else { return }
        let removed = Self.removed(from: items, to: trimmed)
        items = trimmed
        cleanupImages(for: removed)
        scheduleSave()
        onChange?()
    }

    /// 加入一张卡片。返回最终存下的那张——内容与已有卡片相同时，它是合并了旧卡片标记的新条目。
    @discardableResult
    public func add(_ item: ClipItem) -> ClipItem {
        // 重新复制已删除内容 → 视为恢复。墓碑要立刻落盘，否则重启后这张卡片又会被墓碑删掉
        if tombstoneEntries.removeValue(forKey: item.tombstoneKey) != nil { saveTombstones() }
        let before = items
        items = policy.insert(item, into: items)
        guard let stored = items.first else { return item }
        let removed = Self.removed(from: before, to: items)
        cleanupImages(for: removed)
        for old in removed where old.hasSameContent(as: stored) { onReplace?(old, stored) }
        scheduleSave()
        onChange?()
        return stored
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
        addTombstones(for: [item])
        scheduleSave()
        onChange?()
    }

    /// 合并其它设备同步来的条目，返回新合入的条数
    @discardableResult
    public func mergeSynced(_ remote: [ClipItem], remoteTombstones: Set<String> = []) -> Int {
        var learned = false
        for key in remoteTombstones where tombstoneEntries[TombstoneKey.compute(key)] == nil {
            // 旧版本设备同步过来的还是明文指纹，收到即转成哈希
            tombstoneEntries[TombstoneKey.compute(key)] = Date()
            learned = true
        }
        if learned { pruneTombstones(); saveTombstones() }
        let result = SyncMerge.merge(local: items, remote: remote, tombstones: tombstones,
                                     limit: policy.limit, cutoff: policy.retentionCutoff())
        guard result.items != items else { return 0 }
        let removed = Self.removed(from: items, to: result.items)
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
        addTombstones(for: items)
        items.removeAll()
        imageStore.deleteAll()
        scheduleSave()
        onChange?()
    }

    // MARK: - 墓碑

    /// 给删掉的卡片记墓碑。Secret 卡片不参与同步，不需要墓碑，
    /// 更不能让它的内容（哪怕只是指纹）进入任何会落盘、会上云的文件。
    private func addTombstones(for removed: [ClipItem]) {
        let now = Date()
        for item in removed where !item.secret { tombstoneEntries[item.tombstoneKey] = now }
        pruneTombstones(now: now)
        saveTombstones()
    }

    /// 墓碑只保留一段时间（足够所有设备同步到这次删除），且有上限，超出后先丢最旧的
    func pruneTombstones(now: Date = Date()) {
        var kept = tombstoneEntries.filter { now.timeIntervalSince($0.value) < Tombstone.lifetime }
        if kept.count > Tombstone.capacity {
            let newest = kept.sorted { $0.value > $1.value }.prefix(Tombstone.capacity)
            kept = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        guard kept.count != tombstoneEntries.count else { return }
        tombstoneEntries = kept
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

    /// 立即写盘（退出前调用）。排队中的去抖保存作废，由这次写入负责
    public func flush() {
        pendingSave?.cancel(); pendingSave = nil
        pendingActionSave?.cancel(); pendingActionSave = nil
        historySnapshot.set(items)
        actionSnapshot.set(actionCards)
        let store = self.store
        let actionStore = self.actionStore
        let history = historySnapshot
        let actions = actionSnapshot
        saveQueue.sync {
            do { try store.save(history.get()) } catch {
                Log.storage.error("保存历史失败: \(error.localizedDescription, privacy: .public)")
            }
            if let actionStore {
                do { try actionStore.save(actions.get()) } catch {
                    Log.storage.error("保存动作卡片失败: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    /// `old` 里有、`new` 里没有的卡片：被淘汰、删掉或被同内容新卡片取代的那些。
    /// 先把新列表的 id 放进集合再求差，整段历史各走一遍即可。
    /// （之前是逐张在新列表里线性查找，历史攒到一两千张时每复制一次都要做上百万次比较。）
    nonisolated static func removed(from old: [ClipItem], to new: [ClipItem]) -> [ClipItem] {
        let kept = Set(new.map(\.id))
        return old.filter { !kept.contains($0.id) }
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
        let snapshot = tombstoneEntries.map { Tombstone(key: $0.key, deletedAt: $0.value) }
        saveQueue.async {
            do { try tombstoneStore.save(snapshot) } catch {
                Log.storage.error("保存删除记录失败: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// 去抖保存。闭包里不直接捕获数组：每次只替换快照盒子里的引用，
    /// 排队中的旧快照立刻释放——连续快速写入（导入、agent 批量创建）时不会同时攒着几百份完整历史
    private func scheduleSave() {
        pendingSave?.cancel()
        historySnapshot.set(items)
        let store = self.store
        let snapshot = historySnapshot
        let work = DispatchWorkItem {
            do { try store.save(snapshot.get()) } catch {
                Log.storage.error("保存历史失败: \(error.localizedDescription, privacy: .public)")
            }
        }
        pendingSave = work
        saveQueue.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    private func scheduleActionSave() {
        guard let actionStore else { return }
        pendingActionSave?.cancel()
        actionSnapshot.set(actionCards)
        let snapshot = actionSnapshot
        let work = DispatchWorkItem {
            do { try actionStore.save(snapshot.get()) } catch {
                Log.storage.error("保存动作卡片失败: \(error.localizedDescription, privacy: .public)")
            }
        }
        pendingActionSave = work
        saveQueue.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }
}

/// 给后台写盘用的最新快照。去抖期间反复更新，写盘那一刻取到的总是最后一份
private final class SnapshotBox<Item>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Item] = []

    func set(_ items: [Item]) {
        lock.lock()
        self.items = items
        lock.unlock()
    }

    func get() -> [Item] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

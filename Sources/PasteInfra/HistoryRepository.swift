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
    /// 废纸篓：删掉的卡片在本机保留 30 天，期间可以恢复。不参与同步；Secret 卡片不进废纸篓
    @Published public private(set) var trash: [TrashEntry] = []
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
    private var pendingTrashSave: DispatchWorkItem?
    private let saveDelay: TimeInterval
    /// 历史、动作卡片、墓碑都写在这条串行队列上：去抖保存和 flush 不会交错，
    /// 退出时最后落盘的一定是最新内容
    private let saveQueue = DispatchQueue(label: "com.pastelite.history-save", qos: .utility)
    private let historySnapshot = SnapshotBox<ClipItem>()
    private let actionSnapshot = SnapshotBox<ActionCard>()
    private let trashStore: JSONFileStore<TrashEntry>?
    private let trashSnapshot = SnapshotBox<TrashEntry>()
    /// PasteLite 自己生成的文件（「粘贴为文件」、没见过的种类存下来的）；卡片彻底删掉时一并删
    private let managedFiles: ManagedFiles?

    /// - Parameter trashStore: 废纸篓落盘位置；传 nil 表示只在内存里留着（测试用）
    public init(store: HistoryPersisting, actionStore: ActionCardPersisting? = nil,
                tombstoneStore: TombstoneStore? = nil, trashStore: JSONFileStore<TrashEntry>? = nil,
                imageStore: ImageStore, limit: Int, retentionDays: Int = 0, saveDelay: TimeInterval = 0.8,
                managedFiles: ManagedFiles? = nil) {
        self.managedFiles = managedFiles
        self.store = store
        self.actionStore = actionStore
        self.tombstoneStore = tombstoneStore
        self.trashStore = trashStore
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
        // 废纸篓按删除时间从新到旧排：上限裁剪丢的是末尾，顺序得先有保证
        if let trashStore, let stored = try? trashStore.load() { trash = stored.sorted { $0.deletedAt > $1.deletedAt } }
        if let tombstoneStore {
            if let stored = try? tombstoneStore.load() {
                for entry in stored { tombstoneEntries[entry.key] = entry.deletedAt }
            }
            pruneTombstones()
            items.removeAll { tombstoneEntries[$0.tombstoneKey] != nil }
        }
        items = policy.trim(items)
        purgeExpiredTrash()
        trimTrash()
        // 孤儿附件只在历史非空时清理。历史为空但附件还在，多半是 history.json 损坏后被备份成了空列表；
        // 这时保留附件，用户还能从 .corrupt 备份里把内容找回来。
        // 引用集合必须同时包含图片和 PDF——两类附件放在同一个目录，漏掉任何一类都会在启动时被删光。
        // 废纸篓里的卡片还可能被恢复，它们引用的附件同样不能删。
        let retained = items + trash.map(\.item)
        guard !retained.isEmpty else { return }
        let referenced = Set(retained.compactMap(\.imageFileName) + retained.compactMap(\.pdfFileName))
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

    /// 清掉超过保留时长的卡片和过期的废纸篓条目。应用常驻时定期调用，不必等重启。
    public func purgeExpired() {
        applyPolicy()
        purgeExpiredTrash()
    }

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

    /// 同一次复制分几步写进剪贴板：用后一步读到的完整内容替换刚才那张（例如先只有纯文本，随后才有富文本）。
    /// id、复制时间和已有的标记沿用旧条目——粘贴队列、悬浮卡片这些认 id 的地方不用跟着改。
    /// 只管文字类的卡片；图片、PDF 没有「后半截」一说
    public func replaceContent(of itemID: UUID, with replacement: ClipItem) {
        guard [.text, .link, .richText].contains(replacement.kind),
              let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        var item = items[index]
        item.kind = replacement.kind
        item.text = replacement.text
        item.urlString = replacement.urlString
        item.richTextData = replacement.richTextData
        item.htmlData = replacement.htmlData
        item.sourceBundleID = replacement.sourceBundleID
        item.sourceName = replacement.sourceName
        guard item != items[index] else { return }
        // 和 add 一样：重新复制到已删除的内容等于恢复，撤掉它的删除记录
        if tombstoneEntries.removeValue(forKey: item.tombstoneKey) != nil { saveTombstones() }
        items[index] = item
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

    /// 删除：卡片进废纸篓（30 天内可恢复），附件先留着；Secret 卡片直接删干净
    public func remove(_ item: ClipItem) {
        items.removeAll { $0.id == item.id }
        addTombstones(for: [item])
        if item.secret {
            deleteAttachments(of: item)
        } else {
            trash.insert(TrashEntry(item: item), at: 0)
            trimTrash()
        }
        scheduleSave()
        scheduleTrashSave()
        onChange?()
    }

    /// 记一次粘贴：用于「常用」排序。不触发 onChange——粘贴次数不值得为此同步一轮
    public func markUsed(_ itemID: UUID, now: Date = Date()) {
        guard let index = items.firstIndex(where: { $0.id == itemID }) else { return }
        items[index].useCount = (items[index].useCount ?? 0) + 1
        items[index].lastUsedAt = now
        scheduleSave()
    }

    /// 清空历史：所有卡片进废纸篓，手滑了还能找回；Secret 卡片直接删干净
    public func removeAll() {
        let removed = items
        addTombstones(for: removed)
        items.removeAll()
        trash = removed.filter { !$0.secret }.map { TrashEntry(item: $0) } + trash
        trimTrash()
        for item in removed where item.secret { deleteAttachments(of: item) }
        scheduleSave()
        scheduleTrashSave()
        onChange?()
    }

    // MARK: - 废纸篓

    /// 从废纸篓恢复：回到历史最前面，并撤掉它的删除记录。
    /// 恢复只在本机生效——已经同步到这次删除的其它设备，要等删除记录过期后才会重新接受这张卡片
    public func restore(fromTrash itemID: UUID) {
        guard let index = trash.firstIndex(where: { $0.id == itemID }) else { return }
        let entry = trash.remove(at: index)
        _ = add(entry.item)
        scheduleTrashSave()
    }

    public func deletePermanently(fromTrash itemID: UUID) {
        guard let index = trash.firstIndex(where: { $0.id == itemID }) else { return }
        let entry = trash.remove(at: index)
        deleteAttachments(of: entry.item)
        scheduleTrashSave()
    }

    public func emptyTrash() {
        let removed = trash
        trash.removeAll()
        for entry in removed { deleteAttachments(of: entry.item) }
        scheduleTrashSave()
    }

    private func purgeExpiredTrash(now: Date = Date()) {
        let expired = trash.filter { $0.isExpired(now: now) }
        guard !expired.isEmpty else { return }
        trash.removeAll { $0.isExpired(now: now) }
        for entry in expired { deleteAttachments(of: entry.item) }
        scheduleTrashSave()
    }

    /// 废纸篓有上限：超了先丢最早删掉的
    private func trimTrash() {
        guard trash.count > TrashEntry.capacity else { return }
        let dropped = Array(trash[TrashEntry.capacity...])
        trash = Array(trash.prefix(TrashEntry.capacity))
        for entry in dropped { deleteAttachments(of: entry.item) }
        scheduleTrashSave()
    }

    /// 删掉卡片引用的附件文件。仍被别的卡片（包括废纸篓里的）引用的除外
    private func deleteAttachments(of item: ClipItem) {
        let others = items + trash.map(\.item)
        if let name = item.imageFileName, !others.contains(where: { $0.id != item.id && $0.imageFileName == name }) {
            imageStore.delete(fileName: name)
        }
        if let name = item.pdfFileName, !others.contains(where: { $0.id != item.id && $0.pdfFileName == name }) {
            imageStore.delete(fileName: name)
        }
        deleteManagedFiles(of: item, others: others)
    }

    /// 删掉卡片指向的、PasteLite 自己生成的文件。只动自己目录里的；从访达复制来的文件永远不碰
    private func deleteManagedFiles(of item: ClipItem, others: [ClipItem]) {
        managedFiles?.delete(item.filePaths) { path in
            others.contains { $0.id != item.id && $0.filePaths.contains(path) }
        }
    }

    /// 启动时和之后每天一次：清掉两个目录里没有任何卡片引用、也不是刚写出来的文件
    @discardableResult
    public func purgeUnreferencedFiles(now: Date = Date()) -> Int {
        guard let managedFiles else { return 0 }
        var referenced = Set<String>()
        for item in items + trash.map(\.item) {
            for path in item.filePaths { referenced.insert(URL(fileURLWithPath: path).standardizedFileURL.path) }
        }
        return managedFiles.purgeUnreferenced(referenced: referenced, now: now)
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
        pendingTrashSave?.cancel(); pendingTrashSave = nil
        historySnapshot.set(items)
        actionSnapshot.set(actionCards)
        trashSnapshot.set(trash)
        let store = self.store
        let actionStore = self.actionStore
        let trashStore = self.trashStore
        let history = historySnapshot
        let actions = actionSnapshot
        let trash = trashSnapshot
        saveQueue.sync {
            do { try store.save(history.get()) } catch {
                Log.storage.error("保存历史失败: \(error.localizedDescription, privacy: .public)")
            }
            if let actionStore {
                do { try actionStore.save(actions.get()) } catch {
                    Log.storage.error("保存动作卡片失败: \(error.localizedDescription, privacy: .public)")
                }
            }
            if let trashStore {
                do { try trashStore.save(trash.get()) } catch {
                    Log.storage.error("保存废纸篓失败: \(error.localizedDescription, privacy: .public)")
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
        // 仍被其它条目（如同步副本）引用的附件不删
        for item in removed {
            if let name = item.imageFileName, !items.contains(where: { $0.id != item.id && $0.imageFileName == name }),
               !trash.contains(where: { $0.item.id != item.id && $0.item.imageFileName == name }) {
                imageStore.delete(fileName: name)
            }
            if let name = item.pdfFileName, !items.contains(where: { $0.id != item.id && $0.pdfFileName == name }),
               !trash.contains(where: { $0.item.id != item.id && $0.item.pdfFileName == name }) {
                imageStore.delete(fileName: name)
            }
            // 被限额、保留时长、同步淘汰出历史的卡片不进废纸篓，是彻底没了：文件一并删
            deleteManagedFiles(of: item, others: items + trash.map(\.item))
        }
    }

    private func scheduleTrashSave() {
        guard let trashStore else { return }
        pendingTrashSave?.cancel()
        trashSnapshot.set(trash)
        let snapshot = trashSnapshot
        let work = DispatchWorkItem {
            do { try trashStore.save(snapshot.get()) } catch {
                Log.storage.error("保存废纸篓失败: \(error.localizedDescription, privacy: .public)")
            }
        }
        pendingTrashSave = work
        saveQueue.asyncAfter(deadline: .now() + saveDelay, execute: work)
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

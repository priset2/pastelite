import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra

private func makeTrashDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteTrash-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makeTrashPNGData() -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 8, pixelsHigh: 6,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    return rep.representation(using: .png, properties: [:])!
}

@MainActor
@Suite("废纸篓与粘贴计数") struct TrashRepositoryTests {
    private struct Fixture {
        let dir: URL
        let images: ImageStore
        let store: JSONHistoryStore
        let tombstones: TombstoneStore
        let trash: JSONFileStore<TrashEntry>
        let repo: HistoryRepository

        /// 模拟重启：沿用同一批落盘位置重新建仓库
        @MainActor
        func relaunched() -> HistoryRepository {
            HistoryRepository(store: store, tombstoneStore: tombstones, trashStore: trash,
                              imageStore: images, limit: 50)
        }
    }

    private func makeFixture() -> Fixture {
        let dir = makeTrashDir()
        let images = ImageStore(directory: dir.appendingPathComponent("Images"))
        let store = JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher())
        let tombstones = TombstoneStore(directory: dir)
        let trash = JSONFileStore<TrashEntry>(fileURL: dir.appendingPathComponent("trash.json"))
        let repo = HistoryRepository(store: store, tombstoneStore: tombstones, trashStore: trash,
                                     imageStore: images, limit: 50)
        return Fixture(dir: dir, images: images, store: store, tombstones: tombstones, trash: trash, repo: repo)
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    @Test("删除的卡片进废纸篓：附件先留着，恢复后原样回来") func removeAndRestore() throws {
        let f = makeFixture()
        let name = try f.images.save(makeTrashPNGData())
        let item = f.repo.add(ClipItem(kind: .image, imageFileName: name, imageWidth: 8, imageHeight: 6))

        f.repo.remove(item)
        #expect(f.repo.items.isEmpty)
        #expect(f.repo.trash.map(\.id) == [item.id])
        // 删除记录同步给其它设备，恢复时再撤掉
        #expect(f.repo.tombstones.contains(item.tombstoneKey))
        #expect(exists(f.images.url(for: name)))

        f.repo.restore(fromTrash: item.id)
        #expect(f.repo.items.map(\.id) == [item.id])
        #expect(f.repo.trash.isEmpty)
        #expect(!f.repo.tombstones.contains(item.tombstoneKey))

        // 重启后：卡片还在，废纸篓是空的，删除记录也没有了
        // （删除记录的落盘和 flush 走同一个串行队列，flush 返回时它已经写完）
        f.repo.flush()
        let storedTrash = try f.trash.load()
        #expect(storedTrash.isEmpty)
        let relaunched = f.relaunched()
        relaunched.load()
        #expect(relaunched.items.map(\.id) == [item.id])
        #expect(relaunched.trash.isEmpty)
        #expect(!relaunched.tombstones.contains(item.tombstoneKey))
        #expect(exists(f.images.url(for: name)))
    }

    @Test("重启后废纸篓还在，里面的卡片还能恢复，附件不会被当成孤儿清掉") func trashSurvivesRelaunch() throws {
        let f = makeFixture()
        let name = try f.images.save(makeTrashPNGData())
        let item = f.repo.add(ClipItem(kind: .image, imageFileName: name))
        f.repo.remove(item)
        f.repo.flush()

        let relaunched = f.relaunched()
        relaunched.load()
        #expect(relaunched.items.isEmpty)
        #expect(relaunched.trash.map(\.id) == [item.id])
        #expect(relaunched.tombstones.contains(item.tombstoneKey))
        #expect(exists(f.images.url(for: name)))

        relaunched.restore(fromTrash: item.id)
        #expect(relaunched.items.map(\.id) == [item.id])
        #expect(!relaunched.tombstones.contains(item.tombstoneKey))
    }

    @Test("Secret 卡片删除就是彻底删除：不进废纸篓，也不留删除记录") func secretNotTrashed() {
        let f = makeFixture()
        let secret = f.repo.add(ClipItem(kind: .text, text: "hunter2", isSecret: true))
        f.repo.remove(secret)
        #expect(f.repo.items.isEmpty)
        #expect(f.repo.trash.isEmpty)
        #expect(f.repo.tombstones.isEmpty)
    }

    @Test("彻底删除才清掉附件") func permanentDeleteRemovesAttachment() throws {
        let f = makeFixture()
        let name = try f.images.save(makeTrashPNGData())
        let item = f.repo.add(ClipItem(kind: .image, imageFileName: name))
        f.repo.remove(item)
        #expect(exists(f.images.url(for: name)))

        f.repo.deletePermanently(fromTrash: item.id)
        #expect(f.repo.trash.isEmpty)
        #expect(!exists(f.images.url(for: name)))
    }

    @Test("废纸篓里超过 30 天的条目在启动时清掉，附件一并删除") func expiredPurgedOnLoad() throws {
        let f = makeFixture()
        let name = try f.images.save(makeTrashPNGData())
        let stale = TrashEntry(item: ClipItem(kind: .image, imageFileName: name),
                               deletedAt: Date().addingTimeInterval(-TrashEntry.lifetime - 60))
        let fresh = TrashEntry(item: ClipItem(kind: .text, text: "recent"),
                               deletedAt: Date().addingTimeInterval(-60))
        try f.trash.save([stale, fresh])

        let relaunched = f.relaunched()
        relaunched.load()
        #expect(relaunched.trash.map(\.id) == [fresh.id])
        #expect(!exists(f.images.url(for: name)))
        // 清理结果也写回了废纸篓文件
        relaunched.flush()
        let stored = try f.trash.load()
        #expect(stored.map(\.id) == [fresh.id])
    }

    @Test("常驻期间定期清理也会删掉过期的废纸篓条目") func purgeExpiredWhileRunning() throws {
        let f = makeFixture()
        let name = try f.images.save(makeTrashPNGData())
        try f.trash.save([TrashEntry(item: ClipItem(kind: .image, imageFileName: name),
                                     deletedAt: Date().addingTimeInterval(-TrashEntry.lifetime - 60))])
        f.repo.load()
        f.repo.purgeExpired()
        #expect(f.repo.trash.isEmpty)
        #expect(!exists(f.images.url(for: name)))
    }

    @Test("清空历史 = 全部进废纸篓；清空废纸篓才真正删附件") func removeAllThenEmptyTrash() throws {
        let f = makeFixture()
        let name = try f.images.save(makeTrashPNGData())
        let image = f.repo.add(ClipItem(kind: .image, imageFileName: name))
        let text = f.repo.add(ClipItem(kind: .text, text: "a"))
        let secret = f.repo.add(ClipItem(kind: .text, text: "hunter2", isSecret: true))

        f.repo.removeAll()
        #expect(f.repo.items.isEmpty)
        let expected: Set<UUID> = [image.id, text.id]
        #expect(Set(f.repo.trash.map(\.id)) == expected)
        #expect(exists(f.images.url(for: name)))
        // Secret 卡片不留删除记录：它的内容指纹不该出现在同步数据里
        #expect(!f.repo.tombstones.contains(secret.tombstoneKey))

        f.repo.emptyTrash()
        #expect(f.repo.trash.isEmpty)
        #expect(!exists(f.images.url(for: name)))
    }

    @Test("废纸篓有上限：超了先丢最早删掉的，启动时也会裁剪") func capacityTrimsOldest() throws {
        let f = makeFixture()
        let over = TrashEntry.capacity + 2
        let now = Date()
        var entries: [TrashEntry] = []
        for index in 0..<over {
            entries.append(TrashEntry(item: ClipItem(kind: .text, text: "entry-\(index)"),
                                      deletedAt: now.addingTimeInterval(TimeInterval(index - over))))
        }
        // 故意倒着写进文件：加载时按删除时间重新排序，裁剪丢的才是真正最早的那几张
        try f.trash.save(entries.reversed())
        let relaunched = f.relaunched()
        relaunched.load()
        #expect(relaunched.trash.count == TrashEntry.capacity)
        #expect(relaunched.trash.first?.item.text == "entry-\(over - 1)")
        #expect(!relaunched.trash.contains { $0.item.text == "entry-0" })
        #expect(!relaunched.trash.contains { $0.item.text == "entry-1" })
        #expect(relaunched.trash.contains { $0.item.text == "entry-2" })

        // 再删一张，最早的一张被挤出去
        let extra = relaunched.add(ClipItem(kind: .text, text: "extra"))
        relaunched.remove(extra)
        #expect(relaunched.trash.count == TrashEntry.capacity)
        #expect(relaunched.trash.first?.item.id == extra.id)
        #expect(!relaunched.trash.contains { $0.item.text == "entry-2" })

        // 裁剪结果写回了废纸篓文件
        relaunched.flush()
        let stored = try f.trash.load()
        #expect(stored.count == TrashEntry.capacity)
        #expect(stored.first?.item.id == extra.id)
    }

    @Test("废纸篓没配置落盘位置时只在内存里工作") func inMemoryTrash() {
        let dir = makeTrashDir()
        let images = ImageStore(directory: dir.appendingPathComponent("Images"))
        let repo = HistoryRepository(store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
                                     imageStore: images, limit: 50)
        let item = repo.add(ClipItem(kind: .text, text: "a"))
        repo.remove(item)
        #expect(repo.trash.map(\.id) == [item.id])
        repo.restore(fromTrash: item.id)
        #expect(repo.items.map(\.id) == [item.id])
        #expect(repo.trash.isEmpty)
        repo.flush()
    }

    @Test("记一次粘贴：次数加一，并记下时间；不触发 onChange") func markUsed() {
        let f = makeFixture()
        let item = f.repo.add(ClipItem(kind: .text, text: "a"))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var changes = 0
        f.repo.onChange = { changes += 1 }

        f.repo.markUsed(item.id, now: now)
        f.repo.markUsed(item.id, now: now.addingTimeInterval(5))
        #expect(f.repo.items.first?.timesUsed == 2)
        #expect(f.repo.items.first?.lastUsedAt == now.addingTimeInterval(5))
        // 粘贴次数不值得为此触发一轮同步
        #expect(changes == 0)
        // 不认识的 id 不做事
        f.repo.markUsed(UUID(), now: now)
        #expect(f.repo.items.first?.timesUsed == 2)
    }

    @Test("别的剪贴板工具标成「自动生成」的内容不记录") func autoGeneratedIgnored() {
        // 只用具名剪贴板，绝不碰系统剪贴板
        let board = NSPasteboard(name: NSPasteboard.Name("pastelite.tests.autogenerated.\(UUID().uuidString)"))
        board.clearContents()
        board.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")], owner: nil)
        board.setString("generated", forType: .string)
        #expect(ClipboardReader.isIgnored(board))

        let normal = NSPasteboard(name: NSPasteboard.Name("pastelite.tests.normal.\(UUID().uuidString)"))
        normal.clearContents()
        normal.setString("typed by hand", forType: .string)
        #expect(!ClipboardReader.isIgnored(normal))
    }
}

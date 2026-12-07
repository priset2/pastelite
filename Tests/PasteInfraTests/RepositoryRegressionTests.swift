import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra

private func makeDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteRegression-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makePNGData(width: Int = 8, height: Int = 6) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    return rep.representation(using: .png, properties: [:])!
}

/// 等异步落盘（墓碑走全局队列）写完
private func settle() async throws {
    try await Task.sleep(nanoseconds: 400_000_000)
}

// MARK: - 历史仓库

@MainActor
@Suite("历史仓库：启动、去重、墓碑、保留时长") struct RepositoryRegressionTests {
    private struct Fixture {
        let dir: URL
        let images: ImageStore
        let store: JSONHistoryStore
        let tombstones: TombstoneStore
        let repo: HistoryRepository
        var tombstoneFile: URL { dir.appendingPathComponent("tombstones.json") }

        @MainActor
        func relaunched(limit: Int = 50, retentionDays: Int = 0) -> HistoryRepository {
            HistoryRepository(store: store, tombstoneStore: tombstones, imageStore: images,
                              limit: limit, retentionDays: retentionDays)
        }
    }

    private func makeFixture(limit: Int = 50, retentionDays: Int = 0) -> Fixture {
        let dir = makeDir()
        let images = ImageStore(directory: dir.appendingPathComponent("Images"))
        let store = JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher())
        let tombstones = TombstoneStore(directory: dir)
        let repo = HistoryRepository(store: store, tombstoneStore: tombstones, imageStore: images,
                                     limit: limit, retentionDays: retentionDays)
        return Fixture(dir: dir, images: images, store: store, tombstones: tombstones, repo: repo)
    }

    @Test("启动清理附件时不会误删 PDF") func pdfSurvivesLaunch() throws {
        let f = makeFixture()
        let pdfName = try f.images.save(Data("%PDF-1.4 fake".utf8), ext: "pdf")
        let imageName = try f.images.save(makePNGData())
        try f.store.save([ClipItem(kind: .pdf, pdfFileName: pdfName, pdfPageCount: 1),
                          ClipItem(kind: .image, imageFileName: imageName)])
        let relaunched = f.relaunched()
        relaunched.load()
        #expect(FileManager.default.fileExists(atPath: f.images.url(for: pdfName).path))
        #expect(FileManager.default.fileExists(atPath: f.images.url(for: imageName).path))
        #expect(relaunched.items.map(\.kind) == [.pdf, .image])
    }

    @Test("历史文件损坏变成空列表时，不清空附件目录") func emptyHistoryKeepsAttachments() throws {
        let f = makeFixture()
        let name = try f.images.save(makePNGData())
        try Data("{broken".utf8).write(to: f.store.fileURL)
        f.repo.load()
        #expect(f.repo.items.isEmpty)
        #expect(FileManager.default.fileExists(atPath: f.images.url(for: name).path))
    }

    @Test("重新复制 Secret / 置顶 / 板块 / 片段卡片后标记都在，粘贴队列跟着改挂") func dedupeKeepsMarks() {
        let f = makeFixture()
        let old = f.repo.add(ClipItem(kind: .text, text: "工资条密码", categoryIDs: ["money"], isSecret: true, isSnippet: true))
        f.repo.togglePin(old)
        var replaced: (old: UUID, new: UUID)?
        f.repo.onReplace = { replaced = ($0.id, $1.id) }

        let stored = f.repo.add(ClipItem(kind: .text, text: "工资条密码", sourceName: "新来源"))

        #expect(f.repo.items.count == 1)
        #expect(f.repo.items[0].id == stored.id)
        #expect(stored.secret && stored.isPinned && stored.snippet)
        #expect(stored.categoryList == ["money"])
        #expect(stored.sourceName == "新来源")
        #expect(replaced?.old == old.id)
        #expect(replaced?.new == stored.id)
    }

    @Test("内容不同的卡片不会触发改挂") func noRelinkForDifferentContent() {
        let f = makeFixture()
        var replaced = 0
        f.repo.onReplace = { _, _ in replaced += 1 }
        f.repo.add(ClipItem(kind: .text, text: "a"))
        f.repo.add(ClipItem(kind: .text, text: "b"))
        #expect(replaced == 0)
    }

    @Test("删掉又重新复制的内容，重启后不会被墓碑再删一次") func readdedSurvivesRestart() async throws {
        let f = makeFixture()
        let first = f.repo.add(ClipItem(kind: .text, text: "x"))
        f.repo.remove(first)
        #expect(f.repo.tombstones.count == 1)
        f.repo.add(ClipItem(kind: .text, text: "x"))
        #expect(f.repo.tombstones.isEmpty)

        f.repo.flush()
        try await settle()
        let relaunched = f.relaunched()
        relaunched.load()
        #expect(relaunched.items.map(\.text) == ["x"])
    }

    @Test("墓碑文件里没有原文；Secret 卡片不写墓碑") func tombstonesHoldNoPlaintext() async throws {
        let f = makeFixture()
        let plain = f.repo.add(ClipItem(kind: .text, text: "被删除的明文内容"))
        let secret = f.repo.add(ClipItem(kind: .text, text: "机密内容不能留下痕迹", isSecret: true))
        f.repo.remove(plain)
        f.repo.remove(secret)
        #expect(f.repo.items.isEmpty)
        #expect(f.repo.tombstones.count == 1)

        f.repo.flush()
        try await settle()
        let raw = try String(contentsOf: f.tombstoneFile, encoding: .utf8)
        #expect(!raw.contains("被删除的明文内容"))
        #expect(!raw.contains("机密内容"))
        #expect(raw.contains(TombstoneKey.compute("text:被删除的明文内容")))
    }

    @Test("旧版本的明文墓碑读入后转成哈希，下次写回就是新格式") func legacyTombstonesMigrate() async throws {
        let f = makeFixture()
        let legacy = ["text:旧版本的明文", TombstoneKey.compute("text:已经是哈希")]
        try JSONEncoder().encode(legacy).write(to: f.tombstoneFile)
        try f.store.save([ClipItem(kind: .text, text: "旧版本的明文"), ClipItem(kind: .text, text: "其它")])

        f.repo.load()

        #expect(f.repo.items.map(\.text) == ["其它"])
        #expect(f.repo.tombstones == [TombstoneKey.compute("text:旧版本的明文"), TombstoneKey.compute("text:已经是哈希")])
        // 触发一次写回
        f.repo.remove(f.repo.items[0])
        try await settle()
        let raw = try String(contentsOf: f.tombstoneFile, encoding: .utf8)
        #expect(!raw.contains("text:旧版本的明文"))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // 两条旧的 + 刚才删掉的「其它」
        #expect(try decoder.decode([Tombstone].self, from: Data(raw.utf8)).count == 3)
    }

    @Test("墓碑文件损坏时备份并从空开始，历史不受影响") func corruptTombstones() throws {
        let f = makeFixture()
        try Data("[not json".utf8).write(to: f.tombstoneFile)
        try f.store.save([ClipItem(kind: .text, text: "still here")])
        f.repo.load()
        #expect(f.repo.items.map(\.text) == ["still here"])
        #expect(f.repo.tombstones.isEmpty)
    }

    @Test("墓碑过了保留期就清掉，条数有上限") func tombstonesExpireAndCap() {
        let f = makeFixture(limit: 5000)
        // 超过保留期（足够所有设备同步到这次删除）
        f.repo.add(ClipItem(kind: .text, text: "a"))
        f.repo.remove(f.repo.items[0])
        f.repo.pruneTombstones(now: Date().addingTimeInterval(Tombstone.lifetime + 1))
        #expect(f.repo.tombstones.isEmpty)

        for index in 0...(Tombstone.capacity + 1) {
            f.repo.add(ClipItem(kind: .text, text: "批量 \(index)"))
        }
        f.repo.removeAll()
        #expect(f.repo.tombstones.count == Tombstone.capacity)
    }

    @Test("历史接近上限时连续写入依然很快（每加一张只扫一遍历史）") func addingStaysFastWhenFull() {
        let f = makeFixture(limit: 2000)
        for index in 0..<1900 {
            f.repo.add(ClipItem(kind: .text, text: "已有卡片 \(index)"))
        }
        let started = Date()
        for index in 0..<200 {
            f.repo.add(ClipItem(kind: .text, text: "新卡片 \(index)"))
        }
        #expect(f.repo.items.count == 2000)
        // 修复前这里是 O(n²)：同样的 200 次写入要跑好几分钟
        #expect(Date().timeIntervalSince(started) < 15)
    }

    @Test("按天保留：过期卡片被清掉，置顶的留下，不写墓碑") func retentionPurge() {
        let f = makeFixture(retentionDays: 30)
        f.repo.add(ClipItem(createdAt: Date().addingTimeInterval(-40 * 86_400), kind: .text, text: "40 天前"))
        f.repo.add(ClipItem(createdAt: Date().addingTimeInterval(-40 * 86_400), kind: .text, text: "置顶", isPinned: true))
        f.repo.add(ClipItem(kind: .text, text: "今天"))
        #expect(f.repo.items.map(\.text) == ["今天", "置顶"])
        // 清掉的只是「太旧」，不是「删掉」：不能写墓碑，否则别的设备会把这张卡也删了
        #expect(f.repo.tombstones.isEmpty)
    }

    @Test("运行中调短保留时长立即生效") func retentionChangeApplies() {
        let f = makeFixture()
        f.repo.add(ClipItem(createdAt: Date().addingTimeInterval(-10 * 86_400), kind: .text, text: "10 天前"))
        f.repo.setRetention(days: 7)
        #expect(f.repo.items.isEmpty)
        #expect(f.repo.tombstones.isEmpty)
        // 改限额时不丢保留设置
        f.repo.setLimit(10)
        f.repo.add(ClipItem(createdAt: Date().addingTimeInterval(-10 * 86_400), kind: .text, text: "还是 10 天前"))
        #expect(f.repo.items.isEmpty)
    }

    @Test("重启与同步合并都按保留时长过滤") func retentionOnLoadAndSync() throws {
        let f = makeFixture(retentionDays: 7)
        try f.store.save([ClipItem(createdAt: Date().addingTimeInterval(-10 * 86_400), kind: .text, text: "旧卡片"),
                          ClipItem(kind: .text, text: "新卡片")])
        f.repo.load()
        #expect(f.repo.items.map(\.text) == ["新卡片"])
        let added = f.repo.mergeSynced([ClipItem(createdAt: Date().addingTimeInterval(-10 * 86_400), kind: .text, text: "远端旧卡片")])
        #expect(added == 0 && f.repo.tombstones.isEmpty)
    }
}

// MARK: - Secret 落盘

private final class SpyCipher: SecretCiphering, @unchecked Sendable {
    private let inner = AESGCMSecretCipher()
    private let lock = NSLock()
    private var count = 0

    var encryptionCount: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }

    func encrypt(_ plain: Data) throws -> Data {
        lock.lock(); count += 1; lock.unlock()
        return try inner.encrypt(plain)
    }

    func decrypt(_ sealed: Data) throws -> Data {
        try inner.decrypt(sealed)
    }
}

@Suite("Secret 落盘加密") struct SecretStoreTests {
    private func makeStore() throws -> (dir: URL, store: JSONHistoryStore) {
        let dir = makeDir()
        return (dir, JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()))
    }

    @Test("Secret 正文不写进 history.json，重新加载可还原") func encryptedHistory() throws {
        let (dir, store) = try makeStore()
        defer { try? FileManager.default.removeItem(at: dir) }
        let item = ClipItem(kind: .text, text: "银行卡密码 123456", isSecret: true)
        try store.save([item])
        let raw = try String(contentsOf: store.fileURL, encoding: .utf8)
        #expect(!raw.contains("银行卡密码"))
        let loaded = try store.load()
        #expect(loaded.first?.text == "银行卡密码 123456")
        #expect(loaded.first?.secret == true)
        #expect(loaded.first?.secretPayload == nil)
    }

    @Test("普通卡片不碰加密器") func plainItemsSkipCipher() throws {
        let spy = SpyCipher()
        let store = JSONHistoryStore(directory: makeDir(), cipher: spy)
        try store.save([ClipItem(kind: .text, text: "普通卡片"), ClipItem(kind: .color, colorHex: "#FFFFFF")])
        #expect(spy.encryptionCount == 0)
    }

    @Test("解不开的 Secret：保留密文，不会被空内容覆盖，卡片本身还在") func lockedSecretSurvives() throws {
        let dir = makeDir()
        // 主人手里的钥匙（同一个密钥实例，读和写各建一个 store）
        let ownerKey = AESGCMSecretCipher()
        let original = JSONHistoryStore(directory: dir, cipher: ownerKey)
        let secret = ClipItem(kind: .text, text: "换了钥匙串之后解不开", isSecret: true)
        try original.save([secret, ClipItem(kind: .text, text: "普通卡片")])

        // 换一把钥匙的进程读同一个文件
        let stranger = JSONHistoryStore(directory: dir, cipher: SpyCipher())
        let loaded = try stranger.load()
        #expect(loaded.count == 2)
        let locked = try #require(loaded.first { $0.secret })
        #expect(locked.isLockedSecret)
        #expect(locked.text == nil)
        #expect(locked.secretPayload != nil)

        // 这个进程照常保存（比如又复制了别的内容）：密文原样留着，等钥匙回来还能解开
        let spy = SpyCipher()
        let stranger2 = JSONHistoryStore(directory: dir, cipher: spy)
        var items = try stranger2.load()
        items.insert(ClipItem(kind: .text, text: "期间新复制的"), at: 0)
        try stranger2.save(items)
        #expect(spy.encryptionCount == 0)
        let restored = try JSONHistoryStore(directory: dir, cipher: ownerKey).load()
        #expect(restored.first { $0.secret }?.text == "换了钥匙串之后解不开")
    }
}

// MARK: - 备份里的 Secret

@Suite("备份里的 Secret") struct BackupSecretTests {
    private let secretText = "数据库密码 S3cret-密码"
    private let passphrase = "正确的备份口令-2026"

    private func makeArchive(secrets: BackupService.SecretPolicy) throws -> (archive: URL, root: URL) {
        let root = makeDir()
        let images = root.appendingPathComponent("Images")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let archive = root.appendingPathComponent("backup.zip")
        try BackupService.export(
            to: archive,
            items: [ClipItem(kind: .text, text: secretText, isSecret: true), ClipItem(kind: .text, text: "普通卡片")],
            categories: [], rules: [], imagesDirectory: images, secrets: secrets
        )
        return (archive, root)
    }

    @Test("默认不含 Secret：备份包里没有明文") func excludesByDefault() throws {
        let (archive, root) = try makeArchive(secrets: .exclude)
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try BackupService.unpack(archive)
        defer { package.cleanup() }
        #expect(package.items.map(\.text) == ["普通卡片"])
        let raw = try String(contentsOf: package.directory.appendingPathComponent("backup.json"), encoding: .utf8)
        #expect(!raw.contains(secretText))
    }

    @Test("用口令加密后放进备份：包里没有明文，口令对才能解开") func encryptedExport() throws {
        let (archive, root) = try makeArchive(secrets: .encrypt(passphrase: passphrase))
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try BackupService.unpack(archive)
        defer { package.cleanup() }
        #expect(package.sealedSecretCount == 1)
        let raw = try String(contentsOf: package.directory.appendingPathComponent("backup.json"), encoding: .utf8)
        #expect(!raw.contains(secretText))

        // 不给口令：跳过加密的 Secret，其余照常
        let skipped = try package.importableItems(passphrase: nil)
        #expect(skipped.items.map(\.text) == ["普通卡片"])
        #expect(skipped.skippedSecrets == 1)

        // 口令不对：整包报错，不会悄悄丢卡片
        #expect(throws: BackupError.wrongPassphrase) {
            try package.importableItems(passphrase: "错误的备份口令-000")
        }

        // 口令正确
        let imported = try package.importableItems(passphrase: passphrase)
        #expect(imported.skippedSecrets == 0)
        let secret = try #require(imported.items.first { $0.secret })
        #expect(secret.text == secretText)
    }

    @Test("口令太短直接拒绝") func shortPassphrase() {
        #expect(throws: BackupError.passphraseTooShort) {
            try BackupService.export(to: makeDir().appendingPathComponent("x.zip"), items: [],
                                     categories: [], rules: [], imagesDirectory: makeDir(),
                                     secrets: .encrypt(passphrase: "123"))
        }
    }

    @Test("旧版本导出的明文 Secret 仍按 Secret 导入") func legacyPlaintextSecret() throws {
        let package = BackupPackage(items: [ClipItem(kind: .text, text: secretText, isSecret: true)],
                                    categories: [], rules: [], directory: makeDir())
        let imported = try package.importableItems(passphrase: nil)
        #expect(imported.skippedSecrets == 0)
        #expect(imported.items.first?.secret == true)
    }

    @MainActor
    @Test("导出 → 导入 → 落盘 → 重启，Secret 内容完整") func fullRoundTrip() async throws {
        let (archive, root) = try makeArchive(secrets: .encrypt(passphrase: passphrase))
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = makeDir()
        // 重启前后是同一把钥匙
        let key = AESGCMSecretCipher()
        let repository = HistoryRepository(store: JSONHistoryStore(directory: dir, cipher: key),
                                           imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 50)
        let package = try BackupService.unpack(archive)
        for item in try package.importableItems(passphrase: passphrase).items { repository.add(item) }
        repository.flush()

        let reloaded = try JSONHistoryStore(directory: dir, cipher: key).load()
        #expect(reloaded.count == 2)
        #expect(reloaded.first { $0.secret }?.text == secretText)
    }
}

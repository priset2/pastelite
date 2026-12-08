import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra

/// PasteLite 自己生成的文件：卡片彻底删掉时一并删；没人引用的定期清掉；别的地方的文件永远不碰
@MainActor
@Suite("自己生成的文件：删除与清理") struct ManagedFilesTests {
    private struct Fixture {
        let root: URL
        let managed: URL
        let elsewhere: URL
        let files: ManagedFiles
        init() {
            root = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteManaged-\(UUID().uuidString)")
            managed = root.appendingPathComponent("managed")
            elsewhere = root.appendingPathComponent("elsewhere")
            try? FileManager.default.createDirectory(at: managed, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
            files = ManagedFiles(directories: [managed])
        }
        @discardableResult
        func write(_ name: String, in directory: URL? = nil, age: TimeInterval = 0) -> String {
            let url = (directory ?? managed).appendingPathComponent(name)
            try? Data(name.utf8).write(to: url)
            if age > 0 {
                try? FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
            }
            return url.standardizedFileURL.path
        }
        func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path) }
    }

    @Test("只认自己目录里的文件；名字长得像的前缀目录、别处的文件都不算") func managedScope() {
        let f = Fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        #expect(f.files.isManaged(f.write("a.txt")))
        #expect(!f.files.isManaged(f.write("a.txt", in: f.elsewhere)))
        let lookalike = f.root.appendingPathComponent("managed-copy")
        try? FileManager.default.createDirectory(at: lookalike, withIntermediateDirectories: true)
        #expect(!f.files.isManaged(f.write("a.txt", in: lookalike)))
    }

    @Test("卡片删掉后文件一并删；还被别的卡片引用的、在别处的都不动") func deletesWithCard() {
        let f = Fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let own = f.write("own.txt")
        let shared = f.write("shared.txt")
        let foreign = f.write("foreign.txt", in: f.elsewhere)
        f.files.delete([own, shared, foreign, "/tmp/not-mine.txt"]) { $0 == shared }
        #expect(!f.exists(own))
        #expect(f.exists(shared))
        #expect(f.exists(foreign))
    }

    @Test("定期清理：没人引用又放了超过一天的删掉；有人引用的、刚写出来的留着；不进子目录") func purge() {
        let f = Fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let orphan = f.write("orphan.txt", age: 2 * 86_400)
        let referenced = f.write("referenced.txt", age: 10 * 86_400)
        let fresh = f.write("fresh.txt", age: 60)
        let sub = f.managed.appendingPathComponent("sub")
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        _ = f.write("inside.txt", in: sub)

        let removed = f.files.purgeUnreferenced(referenced: [referenced], gracePeriod: 86_400)

        #expect(removed == 1)
        #expect(!f.exists(orphan))
        #expect(f.exists(referenced))
        #expect(f.exists(fresh))
        #expect(f.exists(sub.appendingPathComponent("inside.txt").path))
    }

    @Test("仓库：删卡片先不删文件（还在废纸篓里，能恢复）；清空废纸篓、被限额淘汰后才删") func repositoryLifecycle() throws {
        let f = Fixture()
        defer { try? FileManager.default.removeItem(at: f.root) }
        let images = ImageStore(directory: f.root.appendingPathComponent("Images"))
        func makeRepository(limit: Int = 10) -> HistoryRepository {
            HistoryRepository(store: JSONHistoryStore(directory: f.root, cipher: AESGCMSecretCipher()),
                              imageStore: images, limit: limit, managedFiles: f.files)
        }
        let repository = makeRepository()
        let mine = ClipItem(kind: .file, filePaths: [f.write("PasteLite-1.txt")])
        let foreignPath = f.write("from-finder.txt", in: f.elsewhere)
        let foreign = ClipItem(kind: .file, filePaths: [foreignPath])

        // 删掉 → 进废纸篓，文件还在
        let added = repository.add(mine)
        repository.remove(added)
        #expect(f.exists(mine.filePaths[0]))
        repository.restore(fromTrash: added.id)
        #expect(f.exists(mine.filePaths[0]))
        // 恢复后的卡片再删一次、彻底删除 → 文件删掉
        guard let again = repository.items.first(where: { $0.kind == .file }) else { Issue.record("恢复后应有一张文件卡片"); return }
        repository.remove(again)
        repository.deletePermanently(fromTrash: again.id)
        #expect(!f.exists(mine.filePaths[0]))

        // 从访达复制来的文件：卡片彻底删掉，文件也不能动
        let foreignCard = repository.add(foreign)
        repository.remove(foreignCard)
        repository.deletePermanently(fromTrash: foreignCard.id)
        #expect(f.exists(foreignPath))

        // 被限额淘汰出历史（不进废纸篓）：文件删掉
        let small = makeRepository(limit: 1)
        let first = small.add(ClipItem(kind: .file, filePaths: [f.write("evicted.txt")]))
        _ = first
        small.add(ClipItem(kind: .text, text: "挤掉它"))
        #expect(!f.exists(f.managed.appendingPathComponent("evicted.txt").path))

        // 定期清理：没人引用的旧文件删掉
        let orphan = f.write("orphan.txt", age: 2 * 86_400)
        #expect(repository.purgeUnreferencedFiles() == 1)
        #expect(!f.exists(orphan))
    }
}

import Foundation
import Testing
@testable import PasteInfra
@testable import PasteCore

@MainActor
@Suite("粘贴栈存储") struct StackStoreTests {
    private func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-stack-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    @Test("入栈落盘，重开后顺序不变") func persistsOrder() {
        let dir = tempDirectory()
        let store = StackStore(directory: dir)
        store.push(uuid(1))
        store.push(uuid(2))

        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("stack.json").path))
        let reloaded = StackStore(directory: dir)
        #expect(reloaded.stack.entries.map(\.clipID) == [uuid(1), uuid(2)])
    }

    @Test("弹出返回队首并落盘") func popPersists() {
        let dir = tempDirectory()
        let store = StackStore(directory: dir)
        store.push(uuid(1))
        store.push(uuid(2))
        let popped = store.popNext()
        #expect(popped == uuid(1))
        #expect(StackStore(directory: dir).stack.entries.map(\.clipID) == [uuid(2)])
    }

    @Test("重复入栈不写第二次") func duplicateKeepsSingle() {
        let dir = tempDirectory()
        let store = StackStore(directory: dir)
        store.push(uuid(1))
        let result = store.push(uuid(1))
        #expect(result == .duplicate(position: 1))
        #expect(StackStore(directory: dir).stack.count == 1)
    }

    @Test("失败还原队首") func restore() {
        let dir = tempDirectory()
        let store = StackStore(directory: dir)
        store.push(uuid(1))
        store.push(uuid(2))
        let popped = store.popNext()!
        store.restore(popped)
        #expect(store.stack.entries.map(\.clipID) == [uuid(1), uuid(2)])
    }

    @Test("清理不存在的卡片，清空后落盘") func pruneAndClear() {
        let dir = tempDirectory()
        let store = StackStore(directory: dir)
        store.push(uuid(1))
        store.push(uuid(2))
        store.prune(keeping: [uuid(2)])
        #expect(store.stack.entries.map(\.clipID) == [uuid(2)])
        store.clear()
        #expect(StackStore(directory: dir).stack.isEmpty)
    }

    @Test("调整顺序落盘") func movePersists() {
        let dir = tempDirectory()
        let store = StackStore(directory: dir)
        store.push(uuid(1))
        store.push(uuid(2))
        store.push(uuid(3))
        store.move(uuid(3), before: uuid(1))
        #expect(StackStore(directory: dir).stack.entries.map(\.clipID) == [uuid(3), uuid(1), uuid(2)])
        store.move(uuid(3), by: 1)
        #expect(StackStore(directory: dir).stack.entries.map(\.clipID) == [uuid(1), uuid(3), uuid(2)])
    }

    @Test("严重损坏的栈文件不会让应用起不来") func corruptFile() throws {
        let dir = tempDirectory()
        try Data("not json".utf8).write(to: dir.appendingPathComponent("stack.json"))
        let store = StackStore(directory: dir)
        #expect(store.stack.isEmpty)
        // 损坏文件被备份，随后仍可正常写入
        store.push(uuid(1))
        #expect(StackStore(directory: dir).stack.count == 1)
    }
}

import Foundation
import Testing
@testable import PasteCore

@Suite("粘贴栈") struct PasteStackTests {
    private func id(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    @Test("入栈保持先后顺序，位置从 1 开始") func pushOrder() {
        var stack = PasteStack()
        let first = stack.push(id(1))
        let second = stack.push(id(2))
        #expect(first == .added(position: 1))
        #expect(second == .added(position: 2))
        #expect(stack.entries.map(\.clipID) == [id(1), id(2)])
        #expect(stack.position(of: id(2)) == 2)
        #expect(stack.count == 2)
    }

    @Test("重复加入返回已有位置，不改变栈") func duplicate() {
        var stack = PasteStack()
        stack.push(id(1))
        let duplicate = stack.push(id(1))
        #expect(duplicate == .duplicate(position: 1))
        #expect(stack.count == 1)
    }

    @Test("超过容量拒绝加入") func capacity() {
        var stack = PasteStack(capacity: 2)
        stack.push(id(1))
        stack.push(id(2))
        let overflow = stack.push(id(3))
        #expect(overflow == .full)
        #expect(stack.count == 2)
        #expect(stack.isFull)
    }

    @Test("移出与清空") func removeAndClear() {
        var stack = PasteStack()
        stack.push(id(1))
        stack.push(id(2))
        let removed = stack.remove(id(1))
        let missing = stack.remove(id(9))
        #expect(removed)
        #expect(!missing)
        #expect(stack.entries.map(\.clipID) == [id(2)])
        stack.clear()
        #expect(stack.isEmpty)
    }

    @Test("弹出队首，失败可还原到队首") func popAndRestore() {
        var stack = PasteStack()
        stack.push(id(1))
        stack.push(id(2))
        let popped = stack.popFirst()
        #expect(popped == id(1))
        stack.restoreFirst(id(1))
        #expect(stack.entries.map(\.clipID) == [id(1), id(2)])
        // 已在栈里时不重复插入
        stack.restoreFirst(id(2))
        #expect(stack.count == 2)
    }

    @Test("清理已删除的历史卡片") func prune() {
        var stack = PasteStack()
        stack.push(id(1))
        stack.push(id(2))
        stack.push(id(3))
        stack.prune(keeping: [id(1), id(3)])
        #expect(stack.entries.map(\.clipID) == [id(1), id(3)])
        #expect(stack.position(of: id(3)) == 2)
    }

    @Test("拖动调整顺序：移到另一个下标") func moveToIndex() {
        var stack = PasteStack()
        stack.push(id(1))
        stack.push(id(2))
        stack.push(id(3))
        let moved = stack.move(from: 2, to: 0)
        #expect(moved)
        #expect(stack.entries.map(\.clipID) == [id(3), id(1), id(2)])
        #expect(stack.position(of: id(3)) == 1)
        // 原地不动 / 越界都不改
        let same = stack.move(from: 1, to: 1)
        let outOfRange = stack.move(from: 9, to: 0)
        #expect(!same)
        #expect(!outOfRange)
        #expect(stack.entries.map(\.clipID) == [id(3), id(1), id(2)])
    }

    @Test("拖到某张卡之前，或拖到队尾") func moveBefore() {
        var stack = PasteStack()
        stack.push(id(1))
        stack.push(id(2))
        stack.push(id(3))
        let toFront = stack.move(id(3), before: id(1))
        #expect(toFront)
        #expect(stack.entries.map(\.clipID) == [id(3), id(1), id(2)])
        let toEnd = stack.move(id(3), before: nil)
        #expect(toEnd)
        #expect(stack.entries.map(\.clipID) == [id(1), id(2), id(3)])
        // 拖到自己身上不生效
        let toSelf = stack.move(id(2), before: id(2))
        #expect(!toSelf)
    }

    @Test("上移 / 下移到边界时不动") func moveByOffset() {
        var stack = PasteStack()
        stack.push(id(1))
        stack.push(id(2))
        let up = stack.move(id(2), by: -1)
        #expect(up)
        #expect(stack.entries.map(\.clipID) == [id(2), id(1)])
        let pastTop = stack.move(id(2), by: -1)
        let pastBottom = stack.move(id(1), by: 1)
        #expect(!pastTop)
        #expect(!pastBottom)
        #expect(stack.entries.map(\.clipID) == [id(2), id(1)])
    }

    @Test("粘贴失败按原位置还原，而不是一律放回队首") func restoreAtPosition() {
        var stack = PasteStack()
        stack.push(id(1))
        stack.push(id(2))
        stack.push(id(3))
        _ = stack.remove(id(2))
        stack.restore(id(2), at: 1)
        #expect(stack.entries.map(\.clipID) == [id(1), id(2), id(3)])
    }

    @Test("卡片被同内容的新卡片取代后，队列位置和加入时间不变") func relink() {
        var stack = PasteStack()
        stack.push(id(1))
        stack.push(id(2), at: Date(timeIntervalSince1970: 1_700_000_000))
        stack.push(id(3))
        stack.relink(from: id(2), to: id(9))
        #expect(stack.entries.map(\.clipID) == [id(1), id(9), id(3)])
        #expect(stack.position(of: id(9)) == 2)
        #expect(stack.entries[1].addedAt == Date(timeIntervalSince1970: 1_700_000_000))
        // 不在栈里的、或新旧相同的 id：什么都不做
        stack.relink(from: id(2), to: id(8))
        stack.relink(from: id(9), to: id(9))
        #expect(stack.entries.map(\.clipID) == [id(1), id(9), id(3)])
    }

    @Test("JSON 往返保留顺序与时间") func codable() throws {
        var stack = PasteStack()
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        stack.push(id(1), at: date)
        stack.push(id(2), at: date.addingTimeInterval(5))
        let data = try JSONEncoder().encode(stack.entries)
        let decoded = try JSONDecoder().decode([StackEntry].self, from: data)
        #expect(decoded.map(\.clipID) == [id(1), id(2)])
        #expect(decoded.first?.addedAt == date)
    }
}

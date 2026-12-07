import Foundation
import Testing
@testable import PasteCore

private func definition(_ id: String, consent: Bool = false) -> ActionDefinition {
    ActionDefinition(id: id, title: id, keywords: [], symbol: "circle", category: "测试",
                     parameter: .number("数值"), isDestructive: false, hint: nil, stateNeedsConsent: consent)
}

/// 把所有动作的当前值一次报出来的模块，记下自己被批量读取了几次
private final class BatchModule: ActionModule, ActionStateProviding, @unchecked Sendable {
    let moduleID: String
    let displayName: String
    let definitions: [ActionDefinition]
    private let lock = NSLock()
    private var reads = 0

    init(id: String, definitions: [ActionDefinition]) {
        moduleID = id
        displayName = id
        self.definitions = definitions
    }

    var batchReads: Int {
        lock.lock()
        defer { lock.unlock() }
        return reads
    }

    func execute(_ instance: ActionInstance) throws {}

    func currentValue(for definition: ActionDefinition) async -> ActionValue? {
        Issue.record("这个模块应该走批量读取")
        return nil
    }

    func currentValues(for definitions: [ActionDefinition]) async -> [String: ActionValue] {
        lock.lock()
        reads += 1
        lock.unlock()
        return Dictionary(uniqueKeysWithValues: definitions.map { ($0.id, .number(Double($0.id.count))) })
    }
}

@Suite("动作状态批量读取") struct ModuleRegistryTests {
    @Test("同一个模块的动作合并成一次读取，不同模块并发，结果汇总") func batchesPerModule() async {
        let registry = ModuleRegistry()
        let left = BatchModule(id: "left", definitions: [definition("left.a"), definition("left.b"), definition("left.c")])
        let right = BatchModule(id: "right", definitions: [definition("right.a"), definition("right.b")])
        registry.register(left)
        registry.register(right)

        let values = await registry.currentValues(for: registry.definitions)
        #expect(left.batchReads == 1)
        #expect(right.batchReads == 1)
        #expect(values.count == 5)
        #expect(values["left.a"]?.numberValue == 6)
        #expect(values["right.a"]?.numberValue == 7)
    }

    @Test("没有实现状态读取的模块被跳过，不报错") func skipsNonProviders() async {
        final class PlainModule: ActionModule, @unchecked Sendable {
            let moduleID = "plain"
            let displayName = "普通"
            let definitions = [definition("plain.a")]
            func execute(_ instance: ActionInstance) throws {}
        }
        let registry = ModuleRegistry()
        registry.register(PlainModule())
        let values = await registry.currentValues(for: registry.definitions)
        #expect(values.isEmpty)
    }

    @Test("不传任何动作时不做任何事") func empty() async {
        let registry = ModuleRegistry()
        let module = BatchModule(id: "m", definitions: [definition("m.a")])
        registry.register(module)
        let values = await registry.currentValues(for: [])
        #expect(values.isEmpty)
        #expect(module.batchReads == 0)
    }
}

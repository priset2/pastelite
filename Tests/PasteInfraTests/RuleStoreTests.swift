import Foundation
import Testing
@testable import PasteInfra
@testable import PasteCore

@MainActor
@Suite("规则存储") struct RuleStoreTests {
    private func tempDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-rules-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("首次启动写入两条示例规则，并创建豆包分类") func seedsDefaults() {
        let dir = tempDirectory()
        var created: [String] = []
        let store = RuleStore(directory: dir) { name, hex in
            created.append(name)
            return "cat-\(name)"
        }
        #expect(store.rules.count == 2)
        #expect(created == ["豆包"])
        #expect(store.rules.contains { $0.direction == .paste && $0.action == .plainText })
        #expect(store.rules.contains { $0.action == .assignCategory && $0.categoryID == "cat-豆包" })
        #expect(FileManager.default.fileExists(atPath: dir.appendingPathComponent("rules.json").path))
    }

    @Test("改动会持久化，重新加载不再写示例") func persists() {
        let dir = tempDirectory()
        let store = RuleStore(directory: dir) { _, _ in "c" }
        store.remove(store.rules[0])
        let reloaded = RuleStore(directory: dir) { _, _ in
            Issue.record("已有规则文件时不该再创建分类")
            return "x"
        }
        #expect(reloaded.rules.count == 1)
        #expect(reloaded.rules[0].id == store.rules[0].id)
    }

    @Test("增删改与启停") func crud() {
        let dir = tempDirectory()
        let store = RuleStore(directory: dir) { _, _ in "c" }
        let rule = AutomationRule(name: "新规则", direction: .paste,
                                  target: AppTarget(bundleIDs: ["com.example.app"]), action: .trimWhitespace)
        store.add(rule)
        #expect(store.rules.count == 3)

        store.setEnabled(false, for: rule)
        #expect(store.rules.first { $0.id == rule.id }?.isEnabled == false)

        var edited = store.rules.first { $0.id == rule.id }!
        edited.name = "改名了"
        store.update(edited)
        #expect(RuleStore(directory: dir).rules.first { $0.id == rule.id }?.name == "改名了")

        store.remove(edited)
        #expect(store.rules.count == 2)
    }
}

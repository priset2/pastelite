import Foundation
import Combine
import PasteCore

/// 自动化规则持久化（rules.json）。首次启动写入两条示例规则。
@MainActor
public final class RuleStore: ObservableObject {
    @Published public private(set) var rules: [AutomationRule] = []

    private let store: JSONFileStore<AutomationRule>
    private let fileURL: URL

    /// - Parameter ensureCategory: 首次写入示例规则时用来拿到「豆包」分类的 id
    public init(directory: URL, ensureCategory: ((String, String) -> String)? = nil) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        fileURL = directory.appendingPathComponent("rules.json")
        store = JSONFileStore(fileURL: fileURL)

        if FileManager.default.fileExists(atPath: fileURL.path) {
            rules = ((try? store.load()) ?? []).sorted { $0.createdAt < $1.createdAt }
        } else {
            rules = Self.defaultRules(ensureCategory: ensureCategory)
            persist()
        }
    }

    // MARK: - 读写

    public func reload() {
        rules = ((try? store.load()) ?? []).sorted { $0.createdAt < $1.createdAt }
    }

    public func add(_ rule: AutomationRule) {
        rules.append(rule)
        persist()
    }

    public func update(_ rule: AutomationRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[index] = rule
        persist()
    }

    public func remove(_ rule: AutomationRule) {
        rules.removeAll { $0.id == rule.id }
        persist()
    }

    public func setEnabled(_ enabled: Bool, for rule: AutomationRule) {
        guard let index = rules.firstIndex(where: { $0.id == rule.id }) else { return }
        rules[index].isEnabled = enabled
        persist()
    }

    private func persist() {
        try? store.save(rules)
    }

    // MARK: - 示例规则

    /// 开箱即用的两条：终端纯文本、豆包归档。
    /// 用户改过以后就不会再写回，删掉也不会复活。
    private static func defaultRules(ensureCategory: ((String, String) -> String)?) -> [AutomationRule] {
        var rules: [AutomationRule] = [
            AutomationRule(
                name: "终端里粘贴为纯文本",
                direction: .paste,
                target: AppTarget(
                    bundleIDs: [
                        "com.googlecode.iterm2",
                        "com.apple.Terminal",
                        "dev.warp.Warp-Stable",
                        "com.mitchellh.ghostty",
                    ],
                    nameContains: ""
                ),
                action: .plainText
            )
        ]

        if let ensureCategory {
            let categoryID = ensureCategory("豆包", "#BF5AF2")
            rules.append(
                AutomationRule(
                    name: "从豆包复制的内容归入豆包",
                    direction: .capture,
                    target: AppTarget(nameContains: "豆包"),
                    kinds: [.text, .link, .richText],
                    action: .assignCategory,
                    categoryID: categoryID
                )
            )
        }
        return rules
    }
}

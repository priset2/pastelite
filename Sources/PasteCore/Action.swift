import Foundation

/// 功能模块对外暴露的一类动作（如「音量」）。
/// 一个动作最多带一个数值参数，便于用滑块调整后「粘贴即执行」。
public struct ActionDefinition: Codable, Hashable, Identifiable, Sendable {
    public let id: String            // "system.volume"
    public let title: String         // 音量
    public let keywords: [String]    // 搜索词
    public let symbol: String        // SF Symbol
    public let category: String      // 系统 / 片段 / 自动化
    public let parameter: ActionParameter?
    public let isDestructive: Bool

    public init(id: String, title: String, keywords: [String] = [], symbol: String,
                category: String, parameter: ActionParameter? = nil, isDestructive: Bool = false) {
        self.id = id
        self.title = title
        self.keywords = keywords
        self.symbol = symbol
        self.category = category
        self.parameter = parameter
        self.isDestructive = isDestructive
    }
}

public struct ActionParameter: Codable, Hashable, Sendable {
    public var name: String
    public var unit: String
    public var minValue: Double
    public var maxValue: Double
    public var step: Double
    public var defaultValue: Double

    public init(name: String, unit: String = "%", minValue: Double, maxValue: Double, step: Double = 1, defaultValue: Double) {
        self.name = name
        self.unit = unit
        self.minValue = minValue
        self.maxValue = maxValue
        self.step = step
        self.defaultValue = defaultValue
    }

    public func clamp(_ value: Double) -> Double {
        min(max(value, minValue), maxValue)
    }

    public func formatted(_ value: Double) -> String {
        let v = clamp(value)
        if v == v.rounded() { return "\(Int(v))\(unit)" }
        return String(format: "%.1f", v) + unit
    }
}

/// 一次动作的实例：哪个动作、参数多少
public struct ActionInstance: Codable, Hashable, Sendable {
    public var definitionID: String
    public var value: Double?

    public init(definitionID: String, value: Double? = nil) {
        self.definitionID = definitionID
        self.value = value
    }
}

/// 执行过（或保存下来）的动作卡片，可再次「粘贴」执行
public struct ActionCard: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var instance: ActionInstance
    public var isPinned: Bool

    public init(id: UUID = UUID(), createdAt: Date = Date(), instance: ActionInstance, isPinned: Bool = false) {
        self.id = id
        self.createdAt = createdAt
        self.instance = instance
        self.isPinned = isPinned
    }
}

public enum ActionError: LocalizedError {
    case unknown(String)
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .unknown(let id): return "未知的动作：\(id)"
        case .failed(let reason): return "执行失败：\(reason)"
        }
    }
}

/// 功能模块：声明能做什么，并负责执行。
/// 剪贴板内容、系统操作、代码片段、AppleScript、Shortcuts 都可以是并列的模块。
public protocol ActionModule: AnyObject, Sendable {
    var moduleID: String { get }
    var displayName: String { get }
    var definitions: [ActionDefinition] { get }
    func execute(_ instance: ActionInstance) throws
}

/// 模块注册表。启动时注册完毕后只读，线程安全。
public final class ModuleRegistry: @unchecked Sendable {
    public private(set) var modules: [String: ActionModule] = [:]
    public private(set) var definitions: [ActionDefinition] = []

    public init() {}

    public func register(_ module: ActionModule) {
        modules[module.moduleID] = module
        let existing = Set(definitions.map(\.id))
        definitions.append(contentsOf: module.definitions.filter { !existing.contains($0.id) })
    }

    public func definition(for instance: ActionInstance) -> ActionDefinition? {
        definitions.first { $0.id == instance.definitionID }
    }

    /// 按标题或关键词搜索动作定义
    public func search(_ query: String) -> [ActionDefinition] {
        let keyword = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !keyword.isEmpty else { return [] }
        return definitions.filter { def in
            def.title.lowercased().contains(keyword) || def.keywords.contains { $0.lowercased().contains(keyword) }
        }
    }

    public func execute(_ instance: ActionInstance) throws {
        for module in modules.values where module.definitions.contains(where: { $0.id == instance.definitionID }) {
            try module.execute(instance)
            return
        }
        throw ActionError.unknown(instance.definitionID)
    }
}

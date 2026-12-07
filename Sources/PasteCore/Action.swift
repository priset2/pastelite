import Foundation

// MARK: - 取值

/// 一次动作的参数取值。数值（音量、亮度）、开关（深色模式、蓝牙）、选项（保持唤醒时长）。
public enum ActionValue: Codable, Hashable, Sendable {
    case number(Double)
    case toggle(Bool)
    case choice(String)

    public var numberValue: Double? {
        if case .number(let value) = self { return value }
        return nil
    }

    public var boolValue: Bool? {
        if case .toggle(let value) = self { return value }
        return nil
    }

    public var choiceValue: String? {
        if case .choice(let value) = self { return value }
        return nil
    }

    /// 兼容旧的 `value: Double` 写法
    public init(legacyNumber: Double?) {
        if let legacyNumber { self = .number(legacyNumber) } else { self = .toggle(false) }
    }

    private enum CodingKeys: String, CodingKey { case kind, number, toggle, choice }

    public init(from decoder: Decoder) throws {
        // 旧格式：直接是一个数字
        if let single = try? decoder.singleValueContainer(), let number = try? single.decode(Double.self) {
            self = .number(number)
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decodeIfPresent(String.self, forKey: .kind) {
        case "toggle": self = .toggle(try container.decodeIfPresent(Bool.self, forKey: .toggle) ?? false)
        case "choice": self = .choice(try container.decodeIfPresent(String.self, forKey: .choice) ?? "")
        default: self = .number(try container.decodeIfPresent(Double.self, forKey: .number) ?? 0)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .number(let value):
            try container.encode("number", forKey: .kind)
            try container.encode(value, forKey: .number)
        case .toggle(let value):
            try container.encode("toggle", forKey: .kind)
            try container.encode(value, forKey: .toggle)
        case .choice(let value):
            try container.encode("choice", forKey: .kind)
            try container.encode(value, forKey: .choice)
        }
    }
}

// MARK: - 参数

public enum ActionParameterKind: String, Codable, Sendable {
    case number
    case toggle
    case choice
}

public struct ActionChoice: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    /// 选项补充说明（如「会重启访达」）
    public let detail: String?

    public init(id: String, title: String, detail: String? = nil) {
        self.id = id
        self.title = title
        self.detail = detail
    }
}

/// 动作参数：决定卡片如何展示与调整
public struct ActionParameter: Codable, Hashable, Sendable {
    public var kind: ActionParameterKind
    public var name: String
    /// 数值型单位
    public var unit: String
    public var minValue: Double
    public var maxValue: Double
    public var step: Double
    /// 数值型默认值（旧字段名 defaultValue 仍可解码）
    public var numberDefault: Double
    public var boolDefault: Bool
    public var options: [ActionChoice]
    public var choiceDefault: String

    public init(
        kind: ActionParameterKind,
        name: String,
        unit: String = "",
        minValue: Double = 0,
        maxValue: Double = 100,
        step: Double = 1,
        numberDefault: Double = 0,
        boolDefault: Bool = false,
        options: [ActionChoice] = [],
        choiceDefault: String = ""
    ) {
        self.kind = kind
        self.name = name
        self.unit = unit
        self.minValue = minValue
        self.maxValue = maxValue
        self.step = step
        self.numberDefault = numberDefault
        self.boolDefault = boolDefault
        self.options = options
        self.choiceDefault = choiceDefault.isEmpty ? (options.first?.id ?? "") : choiceDefault
    }

    public static func number(_ name: String, unit: String = "%", min: Double = 0, max: Double = 100,
                              step: Double = 1, default value: Double = 50) -> ActionParameter {
        ActionParameter(kind: .number, name: name, unit: unit, minValue: min, maxValue: max,
                        step: step, numberDefault: value)
    }

    public static func toggle(_ name: String, default value: Bool = false) -> ActionParameter {
        ActionParameter(kind: .toggle, name: name, boolDefault: value)
    }

    public static func choice(_ name: String, options: [ActionChoice], default value: String) -> ActionParameter {
        ActionParameter(kind: .choice, name: name, options: options, choiceDefault: value)
    }

    // MARK: 取值

    public var defaultValue: ActionValue {
        switch kind {
        case .number: return .number(numberDefault)
        case .toggle: return .toggle(boolDefault)
        case .choice: return .choice(choiceDefault)
        }
    }

    /// 把任意取值规范化为该参数允许的取值
    public func normalize(_ value: ActionValue?) -> ActionValue {
        switch kind {
        case .number:
            let raw = value?.numberValue ?? numberDefault
            return .number(min(max(raw, minValue), maxValue))
        case .toggle:
            return .toggle(value?.boolValue ?? boolDefault)
        case .choice:
            let raw = value?.choiceValue ?? choiceDefault
            return .choice(options.contains { $0.id == raw } ? raw : choiceDefault)
        }
    }

    /// 展示文案：50% / 已开启 / 1 小时
    public func text(_ value: ActionValue?) -> String {
        let normalized = normalize(value)
        switch normalized {
        case .number(let number):
            if number == number.rounded() { return "\(Int(number))\(unit)" }
            return String(format: "%.1f", number) + unit
        case .toggle(let on):
            return on ? "已开启" : "已关闭"
        case .choice(let id):
            return options.first { $0.id == id }?.title ?? id
        }
    }

    public func choice(_ id: String) -> ActionChoice? {
        options.first { $0.id == id }
    }

    // MARK: 兼容旧 JSON（无 kind 字段）

    private enum CodingKeys: String, CodingKey {
        case kind, name, unit, minValue, maxValue, step, numberDefault, defaultValue, boolDefault, options, choiceDefault
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        kind = try container.decodeIfPresent(ActionParameterKind.self, forKey: .kind) ?? .number
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? ""
        unit = try container.decodeIfPresent(String.self, forKey: .unit) ?? ""
        minValue = try container.decodeIfPresent(Double.self, forKey: .minValue) ?? 0
        maxValue = try container.decodeIfPresent(Double.self, forKey: .maxValue) ?? 100
        step = try container.decodeIfPresent(Double.self, forKey: .step) ?? 1
        numberDefault = try container.decodeIfPresent(Double.self, forKey: .numberDefault)
            ?? container.decodeIfPresent(Double.self, forKey: .defaultValue) ?? 0
        boolDefault = try container.decodeIfPresent(Bool.self, forKey: .boolDefault) ?? false
        options = try container.decodeIfPresent([ActionChoice].self, forKey: .options) ?? []
        let stored = try container.decodeIfPresent(String.self, forKey: .choiceDefault) ?? ""
        choiceDefault = stored.isEmpty ? (options.first?.id ?? "") : stored
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(name, forKey: .name)
        try container.encode(unit, forKey: .unit)
        try container.encode(minValue, forKey: .minValue)
        try container.encode(maxValue, forKey: .maxValue)
        try container.encode(step, forKey: .step)
        try container.encode(numberDefault, forKey: .numberDefault)
        try container.encode(boolDefault, forKey: .boolDefault)
        try container.encode(options, forKey: .options)
        try container.encode(choiceDefault, forKey: .choiceDefault)
    }
}

// MARK: - 定义与实例

/// 功能模块对外暴露的一类动作（如「深色模式」）。
public struct ActionDefinition: Codable, Hashable, Identifiable, Sendable {
    public let id: String            // "system.darkMode"
    public let title: String         // 深色模式
    public let keywords: [String]    // 搜索词（中英文）
    public let symbol: String        // SF Symbol
    public let category: String      // 系统 / 外观 / 电源 …
    public let parameter: ActionParameter?
    public let isDestructive: Bool
    /// 卡片预览里的补充说明（如「会重启访达」「需要辅助功能」）
    public let hint: String?
    /// 读取状态会触发系统授权弹窗：打开面板时不主动读，等用户点开这张卡片再问
    public let stateNeedsConsent: Bool

    public init(id: String, title: String, keywords: [String] = [], symbol: String,
                category: String, parameter: ActionParameter? = nil,
                isDestructive: Bool = false, hint: String? = nil,
                stateNeedsConsent: Bool = false) {
        self.id = id
        self.title = title
        self.keywords = keywords
        self.symbol = symbol
        self.category = category
        self.parameter = parameter
        self.isDestructive = isDestructive
        self.hint = hint
        self.stateNeedsConsent = stateNeedsConsent
    }
}

extension ActionDefinition {
    private enum CodingKeys: String, CodingKey {
        case id, title, keywords, symbol, category, parameter, isDestructive, hint, stateNeedsConsent
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decode(String.self, forKey: .title)
        keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
        symbol = try container.decode(String.self, forKey: .symbol)
        category = try container.decodeIfPresent(String.self, forKey: .category) ?? ""
        parameter = try container.decodeIfPresent(ActionParameter.self, forKey: .parameter)
        isDestructive = try container.decodeIfPresent(Bool.self, forKey: .isDestructive) ?? false
        hint = try container.decodeIfPresent(String.self, forKey: .hint)
        stateNeedsConsent = try container.decodeIfPresent(Bool.self, forKey: .stateNeedsConsent) ?? false
    }
}

/// 一次动作的实例：哪个动作、取值多少
public struct ActionInstance: Codable, Hashable, Sendable {
    public var definitionID: String
    public var actionValue: ActionValue?

    public init(definitionID: String, actionValue: ActionValue? = nil) {
        self.definitionID = definitionID
        self.actionValue = actionValue
    }

    public init(definitionID: String, value: Double?) {
        self.definitionID = definitionID
        self.actionValue = value.map { .number($0) }
    }

    /// 数值型取值（兼容旧代码）
    public var value: Double? { actionValue?.numberValue }

    private enum CodingKeys: String, CodingKey { case definitionID, value }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        definitionID = try container.decode(String.self, forKey: .definitionID)
        if let decoded = try? container.decode(ActionValue.self, forKey: .value) {
            actionValue = decoded
        } else if let legacy = try? container.decode(Double.self, forKey: .value) {
            actionValue = .number(legacy)
        } else {
            actionValue = nil
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(definitionID, forKey: .definitionID)
        try container.encodeIfPresent(actionValue, forKey: .value)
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
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .unknown(let id): return "未知的动作：\(id)"
        case .failed(let reason): return "执行失败：\(reason)"
        case .unsupported(let reason): return reason
        }
    }
}

// MARK: - 模块

/// 功能模块：声明能做什么，并负责执行。
/// 剪贴板内容、系统操作、代码片段、AppleScript、Shortcuts 都可以是并列的模块。
public protocol ActionModule: AnyObject, Sendable {
    var moduleID: String { get }
    var displayName: String { get }
    var definitions: [ActionDefinition] { get }
    func execute(_ instance: ActionInstance) throws
}

/// 可选能力：读取系统当前状态，显示在卡片上（OnlySwitch 那样的实时开/关）。
public protocol ActionStateProviding: AnyObject {
    func currentValue(for definition: ActionDefinition) async -> ActionValue?
    /// 批量读取。必须声明成协议要求（哪怕有默认实现）：只写在 extension 里的方法，
    /// 通过协议类型调用时不会动态派发，模块里的合并实现就永远执行不到
    func currentValues(for definitions: [ActionDefinition]) async -> [String: ActionValue]
}

public extension ActionStateProviding {
    /// 默认各动作并发读取。几个动作可以共用一次系统调用的模块（如音量与静音）可以覆盖它
    func currentValues(for definitions: [ActionDefinition]) async -> [String: ActionValue] {
        await withTaskGroup(of: (String, ActionValue?).self) { group in
            for definition in definitions {
                group.addTask { (definition.id, await self.currentValue(for: definition)) }
            }
            var values: [String: ActionValue] = [:]
            for await (id, value) in group {
                if let value { values[id] = value }
            }
            return values
        }
    }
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

    public func definition(id: String) -> ActionDefinition? {
        definitions.first { $0.id == id }
    }

    /// 按标题、关键词、分类搜索动作定义
    public func search(_ query: String) -> [ActionDefinition] {
        let keyword = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !keyword.isEmpty else { return [] }
        return definitions.filter { def in
            def.title.lowercased().contains(keyword)
                || def.category.lowercased().contains(keyword)
                || def.keywords.contains { $0.lowercased().contains(keyword) }
        }
    }

    public func execute(_ instance: ActionInstance) throws {
        for module in modules.values where module.definitions.contains(where: { $0.id == instance.definitionID }) {
            try module.execute(instance)
            return
        }
        throw ActionError.unknown(instance.definitionID)
    }

    /// 读取动作的当前系统状态（未实现则返回 nil）
    public func currentValue(for definition: ActionDefinition) async -> ActionValue? {
        guard let provider = stateProvider(of: definition) else { return nil }
        return await provider.currentValue(for: definition)
    }

    /// 读取一批动作的当前系统状态：不同模块并发，同一个模块内的动作交给模块自己安排
    /// （有的模块几个动作只需要一次系统调用）。
    public func currentValues(for definitions: [ActionDefinition]) async -> [String: ActionValue] {
        var order: [ObjectIdentifier] = []
        var batches: [ObjectIdentifier: (provider: ActionStateProviding, definitions: [ActionDefinition])] = [:]
        for definition in definitions {
            guard let provider = stateProvider(of: definition) else { continue }
            let id = ObjectIdentifier(provider)
            if batches[id] == nil {
                order.append(id)
                batches[id] = (provider, [])
            }
            batches[id]?.definitions.append(definition)
        }
        return await withTaskGroup(of: [String: ActionValue].self) { group in
            for id in order {
                let batch = batches[id]!
                group.addTask { await batch.provider.currentValues(for: batch.definitions) }
            }
            var merged: [String: ActionValue] = [:]
            for await values in group { merged.merge(values) { _, new in new } }
            return merged
        }
    }

    private func stateProvider(of definition: ActionDefinition) -> ActionStateProviding? {
        for module in modules.values where module.definitions.contains(where: { $0.id == definition.id }) {
            return module as? ActionStateProviding
        }
        return nil
    }

    /// 某个模块下已注册的动作数
    public func count(of moduleID: String) -> Int {
        modules[moduleID]?.definitions.count ?? 0
    }
}

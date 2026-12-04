import Foundation
import PasteCore
import PasteInfra

/// 面板里展示的统一卡片：内容卡片 / 动作模板 / 执行过的动作卡片
public enum CardEntry: Identifiable, Hashable {
    case clip(ClipItem)
    /// 模块提供的动作模板，始终可见（如「音量」「深色模式」）
    case actionTemplate(ActionDefinition)
    /// 历史里的动作卡片，点击即按记录的取值再次执行
    case actionCard(ActionCard, ActionDefinition)

    public var id: String {
        switch self {
        case .clip(let item): return "clip:\(item.id.uuidString)"
        case .actionTemplate(let def): return "template:\(def.id)"
        case .actionCard(let card, _): return "action:\(card.id.uuidString)"
        }
    }

    public var createdAt: Date? {
        switch self {
        case .clip(let item): return item.createdAt
        case .actionTemplate: return nil
        case .actionCard(let card, _): return card.createdAt
        }
    }

    public var isPinned: Bool {
        switch self {
        case .clip(let item): return item.isPinned
        case .actionTemplate: return false
        case .actionCard(let card, _): return card.isPinned
        }
    }

    public var isAction: Bool {
        if case .clip = self { return false }
        return true
    }

    public var definition: ActionDefinition? {
        switch self {
        case .clip: return nil
        case .actionTemplate(let def), .actionCard(_, let def): return def
        }
    }

    /// 头部标题
    public var headline: String {
        switch self {
        case .clip(let item): return item.headline
        case .actionTemplate(let def), .actionCard(_, let def): return def.title
        }
    }

    /// 头部下方的时间或分类
    public var subtitle: String {
        switch self {
        case .clip(let item): return RelativeTime.string(from: item.createdAt)
        case .actionTemplate(let def): return def.category
        case .actionCard(let card, _): return RelativeTime.string(from: card.createdAt)
        }
    }

    /// 正文（不带实时状态，用于历史列表）
    public var body: String {
        switch self {
        case .clip(let item): return item.body
        case .actionTemplate(let def): return def.parameter.map { $0.text($0.defaultValue) } ?? ""
        case .actionCard(let card, let def): return def.parameter.map { $0.text(card.instance.actionValue) } ?? ""
        }
    }

    /// 正文（带实时状态，用于面板卡片）
    public func body(state: ActionValue?) -> String {
        guard let def = definition else { return body }
        guard let parameter = def.parameter else { return "" }
        if let state { return parameter.text(state) }
        if case .actionCard(let card, _) = self { return parameter.text(card.instance.actionValue) }
        return parameter.text(parameter.defaultValue)
    }

    /// 底部说明
    public var footer: String {
        switch self {
        case .clip(let item): return item.footer
        case .actionTemplate(let def): return Self.footerText(for: def)
        case .actionCard(let card, _):
            return card.isPinned ? "已置顶 · 点击执行" : "点击执行"
        }
    }

    public static func footerText(for def: ActionDefinition) -> String {
        guard let parameter = def.parameter else { return "点击执行" }
        switch parameter.kind {
        case .toggle: return "点击切换"
        case .choice: return "点击选择"
        case .number: return "点击调整后执行"
        }
    }

    /// 搜索文本
    public var searchableText: String {
        switch self {
        case .clip(let item): return item.searchableText
        case .actionTemplate(let def): return ([def.title, def.category] + def.keywords).joined(separator: "\n")
        case .actionCard(let card, let def):
            return ([def.title, def.category] + def.keywords + [def.parameter.map { $0.text(card.instance.actionValue) } ?? ""])
                .joined(separator: "\n")
        }
    }
}

/// 鼠标点击卡片的语义：Linux 式「单击选中、双击复制」。
public enum CardClickIntent: Equatable, Sendable {
    case select
    case copy
    case activate
}

extension CardEntry {
    /// 内容卡片双击复制；动作卡片没有可复制的正文，双击按「执行」处理
    public func clickIntent(doubleClick: Bool) -> CardClickIntent {
        guard doubleClick else { return .select }
        return isAction ? .activate : .copy
    }
}

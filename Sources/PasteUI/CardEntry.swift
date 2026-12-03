import Foundation
import PasteCore
import PasteInfra

/// 面板里展示的统一卡片：内容卡片 / 动作模板 / 执行过的动作卡片
public enum CardEntry: Identifiable, Hashable {
    case clip(ClipItem)
    /// 模块提供的动作模板，始终可见（如「音量」），打开后调整参数再执行
    case actionTemplate(ActionDefinition)
    /// 历史里的动作卡片，点击即按记录的参数再次执行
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

    /// 正文
    public var body: String {
        switch self {
        case .clip(let item): return item.body
        case .actionTemplate(let def): return def.parameter.map { $0.formatted($0.defaultValue) } ?? ""
        case .actionCard(let card, let def): return def.parameter.flatMap { card.instance.value.map($0.formatted) } ?? ""
        }
    }

    /// 底部说明
    public var footer: String {
        switch self {
        case .clip(let item): return item.footer
        case .actionTemplate: return "点击调整后执行"
        case .actionCard(let card, let def):
            return card.isPinned ? "已置顶 · 点击执行" : "点击执行"
        }
    }

    /// 搜索文本
    public var searchableText: String {
        switch self {
        case .clip(let item): return item.searchableText
        case .actionTemplate(let def): return ([def.title, def.category] + def.keywords).joined(separator: "\n")
        case .actionCard(let card, let def):
            return ([def.title, def.category] + def.keywords + [def.parameter.flatMap { card.instance.value.map($0.formatted) } ?? ""])
                .joined(separator: "\n")
        }
    }
}

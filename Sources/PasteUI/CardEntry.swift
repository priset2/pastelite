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

    /// 粘贴过的次数（只有内容卡片有）
    public var timesUsed: Int {
        if case .clip(let item) = self { return item.timesUsed }
        return 0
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

    /// 界面上展示的正文：Secret 卡片默认遮罩。
    /// 列表、队列、首页一律用它——`body` 是明文，只在真正要写出内容时才取。
    public var displayBody: String {
        switch self {
        case .clip(let item): return item.displayBody
        case .actionTemplate(let def): return def.parameter.map { $0.text($0.defaultValue) } ?? ""
        case .actionCard(let card, let def): return def.parameter.map { $0.text(card.instance.actionValue) } ?? ""
        }
    }

    /// 能否以文件形式粘贴：图片、有文字的文本 / 富文本
    public var canPasteAsFile: Bool {
        guard case .clip(let item) = self else { return false }
        switch item.kind {
        case .image:
            return item.imageFileName != nil
        case .text:
            return !(item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .richText:
            return !(item.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || item.richTextData != nil || item.htmlData != nil
        case .link, .pdf:
            return true
        default:
            return false
        }
    }

    /// 能不能「保存到指定目录」：有文件形态的卡片可以；文件卡片只要文件还在，就把文件本身拷过去
    public var canSaveToDisk: Bool {
        if canPasteAsFile { return true }
        guard case .clip(let item) = self, item.kind == .file else { return false }
        return item.filePaths.contains { FileManager.default.fileExists(atPath: $0) }
    }

    /// 二维码里要放的内容：链接放地址，其余放纯文本；没有可放的内容时为 nil
    public var qrCodeText: String? {
        guard case .clip(let item) = self else { return nil }
        let text: String?
        switch item.kind {
        case .link: text = item.urlString ?? item.text
        case .text, .richText: text = item.text
        default: text = nil
        }
        guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return text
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
        case .actionTemplate(let def): return def.category
        case .actionCard(let card, let def):
            return card.isPinned ? "已置顶 · \(def.category)" : def.category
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
    /// 内容卡片双击复制；动作卡片没有可复制的正文，双击按「执行」处理。
    ///
    /// - Parameters:
    ///   - singleClickPastes: 设置里开了「单击直接粘贴」。内容卡片单击即粘贴；
    ///     ⌘ / ⇧ 点选仍走多选，动作卡片仍是「单击选中、双击执行」。
    ///   - extending: 这次点击按着 ⌘ 或 ⇧
    public func clickIntent(doubleClick: Bool, singleClickPastes: Bool = false, extending: Bool = false) -> CardClickIntent {
        if doubleClick { return isAction ? .activate : .copy }
        if singleClickPastes, !isAction, !extending { return .activate }
        return .select
    }
}

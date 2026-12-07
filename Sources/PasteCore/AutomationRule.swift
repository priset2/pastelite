import Foundation

/// 规则的作用方向：复制进来时 / 粘贴出去时
public enum RuleDirection: String, Codable, CaseIterable, Sendable {
    case capture
    case paste

    public var title: String {
        switch self {
        case .capture: return "复制时"
        case .paste: return "粘贴时"
        }
    }

    public var detail: String {
        switch self {
        case .capture: return "内容进入 PasteLite 时（打分类、去格式、不记录）"
        case .paste: return "内容粘到目标应用时（纯文本、去空白）"
        }
    }
}

/// 规则动作
public enum RuleAction: String, Codable, CaseIterable, Sendable {
    /// 归入某个分类（仅复制时）
    case assignCategory
    /// 转为纯文本：复制时丢掉富文本格式，粘贴时只写文本
    case plainText
    /// 去掉首尾空白
    case trimWhitespace
    /// 标记为 Secret：正文遮罩、落盘加密、不参与同步（仅复制时）
    case markSecret
    /// 不记录：内容根本不进入历史（仅复制时）
    case ignore

    public var title: String {
        switch self {
        case .assignCategory: return "归入分类"
        case .plainText: return "转为纯文本"
        case .trimWhitespace: return "去除首尾空白"
        case .markSecret: return "标记为 Secret"
        case .ignore: return "不记录"
        }
    }

    public var detail: String {
        switch self {
        case .assignCategory: return "自动放进指定板块"
        case .plainText: return "去掉富文本格式"
        case .trimWhitespace: return "去掉首尾空格和换行"
        case .markSecret: return "正文遮罩，复制或粘贴前需要验证"
        case .ignore: return "这段内容不会进入历史"
        }
    }

    /// 某个方向支持的动作。「不记录」最激进，排在最后
    public static func actions(for direction: RuleDirection) -> [RuleAction] {
        switch direction {
        case .capture: return [.assignCategory, .plainText, .trimWhitespace, .markSecret, .ignore]
        case .paste: return [.plainText, .trimWhitespace]
        }
    }
}

/// 规则匹配的应用
public struct AppTarget: Codable, Hashable, Sendable {
    /// Bundle ID 精确匹配（可多个，iTerm2 与终端可以共用一条规则）
    public var bundleIDs: [String]
    /// 应用名包含（不区分大小写）；应对 Bundle ID 不确定的应用，如「豆包」
    public var nameContains: String

    public init(bundleIDs: [String] = [], nameContains: String = "") {
        self.bundleIDs = bundleIDs
        self.nameContains = nameContains
    }

    /// 空白规则不匹配任何应用，避免「忘了填」变成全局生效
    public var isEmpty: Bool {
        bundleIDs.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty }
            && nameContains.trimmingCharacters(in: .whitespaces).isEmpty
    }

    public func matches(bundleID: String?, appName: String?) -> Bool {
        if isEmpty { return false }
        if let bundleID {
            let normalized = bundleID.lowercased()
            if bundleIDs.contains(where: { !$0.isEmpty && $0.lowercased() == normalized }) { return true }
        }
        let needle = nameContains.trimmingCharacters(in: .whitespaces)
        if !needle.isEmpty, let appName,
           appName.localizedCaseInsensitiveContains(needle) { return true }
        return false
    }

    /// 给界面看的一句话
    public var summary: String {
        var parts: [String] = []
        let names = bundleIDs.filter { !$0.isEmpty }
        if !names.isEmpty { parts.append(names.joined(separator: " / ")) }
        let needle = nameContains.trimmingCharacters(in: .whitespaces)
        if !needle.isEmpty { parts.append("名称含「\(needle)」") }
        return parts.isEmpty ? "未指定应用" : parts.joined(separator: " · ")
    }
}

/// 一条自动化规则：某个应用（或所有应用）的某类内容，进来或出去时自动处理
public struct AutomationRule: Identifiable, Hashable, Codable, Sendable {
    public let id: String
    public var name: String
    public var isEnabled: Bool
    public var direction: RuleDirection
    public var target: AppTarget
    /// 不限定应用，对所有来源生效。旧数据没有这个字段，解码为 false
    public var appliesToAllApps: Bool?
    /// 适用类型；空表示全部
    public var kinds: [ClipKind]
    /// 只有正文匹配这个正则时才命中；nil 或空表示不看内容
    public var contentRegex: String?
    public var action: RuleAction
    /// assignCategory 时使用
    public var categoryID: String?
    public var createdAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        isEnabled: Bool = true,
        direction: RuleDirection,
        target: AppTarget,
        kinds: [ClipKind] = [],
        action: RuleAction,
        categoryID: String? = nil,
        contentRegex: String? = nil,
        appliesToAllApps: Bool? = nil,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.direction = direction
        self.target = target
        self.appliesToAllApps = appliesToAllApps
        self.kinds = kinds
        self.contentRegex = contentRegex
        self.action = action
        self.categoryID = categoryID
        self.createdAt = createdAt
    }

    /// 是否对所有应用生效
    public var isGlobal: Bool { appliesToAllApps ?? false }

    /// 内容正则是否能编译。写错了的规则不会命中任何内容，界面据此提示
    public var isContentRegexValid: Bool {
        guard let contentRegex, !contentRegex.isEmpty else { return true }
        return (try? NSRegularExpression(pattern: contentRegex)) != nil
    }

    /// 规则是否填完整：有名字，应用范围明确，正则合法，动作所需的参数齐全
    public var isUsable: Bool {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        if target.isEmpty, !isGlobal { return false }
        guard isContentRegexValid else { return false }
        if action == .assignCategory, categoryID == nil { return false }
        return true
    }

    /// - Parameter content: 用来匹配内容正则的正文；规则没写正则时忽略
    public func matches(kind: ClipKind, bundleID: String?, appName: String?, content: String? = nil) -> Bool {
        guard isEnabled else { return false }
        guard kinds.isEmpty || kinds.contains(kind) else { return false }
        // 应用：要么明确对所有应用生效，要么命中了指定的应用
        if target.isEmpty {
            guard isGlobal else { return false }
        } else if !target.matches(bundleID: bundleID, appName: appName) {
            return false
        }
        if let contentRegex, !contentRegex.isEmpty,
           content?.range(of: contentRegex, options: .regularExpression) == nil {
            return false
        }
        return true
    }

    /// 界面副标题
    public func summary(categoryName: String?) -> String {
        var parts = [direction.title, target.isEmpty && isGlobal ? "所有应用" : target.summary]
        if !kinds.isEmpty {
            parts.append(kinds.map(\.title).joined(separator: "/"))
        }
        if let contentRegex, !contentRegex.isEmpty {
            parts.append("内容匹配 /\(contentRegex)/")
        }
        switch action {
        case .assignCategory:
            parts.append("→ 归入「\(categoryName ?? "未选择分类")」")
        case .plainText:
            parts.append("→ 纯文本")
        case .trimWhitespace:
            parts.append("→ 去首尾空白")
        case .markSecret:
            parts.append("→ 标记为 Secret")
        case .ignore:
            parts.append("→ 不记录")
        }
        return parts.joined(separator: " · ")
    }
}

/// 规则执行器：纯函数，便于测试。
public enum RuleEngine {
    /// 复制进 PasteLite 时按规则改写条目（打分类、去格式、去空白、标记 Secret）
    public static func applyCapture(
        _ item: ClipItem,
        bundleID: String?,
        appName: String?,
        rules: [AutomationRule]
    ) -> ClipItem {
        var result = item
        for rule in rules
        where rule.direction == .capture
            && rule.matches(kind: item.kind, bundleID: bundleID, appName: appName, content: content(of: item)) {
            switch rule.action {
            case .assignCategory:
                guard let categoryID = rule.categoryID else { continue }
                var ids = result.categoryList
                if !ids.contains(categoryID) { ids.append(categoryID) }
                result.categoryIDs = ids
            case .plainText:
                if result.kind == .richText {
                    let plain = result.text ?? ""
                    result.text = plain
                    result.richTextData = nil
                    result.htmlData = nil
                    result.kind = ClipKindClassifier.classify(plain)
                }
            case .trimWhitespace:
                if let text = result.text {
                    result.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if let url = result.urlString {
                    result.urlString = url.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case .markSecret:
                result.isSecret = true
            case .ignore:
                // 拦截由 isIgnored 负责；调用方没先判断时这里保持原样
                break
            }
        }
        return result
    }

    /// 是否命中了「不记录」规则。命中则这段内容不应进入历史。
    public static func isIgnored(
        _ item: ClipItem,
        bundleID: String?,
        appName: String?,
        rules: [AutomationRule]
    ) -> Bool {
        rules.contains { rule in
            rule.direction == .capture && rule.action == .ignore
                && rule.matches(kind: item.kind, bundleID: bundleID, appName: appName, content: content(of: item))
        }
    }

    /// 粘贴时按目标应用决定怎么写剪贴板
    /// - Returns: 改写后的条目（可能被 trim）与是否强制纯文本
    public static func preparePaste(
        _ item: ClipItem,
        plainText: Bool,
        bundleID: String?,
        appName: String?,
        rules: [AutomationRule]
    ) -> (item: ClipItem, plainText: Bool) {
        var result = item
        var forcePlain = plainText
        for rule in rules
        where rule.direction == .paste
            && rule.matches(kind: item.kind, bundleID: bundleID, appName: appName, content: content(of: item)) {
            switch rule.action {
            case .plainText:
                forcePlain = true
                if result.kind == .richText { result.kind = .text }
            case .trimWhitespace:
                if let text = result.text {
                    result.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            case .assignCategory, .markSecret, .ignore:
                break
            }
        }
        return (result, forcePlain)
    }

    /// 用来匹配内容正则的正文：正文本身，加上图片上识别出的文字。
    /// 没有识别文字时不要多拼一个换行——否则 `^\d{6}$` 这类带结尾锚点的规则永远命不中。
    static func content(of item: ClipItem) -> String {
        guard let ocr = item.ocrText, !ocr.isEmpty else { return item.body }
        return item.body + "\n" + ocr
    }
}

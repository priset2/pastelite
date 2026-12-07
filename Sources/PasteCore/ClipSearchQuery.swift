import Foundation

/// 面板搜索语法：自由文本 + kind:/app:/before:/after:/pinned: 操作符。
/// 例：`kind:image app:豆包 before:2026-12-01 发票`
public struct ClipSearchQuery: Equatable, Sendable {
    public var text: String = ""
    public var kinds: Set<ClipKind> = []
    public var appNeedle: String?
    public var before: Date?
    public var after: Date?
    public var pinnedOnly = false
    public var snippetsOnly = false
    /// 出现无法识别的操作符时，原样留在 text 里参与全文搜索
    public var hasClipConstraint: Bool {
        !kinds.isEmpty || appNeedle != nil || before != nil || after != nil || pinnedOnly || snippetsOnly
    }

    public init() {}

    public static func parse(_ raw: String, now: Date = Date(), calendar: Calendar = .current) -> ClipSearchQuery {
        var query = ClipSearchQuery()
        var textParts: [String] = []
        for token in tokenize(raw) {
            guard let colon = token.firstIndex(of: ":"), colon != token.startIndex else {
                textParts.append(token)
                continue
            }
            let key = String(token[..<colon]).lowercased()
            var value = String(token[token.index(after: colon)...])
            if value.hasPrefix("\""), value.hasSuffix("\""), value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            switch key {
            case "kind", "type":
                if let kind = ClipKind(rawValue: trimmed.lowercased()) {
                    query.kinds.insert(kind)
                } else {
                    textParts.append(token)
                }
            case "app", "source", "应用":
                if trimmed.isEmpty { textParts.append(token) } else { query.appNeedle = trimmed }
            case "before", "前":
                if let date = parseDate(trimmed, now: now, calendar: calendar, endOfDay: true) {
                    query.before = date
                } else { textParts.append(token) }
            case "after", "后":
                if let date = parseDate(trimmed, now: now, calendar: calendar, endOfDay: false) {
                    query.after = date
                } else { textParts.append(token) }
            case "pinned", "置顶":
                if ["1", "true", "yes", "是"].contains(trimmed.lowercased()) {
                    query.pinnedOnly = true
                } else if ["0", "false", "no", "否"].contains(trimmed.lowercased()) {
                    query.pinnedOnly = false
                } else { textParts.append(token) }
            case "snippet", "片段":
                if ["1", "true", "yes", "是"].contains(trimmed.lowercased()) {
                    query.snippetsOnly = true
                } else { textParts.append(token) }
            default:
                textParts.append(token)
            }
        }
        query.text = textParts.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return query
    }

    public func matches(_ item: ClipItem) -> Bool {
        if !kinds.isEmpty, !kinds.contains(item.kind) { return false }
        if pinnedOnly, !item.isPinned { return false }
        if snippetsOnly, !item.snippet { return false }
        if let appNeedle {
            let needle = appNeedle.lowercased()
            let haystack = [item.sourceName ?? "", item.sourceBundleID ?? ""].joined(separator: " ").lowercased()
            if !haystack.contains(needle) { return false }
        }
        if let before, item.createdAt >= before { return false }
        if let after, item.createdAt < after { return false }
        if !text.isEmpty, !Self.matchesTerms(text, in: item.searchableText) { return false }
        return true
    }

    /// 只用于动作卡片：有内容卡片专属筛选时直接排除；否则按自由文本匹配
    public func matchesAction(searchableText: String) -> Bool {
        if hasClipConstraint { return false }
        guard !text.isEmpty else { return true }
        return Self.matchesTerms(text, in: searchableText)
    }

    /// 自由文本按空白拆词，每个词都要命中（「发票 2026」能搜到「2026年发票」）；引号里的词组算一个词
    static func matchesTerms(_ text: String, in haystack: String) -> Bool {
        let lowered = haystack.lowercased()
        return terms(in: text).allSatisfy { lowered.contains($0) }
    }

    static func terms(in text: String) -> [String] {
        tokenize(text).map { token in
            var token = token
            while token.hasPrefix("\"") || token.hasPrefix("“") { token.removeFirst() }
            while token.hasSuffix("\"") || token.hasSuffix("”") { token.removeLast() }
            return token.lowercased()
        }.filter { !$0.isEmpty }
    }

    // MARK: - 解析辅助

    /// 按空白切词，但保留英文/中文引号里的空格
    private static func tokenize(_ raw: String) -> [String] {
        var tokens: [String] = []
        var current = ""
        var quote: Character?
        for char in raw {
            if char == "\"" || char == "“" || char == "”" {
                current.append(char)
                if quote == nil { quote = char } else { quote = nil }
                continue
            }
            if char.isWhitespace, quote == nil {
                if !current.isEmpty { tokens.append(current); current = "" }
            } else {
                current.append(char)
            }
        }
        if !current.isEmpty { tokens.append(current) }
        return tokens
    }

    private static func parseDate(_ raw: String, now: Date, calendar: Calendar, endOfDay: Bool) -> Date? {
        let value = raw.lowercased()
        if value == "today" || value == "今天" {
            return endOfDay ? calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) : calendar.startOfDay(for: now)
        }
        if value == "yesterday" || value == "昨天" {
            guard let start = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now)) else { return nil }
            return endOfDay ? calendar.date(byAdding: .day, value: 1, to: start) : start
        }
        if value.hasSuffix("d"), let days = Int(value.dropLast()) {
            guard let start = calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: now)) else { return nil }
            return endOfDay ? calendar.date(byAdding: .day, value: 1, to: start) : start
        }
        let formats = ["yyyy-MM-dd", "yyyy/MM/dd", "yyyy.MM.dd", "MM-dd"]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) {
                var components = calendar.dateComponents([.year, .month, .day], from: date)
                if format == "MM-dd" { components.year = calendar.component(.year, from: now) }
                guard let day = calendar.date(from: components) else { return nil }
                return endOfDay ? calendar.date(byAdding: .day, value: 1, to: day) : day
            }
        }
        return nil
    }
}

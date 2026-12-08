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

    /// 命中结果：相关度，以及正文里该高亮的区间（下标按字符计，左闭右开）
    public struct Match: Sendable, Equatable {
        public let score: Int
        /// 每个词都是精确命中，没有动用拼音或容错
        public let allExact: Bool
        public let ranges: [Range<Int>]
    }

    /// 不命中返回 nil。一个词可以用三种方式命中，分数依次降低：精确子串 > 拼音 > 容错（打错字）。
    /// 拼音匹配全拼（fapiao）和首字母（fp）；容错允许 4 个字以上的词有 1–2 处增删改
    public func match(for item: ClipItem, cache: SearchIndexCache = .shared) -> Match? {
        if !kinds.isEmpty, !kinds.contains(item.kind) { return nil }
        if pinnedOnly, !item.isPinned { return nil }
        if snippetsOnly, !item.snippet { return nil }
        if let appNeedle, !Self.appMatches(appNeedle, item: item, cache: cache) { return nil }
        if let before, item.createdAt >= before { return nil }
        if let after, item.createdAt < after { return nil }
        let terms = Self.matchingTerms(in: text)
        // 搜索词只剩单个字母（比如正在打拼音、刚敲了第一个键）：不算搜索，整列照常显示
        guard !terms.isEmpty else { return Match(score: 0, allExact: true, ranges: []) }
        return Self.match(terms: terms, in: cache.index(for: item))
    }

    public func matches(_ item: ClipItem) -> Bool {
        match(for: item) != nil
    }

    /// 只用于动作卡片：有内容卡片专属筛选时直接排除；否则按自由文本匹配
    public func matchesAction(searchableText: String) -> Bool {
        matchAction(searchableText: searchableText) != nil
    }

    /// 只用于动作卡片：有内容卡片专属筛选时直接排除；否则按自由文本匹配。
    ///
    /// 动作卡片的词很短（「AI」「chat」「蓝牙」），要求和内容卡片一样松的话，打字的第一、二个字母
    /// 就会让动作卡片挤满整个列表：`a` 命中「AI」，`c`、`h` 命中「chat」。所以按整行匹配：
    /// - `searchableText` 的一行是一个词（标题、分类、一个关键词），不能跨行拼出一个词来；
    ///   「mh」是「模型」的 m 加「chatbox」的 h，不算
    /// - 不到三个字母的英文词要落在一个英文单词的开头：「ai」命中「AI 对话」，不命中「maintain」
    public func matchAction(searchableText: String) -> Match? {
        if hasClipConstraint { return nil }
        let terms = Self.matchingTerms(in: text)
        guard !terms.isEmpty else { return Match(score: 0, allExact: true, ranges: []) }
        let lines = searchableText.split(separator: "\n", omittingEmptySubsequences: true)
            .map { ClipSearchIndex(text: String($0), bodyLength: 0) }
        var score = 0
        var allExact = true
        for term in terms {
            // 这一个词在任意一行里命中就行；一行都不命中，这张卡片就不出现
            let needle = Array(term)
            let wordStart = needle.allSatisfy { $0.isASCII && $0.isLetter } && needle.count < 3
            let hits = lines.compactMap { Self.hit(term, in: $0, requireWordStart: wordStart) }
            guard let best = hits.max(by: { $0.score < $1.score }) else { return nil }
            score += best.score
            allExact = allExact && best.exact
        }
        return Match(score: score, allExact: allExact, ranges: [])
    }

    /// 来源应用按名字、拼音首字母或 bundle id 匹配：`app:db` 能找到豆包
    static func appMatches(_ appNeedle: String, item: ClipItem, cache: SearchIndexCache) -> Bool {
        let needle = appNeedle.lowercased()
        if (item.sourceBundleID ?? "").lowercased().contains(needle) { return true }
        guard let name = item.sourceName, !name.isEmpty else { return false }
        let index = ClipSearchIndex(text: name)
        return Self.hit(needle, in: index) != nil
    }

    /// 自由文本按空白拆词，每个词都要命中（「发票 2026」能搜到「2026年发票」）；引号里的词组算一个词
    static func match(terms: [String], in index: ClipSearchIndex) -> Match? {
        guard !terms.isEmpty else { return nil }
        var score = 0
        var allExact = true
        var ranges: [Range<Int>] = []
        for term in terms {
            guard let hit = hit(term, in: index) else { return nil }
            score += hit.score
            allExact = allExact && hit.exact
            if let range = hit.range { ranges.append(range) }
        }
        return Match(score: score, allExact: allExact, ranges: Self.merged(ranges, limit: index.bodyLength))
    }

    static func matchesTerms(_ text: String, in haystack: String) -> Bool {
        match(terms: terms(in: text), in: ClipSearchIndex(text: haystack)) != nil
    }

    /// 一个词在索引里的命中情况：分数、是否精确命中、正文里的区间（拼音命中定位不到正文，区间为 nil）
    /// - Parameter requireWordStart: 命中的位置必须是一个英文单词的开头（前面是行首、空白或标点）
    static func hit(_ term: String, in index: ClipSearchIndex,
                    requireWordStart: Bool = false) -> (score: Int, exact: Bool, range: Range<Int>?)? {
        let needle = Array(term)
        guard !needle.isEmpty else { return nil }
        // 要求落在单词开头的，落不到就直接不命中：不再退回去做子串、拼音匹配
        if requireWordStart {
            // 汉字的词没有英文单词的开头，按拼音算开头：全拼的开头，或者整个词的首字母
            if needle.allSatisfy({ $0.isASCII && $0.isLetter }), let pinyin = index.pinyin {
                if pinyin.joined.hasPrefix(term) { return (60, false, nil) }
                if pinyin.initials == term { return (45, false, nil) }
            }
            guard let range = wordStartRange(of: needle, in: index.chars) else { return nil }
            return (range.lowerBound == 0 ? 95 : 88, true, range)
        }
        if let range = firstRange(of: needle, in: index.chars) {
            var score = 80
            if range.lowerBound == 0 {
                score += 15
            } else if index.chars[range.lowerBound - 1].isWhitespace || index.chars[range.lowerBound - 1].isPunctuation {
                score += 8
            }
            return (score, true, range)
        }
        let isLatinWord = needle.allSatisfy { $0.isASCII && $0.isLetter }
        if isLatinWord, let pinyin = index.pinyin {
            if pinyin.joined.contains(term) { return (60, false, nil) }
            if needle.count >= 2, pinyin.initials.contains(term) { return (45, false, nil) }
        }
        // 打错字：4–7 个字的词允许 1 处增删改，更长的允许 2 处。再短的词容错只会带来噪音
        guard needle.count >= 4 else { return nil }
        let maxEdits = needle.count >= 8 ? 2 : 1
        guard needle.filter({ !index.alphabet.contains($0) }).count <= maxEdits else { return nil }
        guard let fuzzy = approximate(needle, in: index.chars, maxEdits: maxEdits) else { return nil }
        return (30 - fuzzy.edits * 6, false, fuzzy.range)
    }

    /// `needle` 第一次作为一个英文单词的开头出现的位置；没有就返回 nil
    static func wordStartRange(of needle: [Character], in text: [Character]) -> Range<Int>? {
        let n = text.count, m = needle.count
        guard m > 0, n >= m else { return nil }
        for start in 0...(n - m) {
            // 前面紧挨着字母或数字的，是单词中间（「chat」里的「ha」），不算开头
            if start > 0, let before = text[start - 1].unicodeScalars.first, CharacterSet.alphanumerics.contains(before) { continue }
            if text[start..<start + m].elementsEqual(needle) { return start..<start + m }
        }
        return nil
    }

    /// `needle` 作为 `text` 的近似子串出现，允许最多 `maxEdits` 次增删改。
    /// 返回编辑次数最少的一次（次数相同取长度最接近原词的，再取最靠前的）；没有就返回 nil
    static func approximate(_ needle: [Character], in text: [Character],
                            maxEdits: Int) -> (edits: Int, range: Range<Int>)? {
        let m = needle.count
        guard m > 0, !text.isEmpty, maxEdits >= 0 else { return nil }
        var previous = Array(0...m)
        var previousStart = [Int](repeating: 0, count: m + 1)
        var current = [Int](repeating: 0, count: m + 1)
        var currentStart = [Int](repeating: 0, count: m + 1)
        var best: (edits: Int, range: Range<Int>)?
        for (i, char) in text.enumerated() {
            // 匹配可以从任何位置开始，所以第 0 行永远是 0
            current[0] = 0
            currentStart[0] = i + 1
            for j in 1...m {
                let substitute = previous[j - 1] + (needle[j - 1] == char ? 0 : 1)
                let delete = previous[j] + 1
                let insert = current[j - 1] + 1
                if substitute <= delete && substitute <= insert {
                    current[j] = substitute
                    currentStart[j] = previousStart[j - 1]
                } else if delete <= insert {
                    current[j] = delete
                    currentStart[j] = previousStart[j]
                } else {
                    current[j] = insert
                    currentStart[j] = currentStart[j - 1]
                }
            }
            let edits = current[m]
            guard edits <= maxEdits else {
                swap(&previous, &current)
                swap(&previousStart, &currentStart)
                continue
            }
            let range = currentStart[m]..<(i + 1)
            // 「pas」和「pass」跟「pasw」都只差一步：次数相同时取长度更接近原词的那一处，高亮才标在整词上
            let gap = range.count - m
            let better = best.map { edits < $0.edits || (edits == $0.edits && abs(gap) < abs($0.range.count - m)) } ?? true
            if better {
                best = (edits, range)
                // 不多不少正好一步不差：这就是精确出现，后面不会再有更好的
                if edits == 0 && gap == 0 { break }
            }
            swap(&previous, &current)
            swap(&previousStart, &currentStart)
        }
        return best
    }

    private static func firstRange(of needle: [Character], in text: [Character]) -> Range<Int>? {
        let n = text.count, m = needle.count
        guard m > 0, n >= m else { return nil }
        var start = 0
        while start + m <= n {
            if text[start] != needle[0] {
                start += 1
                continue
            }
            var offset = 1
            while offset < m, text[start + offset] == needle[offset] { offset += 1 }
            if offset == m { return start..<(start + m) }
            start += 1
        }
        return nil
    }

    /// 合并重叠的区间，并裁掉落到正文以外的部分（来源应用、OCR 文字里的命中不高亮）
    static func merged(_ ranges: [Range<Int>], limit: Int) -> [Range<Int>] {
        var result: [Range<Int>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let lowerBound = min(range.lowerBound, limit)
            let upperBound = min(range.upperBound, limit)
            guard lowerBound < upperBound else { continue }
            if let last = result.last, lowerBound <= last.upperBound {
                result[result.count - 1] = last.lowerBound..<max(last.upperBound, upperBound)
            } else {
                result.append(lowerBound..<upperBound)
            }
        }
        return result
    }

    /// 正文里该高亮的区间：精确命中的词；没精确命中时，取容错命中的那一处。
    /// 卡片每次重绘都会调用，只传可见的那几张卡片即可
    public static func highlightRanges(in body: String, terms: [String]) -> [Range<String.Index>] {
        guard !terms.isEmpty, !body.isEmpty else { return [] }
        let index = ClipSearchIndex(text: body)
        var ranges: [Range<Int>] = []
        for term in terms {
            if let hit = hit(term, in: index), let range = hit.range { ranges.append(range) }
        }
        let characters = Array(body)
        return merged(ranges, limit: characters.count).compactMap { range in
            guard range.upperBound <= characters.count else { return nil }
            let lower = body.index(body.startIndex, offsetBy: range.lowerBound)
            let upper = body.index(body.startIndex, offsetBy: range.upperBound)
            return lower..<upper
        }
    }

    /// 把自由文本拆成搜索词（小写，去掉引号）。卡片高亮也用它
    public static func terms(in text: String) -> [String] {
        tokenize(text).map { token in
            var token = token
            while token.hasPrefix("\"") || token.hasPrefix("“") { token.removeFirst() }
            while token.hasSuffix("\"") || token.hasSuffix("”") { token.removeLast() }
            return token.lowercased()
        }.filter { !$0.isEmpty }
    }

    /// 拿去匹配、高亮的词：丢掉单个的英文字母。
    /// 一个字母在什么里都能找到（`a` 在「AI」里、`h` 在「chat」里），只会把不相关的卡片翻出来；
    /// 用输入法打拼音时，第一个字母更只是个开头。中文的单字照常算一个词
    public static func matchingTerms(in text: String) -> [String] {
        terms(in: text).filter { !($0.count == 1 && $0.allSatisfy { $0.isASCII && $0.isLetter }) }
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

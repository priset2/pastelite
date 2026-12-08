import Foundation

/// 中文 → 拼音（全拼与首字母），给搜索用。走 Foundation 自带的 Han-Latin 音译，不依赖第三方库。
/// 繁体同样能转（「發票」→ fa piao）。多音字取 ICU 的默认读音。
public enum Pinyin {
    public struct Form: Sendable, Equatable {
        /// 全拼连写：xiaomingqingbahetongfageiwo
        public let joined: String
        /// 首字母：xmqbhtfgw
        public let initials: String
    }

    /// 参与音译的最大字符数。长文本只有开头部分值得按拼音找，也免得一条几千字的卡片拖慢整次搜索
    public static let maxCharacters = 240

    /// 文本里没有汉字时返回 nil，省掉一次音译
    public static func form(of text: String) -> Form? {
        guard text.contains(where: \.isIdeographic) else { return nil }
        let source = String(text.prefix(maxCharacters))
        let latin = source.applyingTransform(StringTransform("Han-Latin"), reverse: false)?
            .applyingTransform(.stripDiacritics, reverse: false)
        guard let latin, !latin.isEmpty else { return nil }
        let tokens = latin.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !tokens.isEmpty else { return nil }
        return Form(joined: tokens.joined(),
                    initials: tokens.compactMap(\.first).map(String.init).joined())
    }
}

extension Character {
    /// 是否是汉字（CJK 统一表意文字及扩展区）
    var isIdeographic: Bool {
        unicodeScalars.first?.properties.isIdeographic ?? false
    }
}

/// 一张卡片的搜索索引：小写全文、拼音、首字母。算一次就缓存——
/// 一条长文本的拼音要几毫秒，每敲一个字都把整段历史重算一遍会卡住输入。
public struct ClipSearchIndex: Sendable {
    /// `chars` 里前面多少个字符属于正文；高亮只落在这段里
    public let bodyLength: Int
    let chars: [Character]
    let pinyin: Pinyin.Form?
    /// 出现过的字符。跑容错匹配之前先用它排除明显不含这些字的卡片
    let alphabet: Set<Character>

    /// - Parameter bodyLength: 正文在 `text` 里占的长度；传 nil 表示整段都是正文
    public init(text: String, bodyLength: Int? = nil) {
        let lowered = text.lowercased()
        chars = Array(lowered)
        self.bodyLength = min(bodyLength ?? chars.count, chars.count)
        pinyin = Pinyin.form(of: lowered)
        alphabet = Set(chars)
    }
}

/// 索引缓存，主线程读、后台队列预热，所以加了锁。
/// 键是卡片 id，值里带着当时的正文、OCR 文字和来源应用：任何一项变了就重算。
public final class SearchIndexCache: @unchecked Sendable {
    public static let shared = SearchIndexCache()

    private struct Entry {
        let text: String?
        let ocr: String?
        let source: String?
        let index: ClipSearchIndex
    }

    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]

    public init() {}

    /// 内容卡片的索引。Secret 卡片不带正文，`searchableText` 已经把它排除在外
    public func index(for item: ClipItem) -> ClipSearchIndex {
        lock.lock()
        if let entry = entries[item.id], entry.text == item.text, entry.ocr == item.ocrText,
           entry.source == item.sourceName {
            lock.unlock()
            return entry.index
        }
        lock.unlock()
        // 索引里存的是小写文本，正文长度也按小写算，个别字母小写后会变长
        let bodyLength = item.secret ? 0 : item.body.lowercased().count
        let index = ClipSearchIndex(text: item.searchableText, bodyLength: bodyLength)
        lock.lock()
        entries[item.id] = Entry(text: item.text, ocr: item.ocrText, source: item.sourceName, index: index)
        lock.unlock()
        return index
    }

    /// 后台预热：面板打开前把索引算好，第一次敲字就不用现算
    public func prewarm(_ items: [ClipItem]) {
        guard !items.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async { [self] in
            for item in items { _ = index(for: item) }
        }
    }

    public func removeAll() {
        lock.lock()
        entries.removeAll()
        lock.unlock()
    }
}

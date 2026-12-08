import PasteCore
import SwiftUI

/// 搜索命中的词，由面板放进环境里；卡片用它把正文里对应的地方标出来
private struct HighlightTermsKey: EnvironmentKey {
    static let defaultValue: [String] = []
}

extension EnvironmentValues {
    var highlightTerms: [String] {
        get { self[HighlightTermsKey.self] }
        set { self[HighlightTermsKey.self] = newValue }
    }
}

enum SearchHighlight {
    /// 命中的词加底色。没有搜索词时不带任何属性，渲染结果和普通 Text 完全一样
    static func attributed(_ text: String, terms: [String]) -> AttributedString {
        var result = AttributedString(text)
        guard !terms.isEmpty, !text.isEmpty else { return result }
        for range in ClipSearchQuery.highlightRanges(in: text, terms: terms) {
            guard let lower = AttributedString.Index(range.lowerBound, within: result),
                  let upper = AttributedString.Index(range.upperBound, within: result) else { continue }
            result[lower..<upper].backgroundColor = Color.accentColor.opacity(0.28)
            result[lower..<upper].foregroundColor = Color.primary
        }
        return result
    }

    /// 有搜索词时用带高亮的富文本，否则用普通文本
    static func text(_ string: String, terms: [String]) -> Text {
        terms.isEmpty ? Text(string) : Text(attributed(string, terms: terms))
    }
}

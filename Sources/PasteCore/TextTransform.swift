import Foundation

/// 粘贴前的轻量文本变换，全部是纯函数。
public enum TextTransform: String, CaseIterable, Codable, Sendable, Identifiable {
    case trim
    case stripHTML
    case collapseWhitespace
    case uppercase
    case lowercase
    case markdownQuote
    case markdownCode
    case jsonPretty
    case jsonMinify
    case urlDecode

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .trim: return "去掉首尾空白"
        case .stripHTML: return "去掉 HTML 标签"
        case .collapseWhitespace: return "合并多余空白"
        case .uppercase: return "转为大写"
        case .lowercase: return "转为小写"
        case .markdownQuote: return "Markdown 引用"
        case .markdownCode: return "Markdown 代码块"
        case .jsonPretty: return "JSON 格式化"
        case .jsonMinify: return "JSON 压缩"
        case .urlDecode: return "URL 解码"
        }
    }

    public func apply(to input: String) -> String {
        switch self {
        case .trim:
            return input.trimmingCharacters(in: .whitespacesAndNewlines)
        case .stripHTML:
            let withoutTags = input.replacingOccurrences(
                of: "<[^>]+>",
                with: "",
                options: .regularExpression
            )
            return withoutTags
                .replacingOccurrences(of: "&nbsp;", with: " ")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
        case .collapseWhitespace:
            return input
                .replacingOccurrences(of: "[\\t ]+", with: " ", options: .regularExpression)
                .replacingOccurrences(of: "\\n{3,}", with: "\n\n", options: .regularExpression)
        case .uppercase:
            return input.uppercased()
        case .lowercase:
            return input.lowercased()
        case .markdownQuote:
            return input.split(separator: "\n", omittingEmptySubsequences: false)
                .map { "> \($0)" }
                .joined(separator: "\n")
        case .markdownCode:
            return "```\n\(input)\n```"
        case .jsonPretty, .jsonMinify:
            guard let data = input.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data),
                  let output = try? JSONSerialization.data(
                    withJSONObject: object,
                    options: self == .jsonPretty ? [.prettyPrinted, .sortedKeys] : []
                  ),
                  let string = String(data: output, encoding: .utf8)
            else { return input }
            return string
        case .urlDecode:
            return input.removingPercentEncoding ?? input
        }
    }
}

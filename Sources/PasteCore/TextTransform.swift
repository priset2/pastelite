import CryptoKit
import Foundation

/// 粘贴前的轻量文本变换，全部是纯函数。
public enum TextTransform: String, CaseIterable, Codable, Sendable, Identifiable {
    case trim
    case stripHTML
    case collapseWhitespace
    case stripInvisible
    case uppercase
    case lowercase
    case camelCase
    case snakeCase
    case markdownQuote
    case markdownCode
    case jsonPretty
    case jsonMinify
    case jsonEscapeString
    case jsonUnescapeString
    case urlEncode
    case urlDecode
    case base64Encode
    case base64Decode
    case timestampToDate
    case cleanURL
    case sortLines
    case uniqueLines
    case removeEmptyLines
    case joinLines
    case kebabCase
    case titleCase
    case toSimplified
    case toTraditional
    case toHalfWidth
    case htmlEscape
    case htmlUnescape
    case shellQuote
    case md5
    case sha256

    public var id: String { rawValue }

    /// 菜单里的分组；同组的排在一起，组与组之间有分隔线
    public enum Group: CaseIterable, Sendable {
        case clean, casing, markup, encoding, date
    }

    public var group: Group {
        switch self {
        case .trim, .stripHTML, .collapseWhitespace, .stripInvisible, .cleanURL,
             .sortLines, .uniqueLines, .removeEmptyLines, .joinLines:
            return .clean
        case .uppercase, .lowercase, .camelCase, .snakeCase, .kebabCase, .titleCase,
             .toSimplified, .toTraditional, .toHalfWidth:
            return .casing
        case .markdownQuote, .markdownCode, .jsonPretty, .jsonMinify,
             .jsonEscapeString, .jsonUnescapeString, .htmlEscape, .htmlUnescape:
            return .markup
        case .urlEncode, .urlDecode, .base64Encode, .base64Decode, .shellQuote, .md5, .sha256:
            return .encoding
        case .timestampToDate: return .date
        }
    }

    /// 按分组排好的全部变换，界面直接按这个顺序渲染
    public static var grouped: [TextTransform] {
        Group.allCases.flatMap { group in allCases.filter { $0.group == group } }
    }

    public var title: String {
        switch self {
        case .trim: return "去掉首尾空白"
        case .stripHTML: return "去掉 HTML 标签"
        case .collapseWhitespace: return "合并多余空白"
        case .stripInvisible: return "去掉不可见字符"
        case .uppercase: return "转为大写"
        case .lowercase: return "转为小写"
        case .camelCase: return "驼峰命名 (camelCase)"
        case .snakeCase: return "下划线命名 (snake_case)"
        case .markdownQuote: return "Markdown 引用"
        case .markdownCode: return "Markdown 代码块"
        case .jsonPretty: return "JSON 格式化"
        case .jsonMinify: return "JSON 压缩"
        case .jsonEscapeString: return "转为 JSON 字符串"
        case .jsonUnescapeString: return "还原 JSON 字符串"
        case .urlEncode: return "URL 编码"
        case .urlDecode: return "URL 解码"
        case .base64Encode: return "Base64 编码"
        case .base64Decode: return "Base64 解码"
        case .timestampToDate: return "时间戳转日期"
        case .cleanURL: return "净化链接（去掉跟踪参数）"
        case .sortLines: return "行排序"
        case .uniqueLines: return "去掉重复行"
        case .removeEmptyLines: return "去掉空行"
        case .joinLines: return "合并为一行"
        case .kebabCase: return "短横线命名 (kebab-case)"
        case .titleCase: return "词首大写 (Title Case)"
        case .toSimplified: return "繁体转简体"
        case .toTraditional: return "简体转繁体"
        case .toHalfWidth: return "全角转半角"
        case .htmlEscape: return "HTML 实体转义"
        case .htmlUnescape: return "还原 HTML 实体"
        case .shellQuote: return "Shell 转义"
        case .md5: return "MD5 摘要"
        case .sha256: return "SHA-256 摘要"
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
        case .stripInvisible:
            // 零宽空格、零宽连接符、方向标记、BOM、软连字符：从网页或聊天软件复制过来时经常夹带
            return String(input.unicodeScalars.filter { !Self.invisibleCharacters.contains($0) })
        case .uppercase:
            return input.uppercased()
        case .lowercase:
            return input.lowercased()
        case .camelCase, .snakeCase, .kebabCase, .titleCase:
            // 逐行处理，保留原有的换行结构
            return input.split(separator: "\n", omittingEmptySubsequences: false)
                .map { Self.recase(String($0), style: self) }
                .joined(separator: "\n")
        case .markdownQuote:
            return input.split(separator: "\n", omittingEmptySubsequences: false)
                .map { "> \($0)" }
                .joined(separator: "\n")
        case .markdownCode:
            return "```\n\(input)\n```"
        case .jsonPretty, .jsonMinify:
            // 用保序的解析器：键的先后和数字写法原样保留，只调整空白
            guard let node = OrderedJSON.parse(input) else { return input }
            return OrderedJSON.render(node, pretty: self == .jsonPretty)
        case .jsonEscapeString:
            // 转义成一条 JSON 字符串字面量（含两侧引号）；中文原样保留，斜杠不转义
            guard let data = try? JSONSerialization.data(withJSONObject: [input], options: [.withoutEscapingSlashes]),
                  let array = String(data: data, encoding: .utf8),
                  array.hasPrefix("["), array.hasSuffix("]")
            else { return input }
            return String(array.dropFirst().dropLast())
        case .jsonUnescapeString:
            // 去掉两侧引号后按 JSON 字符串还原；不是合法的 JSON 字符串就原样返回
            let body = input.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            guard let object = try? JSONSerialization.jsonObject(with: Data("[\"\(body)\"]".utf8)) as? [String],
                  let text = object.first
            else { return input }
            return text
        case .urlEncode:
            // 只保留 RFC 3986 的未保留字符，适合放进查询参数的值
            let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            return input.addingPercentEncoding(withAllowedCharacters: unreserved) ?? input
        case .urlDecode:
            return input.removingPercentEncoding ?? input
        case .base64Encode:
            return Data(input.utf8).base64EncodedString()
        case .base64Decode:
            let compact = input.filter { !$0.isWhitespace }
            guard let data = Data(base64Encoded: compact), let text = String(data: data, encoding: .utf8) else {
                return input
            }
            return text
        case .timestampToDate:
            return Self.timestampString(from: input)
        case .cleanURL:
            return Self.cleanURL(input)
        case .sortLines, .uniqueLines, .removeEmptyLines, .joinLines:
            return Self.transformLines(input, style: self)
        case .toSimplified:
            return input.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? input
        case .toTraditional:
            return input.applyingTransform(StringTransform("Simplified-Traditional"), reverse: false) ?? input
        case .toHalfWidth:
            return Self.toHalfWidth(input)
        case .htmlEscape:
            return Self.escapeHTML(input)
        case .htmlUnescape:
            return Self.unescapeHTML(input)
        case .shellQuote:
            return "'" + input.replacingOccurrences(of: "'", with: "'\\''") + "'"
        case .md5:
            return Insecure.MD5.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        case .sha256:
            return SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        }
    }

    // MARK: - 辅助

    private static let invisibleCharacters: CharacterSet = {
        var set = CharacterSet()
        for scalar in [0x200B, 0x200C, 0x200D, 0x200E, 0x200F, 0x2060, 0x2061, 0x2062, 0x2063,
                       0x2064, 0xFEFF, 0x00AD, 0x180E] {
            set.insert(Unicode.Scalar(scalar)!)
        }
        return set
    }()

    /// 把一行文字拆成单词后重新拼接：驼峰、下划线、短横线，或词首大写
    static func recase(_ line: String, style: TextTransform) -> String {
        let words = Self.words(in: line)
        guard !words.isEmpty else { return line }
        switch style {
        case .camelCase:
            return words.enumerated()
                .map { $0.offset == 0 ? $0.element.lowercased() : $0.element.prefix(1).uppercased() + $0.element.dropFirst().lowercased() }
                .joined()
        case .snakeCase:
            return words.map { $0.lowercased() }.joined(separator: "_")
        case .kebabCase:
            return words.map { $0.lowercased() }.joined(separator: "-")
        default:
            return words.map { $0.prefix(1).uppercased() + $0.dropFirst().lowercased() }.joined(separator: " ")
        }
    }

    /// 按空白和常见分隔符拆词，再拆开驼峰与「数字接字母」的边界：
    /// `HTTPServer` → HTTP / Server，`v2Beta` → v2 / Beta，`hello_world` → hello / world
    static func words(in text: String) -> [String] {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "_-./|,;:()[]{}<>\"'"))
        var result: [String] = []
        for token in text.components(separatedBy: separators) where !token.isEmpty {
            var current = ""
            var previous: Character?
            var index = token.startIndex
            while index < token.endIndex {
                let char = token[index]
                let next = token.index(after: index)
                if let previous, !current.isEmpty {
                    let startsNewWord =
                        (char.isUppercase && (previous.isLowercase || previous.isNumber))
                        || (char.isUppercase && previous.isUppercase
                            && next < token.endIndex && token[next].isLowercase)
                        || (char.isLetter && previous.isNumber)
                    if startsNewWord {
                        result.append(current)
                        current = ""
                    }
                }
                current.append(char)
                previous = char
                index = next
            }
            if !current.isEmpty { result.append(current) }
        }
        return result
    }

    /// 10 位按秒、13 位按毫秒的时间戳转成本地时间；不是时间戳就原样返回
    static func timestampString(from input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (trimmed.count == 10 || trimmed.count == 13),
              trimmed.allSatisfy({ $0.isASCII && $0.isNumber }), let value = Double(trimmed) else {
            return input
        }
        let seconds = trimmed.count == 13 ? value / 1000 : value
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }
}

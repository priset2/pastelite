import CryptoKit
import Foundation

extension TextTransform {
    // MARK: - 链接净化

    /// 常见的跟踪参数：utm_*、spm、分享来源、各家广告平台的点击 id。
    /// 只去掉这些有明确跟踪含义的；from / source 这类可能有业务含义的参数不动
    static func isTrackingParameter(_ name: String) -> Bool {
        let lowered = name.lowercased()
        if lowered.hasPrefix("utm_") || lowered.hasPrefix("share_") || lowered.hasPrefix("spm") { return true }
        return ["fbclid", "gclid", "yclid", "twclid", "wbclid", "msclkid", "dclid", "igshid",
                "mc_cid", "mc_eid", "_hsenc", "_hsmi", "mkt_tok", "ref", "refsrc", "referrer",
                "is_from_webapp", "is_copy_url", "sender_device", "sender_web_id", "vd_source"]
            .contains(lowered)
    }

    /// 去掉链接里的跟踪参数；不是带协议的链接就原样返回
    static func cleanURL(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed), components.scheme != nil else { return input }
        let kept = (components.queryItems ?? []).filter { !isTrackingParameter($0.name) }
        components.queryItems = kept.isEmpty ? nil : kept
        return components.string ?? trimmed
    }

    // MARK: - 行

    /// 行级操作都保留「按行拆开再拼回去」的结构
    static func transformLines(_ input: String, style: TextTransform) -> String {
        let lines = input.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        switch style {
        case .sortLines:
            // 按系统习惯排序（中文按拼音）；比较结果相同的行保持原有先后
            return lines.enumerated()
                .sorted { lhs, rhs in
                    let order = lhs.element.localizedStandardCompare(rhs.element)
                    if order == .orderedSame { return lhs.offset < rhs.offset }
                    return order == .orderedAscending
                }
                .map(\.element)
                .joined(separator: "\n")
        case .uniqueLines:
            var seen: Set<String> = []
            return lines.filter { seen.insert($0).inserted }.joined(separator: "\n")
        case .removeEmptyLines:
            return lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: "\n")
        case .joinLines:
            return lines.map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        default:
            return input
        }
    }

    // MARK: - 字符与实体

    /// 全角的 ASCII 变体（ＡＢＣ１２３！？）和全角空格转成半角
    static func toHalfWidth(_ input: String) -> String {
        let scalars = input.unicodeScalars.map { scalar -> Unicode.Scalar in
            if (0xFF01...0xFF5E).contains(scalar.value) {
                return Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar
            }
            if scalar.value == 0x3000 { return " " }
            return scalar
        }
        return String(String.UnicodeScalarView(scalars))
    }

    static func escapeHTML(_ input: String) -> String {
        var output = ""
        output.reserveCapacity(input.count)
        for char in input {
            switch char {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            case "'": output += "&#39;"
            default: output.append(char)
            }
        }
        return output
    }

    /// 从网页复制来的文字里常见的具名实体
    private static let namedEntities: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}",
        "hellip": "…", "mdash": "—", "ndash": "–",
        "ldquo": "“", "rdquo": "”", "lsquo": "‘", "rsquo": "’",
        "copy": "©", "reg": "®", "trade": "™", "laquo": "«", "raquo": "»",
        "times": "×", "divide": "÷", "deg": "°", "plusmn": "±", "middot": "·", "bull": "•",
        "para": "¶", "sect": "§", "euro": "€", "pound": "£", "yen": "¥", "cent": "¢",
    ]

    static func unescapeHTML(_ input: String) -> String {
        guard input.contains("&") else { return input }
        var output = ""
        var rest = Substring(input)
        while let amp = rest.firstIndex(of: "&") {
            output += rest[..<amp]
            let after = rest.index(after: amp)
            if let semicolon = rest[after...].firstIndex(of: ";"),
               rest.distance(from: after, to: semicolon) <= 12,
               let decoded = entity(String(rest[after..<semicolon])) {
                output += decoded
                rest = rest[rest.index(after: semicolon)...]
                continue
            }
            output += "&"
            rest = rest[after...]
        }
        output += rest
        return output
    }

    /// `#123` `#x1F` 这样的数字实体，或上面表里的具名实体；认不出返回 nil（原样保留）
    private static func entity(_ name: String) -> String? {
        if name.hasPrefix("#") {
            let body = name.dropFirst()
            let value: UInt32?
            if body.hasPrefix("x") || body.hasPrefix("X") {
                value = UInt32(body.dropFirst(), radix: 16)
            } else {
                value = UInt32(body)
            }
            guard let value, let scalar = Unicode.Scalar(value) else { return nil }
            return String(Character(scalar))
        }
        return namedEntities[name] ?? namedEntities[name.lowercased()]
    }
}

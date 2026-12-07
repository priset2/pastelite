import Foundation

/// 从一段文本里找链接，并给出“去掉链接之后剩下什么”。
/// 纯链接列表可以自动拆成多张链接卡；夹在正文里的链接则保留原文，只在预览里提供提取入口。
public struct LinkExtraction: Sendable, Equatable {
    public let urls: [URL]
    /// 删掉链接、去掉首尾空白后的剩余文本
    public let residual: String

    public init(urls: [URL], residual: String) {
        self.urls = urls
        self.residual = residual
    }

    public var hasLinks: Bool { !urls.isEmpty }

    /// 整段内容除了链接只剩分隔符（换行、逗号、竖线等）
    public var isLinkList: Bool {
        guard urls.count >= 2 else { return false }
        return residual.unicodeScalars.allSatisfy { Self.separators.contains($0) }
    }

    private static let separators = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: ",，、;；|｜·•"))
}

public enum URLMiner {
    /// 支持识别并拆分的协议。mailto 等不算链接卡。
    private static let schemes: Set<String> = ["http", "https", "ftp"]

    public static func extract(from text: String) -> LinkExtraction {
        guard !text.isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        else { return LinkExtraction(urls: [], residual: text) }

        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        var urls: [URL] = []
        var accepted: [NSTextCheckingResult] = []
        var seen = Set<String>()

        for match in matches {
            guard let url = match.url,
                  let scheme = url.scheme?.lowercased(),
                  schemes.contains(scheme),
                  let host = url.host, !host.isEmpty
            else { continue }
            // 同一段文本里重复出现的 URL 只留一次
            guard seen.insert(url.absoluteString).inserted else { continue }
            urls.append(url)
            accepted.append(match)
        }

        var residual = text
        for match in accepted.reversed() {
            guard let range = Range(match.range, in: text) else { continue }
            residual.removeSubrange(range)
        }

        var cleaned = residual.trimmingCharacters(in: .whitespacesAndNewlines)
        // 抽掉中间的链接后常留下连续空格，收成一个，读起来才像正常句子
        cleaned = cleaned.replacingOccurrences(of: "[\\t ]{2,}", with: " ",
                                               options: .regularExpression)
        return LinkExtraction(urls: urls, residual: cleaned)
    }

    public static func links(in text: String) -> [URL] {
        extract(from: text).urls
    }

    public static func isLinkList(_ text: String) -> Bool {
        extract(from: text).isLinkList
    }
}

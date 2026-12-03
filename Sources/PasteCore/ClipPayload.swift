import Foundation

/// 从系统剪贴板读出的原始载荷，尚未落盘
public enum ClipPayload: Sendable {
    case text(String)
    case link(URL)
    case image(data: Data, width: Int, height: Int)
    case files([URL])

    public var kind: ClipKind {
        switch self {
        case .text: return .text
        case .link: return .link
        case .image: return .image
        case .files: return .file
        }
    }
}

/// 判断一段纯文本是否应被识别为链接
public enum ClipKindClassifier {
    private static let linkSchemes: Set<String> = ["http", "https", "ftp"]

    public static func classify(_ text: String) -> ClipKind {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              linkSchemes.contains(scheme),
              let host = url.host, !host.isEmpty
        else { return .text }
        return .link
    }
}

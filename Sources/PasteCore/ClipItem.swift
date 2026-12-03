import Foundation

/// 剪贴板条目类型
public enum ClipKind: String, Codable, Sendable, CaseIterable {
    case text
    case link
    case image
    case file

    /// 卡片头部显示的类型名
    public var title: String {
        switch self {
        case .text: return "文本"
        case .link: return "链接"
        case .image: return "图片"
        case .file: return "文件"
        }
    }
}

/// 一条剪贴板历史
public struct ClipItem: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let kind: ClipKind

    /// 文本内容（链接类型同时保存原始字符串）
    public var text: String?
    /// 链接地址
    public var urlString: String?

    /// 图片：存储在图片目录中的文件名及像素尺寸
    public var imageFileName: String?
    public var imageWidth: Int?
    public var imageHeight: Int?

    /// 文件：绝对路径列表
    public var filePaths: [String]

    /// 图片内容摘要（SHA-256），用于去重
    public var contentDigest: String?

    /// 来源应用
    public var sourceBundleID: String?
    public var sourceName: String?

    /// 置顶：不会被限额淘汰
    public var isPinned: Bool

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        kind: ClipKind,
        text: String? = nil,
        urlString: String? = nil,
        imageFileName: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        filePaths: [String] = [],
        contentDigest: String? = nil,
        sourceBundleID: String? = nil,
        sourceName: String? = nil,
        isPinned: Bool = false
    ) {
        self.id = id
        self.createdAt = createdAt
        self.kind = kind
        self.text = text
        self.urlString = urlString
        self.imageFileName = imageFileName
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.filePaths = filePaths
        self.contentDigest = contentDigest
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.isPinned = isPinned
    }

    /// 用于去重的内容指纹
    public var fingerprint: String {
        switch kind {
        case .text: return "text:" + (text ?? "")
        case .link: return "link:" + (urlString ?? text ?? "")
        case .image: return "image:" + (contentDigest ?? imageFileName ?? "")
        case .file: return "file:" + filePaths.joined(separator: "|")
        }
    }

    /// 卡片头部标题
    public var headline: String {
        switch kind {
        case .file:
            return filePaths.count == 1 ? "1 个文件" : "\(filePaths.count) 个文件"
        default:
            return kind.title
        }
    }

    /// 卡片正文（预览用）
    public var body: String {
        switch kind {
        case .text:
            return text ?? ""
        case .link:
            return urlString ?? text ?? ""
        case .image:
            return ""
        case .file:
            return filePaths.map { ($0 as NSString).lastPathComponent }.joined(separator: "\n")
        }
    }

    /// 卡片底部说明：字数 / 尺寸 / 文件所在目录
    public var footer: String {
        switch kind {
        case .text:
            let count = text?.count ?? 0
            return count > 0 ? "\(count) 个字符" : ""
        case .link:
            guard let urlString else { return "" }
            return URL(string: urlString)?.host ?? urlString
        case .image:
            if let w = imageWidth, let h = imageHeight { return "\(w) × \(h)" }
            return ""
        case .file:
            guard let first = filePaths.first else { return "" }
            return (first as NSString).deletingLastPathComponent
        }
    }

    /// 便于搜索的全文
    public var searchableText: String {
        [body, footer, sourceName ?? ""].joined(separator: "\n")
    }
}

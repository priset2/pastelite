import Foundation

/// 剪贴板条目类型
public enum ClipKind: String, Codable, Sendable, CaseIterable {
    case text
    case link
    case richText
    case color
    case image
    case pdf
    case file

    /// 卡片头部显示的类型名
    public var title: String {
        switch self {
        case .text: return "文本"
        case .link: return "链接"
        case .richText: return "富文本"
        case .color: return "颜色"
        case .image: return "图片"
        case .pdf: return "PDF"
        case .file: return "文件"
        }
    }

    /// 该类型是否可以跨设备同步（文件卡记录的是本机绝对路径，不可同步）
    public var isSyncable: Bool { self != .file }
}

/// 一条剪贴板历史
public struct ClipItem: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public var kind: ClipKind

    /// 文本内容（链接类型同时保存原始字符串）
    public var text: String?
    /// 链接地址
    public var urlString: String?

    /// 图片：存储在图片目录中的文件名及像素尺寸
    public var imageFileName: String?
    public var imageWidth: Int?
    public var imageHeight: Int?

    /// 富文本：保留的 RTF / HTML 原始数据，粘贴时原样还原
    public var richTextData: Data?
    public var htmlData: Data?
    /// 颜色：sRGB 十六进制，如 #FF8800
    public var colorHex: String?
    /// PDF：存储在图片目录中的文件名及页数
    public var pdfFileName: String?
    public var pdfPageCount: Int?

    /// 文件：绝对路径列表
    public var filePaths: [String]

    /// 图片内容摘要（SHA-256），用于去重
    public var contentDigest: String?

    /// 来源应用
    public var sourceBundleID: String?
    public var sourceName: String?

    /// 置顶：不会被限额淘汰
    public var isPinned: Bool

    /// 所属分类（可多选）。旧数据没有这个字段，解码为 nil
    public var categoryIDs: [String]?

    /// 图片 OCR 文本：后台用 Vision 识别后写回，参与搜索
    public var ocrText: String?

    /// Secret 卡片：卡片正文默认遮罩，复制/粘贴前验证身份
    public var isSecret: Bool?

    /// 文本片段：粘贴时展开 {date}、{time}、{clipboard} 等变量
    public var isSnippet: Bool?

    /// Secret 内容在磁盘上的 AES-GCM 密文；内存中解码后清空
    public var secretPayload: Data?

    /// 粘贴过的次数与最近一次粘贴的时间，用于「常用」排序。旧数据没有这两个字段
    public var useCount: Int?
    public var lastUsedAt: Date?

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        kind: ClipKind,
        text: String? = nil,
        urlString: String? = nil,
        imageFileName: String? = nil,
        imageWidth: Int? = nil,
        imageHeight: Int? = nil,
        richTextData: Data? = nil,
        htmlData: Data? = nil,
        colorHex: String? = nil,
        pdfFileName: String? = nil,
        pdfPageCount: Int? = nil,
        filePaths: [String] = [],
        contentDigest: String? = nil,
        sourceBundleID: String? = nil,
        sourceName: String? = nil,
        isPinned: Bool = false,
        categoryIDs: [String]? = nil,
        ocrText: String? = nil,
        isSecret: Bool? = nil,
        isSnippet: Bool? = nil,
        secretPayload: Data? = nil,
        useCount: Int? = nil,
        lastUsedAt: Date? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.kind = kind
        self.text = text
        self.urlString = urlString
        self.imageFileName = imageFileName
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.richTextData = richTextData
        self.htmlData = htmlData
        self.colorHex = colorHex
        self.pdfFileName = pdfFileName
        self.pdfPageCount = pdfPageCount
        self.filePaths = filePaths
        self.contentDigest = contentDigest
        self.sourceBundleID = sourceBundleID
        self.sourceName = sourceName
        self.isPinned = isPinned
        self.categoryIDs = categoryIDs
        self.ocrText = ocrText
        self.isSecret = isSecret
        self.isSnippet = isSnippet
        self.secretPayload = secretPayload
        self.useCount = useCount
        self.lastUsedAt = lastUsedAt
    }

    /// 非可选访问入口
    public var categoryList: [String] { categoryIDs ?? [] }
    public var secret: Bool { isSecret ?? false }
    public var snippet: Bool { isSnippet ?? false }
    public var timesUsed: Int { useCount ?? 0 }
    /// 卡片上可以展示的正文；Secret 卡片默认遮罩
    public var displayBody: String { secret ? "••••••••" : body }

    /// 片段变量展开：`{date}`、`{time}`、`{datetime}`、`{clipboard}`、`{uuid}` 等，见 `SnippetExpander`
    public func expandedSnippetText(clipboard: String?) -> String {
        guard snippet, let text else { return text ?? "" }
        return SnippetExpander.expand(text, clipboard: clipboard)
    }

    /// 与另一张卡片内容相同。和 `fingerprint` 相等价，但不拼字符串，
    /// 富文本不用每次把整段 RTF 做 base64，适合在去重时对整段历史逐条比较。
    public func hasSameContent(as other: ClipItem) -> Bool {
        guard kind == other.kind else { return false }
        switch kind {
        case .text:
            return text == other.text
        case .link:
            return (urlString ?? text) == (other.urlString ?? other.text)
        case .richText:
            if richTextData != nil || other.richTextData != nil { return richTextData == other.richTextData }
            if htmlData != nil || other.htmlData != nil { return htmlData == other.htmlData }
            return text == other.text
        case .color:
            return colorHex == other.colorHex
        case .image:
            return (contentDigest ?? imageFileName) == (other.contentDigest ?? other.imageFileName)
        case .pdf:
            return (contentDigest ?? pdfFileName) == (other.contentDigest ?? other.pdfFileName)
        case .file:
            return filePaths == other.filePaths
        }
    }

    /// 用于去重、同步与墓碑的内容指纹
    public var fingerprint: String {
        switch kind {
        case .text: return "text:" + (text ?? "")
        case .link: return "link:" + (urlString ?? text ?? "")
        case .richText: return "rich:" + (richTextData?.base64EncodedString() ?? htmlData?.base64EncodedString() ?? text ?? "")
        case .color: return "color:" + (colorHex ?? "")
        case .image: return "image:" + (contentDigest ?? imageFileName ?? "")
        case .pdf: return "pdf:" + (contentDigest ?? pdfFileName ?? "")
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
        case .richText:
            return text ?? ""
        case .color:
            return colorHex ?? ""
        case .image:
            return ""
        case .pdf:
            return pdfFileName.map { ($0 as NSString).lastPathComponent } ?? ""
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
        case .richText:
            let count = text?.count ?? 0
            return count > 0 ? "\(count) 个字符 · 保留格式" : "保留格式"
        case .color:
            return colorHex ?? ""
        case .image:
            if let w = imageWidth, let h = imageHeight { return "\(w) × \(h)" }
            return ""
        case .pdf:
            if let pages = pdfPageCount { return "\(pages) 页" }
            return "PDF 文档"
        case .file:
            guard let first = filePaths.first else { return "" }
            return (first as NSString).deletingLastPathComponent
        }
    }

    /// 便于搜索的全文；Secret 卡片不把正文交给搜索索引。
    /// 底部说明只取有意义的部分——字数统计要是也参与匹配，搜「字符」或某个数字会把所有卡片都翻出来
    public var searchableText: String {
        let extra = searchableFooter
        if secret {
            return [headline, extra, sourceName ?? ""].joined(separator: "\n")
        }
        return [body, extra, sourceName ?? "", ocrText ?? ""].joined(separator: "\n")
    }

    /// 底部说明里值得搜索的部分：域名、所在目录、页数、尺寸这类
    public var searchableFooter: String {
        switch kind {
        case .text:
            return ""
        case .richText:
            return (text?.count ?? 0) > 0 ? "保留格式" : footer
        default:
            return footer
        }
    }
}

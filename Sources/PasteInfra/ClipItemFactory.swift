import Foundation
import CryptoKit
import PasteCore

/// 把剪贴板载荷转换为可持久化的 ClipItem
public struct ClipItemFactory: Sendable {
    public let imageStore: ImageStore

    public init(imageStore: ImageStore) {
        self.imageStore = imageStore
    }

    /// 生成条目。复制的是一串纯链接（换行 / 逗号 / 竖线分隔）时，自动拆成多张链接卡。
    /// 返回顺序与原文一致。
    public func makeItems(
        from payload: ClipPayload,
        sourceBundleID: String?,
        sourceName: String?,
        now: Date = Date()
    ) throws -> [ClipItem] {
        if case .text(let text) = payload {
            let extraction = URLMiner.extract(from: text)
            if extraction.isLinkList {
                return extraction.urls.map { url in
                    ClipItem(
                        createdAt: now, kind: .link,
                        text: url.absoluteString, urlString: url.absoluteString,
                        sourceBundleID: sourceBundleID, sourceName: sourceName
                    )
                }
            }
        }
        return [try makeItem(from: payload, sourceBundleID: sourceBundleID,
                             sourceName: sourceName, now: now)]
    }

    public func makeItem(
        from payload: ClipPayload,
        sourceBundleID: String?,
        sourceName: String?,
        now: Date = Date()
    ) throws -> ClipItem {
        switch payload {
        case .text(let text):
            let kind = ClipKindClassifier.classify(text)
            return ClipItem(
                createdAt: now, kind: kind, text: text,
                urlString: kind == .link ? text : nil,
                sourceBundleID: sourceBundleID, sourceName: sourceName
            )
        case .link(let url):
            return ClipItem(
                createdAt: now, kind: .link, text: url.absoluteString, urlString: url.absoluteString,
                sourceBundleID: sourceBundleID, sourceName: sourceName
            )
        case .rich(let plain, let rtf, let html):
            let kind = ClipKindClassifier.classify(plain)
            guard kind == .text else {
                // 纯链接的富文本按链接处理即可
                return ClipItem(createdAt: now, kind: kind, text: plain, urlString: plain,
                                sourceBundleID: sourceBundleID, sourceName: sourceName)
            }
            return ClipItem(createdAt: now, kind: .richText, text: plain,
                            richTextData: rtf, htmlData: html,
                            sourceBundleID: sourceBundleID, sourceName: sourceName)
        case .color(let hex):
            return ClipItem(createdAt: now, kind: .color, text: hex, colorHex: hex,
                            sourceBundleID: sourceBundleID, sourceName: sourceName)
        case .pdf(let data, let pages):
            let fileName = try imageStore.save(data, ext: "pdf")
            return ClipItem(createdAt: now, kind: .pdf, pdfFileName: fileName, pdfPageCount: pages,
                            contentDigest: Self.digest(data),
                            sourceBundleID: sourceBundleID, sourceName: sourceName)
        case .image(let data, let width, let height):
            let fileName = try imageStore.save(data)
            return ClipItem(
                createdAt: now, kind: .image,
                imageFileName: fileName, imageWidth: width, imageHeight: height,
                contentDigest: Self.digest(data),
                sourceBundleID: sourceBundleID, sourceName: sourceName
            )
        case .files(let urls):
            return ClipItem(
                createdAt: now, kind: .file,
                filePaths: urls.map(\.path),
                sourceBundleID: sourceBundleID, sourceName: sourceName
            )
        }
    }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

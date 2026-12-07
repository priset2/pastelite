import Foundation
import PasteCore

/// Secret 卡片只在密文里出现的字段；明文不落盘。
struct SecretPayload: Codable {
    var text: String?
    var urlString: String?
    var richTextData: Data?
    var htmlData: Data?
    var filePaths: [String]?
    var ocrText: String?
}

extension ClipItem {
    /// Secret 卡片的明文已经解不出来（换了机器、钥匙串被清空）：只剩密文，没有正文
    var isLockedSecret: Bool {
        secret && secretPayload != nil && text == nil && urlString == nil && richTextData == nil
            && htmlData == nil && filePaths.isEmpty
    }

    /// 把 Secret 卡片的明文字段挪进 `secretPayload`（用给定的加密函数加密）并清空明文。
    /// 非 Secret 卡片原样返回。历史落盘与备份导出共用这一份逻辑。
    func sealed(using cipher: (Data) throws -> Data) throws -> ClipItem {
        guard secret else { return self }
        // 解不开的 Secret 保持原密文，不要用空内容把它覆盖掉
        if isLockedSecret { return self }
        let payload = SecretPayload(text: text, urlString: urlString, richTextData: richTextData,
                                    htmlData: htmlData, filePaths: filePaths, ocrText: ocrText)
        let encrypted = try cipher(try JSONEncoder().encode(payload))
        return ClipItem(
            id: id,
            createdAt: createdAt,
            kind: kind,
            text: nil,
            urlString: nil,
            imageFileName: imageFileName,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            richTextData: nil,
            htmlData: nil,
            colorHex: colorHex,
            pdfFileName: pdfFileName,
            pdfPageCount: pdfPageCount,
            filePaths: [],
            contentDigest: contentDigest,
            sourceBundleID: sourceBundleID,
            sourceName: sourceName,
            isPinned: isPinned,
            categoryIDs: categoryIDs,
            ocrText: nil,
            isSecret: true,
            isSnippet: isSnippet,
            secretPayload: encrypted
        )
    }

    /// `secretPayload` 解密后还原明文字段。解不开时抛错，由调用方决定如何处理。
    func unsealed(using cipher: (Data) throws -> Data, decoder: JSONDecoder = JSONDecoder()) throws -> ClipItem {
        guard secret, let secretPayload else { return self }
        let payload = try decoder.decode(SecretPayload.self, from: try cipher(secretPayload))
        var item = self
        item.text = payload.text
        item.urlString = payload.urlString
        item.richTextData = payload.richTextData
        item.htmlData = payload.htmlData
        item.filePaths = payload.filePaths ?? []
        item.ocrText = payload.ocrText
        item.secretPayload = nil
        return item
    }
}

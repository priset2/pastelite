import AppKit
import PDFKit
import UniformTypeIdentifiers
import PasteCore

/// 从 NSPasteboard 读取内容为 ClipPayload；负责敏感类型过滤与类型优先级。
public enum ClipboardReader {
    /// 这些类型标记的内容不应被历史记录（密码管理器、终端瞬态内容等）
    public static let ignoredTypePrefixes = [
        "org.nspasteboard.ConcealedType",
        "org.nspasteboard.TransientType",
    ]

    public static func isIgnored(_ pasteboard: NSPasteboard) -> Bool {
        let types = pasteboard.types ?? []
        return types.contains { type in
            ignoredTypePrefixes.contains { type.rawValue.hasPrefix($0) }
        }
    }

    /// 一张图片允许的最大字节数（同步时另有更小的上限）
    public static let maxImageBytes = 8_000_000
    public static let maxPDFBytes = 20_000_000
    public static let maxRichTextBytes = 1_000_000

    /// 读取优先级：文件 → 颜色 → PDF → 链接 → 富文本 → 图片 → 文本。返回 nil 表示无可用内容或应忽略。
    public static func read(
        from pasteboard: NSPasteboard = .general,
        maxTextBytes: Int = 1_000_000,
        maxImageBytes: Int = ClipboardReader.maxImageBytes
    ) -> ClipPayload? {
        if isIgnored(pasteboard) { return nil }

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL], !urls.isEmpty {
            return .files(urls)
        }

        if let color = (pasteboard.readObjects(forClasses: [NSColor.self], options: nil) as? [NSColor])?.first {
            let rgb = color.usingColorSpace(.sRGB) ?? color
            return .color(hex: ColorHex.format(red: rgb.redComponent, green: rgb.greenComponent, blue: rgb.blueComponent))
        }

        if let pdf = pasteboard.data(forType: .pdf), !pdf.isEmpty, pdf.count <= maxPDFBytes {
            let pages = PDFDocument(data: pdf)?.pageCount
            return .pdf(data: pdf, pageCount: pages)
        }

        if let urlString = pasteboard.string(forType: .URL),
           let url = URL(string: urlString), let scheme = url.scheme?.lowercased(),
           ["http", "https", "ftp"].contains(scheme), url.host?.isEmpty == false {
            return .link(url)
        }

        if let rich = readRichText(from: pasteboard, maxBytes: maxRichTextBytes) {
            return rich
        }

        if let png = imageData(from: pasteboard, maxBytes: maxImageBytes) {
            let rep = NSBitmapImageRep(data: png)
            return .image(data: png, width: rep?.pixelsWide ?? 0, height: rep?.pixelsHigh ?? 0)
        }

        if let text = pasteboard.string(forType: .string) {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  text.utf8.count <= maxTextBytes else { return nil }
            return .text(text)
        }

        return nil
    }

    /// 富文本：同时带 RTF / HTML 与纯文本时，保留格式数据；两者都缺则返回 nil（按纯文本处理）
    private static func readRichText(from pasteboard: NSPasteboard, maxBytes: Int) -> ClipPayload? {
        guard let plain = pasteboard.string(forType: .string),
              !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              plain.utf8.count <= maxBytes else { return nil }
        let rtf = pasteboard.data(forType: .rtf).flatMap { $0.count <= maxBytes ? $0 : nil }
        let html = pasteboard.data(forType: .html).flatMap { $0.count <= maxBytes ? $0 : nil }
        guard rtf != nil || html != nil else { return nil }
        return .rich(plain: plain, rtf: rtf, html: html)
    }

    /// 优先取 PNG；否则读取 NSImage（支持 TIFF / JPEG / GIF / BMP / HEIC 等）重编码为 PNG。超过上限则降采样。
    private static func imageData(from pasteboard: NSPasteboard, maxBytes: Int) -> Data? {
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            return png.count <= maxBytes ? png : downsample(png)
        }
        let imageTypes: [NSPasteboard.PasteboardType] = [.tiff, .init("public.tiff"), .init("public.jpeg"),
                                                         .init("com.compuserve.gif"), .init("public.heic"), .init("public.bmp")]
        guard pasteboard.types?.contains(where: { imageTypes.contains($0) || $0.rawValue.hasPrefix("public.image") || UTType($0.rawValue)?.conforms(to: .image) == true }) == true,
              let image = pasteboard.readObjects(forClasses: [NSImage.self], options: [.urlReadingFileURLsOnly: false]) as? [NSImage],
              let first = image.first else { return nil }
        guard let tiff = first.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return nil }
        return png.count <= maxBytes ? png : downsample(png)
    }

    private static func downsample(_ png: Data) -> Data? {
        guard let image = NSImage(data: png) else { return nil }
        let maxDimension: CGFloat = 2048
        let scale = min(1, maxDimension / max(image.size.width, image.size.height))
        let size = NSSize(width: max(1, image.size.width * scale), height: max(1, image.size.height * scale))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }
}

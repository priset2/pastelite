import AppKit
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

    /// 读取优先级：文件 → 链接 → 图片 → 文本。返回 nil 表示无可用内容或应忽略。
    public static func read(
        from pasteboard: NSPasteboard = .general,
        maxTextBytes: Int = 1_000_000,
        maxImageBytes: Int = 8_000_000
    ) -> ClipPayload? {
        if isIgnored(pasteboard) { return nil }

        if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: true,
        ]) as? [URL], !urls.isEmpty {
            return .files(urls)
        }

        if let urlString = pasteboard.string(forType: .URL),
           let url = URL(string: urlString), let scheme = url.scheme?.lowercased(),
           ["http", "https", "ftp"].contains(scheme), url.host?.isEmpty == false {
            return .link(url)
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

    /// 优先取 PNG；否则把 TIFF/其它位图重编码为 PNG。超过上限则降采样。
    private static func imageData(from pasteboard: NSPasteboard, maxBytes: Int) -> Data? {
        if let png = pasteboard.data(forType: .png), !png.isEmpty {
            if png.count <= maxBytes { return png }
            return downsample(png)
        }
        for type in [NSPasteboard.PasteboardType.tiff, NSPasteboard.PasteboardType("public.tiff")] where pasteboard.types?.contains(type) == true {
            if let raw = pasteboard.data(forType: type), let rep = NSBitmapImageRep(data: raw),
               let png = rep.representation(using: .png, properties: [:]) {
                return png.count <= maxBytes ? png : downsample(png)
            }
        }
        return nil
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

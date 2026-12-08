// 预览菜单栏图标：上面两行是放大的细节（深色 / 浅色菜单栏），下面两行是 Retina 下的实际大小。
// 图标本身画在 Sources/PasteUI/MenuBarIcon.swift 里，改完跑一遍就能看到效果：
//
//   swiftc Sources/PasteUI/MenuBarIcon.swift scripts/preview-menubar-icon.swift -o /tmp/pastelite-icon-preview
//   /tmp/pastelite-icon-preview /tmp/pastelite-menubar-icon.png
//   open /tmp/pastelite-menubar-icon.png
//
// 要和 MenuBarIcon.swift 一起编译，所以不能像 gen-icon.swift 那样直接 `swift 文件名` 解释执行，
// 入口写成 @main。和 gen-icon.swift 一样只用 AppKit，不需要 Xcode 的资源目录。
import AppKit

@main
struct PreviewMenuBarIcon {
    static let magnify: CGFloat = 5
    static let cell: CGFloat = 100
    static let icons: [(String, MenuBarIcon)] = [("normal", .normal), ("paused", .paused), ("armed", .armed)]
    // 上面两行（放大）每行 24 点高，下面两行（实际大小）每行 52 点高
    static let magnifiedHeight = 24 * magnify
    static let actualHeight: CGFloat = 52
    static let width = cell * 3 * magnify

    static let context = CGContext(
        data: nil, width: Int(width), height: Int(magnifiedHeight * 2 + actualHeight * 2),
        bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    static func main() {
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

        let darkBar = CGColor(red: 0.13, green: 0.13, blue: 0.14, alpha: 1)
        let lightBar = CGColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1)
        drawMagnified(bottom: actualHeight * 2 + magnifiedHeight, barColor: darkBar, tint: CGColor(gray: 1, alpha: 1))
        drawMagnified(bottom: actualHeight * 2, barColor: lightBar, tint: CGColor(gray: 0, alpha: 1))
        drawActual(bottom: actualHeight, barColor: darkBar, tint: CGColor(gray: 1, alpha: 1))
        drawActual(bottom: 0, barColor: lightBar, tint: CGColor(gray: 0, alpha: 1))

        let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
        let png = rep.representation(using: .png, properties: [:])!
        let output = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "preview.png"
        try! png.write(to: URL(fileURLWithPath: output))
        print("已写入 \(output)（\(Int(width))×\(Int(magnifiedHeight * 2 + actualHeight * 2))）")
    }

    static func fill(_ rect: CGRect, _ color: CGColor) {
        context.setFillColor(color)
        context.fill(rect)
    }

    /// 模板图只有透明度有意义。先在一块透明的离屏位图里画好，再用 .sourceIn 盖一层前景色——
    /// 直接在菜单栏底色上盖会把整块矩形都填满（那里的 alpha 本来就是 1）
    static func drawTemplate(_ image: NSImage, tint: CGColor, in rect: CGRect) {
        let pixels = Int(rect.width)
        let off = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: off, flipped: false)
        let factor = rect.width / 18
        off.scaleBy(x: factor, y: factor)
        image.draw(in: CGRect(x: 0, y: 0, width: 18, height: 18), from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        off.setBlendMode(.sourceIn)
        off.setFillColor(tint)
        off.fill(CGRect(x: 0, y: 0, width: CGFloat(pixels), height: CGFloat(pixels)))
        if let tinted = off.makeImage() { context.draw(tinted, in: rect) }
    }

    static func drawMagnified(bottom: CGFloat, barColor: CGColor, tint: CGColor) {
        fill(CGRect(x: 0, y: bottom, width: width, height: magnifiedHeight), barColor)
        let side = 18 * magnify
        for (index, entry) in icons.enumerated() {
            let cellWidth = cell * magnify
            drawTemplate(entry.1.image, tint: tint,
                         in: CGRect(x: CGFloat(index) * cellWidth + (cellWidth - side) / 2,
                                    y: bottom + (magnifiedHeight - side) / 2, width: side, height: side))
        }
    }

    static func drawActual(bottom: CGFloat, barColor: CGColor, tint: CGColor) {
        fill(CGRect(x: 0, y: bottom, width: width, height: actualHeight), barColor)
        for (index, entry) in icons.enumerated() {
            let x: CGFloat = 12 + CGFloat(index) * 60
            drawTemplate(entry.1.image, tint: tint, in: CGRect(x: x, y: bottom + 11, width: 36, height: 36))
            NSAttributedString(string: entry.0, attributes: [
                .font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.gray,
            ]).draw(at: NSPoint(x: x, y: bottom + 1))
        }
        // 对照：系统自带的 clipboard 符号，和菜单栏里的文字
        if let symbol = NSImage(systemSymbolName: "clipboard", accessibilityDescription: nil) {
            symbol.size = NSSize(width: 17, height: 17)
            symbol.isTemplate = true
            drawTemplate(symbol, tint: tint, in: CGRect(x: 210, y: bottom + 13, width: 34, height: 34))
        }
        NSAttributedString(string: "PasteLite", attributes: [
            .font: NSFont.menuBarFont(ofSize: 0), .foregroundColor: NSColor(cgColor: tint) ?? .black,
        ]).draw(at: NSPoint(x: 252, y: bottom + 18))
    }
}

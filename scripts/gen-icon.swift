// 生成应用图标：swift scripts/gen-icon.swift Resources/AppIcon.iconset
// 纯 AppKit 绘制，无需 Xcode 资源目录。随后用 iconutil 转为 icns。
import AppKit

// 通过 `swift gen-icon.swift <dir>` 解释执行时参数里会夹带编译器参数，取最后一个
let output = URL(fileURLWithPath: CommandLine.arguments.last ?? "")
try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

func drawIcon(size: CGFloat) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size))
    image.lockFocus()
    guard let context = NSGraphicsContext.current?.cgContext else { return image }

    // macOS 图标网格：圆角矩形占画布约 82%
    let inset = size * 0.09
    let rect = NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let radius = rect.width * 0.225
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // 渐变底：靛蓝 → 青绿，与面板里的动作卡片色呼应
    context.saveGState()
    path.addClip()
    let colors = [
        NSColor(calibratedRed: 0.30, green: 0.42, blue: 0.96, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.18, green: 0.66, blue: 0.62, alpha: 1).cgColor,
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        context.drawLinearGradient(gradient,
                                   start: CGPoint(x: rect.minX, y: rect.maxY),
                                   end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
    }
    context.restoreGState()

    // 剪贴板主体
    let boardW = rect.width * 0.52
    let boardH = rect.height * 0.62
    let board = NSRect(x: rect.midX - boardW / 2, y: rect.midY - boardH / 2 - rect.height * 0.01, width: boardW, height: boardH)
    let boardPath = NSBezierPath(roundedRect: board, xRadius: boardW * 0.14, yRadius: boardW * 0.14)
    NSColor.white.withAlphaComponent(0.96).setFill()
    boardPath.fill()

    // 顶部夹子
    let clipW = boardW * 0.46
    let clip = NSRect(x: rect.midX - clipW / 2, y: board.maxY - boardH * 0.06, width: clipW, height: boardH * 0.14)
    let clipPath = NSBezierPath(roundedRect: clip, xRadius: clip.height / 2, yRadius: clip.height / 2)
    NSColor(calibratedRed: 0.92, green: 0.95, blue: 1.0, alpha: 1).setFill()
    clipPath.fill()

    // 三条内容线
    let lineColor = NSColor(calibratedRed: 0.30, green: 0.42, blue: 0.96, alpha: 0.55)
    let lineW = boardW * 0.56
    let lineH = boardH * 0.07
    let startX = board.minX + boardW * 0.22
    for (index, widthFactor) in [1.0, 0.72, 0.88].enumerated() {
        let y = board.maxY - boardH * (0.32 + Double(index) * 0.19) - lineH / 2
        let line = NSRect(x: startX, y: y, width: lineW * CGFloat(widthFactor), height: lineH)
        lineColor.setFill()
        NSBezierPath(roundedRect: line, xRadius: lineH / 2, yRadius: lineH / 2).fill()
    }

    image.unlockFocus()
    return image
}

func write(_ image: NSImage, name: String, pixels: Int) throws {
    guard let tiff = image.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "icon", code: 1)
    }
    try png.write(to: output.appendingPathComponent(name))
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, pixels) in specs {
    try write(drawIcon(size: CGFloat(pixels)), name: name, pixels: pixels)
}
print("iconset written to \(output.path)")

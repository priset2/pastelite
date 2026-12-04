import AppKit
import Testing
@testable import PasteUI

@Suite("图片简单编辑") struct ImageEditingTests {
    private func makeImage(width: Int, height: Int) -> NSImage {
        let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cg = context.makeImage()!
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }

    @Test("向右旋转 90° 后宽高互换") func rotateClockwise() {
        let image = makeImage(width: 4, height: 2)
        let rotated = ImageEditing.rotated(image, clockwise: true)
        #expect(rotated != nil)
        #expect(ImageEditing.pixelSize(rotated!)?.width == 2)
        #expect(ImageEditing.pixelSize(rotated!)?.height == 4)
    }

    @Test("向左旋转 90° 后宽高互换") func rotateCounterClockwise() {
        let image = makeImage(width: 4, height: 2)
        let rotated = ImageEditing.rotated(image, clockwise: false)
        #expect(ImageEditing.pixelSize(rotated!)?.width == 2)
        #expect(ImageEditing.pixelSize(rotated!)?.height == 4)
    }

    @Test("水平翻转保持尺寸并可导出 PNG") func flipAndExport() {
        let image = makeImage(width: 4, height: 2)
        let flipped = ImageEditing.flippedHorizontally(image)
        #expect(ImageEditing.pixelSize(flipped!)?.width == 4)
        #expect(ImageEditing.pixelSize(flipped!)?.height == 2)
        let data = ImageEditing.pngData(flipped!)
        #expect(data != nil && (data?.count ?? 0) > 8)
    }
}

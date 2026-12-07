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

    @Test("裁剪后尺寸等于选区") func crop() {
        let image = makeImage(width: 4, height: 4)
        let cropped = ImageEditing.cropped(image, to: CGRect(x: 1, y: 1, width: 2, height: 2))
        #expect(cropped != nil)
        #expect(ImageEditing.pixelSize(cropped!)?.width == 2)
        #expect(ImageEditing.pixelSize(cropped!)?.height == 2)
    }

    @Test("调整大小按目标像素重采样") func resize() {
        let image = makeImage(width: 4, height: 2)
        let resized = ImageEditing.resized(image, width: 8, height: 4)
        #expect(ImageEditing.pixelSize(resized!)?.width == 8)
        #expect(ImageEditing.pixelSize(resized!)?.height == 4)
    }

    @Test("标注烧进图片后尺寸不变") func renderAnnotations() {
        let image = makeImage(width: 40, height: 20)
        let annotation = ImageAnnotation(kind: .arrow,
                                         points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.9, y: 0.9)],
                                         color: .red)
        let rendered = ImageWorkbenchView.render(image, annotations: [annotation])
        #expect(rendered != nil)
        #expect(ImageEditing.pixelSize(rendered!)?.width == 40)
        #expect(ImageEditing.pngData(rendered!) != nil)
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

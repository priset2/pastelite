import Foundation
import Testing
@testable import PasteUI

/// 大图查看窗的缩放：倍数相对「适应窗口」，100% 指一个图片像素对一个屏幕像素
struct ImageViewerZoomTests {
    private let model = ImageViewerZoom(
        imageSize: CGSize(width: 2000, height: 1000), pixelSize: CGSize(width: 4000, height: 2000),
        viewSize: CGSize(width: 1000, height: 1000), screenScale: 2, zoom: 1
    )

    @Test("适应窗口：图按比例放进窗口，画布不小于窗口") func fit() {
        #expect(model.fitSize == CGSize(width: 1000, height: 500))
        #expect(model.displaySize == CGSize(width: 1000, height: 500))
        #expect(model.canvasSize == CGSize(width: 1000, height: 1000))
        // 放大到 1.5 倍之后，画布跟着图变大，可以滚动
        let bigger = model.stepped(by: 1.5)
        #expect(bigger.displaySize.width == 1500)
        // 高度还不到窗口，画布高度仍是窗口的
        #expect(bigger.canvasSize == CGSize(width: 1500, height: 1000))
    }

    @Test("实际大小：一个图片像素对一个屏幕像素，Retina 上是适应窗口的两倍") func actualPixels() {
        let actual = model.zoomForActualPixels
        #expect(abs(actual - 2) < 0.0001)
        #expect(model.zoomed(to: actual).percent == 100)
        #expect(model.percent == 50)
        // 普通屏上一个图片像素占一个点：这张图是 2 倍图，所以是适应窗口的 4 倍
        let plain = ImageViewerZoom(imageSize: CGSize(width: 2000, height: 1000), pixelSize: CGSize(width: 4000, height: 2000),
                                    viewSize: CGSize(width: 1000, height: 1000), screenScale: 1, zoom: 1)
        #expect(abs(plain.zoomForActualPixels - 4) < 0.0001)
    }

    @Test("倍数有上下限，不会缩到没有、也不会放到溢出") func clamped() {
        #expect(model.zoomed(to: 0).zoom == ImageViewerZoom.minZoom)
        #expect(model.zoomed(to: 1_000).zoom == ImageViewerZoom.maxZoom)
        #expect(model.zoomed(to: 0.5).zoom == 0.5)
    }

    @Test("图还没读进来、窗口还没量出来的时候不出 NaN / 无穷") func degenerate() {
        let empty = ImageViewerZoom(imageSize: .zero, pixelSize: .zero, viewSize: .zero, screenScale: 2, zoom: 1)
        #expect(empty.fitSize == .zero)
        #expect(empty.displaySize == .zero)
        #expect(empty.zoomForActualPixels == 1)
        #expect(empty.percent == 100)
    }
}

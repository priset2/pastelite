import AppKit
import SwiftUI
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

/// 卡片上不随交互改变的东西（投影、纸面、页头、底纸）都预先烘成了位图；
/// 卡片自己按内容比较，不把回调算进去。这里盯住这两件事
@MainActor
@Suite("卡片：贴图与相等判断") struct CardRenderingTests {
    /// 一张展开成字节的位图。取色时坐标按点算、原点在左上，和 SwiftUI 一致
    private struct Bitmap {
        let size: NSSize
        let width: Int
        let height: Int
        let bytes: [UInt8]

        func rgba(_ x: CGFloat, _ y: CGFloat) -> (red: Int, green: Int, blue: Int, alpha: Int) {
            let px = min(width - 1, max(0, Int(x * CGFloat(width) / size.width)))
            // CGContext 的原点在左下
            let py = min(height - 1, max(0, Int((size.height - y) * CGFloat(height) / size.height)))
            let offset = (py * width + px) * 4
            return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]), Int(bytes[offset + 3]))
        }
    }

    private func bitmap(of image: NSImage) -> Bitmap? {
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let width = cg.width, height = cg.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        return Bitmap(size: image.size, width: width, height: height, bytes: bytes)
    }

    private func card(entry: CardEntry, selected: Bool = false, index: Int = 0) -> ClipCard {
        ClipCard(entry: entry, state: nil, index: index, isSelected: selected,
                 onHover: {}, onSelect: { _ in }, onActivate: {}, onPreview: {}, onCopy: {},
                 onPastePlain: {}, onPin: {}, onDelete: {})
    }

    @Test("回调是新的不算卡片变了；内容、选中状态、位置变了才算") func equalityIgnoresClosures() {
        // 每次调用传进去的都是新建的闭包：不写 == 的话 SwiftUI 会认定每一张都变了
        let entry = CardEntry.clip(ClipItem(kind: .text, text: "a"))
        let same = card(entry: entry) == card(entry: entry)
        let selectedDiffers = card(entry: entry, selected: true) == card(entry: entry)
        let otherEntry = CardEntry.clip(ClipItem(kind: .text, text: "b"))
        let entryDiffers = card(entry: otherEntry) == card(entry: entry)
        let indexDiffers = card(entry: entry, index: 3) == card(entry: entry)
        #expect(same)
        #expect(!selectedDiffers)
        #expect(!entryDiffers)
        #expect(!indexDiffers)
    }

    @Test("提前画好的位图，卡片出现时按同一个键就能直接拿到；只有单双数算位置，序号顺延不用重画") func prefetchedBitmapIsFound() async throws {
        let entry = CardEntry.clip(ClipItem(kind: .text, text: "合同"))
        // 浅色外观、没有搜索词：和一张刚出现的卡片默认的样子一样
        let expected = CardBitmap.Key(entry: entry, evenIndex: false, terms: [], dark: false)
        #expect(CardBitmap.cached(expected) == nil)
        #expect(CardBitmap.Key(card(entry: entry, index: 3)) == expected)
        #expect(CardBitmap.Key(card(entry: entry, index: 5)) == expected)
        // 单双、搜索词、外观任一个不同就是另一张图
        #expect(CardBitmap.Key(card(entry: entry, index: 4)) != expected)
        #expect(CardBitmap.Key(entry: entry, evenIndex: false, terms: ["合"], dark: false) != expected)
        #expect(CardBitmap.Key(entry: entry, evenIndex: false, terms: [], dark: true) != expected)

        let source = CardBitmap.prefetchSource(index: 3, entry: entry, category: nil, terms: [], dark: false)
        #expect(source.bitmapSource == false)
        CardBitmap.prefetch([source, card(entry: entry)])
        // 一张一张地画，画完让一拍；给它一点时间
        for _ in 0..<50 where CardBitmap.cached(expected) == nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let face = try #require(CardBitmap.cached(expected))
        #expect(face.width == Int(ClipCard.width * CardBitmap.scale))
        #expect(face.height == Int(ClipCard.height * CardBitmap.scale))
    }

    @Test("投影位图：尺寸对、中间抠空、卡片下方有影子、远处是干净的") func shadows() throws {
        let cardSize = NSSize(width: ClipCard.width + 80, height: ClipCard.height + 80)
        let restingSize = CardShadow.resting.size
        let liftedSize = CardShadow.lifted.size
        #expect(restingSize == cardSize)
        #expect(liftedSize == cardSize)

        let resting = try #require(bitmap(of: CardShadow.resting))
        let lifted = try #require(bitmap(of: CardShadow.lifted))
        // 投影位图四周各留 40pt，卡片轮廓落在正中
        let center = CGPoint(x: cardSize.width / 2, y: cardSize.height / 2)
        let justBelow = CGPoint(x: cardSize.width / 2, y: 40 + ClipCard.height + 4)
        let farCorner = CGPoint(x: 2, y: 2)
        let restingInside = resting.rgba(center.x, center.y).alpha
        let restingBelow = resting.rgba(justBelow.x, justBelow.y).alpha
        let restingCorner = resting.rgba(farCorner.x, farCorner.y).alpha
        let liftedInside = lifted.rgba(center.x, center.y).alpha
        let liftedBelow = lifted.rgba(justBelow.x, justBelow.y).alpha
        let liftedCorner = lifted.rgba(farCorner.x, farCorner.y).alpha
        // 静置投影：中间那块实心抠掉了（会被卡片盖住），下方留一圈淡淡的影子
        #expect(restingInside == 0)
        #expect(restingBelow > 0)
        #expect(restingCorner == 0)
        // 抬起的柔影：一整块模糊的剪影
        #expect(liftedInside == 255)
        #expect(liftedBelow > 0)
        #expect(liftedCorner == 0)
    }

    @Test("装饰层按「种类 / 颜色 × 深浅」各烘一张，之后一直是同一张") func decorIsCached() throws {
        let lightText = CardDecor.surface(kind: .text, dark: false)
        let darkText = CardDecor.surface(kind: .text, dark: true)
        let lightLink = CardDecor.surface(kind: .link, dark: false)
        #expect(CardDecor.surface(kind: .text, dark: false) === lightText)
        #expect(lightText !== darkText)
        #expect(lightText !== lightLink)
        #expect(lightText.size == NSSize(width: ClipCard.width, height: ClipCard.height))

        let purple = CardDecor.header(accent: .purple, dark: false)
        #expect(CardDecor.header(accent: .purple, dark: false) === purple)
        #expect(purple !== CardDecor.header(accent: .orange, dark: false))
        #expect(purple !== CardDecor.header(accent: .purple, dark: true))
        #expect(purple.size.width == ClipCard.width)

        // 底纸的位图四周各多 10pt，放它的投影
        let even = CardDecor.underlay(evenIndex: true, dark: false)
        #expect(CardDecor.underlay(evenIndex: true, dark: false) === even)
        #expect(even !== CardDecor.underlay(evenIndex: false, dark: false))
        let underlaySize = even.size
        #expect(underlaySize == NSSize(width: ClipCard.width + 20, height: ClipCard.height + 20))

        // 纸面是实心的；深色外观下是深色的
        let light = try #require(bitmap(of: lightText))
        let dark = try #require(bitmap(of: darkText))
        let center = CGPoint(x: CGFloat(ClipCard.width) / 2, y: CGFloat(ClipCard.height) / 2)
        let lightPixel = light.rgba(center.x, center.y)
        let darkPixel = dark.rgba(center.x, center.y)
        #expect(lightPixel.alpha == 255)
        #expect(darkPixel.alpha == 255)
        #expect(lightPixel.red > 200)
        #expect(darkPixel.red < 60)
    }
}

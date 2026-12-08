import AppKit
import PDFKit
import Testing
@testable import PasteCore
@testable import PasteInfra

/// 读取器拆成「取数据」和「做计算」两步之后的行为。全部用具名粘贴板
@MainActor
@Suite("剪贴板读取：分两步", .serialized) struct ClipboardReaderDraftTests {
    private func makePasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("pastelite.tests.draft.\(UUID().uuidString)"))
        pasteboard.clearContents()
        return pasteboard
    }

    /// 一张 width×height 的测试位图
    private func bitmap(width: Int, height: Int) -> NSBitmapImageRep {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    }

    @Test("文字当场就是成品，不需要再算") func lightIsReady() {
        let pasteboard = makePasteboard()
        pasteboard.setString("hello", forType: .string)
        guard case .ready(let payload)? = ClipboardReader.draft(from: pasteboard) else { Issue.record("期望直接可用"); return }
        guard case .text(let value) = payload else { Issue.record("期望文本"); return }
        #expect(value == "hello")
    }

    @Test("PNG：第一步只取原始字节，尺寸、降采样都留给第二步") func pngIsDeferred() {
        let pasteboard = makePasteboard()
        let png = bitmap(width: 4, height: 3).representation(using: .png, properties: [:])!
        pasteboard.setData(png, forType: .png)

        guard case .bitmap(let data, let isPNG) = ClipboardReader.draft(from: pasteboard) else { Issue.record("期望位图"); return }
        #expect(isPNG)
        #expect(data == png)
        // 上限给得很小，逼它走降采样；出来的仍是一张尺寸合理的 PNG
        guard case .image(let stored, let width, let height)? = ClipboardReader.finish(.bitmap(data: data, isPNG: isPNG), maxImageBytes: 1)
        else { Issue.record("期望图片"); return }
        let decoded = NSBitmapImageRep(data: stored)
        #expect(decoded != nil)
        #expect(width > 0)
        #expect(width <= 4)
        #expect(height > 0)
        #expect(height <= 3)
    }

    @Test("TIFF：第一步取原始数据，第二步才转成 PNG") func tiffIsConverted() {
        let pasteboard = makePasteboard()
        let png = bitmap(width: 6, height: 5).representation(using: .png, properties: [:])!
        let tiff = NSImage(data: png)!.tiffRepresentation!
        pasteboard.setData(tiff, forType: .tiff)

        guard case .bitmap(let data, let isPNG) = ClipboardReader.draft(from: pasteboard) else { Issue.record("期望位图"); return }
        #expect(isPNG == false)
        #expect(data == tiff)
        guard case .image(let converted, let width, let height)? = ClipboardReader.finish(.bitmap(data: data, isPNG: isPNG)) else {
            Issue.record("期望图片")
            return
        }
        let decoded = NSBitmapImageRep(data: converted)
        #expect(decoded != nil)
        #expect(decoded?.pixelsWide == 6)
        #expect(decoded?.pixelsHigh == 5)
        #expect(width == 6)
        #expect(height == 5)
    }

    @Test("分两步读完和原来一次读完的结果一样") func sameAsRead() {
        let pasteboard = makePasteboard()
        pasteboard.declareTypes([.string, .rtf], owner: nil)
        pasteboard.setString("合同", forType: .string)
        pasteboard.setData(Data("rtf".utf8), forType: .rtf)
        let rtf = Data("rtf".utf8)
        guard case .ready(let draft)? = ClipboardReader.draft(from: pasteboard),
              case .rich(let plain, let draftRTF, _) = draft else { Issue.record("期望富文本"); return }
        #expect(plain == "合同")
        #expect(draftRTF == rtf)
        guard case .rich(let readPlain, _, _)? = ClipboardReader.read(from: pasteboard) else { Issue.record("期望富文本"); return }
        #expect(readPlain == plain)
    }

    @Test("PDF：页数在第二步数，结果和原来一样") func pdfPages() {
        let image = NSImage(size: NSSize(width: 40, height: 30), flipped: false) { rect in
            NSColor.systemBlue.setFill()
            rect.fill()
            return true
        }
        let document = PDFDocument()
        for _ in 0..<3 { document.insert(PDFPage(image: image)!, at: 0) }
        let data = document.dataRepresentation()!
        let pasteboard = makePasteboard()
        pasteboard.setData(data, forType: .pdf)

        guard case .pdf(let raw)? = ClipboardReader.draft(from: pasteboard) else { Issue.record("期望 PDF"); return }
        #expect(raw == data)
        guard case .pdf(_, let pages)? = ClipboardReader.finish(.pdf(data: raw)) else { Issue.record("期望 PDF"); return }
        #expect(pages == 3)
        guard case .pdf(_, let readPages)? = ClipboardReader.read(from: pasteboard) else { Issue.record("期望 PDF"); return }
        #expect(readPages == pages)
    }

    @Test("图片和 PDF 算重活，文字不算") func heavyTypes() {
        let image = makePasteboard()
        image.declareTypes([.png], owner: nil)
        #expect(ClipboardReader.containsHeavyTypes(image))
        let pdf = makePasteboard()
        pdf.declareTypes([.pdf], owner: nil)
        #expect(ClipboardReader.containsHeavyTypes(pdf))
        let text = makePasteboard()
        text.setString("plain", forType: .string)
        #expect(!ClipboardReader.containsHeavyTypes(text))
    }
}

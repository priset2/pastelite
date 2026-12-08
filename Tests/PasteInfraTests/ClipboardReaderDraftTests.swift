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

/// 没见过的种类也不丢：只要系统叫得出名字，就原样存成文件做成文件卡片。
/// 写出目录指到临时目录，不碰用户真正的数据目录
@MainActor
@Suite("剪贴板读取：没见过的种类", .serialized) struct ClipboardReaderOtherTypesTests {
    /// 在临时目录里建一个具名粘贴板，同时把写出目录指过去；`defer { restore() }`
    private func makePasteboard(_ saved: inout URL?) -> NSPasteboard {
        saved = ClipboardReader.otherContentDirectory
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pastelite.tests.other.\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        ClipboardReader.otherContentDirectory = dir
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("pastelite.tests.otherpb.\(UUID().uuidString)"))
        pasteboard.clearContents()
        return pasteboard
    }

    private func restore(_ saved: URL?) {
        let dir = ClipboardReader.otherContentDirectory
        guard dir.path.contains("pastelite.tests.other."), let saved else { return }
        try? FileManager.default.removeItem(at: dir)
        ClipboardReader.otherContentDirectory = saved
    }

    @Test("名片、压缩包这类内容：原样存成文件，文件名带对的后缀") func storedAsFile() throws {
        var saved: URL?
        let pasteboard = makePasteboard(&saved)
        defer { restore(saved) }
        let vcard = Data("BEGIN:VCARD\nEND:VCARD\n".utf8)
        pasteboard.setData(vcard, forType: .init("public.vcard"))

        let draft = try #require(ClipboardReader.draft(from: pasteboard))
        guard case .other(let data, let fileName) = draft else { Issue.record("应该走「没见过的种类」这条路"); return }
        #expect(data == vcard)
        #expect(fileName.hasSuffix(".vcf"))
        guard case .files(let urls)? = ClipboardReader.finish(draft) else { Issue.record("做完之后应该是一张文件卡片"); return }
        let url = try #require(urls.first)
        #expect(try Data(contentsOf: url) == vcard)

        // 再写一次：同名不覆盖
        guard case .files(let second)? = ClipboardReader.finish(draft) else { Issue.record("应该是一张文件卡片"); return }
        #expect(second.first != url)
    }

    @Test("系统也不认识的结构、来源信息不算内容；标记为不该记录的照旧不记") func rejectsJunk() {
        var saved: URL?
        let pasteboard = makePasteboard(&saved)
        defer { restore(saved) }
        pasteboard.setData(Data([1, 2, 3]), forType: .init("dyn.xxx"))
        pasteboard.setData(Data([1]), forType: .init("org.nspasteboard.source"))
        #expect(ClipboardReader.draft(from: pasteboard) == nil)

        pasteboard.clearContents()
        pasteboard.setData(Data("x".utf8), forType: .init("public.vcard"))
        pasteboard.setData(Data("x".utf8), forType: .init("org.nspasteboard.ConcealedType"))
        #expect(ClipboardReader.draft(from: pasteboard) == nil)
    }

    @Test("只放 UTF-16 文本的应用：照样读成文字") func utf16Text() throws {
        var saved: URL?
        let pasteboard = makePasteboard(&saved)
        defer { restore(saved) }
        let text = "你好，剪贴板"
        pasteboard.setData(try #require(text.data(using: .utf16)), forType: .init("public.utf16-plain-text"))
        guard case .text(let read)? = ClipboardReader.read(from: pasteboard) else { Issue.record("应该读成文字"); return }
        #expect(read == text)
    }

    @Test("只声明「这是一种文本」的应用（表格复制出来的 CSV、JSON、源代码）：读成文字") func anyTextType() {
        var saved: URL?
        let pasteboard = makePasteboard(&saved)
        defer { restore(saved) }
        pasteboard.setData(Data("名称,数量\n苹果,3\n".utf8), forType: .init("public.comma-separated-values-text"))
        guard case .text(let read)? = ClipboardReader.read(from: pasteboard) else { Issue.record("应该读成文字"); return }
        #expect(read == "名称,数量\n苹果,3\n")
    }

    @Test("只放富文本、不放纯文本：从富文本里取出文字") func richWithoutPlain() throws {
        var saved: URL?
        let pasteboard = makePasteboard(&saved)
        defer { restore(saved) }
        let attributed = NSAttributedString(string: "带格式的文字")
        let rtf = try #require(attributed.rtf(from: NSRange(location: 0, length: attributed.length), documentAttributes: [:]))
        pasteboard.setData(rtf, forType: .rtf)
        guard case .rich(let plain, let kept, let html)? = ClipboardReader.read(from: pasteboard) else {
            Issue.record("应该读成富文本"); return
        }
        #expect(plain == "带格式的文字")
        #expect(kept == rtf)
        #expect(html == nil)
    }
}

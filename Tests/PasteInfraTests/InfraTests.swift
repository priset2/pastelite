import AppKit
import Carbon
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra

private func makeTempDir() -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteTests-\(UUID().uuidString)")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func makePNG(width: Int = 8, height: Int = 6) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                              colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    return rep.representation(using: .png, properties: [:])!
}

@Suite("剪贴板读取", .serialized) struct ClipboardReaderTests {
    private func freshPasteboard() -> NSPasteboard {
        let pb = NSPasteboard(name: NSPasteboard.Name("PasteLiteTests-\(UUID().uuidString)"))
        pb.clearContents()
        return pb
    }

    @Test("纯文本") func readsText() {
        let pb = freshPasteboard()
        pb.setString("hello world", forType: .string)
        let payload = ClipboardReader.read(from: pb)
        guard case .text(let s) = payload else { Issue.record("期望文本"); return }
        #expect(s == "hello world")
    }

    @Test("浏览器链接（URL + string）识别为链接") func readsLink() {
        let pb = freshPasteboard()
        pb.setString("https://example.com/a?b=1", forType: .URL)
        pb.setString("https://example.com/a?b=1", forType: .string)
        let payload = ClipboardReader.read(from: pb)
        guard case .link(let url) = payload else { Issue.record("期望链接"); return }
        #expect(url.absoluteString == "https://example.com/a?b=1")
    }

    @Test("文件 URL") func readsFiles() {
        let pb = freshPasteboard()
        pb.writeObjects([URL(fileURLWithPath: "/tmp/a.txt"), URL(fileURLWithPath: "/tmp/b.txt")] as [NSURL])
        let payload = ClipboardReader.read(from: pb)
        guard case .files(let urls) = payload else { Issue.record("期望文件"); return }
        #expect(urls.map(\.path) == ["/tmp/a.txt", "/tmp/b.txt"])
    }

    @Test("PNG 图片及尺寸") func readsImage() {
        let pb = freshPasteboard()
        pb.setData(makePNG(width: 8, height: 6), forType: .png)
        let payload = ClipboardReader.read(from: pb)
        guard case .image(_, let w, let h) = payload else { Issue.record("期望图片"); return }
        #expect(w == 8 && h == 6)
    }

    @Test("Concealed 类型被忽略") func ignoresConcealed() {
        let pb = freshPasteboard()
        pb.setString("secret", forType: .string)
        pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        #expect(ClipboardReader.read(from: pb) == nil)
    }

    @Test("空白文本被忽略") func ignoresBlank() {
        let pb = freshPasteboard()
        pb.setString("   \n", forType: .string)
        #expect(ClipboardReader.read(from: pb) == nil)
    }

    @Test("空剪贴板返回 nil") func empty() {
        #expect(ClipboardReader.read(from: freshPasteboard()) == nil)
    }
}

@Suite("条目工厂", .serialized) struct ClipItemFactoryTests {
    @Test("图片落盘并记录尺寸与摘要") func imageItem() throws {
        let store = ImageStore(directory: makeTempDir())
        let factory = ClipItemFactory(imageStore: store)
        let item = try factory.makeItem(from: .image(data: makePNG(width: 12, height: 5), width: 12, height: 5),
                                        sourceBundleID: "com.apple.Safari", sourceName: "Safari")
        #expect(item.kind == .image)
        #expect(item.imageWidth == 12 && item.imageHeight == 5)
        #expect(item.contentDigest?.count == 64)
        #expect(FileManager.default.fileExists(atPath: store.url(for: item.imageFileName ?? "").path))
    }

    @Test("文本自动分类") func textClassification() throws {
        let factory = ClipItemFactory(imageStore: ImageStore(directory: makeTempDir()))
        let link = try factory.makeItem(from: .text("https://example.com"), sourceBundleID: nil, sourceName: nil)
        #expect(link.kind == .link)
        #expect(link.urlString == "https://example.com")
        let text = try factory.makeItem(from: .text("plain"), sourceBundleID: nil, sourceName: nil)
        #expect(text.kind == .text)
    }

    @Test("相同图片摘要一致") func digestStable() throws {
        let store = ImageStore(directory: makeTempDir())
        let factory = ClipItemFactory(imageStore: store)
        let data = makePNG()
        let a = try factory.makeItem(from: .image(data: data, width: 8, height: 6), sourceBundleID: nil, sourceName: nil)
        let b = try factory.makeItem(from: .image(data: data, width: 8, height: 6), sourceBundleID: nil, sourceName: nil)
        #expect(a.fingerprint == b.fingerprint)
    }
}

@Suite("JSON 持久化") struct JSONHistoryStoreTests {
    @Test("保存后可读取") func roundTrip() throws {
        let dir = makeTempDir()
        let store = JSONHistoryStore(directory: dir)
        let items = [ClipItem(kind: .text, text: "a"), ClipItem(kind: .file, filePaths: ["/x"])]
        try store.save(items)
        let loaded = try store.load()
        // 日期经 ISO8601 编码会丢失亚秒精度，因此比较 id 与关键字段
        #expect(loaded.map(\.id) == items.map(\.id))
        #expect(loaded.map(\.kind) == items.map(\.kind))
        #expect(loaded.map(\.text) == items.map(\.text))
    }

    @Test("文件不存在返回空") func missingFile() throws {
        #expect(try JSONHistoryStore(directory: makeTempDir()).load().isEmpty)
    }

    @Test("损坏文件返回空并备份") func corruptFile() throws {
        let dir = makeTempDir()
        let store = JSONHistoryStore(directory: dir)
        try Data("{not json".utf8).write(to: store.fileURL)
        #expect(try store.load().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
    }
}

@Suite("图片存储") struct ImageStoreTests {
    @Test("保存/删除/清理孤儿文件") func lifecycle() throws {
        let store = ImageStore(directory: makeTempDir())
        let keep = try store.save(makePNG())
        let orphan = try store.save(makePNG())
        store.purgeOrphans(referenced: [keep])
        #expect(FileManager.default.fileExists(atPath: store.url(for: keep).path))
        #expect(!FileManager.default.fileExists(atPath: store.url(for: orphan).path))
        store.delete(fileName: keep)
        store.deleteAll()
        #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).isEmpty)
    }
}

@MainActor
@Suite("历史仓库") struct HistoryRepositoryTests {
    @Test("新增、去重、删除与落盘") func addRemoveFlush() throws {
        let dir = makeTempDir()
        let store = JSONHistoryStore(directory: dir)
        let repo = HistoryRepository(store: store, imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 3)
        repo.add(ClipItem(kind: .text, text: "a"))
        repo.add(ClipItem(kind: .text, text: "b"))
        repo.add(ClipItem(kind: .text, text: "a"))
        #expect(repo.items.map(\.text) == ["a", "b"])
        repo.remove(repo.items[0])
        #expect(repo.items.map(\.text) == ["b"])
        repo.flush()
        #expect(try store.load().map(\.text) == ["b"])
    }

    @Test("限额变化时淘汰并保留置顶") func limitChange() {
        let dir = makeTempDir()
        let repo = HistoryRepository(store: JSONHistoryStore(directory: dir), imageStore: ImageStore(directory: dir), limit: 10)
        repo.add(ClipItem(kind: .text, text: "old", isPinned: true))
        for t in ["1", "2", "3"] { repo.add(ClipItem(kind: .text, text: t)) }
        repo.setLimit(2)
        #expect(repo.items.count == 2)
        #expect(repo.items.map(\.text) == ["3", "old"])
    }
}

@Suite("热键") struct HotkeyTests {
    @Test("默认热键 ⇧⌘ + V 键码") func defaultHotkey() {
        #expect(Hotkey.default.modifierString == "⇧⌘")
        #expect(Hotkey.default.keyCode == UInt32(kVK_ANSI_V))
        #expect(Hotkey.default.isValid)
    }

    @Test("仅 Shift 不合法") func shiftOnlyInvalid() {
        #expect(!Hotkey(keyCode: 9, modifiers: UInt32(shiftKey)).isValid)
    }

    @Test("修饰键顺序 ⌃⌥⇧⌘") func modifierOrder() {
        #expect(Hotkey(keyCode: 9, modifiers: UInt32(cmdKey | shiftKey | optionKey | controlKey)).modifierString == "⌃⌥⇧⌘")
    }

    @Test("热键可 JSON 编解码") func codable() throws {
        let data = try JSONEncoder().encode(Hotkey.default)
        #expect(try JSONDecoder().decode(Hotkey.self, from: data) == .default)
    }
}

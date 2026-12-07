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

    @Test("编辑文本写回同一条历史并落盘") func editText() throws {
        let dir = makeTempDir()
        let store = JSONHistoryStore(directory: dir)
        let repo = HistoryRepository(store: store, imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 10)
        repo.add(ClipItem(kind: .text, text: "old"))
        let id = repo.items[0].id
        repo.updateText(id, text: "new")
        #expect(repo.items.count == 1)
        #expect(repo.items[0].text == "new")
        repo.flush()
        #expect(try store.load().first?.text == "new")
    }

    @Test("替换图片写新文件并清理旧文件") func replaceImage() throws {
        let dir = makeTempDir()
        let images = ImageStore(directory: dir.appendingPathComponent("Images"))
        let repo = HistoryRepository(store: JSONHistoryStore(directory: dir), imageStore: images, limit: 10)
        let oldName = try images.save(Data([1, 2, 3]))
        repo.add(ClipItem(kind: .image, imageFileName: oldName, imageWidth: 1, imageHeight: 1))
        let updated = try repo.replaceImage(repo.items[0].id, pngData: Data([9, 9]), width: 2, height: 3)
        #expect(updated?.imageWidth == 2)
        #expect(updated?.imageHeight == 3)
        #expect(updated?.imageFileName != oldName)
        #expect(!FileManager.default.fileExists(atPath: images.url(for: oldName).path))
        let newName = try #require(updated?.imageFileName)
        #expect(FileManager.default.fileExists(atPath: images.url(for: newName).path))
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

@Suite("富内容读写", .serialized) struct RichClipboardTests {
    private func rtfData(_ text: String) -> Data {
        NSAttributedString(string: text).rtf(from: NSRange(location: 0, length: text.utf16.count), documentAttributes: [:])!
    }

    @Test("带 RTF 的文本识别为富文本并保留数据") func readsRich() throws {
        let pb = NSPasteboard(name: NSPasteboard.Name("PasteLiteTests-rich-\(UUID().uuidString)"))
        pb.declareTypes([.string, .rtf], owner: nil)
        pb.setString("bold text", forType: .string)
        pb.setData(rtfData("bold text"), forType: .rtf)
        guard case .rich(let plain, let rtf, _) = ClipboardReader.read(from: pb) else { Issue.record("期望富文本"); return }
        #expect(plain == "bold text" && rtf != nil)
        let factory = ClipItemFactory(imageStore: ImageStore(directory: makeTempDir()))
        let item = try factory.makeItem(from: .rich(plain: plain, rtf: rtf, html: nil), sourceBundleID: nil, sourceName: nil)
        #expect(item.kind == .richText && item.richTextData == rtf)
    }

    @Test("颜色读取为十六进制") func readsColor() {
        let pb = NSPasteboard(name: NSPasteboard.Name("PasteLiteTests-color-\(UUID().uuidString)"))
        pb.clearContents()
        pb.writeObjects([NSColor(srgbRed: 1, green: 0.5, blue: 0, alpha: 1)])
        guard case .color(let hex) = ClipboardReader.read(from: pb) else { Issue.record("期望颜色"); return }
        #expect(hex == "#FF8000")
    }

    @Test("纯文本优先级低于富文本：无 RTF/HTML 仍是文本") func plainStaysText() {
        let pb = NSPasteboard(name: NSPasteboard.Name("PasteLiteTests-plain-\(UUID().uuidString)"))
        pb.setString("just text", forType: .string)
        guard case .text = ClipboardReader.read(from: pb) else { Issue.record("期望文本"); return }
    }

    @Test("写回：富文本保留 RTF，纯文本模式丢弃") func writeBack() {
        let imageStore = ImageStore(directory: makeTempDir())
        let item = ClipItem(kind: .richText, text: "hello", richTextData: rtfData("hello"), htmlData: nil)
        let pb = NSPasteboard(name: NSPasteboard.Name("PasteLiteTests-write-\(UUID().uuidString)"))
        PasteService.write(to: pb, item: item, imageStore: imageStore, plainText: false)
        #expect(pb.data(forType: .rtf) == item.richTextData)
        #expect(pb.string(forType: .string) == "hello")
        pb.clearContents()
        PasteService.write(to: pb, item: item, imageStore: imageStore, plainText: true)
        #expect(pb.data(forType: .rtf) == nil && pb.string(forType: .string) == "hello")
    }

    @Test("写回颜色可被再次读取") func writeBackColor() {
        let imageStore = ImageStore(directory: makeTempDir())
        let item = ClipItem(kind: .color, text: "#3366CC", colorHex: "#3366CC")
        let pb = NSPasteboard(name: NSPasteboard.Name("PasteLiteTests-wc-\(UUID().uuidString)"))
        PasteService.write(to: pb, item: item, imageStore: imageStore, plainText: false)
        guard case .color(let hex) = ClipboardReader.read(from: pb) else { Issue.record("期望颜色"); return }
        #expect(hex == "#3366CC")
    }
}

@MainActor
@Suite("同步墓碑") struct SyncRepositoryTests {
    @Test("删除后远端同内容不再合并回来；重新复制则恢复") func tombstoneFlow() throws {
        let dir = makeTempDir()
        let tombstones = TombstoneStore(directory: dir)
        let repo = HistoryRepository(store: JSONHistoryStore(directory: dir), tombstoneStore: tombstones,
                                     imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 10)
        repo.add(ClipItem(kind: .text, text: "secret"))
        repo.remove(repo.items[0])
        #expect(repo.tombstones.contains("text:secret"))
        let added = repo.mergeSynced([ClipItem(kind: .text, text: "secret"), ClipItem(kind: .text, text: "fresh")])
        #expect(added == 1 && repo.items.map(\.text) == ["fresh"])
        repo.add(ClipItem(kind: .text, text: "secret"))
        #expect(!repo.tombstones.contains("text:secret"))
    }

    @Test("墓碑持久化并在重新加载时生效") func tombstonePersistence() throws {
        let dir = makeTempDir()
        let tombstones = TombstoneStore(directory: dir)
        let store = JSONHistoryStore(directory: dir)
        let repo = HistoryRepository(store: store, tombstoneStore: tombstones,
                                     imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 10)
        repo.add(ClipItem(kind: .text, text: "x"))
        repo.remove(repo.items[0])
        repo.flush()
        try tombstones.save(repo.tombstones)
        // 模拟另一台设备把同内容同步进本地文件
        try store.save([ClipItem(kind: .text, text: "x")])
        let reloaded = HistoryRepository(store: store, tombstoneStore: tombstones,
                                         imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 10)
        reloaded.load()
        #expect(reloaded.items.isEmpty)
    }

    @Test("合并接受远端墓碑") func remoteTombstones() {
        let dir = makeTempDir()
        let repo = HistoryRepository(store: JSONHistoryStore(directory: dir), imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 10)
        repo.mergeSynced([], remoteTombstones: ["text:z"])
        #expect(repo.tombstones.contains("text:z"))
    }
}

@MainActor
@Suite("iCloud 收件箱") struct InboxImportTests {
    @Test("txt / rtf / png 导入为卡片并移入 done") func importsFiles() throws {
        let dir = makeTempDir()
        let inbox = dir.appendingPathComponent("inbox")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        try "来自 iPhone 的文本".write(to: inbox.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
        try makePNG().write(to: inbox.appendingPathComponent("shot.png"))
        let rtf = NSAttributedString(string: "rich").rtf(from: NSRange(location: 0, length: 4), documentAttributes: [:])!
        try rtf.write(to: inbox.appendingPathComponent("r.rtf"))
        try Data("unknown".utf8).write(to: inbox.appendingPathComponent("skip.xyz"))

        let suite = UserDefaults(suiteName: "PasteLiteTests-\(UUID().uuidString)")!
        let settings = AppSettings(defaults: suite)
        let repo = HistoryRepository(store: JSONHistoryStore(directory: dir),
                                     imageStore: ImageStore(directory: dir.appendingPathComponent("Images")), limit: 50)
        let service = ICloudSyncService(settings: settings, repository: repo, imageStore: ImageStore(directory: dir.appendingPathComponent("Images")),
                                        factory: ClipItemFactory(imageStore: ImageStore(directory: dir.appendingPathComponent("Images"))),
                                        defaults: suite, root: dir)
        let imported = service.importInbox()
        #expect(imported == 3)
        #expect(repo.items.map(\.kind).sorted { $0.rawValue < $1.rawValue } == [.image, .richText, .text])
        #expect(repo.items.first { $0.kind == .richText }?.text == "rich")
        let done = try FileManager.default.contentsOfDirectory(at: inbox.appendingPathComponent("done"), includingPropertiesForKeys: nil)
        #expect(Set(done.map({ $0.lastPathComponent })) == ["note.txt", "shot.png", "r.rtf"])
        #expect(FileManager.default.fileExists(atPath: inbox.appendingPathComponent("skip.xyz").path))
        // 第二次不会重复导入
        #expect(service.importInbox() == 0)
    }
}

@Suite("链接列表自动拆分", .serialized) struct LinkListCaptureTests {
    @Test("纯链接列表拆成多条链接卡并保持顺序") func splitList() throws {
        let factory = ClipItemFactory(imageStore: ImageStore(directory: makeTempDir()))
        let items = try factory.makeItems(
            from: .text("https://a.com/1\nhttps://b.com/2\n"),
            sourceBundleID: "com.apple.Safari", sourceName: "Safari"
        )
        #expect(items.count == 2)
        #expect(items.allSatisfy { $0.kind == .link })
        #expect(items.map(\.urlString) == ["https://a.com/1", "https://b.com/2"])
        #expect(items.allSatisfy { $0.sourceName == "Safari" })
    }

    @Test("夹在正文里的链接保持原文") func proseStaysText() throws {
        let factory = ClipItemFactory(imageStore: ImageStore(directory: makeTempDir()))
        let items = try factory.makeItems(
            from: .text("看这个 https://a.com 很好"),
            sourceBundleID: nil, sourceName: nil
        )
        #expect(items.count == 1)
        #expect(items[0].kind == .text)
        #expect(items[0].text == "看这个 https://a.com 很好")
    }

    @Test("单条链接仍是一张卡") func singleLink() throws {
        let factory = ClipItemFactory(imageStore: ImageStore(directory: makeTempDir()))
        let items = try factory.makeItems(from: .text("https://a.com"),
                                          sourceBundleID: nil, sourceName: nil)
        #expect(items.count == 1)
        #expect(items[0].kind == .link)
    }
}

@Suite("Secret 落盘加密") struct SecretPersistenceTests {
    @Test("Secret 正文不写进 history.json，重新加载可还原") func encryptedHistory() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("SecretStore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = JSONHistoryStore(directory: dir)
        let item = ClipItem(kind: .text, text: "银行卡密码 123456", isSecret: true)
        try store.save([item])
        let raw = try String(contentsOf: store.fileURL, encoding: .utf8)
        #expect(!raw.contains("银行卡密码"))
        let loaded = try store.load()
        #expect(loaded.first?.text == "银行卡密码 123456")
        #expect(loaded.first?.secret == true)
    }
}

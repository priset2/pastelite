import AppKit
import Testing
@testable import PasteCore
@testable import PasteInfra

/// 监听器的测试一律用具名粘贴板：不写系统剪贴板（用户正在运行的 PasteLite 会把它记进真实历史）
@MainActor
@Suite("剪贴板监听", .serialized) struct ClipboardWatcherTests {
    private func makePasteboard() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("pastelite.tests.watcher.\(UUID().uuidString)"))
        pasteboard.clearContents()
        return pasteboard
    }

    /// 模拟一次复制：先声明类型、再填数据（真实应用就是这样，声明才会让变化序号跳）
    private func copy(_ value: String, to pasteboard: NSPasteboard) {
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString(value, forType: .string)
    }

    private func text(of capture: ClipboardCapture) -> String? {
        guard case .text(let value) = capture.payload else { return nil }
        return value
    }

    private func kind(of capture: ClipboardCapture) -> ClipKind { capture.payload.kind }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(nanoseconds: 5_000_000) }
    }

    private func tinyPNG() -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    @Test("文字当场读出来；没有新变化不重复") func capturesText() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        copy("hello", to: pasteboard)
        watcher.captureNow()
        let count = captures.count
        let first = captures.first.map { text(of: $0) }
        let refines = captures.first?.refines
        #expect(count == 1)
        #expect(first == "hello")
        #expect(refines == nil)

        watcher.captureNow()
        #expect(captures.count == 1)
    }

    @Test("自己写进剪贴板的不记录") func skipsOwnWrites() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        copy("mine", to: pasteboard)
        watcher.sync()
        watcher.captureNow()
        #expect(captures.isEmpty)
    }

    @Test("暂停期间的变化被消费掉，恢复后也不补录") func paused() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        watcher.isPaused = true
        copy("a", to: pasteboard)
        watcher.captureNow()
        #expect(captures.isEmpty)
        watcher.isPaused = false
        watcher.captureNow()
        #expect(captures.isEmpty)

        copy("b", to: pasteboard)
        watcher.captureNow()
        let count = captures.count
        let value = captures.first.map { text(of: $0) }
        #expect(count == 1)
        #expect(value == "b")
    }

    @Test("「不记录下一次复制」只跳过紧接着的那一次") func ignoresNextCopy() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        watcher.ignoresNextCopy = true
        copy("one", to: pasteboard)
        watcher.captureNow()
        let skipped = captures.count
        let flagAfterSkip = watcher.ignoresNextCopy
        #expect(skipped == 0)
        #expect(flagAfterSkip == false)

        copy("two", to: pasteboard)
        watcher.captureNow()
        #expect(captures.count == 1)
        #expect(captures.first.map { text(of: $0) } == "two")
    }

    @Test("勾选之前就在等的那段空白，不会把「不记录下一次复制」耗掉") func pendingJunkDoesNotConsumeIgnore() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        // 空白文本是读不出内容的，会一直挂着等；旧逻辑当场就翻篇，所以没有这个问题
        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("   \n", forType: .string)
        watcher.captureNow()
        #expect(captures.isEmpty)

        watcher.ignoresNextCopy = true
        watcher.captureNow()
        let stillArmed = watcher.ignoresNextCopy
        // 开关还在，而且紧接着的那次复制被跳过
        copy("one-time code", to: pasteboard)
        watcher.captureNow()
        let skipped = captures.count
        let consumed = watcher.ignoresNextCopy
        #expect(stillArmed)
        #expect(skipped == 0)
        #expect(consumed == false)

        copy("after", to: pasteboard)
        watcher.captureNow()
        #expect(captures.count == 1)
        #expect(captures.first.map { text(of: $0) } == "after")
    }

    @Test("密码管理器标记为保密的内容不记录") func skipsConcealed() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        pasteboard.declareTypes([.string, NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")], owner: nil)
        pasteboard.setString("hunter2", forType: .string)
        watcher.captureNow()
        watcher.captureNow()
        #expect(captures.isEmpty)
    }

    @Test("先声明类型、后填数据：读不出来时接着等，数据到了就记下来") func waitsForData() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        // 很多应用就是这么写剪贴板的。填数据不会让变化序号再跳，
        // 这一下读不到就放弃的话，这次复制永远不会进历史
        pasteboard.declareTypes([.string], owner: nil)
        let declared = pasteboard.changeCount
        watcher.captureNow()
        let beforeData = captures.count
        #expect(beforeData == 0)

        pasteboard.setString("合同", forType: .string)
        let filled = pasteboard.changeCount
        watcher.captureNow()
        let value = captures.first.map { text(of: $0) }
        #expect(filled == declared)
        #expect(captures.count == 1)
        #expect(value == "合同")
    }

    @Test("刚清空、还没写入的那一瞬间被轮询到：不能当作「没有内容」") func emptyAfterClear() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        // 「清空 → 写入」是最常见的写法。清空让变化序号跳了，写入却不会：
        // 这一轮看到的是一块空剪贴板，就此翻篇的话这次复制就丢了
        pasteboard.clearContents()
        let cleared = pasteboard.changeCount
        watcher.captureNow()
        let afterClear = captures.count
        #expect(afterClear == 0)

        pasteboard.setString("合同", forType: .string)
        let filled = pasteboard.changeCount
        watcher.captureNow()
        let value = captures.first.map { text(of: $0) }
        #expect(filled == cleared)
        #expect(captures.count == 1)
        #expect(value == "合同")
    }

    @Test("等太久就放弃，之后才到的数据不再算数") func givesUp() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        watcher.giveUpAfter = 0
        pasteboard.declareTypes([.string], owner: nil)
        watcher.captureNow()
        pasteboard.setString("too late", forType: .string)
        watcher.captureNow()
        #expect(captures.isEmpty)
    }

    @Test("只有不认识的类型：等一阵子后放弃，不耽误后面的复制") func unknownTypes() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        pasteboard.declareTypes([NSPasteboard.PasteboardType("com.example.private-format")], owner: nil)
        watcher.giveUpAfter = 0
        watcher.captureNow()
        #expect(captures.isEmpty)

        // 翻篇不影响紧随其后的正常复制
        watcher.giveUpAfter = 2
        pasteboard.clearContents()
        pasteboard.setString("real", forType: .string)
        watcher.captureNow()
        #expect(captures.count == 1)
        #expect(captures.first.map { text(of: $0) } == "real")
    }

    @Test("先只有纯文本、随后才补上富文本：当作同一张的补充，不新增") func refinesWhenFormatsArrive() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        pasteboard.declareTypes([.string, .rtf], owner: nil)
        pasteboard.setString("合同", forType: .string)
        watcher.captureNow()
        let firstID = captures.first?.id
        let countAfterText = captures.count
        #expect(countAfterText == 1)

        // 补数据不会让变化序号再跳，只能靠读出来之后再盯一会儿
        let rtf = Data("rtf-bytes".utf8)
        pasteboard.setData(rtf, forType: .rtf)
        watcher.captureNow()
        let countAfterRich = captures.count
        let refines = captures.last?.refines
        let sameID = captures.last?.id
        #expect(countAfterRich == 2)
        #expect(refines == firstID)
        #expect(sameID == firstID)
        guard case .rich(let plain, let richData, _) = captures.last?.payload else { Issue.record("期望富文本"); return }
        #expect(plain == "合同")
        #expect(richData == rtf)

        // 内容没有再变就不重复交
        watcher.captureNow()
        #expect(captures.count == 2)
    }

    @Test("盯梢期间来源改了内容：更新同一张") func refinesWhenContentChanges() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("草稿", forType: .string)
        watcher.captureNow()
        let firstID = captures.first?.id

        pasteboard.setString("定稿", forType: .string)
        watcher.captureNow()
        let refines = captures.last?.refines
        let value = captures.last.map { text(of: $0) }
        #expect(captures.count == 2)
        #expect(refines == firstID)
        #expect(value == "定稿")
    }

    @Test("片刻之间又复制了同一段：算补充；过了盯梢时间再复制就是新的一张") func sameTextAgain() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        copy("a", to: pasteboard)
        watcher.captureNow()
        let firstID = captures.first?.id

        pasteboard.clearContents()
        pasteboard.setString("a", forType: .string)
        watcher.captureNow()
        let refines = captures.last?.refines
        #expect(captures.count == 2)
        #expect(refines == firstID)

        watcher.settleWindow = 0
        pasteboard.clearContents()
        pasteboard.setString("a", forType: .string)
        watcher.captureNow()
        let thirdRefines = captures.last?.refines
        let thirdID = captures.last?.id
        #expect(captures.count == 3)
        #expect(thirdRefines == nil)
        #expect(thirdID != firstID)
    }

    @Test("自己写了剪贴板之后，盯梢结束") func syncEndsSettling() {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        pasteboard.declareTypes([.string], owner: nil)
        pasteboard.setString("a", forType: .string)
        watcher.captureNow()
        watcher.sync()
        pasteboard.setString("changed", forType: .string)
        watcher.captureNow()
        #expect(captures.count == 1)
    }

    private func copyImage(to pasteboard: NSPasteboard) {
        pasteboard.declareTypes([.png], owner: nil)
        pasteboard.setData(tinyPNG(), forType: .png)
    }

    @Test("图片放到后台算，主线程不等；算完列表里就有它") func imageInBackground() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, readQueue: .main)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        copyImage(to: pasteboard)
        watcher.captureNow()
        let beforeCompute = captures.count
        #expect(beforeCompute == 0)

        await waitUntil { captures.count == 1 }
        guard case .image(_, let width, let height)? = captures.first?.payload else { Issue.record("期望图片"); return }
        #expect(captures.count == 1)
        #expect(width == 2)
        #expect(height == 2)
    }

    @Test("先复制图片、紧接着复制文字：仍然按复制的先后交出去") func keepsOrder() async {
        let pasteboard = makePasteboard()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, readQueue: .main)
        var captures: [ClipboardCapture] = []
        watcher.onCapture = { captures.append($0) }

        copyImage(to: pasteboard)
        watcher.captureNow()
        pasteboard.clearContents()
        pasteboard.setString("after", forType: .string)
        watcher.captureNow()
        // 文字是当场读到的，但要排在还在后台算的那张图片后面
        #expect(captures.isEmpty)

        await waitUntil { captures.count == 2 }
        let kinds = captures.map { kind(of: $0) }
        #expect(kinds == [.image, .text])
    }

    @Test("默认 0.1 秒轮询一次") func defaultInterval() {
        let watcher = ClipboardWatcher(pasteboard: makePasteboard())
        #expect(watcher.interval == 0.1)
    }
}

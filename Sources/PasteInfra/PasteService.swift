import AppKit
import ApplicationServices
import Carbon
import PasteCore
import UniformTypeIdentifiers

/// 把条目写回剪贴板并模拟 ⌘V 粘贴到目标应用。
@MainActor
public protocol PasteExecuting: AnyObject {
    func write(_ item: ClipItem, plainText: Bool)
    func paste(into application: NSRunningApplication?) async throws
    /// 粘贴完把光标往左移几个字符（片段里的 `{cursor}`）；默认实现不管光标
    func paste(into application: NSRunningApplication?, cursorBack: Int) async throws
}

extension PasteExecuting {
    public func paste(into application: NSRunningApplication?, cursorBack: Int) async throws {
        try await paste(into: application)
    }
}

@MainActor
public final class PasteService: PasteExecuting {
    public enum PasteError: LocalizedError {
        case accessibilityDenied
        case noTargetApplication

        public var errorDescription: String? {
            switch self {
            case .accessibilityDenied:
                return "PasteLite 需要「辅助功能」权限，才能把内容粘贴到其他应用。"
            case .noTargetApplication:
                return "没有可以粘贴的目标应用。"
            }
        }
    }

    /// 写入剪贴板后回调（用于让监听器跳过自己写入的变化）
    public var onWrite: (() -> Void)?
    /// 一次 ⌘V 真正发出去之后回调，带上刚才写出去的那张卡片。
    /// 面板、粘贴队列、Agent 接口都经由这里粘贴，「常用」排序因此在同一个地方记数
    public var onPasteCompleted: ((UUID) -> Void)?
    /// 最近一次写到剪贴板的卡片；⌘V 成功后用它回调 onPasteCompleted
    private var lastWrittenItemID: UUID?

    private let imageStore: ImageStore
    /// 「粘贴为文件」写出来的文件放在这里。测试里指到临时目录，不去碰用户真正的数据目录
    public var exportDirectory: URL = AppPaths.applicationSupport.appendingPathComponent("导出的文件", isDirectory: true)

    public init(imageStore: ImageStore) {
        self.imageStore = imageStore
    }

    nonisolated public static func write(to pasteboard: NSPasteboard, item: ClipItem, imageStore: ImageStore, plainText: Bool) {
        pasteboard.clearContents()
        switch item.kind {
        case .text:
            pasteboard.setString(item.text ?? "", forType: .string)
        case .link:
            let url = item.urlString ?? item.text ?? ""
            pasteboard.setString(url, forType: .string)
            if !plainText { pasteboard.setString(url, forType: .URL) }
        case .richText:
            var types: [NSPasteboard.PasteboardType] = [.string]
            if item.richTextData != nil, !plainText { types.append(.rtf) }
            if item.htmlData != nil, !plainText { types.append(.html) }
            pasteboard.declareTypes(types, owner: nil)
            pasteboard.setString(item.text ?? "", forType: .string)
            if let rtf = item.richTextData, !plainText { pasteboard.setData(rtf, forType: .rtf) }
            if let html = item.htmlData, !plainText { pasteboard.setData(html, forType: .html) }
        case .color:
            let hex = item.colorHex ?? "#000000"
            if let rgb = ColorHex.parse(hex) {
                let color = NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
                pasteboard.declareTypes([NSPasteboard.PasteboardType("com.apple.color"), .string], owner: nil)
                pasteboard.writeObjects([color])
                pasteboard.setString(hex, forType: .string)
            } else {
                pasteboard.setString(hex, forType: .string)
            }
        case .pdf:
            if let name = item.pdfFileName {
                let url = imageStore.url(for: name)
                if FileManager.default.fileExists(atPath: url.path) {
                    pasteboard.writeObjects([url as NSURL])
                    if let data = try? Data(contentsOf: url) { pasteboard.setData(data, forType: .pdf) }
                }
            }
        case .image:
            guard let name = item.imageFileName,
                  let data = try? Data(contentsOf: imageStore.url(for: name)),
                  let image = NSImage(data: data) else { return }
            pasteboard.setData(data, forType: .png)
            pasteboard.writeObjects([image])
        case .file:
            let urls = item.filePaths.compactMap { URL(fileURLWithPath: $0) }
            pasteboard.writeObjects(urls as [NSURL])
        }
    }

    /// 当前系统剪贴板里的纯文本（片段变量 {clipboard} 用）
    public var clipboardText: String? {
        NSPasteboard.general.string(forType: .string)
    }

    /// 直接写一段纯文本（合并复制等）
    public func writeText(_ text: String) {
        lastWrittenItemID = nil
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    /// 写一段不该进入历史的文本（如 Agent token）：额外声明「保密、瞬态」类型。
    /// PasteLite 自己不会记录，遵循 nspasteboard 约定的其它剪贴板工具也会跳过。
    /// 不能直接写 `NSPasteboard.general`——那样会绕过 `onWrite`，被自己的监听器记成一张卡片并同步上云。
    public func writeSensitiveText(_ text: String) {
        lastWrittenItemID = nil
        let board = NSPasteboard.general
        board.clearContents()
        board.declareTypes([.string,
                            .init("org.nspasteboard.ConcealedType"),
                            .init("org.nspasteboard.TransientType")], owner: nil)
        board.setString(text, forType: .string)
        onWrite?()
    }

    /// 这张卡片能不能以文件形式粘贴（图片、有文字的文本 / 富文本）。只做判断，不读图片数据
    public func canWriteAsFile(_ item: ClipItem) -> Bool {
        fileProposal(for: item) != nil
    }

    /// 以「文件」形式写入剪贴板：图片 → PNG，文本 → TXT。
    /// 访达、邮件、聊天软件收到的是一个文件，而不是图片数据或一段文字。
    /// 用文件承诺实现：内容在接收方真正取用时才写进它的目标目录，本地不留临时文件。
    @discardableResult
    public func writeFile(_ item: ClipItem, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let proposal = fileProposal(for: item) else { return false }
        let delegate = FilePromiseDelegate(fileName: proposal.name, data: proposal.data)
        pasteboard.clearContents()
        guard pasteboard.writeObjects([NSFilePromiseProvider(fileType: proposal.type, delegate: delegate)]) else {
            return false
        }
        // delegate 必须活到接收方把文件取走为止（通常在粘贴后的几秒内），到点再释放
        promises.append(delegate)
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self] in
            self?.promises.removeAll { $0 === delegate }
        }
        lastWrittenItemID = item.id
        onWrite?()
        return true
    }

    /// 这张卡片以文件形式写出时的文件名、类型与内容；没有文件形态时为 nil
    func fileProposal(for item: ClipItem) -> (name: String, type: String, data: Data)? {
        let stamp = Self.fileStamp.string(from: Date())
        switch item.kind {
        case .image:
            guard let name = item.imageFileName,
                  let data = try? Data(contentsOf: imageStore.url(for: name)) else { return nil }
            return ("PasteLite-\(stamp).png", UTType.png.identifier, data)
        case .text:
            let text = item.text ?? ""
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return ("PasteLite-\(stamp).txt", UTType.plainText.identifier, Data(text.utf8))
        case .richText:
            // 带格式：有 RTF 存 RTF，只有 HTML 存 HTML，都没有退回纯文本
            if let rtf = item.richTextData, !rtf.isEmpty {
                return ("PasteLite-\(stamp).rtf", UTType.rtf.identifier, rtf)
            }
            if let html = item.htmlData, !html.isEmpty {
                return ("PasteLite-\(stamp).html", UTType.html.identifier, html)
            }
            let text = item.text ?? ""
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return ("PasteLite-\(stamp).txt", UTType.plainText.identifier, Data(text.utf8))
        case .pdf:
            guard let name = item.pdfFileName,
                  let data = try? Data(contentsOf: imageStore.url(for: name)) else { return nil }
            return ("PasteLite-\(stamp).pdf", UTType.pdf.identifier, data)
        case .link:
            // 网址：存成双击就能打开的网页快捷方式
            guard let address = item.urlString ?? item.text, URL(string: address)?.scheme != nil else { return nil }
            let escaped = address.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            let webloc = """
            <?xml version="1.0" encoding="UTF-8"?>
            <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
            <plist version="1.0"><dict><key>URL</key><string>\(escaped)</string></dict></plist>
            """
            return ("PasteLite-\(stamp).webloc", UTType.propertyList.identifier, Data(webloc.utf8))
        case .color, .file:
            // 颜色没有对应的文件形态；文件卡本身就是文件
            return nil
        }
    }

    /// 「粘贴为文件」：把卡片写成一个真正的文件，做成一张文件卡片排在面板最前面。
    /// 之后它和从访达里复制的文件一样：粘贴时交给对方的是这个文件。
    /// 图片 → PNG，文本 → TXT；没有文件形态的卡片（链接、颜色）返回 nil
    public func exportAsFileCard(_ item: ClipItem, now: Date = Date()) -> ClipItem? {
        guard let file = fileData(for: item) else { return nil }
        let directory = exportDirectory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = Self.uniqueURL(for: file.name, in: directory)
            try file.data.write(to: url, options: .atomic)
            return ClipItem(createdAt: now, kind: .file, filePaths: [url.path], sourceName: "PasteLite")
        } catch {
            return nil
        }
    }

    /// 同名的文件已经存在时依次加 -1、-2
    static func uniqueURL(for fileName: String, in directory: URL) -> URL {
        ClipboardReader.uniqueURL(for: fileName, in: directory)
    }

    /// 「粘贴为文件」要写出的文件名和内容；没有文件形态时为 nil
    public func fileData(for item: ClipItem) -> (name: String, data: Data)? {
        guard let proposal = fileProposal(for: item) else { return nil }
        return (proposal.name, proposal.data)
    }

    private static let fileStamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

    private var promises: [FilePromiseDelegate] = []

    public func write(_ item: ClipItem, plainText: Bool) {
        lastWrittenItemID = item.id
        Self.write(to: .general, item: item, imageStore: imageStore, plainText: plainText)
        onWrite?()
    }

    public func paste(into application: NSRunningApplication?) async throws {
        try await paste(into: application, cursorBack: 0)
    }

    /// - Parameter cursorBack: 粘贴完把光标往左移几个字符（片段里的 `{cursor}`）。最多 200，免得手误写了成千上万个
    public func paste(into application: NSRunningApplication?, cursorBack: Int) async throws {
        guard AXIsProcessTrusted() else { throw PasteError.accessibilityDenied }
        guard let application else { throw PasteError.noTargetApplication }

        // 目标应用本来就是前台（面板没有抢到激活时）：不用再激活一次
        if !Self.isFrontmost(application) { application.activate(from: .current, options: []) }

        // 等目标应用真正成为前台，再发送按键；最多等 0.6 s。
        // 每 10ms 看一次：原来 30ms 一次，激活完了平均还要多等十几毫秒
        for attempt in 0..<60 {
            if Self.isFrontmost(application) { break }
            // 等了一半还没动静（偶尔有别的应用抢在中间激活了）：再要一次
            if attempt == 30 { application.activate(from: .current, options: []) }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        guard Self.isFrontmost(application) else {
            throw PasteError.noTargetApplication
        }
        // 刚成为前台时它的窗口还没接管键盘焦点，稍等一下再发，否则这一下 ⌘V 会丢
        try await Task.sleep(nanoseconds: 35_000_000)
        Self.postCommandV()
        Log.paste.debug("posted ⌘V to \(application.bundleIdentifier ?? "?", privacy: .public)")
        if let id = lastWrittenItemID { onPasteCompleted?(id) }
        let steps = min(max(cursorBack, 0), Self.maxCursorSteps)
        guard steps > 0 else { return }
        // 等目标应用把粘贴的内容消化完再移光标；逐个发 ←，中间留一点间隔
        try await Task.sleep(nanoseconds: 120_000_000)
        for _ in 0..<steps {
            Self.postArrowLeft()
            try await Task.sleep(nanoseconds: 8_000_000)
        }
    }

    static let maxCursorSteps = 200

    nonisolated private static func isFrontmost(_ application: NSRunningApplication) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier
    }

    static func postCommandV() {
        let source = CGEventSource(stateID: .hidSystemState)
        let key = CGKeyCode(kVK_ANSI_V)
        if let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true) {
            down.flags = .maskCommand
            down.post(tap: .cgAnnotatedSessionEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) {
            up.flags = .maskCommand
            up.post(tap: .cgAnnotatedSessionEventTap)
        }
    }

    static func postArrowLeft() {
        let source = CGEventSource(stateID: .hidSystemState)
        let key = CGKeyCode(kVK_LeftArrow)
        if let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true) {
            down.post(tap: .cgAnnotatedSessionEventTap)
        }
        if let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) {
            up.post(tap: .cgAnnotatedSessionEventTap)
        }
    }

    public static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}

/// 「粘贴为文件」的文件承诺：接收方（访达、邮件等）要文件时才把内容写出来
final class FilePromiseDelegate: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    private let fileName: String
    private let data: Data
    private let queue: OperationQueue

    init(fileName: String, data: Data) {
        self.fileName = fileName
        self.data = data
        queue = OperationQueue()
        queue.name = "com.pastelite.file-promise"
        queue.maxConcurrentOperationCount = 1
    }

    @MainActor
    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider,
                             fileNameForType fileType: String) -> String {
        fileName
    }

    @MainActor
    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider,
                             fileNameForType fileType: String, proposedFileName: String?) -> String {
        fileName
    }

    func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider,
                             writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        do {
            try data.write(to: url, options: .atomic)
            completionHandler(nil)
        } catch {
            completionHandler(error)
        }
    }

    func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        queue
    }
}

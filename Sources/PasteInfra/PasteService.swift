import AppKit
import ApplicationServices
import Carbon
import PasteCore

/// 把条目写回剪贴板并模拟 ⌘V 粘贴到目标应用。
@MainActor
public protocol PasteExecuting: AnyObject {
    func write(_ item: ClipItem, plainText: Bool)
    func paste(into application: NSRunningApplication?) async throws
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

    private let imageStore: ImageStore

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
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(text, forType: .string)
    }

    public func write(_ item: ClipItem, plainText: Bool) {
        Self.write(to: .general, item: item, imageStore: imageStore, plainText: plainText)
        onWrite?()
    }

    public func paste(into application: NSRunningApplication?) async throws {
        guard AXIsProcessTrusted() else { throw PasteError.accessibilityDenied }
        guard let application else { throw PasteError.noTargetApplication }

        application.activate(from: .current, options: [])

        // 等待目标应用真正成为前台，再发送按键；最多等 0.6 s
        for _ in 0..<20 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier { break }
            try await Task.sleep(nanoseconds: 30_000_000)
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == application.processIdentifier else {
            throw PasteError.noTargetApplication
        }
        try await Task.sleep(nanoseconds: 60_000_000)
        Self.postCommandV()
        Log.paste.debug("posted ⌘V to \(application.bundleIdentifier ?? "?", privacy: .public)")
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

    public static func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}

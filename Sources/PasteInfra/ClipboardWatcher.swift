import AppKit
import Combine
import PasteCore

/// 一次被识别的复制
public struct ClipboardCapture {
    /// 这次复制的编号
    public let id: UUID
    public let payload: ClipPayload
    public let sourceBundleID: String?
    public let sourceName: String?
    /// 非 nil：这次读到的是那一次复制的后续写入（比如先有纯文本、随后才有富文本），
    /// 应当更新那张已经加进去的卡片，而不是新增一张
    public let refines: UUID?
}

/// 轮询系统剪贴板变化（无需辅助功能权限，开销极低：读一次变化序号约 1 微秒）。
///
/// 系统剪贴板有个容易踩的特点：**变化序号只在「清空」和「声明类型」时跳，之后往这些类型里填数据不会再跳。**
/// 而应用写剪贴板的常见顺序就是「清空 → 声明类型 → 一样一样地填」。所以只盯着序号是不够的：
/// 轮询到的时候剪贴板可能是空的、或者只有一半。这里做了四件事：
/// - 每 0.1 秒看一次，复制完最多等这么久就被发现；
/// - 读不出内容不马上放弃——空的、还没数据的都接着重试（见 `giveUpAfter`）；
/// - 读出来之后再盯一小会儿（见 `settleWindow`）：内容变全了（比如补上了富文本）就当作对前一张的补充；
/// - 图片、PDF 的转码和降采样放到后台线程算（取数据还在主线程，见 `ClipboardReader`），复制一张大图主线程不再卡住。
@MainActor
public final class ClipboardWatcher: ObservableObject {
    /// 读到新内容时回调
    public var onCapture: ((ClipboardCapture) -> Void)?
    /// 暂停记录：暂停期间复制的内容不进入历史，剪贴板变化照常被消费掉，恢复后也不会补录。
    /// 不持久化——重启后总是恢复记录，免得用户忘了自己曾经暂停过。
    @Published public var isPaused = false
    /// 只跳过下一次复制，适合「马上要复制一个不想留痕的东西」。不持久化
    @Published public var ignoresNextCopy = false {
        didSet { if ignoresNextCopy { ignoreArmedAt = Date() } }
    }
    /// 上一次勾选「不记录下一次复制」的时刻。读不出来的变化会挂起一会儿，开关只能管勾选之后发生的变化
    private var ignoreArmedAt = Date.distantPast

    /// 发现了变化但读不出内容时，最多重试这么久。重试只是看一眼有没有数据，几乎没有开销
    public var giveUpAfter: TimeInterval = 2.0
    /// 一次复制读出来之后，再盯这么久：这期间内容变了，就是同一次复制补上了更多
    public var settleWindow: TimeInterval = 0.5

    private let pasteboard: NSPasteboard
    private let readQueue: DispatchQueue
    /// 已经处理完的变化序号
    private var lastChangeCount: Int
    /// 发现了变化、但还没读到内容（来源应用还没填数据）
    private var pendingCount: Int?
    private var pendingSince = Date.distantPast
    /// 正在后台计算的图片 / PDF 有几个
    private var computingInBackground = 0
    /// 后面读到、但要排在还在后台计算的那几张之后交出去的
    private var queued: [ClipboardCapture] = []
    /// 最近一次采集。分步写入时靠它认出「这是同一次复制的后半截」
    private var lastCapture: (id: UUID, text: String, at: Date, source: (String?, String?))?
    /// 最近一次采集时剪贴板内容的样子；盯梢期间拿它比较「变没变」
    private var lastFingerprint: Fingerprint?
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    public let interval: TimeInterval

    /// - Parameters:
    ///   - pasteboard: 默认系统剪贴板。测试里传一个具名的，不去碰用户真正的剪贴板
    ///   - readQueue: 图片、PDF 的转码在这条队列上算。必须是串行的，否则两次复制的内容会交错
    public init(pasteboard: NSPasteboard = .general, interval: TimeInterval = 0.1,
                readQueue: DispatchQueue = DispatchQueue(label: "com.pastelite.clipboard-read", qos: .userInitiated)) {
        self.pasteboard = pasteboard
        self.interval = interval
        self.readQueue = readQueue
        self.lastChangeCount = pasteboard.changeCount
    }

    public func start() {
        guard timer == nil else { return }
        lastChangeCount = pasteboard.changeCount
        pendingCount = nil
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            // Timer 已挂在主 RunLoop 上，直接执行，避免每 100ms 创建一个 Task
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        // 关掉 App Nap：无窗口的菜单栏应用在后台会被降频，轮询会明显变慢
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep],
            reason: "监听剪贴板"
        )
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    /// 立刻检查一次（面板显示前调用，保证刚复制的内容已经在列表里）。
    /// 图片、PDF 例外：它们在后台算，算完了列表会自己更新，面板不必等
    public func captureNow() {
        tick()
    }

    /// 程序自身写入剪贴板后调用，避免把自己粘贴出去的内容再次记录
    public func sync() {
        lastChangeCount = pasteboard.changeCount
        pendingCount = nil
        lastCapture = nil
        lastFingerprint = nil
    }

    private func tick() {
        watchSettling()

        let count = pasteboard.changeCount
        if count != lastChangeCount {
            // 新的变化顶掉了还没读出来的上一次：按新的算，重新计时
            if count != pendingCount { pendingSince = Date() }
            pendingCount = count
        }
        guard let pending = pendingCount else { return }

        // 暂停、不该记录的内容：这次变化直接消费掉
        if isPaused { finish(pending); return }
        if ignoresNextCopy {
            // 勾选之前就在等的那一次（比如一段空白）不算数，不能把这个开关耗掉
            if pendingSince >= ignoreArmedAt { ignoresNextCopy = false }
            finish(pending)
            return
        }
        if ClipboardReader.isIgnored(pasteboard) { finish(pending); return }
        // 等了这么久还读不出：确实没有可记录的内容（只有不认识的类型、空白文本之类），不再重试
        if Date().timeIntervalSince(pendingSince) >= giveUpAfter { finish(pending); return }

        // 刚清空、还没声明类型，或者声明了类型还没填数据：都是来源应用没写完，等下一轮。
        // 最常见的写法就是「清空 → 写入」，而写入不会让变化序号再跳——这一下放弃了，这次复制就再也发现不了
        guard let types = pasteboard.types, !types.isEmpty,
              let draft = ClipboardReader.draft(from: pasteboard) else { return }
        finish(pending)
        let source = currentSource()

        switch draft {
        case .ready(let payload):
            deliver(payload, source: source, refining: nil)
        case .bitmap, .pdf, .other:
            // 转码、降采样、数页数、把没见过的内容写成文件，放后台。大图要几百毫秒，放主线程上热键和面板都会卡住
            computingInBackground += 1
            readQueue.async { [weak self] in
                let payload = ClipboardReader.finish(draft)
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.didFinishInBackground(payload, source: source) }
                }
            }
        }
    }

    /// 一次复制读出来之后，再盯 `settleWindow` 这么久。
    ///
    /// 来源应用常常先声明类型、再一样一样地填，而填数据不会让变化序号再跳。
    /// 所以第一次可能只读到纯文本，过一会儿才补上富文本。这期间内容变了，就当作对前一张的补充
    private func watchSettling() {
        guard let last = lastCapture, Date().timeIntervalSince(last.at) < settleWindow else { return }
        guard !isPaused, !ClipboardReader.isIgnored(pasteboard),
              !ClipboardReader.containsHeavyTypes(pasteboard) else { return }
        guard case .ready(let payload)? = ClipboardReader.draft(from: pasteboard) else { return }
        let fingerprint = Fingerprint(payload)
        guard fingerprint != lastFingerprint else { return }
        // 没有新的声明，就是同一次复制在往后写：更新刚才那张，不新增
        lastFingerprint = fingerprint
        deliver(payload, source: last.source, refining: last.id)
    }

    private func didFinishInBackground(_ payload: ClipPayload?, source: (String?, String?)) {
        computingInBackground -= 1
        // 解不出来（nil）的就丢掉：这次变化在取到数据时就已经算处理完了
        if let payload { emit(makeCapture(payload, source: source, refining: nil)) }
        // 等前面的都算完了，排在后面的按先后顺序跟上
        if computingInBackground == 0 {
            for capture in queued { emit(capture) }
            queued.removeAll()
        }
    }

    private func finish(_ count: Int) {
        lastChangeCount = max(lastChangeCount, count)
        pendingCount = nil
    }

    private func deliver(_ payload: ClipPayload, source: (String?, String?), refining: UUID?) {
        let capture = makeCapture(payload, source: source, refining: refining)
        // 有图片还在后台算：它先复制的，得排在它后面
        if computingInBackground > 0 { queued.append(capture) } else { emit(capture) }
    }

    /// - Parameter refining: 明确要补充的那一次复制；nil 表示由这里判断是不是同一段文字又出现了一次
    private func makeCapture(_ payload: ClipPayload, source: (String?, String?), refining: UUID?) -> ClipboardCapture {
        let text = Self.plainText(of: payload)
        var target = refining
        if target == nil, let last = lastCapture, Date().timeIntervalSince(last.at) < settleWindow,
           let text, !text.isEmpty, text == last.text {
            // 刚复制过的同一段文字在片刻之间又出现，还带着更多信息（富文本、链接）：是同一次复制的后半截
            target = last.id
        }
        let capture = ClipboardCapture(id: target ?? UUID(), payload: payload,
                                       sourceBundleID: source.0, sourceName: source.1, refines: target)
        // 补充不延长盯梢的时间，免得一段内容来来回回地改，一直盯着
        let firstSeen = target == nil ? Date() : (lastCapture?.at ?? Date())
        lastCapture = (capture.id, text ?? "", firstSeen, source)
        lastFingerprint = Fingerprint(payload)
        return capture
    }

    private func emit(_ capture: ClipboardCapture) {
        Log.clipboard.debug("captured \(capture.payload.kind.rawValue, privacy: .public)")
        onCapture?(capture)
    }

    private func currentSource() -> (String?, String?) {
        let app = NSWorkspace.shared.frontmostApplication
        // 自己写进剪贴板的内容不记来源，免得记成「来自 PasteLite」
        if app?.bundleIdentifier == Bundle.main.bundleIdentifier { return (nil, nil) }
        return (app?.bundleIdentifier, app?.localizedName)
    }

    /// 剪贴板内容的样子。只用来比较「变没变」，只留哈希不留内容本身。
    /// 文字必须比哈希而不是长度：来源把「草稿」改成「定稿」，字数是一样的
    private struct Fingerprint: Equatable {
        let kind: ClipKind
        let textHash: Int
        let formatHashes: [Int]

        init(_ payload: ClipPayload) {
            switch payload {
            case .text(let text):
                kind = .text; textHash = text.hashValue; formatHashes = []
            case .link(let url):
                kind = .link; textHash = url.absoluteString.hashValue; formatHashes = []
            case .rich(let plain, let rtf, let html):
                kind = .richText; textHash = plain.hashValue
                formatHashes = [rtf?.hashValue ?? 0, html?.hashValue ?? 0]
            case .color(let hex):
                kind = .color; textHash = hex.hashValue; formatHashes = []
            case .image(let data, _, _), .pdf(let data, _):
                // 图片、PDF 不走盯梢（见 containsHeavyTypes），留个大小就够了
                kind = payload.kind; textHash = data.count; formatHashes = []
            case .files(let urls):
                kind = .file; textHash = urls.count; formatHashes = []
            }
        }
    }

    /// 各种载荷对应的纯文本；图片、PDF、文件、颜色没有
    static func plainText(of payload: ClipPayload) -> String? {
        switch payload {
        case .text(let text): return text
        case .link(let url): return url.absoluteString
        case .rich(let plain, _, _): return plain
        case .color, .image, .pdf, .files: return nil
        }
    }
}

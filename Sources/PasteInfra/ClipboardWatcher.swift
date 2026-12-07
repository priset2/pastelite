import AppKit
import Combine
import PasteCore

/// 轮询系统剪贴板变化（无需辅助功能权限，开销极低）。
@MainActor
public final class ClipboardWatcher: ObservableObject {
    /// 读取到新内容时回调（payload, 来源应用 bundleID, 来源应用名）
    public var onCapture: ((ClipPayload, String?, String?) -> Void)?
    /// 暂停记录：暂停期间复制的内容不进入历史，剪贴板变化照常被消费掉，恢复后也不会补录。
    /// 不持久化——重启后总是恢复记录，免得用户忘了自己曾经暂停过。
    @Published public var isPaused = false

    private let pasteboard = NSPasteboard.general
    private var lastChangeCount: Int
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    public let interval: TimeInterval

    public init(interval: TimeInterval = 0.3) {
        self.interval = interval
        self.lastChangeCount = pasteboard.changeCount
    }

    public func start() {
        guard timer == nil else { return }
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            // Timer 已挂在主 RunLoop 上，直接执行，避免每 300ms 创建一个 Task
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

    /// 立刻检查一次（面板显示前调用，保证刚复制的内容已经在列表里）
    public func captureNow() {
        tick()
    }

    /// 程序自身写入剪贴板后调用，避免把自己粘贴出去的内容再次记录
    public func sync() {
        lastChangeCount = pasteboard.changeCount
    }

    private func tick() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard !isPaused else { return }

        guard let payload = ClipboardReader.read(from: pasteboard) else { return }
        let app = NSWorkspace.shared.frontmostApplication
        let bundleID = app?.bundleIdentifier
        let ownID = Bundle.main.bundleIdentifier
        if bundleID == ownID {
            onCapture?(payload, nil, nil)
        } else {
            onCapture?(payload, bundleID, app?.localizedName)
        }
        Log.clipboard.debug("captured \(payload.kind.rawValue, privacy: .public)")
    }
}

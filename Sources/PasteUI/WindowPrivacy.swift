import AppKit
import Combine
import PasteInfra

/// 屏幕被别人看着的时候（会议共享、录屏），不显示 PasteLite 的窗口内容（`NSWindow.sharingType = .none`）。
/// 面板里的剪贴板历史不该出现在会议画面或录屏里。默认开启，设置 → 隐私里可以关掉。
///
/// 自己截图（⇧⌃⌘4 之类）时拍得到：系统没有「正在被截图」和「正在被共享」两种状态之分，
/// 所以这里看的是屏幕上有没有开着会共享屏幕、会录屏的软件（见 `ScreenCaptureDetector`）。
///
/// 用法：启动时 `configure(settings)`；之后每个窗口建好后调一次 `apply(window)`。
/// 临时弹出的 sheet 没人替它们调用，所以另外监听「成为 key 窗口」补一刀。
@MainActor
public enum WindowPrivacy {
    /// 现在是不是正在共享屏幕或录屏。测试里换成写死的答案
    static var detectCapturing: () -> Bool = { ScreenCaptureDetector.isLikelyCapturing() }
    private static var settings: AppSettings?
    private static var subscriptions = Set<AnyCancellable>()
    private static var timer: Timer?
    /// 最近一次探测的结果
    private static var capturing = false

    public static func configure(_ settings: AppSettings) {
        self.settings = settings
        settings.$hideFromScreenSharing
            .receive(on: DispatchQueue.main)
            .sink { _ in refresh() }
            .store(in: &subscriptions)
        NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)
            .compactMap { $0.object as? NSWindow }
            .receive(on: DispatchQueue.main)
            .sink { apply($0) }
            .store(in: &subscriptions)
        guard timer == nil else { return }
        // 每秒看一眼：会议开始共享、开始录屏之后，最多一秒窗口内容就藏起来
        let timer = Timer(timeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated { refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    /// 设置里「屏幕共享或录屏时不显示」开没开
    public static var isHidden: Bool {
        settings?.hideFromScreenSharing ?? true
    }

    /// 此刻要不要藏：开关开着，并且屏幕上正开着会共享 / 录屏的软件
    public static var isConcealed: Bool {
        isHidden && capturing
    }

    /// 重新探测一次；结果变了才把所有窗口刷一遍
    public static func refresh() {
        let now = detectCapturing()
        guard now != capturing else { return }
        capturing = now
        applyToAllWindows()
    }

    public static func apply(_ window: NSWindow) {
        window.sharingType = isConcealed ? .none : .readOnly
    }

    /// 开关变化、探测结果变化后，把已经建好的窗口都刷一遍。之后新建的窗口由各个控制器在创建时自己应用
    public static func applyToAllWindows() {
        // 还没有内容的窗口是还没装配好的，留给它的控制器处理
        for window in NSApp.windows where window.contentView != nil { apply(window) }
    }
}

/// 系统没有公开「屏幕正在被共享 / 录制」的接口。这里认的是屏幕上开着窗口的会议和录屏软件：
/// 它们有窗口在屏幕上，就当作屏幕正被别人看着。
///
/// 这是尽力而为：用浏览器里的会议、或者这里没列到的软件共享屏幕时认不出来。
@MainActor
enum ScreenCaptureDetector {
    static let capturingApps: Set<String> = [
        // 视频会议
        "us.zoom.xos",
        "com.tencent.meeting", "com.tencent.tencentmeeting", "com.tencent.Meeting",
        "com.bytedance.macos.feishu", "com.electron.lark", "com.bytedance.macos.lark",
        "com.alibaba.DingTalkMac",
        "com.microsoft.teams2", "com.microsoft.teams",
        "com.hnc.Discord",
        "com.tinyspeck.slackmacgap",
        "Cisco-Systems.Spark", "com.cisco.webexmeetingsapp",
        "com.apple.FaceTime", "com.apple.AvConferences",
        // 录屏
        "com.apple.QuickTimePlayerX",
        "obs",
        "cc.digitalcycles.cleanshot",
    ]

    static func isLikelyCapturing() -> Bool {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else {
            // 问不出来的时候按「有人看着」处理：多藏一次没坏处，漏一次就播出去了
            return true
        }
        var owners = Set<pid_t>()
        for window in windows {
            // 只算普通层级的窗口：菜单栏上的小图标、悬浮的计时条不算
            guard let layer = window[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = window[kCGWindowOwnerPID as String] as? pid_t else { continue }
            owners.insert(pid)
        }
        return owners.contains { pid in
            capturingApps.contains(NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "")
        }
    }
}

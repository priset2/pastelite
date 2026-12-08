import AppKit
import Carbon
import SwiftUI
import PasteCore
import PasteInfra

/// 可成为 key window 的无边框面板
final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 管理底部浮层面板：显示/隐藏动画、键盘监听、失焦关闭
@MainActor
public final class PanelController: NSObject, NSWindowDelegate {
    private let panel: Panel
    private let viewModel: PanelViewModel
    private let pasteService: PasteService
    private let ruleStore: RuleStore?
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?
    private var isHiding = false
    /// 收起动画的代次，重新打开时作废旧的回调
    private var hideToken = 0
    /// 刚显示的短暂窗口期内忽略失焦事件（面板首次抢焦点时可能先收到一次 resignKey）
    private var shownAt = Date.distantPast

    public var isVisible: Bool { panel.isVisible }

    /// 读完启动参数（`PASTELITE_TUNING`）再建面板
    public static func applyLaunchArguments() { PanelTuning.applyLaunchArguments() }
    /// 显示前回调（用于补一次剪贴板读取）
    public var onWillShow: (() -> Void)?
    /// 面板显示 / 收起之后回调，参数是当前是否可见。菜单栏图标靠它保持高亮
    public var onVisibilityChanged: ((Bool) -> Void)?

    public init(viewModel: PanelViewModel, pasteService: PasteService, ruleStore: RuleStore? = nil) {
        self.viewModel = viewModel
        self.pasteService = pasteService
        self.ruleStore = ruleStore
        panel = Panel(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 470),
            styleMask: [.borderless, .fullSizeContentView, .nonactivatingPanel],
            backing: .buffered, defer: false
        )
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = PanelTuning.windowShadow
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.isMovableByWindowBackground = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.animationBehavior = .none
        panel.isExcludedFromWindowsMenu = true
        panel.delegate = self
        WindowPrivacy.apply(panel)

        let hosting = NSHostingView(rootView: PanelView(viewModel: viewModel))
        hosting.sizingOptions = []
        panel.contentView = hosting

        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.panel.isVisible else { return }
                self.layoutPanel()
            }
        }

        viewModel.onClose = { [weak self] in self?.hide() }
        viewModel.onSaveToDirectory = { [weak self] item in self?.saveToDirectory(item) }
        viewModel.onPaste = { [weak self] item, plainText in self?.paste(item, plainText: plainText) }
        // 大图查看窗因为点到别处而关掉时，面板已经不是关键窗口，一并收起
        NotificationCenter.default.addObserver(forName: .imageViewerDidClose, object: nil, queue: .main) {
            [weak self] _ in
            Task { @MainActor in
                guard let self, self.panel.isVisible, !self.isHiding, !self.panel.isKeyWindow else { return }
                self.hide()
            }
        }
    }

    private var screenObserver: NSObjectProtocol?

    deinit {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        fadeTimer?.invalidate()
    }

    /// 粘贴进行中：开了「粘贴后面板保持打开」时，目标应用抢走焦点不该把面板收起来
    private var isPasting = false
    /// 片段填空的 sheet 还开着：它是 key 窗口，面板失焦同样不该收起
    private var formSheetDepth = 0

    // MARK: - 显示 / 隐藏

    public func toggle() {
        // 启动预热时面板正透明地挂在屏幕上：这次按键是用户要打开面板，不能被当成「已经开着」
        if isWarming { endWarming(); show(); return }
        // 收起动画还没放完的也算「已收起」：这时再按一下是重新打开，而不是什么都没发生
        if panel.isVisible && !isHiding { hide() } else { show() }
    }

    public func show() {
        if isWarming { endWarming() }
        guard !panel.isVisible || isHiding else { return }
        // 收起动画放了一半又打开：从当前的透明度接着淡入，不要闪一下
        let resuming = isHiding
        hideToken &+= 1
        isHiding = false
        shownAt = Date()
        previousApp = NSWorkspace.shared.frontmostApplication
        onWillShow?()
        viewModel.prepare()
        let resumeOffset = resuming ? panel.frame.minY - restingFrame.minY : 0
        layoutPanel()
        if resuming { panel.setFrameOrigin(NSPoint(x: restingFrame.minX, y: restingFrame.minY + resumeOffset)) }
        viewModel.markPresented()
        AppActivator.activate()
        if !resuming {
            // 从落点下方一点、完全透明开始，淡入的同时升到位
            panel.alphaValue = 0
            panel.setFrameOrigin(NSPoint(x: restingFrame.minX, y: restingFrame.minY - Self.rise))
        }
        panel.makeKeyAndOrderFront(nil)
        installKeyMonitor()
        // 这次显示多半是点菜单栏图标触发的：AppKit 在这一轮事件里还会把图标的高亮收回去，
        // 晚一轮再通知，图标才能一直亮着
        DispatchQueue.main.async { [weak self] in self?.onVisibilityChanged?(true) }

        animatePanel(toAlpha: 1, duration: 0.16, offset: 0)
        // 保险：逐帧的定时器万一因为什么原因没跑完，半秒后强制到位。面板不能停在半透明上
        let token = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.hideToken == token, self.panel.isVisible, !self.isHiding,
                  self.fadeTimer != nil else { return }
            self.finishPanelAnimation()
        }
    }

    public func hide() { hide(animated: true) }

    /// 启动后空闲时调用：把面板「跑热」，第一次显示就和平时一样快。
    ///
    /// 先布局一遍（第一次布局要上百毫秒，卡片多、每张的图层都不少），
    /// 再让面板在屏幕上完全透明地渲染两帧（第一次渲染要编译着色器、上传纹理、光栅化字形）。
    /// 这些只在第一次发生的事，不该让用户第一次按热键时等
    public func prewarm() {
        guard !panel.isVisible, !isWarming else { return }
        layoutPanel()
        // 和真正打开时一致：选中最新的那张，它那圈高光和柔影也一起渲染到
        viewModel.selection = viewModel.allEntries.first?.id
        panel.contentView?.layoutSubtreeIfNeeded()
        // 布局完缓一会儿再上屏，别和启动时的其它事情抢主线程
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.renderInvisibly() }
    }

    /// 预热用：面板正透明地挂在屏幕上。这时候用户按了热键要先把它收掉，不能当成「面板已经开着」
    private var isWarming = false

    /// 让面板上屏渲染两帧。窗口透明度是 0：看不见；也不成为 key 窗口，不抢键盘。
    /// 会议共享、录屏的时候本来就拍不到 PasteLite 的窗口（见 WindowPrivacy）
    private func renderInvisibly() {
        guard !panel.isVisible, !isHiding else { return }
        isWarming = true
        let token = hideToken
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, self.isWarming, self.hideToken == token else { return }
            self.endWarming()
        }
    }

    private func endWarming() {
        panel.orderOut(nil)
        panel.alphaValue = 1
        isWarming = false
    }

    /// 粘贴这类"要马上让位给目标应用"的场景不做退场动画
    private func hide(animated: Bool) {
        if isWarming { endWarming(); return }
        guard panel.isVisible, !isHiding else { return }
        isHiding = true
        hideToken &+= 1
        let token = hideToken
        viewModel.previewEntry = nil
        viewModel.markDismissed()
        removeKeyMonitor()
        guard animated else {
            stopPanelAnimation()
            panel.orderOut(nil)
            panel.alphaValue = 1
            isHiding = false
            onVisibilityChanged?(false)
            return
        }
        animatePanel(toAlpha: 0, duration: 0.12, offset: -Self.rise / 2) { [weak self] in
            guard let self, self.hideToken == token else { return }
            self.panel.orderOut(nil)
            self.panel.alphaValue = 1
            self.isHiding = false
            self.onVisibilityChanged?(false)
            self.returnFocusIfIdle()
        }
    }

    // MARK: - 进场 / 退场动画

    /// 进场时从落点下方这么多 pt 升上来；退场时往下掉一半
    private static let rise: CGFloat = 12

    /// 当前的淡入 / 淡出。只动窗口的透明度和位置：这两样由窗口服务器合成，面板里的 SwiftUI 内容一帧都不用重画。
    /// 以前是让内容自己缩放、模糊、逐张错开——只要内容在动，每一帧都要整棵树重新光栅化，这是弹出卡顿的主因。
    ///
    /// 逐帧自己改，不交给 CA 动画：应用还没激活的时候那个靠不住，淡到一半停住的话面板就一直半透明了。
    /// 定时器即使被别的事拖住，下一拍也会接着算，最后一定停在目标透明度上
    private var fadeTimer: Timer?
    private var fadeStartedAt: CFTimeInterval = 0
    private var fadeDuration: Double = 0
    private var fadeFromAlpha: Double = 0
    private var fadeToAlpha: Double = 0
    /// 面板相对落点的纵向偏移，从 fadeFromOffset 走到 fadeToOffset
    private var fadeFromOffset: CGFloat = 0
    private var fadeToOffset: CGFloat = 0
    private var fadeCompletion: (() -> Void)?
    /// 面板不做动画时在的位置
    private var restingFrame: NSRect = .zero

    private func animatePanel(toAlpha: Double, duration: Double, offset: CGFloat, completion: (() -> Void)? = nil) {
        stopPanelAnimation()
        fadeFromAlpha = panel.alphaValue
        fadeToAlpha = toAlpha
        fadeFromOffset = panel.frame.minY - restingFrame.minY
        fadeToOffset = offset
        fadeDuration = duration
        fadeStartedAt = 0
        fadeCompletion = completion
        let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepPanelAnimation() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fadeTimer = timer
    }

    private func stepPanelAnimation() {
        let now = CACurrentMediaTime()
        if fadeStartedAt == 0 { fadeStartedAt = now }
        let t = max(0, min(1, (now - fadeStartedAt) / fadeDuration))
        // 先快后慢：三四帧之后就基本实了，剩下的慢慢补齐
        let eased = 1 - pow(1 - t, 3)
        panel.alphaValue = fadeFromAlpha + (fadeToAlpha - fadeFromAlpha) * eased
        panel.setFrameOrigin(NSPoint(x: restingFrame.minX, y: restingFrame.minY + fadeFromOffset + (fadeToOffset - fadeFromOffset) * eased))
        if t >= 1 { finishPanelAnimation() }
    }

    /// 直接跳到终点并收尾
    private func finishPanelAnimation() {
        panel.alphaValue = fadeToAlpha
        panel.setFrameOrigin(NSPoint(x: restingFrame.minX, y: restingFrame.minY + fadeToOffset))
        let completion = fadeCompletion
        stopPanelAnimation()
        completion?()
    }

    /// 停掉正在进行的动画。不会调用它的完成回调：中途换方向（淡出淡到一半又打开）时旧的收尾不该再跑
    private func stopPanelAnimation() {
        fadeTimer?.invalidate()
        fadeTimer = nil
        fadeCompletion = nil
    }

    /// 面板收起后，如果 PasteLite 还占着前台、手头又没有别的窗口需要键盘（按 Esc 关掉面板就是这种情况），
    /// 把前台还给打开面板之前的那个应用。不然用户接着打字，按键全落在一个没有窗口的程序上。
    /// 点击别的窗口收起的不用管：那时前台已经是人家的了
    private func returnFocusIfIdle() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isPasting, NSApp.isActive,
                  NSApp.keyWindow == nil, NSApp.mainWindow == nil,
                  let previousApp = self.previousApp,
                  previousApp.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            previousApp.activate(from: .current, options: [])
        }
    }

    private func layoutPanel() {
        let frame = ScreenTargeting.bottomCenter(
            size: NSSize(width: 1200, height: 470),
            preferredName: viewModel.settings.preferredScreenName,
            bottomInset: 10
        )
        panel.setFrame(frame, display: false)
        restingFrame = frame
    }

    // MARK: - 粘贴

    private func paste(_ item: ClipItem, plainText: Bool) {
        let target = previousApp
        let keepsOpen = viewModel.settings.keepPanelOpenAfterPaste
        // 开了「保持打开」：面板留在原地，粘完再把焦点收回来，接着选下一张
        isPasting = true
        if !keepsOpen { hide(animated: false) }
        let service = pasteService
        let cursorBack = viewModel.pendingCursorBack
        // 目标应用规则：例如 iTerm 里自动转纯文本
        let prepared = RuleEngine.preparePaste(
            item, plainText: plainText,
            bundleID: target?.bundleIdentifier, appName: target?.localizedName,
            rules: ruleStore?.rules ?? []
        )
        service.write(prepared.item, plainText: prepared.plainText)
        Task { [weak self] in
            do {
                try await service.paste(into: target, cursorBack: cursorBack)
                self?.viewModel.pasteSucceeded()
            } catch {
                // 粘贴栈弹出的队首在失败时放回去，避免"按了 ⌘↩ 却丢一张"
                self?.viewModel.handlePasteFailure(error)
            }
            guard let self else { return }
            self.isPasting = false
            if keepsOpen { self.regainFocus() }
        }
    }

    /// 「粘贴后面板保持打开」：粘完把焦点收回面板。下一个粘贴目标仍然是打开面板前的那个应用
    private func regainFocus() {
        guard panel.isVisible, !isHiding else { return }
        AppActivator.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    /// 片段填空：一个小 sheet，每个 `{ask:字段}` 一个输入框。回车提交，Esc 取消
    private func presentSnippetForm(fields: [String], completion: @escaping ([String: String]?) -> Void) {
        let alert = NSAlert()
        alert.messageText = "填写片段里的空位"
        alert.informativeText = "留空的字段会粘贴成空字符串。"
        alert.addButton(withTitle: "粘贴")
        alert.addButton(withTitle: "取消")
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        var inputs: [(field: String, input: NSTextField)] = []
        for field in fields {
            let label = NSTextField(labelWithString: field)
            let input = NSTextField(string: "")
            input.placeholderString = field
            input.widthAnchor.constraint(equalToConstant: 260).isActive = true
            let row = NSStackView(views: [label, input])
            row.spacing = 8
            stack.addArrangedSubview(row)
            inputs.append((field, input))
        }
        alert.accessoryView = stack
        alert.window.initialFirstResponder = inputs.first?.input
        formSheetDepth += 1
        alert.beginSheetModal(for: panel) { [weak self] response in
            guard let self else { return }
            self.formSheetDepth -= 1
            self.panel.makeKey()
            guard response == .alertFirstButtonReturn else {
                completion(nil)
                return
            }
            var answers: [String: String] = [:]
            for (field, input) in inputs { answers[field] = input.stringValue }
            completion(answers)
        }
    }

    /// 「保存到指定目录…」。保存框贴在面板上（页面表单），面板本来就是活跃的，不用再切换前台。
    /// 文件卡片是把文件本身拷过去（让你挑一个文件夹）；其余卡片是把内容写成一个新文件（让你挑位置和文件名）
    private func saveToDirectory(_ item: ClipItem) {
        let existing = item.filePaths.filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
        if item.kind == .file, !existing.isEmpty {
            pickDirectory(for: existing)
            return
        }
        guard let file = pasteService.fileData(for: item) else {
            viewModel.notify("这张卡片暂时不能保存")
            return
        }
        let save = NSSavePanel()
        save.nameFieldStringValue = file.name
        save.canCreateDirectories = true
        save.prompt = "保存"
        if let last = lastSaveFolder { save.directoryURL = last }
        formSheetDepth += 1
        save.beginSheetModal(for: panel) { [weak self] response in
            guard let self else { return }
            self.formSheetDepth -= 1
            self.panel.makeKey()
            guard response == .OK, let url = save.url else { return }
            do {
                try file.data.write(to: url, options: .atomic)
                self.lastSaveFolder = url.deletingLastPathComponent()
                self.viewModel.notify("已保存：\(url.lastPathComponent)")
            } catch {
                self.showError(error)
            }
        }
    }

    /// 文件卡片：挑一个文件夹，把文件拷进去（同名不覆盖，依次加序号）
    private func pickDirectory(for files: [URL]) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = false
        picker.canCreateDirectories = true
        picker.prompt = "保存到这里"
        if let last = lastSaveFolder { picker.directoryURL = last }
        formSheetDepth += 1
        picker.beginSheetModal(for: panel) { [weak self] response in
            guard let self else { return }
            self.formSheetDepth -= 1
            self.panel.makeKey()
            guard response == .OK, let folder = picker.url else { return }
            var saved = 0
            for source in files {
                do {
                    try FileManager.default.copyItem(at: source, to: ClipboardReader.uniqueURL(for: source.lastPathComponent, in: folder))
                    saved += 1
                } catch {
                    self.showError(error)
                }
            }
            if saved > 0 {
                self.lastSaveFolder = folder
                self.viewModel.notify("已把 \(saved) 个文件保存到「\(folder.lastPathComponent)」")
            }
        }
    }

    /// 上次保存到的文件夹；只在这台机器的内存里记着
    private var lastSaveFolder: URL?

    private func showError(_ error: Error) {
        let alert = NSAlert(error: error)
        if let pasteError = error as? PasteService.PasteError, case .accessibilityDenied = pasteError {
            alert.messageText = "需要辅助功能权限"
            alert.informativeText = "请在「系统设置 → 隐私与安全性 → 辅助功能」中允许 PasteLite，然后重新粘贴。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "稍后")
            AppActivator.activate()
            if alert.runModal() == .alertFirstButtonReturn {
                PasteService.openAccessibilitySettings()
            }
        } else {
            AppActivator.activate()
            alert.runModal()
        }
    }

    // MARK: - 键盘

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            // 输入法正在组词（拼音还下划着线）：接下来的空格是「选候选词」，回车是「上屏」，
            // 都不是给面板的快捷键。不拦下来的话，选个词就打开第一张卡片的预览，回车上屏就直接粘贴了
            if Self.isComposing(in: self.panel.firstResponder) { return event }
            // 搜索框 / 板块输入框正在编辑时，⌘A、⌘C、⌘Z 交给文本编辑器
            if event.modifierFlags.contains(.command),
               let editor = self.panel.firstResponder as? NSTextView,
               editor.isEditable,
               [kVK_ANSI_A, kVK_ANSI_C, kVK_ANSI_Z].contains(Int(event.keyCode)) {
                return event
            }
            guard self.viewModel.handleKey(event) else {
                // 按键交给了输入框：记一笔「用户正在打字」，接下来的空格当词间空格而不是预览
                if self.isTypingKey(event) { self.viewModel.noteTyping() }
                return event
            }
            return nil
        }
    }

    /// 这个按键是不是在往输入框里打字（字母、数字、空格、删除），而不是方向键、功能键这类
    private func isTypingKey(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control]).isEmpty,
              self.panel.firstResponder as? NSTextView != nil else { return false }
        switch Int(event.keyCode) {
        case kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow, kVK_Escape, kVK_Return, kVK_ANSI_KeypadEnter,
             kVK_Tab, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown:
            return false
        default:
            // 还有各种修饰键单独按下的 keyDown
            return !(event.charactersIgnoringModifiers ?? "").isEmpty || event.keyCode == kVK_Delete
        }
    }

    /// 这个响应者是不是一个正在用输入法组词的文本框
    static func isComposing(in responder: NSResponder?) -> Bool {
        guard let editor = responder as? NSTextView, editor.isEditable, editor.hasMarkedText() else { return false }
        return true
    }

    private func removeKeyMonitor() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
    }

    // MARK: - NSWindowDelegate

    public func windowDidResignKey(_ notification: Notification) {
        // 失去焦点即收起（例如 ⌘Tab 切换应用、点击其它窗口）
        // 刚弹出 0.35s 内的失焦不算：首次抢焦点时系统会先发一次 resignKey
        // 粘贴途中（目标应用被激活）和填空 sheet 打开时也不收起
        guard !isPasting, formSheetDepth == 0 else { return }
        // 大图查看窗刚打开、抢走了键盘：面板留在原地，查看窗关掉后键盘会还回来
        guard !ImageViewerWindow.isShowing else { return }
        guard Date().timeIntervalSince(shownAt) > 0.35 else { return }
        if panel.isVisible, !isHiding {
            hide()
        }
    }
}

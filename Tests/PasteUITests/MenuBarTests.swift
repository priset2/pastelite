import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

@MainActor
@Suite("菜单栏图标与菜单、面板的主界面入口") struct MenuBarTests {
    // MARK: - 图标

    /// 把图标画成 36×36 像素（Retina 下的实际大小）。`alpha` 的 y 从下往上数，和绘图的坐标一致
    private struct Rendered {
        let opaque: Int
        let signature: Int
        let alpha: (_ x: Int, _ yFromBottom: Int) -> CGFloat
    }

    private func render(_ image: NSImage) -> Rendered {
        let side = 36
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
        NSGraphicsContext.restoreGraphicsState()

        let bytes = [UInt8](UnsafeRawBufferPointer(start: context.data!, count: side * side * 4))
        var opaque = 0
        var signature: Int = 0
        for index in 0..<(side * side) {
            let value: Int = Int(bytes[index * 4 + 3])
            if value > 230 { opaque += 1 }
            let bit: Int = value > 128 ? 1 : 0
            signature = signature &* 31 &+ bit
        }
        // CGContext 的第 0 行是最上面一行
        return Rendered(opaque: opaque, signature: signature) { x, yFromBottom in
            CGFloat(bytes[((side - 1 - yFromBottom) * side + x) * 4 + 3]) / 255
        }
    }

    @Test("三种状态都是 18 点的模板图，都画得出来，而且互不相同") func iconsAreTemplates() {
        var signatures = Set<Int>()
        let icons: [MenuBarIcon] = [.normal, .paused, .armed]
        for icon in icons {
            let image = icon.image
            #expect(image.isTemplate)
            #expect(image.size == NSSize(width: 18, height: 18))
            let rendered = render(image)
            #expect(rendered.opaque > 150)
            signatures.insert(rendered.signature)
        }
        #expect(signatures.count == icons.count)
    }

    @Test("图标只占画布中间：四角留空，免得在菜单栏里显得比别的图标大") func iconHasMargins() {
        let rendered = render(MenuBarIcon.normal.image)
        for x in [0, 1, 34, 35] {
            for y in [0, 1, 34, 35] {
                #expect(rendered.alpha(x, y) < 0.01)
            }
        }
        // 板身的边框（左边 x = 2.5–4.1 点 → 5–8 像素）是实心的
        #expect(rendered.alpha(6, 18) > 0.99)
    }

    @Test("暂停时内容换成暂停键；圆点和板身之间留着一圈透明") func pausedAndArmedDetails() {
        let normal = render(MenuBarIcon.normal.image)
        let paused = render(MenuBarIcon.paused.image)
        // 第一行内容的位置（y ≈ 10.6 点 → 21 像素）：正常是实心的一横，暂停时是空的
        #expect(normal.alpha(14, 21) > 0.99)
        #expect(paused.alpha(14, 21) < 0.01)
        // 暂停键的左边那一竖（x = 6.55–8.45 点 → 13–16 像素）
        #expect(paused.alpha(14, 15) > 0.99)

        let armed = render(MenuBarIcon.armed.image)
        // 圆点本身（圆心在 (15, 3) 点 → (30, 6) 像素）
        #expect(armed.alpha(30, 6) > 0.99)
        // 圆点周围那圈透明抹掉了板身原来的一角：下边框在这里断了
        #expect(armed.alpha(23, 4) < 0.01)
        #expect(normal.alpha(23, 4) > 0.99)
        // 再往上的右边框不受影响
        #expect(armed.alpha(30, 20) > 0.99)
        // 没勾「不记录下一次复制」时这一角是板身的圆角，不是实心的圆点
        #expect(normal.alpha(30, 6) < 0.99)
    }

    @Test("暂停优先于「不记录下一次复制」") func iconState() {
        #expect(MenuBarIcon.current(paused: false, ignoresNextCopy: false) == .normal)
        #expect(MenuBarIcon.current(paused: false, ignoresNextCopy: true) == .armed)
        #expect(MenuBarIcon.current(paused: true, ignoresNextCopy: true) == .paused)
    }

    // MARK: - 菜单

    @Test("菜单按用途分组，条目顺序固定，每个动作都有图标") func menuOrder() {
        let menu = StatusMenuModel.build()
        let actions = menu.items.compactMap { StatusMenuModel.action(for: $0) }
        let expected: [StatusMenuModel.Action] = [
            .panel, .stack, .ai,
            .mainWindow, .stats, .settings,
            .toggleRecording, .toggleIgnoreNext,
            .clearHistory,
            .quit,
        ]
        #expect(actions == expected)
        for action in expected {
            #expect(StatusMenuModel.item(for: action, in: menu)?.image != nil)
        }
        // 顶部那行状态不是动作，按了也不做事
        let statusLine = menu.items[0]
        #expect(StatusMenuModel.action(for: statusLine) == nil)
        #expect(!statusLine.isEnabled)
        // 每个动作只出现一次
        #expect(Set(actions).count == expected.count)
    }

    @Test("菜单文案跟着状态变：热键、显示 / 收起、暂停、清空是否可用") func menuUpdates() {
        let menu = StatusMenuModel.build()
        let panel = StatusMenuModel.item(for: .panel, in: menu)
        let stack = StatusMenuModel.item(for: .stack, in: menu)
        let ai = StatusMenuModel.item(for: .ai, in: menu)
        let recording = StatusMenuModel.item(for: .toggleRecording, in: menu)
        let ignoreNext = StatusMenuModel.item(for: .toggleIgnoreNext, in: menu)
        let clear = StatusMenuModel.item(for: .clearHistory, in: menu)

        StatusMenuModel.update(menu, with: .init(panelHotkey: "⇧⌘V", aiHotkey: "⌥⌘A",
                                                 paused: false, hasHistory: true))
        let showPanel = "显示面板  ⇧⌘V"
        let stackTitle = "粘贴队列  ⇧⌘C"
        let aiTitle = "AI 对话  ⌥⌘A"
        let pauseTitle = "暂停记录"
        #expect(panel?.title == showPanel)
        #expect(stack?.title == stackTitle)
        #expect(ai?.title == aiTitle)
        #expect(recording?.title == pauseTitle)
        #expect(recording?.state == .off)
        #expect(ignoreNext?.state == .off)
        #expect(ignoreNext?.isEnabled == true)
        #expect(clear?.isEnabled == true)
        let recordingLine = menu.items[0].attributedTitle?.string ?? ""
        let recordingText = "记录中"
        #expect(recordingLine.contains(recordingText))
        #expect(StatusMenuModel.item(for: .settings, in: menu)?.keyEquivalent == ",")
        #expect(StatusMenuModel.item(for: .quit, in: menu)?.keyEquivalent == "q")

        // 面板开着的时候那一条是「收起」
        StatusMenuModel.update(menu, with: .init(panelHotkey: "⇧⌘V", aiHotkey: "⌥⌘A",
                                                 paused: false, hasHistory: true, panelVisible: true))
        let collapsePanel = "收起面板  ⇧⌘V"
        #expect(panel?.title == collapsePanel)

        // 暂停：「不记录下一次复制」变灰，历史为空时「清空」也变灰
        StatusMenuModel.update(menu, with: .init(panelHotkey: "⇧⌘V", aiHotkey: "⌥⌘A",
                                                 paused: true, hasHistory: false))
        let resumeTitle = "恢复记录"
        #expect(recording?.title == resumeTitle)
        #expect(recording?.state == .on)
        #expect(ignoreNext?.isEnabled == false)
        #expect(clear?.isEnabled == false)
        let pausedLine = menu.items[0].attributedTitle?.string ?? ""
        let pausedText = "已暂停记录"
        #expect(pausedLine.contains(pausedText))
    }

    @Test("菜单里不出现剪贴板内容：它没法像面板那样对屏幕共享隐藏") func menuHoldsNoClipContent() {
        let menu = StatusMenuModel.build()
        StatusMenuModel.update(menu, with: .init(panelHotkey: "⇧⌘V", aiHotkey: "⌥⌘A",
                                                 paused: false, ignoresNextCopy: true, hasHistory: true))
        for item in menu.items where !item.isSeparatorItem {
            let title = item.title.isEmpty ? (item.attributedTitle?.string ?? "") : item.title
            #expect(!title.isEmpty)
        }
    }

    // MARK: - 设置

    @Test("菜单栏图标左键默认打开面板，改了会记住") func clickActionSetting() {
        let defaults = UserDefaults(suiteName: "pastelite.tests.menubar.\(UUID().uuidString)")!
        let settings = AppSettings(defaults: defaults)
        #expect(settings.statusItemLeftClick == .panel)
        settings.statusItemLeftClick = .menu
        #expect(AppSettings(defaults: defaults).statusItemLeftClick == .menu)
        let titles = ["打开 / 收起面板", "显示菜单"]
        #expect(StatusItemClickAction.allCases.map(\.title) == titles)
    }

    // MARK: - 面板上的入口

    @Test("面板的「主界面」：收起预览，并通知外面去开窗口") func openMainWindow() {
        let (viewModel, repository) = makeViewModel()
        let item = repository.add(ClipItem(kind: .text, text: "a"))
        viewModel.select(CardEntry.clip(item).id)
        viewModel.openPreview()
        #expect(viewModel.previewEntry != nil)

        var opened = 0
        viewModel.onOpenMainWindow = { opened += 1 }
        viewModel.openMainWindow()
        #expect(opened == 1)
        #expect(viewModel.previewEntry == nil)
    }

    @Test("没接「打开主界面」时按了也不崩") func openMainWindowUnwired() {
        let (viewModel, repository) = makeViewModel()
        let item = repository.add(ClipItem(kind: .text, text: "a"))
        viewModel.select(CardEntry.clip(item).id)
        viewModel.openMainWindow()
        #expect(viewModel.onOpenMainWindow == nil)
    }

    private func makeViewModel() -> (viewModel: PanelViewModel, repository: HistoryRepository) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("pastelite-menubar-tests-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
        let repository = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()),
            tombstoneStore: TombstoneStore(directory: dir), imageStore: imageStore, limit: 100
        )
        let defaults = UserDefaults(suiteName: "pastelite.tests.\(UUID().uuidString)")!
        let viewModel = PanelViewModel(
            repository: repository,
            settings: AppSettings(defaults: defaults),
            registry: ModuleRegistry(),
            pasteService: PasteService(imageStore: imageStore),
            categoryStore: CategoryStore(directory: dir),
            stackStore: StackStore(directory: dir)
        )
        // 不弹系统的 Touch ID
        viewModel.secretGate = { _ in false }
        return (viewModel, repository)
    }
}

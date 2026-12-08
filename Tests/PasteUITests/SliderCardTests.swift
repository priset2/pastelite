import AppKit
import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra
@testable import PasteUI

/// 亮度、音量这类数值卡片：选中之后方向键直接调，改一下系统那头就生效
@MainActor
@Suite("面板：数值卡片的实时调整") struct SliderCardTests {
    // 主程序里用的是 Carbon 的键码，这里写同样的数：左 123、右 124、下 125、上 126
    private let kVK_LeftArrow = 123
    private let kVK_RightArrow = 124
    private let kVK_UpArrow = 126
    private let kVK_DownArrow = 125
    /// 记下每次被执行到的值
    private final class LightModule: ActionModule, @unchecked Sendable {
        let moduleID = "light"
        let displayName = "灯光"
        let lock = NSLock()
        private var runs: [Double] = []
        /// 每次执行要这么久，用来模拟系统那头来不及
        var cost: UInt64 = 0

        var values: [Double] {
            lock.lock()
            defer { lock.unlock() }
            return runs
        }

        let definitions = [
            ActionDefinition(id: "light.level", title: "屏幕亮度", symbol: "sun.max", category: "显示",
                             parameter: .number("亮度", unit: "%", min: 0, max: 100, step: 1, default: 60)),
            ActionDefinition(id: "light.power", title: "深色模式", symbol: "moon", category: "外观",
                             parameter: .toggle("深色模式")),
            ActionDefinition(id: "light.mode", title: "色温", symbol: "thermometer.medium", category: "显示",
                             parameter: .choice("色温", options: [.init(id: "cool", title: "冷"),
                                                                  .init(id: "neutral", title: "标准"),
                                                                  .init(id: "warm", title: "暖")], default: "neutral")),
        ]

        func execute(_ instance: ActionInstance) throws {
            if cost > 0 { Thread.sleep(forTimeInterval: Double(cost) / 1_000_000_000) }
            lock.lock()
            runs.append(instance.actionValue?.numberValue ?? -1)
            lock.unlock()
        }
    }

    private struct Harness {
        let viewModel: PanelViewModel
        let module: LightModule
    }

    private func makeHarness(cost: UInt64 = 0) -> Harness {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteSlider-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let module = LightModule()
        module.cost = cost
        let registry = ModuleRegistry()
        registry.register(module)
        let imageStore = ImageStore(directory: dir.appendingPathComponent("Images"))
        let repository = HistoryRepository(
            store: JSONHistoryStore(directory: dir, cipher: AESGCMSecretCipher()), imageStore: imageStore, limit: 20
        )
        _ = repository.add(ClipItem(kind: .text, text: "alpha"))
        let viewModel = PanelViewModel(
            repository: repository,
            settings: AppSettings(defaults: UserDefaults(suiteName: "pastelite.tests.\(UUID().uuidString)")!),
            registry: registry,
            pasteService: PasteService(imageStore: imageStore),
            categoryStore: CategoryStore(directory: dir),
            stackStore: StackStore(directory: dir)
        )
        viewModel.secretGate = { _ in false }
        return Harness(viewModel: viewModel, module: module)
    }

    private func entry(_ id: String, in viewModel: PanelViewModel) -> CardEntry? {
        viewModel.allEntries.first { $0.definition?.id == id }
    }

    private func press(_ keyCode: Int, shift: Bool = false, in viewModel: PanelViewModel) -> Bool {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                     modifierFlags: shift ? .shift : [], timestamp: 0, windowNumber: 0,
                                     context: nil, characters: "", charactersIgnoringModifiers: "",
                                     isARepeat: false, keyCode: UInt16(keyCode))!
        return viewModel.handleKey(event)
    }

    private func settle() async throws {
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    @Test("卡片流里：左右键永远是换卡片；选中数值卡片后，上下键调数值并立刻生效") func arrowKeys() async throws {
        let h = makeHarness()
        let viewModel = h.viewModel
        let slider = try #require(entry("light.level", in: viewModel))
        let list = viewModel.filteredEntries
        let index = try #require(list.firstIndex { $0.id == slider.id })
        viewModel.selection = slider.id

        // 左右：换卡片，不动数值
        #expect(press(kVK_RightArrow, in: viewModel))
        #expect(viewModel.selection == list[index + 1].id)
        #expect(viewModel.state(for: slider) == nil)
        #expect(press(kVK_LeftArrow, in: viewModel))
        #expect(viewModel.selection == slider.id)
        #expect(press(kVK_LeftArrow, in: viewModel))
        #expect(viewModel.selection == list[index - 1].id)
        #expect(viewModel.state(for: slider) == nil)

        // 上下：调数值
        viewModel.selection = slider.id
        #expect(press(kVK_UpArrow, in: viewModel))
        #expect(press(kVK_UpArrow, in: viewModel))
        #expect(press(kVK_DownArrow, in: viewModel))
        #expect(viewModel.state(for: slider)?.numberValue == 61)
        #expect(viewModel.selection == slider.id)

        try await settle()
        #expect(h.module.values.last == 61)
    }

    @Test("按住 Shift 一次走 10 格；到头了就把按键让出去") func shiftAndLimits() async throws {
        let h = makeHarness()
        let viewModel = h.viewModel
        let slider = try #require(entry("light.level", in: viewModel))
        let list = viewModel.filteredEntries
        let index = try #require(list.firstIndex { $0.id == slider.id })
        viewModel.selection = slider.id

        #expect(press(kVK_UpArrow, shift: true, in: viewModel))
        #expect(viewModel.state(for: slider)?.numberValue == 70)
        // 连按到最大
        for _ in 0..<3 { _ = press(kVK_UpArrow, shift: true, in: viewModel) }
        #expect(viewModel.state(for: slider)?.numberValue == 100)
        // 已是最大值：这张卡不吃这次按键，按键拿去换卡片，数值停在最大值
        _ = press(kVK_UpArrow, in: viewModel)
        #expect(viewModel.selection == list[index - 1].id)
        #expect(viewModel.state(for: slider)?.numberValue == 100)

        try await settle()
        #expect(h.module.values.last == 100)
    }

    @Test("连发时节流：系统那头只被打了几次，最后一次一定是最终的值") func throttled() async throws {
        let h = makeHarness(cost: 40_000_000)
        let viewModel = h.viewModel
        let slider = try #require(entry("light.level", in: viewModel))
        for i in 1...40 {
            viewModel.applyLive(definition: slider.definition!, value: .number(Double(i)))
        }
        try await settle()
        let values = h.module.values
        #expect(values.count < 40)
        #expect(values.count >= 1)
        #expect(values.last == 40)
    }

    @Test("面板收起时还有没打出去的值：补上") func flushedOnDismiss() async throws {
        let h = makeHarness(cost: 60_000_000)
        let viewModel = h.viewModel
        let slider = try #require(entry("light.level", in: viewModel))
        viewModel.applyLive(definition: slider.definition!, value: .number(10))
        viewModel.applyLive(definition: slider.definition!, value: .number(20))
        viewModel.markDismissed()

        try await settle()
        let values = h.module.values
        #expect(values.last == 20)
    }

    @Test("预览打开时方向键调的是预览里的滑块，也实时生效") func previewArrows() async throws {
        let h = makeHarness()
        let viewModel = h.viewModel
        let slider = try #require(entry("light.level", in: viewModel))
        viewModel.selection = slider.id
        viewModel.openPreview()
        #expect(press(kVK_RightArrow, in: viewModel))
        #expect(press(kVK_UpArrow, in: viewModel))
        #expect(press(kVK_LeftArrow, in: viewModel))
        #expect(press(kVK_DownArrow, in: viewModel))
        #expect(viewModel.previewValue.numberValue == 60)
        // 预览开着时方向键不换卡片
        #expect(viewModel.selection == slider.id)

        try await settle()
        #expect(h.module.values.last == 60)
    }

    @Test("预览里：开关用方向键拨，选项用方向键换，都实时生效；卡片流里不拨开关") func previewToggleAndChoice() async throws {
        let h = makeHarness()
        let viewModel = h.viewModel
        let toggle = try #require(entry("light.power", in: viewModel))
        let choice = try #require(entry("light.mode", in: viewModel))
        // 卡片流里：开关卡片不吃方向键
        viewModel.selection = toggle.id
        _ = press(kVK_RightArrow, in: viewModel)
        #expect(viewModel.state(for: toggle) == nil)

        // 预览里：拨开关
        viewModel.selection = toggle.id
        viewModel.openPreview()
        #expect(press(kVK_RightArrow, in: viewModel))
        #expect(viewModel.previewValue.boolValue == true)
        #expect(press(kVK_LeftArrow, in: viewModel))
        #expect(viewModel.previewValue.boolValue == false)
        viewModel.closePreview()

        // 预览里：换选项，到头就停
        viewModel.selection = choice.id
        viewModel.openPreview()
        #expect(press(kVK_RightArrow, in: viewModel))
        #expect(viewModel.previewValue.choiceValue == "warm")
        // 到头了：按键拿去换卡片，选项不变
        _ = press(kVK_RightArrow, in: viewModel)
        #expect(viewModel.previewValue.choiceValue == "warm")
        #expect(press(kVK_LeftArrow, in: viewModel))
        #expect(press(kVK_LeftArrow, in: viewModel))
        #expect(viewModel.previewValue.choiceValue == "cool")

        try await settle()
        #expect(viewModel.states["light.power"]?.boolValue == false)
        #expect(viewModel.states["light.mode"]?.choiceValue == "cool")
    }

    @Test("开关卡片不被方向键拨动；破坏性动作不走实时生效") func othersUntouched() async throws {
        let h = makeHarness()
        let viewModel = h.viewModel
        let toggle = try #require(entry("light.power", in: viewModel))
        viewModel.selection = toggle.id
        _ = press(kVK_RightArrow, in: viewModel)
        #expect(viewModel.state(for: toggle) == nil)

        let trash = ActionDefinition(id: "light.wipe", title: "清空", symbol: "trash", category: "系统",
                                     parameter: .number("数量", min: 0, max: 10, step: 1, default: 1), isDestructive: true)
        viewModel.applyLive(definition: trash, value: .number(5))
        #expect(viewModel.state(for: CardEntry.actionTemplate(trash)) == nil)
    }
}

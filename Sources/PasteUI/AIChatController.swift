import AppKit
import SwiftUI
import PasteCore
import PasteInfra

/// AI 对话窗口。单例窗口，状态常驻，Esc 关闭。
@MainActor
public final class AIChatController {
    private let viewModel: AIChatViewModel
    private let settings: AppSettings
    private var panel: AIChatPanel?

    public init(viewModel: AIChatViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
        viewModel.onClose = { [weak self] in self?.hide() }
    }

    /// 打开窗口；带模板时立刻用内容发起一次提问
    public func show(template: AIPromptTemplate? = nil, content: String? = nil) {
        let panel = ensurePanel()
        NSApp.activate(ignoringOtherApps: true)
        position(panel)
        panel.makeKeyAndOrderFront(nil)

        if let template {
            if let content, !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                viewModel.ask(template, content: content)
            } else {
                viewModel.input = template.instruction
            }
        }
        panel.makeFirstResponder(panel.contentView)
    }

    public func hide() {
        panel?.orderOut(nil)
    }

    public func toggle() {
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    private func ensurePanel() -> AIChatPanel {
        if let panel { return panel }
        let panel = AIChatPanel(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 640),
            styleMask: [.titled, .fullSizeContentView, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "PasteLite AI"
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.onEscape = { [weak self] in self?.hide() }
        panel.contentView = NSHostingView(rootView: AIChatView(viewModel: viewModel))
        WindowPrivacy.apply(panel)
        self.panel = panel
        return panel
    }

    private func position(_ panel: NSPanel) {
        let visible = ScreenTargeting.screen(preferredName: settings.preferredScreenName).visibleFrame
        let size = panel.frame.size
        let x = visible.midX - size.width / 2
        let y = visible.minY + min(96, visible.height * 0.12)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
    }
}

/// Esc 关闭
private final class AIChatPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}

/// AI 动作模块：卡片入口（打开对话 / 用模板处理剪贴板）
public final class AIChatModule: ActionModule, @unchecked Sendable {
    public let moduleID = "ai"
    public let displayName = "AI 助手"

    private let open: (AIPromptTemplate?, String?) -> Void

    public init(open: @escaping (AIPromptTemplate?, String?) -> Void) {
        self.open = open
    }

    public var definitions: [ActionDefinition] {
        [
            ActionDefinition(
                id: "ai.chat",
                title: "AI 对话",
                keywords: ["ai", "chat", "对话", "提问", "助手", "gpt", "模型", "chatbox"],
                symbol: "sparkles",
                category: "AI",
                parameter: nil,
                hint: nil
            ),
            ActionDefinition(
                id: "ai.processClipboard",
                title: "用 AI 处理剪贴板",
                keywords: ["ai", "解释", "翻译", "总结", "润色", "要点", "剪贴板"],
                symbol: "wand.and.stars",
                category: "AI",
                parameter: .choice(
                    "处理方式",
                    options: AIPromptTemplate.allCases.map {
                        ActionChoice(id: $0.rawValue, title: $0.title)
                    },
                    default: AIPromptTemplate.explain.rawValue
                ),
                hint: "需要剪贴板里有文字"
            )
        ]
    }

    public func execute(_ instance: ActionInstance) throws {
        switch instance.definitionID {
        case "ai.chat":
            open(nil, nil)

        case "ai.processClipboard":
            let template = AIPromptTemplate(rawValue: instance.actionValue?.choiceValue ?? "")
                ?? .explain
            guard let text = NSPasteboard.general.string(forType: .string)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                throw ActionError.failed("剪贴板里没有文字，先复制一段内容")
            }
            open(template, text)

        default:
            throw ActionError.unknown(instance.definitionID)
        }
    }
}

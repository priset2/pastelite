import Foundation
import PasteCore

/// 场景卡片：一张卡按顺序执行多个已有动作。
/// 先内置会议 / 专注 / 演示三种高频场景，复用现有模块，不额外碰系统私有接口。
public final class SceneModule: ActionModule, @unchecked Sendable {
    public let moduleID = "scene"
    public let displayName = "场景"

    private weak var registry: ModuleRegistry?

    public init(registry: ModuleRegistry) {
        self.registry = registry
    }

    public var definitions: [ActionDefinition] {
        [
            ActionDefinition(
                id: "scene.meeting",
                title: "会议模式",
                keywords: ["会议", "meeting", "静音", "麦克风"],
                symbol: "person.2.wave.2",
                category: "场景"
            ),
            ActionDefinition(
                id: "scene.focus",
                title: "专注模式",
                keywords: ["专注", "focus", "深色", "夜览"],
                symbol: "moon.stars",
                category: "场景"
            ),
            ActionDefinition(
                id: "scene.present",
                title: "演示模式",
                keywords: ["演示", "present", "静音", "常亮"],
                symbol: "rectangle.on.rectangle",
                category: "场景"
            ),
        ]
    }

    public func execute(_ instance: ActionInstance) throws {
        guard let registry else { throw ActionError.unknown(instance.definitionID) }
        // 「保持唤醒」的选项只有 15 / 30 / 60 / 120 / forever / off。
        // 场景卡用 forever：会议、演示期间一直保持唤醒，结束后把「保持唤醒」切到「关闭」即可。
        let keepAwake = ActionInstance(definitionID: "system.keepAwake", actionValue: .choice("forever"))
        let steps: [ActionInstance]
        switch instance.definitionID {
        case "scene.meeting":
            steps = [
                ActionInstance(definitionID: "system.micMute", actionValue: .toggle(true)),
                ActionInstance(definitionID: "system.volume", actionValue: .number(35)),
                keepAwake,
            ]
        case "scene.focus":
            steps = [
                ActionInstance(definitionID: "system.darkMode", actionValue: .toggle(true)),
                ActionInstance(definitionID: "system.volume", actionValue: .number(25)),
                ActionInstance(definitionID: "system.nightShift", actionValue: .toggle(true)),
            ]
        case "scene.present":
            steps = [
                ActionInstance(definitionID: "system.mute", actionValue: .toggle(true)),
                keepAwake,
                ActionInstance(definitionID: "system.desktopIcons", actionValue: .toggle(false)),
            ]
        default:
            throw ActionError.unknown(instance.definitionID)
        }
        for step in steps {
            try registry.execute(step)
        }
    }
}

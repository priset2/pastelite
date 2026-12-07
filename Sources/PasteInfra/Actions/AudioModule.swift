import AppKit
import Foundation
import PasteCore

/// 声音与显示：音量、静音、麦克风静音、屏幕亮度
public final class AudioModule: ActionModule, ActionStateProviding, @unchecked Sendable {
    public static let volumeID = "system.volume"
    public static let muteID = "system.mute"
    public static let micMuteID = "system.micMute"
    public static let brightnessID = "system.brightness"

    public let moduleID = "audio"
    public let displayName = "声音与显示"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var definitions: [ActionDefinition] {
        [
            ActionDefinition(
                id: Self.volumeID, title: "音量",
                keywords: ["音量", "声音", "volume", "sound", "响度"],
                symbol: "speaker.wave.2", category: "声音",
                parameter: .number("输出音量", unit: "%", min: 0, max: 100, step: 1, default: 50)
            ),
            ActionDefinition(
                id: Self.muteID, title: "静音",
                keywords: ["静音", "mute", "静音输出", "silent"],
                symbol: "speaker.slash", category: "声音",
                parameter: .toggle("输出静音")
            ),
            ActionDefinition(
                id: Self.micMuteID, title: "麦克风静音",
                keywords: ["麦克风", "话筒", "mic", "microphone", "静音", "mute"],
                symbol: "mic.slash", category: "声音",
                parameter: .toggle("麦克风静音"),
                hint: "会议中途一键闭麦；再次关闭卡片即恢复原音量"
            ),
            ActionDefinition(
                id: Self.brightnessID, title: "屏幕亮度",
                keywords: ["亮度", "屏幕", "brightness", "display", "调光"],
                symbol: "sun.max", category: "显示",
                parameter: .number("亮度", unit: "%", min: 0, max: 100, step: 1, default: 60),
                hint: "使用系统私有接口，外接显示器可能不生效"
            ),
        ]
    }

    public func execute(_ instance: ActionInstance) throws {
        guard let definition = definitions.first(where: { $0.id == instance.definitionID }),
              let parameter = definition.parameter else {
            throw ActionError.unknown(instance.definitionID)
        }
        let value = parameter.normalize(instance.actionValue)

        switch instance.definitionID {
        case Self.volumeID:
            let volume = Int((value.numberValue ?? 50).rounded())
            try CommandRunner.appleScript("set volume output volume \(volume)")

        case Self.muteID:
            let muted = value.boolValue ?? false
            try CommandRunner.appleScript("set volume output muted \(muted)")

        case Self.micMuteID:
            let mute = value.boolValue ?? false
            if mute {
                if let current = AudioHardware.inputVolume(), current > 0 {
                    defaults.set(Double(current), forKey: "micRestoreVolume")
                }
                guard AudioHardware.setInputVolume(0) else {
                    throw ActionError.unsupported("无法调整默认输入设备，请在「系统设置 → 声音 → 输入」中检查麦克风。")
                }
            } else {
                let stored = defaults.object(forKey: "micRestoreVolume") as? Double ?? 0.8
                _ = AudioHardware.setInputVolume(Float(stored))
            }

        case Self.brightnessID:
            let level = (value.numberValue ?? 60) / 100
            guard PrivateAPI.setBrightness(level) else {
                throw ActionError.unsupported("这台 Mac 不支持通过 PasteLite 调整亮度。")
            }

        default:
            throw ActionError.unknown(instance.definitionID)
        }
    }

    public func currentValue(for definition: ActionDefinition) async -> ActionValue? {
        switch definition.id {
        case Self.volumeID:
            guard let settings = try? CommandRunner.appleScript("get volume settings") else { return nil }
            return .number(Double(Self.field("output volume", in: settings) ?? "") ?? 50)

        case Self.muteID:
            guard let settings = try? CommandRunner.appleScript("get volume settings") else { return nil }
            return .toggle(Self.field("output muted", in: settings) == "true")

        case Self.micMuteID:
            guard let volume = AudioHardware.inputVolume() else { return .toggle(false) }
            return .toggle(volume <= 0.001)

        case Self.brightnessID:
            guard let level = PrivateAPI.brightness() else { return nil }
            return .number((level * 100).rounded())

        default:
            return nil
        }
    }

    /// 音量和静音来自同一条 `get volume settings`，一次 osascript（约 200 ms）一起取回；
    /// 其余动作照常各读各的。
    public func currentValues(for definitions: [ActionDefinition]) async -> [String: ActionValue] {
        var values: [String: ActionValue] = [:]
        let rest = definitions.filter { $0.id != Self.volumeID && $0.id != Self.muteID }
        if rest.count != definitions.count, let settings = try? CommandRunner.appleScript("get volume settings") {
            if definitions.contains(where: { $0.id == Self.volumeID }) {
                values[Self.volumeID] = .number(Double(Self.field("output volume", in: settings) ?? "") ?? 50)
            }
            if definitions.contains(where: { $0.id == Self.muteID }) {
                values[Self.muteID] = .toggle(Self.field("output muted", in: settings) == "true")
            }
        }
        await withTaskGroup(of: (String, ActionValue?).self) { group in
            for definition in rest {
                group.addTask { (definition.id, await self.currentValue(for: definition)) }
            }
            for await (id, value) in group {
                if let value { values[id] = value }
            }
        }
        return values
    }

    /// 从 `output volume:50, input volume:80, output muted:false` 里取字段
    static func field(_ name: String, in text: String) -> String? {
        for part in text.split(separator: ",") {
            let pieces = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if pieces.count == 2, pieces[0] == name { return pieces[1] }
        }
        return nil
    }
}

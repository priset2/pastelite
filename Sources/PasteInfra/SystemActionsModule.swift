import Foundation
import PasteCore

/// 系统操作模块：第一个「配置/状态即卡片」的模块。
/// P1 只提供音量；亮度、静音、勿扰等按同一结构追加。
public final class SystemActionsModule: ActionModule, @unchecked Sendable {
    public static let volumeID = "system.volume"

    public let moduleID = "system"
    public let displayName = "系统操作"
    public let definitions: [ActionDefinition] = [
        ActionDefinition(
            id: volumeID, title: "音量",
            keywords: ["音量", "声音", "volume", "sound"],
            symbol: "speaker.wave.2", category: "系统",
            parameter: ActionParameter(name: "输出音量", unit: "%", minValue: 0, maxValue: 100, step: 1, defaultValue: 50)
        ),
    ]

    public init() {}

    public func execute(_ instance: ActionInstance) throws {
        switch instance.definitionID {
        case Self.volumeID:
            let value = Int((instance.value ?? 50).rounded())
            try runAppleScript("set volume output volume \(value)")
        default:
            throw ActionError.unknown(instance.definitionID)
        }
    }

    private func runAppleScript(_ source: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        let err = Pipe()
        process.standardError = err
        process.standardOutput = Pipe()
        do {
            try process.run()
        } catch {
            throw ActionError.failed(error.localizedDescription)
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw ActionError.failed(message.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }
}

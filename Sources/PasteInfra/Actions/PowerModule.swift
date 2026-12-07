import AppKit
import Foundation
import PasteCore

/// 电源与会话：保持唤醒、屏幕保护、锁定屏幕、睡眠
public final class PowerModule: ActionModule, ActionStateProviding, @unchecked Sendable {
    public static let keepAwakeID = "system.keepAwake"
    public static let screenSaverID = "system.screenSaver"
    public static let lockScreenID = "system.lockScreen"
    public static let sleepID = "system.sleep"

    public let moduleID = "power"
    public let displayName = "电源与会话"

    private let lock = NSLock()
    private var caffeinate: Process?
    private var currentChoice = "off"

    public init() {}

    public var definitions: [ActionDefinition] {
        [
            ActionDefinition(
                id: Self.keepAwakeID, title: "保持唤醒",
                keywords: ["保持唤醒", "不休眠", "常亮", "caffeinate", "keep awake", "防休眠"],
                symbol: "cup.and.saucer", category: "电源",
                parameter: .choice("时长", options: [
                    ActionChoice(id: "15", title: "15 分钟"),
                    ActionChoice(id: "30", title: "30 分钟"),
                    ActionChoice(id: "60", title: "1 小时"),
                    ActionChoice(id: "120", title: "2 小时"),
                    ActionChoice(id: "forever", title: "不限时"),
                    ActionChoice(id: "off", title: "关闭"),
                ], default: "60"),
                hint: "期间屏幕与系统不会自动休眠；退出 PasteLite 会自动结束"
            ),
            ActionDefinition(
                id: Self.screenSaverID, title: "启动屏幕保护",
                keywords: ["屏幕保护", "屏保", "screensaver", "screen saver"],
                symbol: "sparkles.tv", category: "会话"
            ),
            ActionDefinition(
                id: Self.lockScreenID, title: "锁定屏幕",
                keywords: ["锁屏", "锁定", "lock", "lock screen", "离开"],
                symbol: "lock.display", category: "会话",
                hint: "立即熄屏并锁定（需在系统设置中开启「进入睡眠后要求密码」）"
            ),
            ActionDefinition(
                id: Self.sleepID, title: "睡眠",
                keywords: ["睡眠", "休眠", "sleep", "待机"],
                symbol: "moon.zzz", category: "会话"
            ),
        ]
    }

    public func execute(_ instance: ActionInstance) throws {
        switch instance.definitionID {
        case Self.keepAwakeID:
            guard let definition = definitions.first(where: { $0.id == instance.definitionID }),
                  let parameter = definition.parameter else { throw ActionError.unknown(instance.definitionID) }
            let choice = parameter.normalize(instance.actionValue).choiceValue ?? "off"
            try setKeepAwake(choice)

        case Self.screenSaverID:
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = ["-a", "ScreenSaverEngine"]
            try process.run()

        case Self.lockScreenID:
            try CommandRunner.run("/usr/bin/pmset", ["displaysleepnow"], timeout: 5)

        case Self.sleepID:
            try CommandRunner.run("/usr/bin/pmset", ["sleepnow"], timeout: 5)

        default:
            throw ActionError.unknown(instance.definitionID)
        }
    }

    public func currentValue(for definition: ActionDefinition) async -> ActionValue? {
        guard definition.id == Self.keepAwakeID else { return nil }
        return keepAwakeState()
    }

    /// 同步读锁，避免在 async 上下文里直接 lock/unlock
    private func keepAwakeState() -> ActionValue {
        lock.lock()
        defer { lock.unlock() }
        let running = caffeinate?.isRunning == true
        return .choice(running ? currentChoice : "off")
    }

    // MARK: - caffeinate 托管

    private func setKeepAwake(_ choice: String) throws {
        stopCaffeinate()
        guard choice != "off" else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        process.arguments = Self.caffeinateArguments(for: choice,
                                                     processID: ProcessInfo.processInfo.processIdentifier)
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            throw ActionError.failed(error.localizedDescription)
        }
        lock.lock()
        caffeinate = process
        currentChoice = choice
        lock.unlock()
    }

    /// caffeinate 的参数。选项值是分钟，而 caffeinate -t 收的是秒；
    /// 「不限时」不带 -t，由 -w 盯着本进程，PasteLite 退出时自动结束。
    static func caffeinateArguments(for choice: String, processID: Int32) -> [String] {
        var arguments = ["-dims", "-w", "\(processID)"]
        if let minutes = Int(choice) { arguments += ["-t", "\(minutes * 60)"] }
        return arguments
    }

    private func stopCaffeinate() {
        lock.lock()
        let process = caffeinate
        caffeinate = nil
        currentChoice = "off"
        lock.unlock()
        if process?.isRunning == true { process?.terminate() }
    }
}

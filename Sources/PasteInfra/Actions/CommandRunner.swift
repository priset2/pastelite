import Foundation
import PasteCore

/// 运行系统命令的小工具：统一超时、错误信息与输出编码。
enum CommandRunner {
    @discardableResult
    static func run(_ launchPath: String, _ arguments: [String], timeout: TimeInterval = 20) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = arguments
        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        do {
            try process.run()
        } catch {
            throw ActionError.failed(error.localizedDescription)
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning {
            process.terminate()
            throw ActionError.failed("命令执行超时")
        }
        let outputText = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        guard process.terminationStatus == 0 else {
            let message = (String(data: error.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ActionError.failed(message.isEmpty ? "退出码 \(process.terminationStatus)" : message)
        }
        return outputText
    }

    @discardableResult
    static func appleScript(_ source: String, timeout: TimeInterval = 20) throws -> String {
        try run("/usr/bin/osascript", ["-e", source], timeout: timeout)
    }

    /// `defaults read [-app domain] key`，不存在返回 nil
    static func readDefault(_ domain: String, _ key: String, appDomain: Bool = false) -> String? {
        var arguments = ["read"]
        if appDomain { arguments += ["-app", domain] } else { arguments.append(domain) }
        arguments.append(key)
        return try? run("/usr/bin/defaults", arguments, timeout: 5)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func readDefaultBool(_ domain: String, _ key: String, appDomain: Bool = false, fallback: Bool) -> Bool {
        guard let text = readDefault(domain, key, appDomain: appDomain) else { return fallback }
        return text == "1" || text.lowercased() == "true" || text.lowercased() == "yes"
    }

    static func writeDefault(_ domain: String, _ key: String, bool value: Bool, appDomain: Bool = false) throws {
        var arguments = ["write"]
        if appDomain { arguments += ["-app", domain] } else { arguments.append(domain) }
        arguments += [key, "-bool", value ? "true" : "false"]
        try run("/usr/bin/defaults", arguments)
    }

    /// 结束并让 launchd 重新拉起（访达 / 程序坞）
    static func restart(_ processName: String) {
        _ = try? run("/usr/bin/killall", [processName])
    }
}

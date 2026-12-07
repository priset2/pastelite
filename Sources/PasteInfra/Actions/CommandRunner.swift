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
        // 两路输出必须边跑边读：管道缓冲区（约 64 KB）写满后子进程会阻塞在写上，
        // 如果先等它退出再读，双方就会互相等到超时。
        let outputCollector = PipeCollector()
        let errorCollector = PipeCollector()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            outputCollector.read(output.fileHandleForReading)
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .utility).async {
            errorCollector.read(error.fileHandleForReading)
            group.leave()
        }
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { usleep(20_000) }
        if process.isRunning {
            // 超时：先礼后兵。强杀之后不再等读取——命令派生的子进程（脚本里后台起的 sleep 之类）
            // 也握着管道，主进程死了它们还活着，等下去只会被拖到超时之后很久
            process.terminate()
            if group.wait(timeout: .now() + 2) == .timedOut { kill(process.processIdentifier, SIGKILL) }
            throw ActionError.failed("命令执行超时")
        }
        // 进程已退出，输出一般立刻读完。守护进程化的命令会把管道留给子进程，所以最多再等 2 秒
        _ = group.wait(timeout: .now() + 2)
        return try finish(process, output: outputCollector.data, error: errorCollector.data)
    }

    private static func finish(_ process: Process, output: Data, error: Data) throws -> String {
        guard process.terminationStatus == 0 else {
            let message = (String(data: error, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw ActionError.failed(message.isEmpty ? "退出码 \(process.terminationStatus)" : message)
        }
        return String(data: output, encoding: .utf8) ?? ""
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

/// 边跑边收一路管道输出。按块累积，所以读取还没结束（EOF 未到）时也能拿到已经读到的部分。
private final class PipeCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var buffer = Data()

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return buffer
    }

    /// 读到管道关闭为止（`availableData` 在 EOF 时返回空数据）
    func read(_ handle: FileHandle) {
        while true {
            let chunk = handle.availableData
            guard !chunk.isEmpty else { return }
            lock.lock()
            buffer.append(chunk)
            lock.unlock()
        }
    }
}

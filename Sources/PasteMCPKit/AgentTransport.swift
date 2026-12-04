import Foundation

/// MCP server 需要的唯一外部能力：调用 PasteLite 本地 HTTP 接口。
/// 抽成协议是为了能在测试里替换成假的，不依赖真实应用。
public protocol AgentTransport: Sendable {
    /// 返回 HTTP 响应体（JSON），失败抛错
    func call(method: String, path: String, body: Data?) throws -> Data
}

public enum AgentTransportError: LocalizedError {
    case notRunning
    case unauthorized
    case http(Int, String)
    case transport(String)

    public var errorDescription: String? {
        switch self {
        case .notRunning:
            return "连不上 PasteLite。请确认应用正在运行，且设置 → 模块 → Agent 接口已开启。"
        case .unauthorized:
            return "agent token 不正确。请在 PasteLite 设置里重新复制 token。"
        case .http(let code, let body):
            return "接口返回 HTTP \(code)：\(body)"
        case .transport(let message):
            return "请求失败：\(message)"
        }
    }
}

/// 基于 URLSession 的实现：同步调用，适合 stdio 循环。
public struct HTTPAgentTransport: AgentTransport {
    public let baseURL: URL
    public let token: String
    public let timeout: TimeInterval

    public init(baseURL: URL, token: String, timeout: TimeInterval = 10) {
        self.baseURL = baseURL
        self.token = token
        self.timeout = timeout
    }

    /// 默认从环境变量和 token 文件读取配置
    public static func fromEnvironment(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> HTTPAgentTransport? {
        let port = environment["PASTELITE_PORT"].flatMap(Int.init) ?? 47820
        let token = environment["PASTELITE_TOKEN"] ?? (try? String(
            contentsOf: URL(fileURLWithPath: ("~/Library/Application Support/PasteLite/agent-token.txt" as NSString).expandingTildeInPath),
            encoding: .utf8
        ))?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard let token, !token.isEmpty else { return nil }
        guard let url = URL(string: "http://127.0.0.1:\(port)") else { return nil }
        return HTTPAgentTransport(baseURL: url, token: token)
    }

    public func call(method: String, path: String, body: Data?) throws -> Data {
        guard let url = URL(string: baseURL.absoluteString + path) else {
            throw AgentTransportError.transport("非法路径 \(path)")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let semaphore = DispatchSemaphore(value: 0)
        var result: Result<Data, Error> = .failure(AgentTransportError.transport("没有响应"))
        URLSession.shared.dataTask(with: request) { data, response, error in
            defer { semaphore.signal() }
            if let error {
                let nsError = error as NSError
                if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCannotConnectToHost {
                    result = .failure(AgentTransportError.notRunning)
                } else {
                    result = .failure(AgentTransportError.transport(error.localizedDescription))
                }
                return
            }
            guard let http = response as? HTTPURLResponse else {
                result = .failure(AgentTransportError.transport("响应不是 HTTP"))
                return
            }
            let payload = data ?? Data()
            if http.statusCode == 401 {
                result = .failure(AgentTransportError.unauthorized)
                return
            }
            result = .success(payload)
        }.resume()
        semaphore.wait()

        switch result {
        case .success(let data):
            return data
        case .failure(let error):
            throw error
        }
    }
}

import Foundation
import Network
import PasteCore

/// Agent token：首次启用时生成，存文件并收紧权限。
public enum AgentTokenStore {
    public static var fileURL: URL {
        AppPaths.applicationSupport.appendingPathComponent("agent-token.txt")
    }

    /// 读取已有 token，没有则生成一个 32 位十六进制串
    @discardableResult
    public static func loadOrCreate() -> String {
        if let existing = try? String(contentsOf: fileURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines), existing.count >= 16 {
            return existing
        }
        var bytes = [UInt8](repeating: 0, count: 24)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        try? token.write(to: fileURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        return token
    }

    public static func currentToken() -> String? {
        try? String(contentsOf: fileURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 重新生成（旧 token 立即失效）
    @discardableResult
    public static func regenerate() -> String {
        try? FileManager.default.removeItem(at: fileURL)
        return loadOrCreate()
    }
}

/// 极简 HTTP/1.1 服务端：只处理本机 agent 的同步请求，够用即可。
/// - 仅监听 127.0.0.1
/// - 单请求单响应，Connection: close
/// - 限制 1MB 请求体
public final class AgentServer: @unchecked Sendable {
    public typealias Handler = @Sendable (AgentRequest) async -> AgentHTTPResponse

    private let queue = DispatchQueue(label: "com.pastelite.agent.server")
    private let token: String
    private let handler: Handler
    private var listener: NWListener?
    public private(set) var port: UInt16 = 0
    public var onStateChange: (@Sendable (Bool) -> Void)?

    public init(token: String, handler: @escaping Handler) {
        self.token = token
        self.handler = handler
    }

    public var isRunning: Bool { listener != nil }

    public func start(port: UInt16) {
        guard listener == nil else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .init(rawValue: port) ?? 47820)
            let listener = try NWListener(using: parameters)
            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.port = port
                    self?.onStateChange?(true)
                case .failed, .cancelled:
                    self?.onStateChange?(false)
                default:
                    break
                }
            }
            listener.start(queue: queue)
            self.listener = listener
            Log.app.info("Agent 接口已启动：127.0.0.1:\(port, privacy: .public)")
        } catch {
            Log.app.error("Agent 接口启动失败：\(error.localizedDescription, privacy: .public)")
            onStateChange?(false)
        }
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        port = 0
        onStateChange?(false)
        Log.app.info("Agent 接口已停止")
    }

    // MARK: - 连接

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if error != nil {
                connection.cancel()
                return
            }
            switch HTTPParser.parse(buffer) {
            case .needMore:
                if isComplete || buffer.count > 1_048_576 {
                    connection.cancel()
                } else {
                    self.receive(connection, buffer: buffer)
                }
            case .failure:
                self.write(connection, response: AgentHTTPResponse(status: 400, body: Data("{\"ok\":false}".utf8)))
            case .success(let request):
                guard self.authorized(request) else {
                    self.write(connection,
                               response: AgentFailure(code: .unauthorized, message: "token 不正确")
                                .response(encoder: JSONEncoder()))
                    return
                }
                Task {
                    let response = await self.handler(request)
                    self.write(connection, response: response)
                }
            }
        }
    }

    private func authorized(_ request: AgentRequest) -> Bool {
        // 解析阶段把 Authorization 放进了 query 的特殊键里
        guard let header = request.query["__authorization"] else { return false }
        return header == "Bearer \(token)"
    }

    private func write(_ connection: NWConnection, response: AgentHTTPResponse) {
        var head = "HTTP/1.1 \(response.status) \(HTTPStatus.text(response.status))\r\n"
        head += "Content-Type: application/json; charset=utf-8\r\n"
        head += "Content-Length: \(response.body.count)\r\n"
        head += "Connection: close\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(response.body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

// MARK: - 解析

enum HTTPParser {
    enum Result {
        case needMore
        case success(AgentRequest)
        case failure
    }

    static func parse(_ data: Data) -> Result {
        guard let separator = data.range(of: Data("\r\n\r\n".utf8)) else {
            return data.count > 65_536 ? .failure : .needMore
        }
        let headData = data[data.startIndex..<separator.lowerBound]
        guard let head = String(data: headData, encoding: .utf8) else { return .failure }
        let lines = head.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return .failure }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return .failure }
        let method = String(parts[0]).uppercased()
        let target = String(parts[1])
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }
        let bodyStart = separator.upperBound
        let expected = Int(headers["content-length"] ?? "0") ?? 0
        guard data.count - data.distance(from: data.startIndex, to: bodyStart) >= expected else {
            return .needMore
        }
        let body = data.subdata(in: bodyStart..<data.index(bodyStart, offsetBy: expected))

        var path = target
        var query: [String: String] = [:]
        if let mark = target.firstIndex(of: "?") {
            path = String(target[..<mark])
            let queryString = target[target.index(after: mark)...]
            for pair in queryString.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map(String.init)
                guard kv.count == 2 else { continue }
                query[kv[0]] = kv[1].removingPercentEncoding ?? kv[1]
            }
        }
        if let authorization = headers["authorization"] {
            query["__authorization"] = authorization
        }
        return .success(AgentRequest(method: method, path: path, query: query, body: body))
    }
}

enum HTTPStatus {
    static func text(_ code: Int) -> String {
        switch code {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 404: return "Not Found"
        case 409: return "Conflict"
        case 422: return "Unprocessable Entity"
        default: return "Internal Server Error"
        }
    }
}

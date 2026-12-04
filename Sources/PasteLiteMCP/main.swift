import Foundation
import PasteMCPKit

/// stdio 传输的 MCP server：一行一个 JSON-RPC 消息，stdout 只输出协议消息。
/// 日志一律走 stderr，避免污染协议流。

func log(_ message: String) {
    FileHandle.standardError.write(Data(("[pastelite-mcp] " + message + "\n").utf8))
}

// 配置：优先环境变量，其次默认端口 + token 文件
guard let transport = HTTPAgentTransport.fromEnvironment() else {
    log("找不到 agent token。请在 PasteLite 设置 → 模块 → Agent 接口中开启，或用 PASTELITE_TOKEN 指定。")
    exit(2)
}

let server = MCPServer(transport: transport)
log("已启动，连接到 \(transport.baseURL.absoluteString)")

while let line = readLine(strippingNewline: true) {
    let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { continue }
    guard let response = server.handle(line: Data(trimmed.utf8)) else { continue }
    FileHandle.standardOutput.write(response)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

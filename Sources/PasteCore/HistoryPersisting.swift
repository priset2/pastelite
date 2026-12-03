import Foundation

/// 历史持久化协议。当前实现为 JSON，后续可替换为 SQLite。
public protocol HistoryPersisting: AnyObject, Sendable {
    func load() throws -> [ClipItem]
    func save(_ items: [ClipItem]) throws
}

/// 公共日志句柄
import OSLog

public enum Log {
    public static let subsystem = "com.pastelite.app"
    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let clipboard = Logger(subsystem: subsystem, category: "clipboard")
    public static let storage = Logger(subsystem: subsystem, category: "storage")
    public static let paste = Logger(subsystem: subsystem, category: "paste")
    public static let sync = Logger(subsystem: subsystem, category: "sync")
}

import Foundation

/// Agent 接口的通用响应信封
public struct AgentEnvelope<Payload: Encodable>: Encodable {
    public var ok: Bool
    public var data: Payload?
    public var error: AgentErrorBody?

    public init(ok: Bool, data: Payload?, error: AgentErrorBody?) {
        self.ok = ok
        self.data = data
        self.error = error
    }

    public static func success(_ payload: Payload) -> AgentEnvelope {
        AgentEnvelope(ok: true, data: payload, error: nil)
    }
}

public struct AgentErrorBody: Encodable, Sendable {
    public var code: String
    public var message: String

    public init(code: AgentErrorCode, message: String) {
        self.code = code.rawValue
        self.message = message
    }
}

public enum AgentErrorCode: String, Sendable {
    case unauthorized
    case badRequest = "bad_request"
    case notFound = "not_found"
    case needsConfirmation = "needs_confirmation"
    case unsupported
    case failed

    public var statusCode: Int {
        switch self {
        case .unauthorized: return 401
        case .badRequest: return 400
        case .notFound: return 404
        case .needsConfirmation: return 409
        case .unsupported: return 422
        case .failed: return 500
        }
    }
}

/// 卡片（剪贴板内容）对外表示
public struct AgentClip: Codable, Sendable {
    public init(id: String, kind: String, preview: String, text: String?, sourceApp: String?,
                createdAt: Date, pinned: Bool, categories: [String], charCount: Int) {
        self.id = id
        self.kind = kind
        self.preview = preview
        self.text = text
        self.sourceApp = sourceApp
        self.createdAt = createdAt
        self.pinned = pinned
        self.categories = categories
        self.charCount = charCount
    }

    public var id: String
    public var kind: String
    public var preview: String
    public var text: String?
    public var sourceApp: String?
    public var createdAt: Date
    public var pinned: Bool
    public var categories: [String]
    public var charCount: Int
}

/// 动作卡片（系统调控/配置）对外表示
public struct AgentAction: Codable, Sendable {
    public init(id: String, title: String, category: String, parameterKind: String?,
                unit: String?, min: Double?, max: Double?, destructive: Bool, currentValue: ActionValue?) {
        self.id = id
        self.title = title
        self.category = category
        self.parameterKind = parameterKind
        self.unit = unit
        self.min = min
        self.max = max
        self.destructive = destructive
        self.currentValue = currentValue
    }

    public var id: String
    public var title: String
    public var category: String
    public var parameterKind: String?
    public var unit: String?
    public var min: Double?
    public var max: Double?
    public var destructive: Bool
    public var currentValue: ActionValue?
}

/// 使用统计（agent 可读取）
public struct AgentStats: Codable, Sendable {
    public struct Slice: Codable, Sendable {
        public var name: String
        public var count: Int
    }

    public struct Day: Codable, Sendable {
        public var date: String
        public var count: Int
    }

    public var total: Int
    public var today: Int
    public var last7Days: Int
    public var pinned: Int
    public var actions: Int
    public var characters: Int
    public var kinds: [Slice]
    public var sources: [Slice]
    public var categories: [Slice]
    public var topActions: [Slice]
    public var days: [Day]
    public var hours: [Int]

    public init(stats: UsageStats, dateFormatter: DateFormatter) {
        total = stats.total
        today = stats.today
        last7Days = stats.last7Days
        pinned = stats.pinned
        actions = stats.actionCount
        characters = stats.totalCharacters
        kinds = stats.kinds.map { Slice(name: $0.kind.rawValue, count: $0.count) }
        sources = stats.sources.map { Slice(name: $0.name, count: $0.count) }
        categories = stats.categories.map { Slice(name: $0.name, count: $0.count) }
        topActions = stats.actions.map { Slice(name: $0.name, count: $0.count) }
        days = stats.days.map { Day(date: dateFormatter.string(from: $0.day), count: $0.count) }
        hours = stats.hours.map(\.count)
    }
}

public struct AgentCategory: Codable, Sendable {
    public init(id: String, name: String, colorHex: String) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
    }

    public var id: String
    public var name: String
    public var colorHex: String
}

public struct AgentHealth: Codable, Sendable {
    public init(app: String, version: String, accessibility: Bool, clips: Int, actions: Int,
                recordingPaused: Bool = false) {
        self.app = app
        self.version = version
        self.accessibility = accessibility
        self.clips = clips
        self.actions = actions
        self.recordingPaused = recordingPaused
    }

    public var app: String
    public var version: String
    public var accessibility: Bool
    public var clips: Int
    public var actions: Int
    /// 剪贴板记录是否处于暂停状态
    public var recordingPaused: Bool
}

/// 剪贴板记录开关
public struct AgentRecording: Codable, Sendable {
    public init(paused: Bool) {
        self.paused = paused
    }

    /// true 表示暂停：复制的内容不会进入历史
    public var paused: Bool
}

/// 一次性操作的返回体
public struct AgentAck: Codable, Sendable {
    public var id: String?
    public var message: String

    public init(id: String? = nil, message: String) {
        self.id = id
        self.message = message
    }
}

/// 解析后的 HTTP 请求（与网络实现解耦，方便单测）
public struct AgentRequest: Sendable {
    public var method: String
    public var path: String
    public var query: [String: String]
    public var body: Data

    public init(method: String, path: String, query: [String: String] = [:], body: Data = Data()) {
        self.method = method
        self.path = path
        self.query = query
        self.body = body
    }

    public func decodeBody<T: Decodable>(_ type: T.Type) throws -> T {
        guard !body.isEmpty else {
            throw AgentFailure(code: .badRequest, message: "请求体为空，需要 JSON")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(T.self, from: body)
        } catch {
            throw AgentFailure(code: .badRequest, message: "请求体不是合法 JSON：\(error.localizedDescription)")
        }
    }
}

/// 路由层抛出的错误，Server 会翻译成对应状态码
public struct AgentFailure: Error, Sendable {
    public var code: AgentErrorCode
    public var message: String

    public init(code: AgentErrorCode, message: String) {
        self.code = code
        self.message = message
    }
}

/// 路由结果：状态码 + 已编码的 JSON
public struct AgentHTTPResponse: Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

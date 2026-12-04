import AppKit
import Foundation
import PasteCore

/// Agent 接口的路由层：只做「请求 → 业务动作 → JSON」，不关心网络实现。
/// 全部在主线程执行：仓库、动作注册表、分类都是主线程隔离的。
@MainActor
public final class AgentRouter {
    private let repository: HistoryRepository
    private let registry: ModuleRegistry
    private let categoryStore: CategoryStore
    private let pasteService: PasteService
    private let version: String

    /// 分类被 agent 改动后通知 UI 重新读取
    public var onCategoriesChanged: (() -> Void)?

    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }()

    public init(repository: HistoryRepository,
                registry: ModuleRegistry,
                categoryStore: CategoryStore,
                pasteService: PasteService,
                version: String = "0.1.0") {
        self.repository = repository
        self.registry = registry
        self.categoryStore = categoryStore
        self.pasteService = pasteService
        self.version = version
    }

    // MARK: - 入口

    public func handle(_ request: AgentRequest) async -> AgentHTTPResponse {
        do {
            return try await route(request)
        } catch let failure as AgentFailure {
            return failure.response(encoder: encoder)
        } catch {
            return AgentFailure(code: .failed, message: error.localizedDescription)
                .response(encoder: encoder)
        }
    }

    private func route(_ request: AgentRequest) async throws -> AgentHTTPResponse {
        let parts = request.path.split(separator: "/").map(String.init)
        // 期望形如 ["v1", resource, id?, action?]
        guard parts.first == "v1", parts.count >= 2 else {
            throw AgentFailure(code: .notFound, message: "未知路径：\(request.path)")
        }
        let resource = parts[1]
        switch (request.method, resource) {
        case ("GET", "health"):
            return try ok(health())
        case ("GET", "clips") where parts.count == 3:
            return try ok(clip(id: parts[2]))
        case ("GET", "clips"):
            return try ok(clips(matching: request.query))
        case ("POST", "clips"):
            return try await createClip(request)
        case ("GET", "actions"):
            return try ok(actions(withState: request.query["state"] == "1"))
        case ("POST", "actions"):
            guard parts.count == 3 else { throw AgentFailure(code: .badRequest, message: "缺少动作 ID") }
            return try await runAction(id: parts[2], request: request)
        case ("GET", "stats"):
            return try ok(stats())
        case ("GET", "categories"):
            return try ok(categories())
        case ("POST", "categories"):
            return try createCategory(request)
        default:
            break
        }

        // 带 id 的子资源：/v1/clips/{id}/{verb}、/v1/actions/{id}、/v1/cards/{id}/categories
        if parts.count >= 4 {
            let id = parts[2]
            let verb = parts[3]
            switch (resource, verb) {
            case ("clips", "copy"):
                try requireGET(request)
                return try ok(copyClip(id: id))
            case ("clips", "paste"):
                try requireGET(request)
                return try ok(await pasteClip(id: id))
            case ("cards", "categories"):
                try requirePOST(request)
                return try assignCategories(cardID: id, request: request)
            default:
                break
            }
        }
        if request.method == "DELETE", resource == "clips", parts.count == 3 {
            return try ok(deleteClip(id: parts[2]))
        }
        if request.method == "GET", resource == "actions", parts.count == 3 {
            return try ok(action(id: parts[2]))
        }
        throw AgentFailure(code: .notFound, message: "未知路径：\(request.method) \(request.path)")
    }

    private func requireGET(_ request: AgentRequest) throws {
        guard request.method == "GET" else {
            throw AgentFailure(code: .badRequest, message: "该接口只支持 GET")
        }
    }

    private func requirePOST(_ request: AgentRequest) throws {
        guard request.method == "POST" else {
            throw AgentFailure(code: .badRequest, message: "该接口只支持 POST")
        }
    }

    // MARK: - health

    private func health() -> AgentHealth {
        AgentHealth(app: "PasteLite",
                    version: version,
                    accessibility: AXIsProcessTrusted(),
                    clips: repository.items.count,
                    actions: registry.definitions.count)
    }

    // MARK: - clips

    private func clips(matching query: [String: String]) -> [AgentClip] {
        var items = repository.items
        if let kind = query["kind"], let wanted = ClipKind(rawValue: kind) {
            items = items.filter { $0.kind == wanted }
        }
        if let category = query["category"] {
            items = items.filter { $0.categoryList.contains(category) }
        }
        if let keyword = query["q"], !keyword.isEmpty {
            items = items.filter { ($0.text ?? $0.urlString ?? "").localizedCaseInsensitiveContains(keyword) }
        }
        let limit = min(max(Int(query["limit"] ?? "") ?? 20, 1), 200)
        return items.prefix(limit).map(dto(for:))
    }

    private func clip(id: String) throws -> AgentClip {
        try dto(for: item(id: id))
    }

    private func item(id: String) throws -> ClipItem {
        guard let uuid = UUID(uuidString: id), let item = repository.items.first(where: { $0.id == uuid }) else {
            throw AgentFailure(code: .notFound, message: "没有 id 为 \(id) 的卡片")
        }
        return item
    }

    private func createClip(_ request: AgentRequest) async throws -> AgentHTTPResponse {
        struct Input: Decodable {
            var text: String
            var kind: String?
            var copy: Bool?
        }
        let input = try request.decodeBody(Input.self)
        let text = input.text
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AgentFailure(code: .badRequest, message: "text 不能为空")
        }
        let kind = input.kind.flatMap(ClipKind.init(rawValue:)) ?? ClipKindClassifier.classify(text)
        var item = ClipItem(id: UUID(), createdAt: Date(), kind: kind)
        switch kind {
        case .link:
            item.urlString = text
            item.text = text
        case .color:
            item.colorHex = ColorHex.parse(text).map(ColorHex.format) ?? text
            item.text = text
        default:
            item.text = text
        }
        repository.add(item)
        if input.copy ?? true {
            pasteService.write(item, plainText: true)
        }
        return try ok(dto(for: item))
    }

    private func copyClip(id: String) throws -> AgentAck {
        let item = try item(id: id)
        pasteService.write(item, plainText: true)
        return AgentAck(id: id, message: "已写入剪贴板")
    }

    private func pasteClip(id: String) async throws -> AgentAck {
        let item = try item(id: id)
        guard AXIsProcessTrusted() else {
            throw AgentFailure(code: .unsupported, message: "需要辅助功能权限，无法直接粘贴")
        }
        guard let target = NSWorkspace.shared.frontmostApplication else {
            throw AgentFailure(code: .failed, message: "找不到前台应用")
        }
        pasteService.write(item, plainText: true)
        try await pasteService.paste(into: target)
        return AgentAck(id: id, message: "已粘贴到 \(target.localizedName ?? "前台应用")")
    }

    private func deleteClip(id: String) throws -> AgentAck {
        let item = try item(id: id)
        repository.remove(item)
        return AgentAck(id: id, message: "已删除")
    }

    private func dto(for item: ClipItem) -> AgentClip {
        let body = item.text ?? item.urlString ?? item.colorHex ?? item.filePaths.first ?? item.kind.title
        let preview = body.count > 120 ? String(body.prefix(120)) + "…" : body
        return AgentClip(id: item.id.uuidString,
                         kind: item.kind.rawValue,
                         preview: preview,
                         text: item.text,
                         sourceApp: item.sourceName,
                         createdAt: item.createdAt,
                         pinned: item.isPinned,
                         categories: item.categoryList,
                         charCount: body.count)
    }

    // MARK: - actions

    private func action(id: String) throws -> AgentAction {
        guard let definition = registry.definitions.first(where: { $0.id == id }) else {
            throw AgentFailure(code: .notFound, message: "没有 id 为 \(id) 的动作")
        }
        return dto(for: definition, value: nil)
    }

    private func actions(withState: Bool) -> [AgentAction] {
        registry.definitions.map { dto(for: $0, value: nil) }
    }

    private func dto(for definition: ActionDefinition, value: ActionValue?) -> AgentAction {
        AgentAction(id: definition.id,
                    title: definition.title,
                    category: definition.category,
                    parameterKind: definition.parameter?.kind.rawValue,
                    unit: definition.parameter?.unit,
                    min: definition.parameter?.minValue,
                    max: definition.parameter?.maxValue,
                    destructive: definition.isDestructive,
                    currentValue: value)
    }

    private func runAction(id: String, request: AgentRequest) async throws -> AgentHTTPResponse {
        guard let definition = registry.definitions.first(where: { $0.id == id }) else {
            throw AgentFailure(code: .notFound, message: "没有 id 为 \(id) 的动作")
        }
        let input = try ActionInput(data: request.body)
        if definition.isDestructive, input.confirm != true {
            throw AgentFailure(code: .needsConfirmation,
                               message: "「\(definition.title)」是破坏性操作，确认后请带上 confirm: true")
        }
        let value = definition.parameter?.normalize(input.value) ?? input.value
        let instance = ActionInstance(definitionID: definition.id, actionValue: value)
        let registry = self.registry
        do {
            try await Task.detached(priority: .userInitiated) {
                try registry.execute(instance)
            }.value
        } catch {
            throw AgentFailure(code: .failed, message: (error as? LocalizedError)?.errorDescription ?? error.localizedDescription)
        }
        repository.addAction(instance)
        return try ok(AgentAck(id: definition.id,
                               message: "已执行「\(definition.title)」"))
    }

    /// 兼容三种写法：`{"value":40}`、`{"value":true}`、`{"value":{"kind":"choice","choice":"x"}}`
    private struct ActionInput {
        var value: ActionValue?
        var confirm: Bool?

        init(data: Data) throws {
            guard !data.isEmpty else { return }
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AgentFailure(code: .badRequest, message: "请求体不是合法 JSON 对象")
            }
            confirm = object["confirm"] as? Bool
            if let raw = object["value"] {
                if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                    value = .number(number.doubleValue)
                } else if let flag = raw as? Bool {
                    value = .toggle(flag)
                } else if let text = raw as? String {
                    value = .choice(text)
                } else if let dict = raw as? [String: Any] {
                    switch dict["kind"] as? String {
                    case "toggle": value = .toggle(dict["toggle"] as? Bool ?? false)
                    case "choice": value = .choice(dict["choice"] as? String ?? "")
                    default: value = .number(dict["number"] as? Double ?? 0)
                    }
                } else {
                    throw AgentFailure(code: .badRequest, message: "value 只支持数字、布尔、字符串或 {kind:…}")
                }
            }
        }
    }

    // MARK: - 统计

    private func stats() -> AgentStats {
        let categoryNames = Dictionary(uniqueKeysWithValues: categoryStore.load().map { ($0.id, $0.name) })
        let actionTitles = Dictionary(uniqueKeysWithValues: registry.definitions.map { ($0.id, $0.title) })
        let usage = UsageStats.compute(items: repository.items,
                                       actionCards: repository.actionCards,
                                       categoryNames: categoryNames,
                                       actionTitles: actionTitles)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return AgentStats(stats: usage, dateFormatter: formatter)
    }

    // MARK: - categories

    private func categories() -> [AgentCategory] {
        categoryStore.load().map { AgentCategory(id: $0.id, name: $0.name, colorHex: $0.colorHex) }
    }

    private func createCategory(_ request: AgentRequest) throws -> AgentHTTPResponse {
        struct Input: Decodable { var name: String }
        let input = try request.decodeBody(Input.self)
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw AgentFailure(code: .badRequest, message: "name 不能为空") }
        var list = categoryStore.load()
        if let existing = list.first(where: { $0.name == name }) {
            return try ok(AgentCategory(id: existing.id, name: existing.name, colorHex: existing.colorHex))
        }
        let category = ClipCategory(name: name, colorHex: ClipCategory.colorHex(for: list.count))
        list.append(category)
        categoryStore.save(list)
        onCategoriesChanged?()
        return try ok(AgentCategory(id: category.id, name: category.name, colorHex: category.colorHex))
    }

    private func assignCategories(cardID: String, request: AgentRequest) throws -> AgentHTTPResponse {
        struct Input: Decodable { var ids: [String] }
        let input = try request.decodeBody(Input.self)
        let item = try item(id: cardID)
        repository.setCategories(input.ids, for: item.id)
        return try ok(AgentAck(id: cardID, message: "已归类到 \(input.ids.count) 个分类"))
    }

    // MARK: - 编码

    private func ok<T: Encodable>(_ payload: T) throws -> AgentHTTPResponse {
        let body = try encoder.encode(AgentEnvelope.success(payload))
        return AgentHTTPResponse(status: 200, body: body)
    }
}

extension AgentFailure {
    func response(encoder: JSONEncoder) -> AgentHTTPResponse {
        let envelope = AgentEnvelope<AgentAck>(ok: false, data: nil, error: AgentErrorBody(code: code, message: message))
        let body = (try? encoder.encode(envelope)) ?? Data()
        return AgentHTTPResponse(status: code.statusCode, body: body)
    }
}

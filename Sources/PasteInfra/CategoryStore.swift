import Foundation
import PasteCore

/// 分类列表持久化（categories.json）
@MainActor
public final class CategoryStore {
    private let store: JSONFileStore<ClipCategory>

    public init(directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        store = JSONFileStore(fileURL: directory.appendingPathComponent("categories.json"))
    }

    public func load() -> [ClipCategory] {
        ((try? store.load()) ?? []).sorted { $0.createdAt < $1.createdAt }
    }

    public func save(_ categories: [ClipCategory]) {
        try? store.save(categories)
    }
}

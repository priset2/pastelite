import Foundation
import PasteCore

/// 管理历史附件文件的目录（图片 PNG、PDF 等）
public struct ImageStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func url(for fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// 保存数据，返回文件名
    public func save(_ data: Data, ext: String = "png") throws -> String {
        let fileName = UUID().uuidString + "." + ext
        try data.write(to: url(for: fileName), options: .atomic)
        return fileName
    }

    /// 以指定文件名保存（如按内容摘要命名的同步图片）
    public func save(_ data: Data, fileName: String) throws {
        try data.write(to: url(for: fileName), options: .atomic)
    }

    public func delete(fileName: String) {
        try? FileManager.default.removeItem(at: url(for: fileName))
    }

    public func deleteAll() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    /// 清理没有被任何条目引用的附件
    public func purgeOrphans(referenced: Set<String>) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where !referenced.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}

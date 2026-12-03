import Foundation
import PasteCore

/// 管理历史图片文件的目录
public struct ImageStore: Sendable {
    public let directory: URL

    public init(directory: URL) {
        self.directory = directory
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func url(for fileName: String) -> URL {
        directory.appendingPathComponent(fileName)
    }

    /// 保存 PNG，返回文件名
    public func save(_ data: Data) throws -> String {
        let fileName = UUID().uuidString + ".png"
        try data.write(to: url(for: fileName), options: .atomic)
        return fileName
    }

    public func delete(fileName: String) {
        try? FileManager.default.removeItem(at: url(for: fileName))
    }

    public func deleteAll() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension.lowercased() == "png" {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// 清理没有被任何条目引用的图片文件
    public func purgeOrphans(referenced: Set<String>) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension.lowercased() == "png" && !referenced.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}

import Foundation
import PasteCore

/// 可导入的备份包：解压后的目录、历史、板块与图片目录。
public struct BackupPackage {
    public let items: [ClipItem]
    public let categories: [ClipCategory]
    public let rules: [AutomationRule]
    public let directory: URL

    /// 导入完成后清理临时目录
    public func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }
}

public enum BackupError: LocalizedError {
    case cannotCreate
    case invalidPackage

    public var errorDescription: String? {
        switch self {
        case .cannotCreate: return "无法创建备份文件"
        case .invalidPackage: return "备份包损坏或格式不兼容"
        }
    }
}

/// 备份格式：zip 包内是 backup.json + Images/。
/// 不依赖第三方库，打包/解包交给系统 ditto。
public enum BackupService {
    private struct Payload: Codable {
        var version: Int
        var exportedAt: Date
        var items: [ClipItem]
        var categories: [ClipCategory]
        var rules: [AutomationRule]
    }

    public static func export(to destination: URL,
                              items: [ClipItem],
                              categories: [ClipCategory],
                              rules: [AutomationRule],
                              imagesDirectory: URL) throws {
        let fileManager = FileManager.default
        let temp = fileManager.temporaryDirectory
            .appendingPathComponent("PasteLiteBackup-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: temp) }

        let payload = Payload(version: 1, exportedAt: Date(), items: items,
                              categories: categories, rules: rules)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(payload).write(to: temp.appendingPathComponent("backup.json"), options: .atomic)

        let images = temp.appendingPathComponent("Images", isDirectory: true)
        try fileManager.createDirectory(at: images, withIntermediateDirectories: true)
        for item in items {
            for name in [item.imageFileName, item.pdfFileName].compactMap({ $0 }) {
                let source = imagesDirectory.appendingPathComponent(name)
                let target = images.appendingPathComponent(name)
                if fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: target.path) {
                    try? fileManager.copyItem(at: source, to: target)
                }
            }
        }

        try? fileManager.removeItem(at: destination)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-c", "-k", "--norsrc", temp.path, destination.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw BackupError.cannotCreate }
    }

    public static func unpack(_ archive: URL) throws -> BackupPackage {
        let fileManager = FileManager.default
        let temp = fileManager.temporaryDirectory
            .appendingPathComponent("PasteLiteImport-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: temp, withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", archive.path, temp.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? fileManager.removeItem(at: temp)
            throw BackupError.invalidPackage
        }

        let json = temp.appendingPathComponent("backup.json")
        guard let data = try? Data(contentsOf: json) else {
            try? fileManager.removeItem(at: temp)
            throw BackupError.invalidPackage
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(Payload.self, from: data) else {
            try? fileManager.removeItem(at: temp)
            throw BackupError.invalidPackage
        }
        return BackupPackage(items: payload.items, categories: payload.categories,
                             rules: payload.rules, directory: temp)
    }
}

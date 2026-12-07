import Foundation
import Testing
@testable import PasteCore
@testable import PasteInfra

@Suite("备份导入导出") struct BackupTests {
    @Test("导出后可解包并保留历史与板块") func roundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("PasteLiteBackupTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let images = root.appendingPathComponent("Images")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try Data("png".utf8).write(to: images.appendingPathComponent("a.png"))

        let item = ClipItem(kind: .image, imageFileName: "a.png", sourceName: "豆包")
        let category = ClipCategory(name: "项目", colorHex: "#FF453A")
        let archive = root.appendingPathComponent("backup.zip")
        try BackupService.export(to: archive, items: [item], categories: [category],
                                 rules: [], imagesDirectory: images)
        let package = try BackupService.unpack(archive)
        defer { package.cleanup() }
        #expect(package.items.count == 1)
        #expect(package.items[0].imageFileName == "a.png")
        #expect(package.categories.first?.name == "项目")
        #expect(FileManager.default.fileExists(atPath: package.directory.appendingPathComponent("Images/a.png").path))
    }

    @Test("损坏的包报错") func invalid() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bad-\(UUID().uuidString).zip")
        try Data("not a zip".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: (any Error).self) { try BackupService.unpack(url) }
    }
}

import Foundation

/// PasteLite 自己生成的文件放在哪里、什么时候删。
///
/// 有两类：「粘贴为文件」写出来的（`导出的文件`），和复制进来时对不上种类、原样存下来的（`收到的内容`）。
/// 它们和图片、PDF 的附件不一样——卡片上记的是完整路径，所以删的时候多一道保险：只删这两个目录里面的文件，
/// 用户从访达里复制来的文件、任何别的地方的文件都绝不碰
public struct ManagedFiles: Sendable {
    public let directories: [URL]

    /// 程序实际使用的两个目录
    public static var standard: ManagedFiles {
        ManagedFiles(directories: [defaultExportDirectory, ClipboardReader.otherContentDirectory])
    }

    /// 「粘贴为文件」默认写到的地方（和 `PasteService.exportDirectory` 的默认值一致）
    public static var defaultExportDirectory: URL {
        AppPaths.applicationSupport.appendingPathComponent("导出的文件", isDirectory: true)
    }

    public init(directories: [URL]) {
        self.directories = directories
    }

    /// 这个路径是不是在 PasteLite 自己的目录里
    public func isManaged(_ path: String) -> Bool {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        // 解析符号链接后再比，免得目录里的替身指向别处
        let resolved = url.resolvingSymlinksInPath().path
        return directories.contains { directory in
            resolved == directory.resolvingSymlinksInPath().path
                || resolved.hasPrefix(directory.resolvingSymlinksInPath().path + "/")
        }
    }

    /// 卡片彻底删掉之后，删掉它指向的文件。还被别的卡片（包括废纸篓里的）引用的留着
    public func delete(_ paths: [String], stillReferenced: (String) -> Bool) {
        for path in paths where isManaged(path) && !stillReferenced(path) {
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    /// 定期清理：目录里没有任何卡片引用、也不是刚写出来的文件，删掉。
    /// 「刚写出来的」指修改时间离现在不到 `gracePeriod`——复制进行到一半时文件已经在磁盘上、卡片还没建好
    /// - Parameter referenced: 历史 + 废纸篓里所有卡片指向的路径
    /// - Returns: 删掉了几个文件
    @discardableResult
    public func purgeUnreferenced(referenced: Set<String>, gracePeriod: TimeInterval = 86_400,
                                  now: Date = Date()) -> Int {
        var removed = 0
        for directory in directories {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names {
                let url = directory.appendingPathComponent(name)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
                let path = url.standardizedFileURL.path
                guard !referenced.contains(path) else { continue }
                let modified = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date ?? now
                guard now.timeIntervalSince(modified) > gracePeriod else { continue }
                if (try? FileManager.default.removeItem(atPath: path)) != nil { removed += 1 }
            }
        }
        return removed
    }
}

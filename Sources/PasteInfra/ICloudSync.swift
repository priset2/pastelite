import AppKit
import Combine
import PDFKit
import PasteCore

/// 基于 iCloud 云盘目录的多设备同步（无服务器、无 CloudKit）。
/// 目录布局：
///   PasteLite/
///   ├── devices/<设备ID>.json   每台设备只写自己的快照
///   ├── Images/<摘要>.png       小图片按内容摘要命名，多设备共享
///   ├── tombstones.json         删除记录
///   └── inbox/                  来自 iPhone「快捷指令」的投递箱（导入后移入 done/）
@MainActor
public final class ICloudSyncService: ObservableObject {
    public enum Status: Equatable {
        case disabled, unavailable, idle, syncing, failed(String)

        public var label: String {
            switch self {
            case .disabled: return "已关闭"
            case .unavailable: return "iCloud 云盘不可用"
            case .idle: return "已同步"
            case .syncing: return "同步中…"
            case .failed(let message): return "失败：\(message)"
            }
        }
    }

    /// 同步图片的大小上限
    public nonisolated static let maxSyncImageBytes = 2_000_000
    /// 每台设备最多同步的条数
    public nonisolated static let maxSyncItems = 1000

    @Published public private(set) var status: Status = .idle
    @Published public private(set) var lastSync: Date?
    @Published public private(set) var deviceCount = 1
    @Published public private(set) var inboxImported = 0

    public let root: URL
    public let deviceID: String
    public let deviceName: String
    public let settings: AppSettings
    public let repository: HistoryRepository
    private let imageStore: ImageStore
    private let factory: ClipItemFactory
    private var timer: Timer?
    private var pendingSync: DispatchWorkItem?
    private var isSyncing = false
    private var cancellables = Set<AnyCancellable>()
    private let defaults: UserDefaults

    /// iCloud 云盘下的 PasteLite 目录；未登录 iCloud / 未开启云盘时为 nil
    public static func iCloudRoot() -> URL? {
        let mobile = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: mobile.path) else { return nil }
        return mobile.appendingPathComponent("PasteLite", isDirectory: true)
    }

    public var isAvailable: Bool { Self.iCloudRoot() != nil }
    public var isEnabled: Bool { settings.syncEnabled && isAvailable }
    public var inboxDirectory: URL { root.appendingPathComponent("inbox", isDirectory: true) }

    /// `root` 默认指向 iCloud 云盘下的 PasteLite；测试时可注入临时目录
    public init(settings: AppSettings, repository: HistoryRepository, imageStore: ImageStore,
                factory: ClipItemFactory, defaults: UserDefaults = .standard, root: URL? = nil) {
        self.settings = settings
        self.repository = repository
        self.imageStore = imageStore
        self.factory = factory
        self.defaults = defaults
        self.root = root ?? Self.iCloudRoot() ?? AppPaths.applicationSupport.appendingPathComponent("iCloudUnavailable")
        if let id = defaults.string(forKey: "syncDeviceID") {
            deviceID = id
        } else {
            let id = UUID().uuidString
            defaults.set(id, forKey: "syncDeviceID")
            deviceID = id
        }
        deviceName = Host.current().localizedName ?? "Mac"
    }

    // MARK: - 生命周期

    public func start() {
        guard timer == nil else { return }
        repository.onChange = { [weak self] in self?.scheduleSync(delay: 5) }
        settings.$syncEnabled
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in self?.syncNow() }
            .store(in: &cancellables)
        let timer = Timer(timeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncNow() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        syncNow()
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
    }

    public func scheduleSync(delay: TimeInterval) {
        guard isEnabled else { return }
        pendingSync?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.syncNow() }
        pendingSync = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    public func syncNow() {
        guard isEnabled else {
            status = isAvailable ? .disabled : .unavailable
            return
        }
        guard !isSyncing else { return }
        isSyncing = true
        status = .syncing
        Task { await performSync() }
    }

    // MARK: - 同步

    private func performSync() async {
        defer { isSyncing = false }
        let root = self.root
        let deviceID = self.deviceID
        let imageStore = self.imageStore
        do {
            try FileManager.default.createDirectory(at: root.appendingPathComponent("devices"), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: root.appendingPathComponent("Images"), withIntermediateDirectories: true)

            // 1. 读取其它设备的快照（后台）
            let remote = try await Task.detached(priority: .utility) { () -> RemoteState in
                var items: [ClipItem] = []
                var tombstones: Set<String> = []
                var devices = 0
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                let files = (try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("devices"), includingPropertiesForKeys: nil)) ?? []
                for file in files where file.pathExtension == "json" && file.deletingPathExtension().lastPathComponent != deviceID {
                    guard let data = try? Data(contentsOf: file),
                          let snapshot = try? decoder.decode(SyncSnapshot.self, from: data) else { continue }
                    devices += 1
                    items += snapshot.items
                    tombstones.formUnion(snapshot.tombstones)
                }
                return RemoteState(items: items, tombstones: tombstones, devices: devices)
            }.value

            // 2. 把远端图片拉到本地附件目录
            for item in remote.items where item.kind == .image {
                guard let name = item.imageFileName else { continue }
                let source = root.appendingPathComponent("Images/\(name)")
                let target = imageStore.url(for: name)
                if FileManager.default.fileExists(atPath: source.path), !FileManager.default.fileExists(atPath: target.path) {
                    try? FileManager.default.copyItem(at: source, to: target)
                }
            }

            // 3. 合并（主线程）
            repository.mergeSynced(remote.items, remoteTombstones: remote.tombstones)

            // 4. 写出自己的快照 + 导出小图片（后台）
            var toExport = repository.items.filter { $0.kind.isSyncable && !$0.secret }.prefix(Self.maxSyncItems)
            let tombstones = repository.tombstones
            try await Task.detached(priority: .utility) {
                for index in toExport.indices where toExport[index].kind == .image {
                    guard let name = toExport[index].imageFileName, let digest = toExport[index].contentDigest else { continue }
                    let source = imageStore.url(for: name)
                    let syncedName = digest + ".png"
                    let target = root.appendingPathComponent("Images/\(syncedName)")
                    if !FileManager.default.fileExists(atPath: target.path),
                       let attributes = try? FileManager.default.attributesOfItem(atPath: source.path),
                       (attributes[.size] as? Int ?? .max) <= Self.maxSyncImageBytes {
                        try? FileManager.default.copyItem(at: source, to: target)
                    }
                    toExport[index].imageFileName = syncedName
                }
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                encoder.outputFormatting = [.sortedKeys]
                let snapshot = SyncSnapshot(deviceID: deviceID, deviceName: self.deviceName, updatedAt: Date(),
                                            items: Array(toExport), tombstones: Array(tombstones))
                let data = try encoder.encode(snapshot)
                try data.write(to: root.appendingPathComponent("devices/\(deviceID).json"), options: .atomic)
            }.value

            // 5. 收件箱
            let imported = importInbox()

            lastSync = Date()
            deviceCount = remote.devices + 1
            if imported > 0 { inboxImported += imported }
            status = .idle
            Log.sync.info("iCloud 同步完成：远端 \(remote.devices) 台设备，\(remote.items.count) 条；收件箱导入 \(imported) 条")
        } catch {
            status = .failed(error.localizedDescription)
            Log.sync.error("iCloud 同步失败: \(error.localizedDescription, privacy: .public)")
        }
    }

    private struct RemoteState: Sendable {
        var items: [ClipItem]
        var tombstones: Set<String>
        var devices: Int
    }

    // MARK: - 收件箱

    /// 扫描 inbox/，把文件导入历史后移入 done/。返回导入条数。
    @discardableResult
    public func importInbox() -> Int {
        let inbox = inboxDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        var imported = 0
        for file in files {
            let isDirectory = (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDirectory || file.pathExtension.lowercased() == "json" { continue }
            guard let payload = payload(for: file) else { continue }
            guard let items = try? factory.makeItems(from: payload, sourceBundleID: nil, sourceName: "iCloud 收件箱"),
                  !items.isEmpty else { continue }
            for item in items.reversed() { repository.add(item) }
            imported += items.count
            let done = inbox.appendingPathComponent("done", isDirectory: true)
            try? FileManager.default.createDirectory(at: done, withIntermediateDirectories: true)
            var target = done.appendingPathComponent(file.lastPathComponent)
            if FileManager.default.fileExists(atPath: target.path) {
                target = done.appendingPathComponent("\(Int(Date().timeIntervalSince1970))-\(file.lastPathComponent)")
            }
            try? FileManager.default.moveItem(at: file, to: target)
        }
        return imported
    }

    private func payload(for file: URL) -> ClipPayload? {
        let ext = file.pathExtension.lowercased()
        guard let data = try? Data(contentsOf: file) else { return nil }
        switch ext {
        case "txt", "text", "md", "csv":
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return .text(text)
        case "rtf":
            let plain = NSAttributedString(rtf: data, documentAttributes: nil)?.string
            guard let plain, !plain.isEmpty else { return nil }
            return .rich(plain: plain, rtf: data, html: nil)
        case "html", "htm":
            let plain = NSAttributedString(html: data, documentAttributes: nil)?.string
            guard let plain, !plain.isEmpty else { return nil }
            return .rich(plain: plain, rtf: nil, html: data)
        case "png":
            let rep = NSBitmapImageRep(data: data)
            return .image(data: data, width: rep?.pixelsWide ?? 0, height: rep?.pixelsHigh ?? 0)
        case "jpg", "jpeg", "gif", "heic", "bmp", "tiff":
            guard let image = NSImage(data: data), let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { return nil }
            return .image(data: png, width: rep.pixelsWide, height: rep.pixelsHigh)
        case "pdf":
            return .pdf(data: data, pageCount: PDFDocument(data: data)?.pageCount)
        default:
            return nil
        }
    }
}

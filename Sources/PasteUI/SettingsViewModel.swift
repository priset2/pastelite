import AppKit
import ApplicationServices
import Combine
import UniformTypeIdentifiers
import Carbon
import PasteCore
import PasteInfra

/// 设置窗口状态
@MainActor
public final class SettingsViewModel: ObservableObject {
    public enum RecordingTarget { case panel, ai }
    @Published public var recordingTarget: RecordingTarget?
    public var isRecording: Bool { recordingTarget != nil }
    @Published public var errorMessage: String?
    @Published public var accessibilityGranted = AccessibilityPermission.isGranted
    private var activationObserver: NSObjectProtocol?

    public let settings: AppSettings
    public let repository: HistoryRepository
    public let registry: ModuleRegistry
    public let sync: ICloudSyncService?
    public let ai: AIChatViewModel?
    public let ruleStore: RuleStore?
    public let categoryStore: CategoryStore?
    /// 规则编辑时选择分类
    @Published public var categories: [ClipCategory] = []

    private var monitor: Any?

    public init(settings: AppSettings, repository: HistoryRepository, registry: ModuleRegistry,
                sync: ICloudSyncService? = nil, ai: AIChatViewModel? = nil,
                ruleStore: RuleStore? = nil, categoryStore: CategoryStore? = nil) {
        self.settings = settings
        self.repository = repository
        self.registry = registry
        self.sync = sync
        self.ai = ai
        self.ruleStore = ruleStore
        self.categoryStore = categoryStore
        self.categories = categoryStore?.load() ?? []
        observeActivation()
    }

    // MARK: - 分类（规则里要用）

    /// 分类增删后通知面板刷新筛选条
    public var onCategoriesChanged: (() -> Void)?

    public func reloadCategories() {
        categories = categoryStore?.load() ?? []
    }

    @discardableResult
    public func createCategory(named rawName: String) -> ClipCategory? {
        guard let categoryStore else { return nil }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let existing = categories.first(where: { $0.name == name }) { return existing }
        let category = ClipCategory(name: name, colorHex: ClipCategory.colorHex(for: categories.count))
        categories.append(category)
        categoryStore.save(categories)
        onCategoriesChanged?()
        return category
    }

    // MARK: - 备份

    /// 导出历史、板块、规则与附件为一个 zip 包
    public func exportBackup() {
        let panel = NSSavePanel()
        panel.title = "导出 PasteLite 备份"
        panel.nameFieldStringValue = "PasteLite-\(Self.backupDateString()).zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try BackupService.export(
                to: url,
                items: repository.items,
                categories: categories,
                rules: ruleStore?.rules ?? [],
                imagesDirectory: AppPaths.images
            )
            errorMessage = nil
            showInfo("已导出 \(repository.items.count) 张卡片")
        } catch {
            errorMessage = "导出失败：\(error.localizedDescription)"
        }
    }

    /// 导入备份并合并到当前历史；重复指纹跳过，附件按文件名补齐
    public func importBackup() {
        let panel = NSOpenPanel()
        panel.title = "导入 PasteLite 备份"
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let package = try BackupService.unpack(url)
            defer { package.cleanup() }
            let existing = Set(repository.items.map(\.fingerprint))
            let imageSource = package.directory.appendingPathComponent("Images", isDirectory: true)
            var imported = 0
            for item in package.items where !existing.contains(item.fingerprint) {
                for name in [item.imageFileName, item.pdfFileName].compactMap({ $0 }) {
                    let source = imageSource.appendingPathComponent(name)
                    let target = AppPaths.images.appendingPathComponent(name)
                    if FileManager.default.fileExists(atPath: source.path),
                       !FileManager.default.fileExists(atPath: target.path) {
                        try? FileManager.default.copyItem(at: source, to: target)
                    }
                }
                repository.add(item)
                imported += 1
            }
            if let categoryStore {
                var merged = categories
                for category in package.categories where !merged.contains(where: { $0.id == category.id || $0.name == category.name }) {
                    merged.append(category)
                }
                if merged.count != categories.count {
                    categories = merged
                    categoryStore.save(merged)
                    onCategoriesChanged?()
                }
            }
            if let ruleStore {
                let ids = Set(ruleStore.rules.map(\.id))
                for rule in package.rules where !ids.contains(rule.id) { ruleStore.add(rule) }
            }
            showInfo("已导入 \(imported) 张卡片")
        } catch {
            errorMessage = "导入失败：\(error.localizedDescription)"
        }
    }

    private func showInfo(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private static func backupDateString() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    // MARK: - Agent 接口

    /// 重新生成 token 后需要重启服务，由 AppContainer 注入
    public var onAgentTokenRegenerated: (() -> Void)?

    public var agentToken: String {
        AgentTokenStore.currentToken() ?? AgentTokenStore.loadOrCreate()
    }

    public var agentEndpoint: String {
        "http://127.0.0.1:\(settings.agentAPIPort)/v1"
    }

    public func regenerateAgentToken() {
        _ = AgentTokenStore.regenerate()
        onAgentTokenRegenerated?()
        objectWillChange.send()
    }

    public func copyAgentToken() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(agentToken, forType: .string)
    }

    public var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return short.flatMap { $0.isEmpty ? nil : $0 } ?? "开发版"
    }

    // MARK: - 快捷键录制

    public func startRecording(target: RecordingTarget = .panel) {
        stopRecording()
        recordingTarget = target
        errorMessage = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let target = self.recordingTarget else { return event }
            if event.keyCode == kVK_Escape {
                self.stopRecording()
                return nil
            }
            var modifiers: UInt32 = 0
            let flags = event.modifierFlags
            if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
            if flags.contains(.option) { modifiers |= UInt32(optionKey) }
            if flags.contains(.control) { modifiers |= UInt32(controlKey) }
            if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
            let hotkey = Hotkey(keyCode: UInt32(event.keyCode), modifiers: modifiers)
            guard hotkey.isValid else {
                self.errorMessage = "请至少搭配 ⌘ / ⌥ / ⌃ 中的一个修饰键"
                return nil
            }
            switch target {
            case .panel: self.settings.hotkey = hotkey
            case .ai: self.settings.aiHotkey = hotkey
            }
            self.stopRecording()
            return nil
        }
    }

    public func stopRecording() {
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
        recordingTarget = nil
    }

    // MARK: - 权限

    public func refreshAccessibility() {
        let granted = AccessibilityPermission.isGranted
        Log.app.info("辅助功能当前状态：\(granted, privacy: .public)")
        if granted != accessibilityGranted { accessibilityGranted = granted }
    }

    public func openAccessibilitySettings() {
        AccessibilityPermission.openSettings()
    }

    /// 清掉旧记录 → 用当前二进制重新登记 → 多次复查（用户勾选后无需重启应用）
    public func reauthorizeAccessibility() {
        _ = AccessibilityPermission.requestPrompt()
        AccessibilityPermission.openSettings()
        Task { @MainActor [weak self] in
            for delay in [0.8, 1.8, 3.5] {
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                self?.refreshAccessibility()
            }
        }
    }

    /// 从系统设置切回应用时自动刷新，不用手动点「重新检查」
    private func observeActivation() {
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAccessibility() }
        }
    }

    // MARK: - 排除应用

    public var sortedExcludedApps: [(id: String, name: String)] {
        settings.excludedApps
            .map { (id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func addExcludedApp() {
        let panel = NSOpenPanel()
        panel.title = "选择要排除的应用"
        panel.prompt = "排除"
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { continue }
            let name = (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
                ?? (bundle.infoDictionary?["CFBundleName"] as? String)
                ?? url.deletingPathExtension().lastPathComponent
            settings.excludedApps[id] = name
        }
    }

    public func removeExcludedApp(_ id: String) {
        settings.excludedApps.removeValue(forKey: id)
    }

    public var moduleSummaries: [(name: String, count: Int)] {
        registry.modules.values
            .map { (name: $0.displayName, count: $0.definitions.count) }
            .sorted { $0.name < $1.name }
    }
}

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
    /// 剪贴板记录是否处于暂停状态（由 AppContainer 跟着监听器同步）
    @Published public var recordingPaused = false
    private var activationObserver: NSObjectProtocol?

    public let settings: AppSettings
    public let repository: HistoryRepository
    public let registry: ModuleRegistry
    public let sync: ICloudSyncService?
    public let ai: AIChatViewModel?
    public let ruleStore: RuleStore?
    public let categoryStore: CategoryStore?
    /// 用来把 token 之类不该进历史的文本写进剪贴板
    public let pasteService: PasteService?
    /// 规则编辑时选择分类
    @Published public var categories: [ClipCategory] = []

    private var monitor: Any?

    public init(settings: AppSettings, repository: HistoryRepository, registry: ModuleRegistry,
                sync: ICloudSyncService? = nil, ai: AIChatViewModel? = nil,
                ruleStore: RuleStore? = nil, categoryStore: CategoryStore? = nil,
                pasteService: PasteService? = nil) {
        self.settings = settings
        self.repository = repository
        self.registry = registry
        self.sync = sync
        self.ai = ai
        self.ruleStore = ruleStore
        self.categoryStore = categoryStore
        self.pasteService = pasteService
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

    // MARK: - 剪贴板记录开关

    /// 暂停 / 恢复记录，由 AppContainer 接到监听器上
    public var onSetRecording: ((Bool) -> Void)?

    public func setRecording(paused: Bool) {
        recordingPaused = paused
        onSetRecording?(paused)
    }

    // MARK: - 备份

    /// 正在打包 / 解包（附件多的时候要一会儿），界面上转个圈
    @Published public private(set) var isWorking = false

    /// 导出历史、板块、规则与附件为一个 zip 包。
    /// 历史里有 Secret 卡片时先问清楚：用口令加密后放进备份，还是不含 Secret。
    /// 不能默认把 Secret 明文写进备份——备份文件会被拷到网盘、发给别人。
    public func exportBackup() {
        let panel = NSSavePanel()
        panel.title = "导出 PasteLite 备份"
        panel.nameFieldStringValue = "PasteLite-\(Self.backupDateString()).zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let secretCount = repository.items.filter(\.secret).count
        let policy: BackupService.SecretPolicy
        let excludesSecrets: Bool
        if secretCount == 0 {
            policy = .exclude
            excludesSecrets = true
        } else {
            switch Self.askSecretPolicy(count: secretCount) {
            case .encrypt:
                guard let passphrase = Self.askPassphrase() else { return }
                policy = .encrypt(passphrase: passphrase)
                excludesSecrets = false
            case .exclude:
                policy = .exclude
                excludesSecrets = true
            case .cancel:
                return
            }
        }

        let items = repository.items
        let categories = categories
        let rules = ruleStore?.rules ?? []
        let images = AppPaths.images
        runInBackground("导出") {
            try BackupService.export(to: url, items: items, categories: categories, rules: rules,
                                     imagesDirectory: images, secrets: policy)
            let exported = excludesSecrets ? items.count - secretCount : items.count
            var message = "已导出 \(exported) 张卡片"
            if secretCount > 0 {
                message += excludesSecrets ? "（不含 \(secretCount) 张 Secret 卡片）" : "（Secret 卡片已用口令加密）"
            }
            return message
        }
    }

    /// 导入备份并合并到当前历史；内容相同的卡片跳过，附件按文件名补齐。
    /// 包里的 Secret 卡片如果是加密的，要输入导出时设置的口令；也可以选择只导入普通卡片。
    public func importBackup() {
        let panel = NSOpenPanel()
        panel.title = "导入 PasteLite 备份"
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        isWorking = true
        Task { [weak self] in
            // 解包（ditto）在后台
            let unpacked: Result<BackupPackage, Error> = await Task.detached(priority: .userInitiated) {
                do { return .success(try BackupService.unpack(url)) } catch { return .failure(error) }
            }.value
            guard let self else { return }
            let package: BackupPackage
            switch unpacked {
            case .success(let value):
                package = value
            case .failure(let error):
                self.isWorking = false
                self.errorMessage = "导入失败：\(error.localizedDescription)"
                return
            }
            let resolved: (items: [ClipItem], skippedSecrets: Int)?
            if package.sealedSecretCount > 0 {
                resolved = self.resolveImport(package)
            } else {
                // 旧版本导出的明文 Secret 照常按 Secret 导入，落盘时会重新加密
                resolved = try? package.importableItems(passphrase: nil)
            }
            guard let resolved else {
                package.cleanup()
                self.isWorking = false
                return
            }
            self.merge(resolved.items, from: package, skippedSecrets: resolved.skippedSecrets)
            package.cleanup()
            self.isWorking = false
        }
    }

    private func merge(_ packageItems: [ClipItem], from package: BackupPackage, skippedSecrets: Int) {
        let existing = Set(repository.items.map(\.fingerprint))
        let imageSource = package.directory.appendingPathComponent("Images", isDirectory: true)
        var imported = 0
        for item in packageItems where !existing.contains(item.fingerprint) {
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
        errorMessage = nil
        var message = "已导入 \(imported) 张卡片"
        if skippedSecrets > 0 {
            message += "；另有 \(skippedSecrets) 张加密的 Secret 卡片未导入"
        }
        showInfo(message)
    }

    /// 包里有加密的 Secret 时问用户怎么办。口令不对就重新问，直到对了、放弃解密或取消
    private func resolveImport(_ package: BackupPackage) -> (items: [ClipItem], skippedSecrets: Int)? {
        let sealed = package.sealedSecretCount
        while true {
            switch Self.askImportPassphrase(sealed: sealed) {
            case .cancel:
                return nil
            case .retry:
                Self.showPlainInfo("请输入导出时设置的口令，或选择「仅导入普通卡片」。")
            case .skip:
                return try? package.importableItems(passphrase: nil)
            case .decrypt(let passphrase):
                do {
                    return try package.importableItems(passphrase: passphrase)
                } catch {
                    // 口令不对：整包报错，不会悄悄丢卡片。让用户重试
                    Self.showPlainInfo("口令不正确，无法解开备份里的 Secret 卡片。")
                }
            }
        }
    }

    /// 把耗时操作挪到后台；主线程只负责转圈、报错和最后的结果提示
    private func runInBackground(_ operation: String, work: @escaping @Sendable () throws -> String) {
        isWorking = true
        Task { [weak self] in
            do {
                let message = try await Task.detached(priority: .userInitiated) { try work() }.value
                guard let self else { return }
                self.isWorking = false
                self.errorMessage = nil
                self.showInfo(message)
            } catch {
                guard let self else { return }
                self.isWorking = false
                self.errorMessage = "\(operation)失败：\(error.localizedDescription)"
            }
        }
    }

    private func showInfo(_ message: String) {
        Self.showPlainInfo(message)
    }

    private static func showPlainInfo(_ message: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "好")
        alert.runModal()
    }

    private enum SecretPolicyChoice { case encrypt, exclude, cancel }

    private static func askSecretPolicy(count: Int) -> SecretPolicyChoice {
        let alert = NSAlert()
        alert.messageText = "历史里有 \(count) 张 Secret 卡片"
        alert.informativeText = "Secret 卡片的正文平时只存在内存里。放进备份有两种方式：用一个口令加密（导入时需要同一个口令），或者不放进备份。"
        alert.addButton(withTitle: "用口令加密")
        alert.addButton(withTitle: "不含 Secret")
        alert.addButton(withTitle: "取消")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .encrypt
        case .alertSecondButtonReturn: return .exclude
        default: return .cancel
        }
    }

    /// 输入两遍口令。少于最少位数或两次不一致时重问；取消返回 nil
    private static func askPassphrase() -> String? {
        let alert = NSAlert()
        alert.messageText = "设置备份口令"
        alert.informativeText = "至少 \(BackupCipher.minPassphraseLength) 位。口令不会被保存，忘了就再也解不开备份里的 Secret 卡片。"
        alert.addButton(withTitle: "导出")
        alert.addButton(withTitle: "取消")

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 84))
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 50, width: 260, height: 24))
        field.placeholderString = "口令"
        let confirm = NSSecureTextField(frame: NSRect(x: 0, y: 12, width: 260, height: 24))
        confirm.placeholderString = "再输入一次"
        container.addSubview(field)
        container.addSubview(confirm)
        alert.accessoryView = container
        alert.window.initialFirstResponder = field

        while true {
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            if field.stringValue.count < BackupCipher.minPassphraseLength {
                showPlainInfo("口令至少 \(BackupCipher.minPassphraseLength) 位")
                continue
            }
            if field.stringValue != confirm.stringValue {
                showPlainInfo("两次输入的口令不一致")
                continue
            }
            return field.stringValue
        }
    }

    private enum ImportChoice { case decrypt(String), skip, retry, cancel }

    private static func askImportPassphrase(sealed: Int) -> ImportChoice {
        let alert = NSAlert()
        alert.messageText = "备份里有 \(sealed) 张加密的 Secret 卡片"
        alert.informativeText = "输入导出时设置的口令可以一并导入；也可以只导入普通卡片。"
        alert.addButton(withTitle: "解密并导入")
        alert.addButton(withTitle: "仅导入普通卡片")
        alert.addButton(withTitle: "取消")

        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "备份口令"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        switch alert.runModal() {
        case .alertFirstButtonReturn:
            // 没填口令就点了「解密」：提示后重新问
            return field.stringValue.isEmpty ? .retry : .decrypt(field.stringValue)
        case .alertSecondButtonReturn:
            return .skip
        default:
            return .cancel
        }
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
        // 以前这里直接写 NSPasteboard.general：PasteLite 自己的监听器会把 token 当成一张卡片记进历史，
        // 再随 iCloud 同步出去。现在声明成「保密、瞬态」的内容，监听器会跳过这次变化。
        if let pasteService {
            pasteService.writeSensitiveText(agentToken)
            return
        }
        let board = NSPasteboard.general
        board.clearContents()
        board.declareTypes([.string,
                            .init("org.nspasteboard.ConcealedType"),
                            .init("org.nspasteboard.TransientType")], owner: nil)
        board.setString(agentToken, forType: .string)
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

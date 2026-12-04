import AppKit
import ApplicationServices
import Combine
import SwiftUI
import PasteCore
import PasteInfra

/// 主界面状态
@MainActor
public final class HomeViewModel: ObservableObject {
    @Published public var accessibilityGranted = AccessibilityPermission.isGranted
    private var activationObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()

    public let settings: AppSettings
    public let repository: HistoryRepository
    public let registry: ModuleRegistry
    public let sync: ICloudSyncService?

    public var openPanel: (() -> Void)?
    public var openSettings: (() -> Void)?
    public var openStats: (() -> Void)?

    public init(settings: AppSettings, repository: HistoryRepository, registry: ModuleRegistry,
                sync: ICloudSyncService? = nil) {
        self.settings = settings
        self.repository = repository
        self.registry = registry
        self.sync = sync
        repository.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refreshAccessibility() }
        }
    }

    public var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return short.flatMap { $0.isEmpty ? nil : $0 } ?? "开发版"
    }

    /// 最近的几张卡片（用于概览）
    /// 首页用的轻量统计（14 天窗口）
    public var stats: UsageStats {
        let categories = Dictionary(uniqueKeysWithValues: categoryStoreNames.map { ($0.id, $0.name) })
        let titles = Dictionary(uniqueKeysWithValues: registry.definitions.map { ($0.id, $0.title) })
        return UsageStats.compute(items: repository.items,
                                  actionCards: repository.actionCards,
                                  categoryNames: categories,
                                  actionTitles: titles,
                                  dayWindow: 14)
    }

    private var categoryStoreNames: [ClipCategory] {
        (try? JSONFileStore<ClipCategory>(fileURL: AppPaths.applicationSupport.appendingPathComponent("categories.json")).load()) ?? []
    }

    public var recentEntries: [CardEntry] {
        repository.items.prefix(6).map { CardEntry.clip($0) }
    }

    public var moduleList: [(name: String, definitions: [ActionDefinition])] {
        registry.modules.values
            .map { (name: $0.displayName, definitions: $0.definitions) }
            .sorted { $0.name < $1.name }
    }

    public func refreshAccessibility() {
        let granted = AccessibilityPermission.isGranted
        if granted != accessibilityGranted { accessibilityGranted = granted }
    }
    public func openAccessibilitySettings() { AccessibilityPermission.openSettings() }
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
    public func clearHistory() {
        withAnimation(Motion.spring) { repository.removeAll() }
    }
    public func remove(_ entry: CardEntry) {
        if case .clip(let item) = entry { repository.remove(item) }
    }
}

/// 主界面：一屏看清状态，直达面板 / 历史 / 模块 / 权限 / 设置
public struct HomeView: View {
    @ObservedObject var viewModel: HomeViewModel
    @ObservedObject private var settings: AppSettings
    @ObservedObject private var repository: HistoryRepository
    @State private var showClearConfirmation = false

    public init(viewModel: HomeViewModel) {
        self.viewModel = viewModel
        self.settings = viewModel.settings
        self.repository = viewModel.repository
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(spacing: 16) {
                    panelSection
                    statsSection
                    historySection
                    moduleSection
                    permissionSection
                }
                .padding(20)
            }
            Divider()
            footer
        }
        .frame(width: 680, height: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .confirmationDialog("确定清空全部历史记录？", isPresented: $showClearConfirmation, titleVisibility: .visible) {
            Button("清空", role: .destructive) { viewModel.clearHistory() }
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text("PasteLite").font(.system(size: 24, weight: .bold))
                Text("一切皆卡片 · 复制即记录，搜索即达，粘贴即执行")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button { viewModel.openStats?() } label: {
                Label("统计", systemImage: "chart.bar.xaxis")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            VStack(alignment: .trailing, spacing: 6) {
                if let sync = viewModel.sync { SyncChip(sync: sync) }
                statusChip(ok: viewModel.accessibilityGranted,
                           okText: "辅助功能已授权", badText: "辅助功能未授权")
                statusChip(ok: settings.launchAtLogin,
                           okText: "开机自动启动", badText: "未设为开机启动")
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 18)
    }

    private func statusChip(ok: Bool, okText: String, badText: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? .green : .orange)
            Text(ok ? okText : badText)
                .font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .contentTransition(.opacity)
    }

    // MARK: - 分区

    private var panelSection: some View {
        SectionCard(title: "面板", symbol: "rectangle.bottomthird.inset.filled") {
            HStack(spacing: 12) {
                Text("呼出快捷键").foregroundStyle(.secondary)
                KeyCap(viewModel.settings.hotkey.displayString)
                Spacer()
                Button { viewModel.openSettings?() } label: { Text("更改") }
                Button { viewModel.openPanel?() } label: {
                    Label("打开面板", systemImage: "keyboard")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("v", modifiers: [.command, .shift])
            }
        }
    }

    private var statsSection: some View {
        SectionCard(title: "统计", symbol: "chart.bar.fill") {
            let stats = viewModel.stats
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 22) {
                    stat(number: "\(stats.total)", label: "累计复制")
                    stat(number: "\(stats.today)", label: "今日")
                    stat(number: "\(stats.last7Days)", label: "近 7 天")
                    stat(number: "\(stats.actionCount)", label: "动作执行")
                    Spacer()
                    Button("查看详细统计…") { viewModel.openStats?() }
                }
                if stats.total > 0 {
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(stats.days.suffix(14)) { bucket in
                            let peak = max(stats.peakDayCount, 1)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Color.accentColor.opacity(bucket.count > 0 ? 0.85 : 0.15))
                                .frame(height: max(3, CGFloat(bucket.count) / CGFloat(peak) * 34))
                                .help("\(bucket.count) 条")
                        }
                        Spacer()
                        Text("最近 14 天")
                            .font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    .frame(height: 40, alignment: .bottom)
                }
            }
        }
    }

    private var historySection: some View {
        SectionCard(title: "历史记录", symbol: "clock.arrow.circlepath") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 18) {
                    stat(number: "\(repository.items.count)", label: "内容卡片")
                    stat(number: "\(repository.actionCards.count)", label: "动作卡片")
                    stat(number: "\(settings.historyLimit)", label: "保留上限")
                    Spacer()
                    Button("清空历史…", role: .destructive) { showClearConfirmation = true }
                        .disabled(repository.items.isEmpty && repository.actionCards.isEmpty)
                }
                if viewModel.recentEntries.isEmpty {
                    Text("还没有记录。复制任意内容，它就会出现在这里。")
                        .font(.system(size: 13)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 6)
                } else {
                    VStack(spacing: 0) {
                        ForEach(viewModel.recentEntries) { entry in
                            RecentRow(entry: entry) { viewModel.remove(entry) }
                            if entry.id != viewModel.recentEntries.last?.id { Divider() }
                        }
                    }
                    .animation(Motion.spring, value: viewModel.recentEntries.map(\.id))
                }
            }
        }
    }

    private var moduleSection: some View {
        SectionCard(title: "功能模块", symbol: "puzzlepiece.extension") {
            VStack(alignment: .leading, spacing: 12) {
                Text("模块提供「动作卡片」：在面板里搜索名称即可找到，回车即执行。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                ForEach(viewModel.moduleList, id: \.name) { module in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .foregroundStyle(Palette.action)
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(module.name).font(.system(size: 14, weight: .medium))
                            HStack(spacing: 6) {
                                ForEach(module.definitions) { def in
                                    HStack(spacing: 4) {
                                        Image(systemName: def.symbol).font(.system(size: 11))
                                        Text(def.title).font(.system(size: 12))
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Capsule().fill(Palette.action.opacity(0.12)))
                                    .foregroundStyle(Palette.action)
                                }
                            }
                        }
                        Spacer()
                        Text("\(module.definitions.count) 个动作")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var permissionSection: some View {
        SectionCard(title: "权限", symbol: "lock.shield") {
            HStack(spacing: 12) {
                Image(systemName: viewModel.accessibilityGranted ? "checkmark.shield.fill" : "shield.slash")
                    .foregroundStyle(viewModel.accessibilityGranted ? .green : .orange)
                    .font(.system(size: 20))
                VStack(alignment: .leading, spacing: 2) {
                    Text("辅助功能").font(.system(size: 14, weight: .medium))
                    Text("用于把卡片粘贴到其它应用。剪贴板记录与动作执行不需要该权限。")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("重新检查") { viewModel.refreshAccessibility() }
                if !viewModel.accessibilityGranted {
                    Button("打开系统设置") { viewModel.openAccessibilitySettings() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            Text("版本 \(viewModel.appVersion)")
                .font(.system(size: 12)).foregroundStyle(.tertiary)
            Spacer()
            Button { viewModel.openSettings?() } label: { Label("详细设置…", systemImage: "gearshape") }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
    }

    private func stat(number: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(number).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 同步

private struct SyncChip: View {
    @ObservedObject var sync: ICloudSyncService

    var body: some View {
        let ok = sync.isEnabled && sync.status != .failed("")
        HStack(spacing: 5) {
            Image(systemName: ok ? "icloud.fill" : "icloud.slash")
                .foregroundStyle(ok ? Color.accentColor : .secondary)
            Text(ok ? "iCloud 同步 · \(sync.status.label)" : (sync.isAvailable ? "iCloud 同步已关闭" : "iCloud 云盘不可用"))
                .font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
    }
}

private struct SyncSection: View {
    @ObservedObject var sync: ICloudSyncService
    @ObservedObject private var settings: AppSettings
    let openSettings: () -> Void

    init(sync: ICloudSyncService, openSettings: @escaping () -> Void) {
        self.sync = sync
        self.openSettings = openSettings
        self.settings = sync.settings
    }

    private var titleText: String {
        guard sync.isEnabled else { return sync.isAvailable ? "iCloud 同步已关闭" : "iCloud 云盘不可用" }
        let prefix = sync.status == .syncing ? "同步中" : "同步已开启"
        return prefix + "：" + sync.status.label
    }

    var body: some View {
        SectionCard(title: "iCloud 同步与跨设备", symbol: "icloud") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: sync.isEnabled ? "icloud.fill" : "icloud.slash")
                        .font(.system(size: 20))
                        .foregroundStyle(sync.isEnabled ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(titleText)
                            .font(.system(size: 14, weight: .medium))
                        Text("上次同步 \(sync.lastSync.map { RelativeTime.string(from: $0, now: Date()) } ?? "尚未同步") · 其它设备 \(max(sync.deviceCount - 1, 0)) 台 · 收件箱已导入 \(sync.inboxImported) 条")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("立即同步") { sync.syncNow() }.disabled(!sync.isEnabled)
                    Button("设置") { openSettings() }
                }
                HStack(spacing: 18) {
                    StatView(number: sync.repository.items.filter { $0.kind.isSyncable }.count, label: "可同步卡片")
                    StatView(number: sync.repository.items.filter { !$0.kind.isSyncable }.count, label: "仅本机（文件）")
                    Spacer()
                }
                Text("iPhone → Mac：在「快捷指令」里把文本「存储文件」到 iCloud 云盘 PasteLite/inbox，一分钟后自动出现在历史中。通用剪贴板内容在 Mac 粘贴一次后自动记录。")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - 组件

private struct StatView: View {
    let number: Int
    let label: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(number)").font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                .contentTransition(.numericText())
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }
}

private struct SectionCard<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

private struct KeyCap: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, ch in
                Text(String(ch))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .frame(minWidth: 22)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.08)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.primary.opacity(0.1)))
            }
        }
    }
}

private struct RecentRow: View {
    let entry: CardEntry
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(entry.isAction ? Palette.action : Palette.color(for: kind))
                .frame(width: 8, height: 8)
            Text(entry.headline)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .leading)
            Text(entry.body.replacingOccurrences(of: "\n", with: " "))
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Text(entry.subtitle)
                .font(.system(size: 11)).foregroundStyle(.tertiary)
            Button(role: .destructive) { onDelete() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .opacity(0.6)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private var kind: ClipKind {
        if case .clip(let item) = entry { return item.kind }
        return .text
    }
}

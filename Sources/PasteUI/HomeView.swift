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
    /// 首页用的轻量统计（14 天窗口）。历史变化后重新计算，平时直接读缓存——
    /// 以前是每次重绘都算一遍，还要从磁盘读一次 categories.json
    @Published public private(set) var stats: UsageStats
    /// 剪贴板记录是否处于暂停状态
    @Published public private(set) var isRecordingPaused = false
    private var activationObserver: NSObjectProtocol?
    private var cancellables = Set<AnyCancellable>()
    private var categoryNames: [String: String] = [:]
    private let actionTitles: [String: String]

    public let settings: AppSettings
    public let repository: HistoryRepository
    public let registry: ModuleRegistry
    public let sync: ICloudSyncService?
    private let categoryStore: CategoryStore?
    private let watcher: ClipboardWatcher?

    public var openPanel: (() -> Void)?
    public var openSettings: (() -> Void)?
    public var openStats: (() -> Void)?

    public init(settings: AppSettings, repository: HistoryRepository, registry: ModuleRegistry,
                sync: ICloudSyncService? = nil, categoryStore: CategoryStore? = nil,
                watcher: ClipboardWatcher? = nil) {
        self.settings = settings
        self.repository = repository
        self.registry = registry
        self.sync = sync
        self.categoryStore = categoryStore
        self.watcher = watcher
        actionTitles = Dictionary(uniqueKeysWithValues: registry.definitions.map { ($0.id, $0.title) })
        categoryNames = Dictionary(uniqueKeysWithValues: (categoryStore?.load() ?? []).map { ($0.id, $0.name) })
        stats = UsageStats.compute(items: repository.items, actionCards: repository.actionCards,
                                   categoryNames: categoryNames, actionTitles: actionTitles, dayWindow: 14)
        repository.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // $items 在 willSet 发值，但发出来的已经是新数组；挪到下一轮主线程再读仓库更稳妥
        repository.$items
            .combineLatest(repository.$actionCards)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] items, cards in
                guard let self else { return }
                let next = UsageStats.compute(items: items, actionCards: cards,
                                              categoryNames: self.categoryNames,
                                              actionTitles: self.actionTitles, dayWindow: 14)
                if next != self.stats { self.stats = next }
            }
            .store(in: &cancellables)
        if let watcher {
            isRecordingPaused = watcher.isPaused
            watcher.$isPaused
                .receive(on: DispatchQueue.main)
                .sink { [weak self] paused in
                    if paused != self?.isRecordingPaused { self?.isRecordingPaused = paused }
                }
                .store(in: &cancellables)
        }
        activationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshAccessibility()
                // 板块可能在面板里改过：主窗口只在应用活跃时可见，切回来时重读一次就够
                self?.reloadCategories()
            }
        }
    }

    public var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return short.flatMap { $0.isEmpty ? nil : $0 } ?? "开发版"
    }

    /// 最近的几张卡片（用于概览）
    public var recentEntries: [CardEntry] {
        repository.items.prefix(6).map { CardEntry.clip($0) }
    }

    public var moduleList: [(name: String, definitions: [ActionDefinition])] {
        registry.modules.values
            .map { (name: $0.displayName, definitions: $0.definitions) }
            .sorted { $0.name < $1.name }
    }

    public var canToggleRecording: Bool { watcher != nil }

    /// 暂停 / 恢复剪贴板记录。暂停只到退出应用为止，重启后恢复记录
    public func setRecording(paused: Bool) {
        watcher?.isPaused = paused
    }

    private func reloadCategories() {
        categoryNames = Dictionary(uniqueKeysWithValues: (categoryStore?.load() ?? []).map { ($0.id, $0.name) })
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
                if viewModel.isRecordingPaused {
                    statusChip(ok: false, okText: "正在记录", badText: "已暂停记录")
                }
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
                Toggle("记录剪贴板", isOn: Binding(
                    get: { !viewModel.isRecordingPaused },
                    set: { viewModel.setRecording(paused: !$0) }
                ))
                .disabled(!viewModel.canToggleRecording)
                .help(viewModel.isRecordingPaused ? "已暂停：新复制的内容不会进入历史" : "新复制的内容会进入历史")
                Button { viewModel.openSettings?() } label: { Text("更改") }
                Button { viewModel.openPanel?() } label: {
                    Label("打开面板", systemImage: "keyboard")
                }
                .buttonStyle(.borderedProminent)
                // 跟随用户设置的呼出快捷键；按键不是单个字符时退回默认的 ⇧⌘V
                .keyboardShortcut(viewModel.settings.hotkey.swiftUIShortcut
                                  ?? KeyboardShortcut("v", modifiers: [.command, .shift]))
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
                    Text("暂无记录")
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

// MARK: - 组件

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
            // Secret 卡片在这里显示的是遮罩，不是明文
            Text(entry.displayBody.replacingOccurrences(of: "\n", with: " "))
                .font(.system(size: 13))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
            Text(entry.subtitle)
                .font(.system(size: 11)).foregroundStyle(.tertiary)
            Button(role: .destructive) { onDelete() } label: {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
            }
            .buttonStyle(PressFeedbackButtonStyle())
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

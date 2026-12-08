import AppKit
import Combine
import SwiftUI
import PasteCore
import PasteInfra

/// 统计窗口的状态：把仓库数据折算成 `UsageStats`，并维护时间范围。
@MainActor
public final class StatsViewModel: ObservableObject {
    public enum Range: Int, CaseIterable, Identifiable {
        case week = 7
        case fortnight = 14
        case month = 30

        public var id: Int { rawValue }
        public var title: String {
            switch self {
            case .week: return "7 天"
            case .fortnight: return "14 天"
            case .month: return "30 天"
            }
        }
    }

    @Published public var range: Range = .fortnight {
        didSet { if range != oldValue { recompute() } }
    }

    /// 当前范围下的统计。历史变化或切换范围时才重算——
    /// 以前每次重绘都要把整段历史折算一遍，还要从磁盘读一次 categories.json
    @Published public private(set) var stats: UsageStats
    /// 图片与 PDF 的磁盘占用（字节），跟着统计一起更新
    @Published public private(set) var mediaBytes: Int64 = 0

    public let repository: HistoryRepository
    private let actionTitles: [String: String]
    private var categoryNames: [String: String] = [:]
    private let categoryStore: CategoryStore
    private let imageDirectory: URL
    private var cancellables = Set<AnyCancellable>()

    public init(repository: HistoryRepository, registry: ModuleRegistry,
                categoryStore: CategoryStore, imageDirectory: URL) {
        self.repository = repository
        self.categoryStore = categoryStore
        self.imageDirectory = imageDirectory
        actionTitles = Dictionary(uniqueKeysWithValues: registry.definitions.map { ($0.id, $0.title) })
        categoryNames = Dictionary(uniqueKeysWithValues: categoryStore.load().map { ($0.id, $0.name) })
        // 此时 range 还没初始化，不能读它；默认范围就是 .fortnight
        stats = UsageStats.compute(items: repository.items, actionCards: repository.actionCards,
                                   categoryNames: categoryNames, actionTitles: actionTitles,
                                   dayWindow: Range.fortnight.rawValue)
        repository.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // $items 在 willSet 发值，但发出来的已经是新数组；挪到下一轮主线程再读仓库
        repository.$items
            .combineLatest(repository.$actionCards)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] items, cards in
                guard let self else { return }
                let next = UsageStats.compute(items: items, actionCards: cards,
                                              categoryNames: self.categoryNames,
                                              actionTitles: self.actionTitles, dayWindow: self.range.rawValue)
                if next != self.stats { self.stats = next }
                let bytes = Self.mediaBytes(in: self.imageDirectory)
                if bytes != self.mediaBytes { self.mediaBytes = bytes }
            }
            .store(in: &cancellables)
    }

    /// 打开统计窗口时调用：板块可能在别处改过，磁盘占用也重新量一次
    public func refresh() {
        categoryNames = Dictionary(uniqueKeysWithValues: categoryStore.load().map { ($0.id, $0.name) })
        recompute()
    }

    private func recompute() {
        stats = UsageStats.compute(items: repository.items, actionCards: repository.actionCards,
                                   categoryNames: categoryNames, actionTitles: actionTitles, dayWindow: range.rawValue)
        mediaBytes = Self.mediaBytes(in: imageDirectory)
    }

    private static func mediaBytes(in directory: URL) -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(Int64(0)) { total, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return total + Int64(size)
        }
    }
}

/// 统计面板：一眼看清「我都在复制什么、什么时候复制、哪些动作最常用」。
public struct StatsView: View {
    @ObservedObject var viewModel: StatsViewModel

    public init(viewModel: StatsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        let stats = viewModel.stats
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(stats)
                hero(stats)
                dailyChart(stats)
                HStack(alignment: .top, spacing: 16) {
                    kindCard(stats).frame(maxWidth: .infinity)
                    hourCard(stats).frame(maxWidth: .infinity)
                }
                HStack(alignment: .top, spacing: 16) {
                    listCard(title: "来源应用", symbol: "app.badge",
                             slices: Array(stats.sources.prefix(5)),
                             tint: .secondary)
                    .frame(maxWidth: .infinity)
                    listCard(title: "常用动作", symbol: "bolt.fill",
                             slices: Array(stats.actions.prefix(5)),
                             tint: Palette.action)
                    .frame(maxWidth: .infinity)
                }
                if !stats.categories.isEmpty {
                    listCard(title: "板块分布", symbol: "tag.fill",
                             slices: Array(stats.categories.prefix(6)),
                             tint: .accentColor)
                }
                footnote(stats)
            }
            .padding(20)
        }
        .frame(minWidth: 740, minHeight: 620)
        .background(
            LinearGradient(colors: [Color(nsColor: .windowBackgroundColor),
                                    Color(nsColor: .windowBackgroundColor).opacity(0.92)],
                           startPoint: .top, endPoint: .bottom)
        )
        .animation(Motion.spring, value: viewModel.range)
    }

    // MARK: - 头部

    private func header(_ stats: UsageStats) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 3) {
                Text("统计").font(.system(size: 22, weight: .bold))
                Text("共 \(stats.total) 张内容卡片 · \(stats.actionCount) 次动作执行")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .contentTransition(.numericText())
            }
            Spacer()
            Picker("范围", selection: $viewModel.range) {
                ForEach(StatsViewModel.Range.allCases) { range in
                    Text(range.title).tag(range)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
        }
    }

    // MARK: - 关键数字

    private func hero(_ stats: UsageStats) -> some View {
        HStack(spacing: 12) {
            metric("累计复制", value: stats.total, symbol: "square.on.square", tint: .accentColor)
            metric("今日", value: stats.today, symbol: "sun.max", tint: Color(red: 0.95, green: 0.62, blue: 0.2))
            metric("近 7 天", value: stats.last7Days, symbol: "calendar", tint: Color(red: 0.35, green: 0.62, blue: 0.95))
            metric("动作执行", value: stats.actionCount, symbol: "bolt", tint: Palette.action)
        }
    }

    private func metric(_ label: String, value: Int, symbol: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(label).font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(tint)
            Text("\(value)")
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(tint.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        )
    }

    // MARK: - 每日柱状图

    private func dailyChart(_ stats: UsageStats) -> some View {
        card(title: "每日复制", symbol: "chart.bar.fill", trailing: "峰值 \(stats.peakDayCount) 条") {
            let peak = max(stats.peakDayCount, 1)
            ZStack(alignment: .bottom) {
                // 背景网格：三档高度参考线，让空数据日也有空间感
                VStack(spacing: 0) {
                    ForEach(0..<3) { _ in
                        Rectangle().fill(Color.primary.opacity(0.05)).frame(height: 1)
                        Spacer()
                    }
                    Rectangle().fill(Color.primary.opacity(0.09)).frame(height: 1)
                }
                .padding(.bottom, 22)

            HStack(alignment: .bottom, spacing: stats.days.count > 20 ? 4 : 8) {
                ForEach(stats.days) { bucket in
                    VStack(spacing: 6) {
                        Text("\(bucket.count)")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .opacity(bucket.count > 0 ? 1 : 0)
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(
                                LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                                               startPoint: .top, endPoint: .bottom)
                            )
                            .frame(height: max(3, CGFloat(bucket.count) / CGFloat(peak) * 86))
                            .opacity(bucket.count == 0 ? 0.18 : (isToday(bucket.day) ? 1 : 0.78))
                        Text(dayLabel(bucket.day))
                            .font(.system(size: 9))
                            .foregroundStyle(isToday(bucket.day) ? AnyShapeStyle(Color.primary) : AnyShapeStyle(.tertiary))
                    }
                    .frame(maxWidth: .infinity)
                    .help("\(dayLabel(bucket.day))：\(bucket.count) 条")
                }
            }
            .frame(height: 134, alignment: .bottom)
            }
        }
    }

    private func isToday(_ date: Date) -> Bool {
        Calendar.current.isDateInToday(date)
    }

    private func dayLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "M/d"
        return formatter.string(from: date)
    }

    // MARK: - 类型分布

    private func kindCard(_ stats: UsageStats) -> some View {
        card(title: "类型分布", symbol: "square.grid.2x2.fill") {
            if stats.kinds.isEmpty {
                emptyHint("还没有内容卡片")
            } else {
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(stats.kinds) { slice in
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Palette.color(for: slice.kind))
                                .frame(width: max(4, geo.size.width * CGFloat(slice.count) / CGFloat(max(stats.kindTotal, 1))))
                        }
                    }
                }
                .frame(height: 12)
                .clipShape(Capsule())

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(stats.kinds) { slice in
                        HStack(spacing: 7) {
                            Circle().fill(Palette.color(for: slice.kind)).frame(width: 7, height: 7)
                            Text(slice.kind.title).font(.system(size: 12))
                            Spacer()
                            Text("\(slice.count)")
                                .font(.system(size: 12, weight: .medium)).monospacedDigit()
                            Text(percent(slice.count, of: stats.kindTotal))
                                .font(.system(size: 11)).foregroundStyle(.tertiary)
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func percent(_ value: Int, of total: Int) -> String {
        guard total > 0 else { return "0%" }
        return String(format: "%.0f%%", Double(value) / Double(total) * 100)
    }

    // MARK: - 活跃时段

    private func hourCard(_ stats: UsageStats) -> some View {
        card(title: "活跃时段", symbol: "clock.fill",
             trailing: stats.busiestHour.map { "最忙 \($0):00" } ?? "") {
            let peak = max(stats.hours.map(\.count).max() ?? 0, 1)
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(stats.hours) { bucket in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(Color.accentColor.opacity(0.18 + 0.82 * Double(bucket.count) / Double(peak)))
                        .frame(height: max(3, CGFloat(bucket.count) / CGFloat(peak) * 70))
                        .help("\(bucket.hour):00 · \(bucket.count) 条")
                }
            }
            .frame(height: 74, alignment: .bottom)
            HStack {
                Text("0").font(.system(size: 9)).foregroundStyle(.tertiary)
                Spacer()
                Text("6").font(.system(size: 9)).foregroundStyle(.tertiary)
                Spacer()
                Text("12").font(.system(size: 9)).foregroundStyle(.tertiary)
                Spacer()
                Text("18").font(.system(size: 9)).foregroundStyle(.tertiary)
                Spacer()
                Text("23").font(.system(size: 9)).foregroundStyle(.tertiary)
            }
        }
    }

    // MARK: - 排行

    private func listCard(title: String, symbol: String, slices: [UsageStats.NamedSlice], tint: Color) -> some View {
        card(title: title, symbol: symbol) {
            if slices.isEmpty {
                emptyHint("暂时没有数据")
            } else {
                let peak = max(slices.map(\.count).max() ?? 1, 1)
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(slices.enumerated()), id: \.element.id) { index, slice in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("\(index + 1)")
                                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.tertiary)
                                    .frame(width: 12, alignment: .leading)
                                Text(slice.name)
                                    .font(.system(size: 12))
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text("\(slice.count)")
                                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            GeometryReader { geo in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(tint.opacity(0.65))
                                    .frame(width: max(3, geo.size.width * CGFloat(slice.count) / CGFloat(peak)))
                            }
                            .frame(height: 4)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 底部说明

    private func footnote(_ stats: UsageStats) -> some View {
        HStack(spacing: 14) {
            Label("\(stats.totalCharacters) 字符", systemImage: "textformat")
            Label("\(stats.images) 个图片/PDF", systemImage: "photo")
            Label(ByteCountFormatter.string(fromByteCount: viewModel.mediaBytes, countStyle: .file), systemImage: "internaldrive")
            Label("\(stats.pinned) 张置顶", systemImage: "pin")
            Spacer()
            Text("统计只在本机计算，不上传")
                .foregroundStyle(.tertiary)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }

    // MARK: - 卡片容器

    private func card<Content: View>(title: String, symbol: String, trailing: String = "",
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                if !trailing.isEmpty {
                    Text(trailing).font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            }
            content()
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        )
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .center)
    }
}

/// 自管理的统计窗口
@MainActor
public final class StatsWindowController {
    private let viewModel: StatsViewModel
    private let settings: AppSettings
    private var window: NSWindow?

    public init(viewModel: StatsViewModel, settings: AppSettings) {
        self.viewModel = viewModel
        self.settings = settings
    }

    public func show() {
        let window = ensureWindow()
        viewModel.refresh()
        NSApp.activate(ignoringOtherApps: true)
        ScreenTargeting.center(window, preferredName: settings.preferredScreenName)
        window.makeKeyAndOrderFront(nil)
    }

    public func close() { window?.orderOut(nil) }

    private func ensureWindow() -> NSWindow {
        if let window { return window }
        let hosting = NSHostingController(rootView: StatsView(viewModel: viewModel))
        let window = NSWindow(contentViewController: hosting)
        window.title = "PasteLite 统计"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.setContentSize(NSSize(width: 800, height: 840))
        window.minSize = NSSize(width: 740, height: 640)
        WindowPrivacy.apply(window)
        self.window = window
        return window
    }
}

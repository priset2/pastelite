import AppKit
import SwiftUI
import PasteCore
import PasteInfra

public struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel

    public init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        TabView {
            GeneralTab(viewModel: viewModel)
                .tabItem { Label("通用", systemImage: "gearshape") }
            HotkeyTab(viewModel: viewModel)
                .tabItem { Label("快捷键", systemImage: "keyboard") }
            PrivacyTab(viewModel: viewModel)
                .tabItem { Label("隐私", systemImage: "hand.raised") }
            if let sync = viewModel.sync {
                SyncTab(viewModel: viewModel, sync: sync)
                    .tabItem { Label("同步", systemImage: "icloud") }
            }
            ModulesTab(viewModel: viewModel)
                .tabItem { Label("模块", systemImage: "puzzlepiece.extension") }
            AboutTab(viewModel: viewModel)
                .tabItem { Label("关于", systemImage: "info.circle") }
        }
        .frame(width: 520, height: 440)
    }
}

// MARK: - 通用

private struct GeneralTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var settings: AppSettings
    @State private var showClearConfirmation = false

    init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
        self.settings = viewModel.settings
    }

    var body: some View {
        Form {
            Section {
                Toggle("登录时自动启动 PasteLite", isOn: $settings.launchAtLogin)
            } header: {
                Text("启动")
            }

            Section {
                Picker("历史记录上限", selection: $settings.historyLimit) {
                    ForEach(AppSettings.limitChoices, id: \.self) { Text("\($0) 条") }
                }
                Text("超过上限后自动淘汰最早的记录，置顶的卡片不受影响。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("历史记录")
            }

            Section {
                HStack(spacing: 8) {
                    Image(systemName: viewModel.accessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(viewModel.accessibilityGranted ? .green : .orange)
                    Text("辅助功能")
                    Spacer()
                    Text(viewModel.accessibilityGranted ? "已授权" : "未授权，无法向其它应用粘贴")
                        .foregroundStyle(.secondary)
                    if !viewModel.accessibilityGranted {
                        Button("打开系统设置") { viewModel.openAccessibilitySettings() }
                    }
                    Button("重新检查") { viewModel.refreshAccessibility() }
                        .controlSize(.small)
                }
            } header: {
                Text("权限")
            }

            Section {
                Button("清空全部历史记录…", role: .destructive) { showClearConfirmation = true }
            }
            .confirmationDialog("确定清空全部历史记录？", isPresented: $showClearConfirmation, titleVisibility: .visible) {
                Button("清空", role: .destructive) { viewModel.repository.removeAll() }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 快捷键

private struct HotkeyTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var settings: AppSettings

    init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
        self.settings = viewModel.settings
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("呼出 / 隐藏面板")
                    Spacer()
                    Text(settings.hotkey.displayString)
                        .font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    if viewModel.isRecording {
                        Text("请按下新的快捷键…").foregroundStyle(.secondary)
                        Button("取消") { viewModel.stopRecording() }
                    } else {
                        Button("更改") { viewModel.startRecording() }
                    }
                }
                if let error = viewModel.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("全局热键")
            } footer: {
                Text("Esc 取消录制。若组合已被其它应用占用，会保留原来的热键。")
            }

            Section("面板内按键") {
                keyRow("← →", "在卡片间移动")
                keyRow("回车", "粘贴内容卡片 / 执行动作卡片")
                keyRow("空格", "预览（动作卡片可在此调整参数）")
                keyRow("⌘⌫", "删除当前卡片")
                keyRow("⌘ 1–9", "直接粘贴第 N 张卡片")
                keyRow("Esc", "关闭面板")
            }
        }
        .formStyle(.grouped)
    }

    private func keyRow(_ key: String, _ label: String) -> some View {
        HStack {
            Text(key)
                .font(.system(.body, design: .monospaced))
                .frame(width: 80, alignment: .leading)
            Text(label).foregroundStyle(.secondary)
        }
    }
}

// MARK: - 隐私

private struct PrivacyTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject private var settings: AppSettings

    init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
        self.settings = viewModel.settings
    }

    var body: some View {
        Form {
            Section {
                Label("密码管理器等标记为保密的内容不会被记录", systemImage: "checkmark.shield")
                    .font(.callout)
            } header: {
                Text("自动忽略")
            }

            Section {
                if viewModel.sortedExcludedApps.isEmpty {
                    Text("尚未排除任何应用")
                        .foregroundStyle(.secondary)
                }
                ForEach(viewModel.sortedExcludedApps, id: \.id) { app in
                    HStack(spacing: 10) {
                        appIcon(bundleID: app.id)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name)
                            Text(app.id).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            viewModel.removeExcludedApp(app.id)
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Button("添加应用…") { viewModel.addExcludedApp() }
            } header: {
                Text("不记录以下应用的复制")
            } footer: {
                Text("在这些应用里复制的内容不会进入历史。")
            }
        }
        .formStyle(.grouped)
    }

    private func appIcon(bundleID: String) -> some View {
        let image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.icon(for: .item)
        return Image(nsImage: image).resizable().frame(width: 28, height: 28)
    }
}

// MARK: - 同步

private struct SyncTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var sync: ICloudSyncService
    @ObservedObject private var settings: AppSettings

    init(viewModel: SettingsViewModel, sync: ICloudSyncService) {
        self.viewModel = viewModel
        self.sync = sync
        self.settings = viewModel.settings
    }

    var body: some View {
        Form {
            Section {
                Toggle("通过 iCloud 云盘同步历史记录", isOn: $settings.syncEnabled)
                    .disabled(!sync.isAvailable)
                if !sync.isAvailable {
                    Label("未检测到 iCloud 云盘。请在「系统设置 → Apple 账户 → iCloud」中登录并开启「iCloud 云盘」。",
                          systemImage: "exclamationmark.triangle")
                        .font(.caption).foregroundStyle(.orange)
                }
            } header: {
                Text("iCloud 同步")
            } footer: {
                Text("多台 Mac 登录同一 Apple 账户后，文本、链接、富文本、颜色与 ≤ 2 MB 的图片会在后台自动合并。文件卡片记录的是本机路径，不参与同步。")
            }

            Section {
                HStack {
                    Text("状态")
                    Spacer()
                    switch sync.status {
                    case .syncing: ProgressView().controlSize(.small)
                    case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    case .idle: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    default: EmptyView()
                    }
                    Text(sync.status.label).foregroundStyle(.secondary)
                }
                HStack {
                    Text("上次同步")
                    Spacer()
                    Text(sync.lastSync.map { RelativeTime.string(from: $0, now: Date()) } ?? "尚未同步")
                        .foregroundStyle(.secondary)
                }
                HStack {
                    Text("其它设备")
                    Spacer()
                    Text("\(max(sync.deviceCount - 1, 0)) 台").foregroundStyle(.secondary)
                }
                HStack {
                    Spacer()
                    Button("立即同步") { sync.syncNow() }
                        .disabled(!sync.isEnabled)
                }
            } header: {
                Text("同步状态")
            }

            Section {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "iphone").font(.system(size: 20)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("从 iPhone / iPad 发送到 Mac")
                        Text("在「快捷指令」中：接收共享表单的文本 →「存储文件」到 iCloud 云盘 PasteLite/inbox。Mac 会在一分钟内自动导入为文本卡片。")
                            .font(.caption).foregroundStyle(.secondary)
                        Text(sync.inboxDirectory.path)
                            .font(.caption2.monospaced()).foregroundStyle(.tertiary).textSelection(.enabled)
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 20)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("通用剪贴板")
                        Text("iPhone 上复制的内容，在 Mac 任意应用里粘贴一次后，即会自动进入 PasteLite 历史。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "folder").font(.system(size: 20)).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("iCloud 中的数据")
                        Text(sync.root.path)
                            .font(.caption2.monospaced()).foregroundStyle(.tertiary).textSelection(.enabled)
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([sync.root]) }
                            .controlSize(.small)
                    }
                }
            } header: {
                Text("跨设备")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 模块

private struct ModulesTab: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        Form {
            Section {
                ForEach(viewModel.moduleSummaries, id: \.name) { module in
                    HStack(spacing: 10) {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .foregroundStyle(Palette.action)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(module.name)
                            Text("\(module.count) 个可执行动作").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("已启用").foregroundStyle(.secondary)
                    }
                }
                if viewModel.moduleSummaries.isEmpty {
                    Text("没有注册任何模块").foregroundStyle(.secondary)
                }
            } header: {
                Text("功能模块")
            } footer: {
                Text("模块提供「动作卡片」：搜索即可找到，回车即执行。后续的片段库、AppleScript、快捷指令等都以模块形式接入。")
            }

            Section("已注册的动作") {
                ForEach(viewModel.registry.definitions) { def in
                    HStack {
                        Image(systemName: def.symbol).frame(width: 20)
                        Text(def.title)
                        Spacer()
                        Text(def.category).foregroundStyle(.secondary)
                        Text(def.id).font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - 关于

private struct AboutTab: View {
    @ObservedObject var viewModel: SettingsViewModel

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("PasteLite").font(.title2.bold())
            Text("版本 \(viewModel.appVersion)").foregroundStyle(.secondary)
            Text("轻量剪贴板历史与动作卡片面板")
                .font(.callout)
                .foregroundStyle(.secondary)
            Divider().frame(width: 160)
            Text("⇧⌘V 呼出面板 · 复制即记录 · 搜索即达")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

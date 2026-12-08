import AppKit
import SwiftUI
import PasteCore
import PasteInfra

public struct SettingsView: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var router: SettingsRouter
    @ObservedObject private var settings: AppSettings

    public init(viewModel: SettingsViewModel, router: SettingsRouter) {
        self.viewModel = viewModel
        self.router = router
        self.settings = viewModel.settings
    }

    public var body: some View {
        HStack(spacing: 0) {
            List(selection: Binding(get: { router.tab }, set: { router.tab = $0 ?? .general })) {
                ForEach(tabs, id: \.self) { tab in
                    Label(tab.title, systemImage: tab.icon)
                        .tag(tab)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)
            .frame(width: 178)

            Divider().opacity(0.5)

            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 720, height: 560)
    }
}

private extension SettingsView {
    var tabs: [SettingsTab] {
        SettingsTab.allCases.filter { tab in
            switch tab {
            case .ai: return viewModel.ai != nil
            case .sync: return viewModel.sync != nil
            default: return true
            }
        }
    }

    @ViewBuilder
    var detail: some View {
        switch router.tab {
        case .general: GeneralTab(viewModel: viewModel)
        case .hotkey: HotkeyTab(viewModel: viewModel)
        case .ai:
            if let ai = viewModel.ai {
                AITab(ai: ai, settingsViewModel: viewModel)
            } else {
                EmptyView()
            }
        case .rules: RulesTab(viewModel: viewModel)
        case .privacy: PrivacyTab(viewModel: viewModel)
        case .sync:
            if let sync = viewModel.sync {
                SyncTab(viewModel: viewModel, sync: sync)
            } else {
                EmptyView()
            }
        case .modules: ModulesTab(viewModel: viewModel)
        case .about: AboutTab(viewModel: viewModel)
        }
    }
}

extension SettingsTab {
    var title: String {
        switch self {
        case .general: return "通用"
        case .hotkey: return "快捷键"
        case .rules: return "规则"
        case .ai: return "AI"
        case .privacy: return "隐私"
        case .sync: return "同步"
        case .modules: return "模块"
        case .about: return "关于"
        }
    }

    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .hotkey: return "keyboard"
        case .rules: return "wand.and.stars"
        case .ai: return "sparkles"
        case .privacy: return "hand.raised"
        case .sync: return "icloud"
        case .modules: return "puzzlepiece.extension"
        case .about: return "info.circle"
        }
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
                Picker("窗口显示在", selection: $settings.preferredScreenName) {
                    Text("跟随鼠标").tag("")
                    ForEach(NSScreen.screens, id: \.localizedName) { screen in
                        Text(screen.localizedName).tag(screen.localizedName)
                    }
                }
                Text("面板、AI 对话和设置窗口都会出现在这块屏幕上。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("屏幕")
            }

            Section {
                Picker("左键点击", selection: $settings.statusItemLeftClick) {
                    ForEach(StatusItemClickAction.allCases) { action in
                        Text(action.title).tag(action)
                    }
                }
                Text("右键点击、或按住 ⌥ 点击，始终显示菜单。菜单里也能打开主界面、统计和设置。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("菜单栏图标")
            }

            Section {
                Toggle("记录剪贴板历史", isOn: Binding(
                    get: { !viewModel.recordingPaused },
                    set: { viewModel.setRecording(paused: !$0) }
                ))
                if viewModel.recordingPaused {
                    Label("已暂停：这期间复制的内容不会进入历史，也不会同步。", systemImage: "pause.circle")
                        .font(.caption).foregroundStyle(.orange)
                }
            } header: {
                Text("剪贴板记录")
            }

            Section {
                Toggle("粘贴时默认使用纯文本", isOn: $settings.pastePlainTextByDefault)
                Toggle("单击卡片直接粘贴", isOn: $settings.singleClickPastes)
                Toggle("粘贴后面板保持打开", isOn: $settings.keepPanelOpenAfterPaste)
                Toggle("复制后自动加入粘贴队列", isOn: $settings.autoCollectStack)
                if viewModel.settings.keepPanelOpenAfterPaste {
                    Text("粘完一张后面板留在原地并收回焦点，方便接着选下一张；按 Esc 收起。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(viewModel.settings.singleClickPastes
                     ? "单击内容卡片就粘贴到上一个应用。⌘ 点选仍然是多选；双击依旧是复制。"
                     : "默认单击只选中、双击复制。开启后单击内容卡片就直接粘贴，手快的人少点一次。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("粘贴")
            }

            Section {
                Picker("历史记录上限", selection: $settings.historyLimit) {
                    ForEach(AppSettings.limitChoices, id: \.self) { Text("\($0) 条") }
                }
                Picker("保留时长", selection: $settings.retentionDays) {
                    ForEach(AppSettings.retentionChoices, id: \.self) { Text(AppSettings.retentionTitle($0)) }
                }
                Text("超过上限或保留时长后自动淘汰最早的记录。置顶的卡片、放进板块的卡片不受影响。")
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
                        Button("重新授权") { viewModel.reauthorizeAccessibility() }
                            .controlSize(.small)
                        Button("打开系统设置") { viewModel.openAccessibilitySettings() }
                            .controlSize(.small)
                    }
                    Button("重新检查") { viewModel.refreshAccessibility() }
                        .controlSize(.small)
                }
                if !viewModel.accessibilityGranted {
                    Text("若系统设置里开关已是打开状态但仍显示未授权：把 PasteLite 的开关关掉再打开一次即可，应用会自动刷新状态。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: {
                Text("权限")
            }

            Section {
                HStack(spacing: 10) {
                    Button("导出备份…") { viewModel.exportBackup() }
                        .disabled(viewModel.isWorking)
                    Button("导入备份…") { viewModel.importBackup() }
                        .disabled(viewModel.isWorking)
                    if viewModel.isWorking { ProgressView().controlSize(.small) }
                }
                if let error = viewModel.errorMessage {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            } header: {
                Text("备份")
            } footer: {
                Text("备份包含历史、板块、规则与图片 / PDF。Secret 卡片默认不放进备份；需要的话导出时可以用口令加密。")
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
                hotkeyRow("呼出 / 隐藏面板", hotkey: settings.hotkey, target: .panel)
                hotkeyRow("AI 对话", hotkey: settings.aiHotkey, target: .ai)
                HStack {
                    Text("粘贴队列")
                    Spacer()
                    Text(Hotkey.stack.displayString)
                        .font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    Text("固定").font(.caption).foregroundStyle(.tertiary)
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
                keyRow("← → ↑ ↓", "在卡片间移动（左右键永远是换卡片）")
                keyRow("↑ ↓", "选中的是亮度、音量这类数值卡片时：调大 / 调小，立刻生效（⇧ 一次 10 格）")
                keyRow("回车", "粘贴内容卡片 / 执行动作卡片")
                keyRow("⌥回车", "以纯文本粘贴")
                keyRow("空格", "预览（连续打字时是词间的空格）。功能卡片在预览里调整：方向键调数值、拨开关、换选项，立刻生效")
                keyRow("⌘ 1–9", "直接粘贴第 N 张卡片")
                keyRow("⇧⌘ 1–9", "把当前卡片加入 / 移出第 N 个板块")
                keyRow("⌘A", "标记当前筛选下的全部内容卡片")
                keyRow("⌘C", "复制；有多选时把选中的卡片合并复制")
                keyRow("⌘S / ⌘⇧S", "加入 / 移出粘贴队列")
                keyRow("⌘↩", "粘贴队列的下一张")
                keyRow("⌘Z", "撤销最近一次队列粘贴（卡片放回原位）")
                keyRow("⌘⌫", "删除当前卡片；有多选时按两次确认")
                keyRow("Esc", "关闭预览；没有预览时关闭面板")
            }
            Section("鼠标") {
                keyRow("悬停", "选中卡片，并出现「粘贴」小按钮")
                keyRow("单击 / 双击", "单击选中、双击复制（可在「通用」里改成单击直接粘贴）")
                keyRow("⌘ 点击", "多选，可合并复制、批量加入队列或删除")
                keyRow("右键", "转换并粘贴、粘贴为文件、保存到指定目录、板块、Secret、片段")
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func hotkeyRow(_ title: String, hotkey: Hotkey, target: SettingsViewModel.RecordingTarget) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(hotkey.displayString)
                .font(.system(.body, design: .monospaced))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
            if viewModel.recordingTarget == target {
                Text("请按下新的快捷键…").foregroundStyle(.secondary)
                Button("取消") { viewModel.stopRecording() }
            } else {
                Button("更改") { viewModel.startRecording(target: target) }
            }
        }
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
                Toggle("屏幕共享、录屏时不显示 PasteLite", isOn: $settings.hideFromScreenSharing)
            } header: {
                Text("屏幕共享")
            } footer: {
                Text("开启后，会议共享、录屏里看不到 PasteLite 的面板与窗口，自己屏幕上和自己的截图里照常显示。剪贴板历史里常有不该给会议里的人看的内容，所以默认开启。靠识别屏幕上开着的会议和录屏软件（Zoom、腾讯会议、飞书、钉钉、Teams、FaceTime、QuickTime 录制等）来判断；浏览器里的会议认不出来。")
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
                        .buttonStyle(PressFeedbackButtonStyle())
                        .hoverLift(scale: 1.18)
                        .help("不再排除这个应用")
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

    @ObservedObject private var settings: AppSettings
    @State private var showToken = false

    init(viewModel: SettingsViewModel) {
        self.viewModel = viewModel
        self.settings = viewModel.settings
    }

    var body: some View {
        Form {
            Section {
                Toggle("允许 AI Agent 调用", isOn: Binding(
                    get: { settings.agentAPIEnabled },
                    set: { settings.agentAPIEnabled = $0 }
                ))
                LabeledContent("监听地址") {
                    Text("127.0.0.1:\(String(settings.agentAPIPort))")
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                LabeledContent("端口") {
                    TextField("端口", value: Binding(
                        get: { settings.agentAPIPort },
                        set: { if $0 > 1024 && $0 < 65535 { settings.agentAPIPort = $0 } }
                    ), format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 90)
                }
                HStack(spacing: 8) {
                    Text(showToken ? viewModel.agentToken : String(repeating: "•", count: 24))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(showToken ? "隐藏" : "显示") { showToken.toggle() }
                        .buttonStyle(.borderless)
                    Button("复制") { viewModel.copyAgentToken() }
                    Button("重置") { viewModel.regenerateAgentToken() }
                }
                Text("接口为本地 HTTP + Bearer token，只监听回环地址；关闭开关即停止监听。接口文档见 docs/AGENT-API.md。")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("Agent 接口")
            } footer: {
                Text("开启后，任何本机 agent 都可用 curl 或 HTTP 客户端读写卡片、执行动作：\ncurl -s \(viewModel.agentEndpoint)/health -H \"Authorization: Bearer $TOKEN\"")
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
            }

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


// MARK: - AI

private struct AITab: View {
    @ObservedObject var ai: AIChatViewModel
    @ObservedObject var settingsViewModel: SettingsViewModel
    @State private var keyDraft = ""
    @State private var revealKey = false

    private var settings: AppSettings { settingsViewModel.settings }

    var body: some View {
        Form {
            Section {
                Toggle("启用 AI 助手", isOn: ai.binding(\.isEnabled))
                Picker("服务商", selection: providerBinding) {
                    ForEach(AIProvider.allCases) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                TextField("接口地址", text: ai.binding(\.baseURL), prompt: Text("https://api.openai.com/v1"))
                TextField("模型", text: ai.binding(\.model), prompt: Text("gpt-4o-mini"))
                HStack(spacing: 10) {
                    Text("API Key")
                    Spacer(minLength: 8)
                    Group {
                        if revealKey {
                            TextField("", text: $keyDraft)
                        } else {
                            SecureField("", text: $keyDraft)
                        }
                    }
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 250)
                    Button(revealKey ? "隐藏" : "显示") { revealKey.toggle() }
                        .controlSize(.small)
                        .frame(width: 44)
                }
                HStack(spacing: 8) {
                    Text(ai.hasAPIKey ? "已保存到系统钥匙串" : "尚未填写 API Key")
                        .font(.caption)
                        .foregroundStyle(ai.hasAPIKey ? Color.secondary : Color.orange)
                    Spacer()
                    Button("保存") {
                        ai.setAPIKey(keyDraft)
                        keyDraft = ai.apiKey() ?? ""
                    }
                    .controlSize(.small)
                    .disabled(keyDraft == (ai.apiKey() ?? ""))
                }
            } header: {
                Text("服务")
            } footer: {
                Text("兼容 OpenAI Chat Completions 接口：OpenAI、DeepSeek、Moonshot、智谱、Ollama、vLLM 等均可。")
            }

            Section("生成参数") {
                HStack(spacing: 10) {
                    Text("温度")
                    Slider(value: ai.binding(\.temperature), in: 0...1, step: 0.1)
                    Text(String(format: "%.1f", ai.configuration.temperature))
                        .font(.system(.body, design: .monospaced))
                        .frame(width: 32, alignment: .trailing)
                }
                Stepper("最大回复 \(ai.configuration.maxTokens) tokens",
                        value: ai.binding(\.maxTokens), in: 128...8192, step: 128)
            }

            Section("系统提示词") {
                TextEditor(text: ai.binding(\.systemPrompt))
                    .font(.system(size: 12))
                    .frame(height: 58)
            }

            Section {
                HStack {
                    Text("AI 对话")
                    Spacer()
                    Text(settings.aiHotkey.displayString)
                        .font(.system(.body, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                    if settingsViewModel.recordingTarget == .ai {
                        Text("按下新快捷键…").foregroundStyle(.secondary)
                        Button("取消") { settingsViewModel.stopRecording() }
                    } else {
                        Button("更改") { settingsViewModel.startRecording(target: .ai) }
                    }
                }
            } header: {
                Text("快捷键")
            }

            Section {
                HStack(spacing: 10) {
                    Button("测试连接") {
                        Task { await ai.testConnection() }
                    }
                    .disabled(ai.isTesting)
                    if ai.isTesting { ProgressView().controlSize(.small) }
                    if let result = ai.testResult {
                        Text(result)
                            .font(.caption)
                            .foregroundStyle(result.hasPrefix("连接成功") ? Color.secondary : Color.red)
                            .lineLimit(2)
                    }
                }
            } footer: {
                Text("测试会向当前服务商发一条极短的请求，可能产生少许费用。")
            }
        }
        .formStyle(.grouped)
        .onAppear { keyDraft = ai.apiKey() ?? "" }
    }

    private var providerBinding: Binding<AIProvider> {
        Binding(
            get: { ai.configuration.provider },
            set: { provider in
                var next = ai.configuration
                next.provider = provider
                next.applyProviderDefaults()
                ai.update(next)
                keyDraft = ai.apiKey(for: provider) ?? ""
            }
        )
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
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

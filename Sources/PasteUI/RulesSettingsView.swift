import AppKit
import SwiftUI
import PasteCore
import PasteInfra

/// 设置 → 规则：复制时 / 粘贴时的定向处理
struct RulesTab: View {
    @ObservedObject var viewModel: SettingsViewModel
    @State private var draft: RuleDraft?

    var body: some View {
        Group {
            if let store = viewModel.ruleStore {
                RulesList(viewModel: viewModel, store: store, draft: $draft)
            } else {
                Text("规则模块不可用")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(item: $draft) { draft in
            RuleEditorSheet(viewModel: viewModel, draft: draft) { rule in
                if viewModel.ruleStore?.rules.contains(where: { $0.id == rule.id }) == true {
                    viewModel.ruleStore?.update(rule)
                } else {
                    viewModel.ruleStore?.add(rule)
                }
            }
        }
    }
}

private struct RulesList: View {
    @ObservedObject var viewModel: SettingsViewModel
    @ObservedObject var store: RuleStore
    @Binding var draft: RuleDraft?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("自动化规则")
                        .font(.title3.weight(.semibold))
                    Text("把重复的整理交给规则：从某个应用复制时自动归入板块，粘到某个应用时自动转成纯文本，验证码、密钥之类的自动标成 Secret 或干脆不记录。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if store.rules.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(store.rules.enumerated()), id: \.element.id) { index, rule in
                            RuleRow(
                                rule: rule,
                                categoryName: categoryName(rule.categoryID),
                                onToggle: { store.setEnabled($0, for: rule) },
                                onEdit: { draft = RuleDraft(rule: rule) },
                                onDelete: { store.remove(rule) }
                            )
                            if index < store.rules.count - 1 {
                                Divider().opacity(0.5).padding(.leading, 52)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.06))
                    )
                }

                HStack(spacing: 10) {
                    Button {
                        draft = RuleDraft()
                    } label: {
                        Label("新建规则", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)

                    Spacer()

                    Text(store.rules.isEmpty ? "" : "共 \(store.rules.count) 条 · 按顺序执行")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                VStack(alignment: .leading, spacing: 6) {
                    example("从豆包复制 → 归入「豆包」板块：复制进来的文字自动带上分类，面板里一点就能筛出来。")
                    example("粘贴到 iTerm → 纯文本：网页里带格式的代码不会再带一堆样式。")
                    example("6 位数字的验证码 → 不记录：所有应用 + 内容匹配 ^\\d{6}$，复制过的验证码不会再留在历史里。")
                    example("勾了「对所有应用」的规则对每个来源都生效；没勾时只在该应用是来源 / 目标时生效。")
                }
                .padding(.top, 2)
            }
            .padding(22)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(.secondary)
            Text("还没有规则")
                .font(.headline)
            Text("新建一条，例如「粘贴到 iTerm 时转为纯文本」。")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        )
    }

    private func categoryName(_ id: String?) -> String? {
        guard let id else { return nil }
        return viewModel.categories.first { $0.id == id }?.name
    }

    private func example(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Circle().fill(Color.secondary.opacity(0.35)).frame(width: 4, height: 4)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct RuleRow: View {
    let rule: AutomationRule
    let categoryName: String?
    let onToggle: (Bool) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 12) {
            Toggle("", isOn: Binding(get: { rule.isEnabled }, set: onToggle))
                .toggleStyle(.switch)
                .controlSize(.small)
                .labelsHidden()

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(rule.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                    Text(rule.direction.title)
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule().fill(rule.direction == .capture
                                ? Color.accentColor.opacity(0.14)
                                : Palette.action.opacity(0.16))
                        )
                        .foregroundStyle(rule.direction == .capture ? Color.accentColor : Palette.action)
                }
                Text(rule.summary(categoryName: categoryName))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Button(action: onEdit) {
                    Image(systemName: "slider.horizontal.3")
                }
                .help("编辑")
                Button(action: onDelete) {
                    Image(systemName: "trash")
                }
                .help("删除")
            }
            .buttonStyle(.borderless)
            .opacity(isHovering ? 1 : 0.35)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(Motion.quick) { isHovering = hovering }
        }
        .onTapGesture(count: 2, perform: onEdit)
    }
}

// MARK: - 编辑草稿

struct RuleDraft: Identifiable {
    var id: String
    var name: String
    var direction: RuleDirection
    var bundleIDsText: String
    var nameContains: String
    /// 不限定应用，对所有来源生效
    var appliesToAllApps: Bool
    /// 只有正文匹配这段正则时才命中；空表示不看内容
    var contentRegex: String
    var kind: ClipKind?
    var action: RuleAction
    var categoryID: String?
    var createdAt: Date

    init() {
        id = UUID().uuidString
        name = ""
        direction = .paste
        bundleIDsText = ""
        nameContains = ""
        appliesToAllApps = false
        contentRegex = ""
        kind = nil
        action = .plainText
        categoryID = nil
        createdAt = Date()
    }

    init(rule: AutomationRule) {
        id = rule.id
        name = rule.name
        direction = rule.direction
        bundleIDsText = rule.target.bundleIDs.joined(separator: ", ")
        nameContains = rule.target.nameContains
        appliesToAllApps = rule.isGlobal
        contentRegex = rule.contentRegex ?? ""
        kind = rule.kinds.first
        action = rule.action
        categoryID = rule.categoryID
        createdAt = rule.createdAt
    }

    var bundleIDs: [String] {
        bundleIDsText
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == " " })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var target: AppTarget {
        AppTarget(bundleIDs: bundleIDs, nameContains: nameContains.trimmingCharacters(in: .whitespaces))
    }

    /// 填完整了才能保存：有名字、应用范围明确（指定了应用，或勾了「所有应用」）、正则写得对、动作需要的参数齐全
    var isValid: Bool {
        toRule().isUsable
    }

    var isContentRegexValid: Bool {
        toRule().isContentRegexValid
    }

    func toRule() -> AutomationRule {
        AutomationRule(
            id: id,
            name: name.trimmingCharacters(in: .whitespaces),
            direction: direction,
            target: target,
            kinds: kind.map { [$0] } ?? [],
            action: action,
            categoryID: categoryID,
            // 空字符串按「不看内容」存，免得规则文件里留一堆空值
            contentRegex: contentRegex.trimmingCharacters(in: .whitespaces).isEmpty
                ? nil : contentRegex.trimmingCharacters(in: .whitespaces),
            appliesToAllApps: appliesToAllApps,
            createdAt: createdAt
        )
    }
}

private struct RuleEditorSheet: View {
    @ObservedObject var viewModel: SettingsViewModel
    let draft: RuleDraft
    let onSave: (AutomationRule) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var direction: RuleDirection
    @State private var bundleIDsText: String
    @State private var nameContains: String
    @State private var kind: ClipKind?
    @State private var action: RuleAction
    @State private var categoryID: String?
    @State private var newCategoryName = ""
    @State private var appliesToAllApps: Bool
    @State private var contentRegex: String

    init(viewModel: SettingsViewModel, draft: RuleDraft, onSave: @escaping (AutomationRule) -> Void) {
        self.viewModel = viewModel
        self.draft = draft
        self.onSave = onSave
        _name = State(initialValue: draft.name)
        _direction = State(initialValue: draft.direction)
        _bundleIDsText = State(initialValue: draft.bundleIDsText)
        _nameContains = State(initialValue: draft.nameContains)
        _kind = State(initialValue: draft.kind)
        _action = State(initialValue: draft.action)
        _categoryID = State(initialValue: draft.categoryID)
        _appliesToAllApps = State(initialValue: draft.appliesToAllApps)
        _contentRegex = State(initialValue: draft.contentRegex)
    }

    private var current: RuleDraft {
        var draft = draft
        draft.name = name
        draft.direction = direction
        draft.bundleIDsText = bundleIDsText
        draft.nameContains = nameContains
        draft.appliesToAllApps = appliesToAllApps
        draft.contentRegex = contentRegex
        draft.kind = kind
        draft.action = action
        draft.categoryID = categoryID
        return draft
    }

    /// 没指定任何应用，也没勾「所有应用」
    private var hasNoScope: Bool {
        !appliesToAllApps && current.target.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("名称", text: $name, prompt: Text("例如：终端里粘贴为纯文本"))
                }

                Section {
                    Picker("作用于", selection: $direction) {
                        ForEach(RuleDirection.allCases, id: \.self) { direction in
                            Text(direction.title).tag(direction)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(direction.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("时机")
                }

                Section {
                    Toggle("对所有应用生效", isOn: $appliesToAllApps)
                    if !appliesToAllApps {
                        Menu {
                            ForEach(runningApps, id: \.bundleID) { app in
                                Button(app.name) {
                                    bundleIDsText = app.bundleID
                                    nameContains = ""
                                    if name.isEmpty { name = app.name }
                                }
                            }
                        } label: {
                            Label("从运行中的应用选择", systemImage: "app.badge")
                        }

                        TextField("Bundle ID", text: $bundleIDsText, prompt: Text("com.googlecode.iterm2，多个用逗号分隔"))
                        TextField("应用名包含", text: $nameContains, prompt: Text("豆包"))
                    }
                } header: {
                    Text("应用")
                } footer: {
                    if hasNoScope {
                        Text("指定一个应用，或者勾选「对所有应用生效」。两者都没有的规则不会生效，保存按钮是灰的。")
                            .foregroundStyle(.orange)
                    } else {
                        Text("Bundle ID 精确匹配，应用名是模糊匹配；两者填一个即可，都填时为「或」。")
                    }
                }

                Section {
                    TextField("正则表达式", text: $contentRegex, prompt: Text("留空表示不看内容，例如 ^\\d{6}$"))
                        .font(.system(.body, design: .monospaced))
                        .foregroundStyle(current.isContentRegexValid ? Color.primary : Color.red)
                    if !current.isContentRegexValid {
                        Label("正则写法有误，这条规则不会命中任何内容", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.red)
                    }
                } header: {
                    Text("内容匹配（可选）")
                } footer: {
                    Text("只对正文匹配这段正则的内容生效，例如把 6 位数字的验证码挡在历史之外。图片按识别出的文字匹配。")
                }

                Section {
                    Picker("动作", selection: $action) {
                        ForEach(RuleAction.actions(for: direction), id: \.self) { action in
                            Text(action.title).tag(action)
                        }
                    }
                    Text(action.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if action == .assignCategory {
                        Picker("分类", selection: $categoryID) {
                            Text("未选择").tag(String?.none)
                            ForEach(viewModel.categories) { category in
                                Text(category.name).tag(String?.some(category.id))
                            }
                        }
                        HStack(spacing: 8) {
                            TextField("新建板块", text: $newCategoryName, prompt: Text("分类名称"))
                            Button("新建") {
                                if let category = viewModel.createCategory(named: newCategoryName) {
                                    categoryID = category.id
                                    newCategoryName = ""
                                }
                            }
                            .disabled(newCategoryName.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                } header: {
                    Text("做什么")
                }

                Section {
                    Picker("范围", selection: $kind) {
                        Text("全部类型").tag(ClipKind?.none)
                        ForEach(ClipKind.allCases, id: \.self) { kind in
                            Text(kind.title).tag(ClipKind?.some(kind))
                        }
                    }
                } footer: {
                    Text("只有指定类型的内容会命中，默认全部。")
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    onSave(current.toRule())
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!current.isValid)
            }
            .padding(14)
        }
        .frame(width: 560, height: 680)
        .onChange(of: direction) { _, newValue in
            if !RuleAction.actions(for: newValue).contains(action) {
                action = RuleAction.actions(for: newValue).first ?? .plainText
            }
        }
    }

    private struct RunningApp: Identifiable {
        let bundleID: String
        let name: String
        var id: String { bundleID }
    }

    private var runningApps: [RunningApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app in
                guard let bundleID = app.bundleIdentifier else { return nil }
                return RunningApp(bundleID: bundleID, name: app.localizedName ?? bundleID)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

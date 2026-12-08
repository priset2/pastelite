import AppKit
import SwiftUI
import PasteCore
import PasteInfra

/// 预览层：内容卡片显示全文 / 大图；动作卡片提供滑块、开关、选项，改一下就生效
struct PreviewOverlay: View {
    let entry: CardEntry
    @Binding var value: ActionValue
    let isExecuting: Bool
    let isPendingConfirmation: Bool
    let onClose: () -> Void
    let onConfirm: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onSaveText: (String) -> Void
    let onSaveImage: (Data, Int, Int) -> Void
    let onCreateText: (String) -> Void
    let onPolish: () -> Void
    let onSplitLinks: () -> Void
    var needsStateRead: Bool = false
    var onRequestState: () -> Void = {}
    /// 保存到指定目录
    var onSaveToDirectory: (() -> Void)? = nil
    /// 粘贴为文件：在面板最前面生成一张文件卡片（图片 → PNG，文本 → TXT）
    var onPasteAsFile: (() -> Void)? = nil
    /// 只复制一段文字（识别出的验证码、快递单号）；不进历史
    var onCopyText: ((String) -> Void)? = nil
    /// 悬浮置顶：把这张卡片钉在屏幕最前
    var onPinFloating: (() -> Void)? = nil
    /// 预览里的滑块、开关一改就生效，不用等回车
    var onLiveChange: () -> Void = {}

    @State private var showQRCode = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            content
            Divider()
            actions
        }
        .sheet(isPresented: $showQRCode) {
            if let text = entry.qrCodeText {
                QRCodeSheet(text: text)
            }
        }
        .padding(22)
        // 不再铺满整个面板：按内容限宽限高，像一张浮起来的卡片
        .frame(maxWidth: 760, maxHeight: previewHeight)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous),
                     tint: Color(nsColor: .windowBackgroundColor).opacity(0.88),
                     fallback: AnyShapeStyle(.thickMaterial))
        .padding(14)
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), lineWidth: 1)
                .padding(14)
                .allowsHitTesting(false)
        )
        .shadow(color: .black.opacity(0.08), radius: 3, y: 1)
        .shadow(color: .black.opacity(0.24), radius: 34, y: 14)
    }

    /// 预览卡片高度：媒体类给足空间，文本/动作按内容收紧，避免大片空白
    private var previewHeight: CGFloat {
        guard case .clip(let item) = entry else { return 234 }
        switch item.kind {
        case .image, .pdf, .color: return 300
        case .text:
            // 短文本收紧卡片，避免正文一行、下面空一大片
            let lines = item.body.split(separator: "\n", omittingEmptySubsequences: false)
                .reduce(0) { $0 + max(1, Int(ceil(Double($1.count) / 42))) }
            return min(310, max(250, CGFloat(190 + lines * 20)))
        case .link: return 264
        case .richText: return 260
        case .file: return 240
        }
    }

    private var accent: Color {
        if entry.isAction { return Palette.action }
        if case .clip(let item) = entry { return Palette.color(for: item.kind) }
        return .accentColor
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 10) {
            Circle().fill(accent).frame(width: 8, height: 8)
            Text(entry.headline).font(.system(size: 16, weight: .semibold))
            Text(entry.subtitle).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            if case .clip(let item) = entry, let source = item.sourceName {
                Text("来自 \(source)").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Button {
                onClose()
            } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 18))
            }
            .buttonStyle(PressFeedbackButtonStyle())
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch entry {
        case .clip(let item):
            if item.secret {
                VStack(spacing: 10) {
                    Image(systemName: "lock.fill").font(.system(size: 24)).foregroundStyle(.secondary)
                    Text("Secret 卡片").font(.system(size: 14, weight: .semibold))
                    Text("复制或粘贴前会要求 Touch ID / 登录密码").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ClipPreviewContent(item: item, onSaveText: onSaveText,
                                   onSaveImage: onSaveImage, onCreateText: onCreateText,
                                   onPolish: onPolish, onSplitLinks: onSplitLinks,
                                   onCopyText: onCopyText ?? { _ in })
            }

        case .actionTemplate(let def), .actionCard(_, let def):
            ActionPreviewContent(
                definition: def, value: $value, accent: accent,
                needsStateRead: needsStateRead, onRequestState: onRequestState,
                onLiveChange: onLiveChange
            )
        }
    }

    // MARK: - 操作

    private var actions: some View {
        HStack(spacing: 8) {
            if case .clip(let item) = entry, !item.footer.isEmpty, item.kind != .link {
                Text(item.footer)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 12)
            if case .clip = entry {
                IconToolButton(symbol: "trash", help: "删除这条历史", tint: .red) {
                    onDelete()
                }
                if let onPinFloating {
                    IconToolButton(symbol: "pin.fill", help: "悬浮置顶：把这张卡片钉在屏幕最前") {
                        onPinFloating()
                    }
                }
                if entry.qrCodeText != nil {
                    IconToolButton(symbol: "qrcode", help: "生成二维码，手机扫码带走") {
                        showQRCode = true
                    }
                }
                if entry.canSaveToDisk, let onSaveToDirectory {
                    IconToolButton(symbol: "square.and.arrow.down", help: "保存到指定目录…（图片 → PNG，文本 → TXT，文件卡片直接拷贝文件）") {
                        onSaveToDirectory()
                    }
                }
                if entry.canPasteAsFile, let onPasteAsFile {
                    IconToolButton(symbol: "doc.badge.arrow.up", help: "粘贴为文件：生成一张文件卡片排在最前面（图片 → PNG，文本 → TXT）") {
                        onPasteAsFile()
                    }
                }
                PillButton(title: "复制", symbol: "doc.on.doc") {
                    onCopy()
                }
                PillButton(title: "粘贴", symbol: "arrow.down.doc",
                           kind: .primary, shortcut: .return) {
                    onConfirm()
                }
            } else {
                IconToolButton(symbol: "trash", help: "删除", tint: .red) {
                    onDelete()
                }
                if let def = entry.definition, def.isDestructive {
                    PillButton(title: isPendingConfirmation ? "再次确认" : "执行",
                               kind: .primary, tint: .red, isEnabled: !isExecuting) {
                        onConfirm()
                    }
                } else if let def = entry.definition, def.parameter == nil {
                    // 没有可调的取值（锁屏、清空废纸篓这类）：只能靠这个按钮触发
                    PillButton(title: "执行", kind: .primary, isEnabled: !isExecuting) {
                        onConfirm()
                    }
                }
                // 亮度、音量、开关、选项：改一下就生效，不再放「执行」
            }
        }
    }
}


// MARK: - 动作预览

/// 动作卡片的调整区：数值滑块 / 大开关 / 选项网格
private struct ActionPreviewContent: View {
    let definition: ActionDefinition
    @Binding var value: ActionValue
    let accent: Color
    var needsStateRead: Bool = false
    var onRequestState: () -> Void = {}
    /// 拖滑块、拨开关的时候实时生效
    var onLiveChange: () -> Void = {}

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(accent.opacity(0.14)).frame(width: 88, height: 88)
                Image(systemName: definition.symbol)
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(accent)
            }

            if let parameter = definition.parameter {
                switch parameter.kind {
                case .number: numberBody(parameter)
                case .toggle: toggleBody(parameter)
                case .choice: choiceBody(parameter)
                }
            }

            if needsStateRead {
                Button {
                    onRequestState()
                } label: {
                    Label("读取当前状态", systemImage: "arrow.clockwise")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
            }

            if let hint = definition.hint {
                Text(hint)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 数值

    private func numberBody(_ parameter: ActionParameter) -> some View {
        VStack(spacing: 14) {
            Text(parameter.text(value))
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .contentTransition(.numericText())
                .animation(Motion.quick, value: value)
            Slider(
                value: Binding(
                    get: { min(max(value.numberValue ?? parameter.numberDefault, parameter.minValue), parameter.maxValue) },
                    set: { v in
                        withAnimation(Motion.quick) { value = .number(v) }
                        onLiveChange()
                    }
                ),
                in: parameter.minValue...parameter.maxValue,
                step: parameter.step
            ) {
                Text(parameter.name)
            } minimumValueLabel: {
                Text(parameter.text(.number(parameter.minValue))).font(.system(size: 11)).foregroundStyle(.secondary)
            } maximumValueLabel: {
                Text(parameter.text(.number(parameter.maxValue))).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 440)
        }
    }

    // MARK: 开关

    private func toggleBody(_ parameter: ActionParameter) -> some View {
        VStack(spacing: 12) {
            Text(parameter.text(value))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .contentTransition(.numericText())
            Toggle("", isOn: Binding(
                get: { value.boolValue ?? parameter.boolDefault },
                set: { on in
                    withAnimation(Motion.quick) { value = .toggle(on) }
                    onLiveChange()
                }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.large)
            .tint(accent)
        }
    }

    // MARK: 选项

    private func choiceBody(_ parameter: ActionParameter) -> some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 132), spacing: 8)], spacing: 8) {
                ForEach(parameter.options) { option in
                    let selected = (value.choiceValue ?? parameter.choiceDefault) == option.id
                    Button {
                        withAnimation(Motion.quick) { value = .choice(option.id) }
                        onLiveChange()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(option.title).font(.system(size: 13, weight: selected ? .semibold : .regular))
                            if let detail = option.detail {
                                Text(detail).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(selected ? accent.opacity(0.18) : Color.primary.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(selected ? accent.opacity(0.65) : .clear, lineWidth: 1)
                        )
                    }
                    .buttonStyle(PressFeedbackButtonStyle())
                }
            }
            .frame(maxWidth: 460)
        }
    }
}

/// 内容卡片的预览内容
private struct ClipPreviewContent: View {
    let item: ClipItem
    let onSaveText: (String) -> Void
    let onSaveImage: (Data, Int, Int) -> Void
    let onCreateText: (String) -> Void
    let onPolish: () -> Void
    let onSplitLinks: () -> Void
    let onCopyText: (String) -> Void

    @State private var showTranslate = false
    @State private var editedImage: NSImage?
    @State private var isEditingText = false
    @State private var draftText = ""
    /// 正文里识别出的电话、邮箱、验证码、快递单号
    @State private var entities: [SmartEntity] = []

    var body: some View {
        switch item.kind {
        case .image: imageBody
        case .color: colorBody
        case .pdf: pdfBody
        case .file: fileBody
        case .link: linkBody
        default: textBody
        }
    }

    /// 识别要跑正则，放到后台做，不挡预览首帧。结果写回 @State，所以这个函数自己留在主线程
    @MainActor
    private func detectEntities() async {
        let body = item.body
        guard item.kind == .text, !body.isEmpty else {
            entities = []
            return
        }
        let found = await Task.detached(priority: .userInitiated) { SmartEntityDetector.detect(in: body) }.value
        entities = found
    }

    // MARK: - 文本

    private var textBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isEditingText {
                textEditor
            } else {
                ScrollView([.vertical]) {
                    Text(item.body)
                        .font(.system(size: 15))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.vertical, 4)
                }
                HStack(spacing: 8) {
                    if item.kind == .text, linkExtraction.hasLinks {
                        linkChips(linkExtraction)
                    }
                    if !entities.isEmpty {
                        entityChips(entities)
                    }
                    Spacer(minLength: 8)
                    if item.kind == .text || item.kind == .richText {
                        ToolStrip {
                            IconToolButton(symbol: "character.bubble", help: "翻译") {
                                showTranslate = true
                            }
                            IconToolButton(symbol: "wand.and.stars", help: "AI 优化") {
                                onPolish()
                            }
                            if item.kind == .text {
                                IconToolButton(symbol: "pencil", help: "编辑") {
                                    draftText = item.body
                                    isEditingText = true
                                }
                            }
                            if item.kind == .text, linkExtraction.hasLinks {
                                IconToolButton(
                                    symbol: "link.badge.plus",
                                    help: linkExtraction.urls.count > 1 ? "拆为链接卡片" : "提取链接"
                                ) {
                                    onSplitLinks()
                                }
                            }
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showTranslate) {
            if #available(macOS 15.0, *) {
                NativeTranslateView(text: item.body) { translated in
                    onSaveText(translated)
                }
            } else {
                VStack(spacing: 12) {
                    Text("系统翻译需要 macOS 15 或更新版本")
                    Button("好") { showTranslate = false }
                }
                .padding(24)
            }
        }
        .task(id: item.text) { await detectEntities() }
    }

    // MARK: - 链接

    private var linkBody: some View {
        Group {
            if isEditingText {
                textEditor
            } else {
                LinkPreviewBody(item: item) {
                    draftText = item.body
                    isEditingText = true
                }
            }
        }
    }

    /// 编辑区：文本和链接共用
    private var textEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextEditor(text: $draftText)
                .font(.system(size: 15))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .textBackgroundColor).opacity(0.6))
                )
            HStack {
                Text("编辑会写回这条历史")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("取消") { isEditingText = false }
                Button("保存") {
                    onSaveText(draftText)
                    isEditingText = false
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private var linkExtraction: LinkExtraction {
        URLMiner.extract(from: item.body)
    }

    /// 正文里识别到的链接：点域名直接打开，一键拆成独立链接卡
    private func linkChips(_ extraction: LinkExtraction) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "link")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
            ForEach(Array(extraction.urls.prefix(3)), id: \.absoluteString) { url in
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Text(url.host ?? url.absoluteString)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.10)))
                        .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.12), lineWidth: 0.6))
                }
                .buttonStyle(PressFeedbackButtonStyle())
                .help(url.absoluteString)
            }
            if extraction.urls.count > 3 {
                Text("+\(extraction.urls.count - 3)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 电话、邮箱、验证码、快递单号：点一下直接拿来用——复制验证码本身、FaceTime 拨号、写邮件、查快递
    private func entityChips(_ entities: [SmartEntity]) -> some View {
        ForEach(entities.prefix(3)) { entity in
            Button {
                use(entity)
            } label: {
                Label(entity.value, systemImage: entity.kind.symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                    .lineLimit(1)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.accentColor.opacity(0.10)))
                    .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.12), lineWidth: 0.6))
            }
            .buttonStyle(PressFeedbackButtonStyle())
            .help(help(for: entity))
            .contextMenu {
                Button("复制") { onCopyText(entity.value) }
            }
        }
    }

    private func help(for entity: SmartEntity) -> String {
        switch entity.kind {
        case .verificationCode: return "只复制验证码"
        case .phone: return "用 FaceTime 拨打"
        case .email: return "写邮件"
        case .trackingNumber: return "复制单号并打开快递查询"
        }
    }

    private func use(_ entity: SmartEntity) {
        switch entity.kind {
        case .verificationCode:
            onCopyText(entity.value)
        case .phone:
            let digits = entity.value.filter { $0.isNumber || $0 == "+" }
            if let url = URL(string: "tel://" + digits) { NSWorkspace.shared.open(url) }
        case .email:
            if let url = URL(string: "mailto:" + entity.value) { NSWorkspace.shared.open(url) }
        case .trackingNumber:
            onCopyText(entity.value)
            let query = entity.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? entity.value
            if let url = URL(string: "https://www.baidu.com/s?wd=" + query) { NSWorkspace.shared.open(url) }
        }
    }

    // MARK: - 图片

    private var imageBody: some View {
        ImageWorkbenchView(item: item, onSave: onSaveImage, onCreateText: onCreateText, onZoom: {
            guard let fileName = item.imageFileName else { return }
            let url = ImageStore(directory: AppPaths.images).url(for: fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            ImageViewerWindow.show(url: url)
        })
    }

    // MARK: - 颜色 / PDF / 文件

    private var colorBody: some View {
        VStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(hex: item.colorHex ?? "#000000"))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
            Text(item.colorHex ?? "")
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
    }

    private var pdfBody: some View {
        Group {
            if let url = item.pdfFileName.map({ ImageStore(directory: AppPaths.images).url(for: $0) }),
               FileManager.default.fileExists(atPath: url.path) {
                PDFViewWrapper(url: url)
            } else {
                Text("PDF 文件不存在（可能已从其它设备同步且附件未下载）")
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// 单个文件：上面用系统的快速预览显示内容（文本、图片、音视频、压缩包、各种文档都交给系统），
    /// 下面是文件名和位置；多个文件只列出名字。文件种类太多，不一种一种自己做预览
    private var fileBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            if item.filePaths.count == 1, let path = item.filePaths.first,
               FileManager.default.fileExists(atPath: path) {
                QuickLookImageView(url: URL(fileURLWithPath: path))
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            }
            fileList
                .frame(maxHeight: item.filePaths.count == 1 ? 70 : .infinity)
        }
    }

    private var fileList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(item.filePaths, id: \.self) { path in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: path))
                            .resizable().frame(width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 2) {
                            Text((path as NSString).lastPathComponent).font(.system(size: 14, weight: .medium))
                            Text((path as NSString).deletingLastPathComponent)
                                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                    .help("在访达中显示")
                }
            }
            .padding(.vertical, 4)
        }
    }
}

/// PDFKit 视图
import PDFKit
private struct PDFViewWrapper: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(url: url)
        return view
    }
    func updateNSView(_ nsView: PDFView, context: Context) {}
}

extension Color {
    /// "#RRGGBB" → Color
    init(hex: String) {
        if let rgb = ColorHex.parse(hex) {
            self.init(red: rgb.red, green: rgb.green, blue: rgb.blue)
        } else {
            self.init(.gray)
        }
    }
}

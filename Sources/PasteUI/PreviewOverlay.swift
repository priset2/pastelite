import AppKit
import SwiftUI
import PasteCore
import PasteInfra

/// 预览层：内容卡片显示全文 / 大图；动作卡片提供滑块、开关、选项调整后执行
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
    var needsStateRead: Bool = false
    var onRequestState: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            content
            Divider()
            actions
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
        case .text: return 300
        case .richText: return 260
        case .file: return 240
        default: return 210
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
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch entry {
        case .clip(let item):
            ClipPreviewContent(item: item, onSaveText: onSaveText, onSaveImage: onSaveImage)

        case .actionTemplate(let def), .actionCard(_, let def):
            ActionPreviewContent(
                definition: def, value: $value, accent: accent,
                needsStateRead: needsStateRead, onRequestState: onRequestState
            )
        }
    }

    // MARK: - 操作

    private var actions: some View {
        HStack(spacing: 10) {
            if case .clip(let item) = entry, !item.footer.isEmpty {
                Text(item.footer).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if case .clip = entry {
                Button("删除", role: .destructive) { onDelete() }
                Button("复制") { onCopy() }
                Button("粘贴") { onConfirm() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("删除", role: .destructive) { onDelete() }
                if let def = entry.definition, def.isDestructive {
                    Button(isPendingConfirmation ? "再次确认" : "执行") { onConfirm() }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(isExecuting)
                } else {
                    Button("执行") { onConfirm() }
                        .buttonStyle(.borderedProminent)
                        .disabled(isExecuting)
                }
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

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle().fill(accent.opacity(0.14)).frame(width: 96, height: 96)
                Image(systemName: definition.symbol)
                    .font(.system(size: 42, weight: .light))
                    .foregroundStyle(accent)
                    .breatheSymbol(isActive: true)
            }

            if let parameter = definition.parameter {
                switch parameter.kind {
                case .number: numberBody(parameter)
                case .toggle: toggleBody(parameter)
                case .choice: choiceBody(parameter)
                }
            } else {
                Text("点击「执行」立即应用")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            if needsStateRead {
                Button {
                    onRequestState()
                } label: {
                    Label("读取当前状态", systemImage: "arrow.clockwise")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                Text("首次读取会向系统申请一次权限")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            if let hint = definition.hint {
                Label(hint, systemImage: "info.circle")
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
                    set: { v in withAnimation(Motion.quick) { value = .number(v) } }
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
                set: { on in withAnimation(Motion.quick) { value = .toggle(on) } }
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
                    .buttonStyle(.plain)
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

    @State private var editedImage: NSImage?
    @State private var isEditingText = false
    @State private var draftText = ""

    var body: some View {
        switch item.kind {
        case .image: imageBody
        case .color: colorBody
        case .pdf: pdfBody
        case .file: fileBody
        default: textBody
        }
    }

    // MARK: - 文本

    private var textBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isEditingText {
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
            } else {
                ScrollView([.vertical]) {
                    Text(item.body)
                        .font(.system(size: 15))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .padding(.vertical, 4)
                }
                if item.kind == .text || item.kind == .link {
                    HStack {
                        Spacer()
                        Button {
                            draftText = item.body
                            isEditingText = true
                        } label: {
                            Label("编辑", systemImage: "pencil")
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
    }

    // MARK: - 图片

    private var imageBody: some View {
        VStack(spacing: 6) {
            Group {
                if let shown = editedImage {
                    Image(nsImage: shown)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let url = imageURL, FileManager.default.fileExists(atPath: url.path) {
                    QuickLookImageView(url: url)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            imageToolbar
        }
        .onChange(of: item.imageFileName) { _, _ in editedImage = nil }
    }

    private var imageToolbar: some View {
        HStack(spacing: 6) {
            toolbarButton("rotate.left", help: "向左旋转 90°") { rotate(clockwise: false) }
            toolbarButton("rotate.right", help: "向右旋转 90°") { rotate(clockwise: true) }
            toolbarButton("arrow.left.and.right", help: "水平翻转") { flip() }
            if editedImage != nil {
                Divider().frame(height: 14)
                Button("还原") { editedImage = nil }
                    .controlSize(.small)
                Button("保存") { saveImage() }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
        .animation(Motion.quick, value: editedImage != nil)
    }

    private func toolbarButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var imageURL: URL? {
        item.imageFileName.map { ImageStore(directory: AppPaths.images).url(for: $0) }
    }

    private func rotate(clockwise: Bool) {
        guard let url = imageURL, let base = editedImage ?? ImageEditing.loadFullImage(at: url),
              let next = ImageEditing.rotated(base, clockwise: clockwise) else { return }
        editedImage = next
    }

    private func flip() {
        guard let url = imageURL, let base = editedImage ?? ImageEditing.loadFullImage(at: url),
              let next = ImageEditing.flippedHorizontally(base) else { return }
        editedImage = next
    }

    private func saveImage() {
        guard let img = editedImage,
              let data = ImageEditing.pngData(img),
              let size = ImageEditing.pixelSize(img) else { return }
        onSaveImage(data, size.width, size.height)
        editedImage = nil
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

    private var fileBody: some View {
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

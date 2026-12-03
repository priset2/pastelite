import AppKit
import SwiftUI
import PasteCore

/// 预览层：内容卡片显示全文 / 大图；动作卡片提供滑块调整后执行
struct PreviewOverlay: View {
    let entry: CardEntry
    @Binding var value: Double
    let isExecuting: Bool
    let onClose: () -> Void
    let onConfirm: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            content
            Divider()
            actions
        }
        .padding(22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .liquidGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous),
                     fallback: AnyShapeStyle(.regularMaterial))
        .padding(14)
        .shadow(color: .black.opacity(0.18), radius: 24, y: 8)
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
            ClipPreviewContent(item: item)

        case .actionTemplate(let def), .actionCard(_, let def):
            if let parameter = def.parameter {
                VStack(spacing: 18) {
                    Image(systemName: def.symbol)
                        .font(.system(size: 48, weight: .light))
                        .foregroundStyle(accent)
                    Text(parameter.formatted(value))
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Slider(value: Binding(get: { value }, set: { v in withAnimation(Motion.quick) { value = v } }),
                           in: parameter.minValue...parameter.maxValue, step: parameter.step) {
                        Text(parameter.name)
                    }
                    .frame(maxWidth: 420)
                    Text("回车或点击「执行」即以该值应用，并记录到历史")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: def.symbol)
                        .font(.system(size: 48, weight: .light))
                        .foregroundStyle(accent)
                    Text("点击「执行」立即应用").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: - 操作

    private var actions: some View {
        HStack(spacing: 10) {
            if case .clip(let item) = entry, !item.footer.isEmpty {
                Text(item.footer).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            if case .actionTemplate = entry {
            } else if case .clip = entry {
                Button("删除", role: .destructive) { onDelete() }
                Button("复制") { onCopy() }
                Button("粘贴") { onConfirm() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("删除", role: .destructive) { onDelete() }
                Button("执行") { onConfirm() }
                    .buttonStyle(.borderedProminent)
                    .disabled(isExecuting)
            }
        }
    }
}

/// 内容卡片的预览内容
private struct ClipPreviewContent: View {
    let item: ClipItem
    @State private var image: NSImage?

    var body: some View {
        switch item.kind {
        case .image:
            Group {
                if let image {
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .task(id: item.imageFileName) {
                guard let name = item.imageFileName else { return }
                image = await Task.detached { ThumbnailProvider.shared.thumbnail(fileName: name, maxPixel: 1600) }.value
            }

        case .file:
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

        default:
            ScrollView([.vertical]) {
                Text(item.body)
                    .font(.system(size: 15))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .padding(.vertical, 4)
            }
        }
    }
}

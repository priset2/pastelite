import SwiftUI
import PasteCore
import PasteInfra

/// 单张卡片：内容卡片按类型着色，动作卡片统一为青绿色
struct ClipCard: View {
    let entry: CardEntry
    let index: Int
    let isSelected: Bool
    let onHover: () -> Void
    let onActivate: () -> Void
    let onPreview: () -> Void
    let onCopy: () -> Void
    let onPastePlain: () -> Void
    let onPin: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false
    @State private var thumbnail: NSImage?

    static let width: CGFloat = 200
    static let height: CGFloat = 262
    private let corner: CGFloat = 18

    private var accent: Color {
        if entry.isAction { return Palette.action }
        if case .clip(let item) = entry { return Palette.color(for: item.kind) }
        return .accentColor
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    var body: some View {
        Button(action: onActivate) {
            card
        }
        .buttonStyle(CardButtonStyle())
        .contextMenu {
            Button("粘贴") { onActivate() }
            if case .clip = entry {
                Button("以纯文本粘贴") { onPastePlain() }
                Button("复制") { onCopy() }
            }
            Divider()
            Button("预览") { onPreview() }
            if case .actionTemplate = entry {
            } else {
                Button("置顶 / 取消置顶") { onPin() }
            }
            Divider()
            if case .actionTemplate = entry {
            } else {
                Button("删除", role: .destructive) { onDelete() }
            }
        }
        .task(id: imageKey) { await loadThumbnail() }
    }

    private var card: some View {
        VStack(spacing: 0) {
            header
            content
            footer
        }
        .frame(width: Self.width, height: Self.height)
        .clipShape(shape)
        .liquidGlass(in: shape, tint: Color(nsColor: .windowBackgroundColor).opacity(0.72),
                      fallback: AnyShapeStyle(Color(nsColor: .windowBackgroundColor)))
        .overlay(selectedRing)
        .offset(y: hovering ? -6 : 0)
        .shadow(color: .black.opacity(isSelected ? 0.22 : (hovering ? 0.14 : 0.07)),
                radius: isSelected ? 16 : (hovering ? 12 : 6), y: isSelected ? 8 : 4)
        .animation(Motion.spring, value: hovering)
        .onHover { isHovering in
            hovering = isHovering
            if isHovering { onHover() }
        }
    }

    private var selectedRing: some View {
        shape
            .strokeBorder(Color.accentColor, lineWidth: 3.5)
            .shadow(color: Color.accentColor.opacity(0.55), radius: isSelected ? 8 : 0)
            .opacity(isSelected ? 1 : 0)
            .allowsHitTesting(false)
            .animation(Motion.spring, value: isSelected)
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(entry.headline)
                    if entry.isPinned {
                        Image(systemName: "pin.fill").font(.system(size: 11))
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .font(.system(size: 17, weight: .semibold))
                Text(entry.subtitle)
                    .font(.system(size: 13))
                    .opacity(0.92)
            }
            Spacer(minLength: 0)
            cornerIcon
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [accent.opacity(0.96), accent],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
        )
        .overlay(alignment: .top) {
            // 顶部高光，增加玻璃质感
            LinearGradient(colors: [.white.opacity(0.22), .clear], startPoint: .top, endPoint: .center)
                .blendMode(.plusLighter)
        }
    }

    // MARK: - 正文

    @ViewBuilder
    private var content: some View {
        switch entry {
        case .clip(let item) where item.kind == .image:
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                    .padding(10)
                Group {
                    if let thumbnail {
                        Image(nsImage: thumbnail).resizable().scaledToFit()
                            .transition(.opacity)
                    } else {
                        ProgressView()
                    }
                }
                .padding(14)
            }
            .frame(maxHeight: .infinity)

        case .clip(let item) where item.kind == .color:
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(hex: item.colorHex ?? "#000000"))
                    .frame(maxWidth: .infinity)
                    .frame(height: 92)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
                    .shadow(color: .black.opacity(0.12), radius: 5, y: 2)
                Text(item.colorHex ?? "")
                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)

        case .clip(let item) where item.kind == .pdf:
            VStack(spacing: 8) {
                Image(systemName: "doc.richtext.fill")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(accent)
                    .symbolRenderingMode(.hierarchical)
                Text(item.footer)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)

        case .clip(let item) where item.kind == .file:
            VStack(spacing: 8) {
                Image(nsImage: icon(for: item))
                    .resizable()
                    .scaledToFit()
                    .frame(width: 64, height: 64)
                Text(item.body)
                    .font(.system(size: 13))
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)

        case .clip(let item):
            Text(item.body)
                .font(.system(size: 15))
                .lineLimit(9)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .textSelection(.disabled)

        case .actionTemplate(let def), .actionCard(_, let def):
            VStack(spacing: 6) {
                Image(systemName: def.symbol)
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(accent)
                    .symbolRenderingMode(.hierarchical)
                    .breatheSymbol(isActive: hovering)
                Text(entry.body)
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(def.category)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
        }
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 6) {
            Text(entry.footer)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 4)
            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.03))
    }

    // MARK: - 右上角

    @ViewBuilder
    private var cornerIcon: some View {
        switch entry {
        case .clip(let item):
            SourceAppIcon(item: item, size: 38)
        case .actionTemplate(let def), .actionCard(_, let def):
            Image(systemName: def.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color(nsColor: .windowBackgroundColor)))
                .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
        }
    }

    // MARK: - 辅助

    private var imageKey: String? {
        if case .clip(let item) = entry, item.kind == .image { return item.imageFileName }
        return nil
    }

    private func icon(for item: ClipItem) -> NSImage {
        MainActor.assumeIsolated {
            item.filePaths.first.map { SourceIconProvider.shared.fileIcon(for: $0) }
                ?? NSWorkspace.shared.icon(for: .item)
        }
    }

    private func loadThumbnail() async {
        guard let imageKey, case .clip(let item) = entry, item.kind == .image else { return }
        let fileName = imageKey
        let maxPixel = Self.width * 2
        let image = await Task.detached(priority: .userInitiated) {
            ThumbnailProvider.shared.thumbnail(fileName: fileName, maxPixel: maxPixel)
        }.value
        if entry.id == self.entry.id {
            withAnimation(Motion.quick) { thumbnail = image }
        }
    }
}

/// 按压回弹的按钮样式
struct CardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.965 : 1, anchor: .center)
            .animation(.spring(response: 0.22, dampingFraction: 0.55), value: configuration.isPressed)
    }
}

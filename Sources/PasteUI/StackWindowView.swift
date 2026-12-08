import AppKit
import SwiftUI
import PasteCore

/// 独立的「粘贴队列」浮窗：一张张小卡排队，点击即粘贴、拖动即改顺序。
public struct StackWindowView: View {
    @ObservedObject var viewModel: StackWindowViewModel
    var onClose: () -> Void
    var onPaste: (StackRow) -> Void
    var onPasteAll: () -> Void = {}
    var onUndo: () -> Void = {}

    @State private var confirmingClear = false

    private let width: CGFloat = 312
    private let rowHeight: CGFloat = 46

    public init(viewModel: StackWindowViewModel,
                onClose: @escaping () -> Void,
                onPaste: @escaping (StackRow) -> Void,
                onPasteAll: @escaping () -> Void = {},
                onUndo: @escaping () -> Void = {}) {
        self.viewModel = viewModel
        self.onClose = onClose
        self.onPaste = onPaste
        self.onPasteAll = onPasteAll
        self.onUndo = onUndo
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)
            content
            Divider().opacity(0.5)
            footer
        }
        .frame(width: width)
        .focusEffectDisabled()
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.thickMaterial)
        }
        .background {
            // 材质之下再垫一层窗口底色，桌面文字不会透上来
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor).opacity(0.55))
        }
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.08), .black.opacity(0.10)],
                                   startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.8
                )
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 20, y: 10)
        .shadow(color: .black.opacity(0.10), radius: 2, y: 1)
        .padding(14)
        .confirmationDialog("清空粘贴队列？", isPresented: $confirmingClear) {
            Button("清空", role: .destructive) {
                withAnimation(Motion.quick) { viewModel.clear() }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("队列里的卡片仍保留在历史记录里。")
        }
    }

    // MARK: - 头部

    private var header: some View {
        ZStack {
            Text("粘贴队列")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)

            HStack(spacing: 0) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.primary.opacity(0.08)))
                        .contentShape(Circle())
                }
                .buttonStyle(PressFeedbackButtonStyle())
                .help("收起队列")

                Spacer(minLength: 0)

                Button {
                    withAnimation(Motion.snappy) { viewModel.reordering.toggle() }
                } label: {
                    Image(systemName: viewModel.reordering ? "checkmark" : "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(viewModel.reordering ? Palette.stack : .secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressFeedbackButtonStyle())
                .help(viewModel.reordering ? "完成调整" : "调整顺序")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 42)
        .contentShape(Rectangle())
        .background(WindowDragArea())
    }

    // MARK: - 列表

    private var content: some View {
        Group {
            if viewModel.rows.isEmpty {
                emptyState
            } else if viewModel.rows.count > 7 {
                ScrollView {
                    rowList
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: rowHeight * 7)
            } else {
                rowList
            }
        }
    }

    /// 行数不多时不用 ScrollView：它会把纵向拖拽当成滚动，抢掉排序手势
    private var rowList: some View {
        LazyVStack(spacing: 0) {
            ForEach(Array(viewModel.rows.enumerated()), id: \.element.id) { index, row in
                StackRowView(
                    row: row,
                    isLast: index == viewModel.rows.count - 1,
                    reordering: viewModel.reordering,
                    canMoveUp: viewModel.canMoveUp(row.id),
                    canMoveDown: viewModel.canMoveDown(row.id),
                    onPaste: { onPaste(row) },
                    onMoveUp: { withAnimation(Motion.snappy) { viewModel.moveUp(row.id) } },
                    onMoveDown: { withAnimation(Motion.snappy) { viewModel.moveDown(row.id) } },
                    onRemove: { withAnimation(Motion.quick) { viewModel.remove(row.id) } },
                    onMoveSteps: { steps in
                        withAnimation(Motion.spring) { viewModel.move(row.id, bySteps: steps) }
                    }
                )
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 3) {
            Text("队列是空的")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 78)
    }

    // MARK: - 底部

    private var footer: some View {
        HStack(spacing: 8) {
            if !viewModel.rows.isEmpty {
                Button("全部粘贴") { onPasteAll() }
                    .buttonStyle(PressFeedbackButtonStyle())
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Palette.stack)
                    .help("按顺序粘贴队列里的全部卡片")
            }
            if viewModel.canUndo {
                Button("撤销") { onUndo() }
                    .buttonStyle(PressFeedbackButtonStyle())
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("把刚粘贴的卡片放回队列")
            }
            Spacer(minLength: 0)
            if !viewModel.rows.isEmpty {
                Button("清空") { confirmingClear = true }
                    .buttonStyle(PressFeedbackButtonStyle())
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .help("清空队列")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 26)
    }
}

// MARK: - 单行

private struct StackRowView: View {
    let row: StackRow
    let isLast: Bool
    let reordering: Bool
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onPaste: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onRemove: () -> Void
    let onMoveSteps: (Int) -> Void

    @State private var hovering = false
    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false
    @Environment(\.colorScheme) private var colorScheme

    private var isFirst: Bool { row.position == 1 }

    var body: some View {
        HStack(spacing: 8) {
            badge
            thumbnail
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(.system(size: 12.5, weight: isFirst ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !row.detail.isEmpty {
                    Text(row.detail)
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)

            if reordering {
                iconButton("chevron.up", enabled: canMoveUp, action: onMoveUp)
                iconButton("chevron.down", enabled: canMoveDown, action: onMoveDown)
                iconButton("minus", enabled: true, action: onRemove)
            } else {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.quaternary)
                    .opacity(hovering ? 1 : 0.45)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 46)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(hovering && !reordering ? 0.055 : 0))
                .padding(.horizontal, 5)
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            guard !reordering, !isDragging else { return }
            onPaste()
        }
        .offset(y: dragOffset)
        .zIndex(isDragging ? 1 : 0)
        .gesture(
            DragGesture(minimumDistance: 4)
                .onChanged { value in
                    guard !reordering else { return }
                    isDragging = true
                    dragOffset = value.translation.height
                }
                .onEnded { value in
                    guard !reordering else { return }
                    let steps = Int((value.translation.height / 46).rounded())
                    withAnimation(Motion.spring) { dragOffset = 0 }
                    isDragging = false
                    if steps != 0 { onMoveSteps(steps) }
                }
        )
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 0.5)
                    .padding(.leading, 46)
                    .padding(.trailing, 8)
            }
        }
        .contextMenu {
            Button("立即粘贴") { onPaste() }
            Divider()
            Button("上移") { onMoveUp() }.disabled(!canMoveUp)
            Button("下移") { onMoveDown() }.disabled(!canMoveDown)
            Divider()
            Button("移出队列", role: .destructive) { onRemove() }
        }
    }

    private var badge: some View {
        Text("\(row.position)")
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(isFirst ? .white : Palette.stack)
            .frame(width: 18, height: 18)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(isFirst ? Palette.stack : Palette.stack.opacity(0.14))
            )
    }

    @ViewBuilder
    private var thumbnail: some View {
        Group {
            // Secret 卡片不显示缩略图：队列浮窗是明文可见的，图片本身就是内容
            if !row.item.secret, row.item.kind == .image, let name = row.item.imageFileName,
               let image = ThumbnailProvider.shared.thumbnail(fileName: name, maxPixel: 80) {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else if row.item.secret {
                Image(systemName: "lock.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            } else {
                Image(systemName: Palette.symbol(for: row.item.kind))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Palette.color(for: row.item.kind))
            }
        }
        .frame(width: 22, height: 22)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05))
        )
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    private func iconButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.primary.opacity(0.07)))
                .contentShape(Circle())
        }
        .buttonStyle(PressFeedbackButtonStyle())
        .foregroundStyle(enabled ? Color.secondary : Color.secondary.opacity(0.3))
        .disabled(!enabled)
    }
}

/// 只有标题栏能拖动窗口；卡片区域留给排序手势
private struct WindowDragArea: NSViewRepresentable {
    private final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

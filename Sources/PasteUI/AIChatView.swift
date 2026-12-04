import AppKit
import SwiftUI
import PasteCore
import PasteInfra

/// AI 对话窗口：轻量、单窗口、流式回答
public struct AIChatView: View {
    @ObservedObject var viewModel: AIChatViewModel
    @FocusState private var inputFocused: Bool
    @State private var appeared = false

    public init(viewModel: AIChatViewModel) {
        self.viewModel = viewModel
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.5)

            if viewModel.messages.isEmpty {
                emptyState
            } else {
                conversation
            }

            composer
        }
        .frame(width: 520, height: 640)
        .background(
            ZStack {
                // 实底窗口：避免在彩色桌面上发灰、文字糊
                Rectangle().fill(Color(nsColor: .windowBackgroundColor))
                LinearGradient(
                    colors: [Palette.ai.opacity(0.07), .clear, Palette.ai.opacity(0.03)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            }
            .ignoresSafeArea()
        )
        .scaleEffect(appeared ? 1 : 0.98, anchor: .center)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(Motion.softSpring) { appeared = true }
            inputFocused = true
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(LinearGradient(colors: [Palette.ai, Palette.ai.opacity(0.65)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 26, height: 26)
                Image(systemName: "sparkles")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }

            Text("PasteLite AI")
                .font(.system(size: 14, weight: .semibold))

            Text(viewModel.modelLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.07)))

            Spacer()

            iconButton("square.and.pencil", help: "新对话") { viewModel.clear() }
            iconButton("gearshape", help: "AI 设置") { viewModel.onOpenSettings?() }
            iconButton("xmark", help: "关闭") { viewModel.onClose?() }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(0.06)))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help(help)
    }

    // MARK: - 空状态

    private var emptyState: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 18)
            VStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Palette.ai)
                    .breatheSymbol(isActive: true)
                Text("问点什么，或用卡片里的文字")
                    .font(.system(size: 16, weight: .semibold))
                Text("选中一张卡片右键可以用 AI 解释、翻译、总结；\n也可以直接选下面的动作处理当前剪贴板。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
                ForEach(AIPromptTemplate.allCases) { template in
                    Button {
                        sendTemplate(template)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: template.symbol).font(.system(size: 12))
                            Text(template.title).font(.system(size: 12, weight: .medium))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 11).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.055)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.06)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 420)

            if !clipboardText.isEmpty {
                Label("将处理剪贴板里的 \(clipboardText.count) 个字", systemImage: "doc.on.clipboard")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 对话

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(viewModel.messages) { message in
                        bubble(message)
                            .id(message.id)
                    }
                    if let error = viewModel.errorText {
                        Text(error)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 4)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .scrollIndicators(.never)
            .onChange(of: viewModel.messages.count) { _, _ in
                withAnimation(Motion.quick) { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: viewModel.messages.last?.text) { _, _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    @ViewBuilder
    private func bubble(_ message: AIChatMessage) -> some View {
        let isUser = message.role == .user
        HStack(alignment: .top) {
            if isUser { Spacer(minLength: 48) }

            Group {
                if message.text.isEmpty && viewModel.isStreaming && !isUser {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Palette.ai.opacity(0.75))
                        .breatheSymbol(isActive: true)
                        .padding(.vertical, 1)
                        .frame(width: 26)
                } else {
                    Text(message.text)
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .foregroundStyle(message.isError ? Color.red : Color.primary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(isUser ? Palette.ai.opacity(0.16) : Color.primary.opacity(0.055))
            )
            .overlay(alignment: .bottomTrailing) {
                if !isUser && !message.text.isEmpty {
                    Button {
                        viewModel.copy(message)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 10))
                            .padding(4)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .offset(x: 6, y: 8)
                    .help("复制这段回答")
                }
            }

            if !isUser { Spacer(minLength: 48) }
        }
    }

    // MARK: - 输入

    private var composer: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 8) {
                Button {
                    if !clipboardText.isEmpty {
                        viewModel.input += (viewModel.input.isEmpty ? "" : "\n") + clipboardText
                    }
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("把剪贴板文字放进输入框")

                TextField("问点什么…", text: Binding(get: { viewModel.input },
                                                     set: { viewModel.input = $0 }),
                          axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...5)
                    .focused($inputFocused)
                    .padding(.vertical, 7)
                    .onSubmit { viewModel.sendCurrent() }

                if viewModel.isStreaming {
                    Button {
                        viewModel.stop()
                    } label: {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.secondary))
                    }
                    .buttonStyle(.plain)
                    .help("停止生成")
                } else {
                    Button {
                        viewModel.sendCurrent()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(viewModel.input.isEmpty ? Color.secondary.opacity(0.5) : Palette.ai))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help("发送（⌘↩）")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.02)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08)))

            HStack(spacing: 6) {
                Text("⌘↩ 发送 · Esc 关闭")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer()
                if let error = viewModel.errorText, viewModel.messages.isEmpty {
                    Text(error).font(.system(size: 10)).foregroundStyle(.red).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
    }

    // MARK: - 工具

    private var clipboardText: String {
        NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func sendTemplate(_ template: AIPromptTemplate) {
        let content = clipboardText
        if content.isEmpty {
            viewModel.input = template.instruction
            inputFocused = true
        } else {
            viewModel.ask(template, content: content)
        }
    }
}

import SwiftUI
import Translation

/// 系统翻译（Translation framework）：语言包由系统管理，不在 App 里塞模型
@available(macOS 15.0, *)
struct NativeTranslateView: View {
    let text: String
    let onReplace: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var targetID = "en"
    @State private var configuration: TranslationSession.Configuration?
    @State private var output = ""
    @State private var errorMessage: String?
    @State private var isTranslating = false

    private let languages: [(id: String, title: String)] = [
        ("zh-Hans", "中文"), ("en", "English"), ("ja", "日本語"), ("ko", "한국어")
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("系统翻译", systemImage: "character.bubble")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(PressFeedbackButtonStyle())
                    .foregroundStyle(.secondary)
            }

            Picker("", selection: $targetID) {
                ForEach(languages, id: \.id) { language in
                    Text(language.title).tag(language.id)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView {
                Text(output.isEmpty ? placeholder : output)
                    .font(.system(size: 14))
                    .foregroundStyle(output.isEmpty ? .secondary : .primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxHeight: .infinity)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.6)))

            HStack {
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(output, forType: .string)
                }
                .disabled(output.isEmpty)
                Spacer()
                Button("替换原文") {
                    onReplace(output)
                    dismiss()
                }
                .disabled(output.isEmpty)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(18)
        .frame(width: 480, height: 320)
        .onAppear(perform: start)
        .onChange(of: targetID) { _, _ in start() }
        .translationTask(configuration) { session in
            isTranslating = true
            defer { isTranslating = false }
            do {
                try await session.prepareTranslation()
                let response = try await session.translate(text)
                output = response.targetText
                errorMessage = nil
            } catch {
                errorMessage = "翻译失败：\(error.localizedDescription)"
            }
        }
    }

    private var placeholder: String {
        if isTranslating { return "正在翻译…" }
        return errorMessage ?? "选择目标语言"
    }

    private func start() {
        output = ""
        errorMessage = nil
        configuration = TranslationSession.Configuration(
            source: nil,
            target: Locale.Language(identifier: targetID)
        )
    }
}

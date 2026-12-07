import AppKit
import LinkPresentation
import SwiftUI
import PasteCore

/// 网页预览元数据缓存：同一个 URL 一个会话只抓一次，失败可手动重试。
@MainActor
final class LinkPreviewStore: ObservableObject {
    static let shared = LinkPreviewStore()

    @Published private(set) var metadata: [String: LPLinkMetadata] = [:]
    @Published private(set) var loading: Set<String> = []
    @Published private(set) var failed: Set<String> = []

    private var providers: [String: LPMetadataProvider] = [:]

    func load(_ url: URL) {
        let key = url.absoluteString
        guard metadata[key] == nil, !loading.contains(key), !failed.contains(key) else { return }

        loading.insert(key)
        let provider = LPMetadataProvider()
        provider.timeout = 10
        providers[key] = provider
        provider.startFetchingMetadata(for: url) { [weak self] metadata, _ in
            Task { @MainActor in
                guard let self else { return }
                self.providers[key] = nil
                self.loading.remove(key)
                if let metadata {
                    self.metadata[key] = metadata
                } else {
                    self.failed.insert(key)
                }
            }
        }
    }

    func retry(_ url: URL) {
        let key = url.absoluteString
        failed.remove(key)
        load(url)
    }

    func isLoading(_ url: URL) -> Bool { loading.contains(url.absoluteString) }
    func didFail(_ url: URL) -> Bool { failed.contains(url.absoluteString) }
    func cached(_ url: URL) -> LPLinkMetadata? { metadata[url.absoluteString] }
}

/// 系统 LinkPresentation 的原生链接卡（图标 / 标题 / 摘要 / 题图都由系统抓取和排版）
struct LinkPresentationView: NSViewRepresentable {
    let metadata: LPLinkMetadata

    func makeNSView(context: Context) -> LPLinkView {
        let view = LPLinkView(metadata: metadata)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ view: LPLinkView, context: Context) {
        view.metadata = metadata
    }
}

/// 链接预览内容：加载中 / 失败 / 富链接卡，下方保留完整 URL 与操作
struct LinkPreviewBody: View {
    let item: ClipItem
    let onCopy: () -> Void
    let onEdit: () -> Void

    @ObservedObject private var store = LinkPreviewStore.shared

    private var url: URL? {
        guard let text = item.urlString ?? item.text else { return nil }
        return URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let url {
                preview(url)
                HStack(spacing: 8) {
                    Text(url.absoluteString)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label("打开", systemImage: "arrow.up.right.square")
                    }
                    .controlSize(.small)
                    Button {
                        onCopy()
                    } label: {
                        Label("复制链接", systemImage: "doc.on.doc")
                    }
                    .controlSize(.small)
                    Button {
                        onEdit()
                    } label: {
                        Label("编辑", systemImage: "pencil")
                    }
                    .controlSize(.small)
                }
            } else {
                Text("链接地址无法解析")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: item.urlString) {
            if let url { store.load(url) }
        }
    }

    @ViewBuilder
    private func preview(_ url: URL) -> some View {
        if let metadata = store.cached(url) {
            LinkPresentationView(metadata: metadata)
                .frame(maxWidth: .infinity)
                // 只有站点图标时收紧高度，避免系统链接卡里出现大片空白
                .frame(height: metadata.imageProvider == nil ? 116 : 190)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else if store.didFail(url) {
            failedPlaceholder(url)
        } else {
            loadingPlaceholder(url)
        }
    }

    private func loadingPlaceholder(_ url: URL) -> some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            VStack(alignment: .leading, spacing: 3) {
                Text(url.host ?? url.absoluteString)
                    .font(.system(size: 14, weight: .semibold))
                Text("正在获取网页预览…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private func failedPlaceholder(_ url: URL) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "globe")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(url.host ?? url.absoluteString)
                    .font(.system(size: 14, weight: .semibold))
                Text("暂时拿不到网页信息，链接本身仍可用")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("重试") { store.retry(url) }
                .controlSize(.small)
        }
        .padding(18)
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}

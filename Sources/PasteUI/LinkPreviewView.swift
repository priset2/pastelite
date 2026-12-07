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

/// 紧凑链接卡：站点图标 + 标题 + 域名，有题图时用左侧小缩略图。
/// 不用 LPLinkView 铺满高度，避免只有图标或纯白题图的站点出现大片空白。
private struct LinkMetadataCard: View {
    let metadata: LPLinkMetadata
    let url: URL

    @State private var icon: NSImage?
    @State private var hero: NSImage?

    private var title: String {
        let value = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? (url.host ?? url.absoluteString) : value
    }

    var body: some View {
        HStack(spacing: 12) {
            thumbView
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Text(url.host ?? url.absoluteString)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
        )
        .onAppear(perform: loadImages)
    }

    @ViewBuilder
    private var thumbView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color(nsColor: .windowBackgroundColor))
            if let hero {
                Image(nsImage: hero)
                    .resizable()
                    .scaledToFill()
            } else if let icon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .padding(10)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 88, height: 60)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        )
    }

    private func loadImages() {
        load(metadata.iconProvider) { icon = $0 }
        load(metadata.imageProvider) { hero = $0 }
    }

    private func load(_ provider: NSItemProvider?, assign: @escaping (NSImage) -> Void) {
        guard let provider else { return }
        provider.loadObject(ofClass: NSImage.self) { object, _ in
            guard let image = object as? NSImage else { return }
            DispatchQueue.main.async { assign(image) }
        }
    }
}

/// 链接预览内容：加载中 / 失败 / 富链接卡，下方保留完整 URL 与操作
struct LinkPreviewBody: View {
    let item: ClipItem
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
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 8)
                    PillButton(title: "打开", symbol: "arrow.up.right.square") {
                        NSWorkspace.shared.open(url)
                    }
                    PillButton(title: "编辑", symbol: "pencil") {
                        onEdit()
                    }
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
            LinkMetadataCard(metadata: metadata, url: url)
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

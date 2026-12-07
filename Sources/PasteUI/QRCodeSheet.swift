import AppKit
import SwiftUI
import PasteInfra

/// 二维码弹层：把文本 / 链接做成二维码，手机扫一下就能带走，不用隔空投送也不用发消息
struct QRCodeSheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    /// 展示边长（点）。二维码本身按 480 像素生成，缩小显示时边缘依然锐利
    private let side: CGFloat = 260

    var body: some View {
        VStack(spacing: 16) {
            Text("用手机扫码带走")
                .font(.system(size: 14, weight: .semibold))
            if let image = QRCode.generate(text) {
                Image(nsImage: NSImage(cgImage: image, size: NSSize(width: side, height: side)))
                    .interpolation(.none)
                    .resizable()
                    .frame(width: side, height: side)
                    // 四周留白由生成器保证；这里再垫一层白底，深色模式下也扫得出来
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                    .accessibilityLabel("二维码，内容：\(text)")
            } else {
                Text("内容太长，放不进一张二维码")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .frame(width: side, height: side)
            }
            Text(text.count > 80 ? String(text.prefix(80)) + "…" : text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
            HStack(spacing: 10) {
                Button("复制图片") { copyImage() }
                    .disabled(image == nil)
                Button("存储为 PNG…") { saveImage() }
                    .disabled(image == nil)
                Button("好") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 360)
    }

    private var image: CGImage? {
        QRCode.generate(text)
    }

    private func copyImage() {
        guard let image else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([NSImage(cgImage: image, size: NSSize(width: side, height: side))])
    }

    private func saveImage() {
        guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { return }
        let panel = NSSavePanel()
        panel.title = "存储二维码"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "PasteLite-二维码.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try png.write(to: url, options: .atomic)
        } catch {
            let alert = NSAlert(error: error)
            alert.runModal()
        }
    }
}

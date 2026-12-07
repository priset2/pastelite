import CoreImage
import Foundation
import Vision

/// 二维码的生成（Core Image）与识别（Vision），不引第三方库。
public enum QRCode {
    /// 生成一张二维码位图。`pixelSize` 是整图边长（含四周留白），模块边缘保持锐利。
    public static func generate(_ text: String, pixelSize: Int = 480) -> CGImage? {
        guard !text.isEmpty, let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let code = filter.outputImage else { return nil }
        // 把原点挪到 (0, 0)，后面按模块数换算尺寸
        let extent = code.extent
        let normalized = code.transformed(by: CGAffineTransform(translationX: -extent.minX, y: -extent.minY))
        guard let modules = sharedContext.createCGImage(normalized, from: normalized.extent),
              modules.width > 0, modules.height > 0 else { return nil }

        // 每个模块占整数像素，四周留 4 个模块的静区
        let scale = max(1, pixelSize / (modules.width + 8))
        let side = (modules.width + 8) * scale
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .none
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.draw(modules, in: CGRect(x: scale * 4, y: scale * 4, width: modules.width * scale, height: modules.height * scale))
        guard let image = context.makeImage() else { return nil }
        return isInverted(image) ? inverted(image) : image
    }

    /// 识别图片里的二维码，返回读到的内容（可能不止一个）
    public static func scan(_ image: CGImage) async -> [String] {
        let once = ResumeOnce<[String]>()
        return await withCheckedContinuation { continuation in
            once.set(continuation)
            let request = VNDetectBarcodesRequest { request, _ in
                let payloads = (request.results as? [VNBarcodeObservation])?
                    .compactMap { $0.payloadStringValue } ?? []
                once.resume(with: payloads)
            }
            request.symbologies = [.qr]
            do {
                try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
            } catch {
                once.resume(with: [])
            }
        }
    }

    // MARK: - 内部

    private static let sharedContext = CIContext(options: [.useSoftwareRenderer: false])

    /// 有些环境的生成器输出是反色的（白模块黑底）。二维码左上角永远是浅色模块，拿它判断。
    private static func isInverted(_ image: CGImage) -> Bool {
        guard let pixel = pixel(of: image, at: CGPoint(x: 0, y: 0)) else { return false }
        return pixel.0 < 128
    }

    private static func pixel(of image: CGImage, at point: CGPoint) -> (UInt8, UInt8, UInt8)? {
        let x = max(0, min(image.width - 1, Int(point.x)))
        let y = max(0, min(image.height - 1, Int(point.y)))
        var data = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                       space: CGColorSpaceCreateDeviceRGB(),
                                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(y), width: CGFloat(image.width), height: CGFloat(image.height)))
        return (data[0], data[1], data[2])
    }

    private static func inverted(_ image: CGImage) -> CGImage? {
        guard let filter = CIFilter(name: "CIColorInvert") else { return nil }
        filter.setValue(CIImage(cgImage: image), forKey: kCIInputImageKey)
        guard let output = filter.outputImage else { return nil }
        return sharedContext.createCGImage(output, from: output.extent)
    }
}

/// 保证一个 continuation 只被恢复一次。
/// Vision 这类 API 在请求失败时可能先回调 completion handler、再让 `perform` 抛错，
/// 两处都 resume 会触发「continuation 被恢复多次」的运行时错误。
public final class ResumeOnce<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?
    private var value: Value?
    private var isDone = false

    public init() {}

    public func set(_ continuation: CheckedContinuation<Value, Never>) {
        lock.lock()
        defer { lock.unlock() }
        guard !isDone else {
            continuation.resume(returning: value!)
            return
        }
        self.continuation = continuation
    }

    public func resume(with value: Value) {
        lock.lock()
        defer { lock.unlock() }
        guard !isDone else { return }
        isDone = true
        self.value = value
        continuation?.resume(returning: value)
        continuation = nil
    }
}

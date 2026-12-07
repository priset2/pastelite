import AppKit
import Vision
import ImageIO
import PasteInfra

/// 用系统 Vision 做 OCR，不引第三方识别库
public enum ImageOCR {
    /// 从磁盘文件识别，供后台索引使用；不把整张图常驻在内存
    public static func recognizeFile(at url: URL) async -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return "" }
        return await recognize(image)
    }

    public static func recognize(_ image: CGImage) async -> String {
        // Vision 在请求失败时可能先回调 completion handler、再让 perform 抛错；
        // 两处都 resume 会触发「continuation 被恢复多次」的运行时错误，所以只认第一次
        let once = ResumeOnce<String>()
        return await withCheckedContinuation { continuation in
            once.set(continuation)
            let request = VNRecognizeTextRequest { request, _ in
                let lines = (request.results as? [VNRecognizedTextObservation])?
                    .compactMap { $0.topCandidates(1).first?.string } ?? []
                once.resume(with: lines.joined(separator: "\n"))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            // 先让 Vision 自己判断图里是什么语言（日文、繁体、英文截图才认得准），
            // 识别不出来时再按下面这个顺序试
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["zh-Hans", "en-US"]

            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do {
                try handler.perform([request])
            } catch {
                once.resume(with: "")
            }
        }
    }
}

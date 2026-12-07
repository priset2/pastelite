import AppKit
import SwiftUI
import Vision
import PasteCore
import PasteInfra

/// 图片工作台：系统 Quick Look 预览 + 裁剪 / 标注 / 调整大小 / 提取文字
struct ImageWorkbenchView: View {
    let item: ClipItem
    let onSave: (Data, Int, Int) -> Void
    let onCreateText: (String) -> Void

    private enum Mode { case browse, crop, annotate }

    @State private var image: NSImage?
    @State private var dirty = false
    @State private var mode: Mode = .browse

    @State private var crop = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
    @State private var cropStart: CGRect?

    @State private var annotations: [ImageAnnotation] = []
    @State private var draft: ImageAnnotation?
    @State private var annotationKind: ImageAnnotation.Kind = .pen
    @State private var annotationColor: Color = .red
    @State private var canvasSize: CGSize = .zero

    @State private var showResize = false
    @State private var resizeWidth = ""
    @State private var resizeHeight = ""
    @State private var keepAspect = true

    @State private var showOCR = false
    @State private var ocrRunning = false
    @State private var ocrText = ""

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                imageArea
                if showOCR { ocrOverlay }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if mode == .crop {
                bar {
                    Text("拖拽选框裁剪").font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                    Button("取消") { mode = .browse }
                    Button("应用裁剪") { applyCrop() }.buttonStyle(.borderedProminent)
                }
            } else if mode == .annotate {
                annotationBar
            } else {
                mainBar
            }
        }
        .task(id: item.imageFileName) { load() }
        .onChange(of: item.imageFileName) { _, _ in dirty = false }
        .popover(isPresented: $showResize, arrowEdge: .bottom) { resizeForm }
    }

    // MARK: - 预览

    @ViewBuilder
    private var imageArea: some View {
        if let image {
            GeometryReader { geo in
                let fitted = Self.fittedRect(image.size, in: geo.size)
                ZStack {
                    if mode == .browse && !dirty {
                        if let url = fileURL, FileManager.default.fileExists(atPath: url.path) {
                            QuickLookImageView(url: url)
                                .frame(width: fitted.width, height: fitted.height)
                                .position(x: fitted.midX, y: fitted.midY)
                        } else {
                            imageView(image, fitted)
                        }
                    } else {
                        imageView(image, fitted)
                    }

                    if mode == .crop {
                        cropOverlay(fitted: fitted, container: geo.size)
                    }
                    if mode == .annotate {
                        annotationCanvas(fitted: fitted)
                    }
                }
                .onAppear { canvasSize = geo.size }
                .onChange(of: geo.size) { _, size in canvasSize = size }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func imageView(_ image: NSImage, _ fitted: CGRect) -> some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: fitted.width, height: fitted.height)
            .position(x: fitted.midX, y: fitted.midY)
    }

    // MARK: - 裁剪

    private func cropOverlay(fitted: CGRect, container: CGSize) -> some View {
        let rect = CGRect(x: fitted.minX + crop.minX * fitted.width,
                          y: fitted.minY + crop.minY * fitted.height,
                          width: crop.width * fitted.width,
                          height: crop.height * fitted.height)
        return ZStack(alignment: .topLeading) {
            Path { path in
                path.addRect(CGRect(origin: .zero, size: container))
                path.addRect(rect)
            }
            .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
            .allowsHitTesting(false)

            Rectangle()
                .strokeBorder(Color.white, lineWidth: 1.2)
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .allowsHitTesting(false)

            // 三分线
            Path { path in
                for i in 1...2 {
                    let x = rect.minX + rect.width * CGFloat(i) / 3
                    path.move(to: CGPoint(x: x, y: rect.minY))
                    path.addLine(to: CGPoint(x: x, y: rect.maxY))
                    let y = rect.minY + rect.height * CGFloat(i) / 3
                    path.move(to: CGPoint(x: rect.minX, y: y))
                    path.addLine(to: CGPoint(x: rect.maxX, y: y))
                }
            }
            .stroke(Color.white.opacity(0.4), lineWidth: 0.6)
            .allowsHitTesting(false)

            Rectangle()
                .fill(Color.clear)
                .contentShape(Rectangle())
                .frame(width: rect.width, height: rect.height)
                .position(x: rect.midX, y: rect.midY)
                .gesture(moveGesture(fitted: fitted))

            ForEach(Corner.allCases, id: \.self) { corner in
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().strokeBorder(Color.black.opacity(0.25), lineWidth: 1))
                    .frame(width: 12, height: 12)
                    .position(corner.point(in: rect))
                    .gesture(resizeGesture(corner, fitted: fitted))
            }
        }
    }

    private enum Corner: CaseIterable {
        case topLeft, topRight, bottomLeft, bottomRight
        func point(in rect: CGRect) -> CGPoint {
            switch self {
            case .topLeft: return CGPoint(x: rect.minX, y: rect.minY)
            case .topRight: return CGPoint(x: rect.maxX, y: rect.minY)
            case .bottomLeft: return CGPoint(x: rect.minX, y: rect.maxY)
            case .bottomRight: return CGPoint(x: rect.maxX, y: rect.maxY)
            }
        }
    }

    private func moveGesture(fitted: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { value in
                if cropStart == nil { cropStart = crop }
                guard let start = cropStart else { return }
                let dx = value.translation.width / fitted.width
                let dy = value.translation.height / fitted.height
                crop.origin.x = min(max(start.origin.x + dx, 0), 1 - start.width)
                crop.origin.y = min(max(start.origin.y + dy, 0), 1 - start.height)
            }
            .onEnded { _ in cropStart = nil }
    }

    private func resizeGesture(_ corner: Corner, fitted: CGRect) -> some Gesture {
        DragGesture()
            .onChanged { value in
                if cropStart == nil { cropStart = crop }
                guard let start = cropStart else { return }
                let dx = value.translation.width / fitted.width
                let dy = value.translation.height / fitted.height
                var minX = start.minX, maxX = start.maxX
                var minY = start.minY, maxY = start.maxY
                switch corner {
                case .topLeft: minX += dx; minY += dy
                case .topRight: maxX += dx; minY += dy
                case .bottomLeft: minX += dx; maxY += dy
                case .bottomRight: maxX += dx; maxY += dy
                }
                let clampedMinX = min(max(minX, 0), maxX - 0.05)
                let clampedMinY = min(max(minY, 0), maxY - 0.05)
                let clampedMaxX = max(min(maxX, 1), clampedMinX + 0.05)
                let clampedMaxY = max(min(maxY, 1), clampedMinY + 0.05)
                crop = CGRect(x: clampedMinX, y: clampedMinY,
                              width: clampedMaxX - clampedMinX,
                              height: clampedMaxY - clampedMinY)
            }
            .onEnded { _ in cropStart = nil }
    }

    private func applyCrop() {
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        let rect = CGRect(x: crop.minX * CGFloat(cg.width),
                          y: crop.minY * CGFloat(cg.height),
                          width: crop.width * CGFloat(cg.width),
                          height: crop.height * CGFloat(cg.height)).integral
        guard let cropped = ImageEditing.cropped(image, to: rect) else { return }
        self.image = cropped
        annotations = []
        crop = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
        dirty = true
        mode = .browse
    }

    // MARK: - 标注

    private func annotationCanvas(fitted: CGRect) -> some View {
        Canvas { context, _ in
            for annotation in annotations {
                draw(annotation, in: &context, fitted: fitted)
            }
            if let draft {
                draw(draft, in: &context, fitted: fitted)
            }
        }
        .frame(width: fitted.width, height: fitted.height)
        .position(x: fitted.midX, y: fitted.midY)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let point = normalized(value.location, fitted: fitted)
                    if draft == nil {
                        draft = ImageAnnotation(kind: annotationKind, points: [point],
                                                color: annotationColor)
                    } else if annotationKind == .pen {
                        draft?.points.append(point)
                    } else {
                        draft?.points = [draft?.points.first ?? point, point]
                    }
                }
                .onEnded { _ in
                    if let draft { annotations.append(draft) }
                    draft = nil
                    dirty = true
                }
        )
    }

    private func normalized(_ point: CGPoint, fitted: CGRect) -> CGPoint {
        CGPoint(x: min(max((point.x - fitted.minX) / fitted.width, 0), 1),
                y: min(max((point.y - fitted.minY) / fitted.height, 0), 1))
    }

    private func draw(_ annotation: ImageAnnotation, in context: inout GraphicsContext, fitted: CGRect) {
        guard let first = annotation.points.first else { return }
        let lineWidth = max(2, fitted.width * 0.006)
        var path = Path()
        func point(_ p: CGPoint) -> CGPoint {
            CGPoint(x: fitted.minX + p.x * fitted.width, y: fitted.minY + p.y * fitted.height)
        }
        switch annotation.kind {
        case .pen:
            path.move(to: point(first))
            for p in annotation.points.dropFirst() { path.addLine(to: point(p)) }
        case .rect:
            guard let last = annotation.points.last else { return }
            path.addRect(CGRect(from: point(first), to: point(last)))
        case .arrow:
            guard let last = annotation.points.last else { return }
            let a = point(first), b = point(last)
            path.move(to: a); path.addLine(to: b)
            let angle = atan2(b.y - a.y, b.x - a.x)
            let head = lineWidth * 3.2
            for delta in [CGFloat.pi * 0.82, -CGFloat.pi * 0.82] {
                path.move(to: b)
                path.addLine(to: CGPoint(x: b.x + cos(angle + delta) * head,
                                         y: b.y + sin(angle + delta) * head))
            }
        }
        context.stroke(path, with: .color(annotation.color), lineWidth: lineWidth)
    }

    // MARK: - 工具栏

    private func bar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 8) { content() }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
    }

    private var mainBar: some View {
        bar {
            icon("rotate.left", "向左旋转") { rotate(false) }
            icon("rotate.right", "向右旋转") { rotate(true) }
            icon("arrow.left.and.right", "水平翻转") { flip() }
            Divider().frame(height: 14)
            icon("crop", "裁剪") { mode = .crop; showOCR = false }
            icon("pencil.tip.crop.circle", "标注") { mode = .annotate; showOCR = false }
            icon("arrow.up.left.and.arrow.down.right", "调整大小") { openResize() }
            icon("text.viewfinder", "提取文字") { runOCR() }
            if dirty {
                Divider().frame(height: 14)
                Button("还原") { restore() }.controlSize(.small)
                Button("保存") { save() }.controlSize(.small).buttonStyle(.borderedProminent)
            }
        }
    }

    private var annotationBar: some View {
        bar {
            icon("pencil", "画笔", active: annotationKind == .pen) { annotationKind = .pen }
            icon("arrow.up.right", "箭头", active: annotationKind == .arrow) { annotationKind = .arrow }
            icon("rectangle", "矩形", active: annotationKind == .rect) { annotationKind = .rect }
            Divider().frame(height: 14)
            ForEach([Color.red, .yellow, .blue], id: \.self) { color in
                Circle()
                    .fill(color)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(Color.primary.opacity(annotationColor == color ? 0.8 : 0.15), lineWidth: 2))
                    .onTapGesture { annotationColor = color }
            }
            Divider().frame(height: 14)
            icon("arrow.uturn.backward", "撤销") {
                if !annotations.isEmpty { annotations.removeLast(); dirty = true }
            }
            Button("完成") { mode = .browse }.controlSize(.small)
        }
    }

    private func icon(_ symbol: String, _ help: String, active: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 22, height: 20)
                .background(active ? Color.accentColor.opacity(0.18) : .clear,
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - 调整大小

    private func openResize() {
        guard let image, let size = ImageEditing.pixelSize(image) else { return }
        resizeWidth = "\(size.width)"
        resizeHeight = "\(size.height)"
        keepAspect = true
        showResize = true
    }

    private var resizeForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("调整大小").font(.system(size: 13, weight: .semibold))
            HStack {
                TextField("宽", text: $resizeWidth).frame(width: 70)
                    .onChange(of: resizeWidth) { _, _ in syncHeight() }
                Text("×")
                TextField("高", text: $resizeHeight).frame(width: 70)
                    .onChange(of: resizeHeight) { _, _ in syncWidth() }
                Text("px").foregroundStyle(.secondary)
            }
            Toggle("保持比例", isOn: $keepAspect)
            HStack {
                Spacer()
                Button("取消") { showResize = false }
                Button("应用") { applyResize() }.buttonStyle(.borderedProminent)
            }
        }
        .padding(14)
        .frame(width: 240)
    }

    private func syncHeight() {
        guard keepAspect, let image, let size = ImageEditing.pixelSize(image),
              let width = Int(resizeWidth), width > 0 else { return }
        let height = Int(Double(width) * Double(size.height) / Double(size.width))
        if resizeHeight != "\(height)" { resizeHeight = "\(height)" }
    }

    private func syncWidth() {
        guard keepAspect, let image, let size = ImageEditing.pixelSize(image),
              let height = Int(resizeHeight), height > 0 else { return }
        let width = Int(Double(height) * Double(size.width) / Double(size.height))
        if resizeWidth != "\(width)" { resizeWidth = "\(width)" }
    }

    private func applyResize() {
        guard let image, let width = Int(resizeWidth), let height = Int(resizeHeight),
              width > 0, height > 0,
              let resized = ImageEditing.resized(image, width: width, height: height) else { return }
        self.image = resized
        annotations = []
        showResize = false
        dirty = true
    }

    // MARK: - OCR

    private func runOCR() {
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        showOCR = true
        ocrRunning = true
        ocrText = ""
        Task.detached(priority: .userInitiated) {
            let text = await ImageOCR.recognize(cg)
            await MainActor.run {
                ocrText = text
                ocrRunning = false
            }
        }
    }

    private var ocrOverlay: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("提取文字").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button { showOCR = false } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            if ocrRunning {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if ocrText.isEmpty {
                Text("没有识别到文字").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    Text(ocrText).font(.system(size: 13)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Spacer()
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ocrText, forType: .string)
                }
                .disabled(ocrText.isEmpty)
                Button("存为文本卡片") {
                    onCreateText(ocrText)
                    showOCR = false
                }
                .disabled(ocrText.isEmpty)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .frame(maxWidth: 420, maxHeight: 220)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color(nsColor: .windowBackgroundColor).opacity(0.96)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color.white.opacity(0.2), lineWidth: 1))
        .shadow(color: .black.opacity(0.2), radius: 20, y: 8)
    }

    // MARK: - 变换与保存

    private func rotate(_ clockwise: Bool) {
        guard let image, let next = ImageEditing.rotated(image, clockwise: clockwise) else { return }
        self.image = next
        annotations = []
        dirty = true
    }

    private func flip() {
        guard let image, let next = ImageEditing.flippedHorizontally(image) else { return }
        self.image = next
        annotations = []
        dirty = true
    }

    private func restore() {
        load()
        dirty = false
        annotations = []
        crop = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84)
        mode = .browse
    }

    private func save() {
        guard let image else { return }
        let rendered = annotations.isEmpty ? image : Self.render(image, annotations: annotations)
        guard let final = rendered, let data = ImageEditing.pngData(final),
              let size = ImageEditing.pixelSize(final) else { return }
        onSave(data, size.width, size.height)
        self.image = final
        annotations = []
        dirty = false
    }

    private func load() {
        guard let name = item.imageFileName else { return }
        image = ImageEditing.loadFullImage(at: ImageStore(directory: AppPaths.images).url(for: name))
    }

    private var fileURL: URL? {
        item.imageFileName.map { ImageStore(directory: AppPaths.images).url(for: $0) }
    }

    // MARK: - 工具

    static func fittedRect(_ size: CGSize, in container: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0, container.width > 0, container.height > 0 else { return .zero }
        let scale = min(container.width / size.width, container.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: (container.width - width) / 2, y: (container.height - height) / 2,
                      width: width, height: height)
    }

    /// 把标注烧进图片：坐标是 0…1 的左上原点
    static func render(_ image: NSImage, annotations: [ImageAnnotation]) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let width = cg.width, height = cg.height
        guard let context = CGContext(
            data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let lineWidth = max(3, CGFloat(max(width, height)) * 0.006)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)

        func pixel(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x * CGFloat(width), y: (1 - p.y) * CGFloat(height))
        }

        for annotation in annotations {
            guard let first = annotation.points.first else { continue }
            let color = NSColor(annotation.color)
            context.setStrokeColor(color.cgColor)
            switch annotation.kind {
            case .pen:
                context.beginPath()
                context.move(to: pixel(first))
                for p in annotation.points.dropFirst() { context.addLine(to: pixel(p)) }
                context.strokePath()
            case .rect:
                guard let last = annotation.points.last else { continue }
                let a = pixel(first), b = pixel(last)
                context.stroke(CGRect(x: min(a.x, b.x), y: min(a.y, b.y),
                                      width: abs(a.x - b.x), height: abs(a.y - b.y)))
            case .arrow:
                guard let last = annotation.points.last else { continue }
                let a = pixel(first), b = pixel(last)
                context.beginPath()
                context.move(to: a)
                context.addLine(to: b)
                let angle = atan2(b.y - a.y, b.x - a.x)
                let head = lineWidth * 3.4
                for delta in [CGFloat.pi * 0.82, -CGFloat.pi * 0.82] {
                    context.move(to: b)
                    context.addLine(to: CGPoint(x: b.x + cos(angle + delta) * head,
                                                y: b.y + sin(angle + delta) * head))
                }
                context.strokePath()
            }
        }
        guard let result = context.makeImage() else { return nil }
        return NSImage(cgImage: result, size: NSSize(width: width, height: height))
    }
}

struct ImageAnnotation: Identifiable {
    enum Kind { case pen, arrow, rect }
    let id = UUID()
    var kind: Kind
    var points: [CGPoint]
    var color: Color
}

extension CGRect {
    init(from a: CGPoint, to b: CGPoint) {
        self.init(x: min(a.x, b.x), y: min(a.y, b.y),
                  width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
}

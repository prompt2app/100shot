import Cocoa
import CoreImage
import Vision

private struct LayerSubject {
    let image: CGImage
    let frame: CGRect
    var name: String? = nil

    func hits(_ point: CGPoint) -> Bool {
        guard frame.contains(point) else { return false }
        let pixel = CGRect(x: floor(point.x - frame.minX), y: CGFloat(image.height - 1) - floor(point.y - frame.minY), width: 1, height: 1)
        guard let sample = image.cropping(to: pixel) else { return false }
        var rgba = [UInt8](repeating: 0, count: 4)
        rgba.withUnsafeMutableBytes { storage in
            let format = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
            let ctx = CGContext(data: storage.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: format)
            ctx?.draw(sample, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return rgba[3] > 32
    }
}

private struct LayerDraft {
    let source: CGImage
    let subjects: [LayerSubject]
    let mask: CIImage
    let guide: Data

    static func make(from image: CGImage) throws -> LayerDraft {
        let input = CIImage(cgImage: image)
        let scale = min(1, 2048 / max(input.extent.width, input.extent.height))
        let size = CGSize(width: max(1, floor(input.extent.width * scale)), height: max(1, floor(input.extent.height * scale)))
        let context = CIContext()
        let scaled = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let source = context.createCGImage(scaled, from: CGRect(origin: .zero, size: size)) else {
            throw AIClient.APIError(message: L("无法读取要拆分的图片"))
        }
        let original = CIImage(cgImage: source)
        let rect = original.extent
        let handler = VNImageRequestHandler(cgImage: source)
        let request = VNGenerateForegroundInstanceMaskRequest()
        try handler.perform([request])
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw AIClient.APIError(message: L("没有识别到可移动的前景主体，试试主体轮廓更清晰的图片"))
        }
        let groups = observation.allInstances.prefix(5).map { IndexSet(integer: $0) }
        let rest = observation.allInstances.dropFirst(5)
        let selected = rest.isEmpty ? groups : groups + [IndexSet(rest)]
        let subjects = try selected.map { instances -> LayerSubject in
            let raw = try observation.generateScaledMaskForImage(forInstances: instances, from: handler)
            let mask = CIImage(cvPixelBuffer: raw).cropped(to: rect)
            let image = original.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: mask]).cropped(to: rect)
            guard let content = context.createCGImage(image, from: rect) else {
                throw AIClient.APIError(message: L("无法创建前景图层"))
            }
            return LayerSubject(image: content, frame: rect)
        }
        let fullMask = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
        return try makeGuide(source: source, subjects: subjects, mask: CIImage(cvPixelBuffer: fullMask), context: context)
    }

    static func design(from source: CGImage, elements: [AIClient.DesignElement]) throws -> LayerDraft {
        let context = CIContext()
        let input = CIImage(cgImage: source)
        let scale = min(1, 2048 / max(input.extent.width, input.extent.height))
        let scaled = input.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let source = context.createCGImage(scaled, from: CGRect(origin: .zero, size: CGSize(width: max(1, floor(scaled.extent.width)), height: max(1, floor(scaled.extent.height))))) else {
            throw AIClient.APIError(message: L("无法读取要拆分的图片"))
        }
        let original = CIImage(cgImage: source), rect = original.extent
        let w = rect.width, h = rect.height
        let handler = VNImageRequestHandler(cgImage: source)
        let text = VNRecognizeTextRequest()
        text.recognitionLanguages = ["zh-Hans", "en-US"]
        try? handler.perform([text])
        let lines = (text.results ?? []).map { $0.boundingBox.applying(CGAffineTransform(scaleX: w, y: h)).insetBy(dx: -4, dy: -4).integral.intersection(rect) }
        let black = CIImage(color: .black).cropped(to: rect)
        var combined = black
        var subjects: [LayerSubject] = []
        // 小元素先占用自己的像素，避免模型把大的装饰块排在前面吞掉图标或文字。
        func area(_ element: AIClient.DesignElement) -> Int {
            let b = element.box_2d
            guard b.count == 4, b.allSatisfy({ (0...1000).contains($0) }) else { return .max }
            return abs(b[2] - b[0]) * abs(b[3] - b[1])
        }
        for element in elements.sorted(by: { area($0) < area($1) }) {
            let b = element.box_2d
            guard ["text", "object"].contains(element.kind), b.count == 4, b.allSatisfy({ (0...1000).contains($0) }), b[0] < b[2], b[1] < b[3] else { continue }
            var box = CGRect(x: CGFloat(b[1]) * w / 1000, y: CGFloat(1000-b[2]) * h / 1000, width: CGFloat(b[3]-b[1]) * w / 1000, height: CGFloat(b[2]-b[0]) * h / 1000)
            if element.kind == "text", let line = lines.max(by: { overlap($0, box) < overlap($1, box) }), overlap(line, box) > 0.45 { box = line }
            box = box.insetBy(dx: -5, dy: -5).integral.intersection(rect)
            guard box.width >= 8, box.height >= 8, box.width * box.height < w * h * 0.9,
                  let crop = context.createCGImage(original, from: box),
                  let local = element.kind == "object" ? (colorMask(crop, text: false) ?? objectMask(crop)) : colorMask(crop, text: true) else { continue }
            let placed = local.transformed(by: CGAffineTransform(translationX: box.minX, y: box.minY)).composited(over: black)
            let exclusive = placed.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: combined.applyingFilter("CIColorInvert")]).cropped(to: rect)
            let masked = original.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: exclusive])
            let peak = exclusive.applyingFilter("CIAreaMaximum", parameters: [kCIInputExtentKey: CIVector(cgRect: box)])
            var sample = [UInt8](repeating: 0, count: 4)
            sample.withUnsafeMutableBytes { storage in
                guard let address = storage.baseAddress else { return }
                context.render(peak, toBitmap: address, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: nil)
            }
            guard sample[0] > 32, let content = context.createCGImage(masked, from: box) else { continue }
            let name = String(element.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
            subjects.append(LayerSubject(image: content, frame: box, name: name.isEmpty ? nil : name))
            combined = exclusive.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: combined]).cropped(to: rect)
        }
        guard !subjects.isEmpty else { throw AIClient.APIError(message: L("没有提取到可移动的设计元素，可改用按前景拆分")) }
        return try makeGuide(source: source, subjects: Array(subjects.reversed()), mask: combined, context: context)
    }

    private static func overlap(_ lhs: CGRect, _ rhs: CGRect) -> CGFloat {
        let i = lhs.intersection(rhs)
        guard !i.isEmpty else { return 0 }
        return i.width * i.height / (lhs.width * lhs.height + rhs.width * rhs.height - i.width * i.height)
    }

    private static func objectMask(_ crop: CGImage) -> CIImage? {
        let handler = VNImageRequestHandler(cgImage: crop)
        let req = VNGenerateForegroundInstanceMaskRequest()
        try? handler.perform([req])
        guard let result = req.results?.first, !result.allInstances.isEmpty,
              let raw = try? result.generateScaledMaskForImage(forInstances: result.allInstances, from: handler) else { return nil }
        return CIImage(cvPixelBuffer: raw)
    }

    /// 平面海报的文字和色块：按边缘采样估计底色，仅保留明显不同的原图像素。
    private static func colorMask(_ crop: CGImage, text: Bool) -> CIImage? {
        let w = crop.width, h = crop.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let rgb = CGColorSpaceCreateDeviceRGB()
        let drawn = pixels.withUnsafeMutableBytes { storage -> Bool in
            guard let ctx = CGContext(data: storage.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: rgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var samples: [[Int]] = [[], [], []]
        for (x, y) in [(0, 0), (w-1, 0), (0, h-1), (w-1, h-1), (w/2, 0), (w/2, h-1), (0, h/2), (w-1, h/2)] {
            for c in 0..<3 { samples[c].append(Int(pixels[(y*w+x)*4+c])) }
        }
        let base = samples.map { $0.sorted()[4] }
        var mask = [UInt8](repeating: 0, count: w * h)
        var count = 0
        for i in mask.indices {
            let distance = max(abs(Int(pixels[i*4])-base[0]), abs(Int(pixels[i*4+1])-base[1]), abs(Int(pixels[i*4+2])-base[2]))
            mask[i] = UInt8(clamping: (distance - (text ? 22 : 25)) * 5)
            if mask[i] > 128 { count += 1 }
        }
        guard count > max(8, mask.count / 100), count < mask.count * 95 / 100,
              let provider = CGDataProvider(data: Data(mask) as CFData),
              let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent) else { return nil }
        return CIImage(cgImage: image)
    }

    private static func makeGuide(source: CGImage, subjects: [LayerSubject], mask: CIImage, context: CIContext) throws -> LayerDraft {
        let original = CIImage(cgImage: source), rect = original.extent
        let mask = mask.clampedToExtent()
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 5])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 1.5]).cropped(to: rect)
        let marker = CIImage(color: CIColor(red: 1, green: 0, blue: 1)).cropped(to: rect)
        let marked = marker.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: original, kCIInputMaskImageKey: mask])
        guard let guideImage = context.createCGImage(marked, from: rect), let guide = Output.png(guideImage) else {
            throw AIClient.APIError(message: L("无法准备背景补全图片"))
        }
        return LayerDraft(source: source, subjects: subjects, mask: mask, guide: guide)
    }

    func background(with data: Data) throws -> CGImage {
        guard let fill = NSBitmapImageRep(data: data)?.cgImage else {
            throw AIClient.APIError(message: L("无法读取 AI 返回的背景图片"))
        }
        let input = CIImage(cgImage: fill)
        let original = CIImage(cgImage: source)
        let rect = original.extent
        let x = rect.width / input.extent.width, y = rect.height / input.extent.height
        guard abs(log(x / y)) < 0.33 else {
            throw AIClient.APIError(message: L("AI 返回的背景比例和原图差异太大，换一个支持原图比例的模型再试"))
        }
        let aligned = input.transformed(by: CGAffineTransform(scaleX: x, y: y))
        let composite = aligned.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: original, kCIInputMaskImageKey: mask])
        guard let background = CIContext().createCGImage(composite, from: rect) else {
            throw AIClient.APIError(message: L("无法合成补全的背景"))
        }
        return background
    }
}

private final class LayerCanvas: NSView {
    let background: CGImage
    let subjects: [LayerSubject]
    private var offsets: [CGPoint]
    var selected = 0 { didSet { needsDisplay = true } }
    var selectedLayerChanged: ((Int) -> Void)?
    private var lastPoint: CGPoint?

    init(background: CGImage, subjects: [LayerSubject]) {
        self.background = background
        self.subjects = subjects
        offsets = Array(repeating: .zero, count: subjects.count)
        super.init(frame: .zero)
        setAccessibilityLabel(L("图层画布"))
    }

    required init?(coder: NSCoder) { fatalError() }

    private var artboard: CGRect {
        let w = CGFloat(background.width), h = CGFloat(background.height)
        let scale = min(max(1, bounds.width - 32) / w, max(1, bounds.height - 32) / h)
        return CGRect(x: (bounds.width - w * scale) / 2, y: (bounds.height - h * scale) / 2, width: w * scale, height: h * scale)
    }

    private func drawArt(_ ctx: CGContext, into rect: CGRect) {
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.translateBy(x: rect.minX, y: rect.minY)
        ctx.scaleBy(x: rect.width / CGFloat(background.width), y: rect.height / CGFloat(background.height))
        ctx.draw(background, in: CGRect(x: 0, y: 0, width: background.width, height: background.height))
        for (subject, offset) in zip(subjects, offsets) {
            ctx.draw(subject.image, in: subject.frame.offsetBy(dx: offset.x, dy: offset.y))
        }
        ctx.restoreGState()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.17, alpha: 1).setFill()
        bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        drawArt(ctx, into: artboard)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let rect = artboard
        guard rect.contains(p) else { return }
        let scale = CGFloat(background.width) / rect.width
        let point = CGPoint(x: (p.x - rect.minX) * scale, y: (p.y - rect.minY) * scale)
        if let hit = subjects.indices.reversed().first(where: { i in
            subjects[i].hits(CGPoint(x: point.x - offsets[i].x, y: point.y - offsets[i].y))
        }) {
            selected = hit
            selectedLayerChanged?(hit)
        }
        lastPoint = p
    }

    override func mouseDragged(with event: NSEvent) {
        guard let lastPoint, offsets.indices.contains(selected) else { return }
        let p = convert(event.locationInWindow, from: nil)
        let scale = CGFloat(background.width) / artboard.width
        offsets[selected].x += (p.x - lastPoint.x) * scale
        offsets[selected].y += (p.y - lastPoint.y) * scale
        self.lastPoint = p
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) { lastPoint = nil }

    func resetSelected() {
        guard offsets.indices.contains(selected) else { return }
        offsets[selected] = .zero
        needsDisplay = true
    }

    func export() -> CGImage? {
        let w = background.width, h = background.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        drawArt(ctx, into: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }
}

private final class LayerListView: NSView {
    override var isFlipped: Bool { true }
}

final class AILayerWindow: NSWindow, NSWindowDelegate {
    private static var windows: [AILayerWindow] = []
    private var task: Task<Void, Never>?
    private var canvas: LayerCanvas?
    private var layerRows: [NSButton] = []
    private let message = NSTextField(wrappingLabelWithString: L("正在识别前景…"))

    static func open(_ source: CGImage, config: AIClient.Configuration) {
        let choose = NSAlert()
        choose.messageText = L("选择拆分方式")
        choose.informativeText = L("前景拆分适合人物和物体。设计元素拆分适合海报，可尝试拆出标题、图标和装饰。两种方式都使用 AI 补全背景；设计元素模式还会调用 Gemini 定位。")
        choose.addButton(withTitle: L("按前景拆分"))
        if config.provider == .gemini { choose.addButton(withTitle: L("按设计元素拆分")) }
        choose.addButton(withTitle: L("取消")).keyEquivalent = "\u{1b}"
        let choice = choose.runModal()
        let design = choice == .alertSecondButtonReturn && config.provider == .gemini
        guard choice == .alertFirstButtonReturn || design else { return }
        let window = AILayerWindow()
        windows.append(window)
        window.makeKeyAndOrderFront(nil)
        window.task = Task { @MainActor in
            do {
                var elements: [AIClient.DesignElement]?
                if design {
                    window.message.stringValue = L("正在用 Gemini 定位设计元素…")
                    guard let png = Output.png(source) else { throw AIClient.APIError(message: L("无法读取图片")) }
                    elements = try await AIClient.designElements(png: AIClient.limit(png, maxSide: 1536), config: config)
                }
                try Task.checkCancellation()
                let detected = elements
                let analysis = Task.detached(priority: .userInitiated) {
                    if let detected { return try LayerDraft.design(from: source, elements: detected) }
                    return try LayerDraft.make(from: source)
                }
                let draft = try await withTaskCancellationHandler { try await analysis.value } onCancel: { analysis.cancel() }
                try Task.checkCancellation()
                window.message.stringValue = L("正在用所选 AI 接口补全背景…")
                let data = try await AIClient.edit(png: draft.guide, prompt: "只修复图中亮品红色遮挡标记的区域，用周围背景自然补齐。不要保留或重画被遮挡的前景主体。其他区域和图片尺寸比例保持不变，不改变视角，不裁切，不加文字。只返回一张补全后的背景图。", width: draft.source.width, height: draft.source.height, config: config)
                try Task.checkCancellation()
                window.show(background: try draft.background(with: data), subjects: draft.subjects)
            } catch {
                if !Task.isCancelled { window.message.stringValue = error.localizedDescription }
            }
            window.task = nil
        }
    }

    private init() {
        let rect = NSRect(x: 0, y: 0, width: 820, height: 610)
        super.init(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        title = L("AI 图层编辑")
        appearance = NSAppearance(named: .darkAqua)
        isReleasedWhenClosed = false
        minSize = NSSize(width: 620, height: 420)
        delegate = self
        center()
        message.alignment = .center
        message.frame = NSRect(x: 48, y: rect.midY - 32, width: rect.width - 96, height: 64)
        message.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        contentView?.addSubview(message)
    }

    private func show(background: CGImage, subjects: [LayerSubject]) {
        guard let root = contentView else { return }
        message.removeFromSuperview()
        let canvas = LayerCanvas(background: background, subjects: subjects)
        let sidebarWidth: CGFloat = 190
        canvas.frame = NSRect(x: 12, y: 50, width: root.bounds.width - sidebarWidth - 36, height: root.bounds.height - 62)
        canvas.autoresizingMask = [.width, .height]
        root.addSubview(canvas)
        self.canvas = canvas
        let sidebar = NSView(frame: NSRect(x: canvas.frame.maxX + 12, y: 50, width: sidebarWidth, height: canvas.frame.height))
        sidebar.autoresizingMask = [.minXMargin, .height]
        sidebar.wantsLayer = true
        sidebar.layer?.backgroundColor = NSColor(white: 0.15, alpha: 1).cgColor
        sidebar.layer?.cornerRadius = 8
        root.addSubview(sidebar)

        let heading = NSTextField(labelWithString: LF("图层（%@）", "\(subjects.count + 1)"))
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.frame = NSRect(x: 12, y: sidebar.bounds.height - 29, width: 166, height: 18)
        heading.autoresizingMask = [.minYMargin]
        sidebar.addSubview(heading)
        let detail = NSTextField(labelWithString: LF("%@ 个可移动图层 · 1 个背景", "\(subjects.count)"))
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.frame = NSRect(x: 12, y: sidebar.bounds.height - 49, width: 166, height: 16)
        detail.autoresizingMask = [.minYMargin]
        sidebar.addSubview(detail)

        let scroll = NSScrollView(frame: NSRect(x: 8, y: 8, width: sidebarWidth - 16, height: sidebar.bounds.height - 66))
        scroll.autoresizingMask = [.height]
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        let rowHeight: CGFloat = 50
        let list = LayerListView(frame: NSRect(x: 0, y: 0, width: scroll.contentSize.width, height: CGFloat(subjects.count + 1) * rowHeight))
        scroll.documentView = list
        sidebar.addSubview(scroll)
        layerRows = subjects.indices.map { index in
            let row = layerRow(subjects[index].name ?? LF("前景 %@", "\(index + 1)"), image: subjects[index].image, width: list.bounds.width)
            row.frame.origin.y = CGFloat(subjects.count - 1 - index) * rowHeight
            row.tag = index
            row.target = self
            row.action = #selector(selectLayer(_:))
            list.addSubview(row)
            return row
        }
        let backgroundRow = layerRow(L("背景（固定）"), image: background, width: list.bounds.width)
        backgroundRow.frame.origin.y = CGFloat(subjects.count) * rowHeight
        backgroundRow.isEnabled = false
        list.addSubview(backgroundRow)
        canvas.selectedLayerChanged = { [weak self] in self?.updateLayerSelection($0) }
        updateLayerSelection(canvas.selected)

        let reset = NSButton(title: L("复位当前层"), target: self, action: #selector(resetLayer))
        reset.frame = NSRect(x: 12, y: 12, width: 102, height: 26)
        root.addSubview(reset)
        let help = NSTextField(labelWithString: L("点击图片或右侧列表选择前景，再拖动"))
        help.textColor = .secondaryLabelColor
        help.frame = NSRect(x: 124, y: 16, width: 270, height: 18)
        root.addSubview(help)
        let save = NSButton(title: L("保存合成图…"), target: self, action: #selector(saveComposite))
        save.frame = NSRect(x: root.bounds.maxX - 126, y: 12, width: 114, height: 26)
        save.autoresizingMask = [.minXMargin]
        root.addSubview(save)
    }

    private func layerRow(_ title: String, image: CGImage, width: CGFloat) -> NSButton {
        let row = NSButton(title: title, target: nil, action: nil)
        row.frame = NSRect(x: 0, y: 0, width: width, height: 46)
        row.bezelStyle = .push
        row.isBordered = false
        row.alignment = .left
        row.font = .systemFont(ofSize: 13)
        row.imagePosition = .imageLeft
        row.imageScaling = .scaleProportionallyDown
        let thumb = NSImage(size: NSSize(width: 50, height: 34), flipped: false) { rect in
            NSColor(white: 0.26, alpha: 1).setFill()
            rect.fill()
            let scale = min(rect.width / CGFloat(image.width), rect.height / CGFloat(image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            NSGraphicsContext.current?.cgContext.draw(image, in: NSRect(x: (rect.width - w) / 2, y: (rect.height - h) / 2, width: w, height: h))
            return true
        }
        row.image = thumb
        row.wantsLayer = true
        row.layer?.cornerRadius = 6
        return row
    }

    private func updateLayerSelection(_ index: Int) {
        for row in layerRows {
            row.layer?.backgroundColor = row.tag == index ? NSColor(srgbRed: 0.17, green: 0.35, blue: 0.57, alpha: 1).cgColor : NSColor.clear.cgColor
        }
    }

    @objc private func selectLayer(_ row: NSButton) {
        canvas?.selected = row.tag
        updateLayerSelection(row.tag)
    }
    @objc private func resetLayer() { canvas?.resetSelected() }
    @objc private func saveComposite() { if let image = canvas?.export() { Output.saveAs(image) } }

    func windowWillClose(_ notification: Notification) {
        task?.cancel()
        Self.windows.removeAll { $0 === self }
    }
}

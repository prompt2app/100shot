import Cocoa

/// 贴图：截图钉在屏幕最上层，可拖动、滚轮缩放、双击关闭
final class PinWindow: NSPanel, NSWindowDelegate {
    private static var open: [PinWindow] = []
    /// 屏幕上贴图的窗口号：截图时要把贴图拍进去，不能和本软件其他窗口一起排除
    static var visibleWindowNumbers: Set<Int> { Set(open.filter { $0.isVisible }.map { $0.windowNumber }) }
    let image: CGImage
    let scale: CGFloat
    private let baseSize: NSSize
    private var zoom: CGFloat = 1

    /// rect：希望显示的位置（全局坐标），图片按比例放进去
    static func pin(_ img: CGImage, scale: CGFloat, at rect: NSRect) {
        let full = NSSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        let k = min(1, rect.width / full.width, rect.height / full.height)
        let size = NSSize(width: full.width * k, height: full.height * k)
        let frame = NSRect(x: rect.minX, y: rect.maxY - size.height, width: size.width, height: size.height)
        let w = PinWindow(img, scale: scale, frame: frame)
        open.append(w)
        w.orderFrontRegardless()
        w.makeKey()
    }

    private init(_ img: CGImage, scale: CGFloat, frame: NSRect) {
        image = img
        self.scale = scale
        baseSize = frame.size
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = CaptureSession.current == nil ? PinWindow.topLevel : PinWindow.captureLevel
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        isMovableByWindowBackground = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        delegate = self
        let v = PinView(frame: NSRect(origin: .zero, size: frame.size))
        v.autoresizingMask = [.width, .height]
        v.owner = self
        contentView = v
    }

    override var canBecomeKey: Bool { true }

    // 程序坞在 20 层，.floating（3）会被它挡住，所以放到程序坞上面（21），仍在菜单栏（24）下面。
    // 截图遮罩也在 20 层，截图时先把贴图降回 .floating，不然活的贴图盖在遮罩上，挡住选区、点了会拖走贴图
    static let topLevel = NSWindow.Level(rawValue: 21)
    static let captureLevel = NSWindow.Level.floating
    static func setBelowCapture(_ below: Bool) {
        for w in open { w.level = below ? captureLevel : topLevel }
    }

    func setZoom(_ z: CGFloat, around p: NSPoint) {
        let nz = min(max(z, 0.2), 5)
        let old = frame
        let size = NSSize(width: baseSize.width * nz, height: baseSize.height * nz)
        // 以鼠标位置为中心缩放
        let rx = (p.x - old.minX) / old.width, ry = (p.y - old.minY) / old.height
        let origin = NSPoint(x: p.x - size.width * rx, y: p.y - size.height * ry)
        zoom = nz
        setFrame(NSRect(origin: origin, size: size), display: true)
    }
    var currentZoom: CGFloat { zoom }

    @objc func copyImage() { Output.copy(image, scale: scale); Toast.show(L("已复制")) }
    @objc func saveImage() { if let u = Output.save(image) { Toast.show(LF("已保存：%@", u.lastPathComponent)) } }
    @objc func ocrImage() { OCRWindow.recognize(image) }
    @objc func aiImage() { AIWindow.open(image, scale: scale) }
    @objc func resetZoom() { setZoom(1, around: NSPoint(x: frame.midX, y: frame.midY)) }
    @objc func closePin() { close() }

    override func keyDown(with event: NSEvent) {
        let cmd = event.modifierFlags.contains(.command)
        // Esc、退格（51）、Delete（117）都关掉贴图
        if [53, 51, 117].contains(event.keyCode) { close() }
        else if cmd, event.charactersIgnoringModifiers == "c" { copyImage() }
        else if cmd, event.charactersIgnoringModifiers == "s" { saveImage() }
        else if cmd, event.charactersIgnoringModifiers == "w" { close() }
        else { super.keyDown(with: event) }
    }

    func windowWillClose(_ notification: Notification) {
        PinWindow.open.removeAll { $0 === self }
    }
}

private final class PinView: NSView {
    weak var owner: PinWindow?
    private var hovering = false
    private var zoomLabelUntil = Date.distantPast

    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        guard let owner, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .high
        ctx.draw(owner.image, in: bounds)
        if hovering {
            NSColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 0.9).setStroke()
            let p = NSBezierPath(rect: bounds.insetBy(dx: 0.5, dy: 0.5))
            p.lineWidth = 1
            p.stroke()
        }
        if Date() < zoomLabelUntil {
            let s = "\(Int((owner.currentZoom * 100).rounded()))%"
            let attr = NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: NSColor.white])
            let sz = attr.size()
            let r = NSRect(x: 6, y: bounds.height - sz.height - 12, width: sz.width + 12, height: sz.height + 6)
            NSColor(white: 0, alpha: 0.6).setFill()
            NSBezierPath(roundedRect: r, xRadius: 4, yRadius: 4).fill()
            attr.draw(at: NSPoint(x: r.minX + 6, y: r.minY + 3))
        }
    }

    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { owner?.close(); return }
        window?.performDrag(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let owner else { return }
        let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY / 200 : event.scrollingDeltaY / 20
        owner.setZoom(owner.currentZoom * (1 + dy), around: NSEvent.mouseLocation)
        zoomLabelUntil = Date().addingTimeInterval(0.8)
        needsDisplay = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in self?.needsDisplay = true }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let owner else { return nil }
        let m = NSMenu()
        m.addItem(withTitle: L("复制"), action: #selector(PinWindow.copyImage), keyEquivalent: "").target = owner
        m.addItem(withTitle: L("保存"), action: #selector(PinWindow.saveImage), keyEquivalent: "").target = owner
        m.addItem(withTitle: L("识别文字"), action: #selector(PinWindow.ocrImage), keyEquivalent: "").target = owner
        m.addItem(withTitle: L("AI 美化"), action: #selector(PinWindow.aiImage), keyEquivalent: "").target = owner
        m.addItem(withTitle: L("原始大小"), action: #selector(PinWindow.resetZoom), keyEquivalent: "").target = owner
        m.addItem(.separator())
        m.addItem(withTitle: L("关闭"), action: #selector(PinWindow.closePin), keyEquivalent: "").target = owner
        return m
    }
}

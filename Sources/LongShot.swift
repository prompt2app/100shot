import Carbon
import Cocoa
import ScreenCaptureKit

/// 长截图：框住区域后，自动（或手动）滚动，边截边拼
final class LongShotController: NSObject {
    static var current: LongShotController?

    private let screen: NSScreen
    private let rect: NSRect           // 屏幕内坐标
    private var filter: SCContentFilter?
    private let stitcher: Stitcher
    private var frameWindow: NSWindow?
    private var panel: NSPanel?
    private let statusLabel = NSTextField(labelWithString: "")
    private let hintLabel = NSTextField(labelWithString: "")
    private var autoButton: NSButton!
    private var timer: Timer?
    private var busy = false
    private var auto = false
    private var unchangedCount = 0
    private var noMatchCount = 0
    private var finished = false
    private var keyIDs: [UInt32] = []
    private var frameIndex = 0
    private var autoStarted: Date?
    private static let maxHeight = 60000
    private static let maxAutoSeconds: TimeInterval = 120

    private init(screen: NSScreen, rect: NSRect) {
        self.screen = screen
        self.rect = rect.integral
        self.stitcher = Stitcher(colorSpace: screen.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    static func start(screen: NSScreen, rect: NSRect) {
        guard current == nil else { return }
        let c = LongShotController(screen: screen, rect: rect)
        current = c
        Task { @MainActor in await c.begin() }
    }

    private var globalRect: NSRect { rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }

    @MainActor private func begin() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let id = Capturer.displayID(of: screen)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw NSError(domain: "100shot", code: 1) }
            let mine = content.applications.filter { $0.processID == getpid() }
            filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
        } catch {
            Toast.show("长截图启动失败：\(error.localizedDescription)", seconds: 3)
            LongShotController.current = nil
            return
        }
        LongShotLog.begin(rect: rect, screen: screen)
        showFrame()
        showPanel()
        // 长截图期间：Esc 取消、回车完成（任何地方按都有效，结束后自动解除）
        if let id = HotKeyCenter.shared.register(keyCode: kVK_Escape, modifiers: 0, { [weak self] in self?.cancelAction() }) { keyIDs.append(id) }
        if let id = HotKeyCenter.shared.register(keyCode: kVK_Return, modifiers: 0, { [weak self] in self?.finishAction() }) { keyIDs.append(id) }
        timer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in self?.tick() }
        tick()
    }

    // MARK: 界面

    private func showFrame() {
        let g = globalRect.insetBy(dx: -3, dy: -3)
        let w = NSWindow(contentRect: g, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true   // 让滚轮穿透到下面的页面
        w.level = .floating
        w.hasShadow = false
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = BorderView(frame: NSRect(origin: .zero, size: g.size))
        w.contentView = v
        w.orderFrontRegardless()
        frameWindow = w
    }

    private func showPanel() {
        let size = NSSize(width: 300, height: 92)
        let g = globalRect
        let sf = screen.visibleFrame
        var origin = NSPoint(x: g.maxX - size.width, y: g.minY - size.height - 10)
        if origin.y < sf.minY { origin.y = g.maxY + 10 }
        if origin.y + size.height > sf.maxY { origin = NSPoint(x: g.maxX + 10, y: g.maxY - size.height) }
        if origin.x + size.width > sf.maxX { origin.x = max(sf.minX, g.minX - size.width - 10) }
        origin.x = max(origin.x, sf.minX)

        let p = NSPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let bg = HUDPanel(frame: NSRect(origin: .zero, size: size))
        statusLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        statusLabel.textColor = .white
        statusLabel.frame = NSRect(x: 14, y: 62, width: 272, height: 18)
        hintLabel.font = .systemFont(ofSize: 11)
        hintLabel.textColor = NSColor(white: 0.75, alpha: 1)
        hintLabel.frame = NSRect(x: 14, y: 42, width: 272, height: 16)
        hintLabel.stringValue = "在框内滚动滚轮，或点「自动滚动」· Esc 退出"
        autoButton = NSButton(title: "自动滚动", target: self, action: #selector(toggleAuto))
        let done = NSButton(title: "完成", target: self, action: #selector(finishAction))
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelAction))
        done.keyEquivalent = "\r"
        for (i, b) in [autoButton!, cancel, done].enumerated() {
            b.bezelStyle = .rounded
            b.controlSize = .regular
            b.appearance = NSAppearance(named: .darkAqua)
            b.frame = NSRect(x: 10 + CGFloat(i) * 94, y: 8, width: 92, height: 30)
            bg.addSubview(b)
        }
        bg.addSubview(statusLabel)
        bg.addSubview(hintLabel)
        p.contentView = bg
        p.orderFrontRegardless()
        panel = p
        updateStatus()
    }

    private func updateStatus() {
        let h = stitcher.totalHeight
        statusLabel.stringValue = h == 0 ? "准备中…" : "长截图 · 已拼接 \(h) 像素高"
    }

    // MARK: 截图循环

    private func captureFrame() async -> CGImage? {
        guard let filter else { return nil }
        let cfg = SCStreamConfiguration()
        let scale = screen.backingScaleFactor
        // sourceRect 是显示器坐标（左上角原点，单位是点）
        cfg.sourceRect = CGRect(x: rect.minX, y: screen.frame.height - rect.maxY, width: rect.width, height: rect.height)
        cfg.width = Int(rect.width * scale)
        cfg.height = Int(rect.height * scale)
        cfg.showsCursor = false
        cfg.captureResolution = .best
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
    }

    private func tick() {
        guard !busy, !finished else { return }
        busy = true
        Task { @MainActor in
            defer { busy = false }
            if auto && stitcher.first != nil {
                if let t = autoStarted, Date().timeIntervalSince(t) > LongShotController.maxAutoSeconds {
                    finish()
                    return
                }
                // 鼠标离开框就暂停自动滚动，方便去点按钮
                guard globalRect.contains(NSEvent.mouseLocation) else {
                    hintLabel.stringValue = "已暂停：鼠标移回框内继续 · 回车完成 · Esc 退出"
                    return
                }
                scrollOnce()
                try? await Task.sleep(nanoseconds: 320_000_000)
            }
            guard !finished, let img = await captureFrame() else {
                LongShotLog.write("截图失败")
                return
            }
            let result = stitcher.add(img)
            LongShotLog.write("帧 \(img.width)x\(img.height) 结果 \(result) 总高 \(stitcher.totalHeight) \(stitcher.lastDebug)")
            if LongShotLog.saveFrames, let data = Output.png(img) {
                frameIndex += 1
                try? data.write(to: LongShotLog.dir.appendingPathComponent(String(format: "frame-%03d.png", frameIndex)))
            }
            switch result {
            case .unchanged:
                unchangedCount += 1
                if auto && unchangedCount >= 3 { finish(); return }
            case .noMatch:
                noMatchCount += 1
                hintLabel.stringValue = "滚得太快了，请往回滚一点"
            case .appended:
                unchangedCount = 0
                noMatchCount = 0
                hintLabel.stringValue = auto ? "自动滚动中，到底会自动结束" : "继续滚动，好了点「完成」"
            case .first, .sizeChanged:
                break
            }
            updateStatus()
            if stitcher.totalHeight >= LongShotController.maxHeight {
                Toast.show("已达到最大长度")
                finish()
            }
        }
    }

    private func scrollOnce() {
        let step = Int32(max(40, rect.height * 0.45))
        guard let ev = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -step, wheel2: 0, wheel3: 0) else { return }
        // 用鼠标当前位置发滚动，不能写别的位置，否则系统会把鼠标拽过去
        if let cur = CGEvent(source: nil)?.location { ev.location = cur }
        ev.post(tap: .cghidEventTap)
    }

    @objc private func toggleAuto() {
        if !auto && !Permission.accessibility {
            Permission.requestAccessibility()
            hintLabel.stringValue = "自动滚动需要「辅助功能」权限，也可以手动滚"
            return
        }
        auto.toggle()
        autoButton.title = auto ? "暂停" : "自动滚动"
        unchangedCount = 0
        autoStarted = auto ? Date() : nil
        if auto {
            // 滚动事件发给鼠标所在的窗口，先把鼠标移到框里
            let m = NSEvent.mouseLocation
            if !globalRect.contains(m) {
                let h0 = NSScreen.screens.first?.frame.maxY ?? 0
                CGWarpMouseCursorPosition(CGPoint(x: globalRect.midX, y: h0 - globalRect.midY))
            }
        }
    }

    @objc private func finishAction() { finish() }

    @objc private func cancelAction() {
        teardown()
    }

    private func teardown() {
        finished = true
        keyIDs.forEach { HotKeyCenter.shared.unregister($0) }
        keyIDs.removeAll()
        timer?.invalidate()
        timer = nil
        frameWindow?.orderOut(nil)
        panel?.orderOut(nil)
        frameWindow = nil
        panel = nil
        LongShotController.current = nil
    }

    private func finish() {
        guard !finished else { return }
        let img = stitcher.makeImage()
        let scale = screen.backingScaleFactor
        teardown()
        guard let img else { Toast.show("没有截到内容"); return }
        Output.copy(img, scale: scale)
        LongResultWindow.show(img, scale: scale)
    }
}

private final class BorderView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(rect: bounds.insetBy(dx: 1.5, dy: 1.5))
        p.lineWidth = 3
        p.setLineDash([8, 5], count: 2, phase: 0)
        NSColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 1).setStroke()
        p.stroke()
    }
}

/// 长截图结果预览
final class LongResultWindow: NSWindow, NSWindowDelegate {
    private static var open: [LongResultWindow] = []
    private let image: CGImage
    private let scale: CGFloat

    static func show(_ img: CGImage, scale: CGFloat) {
        let w = LongResultWindow(img, scale: scale)
        open.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        Toast.show("长截图已复制到剪贴板")
    }

    private init(_ img: CGImage, scale: CGFloat) {
        image = img
        self.scale = scale
        let pt = NSSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let width = min(max(pt.width, 360), vf.width * 0.6) + 20
        let height = min(pt.height + 60, vf.height * 0.9)
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        title = "长截图 \(img.width) × \(img.height)"
        isReleasedWhenClosed = false
        delegate = self
        center()

        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 50, width: width, height: height - 50))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(white: 0.2, alpha: 1)
        let fitW = min(pt.width, width - 20)
        let k = fitW / pt.width
        let iv = NSImageView(frame: NSRect(x: 0, y: 0, width: fitW, height: pt.height * k))
        iv.image = Output.nsImage(img, scale: scale)
        iv.imageScaling = .scaleProportionallyUpOrDown
        let doc = FlippedView(frame: iv.frame)
        doc.addSubview(iv)
        scroll.documentView = doc
        root.addSubview(scroll)

        var x: CGFloat = 12
        for (t, sel) in [("复制", #selector(copyAction)), ("保存", #selector(saveAction)), ("另存为…", #selector(saveAsAction)), ("贴到屏幕", #selector(pinAction)), ("AI 美化", #selector(aiAction))] {
            let b = NSButton(title: t, target: self, action: sel)
            b.bezelStyle = .rounded
            b.sizeToFit()
            b.frame.origin = NSPoint(x: x, y: 10)
            x += b.frame.width + 6
            root.addSubview(b)
        }
        contentView = root
    }

    @objc private func copyAction() { Output.copy(image, scale: scale); Toast.show("已复制") }
    @objc private func saveAction() { if let u = Output.save(image) { Toast.show("已保存：\(u.lastPathComponent)") } }
    @objc private func saveAsAction() { Output.saveAs(image) }
    @objc private func pinAction() {
        let c = NSEvent.mouseLocation
        let pt = NSSize(width: CGFloat(image.width) / scale, height: min(CGFloat(image.height) / scale, 600))
        PinWindow.pin(image, scale: scale, at: NSRect(x: c.x - pt.width / 2, y: c.y - pt.height / 2, width: pt.width, height: pt.height))
    }
    @objc private func aiAction() { AIWindow.open(image, scale: scale) }

    func windowWillClose(_ notification: Notification) {
        LongResultWindow.open.removeAll { $0 === self }
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}


/// 长截图运行记录：~/Library/Logs/百截/longshot.log（每次长截图覆盖），用来排查拼接问题
enum LongShotLog {
    static let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/百截")
    static var saveFrames: Bool { UserDefaults.standard.bool(forKey: "debugFrames") }
    private static var handle: FileHandle?

    static func begin(rect: NSRect, screen: NSScreen) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let old = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in old where f.lastPathComponent.hasPrefix("frame-") { try? FileManager.default.removeItem(at: f) }
        }
        let url = dir.appendingPathComponent("longshot.log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        write("开始 区域 \(rect) 屏幕 \(screen.frame) 缩放 \(screen.backingScaleFactor)")
    }

    static func write(_ s: String) {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        handle?.write("\(f.string(from: Date())) \(s)\n".data(using: .utf8)!)
    }
}

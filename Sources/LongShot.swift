import Carbon
import Cocoa
import ScreenCaptureKit

/// 长截图：框住区域后，自动（或手动）滚动，边截边拼
final class LongShotController: NSObject {
    static var current: LongShotController?

    private let screen: NSScreen
    private let rect: NSRect           // 屏幕内坐标
    private var filter: SCContentFilter?
    private var stitcher: Stitcher
    private var horizontal = false
    private var frameWindow: NSWindow?
    private var panel: NSPanel?
    private var previewWindow: NSWindow?
    private let previewView = NSImageView()
    private let previewLabel = NSTextField(labelWithString: "")
    private var lastPreview = Date.distantPast
    private let failView = FailMessageView()
    private var autoButton: PillButton!
    private var vRadio: PillButton!
    private var hRadio: PillButton!
    private var timer: Timer?
    private var busy = false
    private var auto = false
    private var unchangedCount = 0
    private var noMatchCount = 0
    private var finished = false
    private var keyIDs: [UInt32] = []
    private var frameIndex = 0
    private var autoStarted: Date?
    private var scrollMonitors: [Any] = []
    private var scrollLogged = 0
    private static let maxHeight = 60000
    private static let maxAutoSeconds: TimeInterval = 120

    private init(screen: NSScreen, rect: NSRect) {
        self.screen = screen
        self.rect = rect.integral
        self.stitcher = Stitcher(colorSpace: screen.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    /// 内部测试：自动滚动到底，结果存到日志目录 result.png，不弹窗
    private var testMode = false

    static func startTest(screen: NSScreen, rect: NSRect) {
        guard current == nil else { return }
        let c = LongShotController(screen: screen, rect: rect)
        c.testMode = true
        current = c
        Task { @MainActor in
            await c.begin()
            try? await Task.sleep(nanoseconds: 400_000_000)
            c.toggleAuto()
        }
    }

    static func start(screen: NSScreen, rect: NSRect) {
        guard current == nil else { return }
        let c = LongShotController(screen: screen, rect: rect)
        current = c
        Task { @MainActor in await c.begin() }
    }

    private var globalRect: NSRect { rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }

    @MainActor private func begin() async {
        // 先把边框、工具条、预览窗口都显示出来，再建截图过滤器：这样它们都在「排除自己」的名单里，不会被截进去
        showFrame()
        showPanel()
        do {
            // onScreenWindowsOnly 必须是 false：刚显示的窗口系统还没登记，只列在屏幕上的话 100shot 自己不在名单里，就排除不掉
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let id = Capturer.displayID(of: screen)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw NSError(domain: "100shot", code: 1) }
            let mine = content.applications.filter { $0.processID == getpid() }
            filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: [])
            LongShotLog.write("排除自己的程序：\(mine.count) 个")
        } catch {
            Toast.show(LF("长截图启动失败：%@", error.localizedDescription), seconds: 3)
            teardown()
            return
        }
        LongShotLog.begin(rect: rect, screen: screen)
        logWindows()
        // 记录滚轮事件去了哪：别的程序（正常）还是被 100shot 自己的窗口接住了
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in self?.logScroll(e, mine: false) }) { scrollMonitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel, handler: { [weak self] e in self?.logScroll(e, mine: true); return e }) { scrollMonitors.append(m) }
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
        failView.isHidden = true
        v.addSubview(failView)
        w.contentView = v
        w.orderFrontRegardless()
        frameWindow = w
    }

    /// 底部工具条：方向、自动滚动、编辑、分享、保存、取消、完成
    private func showPanel() {
        let bg = ToolbarBackground(frame: .zero)
        bg.appearance = NSAppearance(named: .aqua)
        var x: CGFloat = 16
        let h: CGFloat = 52
        func place(_ v: NSView, w: CGFloat, height: CGFloat = 24) {
            v.frame = NSRect(x: x, y: (h - height) / 2, width: w, height: height)
            bg.addSubview(v)
            x += w + 8
        }
        // 方向：灰色轨道里两个选项，选中的是白色小块
        let track = SegmentTrack(frame: .zero)
        place(track, w: 156, height: 32)
        vRadio = PillButton(title: L("竖向"), symbol: "arrow.up.and.down", style: .segment, target: self, action: #selector(directionChanged(_:)))
        hRadio = PillButton(title: L("横向"), symbol: "arrow.left.and.right", style: .segment, target: self, action: #selector(directionChanged(_:)))
        vRadio.frame = NSRect(x: 3, y: 3, width: 75, height: 26)
        hRadio.frame = NSRect(x: 78, y: 3, width: 75, height: 26)
        vRadio.selected = true
        track.addSubview(vRadio)
        track.addSubview(hRadio)
        x += 2
        autoButton = PillButton(title: L("自动滚动"), symbol: "play.fill", style: .accent, target: self, action: #selector(toggleAuto))
        place(autoButton, w: 104, height: 32)
        let sep = NSBox(frame: .zero)
        sep.boxType = .separator
        place(sep, w: 1, height: 26)
        func icon(_ name: String, _ tip: String, _ sel: Selector, _ color: NSColor = .labelColor) {
            let b = NSButton(frame: .zero)
            b.isBordered = false
            b.image = NSImage(systemSymbolName: name, accessibilityDescription: tip)?
                .withSymbolConfiguration(.init(pointSize: 17, weight: .regular))
            b.contentTintColor = color
            b.toolTip = tip
            b.target = self
            b.action = sel
            place(b, w: 30, height: 30)
        }
        icon("square.and.arrow.up", L("分享"), #selector(shareAction))
        icon("square.and.arrow.down", L("保存到文件夹"), #selector(saveAction))
        icon("xmark", L("取消（Esc）"), #selector(cancelAction), .systemRed)
        icon("checkmark", L("完成并复制（回车）"), #selector(finishAction), .systemGreen)
        x += 6
        let size = NSSize(width: x, height: h)
        bg.frame = NSRect(origin: .zero, size: size)

        let g = globalRect
        let sf = screen.visibleFrame
        var origin = NSPoint(x: g.maxX - size.width, y: g.minY - size.height - 8)
        if origin.y < sf.minY { origin.y = g.minY + 8 }   // 框贴着屏幕底：放到框里面的底部
        origin.x = min(max(origin.x, sf.minX + 4), sf.maxX - size.width - 4)

        let p = NSPanel(contentRect: NSRect(origin: origin, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.level = .floating
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = bg
        p.orderFrontRegardless()
        panel = p
        showPreview()
        updateStatus()
        if LongShotLog.saveFrames { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.snapshotUI() } }
    }

    /// 调试：把工具条、预览、失败提示画成图片存到日志目录
    private func snapshotUI() {
        func dump(_ v: NSView?, _ name: String) {
            guard let v, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: LongShotLog.dir.appendingPathComponent("ui-\(name).png"))
        }
        dump(panel?.contentView, "toolbar")
        let was = failView.isHidden
        showFail(true)
        dump(frameWindow?.contentView, "frame")
        if was { showFail(false) }
    }

    /// 右下角实时预览已经拼好的部分
    private func showPreview() {
        let g = globalRect
        let sf = screen.visibleFrame
        let pw: CGFloat = 220, ph: CGFloat = min(300, max(140, g.height * 0.55))
        var frame: NSRect
        if sf.maxX - g.maxX >= pw + 16 {
            frame = NSRect(x: g.maxX + 10, y: g.minY, width: pw, height: ph)   // 框右边有地方：放外面
        } else {
            frame = NSRect(x: g.maxX - pw - 12, y: g.minY + 12, width: pw, height: ph)   // 放框里右下角（截图时会排除掉自己的窗口）
        }
        frame.origin.y = max(frame.origin.y, sf.minY)
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .floating
        w.hasShadow = true
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let box = NSView(frame: NSRect(origin: .zero, size: frame.size))
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(white: 0.15, alpha: 0.92).cgColor
        box.layer?.cornerRadius = 8
        box.layer?.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
        box.layer?.borderWidth = 2
        previewView.frame = NSRect(x: 4, y: 22, width: frame.width - 8, height: frame.height - 26)
        previewView.imageScaling = .scaleProportionallyDown
        previewView.imageAlignment = .alignBottom
        box.addSubview(previewView)
        previewLabel.font = .systemFont(ofSize: 11)
        previewLabel.textColor = NSColor(white: 0.85, alpha: 1)
        previewLabel.alignment = .center
        previewLabel.frame = NSRect(x: 4, y: 3, width: frame.width - 8, height: 16)
        box.addSubview(previewLabel)
        w.contentView = box
        w.orderFrontRegardless()
        previewWindow = w
    }

    private func updatePreview(force: Bool = false) {
        guard force || Date().timeIntervalSince(lastPreview) > 0.3 else { return }
        lastPreview = Date()
        let rows = Int(CGFloat(stitcher.first?.width ?? 0) * 1.4)
        guard rows > 0, var img = stitcher.tailImage(maxRows: rows) else { return }
        if horizontal, let t = Stitcher.transpose(img, colorSpace: stitcher.colorSpace) { img = t }
        previewView.imageAlignment = horizontal ? .alignRight : .alignBottom
        previewView.image = Output.nsImage(img, scale: screen.backingScaleFactor)
    }

    private func updateStatus() {
        let h = stitcher.totalHeight
        previewLabel.stringValue = h == 0 ? L("准备中…") : (horizontal ? LF("已拼接 %@ 像素宽", "\(h)") : LF("已拼接 %@ 像素高", "\(h)"))
        // 已经拼进内容后不能再换方向
        let canSwitch = stitcher.bodyRows == 0
        vRadio?.isEnabled = canSwitch || vRadio.selected
        hRadio?.isEnabled = canSwitch || hRadio.selected
    }

    private func showFail(_ on: Bool, _ text: String = L("拼接失败，请回到中断处缓慢滚动屏幕")) {
        if on { failView.text = text }
        guard failView.isHidden == on || on else { return }
        if on, let v = frameWindow?.contentView {
            let size = failView.fit(v.bounds.width)
            failView.frame = NSRect(x: (v.bounds.width - size.width) / 2, y: (v.bounds.height - size.height) / 2, width: size.width, height: size.height)
        }
        failView.isHidden = !on
    }

    @objc private func directionChanged(_ b: NSButton) {
        let h = b === hRadio
        guard stitcher.bodyRows == 0 else { return }
        vRadio.selected = !h
        hRadio.selected = h
        guard h != horizontal, stitcher.bodyRows == 0 else { return }
        horizontal = h
        stitcher = Stitcher(colorSpace: stitcher.colorSpace)
        previewView.image = nil
        showFail(false)
        updateStatus()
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
                guard globalRect.contains(NSEvent.mouseLocation) else { return }
                if !recovering { scrollOnce() }
                try? await Task.sleep(nanoseconds: 320_000_000)
            }
            // 自动滚动时等画面停稳再拼（网页滚动有惯性、新内容有淡入动画）
            let captured = auto ? await captureStable() : await captureFrame()
            guard !finished, let shot = captured else {
                LongShotLog.write("截图失败")
                return
            }
            // 横向：把画面转置成竖向再拼
            let img = horizontal ? (Stitcher.transpose(shot, colorSpace: stitcher.colorSpace) ?? shot) : shot
            let result = stitcher.add(img)
            LongShotLog.write("帧 \(img.width)x\(img.height) 结果 \(result) 总高 \(stitcher.totalHeight) \(stitcher.lastDebug)")
            if LongShotLog.saveFrames {
                // 调试存帧放到后台，不拖慢截图
                frameIndex += 1
                let url = LongShotLog.dir.appendingPathComponent(String(format: "frame-%03d.png", frameIndex))
                DispatchQueue.global(qos: .utility).async { try? Output.png(shot)?.write(to: url) }
            }
            switch result {
            case .unchanged:
                if recovering { recovering = false; break }
                unchangedCount += 1
                showFail(false)
                if auto && unchangedCount >= 3 { finish(); return }
            case .noMatch:
                noMatchCount += 1
                // 还没拼进任何内容、也没自动滚过，页面自己变了（刚打开还在加载、开场动画）：换这一帧当开头
                if stitcher.bodyRows == 0 && (!auto || lastStep == 0) && noMatchCount >= 2 {
                    stitcher = Stitcher(colorSpace: stitcher.colorSpace)
                    stitcher.add(img)
                    noMatchCount = 0
                    LongShotLog.write("还没开始拼，页面自己变了，换这一帧当开头")
                    updatePreview(force: true)
                    break
                }
                if auto { overshoot(); break }
                // 偶尔一帧对不上（画面在加载）先不吓人，连续几帧才提示
                if noMatchCount >= 3 { showFail(true, L("拼接失败，请回到中断处缓慢滚动屏幕")) }
            case .backward:
                if auto && recovering {
                    // 退回到上一帧上方了，接下来小步往前就能接上
                    recovering = false
                    break
                }
                if auto {
                    backwardCount += 1
                    if backwardCount >= 2 { scrollSign = -scrollSign; backwardCount = 0; lastStep = 0; LongShotLog.write("自动滚动方向反了，掉头") }
                    break
                }
                showFail(true, horizontal ? L("页面往回翻了，请继续往右翻，接着往后截") : L("页面往回翻了，请继续往下翻，接着往后截"))
            case .appended(let px):
                if recovering { recovering = false; lastStep = 0 }
                calibrate(appendedPx: px)
                unchangedCount = 0
                noMatchCount = 0
                showFail(false)
                updatePreview()
            case .first:
                updatePreview(force: true)
            case .sizeChanged:
                break
            }
            updateStatus()
            if stitcher.totalHeight >= LongShotController.maxHeight {
                Toast.show(L("已达到最大长度"))
                finish()
            }
        }
    }

    /// 自动滚动的方向：开了「自然滚动」时，系统会把程序发出的滚动也反过来，所以要跟着反；
    /// 万一还是反了（检测到往回滚），自动掉头
    private lazy var scrollSign: Int32 = {
        let natural = UserDefaults(suiteName: ".GlobalPreferences")?.object(forKey: "com.apple.swipescrolldirection") as? Bool ?? true
        return natural ? 1 : -1
    }()
    private var backwardCount = 0

    /// 每次自动滚多少（滚轮单位）。不同程序对滚轮的放大倍数差很多（Chrome 会放大好几倍），
    /// 所以先小步试，再按实际滚动的距离调整，让每次大约滚 40% 屏
    private var autoStep: Double = 20
    private var lastStep: Int32 = 0

    /// 自动滚过头、正在往回找接得上的位置：这期间不往前滚
    private var recovering = false
    private var backStep: Int32 = 0

    /// 连续截两张一样才算停稳，最多等 1 秒（有一直在动的动画就不等了）
    @MainActor private func captureStable() async -> CGImage? {
        var prev = await captureFrame()
        for _ in 0..<6 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let cur = await captureFrame() else { return prev }
            if let p = prev, Stitcher.nearlySame(p, cur) { return cur }
            prev = cur
        }
        return prev
    }

    /// 拼上了：按实际滚动距离校准步长
    private func calibrate(appendedPx: Int) {
        guard auto, lastStep != 0 else { return }
        let target = (horizontal ? rect.width : rect.height) * screen.backingScaleFactor * 0.4
        let ratio = Double(appendedPx) / Double(abs(lastStep))
        if ratio > 0.01 { autoStep = min(600, max(4, target / ratio)) }
    }

    /// 自动滚过头、接不上了：只往回退（每次退半步），退到能接上或回到上一帧上方为止，再用更小的步子往前
    private func overshoot() {
        guard auto else { return }
        if !recovering {
            recovering = true
            backStep = -scrollSign * Int32(max(4, (autoStep / 2).rounded()))
            autoStep = max(4, autoStep / 2)
        }
        postScroll(backStep)
        lastStep = 0
        LongShotLog.write("自动滚过头了，往回退 \(abs(backStep))，之后步长 \(Int(autoStep))")
    }

    private func scrollOnce() {
        let v = scrollSign * Int32(autoStep.rounded())
        lastStep = v
        postScroll(v)
    }

    private func postScroll(_ v: Int32) {
        let step = v, hstep = v
        guard let ev = horizontal
            ? CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: 0, wheel2: hstep, wheel3: 0)
            : CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: step, wheel2: 0, wheel3: 0) else { return }
        // 用鼠标当前位置发滚动，不能写别的位置，否则系统会把鼠标拽过去
        if let cur = CGEvent(source: nil)?.location { ev.location = cur }
        ev.post(tap: .cghidEventTap)
    }

    @objc private func toggleAuto() {
        if !auto && !Permission.accessibility {
            Permission.requestAccessibility()
            Toast.show(L("自动滚动需要「辅助功能」权限，也可以手动滚"), seconds: 3)
            return
        }
        auto.toggle()
        autoButton.set(title: auto ? L("停止滚动") : L("自动滚动"), symbol: auto ? "stop.fill" : "play.fill", running: auto)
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

    private func logWindows() {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return }
        for w in list where (w[kCGWindowOwnerPID as String] as? Int32) == getpid() {
            LongShotLog.write("自己的窗口 层级 \(w[kCGWindowLayer as String] ?? "") 位置 \(w[kCGWindowBounds as String] ?? "") 透明度 \(w[kCGWindowAlpha as String] ?? "")")
        }
    }

    private func logScroll(_ e: NSEvent, mine: Bool) {
        guard scrollLogged < 40 else { return }
        scrollLogged += 1
        let p = NSEvent.mouseLocation
        let owner = mine ? "100shot 自己的窗口 \(e.window.map { String(describing: type(of: $0)) } ?? "")" : "别的程序"
        LongShotLog.write("滚轮 dy \(e.scrollingDeltaY) 自然滚动 \(e.isDirectionInvertedFromDevice) 阶段 \(e.phase.rawValue)/\(e.momentumPhase.rawValue) 鼠标 \(Int(p.x)),\(Int(p.y)) 去了 \(owner)")
    }

    private func teardown() {
        scrollMonitors.forEach { NSEvent.removeMonitor($0) }
        scrollMonitors.removeAll()
        finished = true
        keyIDs.forEach { HotKeyCenter.shared.unregister($0) }
        keyIDs.removeAll()
        timer?.invalidate()
        timer = nil
        frameWindow?.orderOut(nil)
        panel?.orderOut(nil)
        previewWindow?.orderOut(nil)
        frameWindow = nil
        panel = nil
        previewWindow = nil
        LongShotController.current = nil
    }

    /// 结束并取出拼好的图（横向的转回来）
    private func takeResult() -> CGImage? {
        guard !finished else { return nil }
        var img = stitcher.makeImage()
        if horizontal, let i = img { img = Stitcher.transpose(i, colorSpace: stitcher.colorSpace) }
        teardown()
        if img == nil { Toast.show(L("没有截到内容")) }
        return img
    }

    private func finish() {
        let scale = screen.backingScaleFactor
        let test = testMode
        guard let img = takeResult() else { return }
        if test {
            try? Output.png(img)?.write(to: LongShotLog.dir.appendingPathComponent("result.png"))
            LongShotLog.write("测试完成 \(img.width)x\(img.height)")
            return
        }
        Output.copy(img, scale: scale)
        LongResultWindow.show(img, scale: scale)
    }

    @objc private func saveAction() {
        guard let img = takeResult() else { return }
        if let u = Output.save(img) { Toast.show(LF("已保存：%@", u.lastPathComponent)) }
    }

    @objc private func shareAction() {
        let scale = screen.backingScaleFactor
        guard let img = takeResult() else { return }
        LongResultWindow.show(img, scale: scale, share: true)
    }
}

/// 工具条底色：白色圆角
private final class ToolbarBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10).fill()
        NSColor(white: 0, alpha: 0.12).setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 10, yRadius: 10).stroke()
    }
    override var mouseDownCanMoveWindow: Bool { true }
}

/// 分段按钮的灰色轨道
private final class SegmentTrack: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 0.93, alpha: 1).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}

/// 圆角胶囊按钮：.segment 是分段里的选项（选中为白底+阴影），.accent 是蓝色主按钮（运行中变红）
final class PillButton: NSButton {
    enum Style { case segment, accent }
    private let style: Style
    private var label: String
    private var symbol: String
    private var running = false
    private var hover = false
    var selected = false { didSet { needsDisplay = true } }

    init(title: String, symbol: String, style: Style, target: AnyObject?, action: Selector) {
        self.label = title
        self.symbol = symbol
        self.style = style
        super.init(frame: .zero)
        isBordered = false
        self.title = ""
        self.target = target
        self.action = action
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(title: String, symbol: String, running: Bool) {
        label = title; self.symbol = symbol; self.running = running
        needsDisplay = true
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }
    override func resetCursorRects() { if isEnabled { addCursorRect(bounds, cursor: .pointingHand) } }
    override var isEnabled: Bool { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        var fg: NSColor
        switch style {
        case .segment:
            if selected {
                NSGraphicsContext.saveGraphicsState()
                let sh = NSShadow()
                sh.shadowColor = NSColor(white: 0, alpha: 0.18)
                sh.shadowBlurRadius = 3
                sh.shadowOffset = NSSize(width: 0, height: -1)
                sh.set()
                NSColor.white.setFill()
                path.fill()
                NSGraphicsContext.restoreGraphicsState()
                fg = NSColor(white: 0.1, alpha: 1)
            } else {
                if hover && isEnabled { NSColor(white: 0, alpha: 0.05).setFill(); path.fill() }
                fg = NSColor(white: isEnabled ? 0.42 : 0.7, alpha: 1)
            }
        case .accent:
            let base = running ? NSColor(srgbRed: 0.93, green: 0.27, blue: 0.27, alpha: 1)
                               : NSColor(srgbRed: 0.04, green: 0.45, blue: 0.95, alpha: 1)
            (hover ? base.blended(withFraction: 0.12, of: .black) ?? base : base).setFill()
            path.fill()
            fg = .white
        }
        let font = NSFont.systemFont(ofSize: 13, weight: style == .accent || selected ? .semibold : .regular)
        let text = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: fg])
        let ts = text.size()
        var icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
        if let i = icon {
            let tinted = NSImage(size: i.size, flipped: false) { rect in
                i.draw(in: rect); fg.set(); rect.fill(using: .sourceAtop); return true
            }
            icon = tinted
        }
        let iw = icon?.size.width ?? 0
        let total = iw + (icon == nil ? 0 : 5) + ts.width
        var x0 = (bounds.width - total) / 2
        if let i = icon {
            i.draw(in: NSRect(x: x0, y: (bounds.height - i.size.height) / 2, width: i.size.width, height: i.size.height))
            x0 += iw + 5
        }
        text.draw(at: NSPoint(x: x0, y: (bounds.height - ts.height) / 2))
    }
}

/// 拼接失败时框中间的大字提示
private final class FailMessageView: NSView {
    private let label = NSTextField(labelWithString: L("拼接失败，请回到中断处缓慢滚动屏幕"))
    var text: String {
        get { label.stringValue }
        set { label.stringValue = newValue }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.08, alpha: 0.82).cgColor
        layer?.cornerRadius = 10
        label.textColor = .white
        label.alignment = .center
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError() }
    /// 按框的宽度定字号
    func fit(_ maxWidth: CGFloat) -> NSSize {
        let fs = max(13, min(26, maxWidth / 22))
        label.font = .systemFont(ofSize: fs, weight: .medium)
        label.sizeToFit()
        let size = NSSize(width: min(maxWidth - 20, label.frame.width + fs * 2), height: label.frame.height + fs * 1.2)
        label.frame = NSRect(x: (size.width - label.frame.width) / 2, y: (size.height - label.frame.height) / 2, width: label.frame.width, height: label.frame.height)
        return size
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

    private var shareButton: NSButton?

    static func show(_ img: CGImage, scale: CGFloat, share: Bool = false) {
        let w = LongResultWindow(img, scale: scale)
        open.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        if share {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { w.shareAction() }
        } else {
            Toast.show(L("长截图已复制到剪贴板"))
        }
    }

    private init(_ img: CGImage, scale: CGFloat) {
        image = img
        self.scale = scale
        let pt = NSSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        let vf = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1200, height: 800)
        let width = min(max(pt.width, 360), vf.width * 0.6) + 20
        let height = min(pt.height + 60, vf.height * 0.9)
        super.init(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        title = LF("长截图 %@ × %@", "\(img.width)", "\(img.height)")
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
        for (t, sel) in [(L("复制"), #selector(copyAction)), (L("保存"), #selector(saveAction)), (L("另存为…"), #selector(saveAsAction)), (L("贴到屏幕"), #selector(pinAction)), (L("分享…"), #selector(shareAction)), (L("AI 美化"), #selector(aiAction))] {
            let b = NSButton(title: t, target: self, action: sel)
            if sel == #selector(shareAction) { shareButton = b }
            b.bezelStyle = .rounded
            b.sizeToFit()
            b.frame.origin = NSPoint(x: x, y: 10)
            x += b.frame.width + 6
            root.addSubview(b)
        }
        contentView = root
    }

    @objc private func copyAction() { Output.copy(image, scale: scale); Toast.show(L("已复制")) }
    @objc private func saveAction() { if let u = Output.save(image) { Toast.show(LF("已保存：%@", u.lastPathComponent)) } }
    @objc private func saveAsAction() { Output.saveAs(image) }
    @objc private func pinAction() {
        let c = NSEvent.mouseLocation
        let pt = NSSize(width: CGFloat(image.width) / scale, height: min(CGFloat(image.height) / scale, 600))
        PinWindow.pin(image, scale: scale, at: NSRect(x: c.x - pt.width / 2, y: c.y - pt.height / 2, width: pt.width, height: pt.height))
    }
    @objc private func aiAction() { AIWindow.open(image, scale: scale) }
    @objc fileprivate func shareAction() {
        guard let data = Output.png(image), let b = shareButton else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(Output.fileName() + ".png")
        try? data.write(to: url)
        NSSharingServicePicker(items: [url]).show(relativeTo: b.bounds, of: b, preferredEdge: .maxY)
    }

    func windowWillClose(_ notification: Notification) {
        LongResultWindow.open.removeAll { $0 === self }
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}


/// 长截图运行记录：~/Library/Logs/100shot/longshot.log（每次长截图覆盖），用来排查拼接问题
enum LongShotLog {
    static let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/100shot")
    static var saveFrames: Bool { UserDefaults.standard.bool(forKey: "debugFrames") }
    private static var handle: FileHandle?

    static func begin(rect: NSRect, screen: NSScreen) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // 上一次的帧和日志挪到 prev-1（最多留 3 次），方便事后排查
        let fm = FileManager.default
        let prev = { (i: Int) in dir.appendingPathComponent("prev-\(i)") }
        try? fm.removeItem(at: prev(3))
        for i in stride(from: 2, through: 1, by: -1) { try? fm.moveItem(at: prev(i), to: prev(i + 1)) }
        if let old = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            let mine = old.filter { $0.lastPathComponent.hasPrefix("frame-") || $0.lastPathComponent == "longshot.log" }
            if !mine.isEmpty {
                try? fm.createDirectory(at: prev(1), withIntermediateDirectories: true)
                for f in mine { try? fm.moveItem(at: f, to: prev(1).appendingPathComponent(f.lastPathComponent)) }
            }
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

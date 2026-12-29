import Cocoa
import CoreImage

/// 截图入口带的意图：普通截图、选完直接识别文字 / 长截图 / 带壳，或直接截光标下的窗口
enum CaptureIntent { case normal, ocr, translate, longShot, shell, windowUnderMouse, record }

/// 画板：在当前屏幕上随手画，或者开一块空白黑板/白板
enum Board { case screen, blackboard, whiteboard }

enum Preselect { case none, lastRegion, fullScreenUnderMouse, fixedSize, rect(NSRect) }

// MARK: - 一次截图会话（每块屏幕一个遮罩窗口）

final class CaptureSession {
    static var current: CaptureSession?

    let intent: CaptureIntent
    var board: Board?
    private(set) var windows: [OverlayWindow] = []
    private(set) var views: [OverlayView] = []

    init(intent: CaptureIntent) { self.intent = intent }

    static func start(intent: CaptureIntent = .normal, preselect: Preselect = .none, board: Board? = nil) {
        guard current == nil, LongShotController.current == nil else { return }
        guard Permission.ensureScreenCapture() else { return }
        let session = CaptureSession(intent: intent)
        session.board = board
        current = session
        let pins = PinWindow.visibleWindowNumbers
        let winRects = Capturer.windowRects(pins: pins)
        Task { @MainActor in
            do {
                let shots = try await Capturer.captureAll(keeping: pins)
                session.present(shots: shots, windowRects: winRects, preselect: preselect)
            } catch {
                current = nil
                Toast.show(LF("截图失败：%@", error.localizedDescription), seconds: 3)
            }
        }
    }

    /// 画板：screen 是冻结当前屏幕直接在上面画；黑板/白板是一整块空白屏幕
    static func startBoard(_ board: Board) {
        if board == .screen { start(preselect: .fullScreenUnderMouse, board: .screen); return }
        guard current == nil, LongShotController.current == nil else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main!
        let scale = screen.backingScaleFactor
        let W = Int(screen.frame.width * scale), H = Int(screen.frame.height * scale)
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        let bg = board == .blackboard ? NSColor(srgbRed: 0.13, green: 0.20, blue: 0.17, alpha: 1) : NSColor(white: 0.99, alpha: 1)
        ctx.setFillColor(bg.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        guard let img = ctx.makeImage() else { return }
        let session = CaptureSession(intent: .normal)
        session.board = board
        current = session
        let shot = ScreenShot(screen: screen, displayID: Capturer.displayID(of: screen), image: img)
        session.present(shots: [shot], windowRects: [], preselect: .rect(screen.frame))
    }

    /// 打开电脑里的图片做标注：把图片放在一块深色「屏幕」中间，当作截图来编辑
    static func startEditing(image: CGImage) {
        guard current == nil, LongShotController.current == nil else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main!
        let scale = screen.backingScaleFactor
        let sw = screen.frame.width, sh = screen.frame.height
        var w = CGFloat(image.width) / scale, h = CGFloat(image.height) / scale
        let k = min(1, sw * 0.9 / w, (sh - 140) * 0.9 / h)
        w = (w * k).rounded(); h = (h * k).rounded()
        let rect = NSRect(x: ((sw - w) / 2).rounded(), y: ((sh - h) / 2 + 30).rounded(), width: w, height: h)
        let W = Int(sw * scale), H = Int(sh * scale)
        let cs = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: H))
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale))
        guard let composed = ctx.makeImage() else { return }
        let session = CaptureSession(intent: .normal)
        current = session
        let shot = ScreenShot(screen: screen, displayID: Capturer.displayID(of: screen), image: composed)
        session.present(shots: [shot], windowRects: [rect], preselect: .rect(rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY)))
    }

    private func present(shots: [ScreenShot], windowRects: [NSRect], preselect: Preselect) {
        let mouse = NSEvent.mouseLocation
        var keyView: OverlayView?
        for shot in shots {
            let f = shot.screen.frame
            let local = windowRects.compactMap { r -> NSRect? in
                let i = r.intersection(f)
                return i.isEmpty ? nil : i.offsetBy(dx: -f.minX, dy: -f.minY)
            }
            let win = OverlayWindow(screen: shot.screen)
            let view = OverlayView(shot: shot, windowRects: local, session: self)
            win.contentView = view
            windows.append(win)
            views.append(view)
            if NSMouseInRect(mouse, f, false) { keyView = view }
            switch preselect {
            case .lastRegion:
                if let last = Prefs.lastRegion, last.display == shot.displayID {
                    view.preselect(last.rect)
                    keyView = view
                }
            case .fullScreenUnderMouse:
                if NSMouseInRect(mouse, f, false) { view.preselect(view.bounds) }
            case .fixedSize:
                if NSMouseInRect(mouse, f, false) {
                    let w = CGFloat(Prefs.presetWidth) / shot.scale, h = CGFloat(Prefs.presetHeight) / shot.scale
                    let m = NSPoint(x: mouse.x - f.minX, y: mouse.y - f.minY)
                    var r = NSRect(x: m.x - w / 2, y: m.y - h / 2, width: w, height: h)
                    r.origin.x = min(max(r.origin.x, 0), max(0, f.width - w))
                    r.origin.y = min(max(r.origin.y, 0), max(0, f.height - h))
                    view.preselect(r)
                }
            case .rect(let g):
                if g.intersects(f) { view.preselect(g.offsetBy(dx: -f.minX, dy: -f.minY)); keyView = view }
            case .none: break
            }
        }
        PerfMonitor.context = "截图"
        PerfMonitor.log("打开截图界面：\(shots.count) 块屏幕 \(PerfMonitor.displaysDescription())")
        NSApp.activate(ignoringOtherApps: true)
        PinWindow.setBelowCapture(true)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        PerfMonitor.log("藏菜单栏：\(NSApp.presentationOptions.contains(.hideMenuBar))")
        for w in windows { w.updateLevel(forMouse: mouse); w.orderFrontRegardless() }
        let kv = keyView ?? views.first
        kv?.window?.makeKeyAndOrderFront(nil)
        kv?.window?.makeFirstResponder(kv)
        if let kv { focus(kv) }
        NSCursor.crosshair.set()
        if intent == .windowUnderMouse { kv?.captureHoveredWindow() }
        if let board { kv?.enterBoard(board) }
    }

    /// 只有尚未开始选区时，鼠标才能把预览切到另一块屏幕。
    var canSwitchScreen: Bool { views.allSatisfy(\.isIdle) }

    /// 某块屏幕开始选区后，其他屏幕回到旁观状态
    func focus(_ v: OverlayView) {
        for o in views where o !== v { o.setPassive(true) }
        v.setPassive(false)
    }

    func end() {
        PerfMonitor.log("关闭截图界面")
        PerfMonitor.context = "空闲"
        for w in windows {
            w.orderOut(nil)
            w.contentView = nil
        }
        windows.removeAll()
        views.removeAll()
        NSApp.presentationOptions = []
        CaptureSession.current = nil
        PinWindow.setBelowCapture(false)
    }
}

final class OverlayWindow: NSWindow {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        setFrame(screen.frame, display: false)
        // 刚好盖住菜单栏和程序坞；不能太高，否则输入法候选词、下拉菜单会被挡住
        // 和 QQ 截图一样：窗口放在菜单栏下面（20），截图时把菜单栏、程序坞藏起来。
        // 以前放在菜单栏上面（26），镜像外接屏时系统处理这种窗口更吃力，打字、动鼠标外接屏会卡
        level = OverlayWindow.normalLevel
        isOpaque = true
        backgroundColor = .black
        hasShadow = false
        isReleasedWhenClosed = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        animationBehavior = .none
        // 用标准 sRGB：截图本身是 sRGB，画布也是 sRGB，画字、贴图都不用逐像素转换色彩。
        // 设成屏幕自带的「Color LCD」配置时，打一个字重画要 20–40ms
        colorSpace = .sRGB
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    // 菜单栏虽然藏了，鼠标碰到屏幕顶边系统还是会把它滑出来，盖在遮罩上面（层级 24 > 20），
    // 从左上角拉选区时就点中了苹果菜单。所以鼠标靠近顶边时临时把遮罩提到菜单栏上面，离开再放回去，
    // 平时仍在菜单栏下面，镜像外接屏不卡。
    static let normalLevel = NSWindow.Level(rawValue: 20)
    static let aboveMenuBarLevel = NSWindow.Level(rawValue: 26)

    /// 按鼠标位置（屏幕坐标）调整层级；留出刘海屏菜单栏高度再多一点，有回差免得来回切
    func updateLevel(forMouse p: NSPoint) {
        guard let s = screen ?? NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) else { return }
        let band = max(40, s.safeAreaInsets.top + 10)
        let distToTop = frame.maxY - p.y
        let inside = p.x >= frame.minX && p.x <= frame.maxX && p.y >= frame.minY
        if inside && distToTop <= band {
            if level != Self.aboveMenuBarLevel { level = Self.aboveMenuBarLevel }
        } else if !inside || distToTop > band + 20 {
            if level != Self.normalLevel { level = Self.normalLevel }
        }
    }

    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .leftMouseDown:
            updateLevel(forMouse: NSEvent.mouseLocation)
        default: break
        }
        super.sendEvent(event)
    }
}

/// 用闭包绘制的小视图（放大镜、提示条、正在画的标注），坐标和父视图一致
final class ClosureView: NSView {
    var drawer: ((CGContext) -> Void)?
    var name = "视图"
    override var isFlipped: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.translateBy(x: -frame.minX, y: -frame.minY)
        PerfMonitor.measureDraw(name, frame.size) { drawer?(ctx) }
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - 截图编辑视图

final class OverlayView: NSView, NSTextFieldDelegate {
    enum Phase {
        case idle
        case creating(start: NSPoint)
        case pressing(start: NSPoint)
        case selected
        case moving(last: NSPoint)
        case resizing(handle: Int, orig: NSRect)
        case drawing(Annotation)
        case draggingAnno(Annotation, last: NSPoint)
        case erasing
    }

    let shot: ScreenShot
    weak var session: CaptureSession?
    private let windowRects: [NSRect]
    private let imageLayer = CALayer()
    private let holeLayer = CALayer()
    private let holeImage = CALayer()
    private let borderLayer = CAShapeLayer()
    private let handleLayer = CAShapeLayer()
    private let annoView = ClosureView()
    private let sizeTagView = ClosureView()

    private(set) var phase: Phase = .idle
    var isIdle: Bool { if case .idle = phase { return true }; return false }
    private(set) var selection: NSRect? {
        didSet { if selection != oldValue { barOrigin = nil; topBarOrigin = nil } }
    }
    private var hoverRect: NSRect?
    private var mouse = NSPoint.zero
    private var passive = false

    private var annotations: [Annotation] = []
    private var redoStack: [Annotation] = []
    /// 橡皮擦记录：每次拖动擦掉的标注和原来的位置，撤销时放回去
    private var eraseLog: [(batch: [(Annotation, Int)], count: Int)] = []
    private var eraseBatch: [(Annotation, Int)] = []
    private var tool: Tool = .none
    private var colorIndex = Prefs.colorIndex
    private var sizeIndex = Prefs.sizeIndex
    private var textStyle = TextStyle(rawValue: Prefs.textStyle) ?? .bold
    private var textFont = Prefs.textFont
    private var textSizeIndex = Prefs.textSizeIndex
    private var corner = CGFloat(Prefs.cornerRadius)
    private var shadowOn = Prefs.shadow
    private lazy var mosaicImage: CGImage? = makeMosaic()

    private var aiMode = false
    private var aiButton: IconButton?
    private let aiField = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 26))
    private var editField: NSTextField?
    private let liveView = ClosureView()
    private var liveAnno: Annotation?
    private let magView = ClosureView()
    private let hintView = ClosureView()
    private var editAnno: Annotation?

    private let toolbar = HUDPanel(frame: .zero)
    private let optionsBar = HUDPanel(frame: .zero)
    private let topBar = HUDPanel(frame: .zero)
    private let grip = DragGrip(tip: L("按住拖动工具条"))
    /// 用户把工具条拖到了哪里；选区一变就作废，回到自动位置
    private var barOrigin: NSPoint?
    private var topBarOrigin: NSPoint?
    private var toolButtons: [Tool: IconButton] = [:]
    private weak var shapeButton: IconButton?
    /// 「形状」按钮当前是哪种（记住上次用的）
    private var shapeTool: Tool = Tool(rawValue: UserDefaults.standard.integer(forKey: "shapeTool")).flatMap { [.rect, .ellipse, .diamond].contains($0) ? $0 : nil } ?? .rect
    static func shapeSymbol(_ t: Tool) -> String { t == .ellipse ? "circle" : t == .diamond ? "diamond" : "square" }
    private func syncToolButtons() {
        for (_, b) in toolButtons { b.isOn = false }
        toolButtons[tool]?.isOn = true
    }
    private var undoButton: IconButton!
    private var redoButton: IconButton!
    private let sizeLabel = hudLabel("0 × 0", size: 12)
    private let cornerSlider = NSSlider(value: 0, minValue: 0, maxValue: 40, target: nil, action: nil)
    private let cornerValue = hudLabel("0", size: 12)
    private let shadowCheck = NSButton(checkboxWithTitle: L("阴影"), target: nil, action: nil)

    init(shot: ScreenShot, windowRects: [NSRect], session: CaptureSession) {
        self.shot = shot
        self.windowRects = windowRects
        self.session = session
        super.init(frame: NSRect(origin: .zero, size: shot.screen.frame.size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // 背景：预先变暗的整屏截图，打开后再也不变
        imageLayer.contentsFormat = .RGBA8Uint
        holeImage.contentsFormat = .RGBA8Uint
        let shown = shot.image
        imageLayer.contents = OverlayView.dimmed(shown) ?? shown
        imageLayer.frame = bounds
        imageLayer.contentsGravity = .resize
        imageLayer.zPosition = -10
        layer?.addSublayer(imageLayer)
        // 选区：只有选区大小，里面放原图（不变暗）
        holeLayer.masksToBounds = true
        holeLayer.zPosition = -9
        holeLayer.isHidden = true
        holeImage.contents = shown
        holeImage.contentsGravity = .resize
        holeLayer.addSublayer(holeImage)
        layer?.addSublayer(holeLayer)
        let blue = NSColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 1).cgColor
        borderLayer.fillColor = nil
        borderLayer.strokeColor = blue
        borderLayer.zPosition = -7
        handleLayer.fillColor = blue
        handleLayer.strokeColor = NSColor.white.cgColor
        handleLayer.lineWidth = 1.5
        handleLayer.zPosition = -6
        layer?.addSublayer(borderLayer)
        layer?.addSublayer(handleLayer)
        CATransaction.commit()
        annoView.wantsLayer = true
        annoView.drawer = { [weak self] ctx in
            guard let self else { return }
            // 有马赛克标注才去生成整屏马赛克图（第一次生成要几十毫秒）
            let needMosaic = self.annotations.contains { $0.tool == .mosaic }
            let mosaic = needMosaic ? self.mosaicImage : nil
            for a in self.annotations where a !== self.liveAnno { a.draw(in: ctx, mosaic: mosaic, mosaicRect: self.bounds) }
        }
        addSubview(annoView)
        annoView.name = "标注"; liveView.name = "正在画"; magView.name = "放大镜"; hintView.name = "提示"; sizeTagView.name = "尺寸"
        sizeTagView.wantsLayer = true
        sizeTagView.drawer = { [weak self] ctx in self?.drawSizeTag(ctx) }
        addSubview(sizeTagView)
        buildToolbar()
        buildTopBar()
        liveView.wantsLayer = true
        magView.wantsLayer = true
        hintView.wantsLayer = true
        liveView.drawer = { [weak self] ctx in
            guard let self, let a = self.liveAnno else { return }
            a.draw(in: ctx, mosaic: a.tool == .mosaic ? self.mosaicImage : nil, mosaicRect: self.bounds)
            // 正在输入的文字外面画一圈虚线框（白底 + 深色虚线），什么背景上都能看清字会打在哪
            if a === self.editAnno {
                let r = a.hitBox.insetBy(dx: -4, dy: -3)
                let path = CGPath(roundedRect: r, cornerWidth: 3, cornerHeight: 3, transform: nil)
                ctx.saveGState()
                ctx.addPath(path); ctx.setLineWidth(3); ctx.setStrokeColor(NSColor(white: 1, alpha: 0.9).cgColor); ctx.strokePath()
                ctx.addPath(path); ctx.setLineWidth(1.2); ctx.setLineDash(phase: 0, lengths: [4, 3])
                ctx.setStrokeColor(NSColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 1).cgColor); ctx.strokePath()
                ctx.restoreGState()
            }
        }
        magView.drawer = { [weak self] ctx in self?.drawMagnifier(ctx) }
        hintView.drawer = { [weak self] ctx in self?.drawHint(ctx) }
        addSubview(liveView)
        addSubview(magView)
        addSubview(hintView)
        liveView.isHidden = true
        for v in [toolbar, optionsBar, topBar] {
            v.isHidden = true
            addSubview(v)
        }
        for v in [toolbar, optionsBar] { v.onDrag = { [weak self] d in self?.dragBars(d) } }
        topBar.onDrag = { [weak self] d in self?.dragTopBar(d) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited], owner: self))
        updateAux()
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var isFlipped: Bool { false }

    func setPassive(_ p: Bool) {
        passive = p
        if p {
            hoverRect = nil
            if selection == nil { phase = .idle }
        } else {
            // 遮罩已经显示，直接用当前光标位置预选，不等第一条 mouseMoved。
            mouse = convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil)
            updateHover()
        }
        refresh()
        updateAux()
    }

    func preselect(_ r: NSRect) {
        selection = r.intersection(bounds).integral
        phase = .selected
        layoutControls()
        refresh()
        updateAux()
    }

    // MARK: 工具栏

    private func buildToolbar() {
        // 矩形、椭圆、菱形合成一个「形状」按钮（下面选项条里切换）；直线就是箭头选「直线」样式
        let tools: [(Tool, String, String)] = [
            (shapeTool, OverlayView.shapeSymbol(shapeTool), L("形状（矩形 / 椭圆 / 菱形）")),
            (.arrow, "arrow.up.right", L("箭头 / 直线")),
            (.pen, "pencil.and.scribble", L("画笔")),
            (.text, "textformat", L("文字")),
            (.mosaic, "checkerboard.rectangle", L("马赛克")),
            (.number, "1.circle", L("序号")),
            (.eraser, "eraser", L("橡皮擦：拖过去就擦掉")),
        ]
        var views: [NSView] = [grip]
        for (t, sym, tip) in tools {
            let b = t == shapeTool ? IconButton(image: ToolIcons.shapes, tip: tip, target: self, action: #selector(toolClicked(_:)))
                                   : IconButton(symbol: sym, tip: tip, target: self, action: #selector(toolClicked(_:)))
            b.tag = t.rawValue
            toolButtons[t] = b
            if t == shapeTool { shapeButton = b }
            views.append(b)
        }
        views.append(separator())
        let pin = IconButton(symbol: "pin", tip: L("贴到屏幕"), target: self, action: #selector(pinAction))
        let ocr = IconButton(image: ToolIcons.ocr, tip: L("识别文字（OCR）"), target: self, action: #selector(ocrAction))
        let trans = IconButton(symbol: "translate", tip: L("截图翻译（系统自带翻译，离线免费）"), target: self, action: #selector(translateAction))
        let ai = IconButton(image: ToolIcons.ai, tip: L("AI 美化：说出需求，AI 帮你美化"), target: self, action: #selector(aiAction))
        aiButton = ai
        ai.tint = NSColor(srgbRed: 1, green: 0.8, blue: 0.3, alpha: 1)
        // 不常用的收进「更多」：长截图、录屏、带壳截图
        let more = IconButton(symbol: "ellipsis.circle", tip: L("更多：长截图、录屏、带壳截图"), target: self, action: #selector(moreAction(_:)))
        views += [pin, trans, ocr, ai, more, separator()]
        undoButton = IconButton(symbol: "arrow.uturn.backward", tip: L("撤销 ⌘Z"), target: self, action: #selector(undo))
        redoButton = IconButton(symbol: "arrow.uturn.forward", tip: L("重做 ⇧⌘Z"), target: self, action: #selector(redo))
        let save = IconButton(symbol: "square.and.arrow.down", tip: L("保存 ⌘S（按住 ⌥ 另存为）"), target: self, action: #selector(saveAction))
        let cancel = IconButton(symbol: "xmark", tip: L("取消 Esc"), pointSize: 16, target: self, action: #selector(cancelAction))
        cancel.tint = NSColor(srgbRed: 1, green: 0.35, blue: 0.3, alpha: 1)
        let done = IconButton(symbol: "checkmark", tip: L("完成并复制 ⏎"), pointSize: 17, target: self, action: #selector(doneAction))
        done.tint = NSColor(srgbRed: 0.25, green: 0.85, blue: 0.4, alpha: 1)
        views += [undoButton, redoButton, save, cancel, done]
        layoutRow(views, in: toolbar, height: 40)
        updateUndoButtons()
    }

    private func buildTopBar() {
        cornerSlider.target = self
        cornerSlider.action = #selector(cornerChanged)
        cornerSlider.doubleValue = Double(corner)
        cornerSlider.controlSize = .small
        cornerSlider.frame.size = NSSize(width: 110, height: 18)
        cornerValue.stringValue = "\(Int(corner))"
        cornerValue.frame.size.width = 22
        shadowCheck.target = self
        shadowCheck.action = #selector(shadowChanged)
        shadowCheck.state = shadowOn ? .on : .off
        shadowCheck.attributedTitle = NSAttributedString(string: L("阴影"), attributes: [.foregroundColor: NSColor(white: 0.92, alpha: 1), .font: NSFont.systemFont(ofSize: 12)])
        shadowCheck.sizeToFit()
        sizeLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        sizeLabel.frame.size.width = 88
        layoutRow([sizeLabel, hudLabel(L("圆角")), cornerSlider, cornerValue, shadowCheck], in: topBar, height: 30, padding: 10, spacing: 6)
    }

    private func rebuildOptionsBar() {
        if aiMode { buildAIBar(); return }
        guard tool != .none else { optionsBar.isHidden = true; return }
        var views: [NSView] = []
        if tool == .text {
            // 主题（样式按钮写上名字，见 StyleChip）：一键套用字体+样式+颜色+字号，选过的就是下次的默认
            let theme = UpPopUpButton(frame: NSRect(x: 0, y: 0, width: 130, height: 26), pullsDown: false)
            theme.appearance = NSAppearance(named: .darkAqua)
            let current = TextTheme.matching(style: textStyle, font: textFont, color: colorIndex, size: textSizeIndex)
            theme.addItem(withTitle: L("自定义"))
            theme.lastItem?.isHidden = current != nil
            for t in TextTheme.all {
                theme.addItem(withTitle: t.name)
                theme.lastItem?.image = t.preview()
                theme.lastItem?.title = ""
                theme.lastItem?.toolTip = t.name
            }
            theme.selectItem(at: current.map { $0 + 1 } ?? 0)
            theme.target = self
            theme.action = #selector(themeChanged(_:))
            theme.toolTip = L("文字主题")
            views.append(hudLabel(L("主题")))
            views.append(theme)
            views.append(separator())
            views.append(hudLabel(L("样式")))
            // 样式按钮排成上下两排（九宫格那样），工具条短一些
            let chips = TextStyle.allCases.map { s -> StyleChip in
                let chip = StyleChip(style: s, target: self, action: #selector(styleClicked(_:)))
                chip.plain = true
                chip.isOn = s == textStyle
                return chip
            }
            let cols = (chips.count + 1) / 2
            let cw: CGFloat = 52, ch: CGFloat = 20, gap: CGFloat = 3
            let grid = NSView(frame: NSRect(x: 0, y: 0, width: CGFloat(cols) * cw + CGFloat(cols - 1) * gap, height: ch * 2 + gap))
            for (i, chip) in chips.enumerated() {
                chip.frame = NSRect(x: CGFloat(i % cols) * (cw + gap), y: i < cols ? ch + gap : 0, width: cw, height: ch)
                grid.addSubview(chip)
            }
            views.append(grid)
            views.append(separator())
            let pop = UpPopUpButton(frame: NSRect(x: 0, y: 0, width: 120, height: 24), pullsDown: false)
            pop.controlSize = .small
            for (i, f) in Fonts.all.enumerated() {
                pop.addItem(withTitle: f.name)
                if let font = f.font(13) {
                    pop.item(at: i)?.attributedTitle = NSAttributedString(string: f.name, attributes: [.font: font])
                }
            }
            pop.selectItem(at: min(textFont, Fonts.all.count - 1))
            pop.target = self
            pop.action = #selector(fontChanged(_:))
            pop.appearance = NSAppearance(named: .darkAqua)
            views.append(pop)
            let seg = NSSegmentedControl(labels: Palette.textSizeNames, trackingMode: .selectOne, target: self, action: #selector(textSizeChanged(_:)))
            seg.controlSize = .small
            seg.selectedSegment = textSizeIndex
            seg.appearance = NSAppearance(named: .darkAqua)
            seg.sizeToFit()
            views.append(seg)
        } else {
            if tool == .eraser {
                views.append(hudLabel(L("按住拖过要擦的标注，⌘Z 可恢复")))
                layoutRow(views, in: optionsBar, height: 36, padding: 10, spacing: 4)
                optionsBar.isHidden = false
                return
            }
            if tool == .arrow {
                // 按钮上只画当前样式，名字在下拉里，省地方
                let pop = UpPopUpButton(frame: NSRect(x: 0, y: 0, width: 62, height: 24), pullsDown: false)
                pop.appearance = NSAppearance(named: .darkAqua)
                pop.controlSize = .small
                for h in ArrowHead.allCases {
                    pop.addItem(withTitle: h.name)
                    pop.lastItem?.image = h.icon
                }
                pop.imagePosition = .imageOnly
                pop.selectItem(at: ArrowHead(rawValue: Prefs.arrowHead)?.rawValue ?? 0)
                pop.toolTip = L("箭头样式")
                pop.target = self
                pop.action = #selector(arrowHeadChanged(_:))
                views += [pop, separator()]
            }
            if [.rect, .ellipse, .diamond].contains(tool) {
                let shapes: [Tool] = [.rect, .ellipse, .diamond]
                let seg = NSSegmentedControl(images: shapes.map { NSImage(systemSymbolName: OverlayView.shapeSymbol($0), accessibilityDescription: nil)! }, trackingMode: .selectOne, target: self, action: #selector(shapeChanged(_:)))
                seg.controlSize = .small
                seg.selectedSegment = shapes.firstIndex(of: tool) ?? 0
                seg.appearance = NSAppearance(named: .darkAqua)
                for (i, n) in [L("矩形"), L("椭圆"), L("菱形")].enumerated() { seg.setToolTip(n, forSegment: i) }
                seg.sizeToFit()
                views += [seg, separator()]
                views.append(hudLabel(L("填充")))
                let fillSeg = NSSegmentedControl(labels: [L("无"), L("淡色"), L("实心")], trackingMode: .selectOne, target: self, action: #selector(fillChanged(_:)))
                fillSeg.controlSize = .small
                fillSeg.selectedSegment = min(2, max(0, Prefs.fill))
                fillSeg.appearance = NSAppearance(named: .darkAqua)
                fillSeg.setToolTip(L("跟边框同色、调淡"), forSegment: 1)
                fillSeg.setToolTip(L("跟边框同色"), forSegment: 2)
                fillSeg.sizeToFit()
                views.append(fillSeg)
                views.append(separator())
            }
            if tool == .number {
                let seg = NSSegmentedControl(labels: NumberStyle.allCases.map(\.name), trackingMode: .selectOne, target: self, action: #selector(numberStyleChanged(_:)))
                seg.controlSize = .small
                seg.selectedSegment = Prefs.numberStyle
                seg.appearance = NSAppearance(named: .darkAqua)
                seg.sizeToFit()
                let b = NSButton(checkboxWithTitle: L("带文字"), target: self, action: #selector(numberTextChanged(_:)))
                b.state = Prefs.numberText ? .on : .off
                b.attributedTitle = NSAttributedString(string: L("带文字"), attributes: [.foregroundColor: NSColor(white: 0.92, alpha: 1), .font: NSFont.systemFont(ofSize: 12)])
                b.toolTip = L("放下序号后直接在旁边打字说明")
                b.sizeToFit()
                views += [seg, b, separator()]
            }
            let dots: [CGFloat] = [4, 7, 11]
            for (i, d) in dots.enumerated() {
                let b = SizeDot(dot: d, target: self, action: #selector(sizeClicked(_:)))
                b.tag = i
                b.isOn = i == sizeIndex
                views.append(b)
            }
        }
        if tool != .mosaic {
            views.append(separator())
            for (i, c) in Palette.colors.enumerated() {
                let dot = ColorDot(color: c, target: self, action: #selector(colorClicked(_:)))
                dot.tag = i
                dot.isOn = i == colorIndex
                views.append(dot)
            }
        }
        if tool.sketchable {
            // 透明度、手绘不常改，收进一个按钮；改过就变蓝，提醒现在不是默认效果
            let b = IconButton(symbol: "slider.horizontal.3", tip: L("透明度、手绘"), size: 26, pointSize: 13, target: self, action: #selector(lineOptions(_:)))
            if Prefs.sketch || Prefs.opacity < 0.99 { b.tint = NSColor(srgbRed: 0.35, green: 0.66, blue: 1, alpha: 1) }
            views += [separator(), b]
        }
        layoutRow(views, in: optionsBar, height: tool == .text ? 52 : 36, padding: 8, spacing: 4)
        optionsBar.isHidden = false
    }

    private func dragBars(_ d: CGVector) {
        let o = toolbar.frame.origin
        barOrigin = NSPoint(x: o.x + d.dx, y: o.y + d.dy)
        layoutControls()
        barOrigin = toolbar.frame.origin   // 顶到屏幕边就停住，往回拖马上能动
    }

    private func dragTopBar(_ d: CGVector) {
        let o = topBar.frame.origin
        topBarOrigin = NSPoint(x: o.x + d.dx, y: o.y + d.dy)
        layoutControls()
        topBarOrigin = topBar.frame.origin
    }

    /// 正在画的时候，压在选区上的工具条先隐去，松手再出来，免得挡住下面的内容
    private func setBarsFaded(_ faded: Bool) {
        for v in [toolbar, optionsBar, topBar] {
            let hide = faded && !v.isHidden && (selection?.intersects(v.frame) ?? false)
            v.alphaValue = hide ? 0 : 1
        }
    }

    private func layoutControls() {
        let show: Bool
        switch phase {
        case .selected, .drawing, .draggingAnno: show = selection != nil && session?.intent == .normal
        default: show = false
        }
        toolbar.isHidden = !show
        topBar.isHidden = !show
        if !show { optionsBar.isHidden = true; return }
        guard let s = selection else { return }
        if optionsBar.isHidden && (tool != .none || aiMode) { rebuildOptionsBar() }

        let gap: CGFloat = 8
        let tb = toolbar.frame.size
        var x = max(4, min(s.maxX - tb.width, bounds.width - tb.width - 4))
        let ob = optionsBar.isHidden ? 0 : optionsBar.frame.height + 6
        // 全屏应用可能临时显示菜单栏（或有刘海），工具条整组避开顶部。
        let ceiling = bounds.maxY - max(NSStatusBar.system.thickness, shot.screen.safeAreaInsets.top) - 4
        var y = s.minY - tb.height - gap
        var optionsBelow = true
        if y - ob < 4 {
            let above = s.maxY + gap
            if above + tb.height + ob <= ceiling {
                y = above
                optionsBelow = false
            } else {
                // 上下都不够，就把主工具栏和选项条一起放进选区内侧。
                y = s.minY + gap + ob
            }
        }
        if let o = barOrigin {
            x = max(4, min(o.x, bounds.width - tb.width - 4))
            y = o.y
            optionsBelow = y - ob >= 4   // 拖到最下面时选项条翻到上面
        }
        y = min(max(y, 4 + (optionsBelow ? ob : 0)), ceiling - tb.height - (optionsBelow ? 0 : ob))
        toolbar.setFrameOrigin(NSPoint(x: x, y: y))
        if !optionsBar.isHidden {
            let ow = optionsBar.frame.width
            let ox = max(4, min(x + tb.width - ow, bounds.width - ow - 4))
            let oy = optionsBelow ? y - optionsBar.frame.height - 6 : y + tb.height + 6
            optionsBar.setFrameOrigin(NSPoint(x: ox, y: oy))
        }

        sizeLabel.stringValue = "\(Int((s.width * shot.scale).rounded())) × \(Int((s.height * shot.scale).rounded()))"
        let t = topBar.frame.size
        x = min(max(4, s.minX), bounds.width - t.width - 4)
        // 和工具栏一样避开菜单栏那一条：选区顶到屏幕上边时放进选区里、菜单栏下面，
        // 不然和滑出来的菜单栏叠在一起，看着乱
        let inside = min(s.maxY, ceiling) - t.height - 6
        y = s.maxY + 6
        if y + t.height > ceiling { y = inside }
        // 别和工具栏重叠
        if NSRect(origin: NSPoint(x: x, y: y), size: t).intersects(toolbar.frame) { y = inside }
        if let o = topBarOrigin {
            x = max(4, min(o.x, bounds.width - t.width - 4))
            y = max(4, min(o.y, ceiling - t.height))
        }
        topBar.setFrameOrigin(NSPoint(x: x, y: y))
    }

    private func updateUndoButtons() {
        let canUndo = !annotations.isEmpty || !eraseLog.isEmpty
        undoButton?.isEnabled = canUndo
        redoButton?.isEnabled = !redoStack.isEmpty
        undoButton?.alphaValue = canUndo ? 1 : 0.4
        redoButton?.alphaValue = redoStack.isEmpty ? 0.4 : 1
    }

    // MARK: 工具栏动作

    /// 进入画板：直接拿起画笔；黑板默认白色粉笔，白板默认黑色
    func enterBoard(_ board: Board) {
        tool = .pen
        if board == .blackboard && [7, 3, 4].contains(colorIndex) { colorIndex = 6 }
        if board == .whiteboard && [6, 1].contains(colorIndex) { colorIndex = 7 }
        syncToolButtons()
        optionsBar.isHidden = true
        rebuildOptionsBar()
        layoutControls()
        updateCursor()
        Toast.show(board == .screen ? L("画板：随手画，回车复制，Esc 退出") : L("随手画，回车复制，Esc 退出"))
    }

    #if DEBUG_HOOKS
    /// 测试用：切到文字工具
    func testPickText() { if let b = toolButtons[.text] { toolClicked(b) } }
    func testPick(_ t: Tool) { if let b = toolButtons[t] { toolClicked(b) } }
    func testOpenOptions(_ popup: Bool) {
        if popup { (optionsBar.subviews.first { $0 is NSPopUpButton } as? NSButton)?.performClick(nil) }
        else { (optionsBar.subviews.last as? IconButton)?.performClick(nil) }
    }
    #endif

    @objc private func shapeChanged(_ seg: NSSegmentedControl) {
        let t: Tool = [.rect, .ellipse, .diamond][max(0, seg.selectedSegment)]
        toolButtons[shapeTool] = nil
        shapeTool = t
        UserDefaults.standard.set(t.rawValue, forKey: "shapeTool")
        tool = t
        if let b = shapeButton {
            b.tag = t.rawValue
            toolButtons[t] = b
        }
        syncToolButtons()
        window?.makeFirstResponder(self)
    }

    @objc private func moreAction(_ b: IconButton) {
        let m = NSMenu()
        m.autoenablesItems = false
        for (title, sym, def, sel) in [(L("长截图"), "arrow.up.and.down.text.horizontal", HotKeys.longShot, #selector(longAction)),
                                        (L("录屏"), "record.circle", HotKeys.record, #selector(recordAction)),
                                        (L("带壳截图"), "macbook.and.iphone", HotKeys.shell, #selector(shellAction))] {
            let it = NSMenuItem(title: def.disabled ? title : "\(title)    \(def.display)", action: sel, keyEquivalent: "")
            it.target = self
            it.image = NSImage(systemSymbolName: sym, accessibilityDescription: nil)
            m.addItem(it)
        }
        m.appearance = NSAppearance(named: .darkAqua)
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
    }

    @objc private func toolClicked(_ b: IconButton) {
        commitText()
        let t = Tool(rawValue: b.tag) ?? .none
        tool = (tool == t) ? .none : t
        aiMode = false
        aiButton?.isOn = false
        syncToolButtons()
        optionsBar.isHidden = true
        rebuildOptionsBar()
        layoutControls()
        window?.makeFirstResponder(self)
    }

    @objc private func colorClicked(_ b: ColorDot) {
        colorIndex = b.tag
        Prefs.colorIndex = colorIndex
        if let a = editAnno { a.color = Palette.colors[colorIndex]; updateLive() }
        rebuildOptionsBar()
        refocusEditor()
    }

    @objc private func numberStyleChanged(_ s: NSSegmentedControl) {
        Prefs.numberStyle = s.selectedSegment
        window?.makeFirstResponder(self)
    }

    @objc private func numberTextChanged(_ b: NSButton) {
        Prefs.numberText = b.state == .on
        window?.makeFirstResponder(self)
    }

    @objc private func arrowHeadChanged(_ p: NSPopUpButton) {
        Prefs.arrowHead = p.indexOfSelectedItem
        window?.makeFirstResponder(self)
    }

    @objc private func fillChanged(_ seg: NSSegmentedControl) {
        Prefs.fill = seg.selectedSegment
        rebuildOptionsBar()
        window?.makeFirstResponder(self)
    }

    @objc private func lineOptions(_ b: IconButton) {
        let m = NSMenu()
        m.autoenablesItems = false
        let op = NSMenuItem()
        op.view = OpacityMenuView(value: Prefs.opacity) { Prefs.opacity = $0 }
        m.addItem(op)
        m.addItem(.separator())
        let sk = NSMenuItem(title: L("手绘"), action: #selector(toggleSketch), keyEquivalent: "")
        sk.target = self
        sk.state = Prefs.sketch ? .on : .off
        sk.toolTip = L("手绘风格：线条像手画的（类似 Excalidraw）")
        m.addItem(sk)
        m.appearance = NSAppearance(named: .darkAqua)
        m.popUp(positioning: nil, at: NSPoint(x: 0, y: b.bounds.height + 4), in: b)
        rebuildOptionsBar()   // 菜单关掉后按新设置更新按钮颜色
        window?.makeFirstResponder(self)
    }

    @objc private func toggleSketch() {
        Prefs.sketch.toggle()
        rebuildOptionsBar()
    }

    @objc private func sizeClicked(_ b: SizeDot) {
        sizeIndex = b.tag
        Prefs.sizeIndex = sizeIndex
        rebuildOptionsBar()
    }

    @objc private func styleClicked(_ b: StyleChip) {
        textStyle = b.style
        Prefs.textStyle = textStyle.rawValue
        if let a = editAnno { a.style = textStyle; syncEditor() }
        rebuildOptionsBar()
        refocusEditor()
    }

    @objc private func themeChanged(_ p: NSPopUpButton) {
        let t0 = CFAbsoluteTimeGetCurrent()
        defer { let ms = Int((CFAbsoluteTimeGetCurrent() - t0) * 1000); if ms > 20 { PerfMonitor.log("换主题用了 \(ms)ms") } }
        let i = p.indexOfSelectedItem - 1
        guard i >= 0, i < TextTheme.all.count else { return }
        let t = TextTheme.all[i]
        textStyle = t.style; textFont = t.fontIndex; colorIndex = t.color; textSizeIndex = t.size
        Prefs.textStyle = textStyle.rawValue; Prefs.textFont = textFont; Prefs.colorIndex = colorIndex; Prefs.textSizeIndex = textSizeIndex
        if let a = editAnno {
            a.style = textStyle; a.fontIndex = textFont; a.color = Palette.colors[colorIndex]; a.fontSize = Palette.textSizes[textSizeIndex]
            syncEditor()
        }
        rebuildOptionsBar()
        refocusEditor()
    }

    @objc private func fontChanged(_ p: NSPopUpButton) {
        textFont = p.indexOfSelectedItem
        Prefs.textFont = textFont
        if let a = editAnno { a.fontIndex = textFont; syncEditor() }
        rebuildOptionsBar()
        refocusEditor()
    }

    @objc private func textSizeChanged(_ s: NSSegmentedControl) {
        textSizeIndex = s.selectedSegment
        Prefs.textSizeIndex = textSizeIndex
        if let a = editAnno { a.fontSize = Palette.textSizes[textSizeIndex]; syncEditor() }
        rebuildOptionsBar()
        refocusEditor()
    }

    @objc private func cornerChanged() {
        corner = CGFloat(cornerSlider.doubleValue.rounded())
        cornerValue.stringValue = "\(Int(corner))"
        Prefs.cornerRadius = Double(corner)
        refresh()
    }

    @objc private func shadowChanged() {
        shadowOn = shadowCheck.state == .on
        Prefs.shadow = shadowOn
    }

    @objc func undo() {
        commitText()
        // 最近一步是橡皮擦：把擦掉的放回原位
        if let last = eraseLog.last, last.count == annotations.count {
            eraseLog.removeLast()
            for (a, i) in last.batch.reversed() { annotations.insert(a, at: min(i, annotations.count)) }
            updateUndoButtons()
            refresh()
            return
        }
        guard let a = annotations.popLast() else { return }
        redoStack.append(a)
        updateUndoButtons()
        refresh()
    }

    @objc func redo() {
        guard let a = redoStack.popLast() else { return }
        annotations.append(a)
        updateUndoButtons()
        refresh()
    }

    @objc private func cancelAction() { session?.end() }

    @objc private func doneAction() {
        guard let (img, scale) = finish(effects: true) else { return }
        DispatchQueue.main.async {
            Output.copy(img, scale: scale)
            if Prefs.autoSave, let url = Output.save(img) {
                Toast.show(LF("已复制，并保存到 %@", url.deletingLastPathComponent().lastPathComponent))
            } else {
                Toast.show(L("已复制到剪贴板"))
            }
        }
    }

    @objc private func saveAction() {
        let saveAs = NSEvent.modifierFlags.contains(.option)
        guard let (img, scale) = finish(effects: true) else { return }
        Output.copy(img, scale: scale)
        if saveAs {
            Output.saveAs(img)
        } else if let url = Output.save(img) {
            Toast.show(LF("已保存：%@", url.lastPathComponent))
        }
    }

    @objc private func pinAction() {
        guard let sel = selection, let (img, scale) = finish(effects: false) else { return }
        let f = shot.screen.frame
        PinWindow.pin(img, scale: scale, at: sel.offsetBy(dx: f.minX, dy: f.minY))
    }

    @objc private func ocrAction() {
        guard let (img, _) = finish(effects: false) else { return }
        OCRWindow.recognize(img)
    }

    @objc private func translateAction() {
        guard let (img, _) = finish(effects: false) else { return }
        TranslateWindow.translate(img)
    }

    @objc private func shellAction() {
        guard let (img, scale) = finish(effects: false) else { return }
        ShellWindow.open(img, scale: scale)
    }

    /// 直接截光标下的窗口（⌥Z）
    func captureHoveredWindow() {
        selection = (windowRect(at: mouse) ?? bounds).integral
        phase = .selected
        doneAction()
    }

    /// 截图时双击 ⌥：保存并用指定软件打开
    private var lastOptionDown: Date?
    override func flagsChanged(with event: NSEvent) {
        let optionDown = event.modifierFlags.contains(.option) && (event.keyCode == 58 || event.keyCode == 61)
        guard optionDown else { return }
        if let last = lastOptionDown, Date().timeIntervalSince(last) < 0.4 {
            lastOptionDown = nil
            saveAndOpen()
        } else {
            lastOptionDown = Date()
        }
    }

    private func saveAndOpen() {
        guard selection != nil, editAnno == nil else { return }
        guard let (img, scale) = finish(effects: true) else { return }
        Output.copy(img, scale: scale)
        if let url = Output.save(img) {
            OpenWith.open(url)
            Toast.show(LF("已保存，用「%@」打开", OpenWith.appName))
        }
    }

    // MARK: 多窗口截图（按住 Shift 依次点选窗口，点桌面用壁纸做底）

    private var multi: [Int] = []          // windowRects 的下标
    private var multiDesktop = false
    private var multiLayers: [CALayer] = []
    private let multiBar = HUDPanel(frame: .zero)
    private let multiLabel = hudLabel("", size: 13)
    private var multiActive: Bool { !multi.isEmpty }

    private func toggleMulti(at p: NSPoint) {
        if let i = windowRects.firstIndex(where: { $0.contains(p) }) {
            if let k = multi.firstIndex(of: i) { multi.remove(at: k) } else { multi.append(i) }
        } else {
            multiDesktop.toggle()
        }
        refreshMulti()
    }

    private func refreshMulti() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        multiLayers.forEach { $0.removeFromSuperlayer() }
        multiLayers.removeAll()
        for i in multi {
            let r = windowRects[i]
            let hole = CALayer()
            hole.frame = r
            hole.masksToBounds = true
            hole.zPosition = -8
            let img = CALayer()
            img.contents = shot.image
            img.contentsGravity = .resize
            img.frame = bounds.offsetBy(dx: -r.minX, dy: -r.minY)
            hole.addSublayer(img)
            let border = CAShapeLayer()
            border.path = CGPath(rect: r.insetBy(dx: 1.5, dy: 1.5), transform: nil)
            border.fillColor = nil
            border.strokeColor = NSColor(srgbRed: 0.2, green: 0.8, blue: 0.4, alpha: 1).cgColor
            border.lineWidth = 3
            border.zPosition = -5
            layer?.addSublayer(hole)
            layer?.addSublayer(border)
            multiLayers += [hole, border]
        }
        CATransaction.commit()

        if multi.isEmpty && !multiDesktop {
            multiBar.isHidden = true
            return
        }
        multiLabel.stringValue = LF("已选 %@ 个窗口", "\(multi.count)") + (multiDesktop ? L(" + 桌面壁纸做底") : "") + L("  ·  Shift+点击继续选")
        multiLabel.sizeToFit()
        var views: [NSView] = [multiLabel, separator()]
        for (t, sel) in [(L("完成"), #selector(multiDone)), (L("保存"), #selector(multiSave)), (L("带壳"), #selector(multiShell)), (L("贴图"), #selector(multiPin)), (L("取消"), #selector(cancelAction))] {
            let b = NSButton(title: t, target: self, action: sel)
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.appearance = NSAppearance(named: .darkAqua)
            b.sizeToFit()
            views.append(b)
        }
        layoutRow(views, in: multiBar, height: 38, padding: 12, spacing: 6)
        if multiBar.superview == nil { addSubview(multiBar) }
        multiBar.isHidden = multi.isEmpty
        multiBar.setFrameOrigin(NSPoint(x: (bounds.width - multiBar.frame.width) / 2, y: 90))
    }

    /// 只保留选中的窗口，各自带圆角和阴影，其他地方透明（或用壁纸做底）
    private func renderMulti() -> CGImage? {
        guard !multi.isEmpty else { return nil }
        let rects = multi.map { windowRects[$0] }
        let union = rects.dropFirst().reduce(rects[0]) { $0.union($1) }
        let pad: CGFloat = 40
        let canvas = union.insetBy(dx: -pad, dy: -pad).intersection(multiDesktop ? bounds : union.insetBy(dx: -pad, dy: -pad))
        let scale = shot.scale
        let W = Int((canvas.width * scale).rounded()), H = Int((canvas.height * scale).rounded())
        let cs = shot.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -canvas.minX, y: -canvas.minY)
        if multiDesktop, let url = NSWorkspace.shared.desktopImageURL(for: shot.screen),
           let wp = NSImage(contentsOf: url)?.cgImage(forProposedRect: nil, context: nil, hints: nil) {
            // 壁纸按「填满屏幕」铺
            let k = max(bounds.width / CGFloat(wp.width), bounds.height / CGFloat(wp.height))
            let sz = CGSize(width: CGFloat(wp.width) * k, height: CGFloat(wp.height) * k)
            ctx.draw(wp, in: CGRect(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2, width: sz.width, height: sz.height))
        }
        // windowRects 是从前到后排列，画的时候从后往前
        for i in multi.sorted(by: >) {
            let r = windowRects[i]
            let path = CGPath(roundedRect: r, cornerWidth: 10, cornerHeight: 10, transform: nil)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 24, color: NSColor(white: 0, alpha: 0.4).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            ctx.draw(shot.image, in: bounds)
            ctx.restoreGState()
        }
        return ctx.makeImage()
    }

    private func finishMulti() -> (CGImage, CGFloat)? {
        guard let img = renderMulti() else { return nil }
        session?.end()
        return (img, shot.scale)
    }

    @objc private func multiDone() {
        guard let (img, scale) = finishMulti() else { return }
        Output.copy(img, scale: scale)
        if Prefs.autoSave { Output.save(img) }
        Toast.show(LF("已复制 %@ 个窗口", "\(multi.count)"))
    }
    @objc private func multiSave() {
        guard let (img, scale) = finishMulti() else { return }
        Output.copy(img, scale: scale)
        if let u = Output.save(img) { Toast.show(LF("已保存：%@", u.lastPathComponent)) }
    }
    @objc private func multiShell() {
        guard let (img, scale) = finishMulti() else { return }
        ShellWindow.open(img, scale: scale)
    }
    @objc private func multiPin() {
        guard let (img, scale) = finishMulti() else { return }
        let c = NSEvent.mouseLocation
        let s = NSSize(width: CGFloat(img.width) / scale, height: CGFloat(img.height) / scale)
        PinWindow.pin(img, scale: scale, at: NSRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height))
    }

    @objc private func longAction() {
        guard let sel = selection else { return }
        saveLastRegion()
        let screen = shot.screen
        session?.end()
        LongShotController.start(screen: screen, rect: sel)
    }

    @objc private func recordAction() {
        guard let sel = selection else { return }
        saveLastRegion()
        let screen = shot.screen
        session?.end()
        ScreenRecorder.start(screen: screen, rect: sel)
    }

    @objc private func aiAction() {
        commitText()
        aiMode.toggle()
        aiButton?.isOn = aiMode
        if aiMode {
            tool = .none
            for (_, b) in toolButtons { b.isOn = false }
        }
        optionsBar.isHidden = true
        rebuildOptionsBar()
        layoutControls()
        if aiMode {
            window?.makeFirstResponder(aiField)
        } else {
            window?.makeFirstResponder(self)
        }
    }

    /// AI 输入条：一句话说需求，回车直接交给 AI
    private func buildAIBar() {
        aiField.placeholderString = L("说说想怎么美化，回车交给 AI（不填就加精美背景）")
        aiField.font = .systemFont(ofSize: 13)
        aiField.bezelStyle = .roundedBezel
        aiField.appearance = NSAppearance(named: .darkAqua)
        aiField.target = self
        aiField.action = #selector(aiSubmit)
        aiField.usesSingleLineMode = false
        aiField.maximumNumberOfLines = 2
        aiField.lineBreakMode = .byWordWrapping
        aiField.cell?.wraps = true
        aiField.cell?.isScrollable = false
        let inputHeight: CGFloat = 38
        aiField.frame.size.height = inputHeight
        let mic = IconButton(symbol: "mic.fill", tip: L("语音输入（系统听写）"), size: 28, pointSize: 14, target: self, action: #selector(aiDictate))
        let go = IconButton(symbol: "arrow.up.circle.fill", tip: L("交给 AI"), size: 28, pointSize: 18, target: self, action: #selector(aiSubmit))
        go.tint = NSColor(srgbRed: 1, green: 0.8, blue: 0.3, alpha: 1)
        var presets: [NSView] = []
        for (i, p) in AIPresets.items.enumerated() where !p.1.isEmpty {
            let b = NSButton(title: p.0, target: self, action: #selector(aiPreset(_:)))
            b.tag = i
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = .systemFont(ofSize: 12)
            b.appearance = NSAppearance(named: .darkAqua)
            b.sizeToFit()
            presets.append(b)
        }
        let layers = NSButton(title: L("拆分图层"), target: self, action: #selector(aiSplitLayers))
        layers.bezelStyle = .rounded
        layers.controlSize = .small
        layers.font = .systemFont(ofSize: 12)
        layers.appearance = NSAppearance(named: .darkAqua)
        layers.toolTip = L("把当前截图拆成可拖动的前景，使用所选 AI 接口补全背景（可能计费）")
        layers.sizeToFit()
        presets.append(layers)

        let pad: CGFloat = 8, gap: CGFloat = 4, rowHeight: CGFloat = 28
        let actionsWidth = mic.frame.width + go.frame.width + gap * 2
        let presetsWidth = presets.reduce(CGFloat(0)) { $0 + $1.frame.width } + CGFloat(presets.count - 1) * gap
        let divider = separator()
        let fixedWidth = pad * 2 + actionsWidth + divider.frame.width + gap * 2 + presetsWidth
        // 和上面的主工具栏等宽，对齐左右边缘；剩余宽度全部给输入框。
        let width = min(toolbar.frame.width, bounds.width - 8)
        if width >= fixedWidth + 140 {
            aiField.frame.size.width = width - fixedWidth
            layoutRow([aiField, mic, go, divider] + presets, in: optionsBar, height: inputHeight + 12, padding: pad, spacing: gap)
            optionsBar.isHidden = false
            return
        }

        // 只有单排会挤窄输入框时，才把快捷操作放到下一排，面板仍然等宽。
        let innerWidth = width - pad * 2
        aiField.frame.size.width = max(1, innerWidth - actionsWidth)
        var rows: [[NSView]] = [[aiField, mic, go], []]
        var used: CGFloat = 0
        for preset in presets {
            let extra = rows[rows.count - 1].isEmpty ? 0 : gap
            if used + extra + preset.frame.width > innerWidth, !rows[rows.count - 1].isEmpty {
                rows.append([])
                used = 0
            }
            if used > 0 { used += gap }
            rows[rows.count - 1].append(preset)
            used += preset.frame.width
        }
        optionsBar.subviews.forEach { $0.removeFromSuperview() }
        let shortRows = CGFloat(rows.count - 1)
        optionsBar.setFrameSize(NSSize(width: width, height: pad * 2 + inputHeight + shortRows * (rowHeight + gap)))
        for (index, row) in rows.reversed().enumerated() {
            var x = pad
            let y = pad + CGFloat(index) * (rowHeight + gap)
            let height = index == rows.count - 1 ? inputHeight : rowHeight
            for view in row {
                view.frame.origin = NSPoint(x: x, y: y + (height - view.frame.height) / 2)
                optionsBar.addSubview(view)
                x += view.frame.width + gap
            }
        }
        optionsBar.isHidden = false
    }

    @objc private func aiSplitLayers() {
        guard let (image, scale) = finish(effects: false) else { return }
        let config = AIClient.Configuration()
        if config.key.isEmpty {
            AIWindow.open(image, scale: scale)
        } else {
            AILayerWindow.open(image, config: config)
        }
    }

    @objc private func aiDictate() {
        window?.makeFirstResponder(aiField)
        NSApp.sendAction(Selector(("startDictation:")), to: nil, from: self)
    }

    @objc private func aiPreset(_ b: NSButton) {
        startAI(prompt: AIPresets.items[b.tag].1)
    }

    @objc private func aiSubmit() {
        let t = aiField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        startAI(prompt: t.isEmpty ? AIPresets.items[0].1 : t + "。" + AIPresets.keep)
    }

    private func startAI(prompt: String) {
        guard let (img, scale) = finish(effects: true) else { return }
        AIWindow.open(img, scale: scale, prompt: prompt, autoRun: true)
    }

    /// 生成最终图片并关闭截图界面
    private func finish(effects: Bool) -> (CGImage, CGFloat)? {
        commitText()
        guard let img = render(effects: effects) else { return nil }
        saveLastRegion()
        session?.end()
        CATransaction.flush()   // 先让截图界面马上消失，复制、保存放到后面做
        return (img, shot.scale)
    }

    private func saveLastRegion() {
        if let s = selection { Prefs.lastRegion = (shot.displayID, s) }
    }

    // MARK: 输出图片

    func render(effects: Bool) -> CGImage? {
        guard let sel = selection, sel.width >= 1, sel.height >= 1 else { return nil }
        let scale = shot.scale
        let radius = effects ? min(corner, min(sel.width, sel.height) / 2) : 0
        let shadow = effects && shadowOn
        let ss = CGFloat(Prefs.shadowSize)
        let pad: CGFloat = shadow ? ceil(ss * 1.6) : 0
        let W = Int(((sel.width + pad * 2) * scale).rounded())
        let H = Int(((sel.height + pad * 2) * scale).rounded())
        let cs = shot.image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let content = CGRect(x: pad, y: pad, width: sel.width, height: sel.height)
        let clip = CGPath(roundedRect: content, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if shadow {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -ss * 0.25), blur: ss, color: Prefs.shadowColor.withAlphaComponent(0.45).cgColor)
            ctx.addPath(clip)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.addPath(clip)
        ctx.clip()
        ctx.translateBy(x: pad - sel.minX, y: pad - sel.minY)
        ctx.interpolationQuality = .none
        ctx.draw(shot.image, in: bounds)
        ctx.interpolationQuality = .high
        for a in annotations { a.draw(in: ctx, mosaic: mosaicImage, mosaicRect: bounds) }
        return ctx.makeImage()
    }

    private func makeMosaic() -> CGImage? {
        let ci = CIImage(cgImage: shot.image)
        guard let f = CIFilter(name: "CIPixellate") else { return nil }
        f.setValue(ci.clampedToExtent(), forKey: kCIInputImageKey)
        f.setValue(max(8, 10 * shot.scale), forKey: kCIInputScaleKey)
        f.setValue(CIVector(x: 0, y: 0), forKey: kCIInputCenterKey)
        guard let out = f.outputImage?.cropped(to: ci.extent) else { return nil }
        return CIContext().createCGImage(out, from: ci.extent)
    }

    // MARK: 绘制

    private var activeRect: NSRect? {
        switch phase {
        case .creating(let start):
            return NSRect(x: min(start.x, mouse.x), y: min(start.y, mouse.y), width: abs(mouse.x - start.x), height: abs(mouse.y - start.y))
        case .idle, .pressing:
            return passive ? nil : hoverRect
        default:
            return selection
        }
    }

    static func toScreenSpace(_ img: CGImage, _ screen: NSScreen) -> CGImage? {
        guard let cs = screen.colorSpace?.cgColorSpace, cs != img.colorSpace,
              let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return ctx.makeImage()
    }

    static func dimmed(_ img: CGImage) -> CGImage? {
        let cs = img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let r = CGRect(x: 0, y: 0, width: img.width, height: img.height)
        ctx.draw(img, in: r)
        ctx.setFillColor(NSColor(white: 0, alpha: 0.42).cgColor)
        ctx.fill(r)
        return ctx.makeImage()
    }

    /// 更新选区、边框、手柄、标注图层。都是小图层，不会整屏重画
    private func refresh() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let selectedLike: Bool = { if case .idle = phase { return false }; if case .pressing = phase { return false }; return true }()
        if let r = activeRect, r.width > 0, r.height > 0 {
            holeLayer.isHidden = false
            holeLayer.frame = r
            holeImage.frame = bounds.offsetBy(dx: -r.minX, dy: -r.minY)
            holeLayer.cornerRadius = selectedLike ? min(corner, min(r.width, r.height) / 2) : 0
            borderLayer.isHidden = false
            borderLayer.lineWidth = selectedLike ? 1.5 : 3
            borderLayer.path = CGPath(rect: r.insetBy(dx: selectedLike ? -0.75 : 1.5, dy: selectedLike ? -0.75 : 1.5), transform: nil)
            var showHandles = false
            if selectedLike, tool == .none, case .selected = phase { showHandles = true }
            if showHandles {
                let hp = CGMutablePath()
                for p in handlePoints(r) { hp.addEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)) }
                handleLayer.path = hp
            }
            handleLayer.isHidden = !showHandles
            if case .creating = phase {
                sizeTagView.isHidden = false
                let f = sizeTagFrame(r)
                if sizeTagView.frame != f { sizeTagView.frame = f }
                sizeTagView.needsDisplay = true
            } else {
                sizeTagView.isHidden = true
            }
        } else {
            holeLayer.isHidden = true
            borderLayer.isHidden = true
            handleLayer.isHidden = true
            sizeTagView.isHidden = true
        }
        if let sel = selection, !annotations.isEmpty {
            annoView.isHidden = false
            if annoView.frame != sel { annoView.frame = sel }
            annoView.needsDisplay = true
        } else {
            annoView.isHidden = true
        }
    }

    /// 放大镜、提示条的显示和位置（它们是独立小图层，不触发整屏重画）
    private func updateAux() {
        var showMag = false
        if !passive && Prefs.magnifier {
            switch phase {
            case .idle, .creating, .resizing, .pressing: showMag = true
            default: break
            }
        }
        magView.isHidden = !showMag
        if showMag {
            let f = magnifierFrame(mouse).integral
            if magView.frame != f { magView.frame = f }
            magView.needsDisplay = true
        }
        var showHint = false
        if !passive, selection == nil, case .idle = phase { showHint = true }
        let hf = hintFrame()
        if showHint && hf.contains(mouse) { showHint = false }
        if hintView.frame != hf { hintView.frame = hf; hintView.needsDisplay = true }
        hintView.isHidden = !showHint
    }

    private static let hintText = NSAttributedString(string: L("悬停高亮窗口 · 单击锁定 · 拖动框选 · Shift+点击多选 · C 复制颜色 · 双击⌥ 保存并打开 · Esc 退出"),
        attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 1, alpha: 0.9)])

    private func hintFrame() -> NSRect {
        let size = OverlayView.hintText.size()
        return NSRect(x: bounds.midX - size.width / 2 - 14, y: 40, width: size.width + 28, height: size.height + 12).integral
    }

    // MARK: 正在画的标注单独显示

    /// fresh：刚新建、还没画进标注图层的标注，不用重画整个标注图层（整块选区重画要十几毫秒，下笔那一下会顿）
    private func showLive(_ a: Annotation, fresh: Bool = false) {
        liveAnno = a
        liveView.isHidden = false
        if !fresh { refresh() }   // 从标注图层里去掉它（之后由 liveView 单独画）
        updateLive()
    }

    private func updateLive() {
        guard let a = liveAnno else { return }
        let f = dirtyBox(a).intersection(selection ?? bounds).integral
        if liveView.frame != f { liveView.frame = f }
        liveView.needsDisplay = true
    }

    private func endLive() {
        guard liveAnno != nil else { return }
        liveAnno = nil
        liveView.isHidden = true
        // 标注图层已经在显示：只重画这个标注占的那块，不重画整块选区
        if let sel = selection, !annotations.isEmpty, !annoView.isHidden, annoView.frame == sel {
            annoView.setNeedsDisplay(liveView.frame.offsetBy(dx: -sel.minX, dy: -sel.minY))
        } else {
            refresh()
        }
    }

    private func sizeTagText(_ r: NSRect) -> NSAttributedString {
        let s = "\(Int((r.width * shot.scale).rounded())) × \(Int((r.height * shot.scale).rounded()))"
        return NSAttributedString(string: s, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white])
    }

    private func sizeTagFrame(_ r: NSRect) -> NSRect {
        let size = sizeTagText(r).size()
        var p = NSPoint(x: r.minX, y: r.maxY + 6)
        if p.y + size.height + 6 > bounds.height { p.y = r.maxY - size.height - 10 }
        return NSRect(x: p.x, y: p.y, width: size.width + 12, height: size.height + 6).integral
    }

    private func drawSizeTag(_ ctx: CGContext) {
        guard let r = activeRect else { return }
        let attr = sizeTagText(r)
        let bg = sizeTagView.frame
        let p = bg.origin
        NSColor(white: 0.1, alpha: 0.85).setFill()
        NSBezierPath(roundedRect: bg, xRadius: 4, yRadius: 4).fill()
        attr.draw(at: NSPoint(x: p.x + 6, y: p.y + 3))
    }

    private func drawHint(_ ctx: CGContext) {
        let attr = OverlayView.hintText
        let bg = hintFrame()
        NSColor(white: 0.1, alpha: 0.75).setFill()
        NSBezierPath(roundedRect: bg, xRadius: bg.height / 2, yRadius: bg.height / 2).fill()
        attr.draw(at: NSPoint(x: bg.minX + 14, y: bg.minY + 6))
    }

    private func pixelPoint(_ p: NSPoint) -> (Int, Int) {
        let s = shot.scale
        let px = min(max(Int(p.x * s), 0), shot.image.width - 1)
        let py = min(max(Int((bounds.height - p.y) * s), 0), shot.image.height - 1)
        return (px, py)
    }

    private func colorAt(_ p: NSPoint) -> (r: Int, g: Int, b: Int)? {
        let (px, py) = pixelPoint(p)
        guard let one = shot.image.cropping(to: CGRect(x: px, y: py, width: 1, height: 1)) else { return nil }
        var data = [UInt8](repeating: 0, count: 4)
        guard let c = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(one, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(data[0]), Int(data[1]), Int(data[2]))
    }

    private func hex(_ c: (r: Int, g: Int, b: Int)) -> String { String(format: "#%02X%02X%02X", c.r, c.g, c.b) }

    /// 放大镜所在位置（用于只重画这一小块）
    private func magnifierFrame(_ m: NSPoint) -> NSRect {
        let box: CGFloat = 120, infoH: CGFloat = 40
        var origin = NSPoint(x: m.x + 22, y: m.y - 22 - box - infoH)
        if origin.x + box > bounds.width { origin.x = m.x - 22 - box }
        if origin.y < 0 { origin.y = m.y + 22 }
        return NSRect(x: origin.x, y: origin.y, width: box, height: box + infoH).insetBy(dx: -12, dy: -12)
    }

    private func drawMagnifier(_ ctx: CGContext) {
        let n = 15                     // 采样像素数
        let cell: CGFloat = 8
        let box = CGFloat(n) * cell    // 120
        let infoH: CGFloat = 40
        let origin = magnifierFrame(mouse).insetBy(dx: 12, dy: 12).origin
        let (px, py) = pixelPoint(mouse)
        let half = n / 2
        let sx = min(max(px - half, 0), shot.image.width - n)
        let sy = min(max(py - half, 0), shot.image.height - n)
        guard let crop = shot.image.cropping(to: CGRect(x: sx, y: sy, width: n, height: n)) else { return }
        let zoomRect = CGRect(x: origin.x, y: origin.y + infoH, width: box, height: box)

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 6, color: NSColor(white: 0, alpha: 0.5).cgColor)
        ctx.setFillColor(NSColor(white: 0.12, alpha: 0.95).cgColor)
        ctx.fill(CGRect(x: origin.x, y: origin.y, width: box, height: box + infoH))
        ctx.restoreGState()
        ctx.interpolationQuality = .none
        ctx.draw(crop, in: zoomRect)
        // 十字线 + 中心像素框
        let cx = zoomRect.minX + CGFloat(px - sx) * cell
        let cy = zoomRect.maxY - CGFloat(py - sy + 1) * cell
        ctx.setFillColor(NSColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 0.35).cgColor)
        ctx.fill(CGRect(x: zoomRect.minX, y: cy, width: box, height: cell))
        ctx.fill(CGRect(x: cx, y: zoomRect.minY, width: cell, height: box))
        ctx.setStrokeColor(NSColor.white.cgColor)
        ctx.setLineWidth(1)
        ctx.stroke(CGRect(x: cx, y: cy, width: cell, height: cell))
        ctx.setStrokeColor(NSColor(white: 1, alpha: 0.8).cgColor)
        ctx.stroke(zoomRect)

        let c = colorAt(mouse) ?? (0, 0, 0)
        let line1 = "\(Int(mouse.x)), \(Int(bounds.height - mouse.y))"
        let line2 = "\(hex(c))  \(ColorNames.name(c.r, c.g, c.b))  RGB(\(c.r),\(c.g),\(c.b))"
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: NSColor.white]
        NSAttributedString(string: line1, attributes: attrs).draw(at: NSPoint(x: origin.x + 6, y: origin.y + 22))
        NSAttributedString(string: line2, attributes: attrs).draw(at: NSPoint(x: origin.x + 6, y: origin.y + 7))
    }

    // MARK: 选区辅助

    private func handlePoints(_ r: NSRect) -> [NSPoint] {
        [NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.midX, y: r.minY), NSPoint(x: r.maxX, y: r.minY),
         NSPoint(x: r.maxX, y: r.midY), NSPoint(x: r.maxX, y: r.maxY), NSPoint(x: r.midX, y: r.maxY),
         NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.minX, y: r.midY)]
    }

    private func handleAt(_ p: NSPoint) -> Int? {
        guard let s = selection else { return nil }
        for (i, h) in handlePoints(s).enumerated() where abs(h.x - p.x) <= 7 && abs(h.y - p.y) <= 7 { return i }
        return nil
    }

    private func resized(_ orig: NSRect, handle: Int, to p: NSPoint) -> NSRect {
        var minX = orig.minX, maxX = orig.maxX, minY = orig.minY, maxY = orig.maxY
        let q = NSPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
        if [0, 6, 7].contains(handle) { minX = q.x }
        if [2, 3, 4].contains(handle) { maxX = q.x }
        if [0, 1, 2].contains(handle) { minY = q.y }
        if [4, 5, 6].contains(handle) { maxY = q.y }
        return NSRect(x: min(minX, maxX), y: min(minY, maxY), width: abs(maxX - minX), height: abs(maxY - minY))
    }

    private func windowRect(at point: NSPoint) -> NSRect? {
        windowRects.first { $0.contains(point) }
    }

    private func updateHover() {
        guard case .idle = phase, !passive else { hoverRect = nil; return }
        hoverRect = windowRect(at: mouse)
    }

    private func updateCursor() {
        // 正在打字：光标交给输入框自己管（I 形），这边再 set 会和它来回抢，鼠标一动就卡
        if editField != nil { return }
        if passive { NSCursor.arrow.set(); return }
        if case .selected = phase, let bar = [toolbar, optionsBar, topBar].first(where: { !$0.isHidden && $0.frame.contains(mouse) }) {
            (bar === toolbar && grip.frame.contains(convert(mouse, to: toolbar)) ? NSCursor.openHand : NSCursor.arrow).set()
            return
        }
        guard let s = selection, case .selected = phase else { NSCursor.crosshair.set(); return }
        if tool == .none {
            if let h = handleAt(mouse) {
                ([1, 5].contains(h) ? NSCursor.resizeUpDown : [3, 7].contains(h) ? NSCursor.resizeLeftRight : NSCursor.crosshair).set()
            } else if s.contains(mouse) {
                NSCursor.openHand.set()
            } else {
                NSCursor.arrow.set()
            }
        } else if s.contains(mouse) {
            if tool == .text {
                (annotations.last { $0.tool == .text && $0.hitBox.contains(mouse) } != nil ? NSCursor.openHand : NSCursor.iBeam).set()
            } else {
                (shapeAt(mouse) != nil ? NSCursor.openHand : NSCursor.crosshair).set()
            }
        } else {
            NSCursor.arrow.set()
        }
    }

    // MARK: 鼠标

    override func mouseEntered(with event: NSEvent) { updatePointer(with: event) }
    override func mouseMoved(with event: NSEvent) { updatePointer(with: event) }

    override func mouseExited(with event: NSEvent) {
        guard case .idle = phase else { return }
        if hoverRect != nil {
            hoverRect = nil
            refresh()
        }
        magView.isHidden = true
        hintView.isHidden = true
    }

    private func updatePointer(with event: NSEvent) {
        if passive, session?.canSwitchScreen == true {
            session?.focus(self)
            window?.makeKeyAndOrderFront(nil)
            window?.makeFirstResponder(self)
        }
        let oldHover = hoverRect
        mouse = convert(event.locationInWindow, from: nil)
        if case .idle = phase { updateHover() }
        updateCursor()
        // 只有悬停的窗口变了才更新选区图层，放大镜单独更新。
        if hoverRect != oldHover { refresh() }
        updateAux()
    }

    /// 标注变化时只重画它前后占的区域
    private func dirtyBox(_ a: Annotation) -> NSRect {
        let m: CGFloat = a.tool == .text ? a.fontSize * 0.6 + 10 : a.width * 2 + 16 + (a.sketch ? 24 : 0)
        return a.hitBox.insetBy(dx: -m, dy: -m)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        if passive {
            guard session?.canSwitchScreen == true else { return }
            session?.focus(self)
        }
        mouse = p
        window?.makeKeyAndOrderFront(nil)

        switch phase {
        case .idle:
            if event.modifierFlags.contains(.shift) {
                toggleMulti(at: p)
                return
            }
            // 点击以按下的位置为准，即使系统还没派发 mouseMoved。
            updateHover()
            phase = .pressing(start: p)
        case .selected:
            guard let s = selection else { return }
            if event.clickCount == 2 && s.contains(p) && tool == .none { doneAction(); return }
            if tool == .none {
                if let h = handleAt(p) {
                    phase = .resizing(handle: h, orig: s)
                    layoutControls()
                } else if s.contains(p) {
                    phase = .moving(last: p)
                    NSCursor.closedHand.set()
                    layoutControls()
                } else if annotations.isEmpty {
                    selection = nil
                    phase = .creating(start: p)
                    layoutControls()
                }
            } else if s.contains(p) {
                beginAnnotation(at: p, event: event)
            } else {
                commitText()
            }
        default:
            break
        }
        switch phase {
        case .drawing, .draggingAnno, .erasing: setBarsFaded(true)
        default: break
        }
        switch phase {
        case .drawing, .draggingAnno: break
        default: refresh()
        }
        updateAux()
    }

    /// 橡皮擦：碰到的标注整个擦掉（和 Excalidraw 一样按对象擦）
    private func erase(at p: NSPoint) {
        var changed = false
        for i in annotations.indices.reversed() where annotations[i].hit(p, radius: 8) {
            eraseBatch.append((annotations[i], i))
            annotations.remove(at: i)
            changed = true
        }
        if changed { refresh(); updateUndoButtons() }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let clamped = NSPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
        if case .erasing = phase { mouse = clamped; erase(at: clamped); updateAux(); return }
        let oldMouse = mouse
        mouse = clamped
        var partial: NSRect?
        switch phase {
        case .pressing(let start):
            if hypot(p.x - start.x, p.y - start.y) > 3 {
                hoverRect = nil
                phase = .creating(start: start)
            }
        case .creating:
            break
        case .moving(let last):
            guard var s = selection else { break }
            s.origin.x = min(max(s.origin.x + p.x - last.x, 0), bounds.width - s.width)
            s.origin.y = min(max(s.origin.y + p.y - last.y, 0), bounds.height - s.height)
            selection = s
            phase = .moving(last: p)
        case .resizing(let h, let orig):
            selection = resized(orig, handle: h, to: p)
        case .drawing(let a):
            PerfMonitor.strokeEvent(event)
            defer { updateLive(); partial = .zero }
            let q = selection.map { NSPoint(x: min(max(p.x, $0.minX), $0.maxX), y: min(max(p.y, $0.minY), $0.maxY)) } ?? p
            switch a.tool {
            case .pen, .mosaic: a.points.append(q)
            default:
                var end = q
                if event.modifierFlags.contains(.shift) { end = constrained(from: a.start, to: q, tool: a.tool) }
                a.points = [a.start, end]
            }
        case .draggingAnno(let a, let last):
            a.offset(by: CGVector(dx: p.x - last.x, dy: p.y - last.y))
            phase = .draggingAnno(a, last: p)
            if a === editAnno { syncEditor() } else { updateLive() }
            partial = .zero
        default:
            break
        }
        _ = oldMouse
        if partial == nil { refresh() }
        updateAux()
    }

    override func mouseUp(with event: NSEvent) {
        setBarsFaded(false)
        let p = convert(event.locationInWindow, from: nil)
        if case .erasing = phase {
            phase = .selected
            if !eraseBatch.isEmpty {
                // 记录擦完之后剩几个，用来判断撤销时最近一步是不是这次擦除
                eraseLog.append((eraseBatch, annotations.count))
                eraseBatch = []
            }
            updateUndoButtons()
            return
        }
        switch phase {
        case .pressing:
            // 单击：锁定按下时高亮的窗口；点桌面仍可选中全屏。
            selection = (hoverRect ?? bounds).integral
            hoverRect = nil
            enterSelected()
        case .creating(let start):
            let r = NSRect(x: min(start.x, mouse.x), y: min(start.y, mouse.y), width: abs(mouse.x - start.x), height: abs(mouse.y - start.y))
            if r.width < 4 || r.height < 4 {
                phase = .idle
                updateHover()
            } else {
                selection = r.integral
                enterSelected()
            }
        case .moving, .resizing:
            if let s = selection { selection = s.integral }
            if (selection?.width ?? 0) < 2 || (selection?.height ?? 0) < 2 {
                selection = nil
                phase = .idle
            } else {
                phase = .selected
            }
        case .drawing(let a):
            phase = .selected
            PerfMonitor.strokeEnd("\(a.tool)")
            if [.rect, .ellipse, .arrow, .line, .diamond].contains(a.tool) {
                if hypot(a.end.x - a.start.x, a.end.y - a.start.y) < 3 { annotations.removeAll { $0 === a } }
            }
            endLive()
            updateUndoButtons()
            updateCursor()
            updateAux()
            return
        case .draggingAnno(let a, _):
            phase = .selected
            if a === editAnno { refocusEditor() } else { endLive() }
            updateCursor()
            updateAux()
            return
        default:
            break
        }
        _ = p
        layoutControls()
        updateCursor()
        refresh()
        updateAux()
    }

    private func enterSelected() {
        phase = .selected
        switch session?.intent {
        case .ocr?: ocrAction(); return
        case .translate?: translateAction(); return
        case .shell?: shellAction(); return
        case .longShot?: longAction(); return
        case .record?: recordAction(); return
        default: break
        }
        layoutControls()
    }

    override func rightMouseDown(with event: NSEvent) {
        // 右键：有选区就重选，没有就退出
        if selection != nil && editAnno == nil {
            selection = nil
            annotations.removeAll()
            redoStack.removeAll()
            eraseLog.removeAll()
            phase = .idle
            tool = .none
            for (_, b) in toolButtons { b.isOn = false }
            mouse = convert(event.locationInWindow, from: nil)
            updateHover()
            layoutControls()
            refresh()
            updateAux()
        } else {
            session?.end()
        }
    }

    private func constrained(from s: NSPoint, to p: NSPoint, tool: Tool) -> NSPoint {
        let dx = p.x - s.x, dy = p.y - s.y
        if tool == .arrow || tool == .line {
            // 按住 Shift 画箭头/直线：锁定 45° 方向
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * (.pi / 4)
            let len = hypot(dx, dy)
            return NSPoint(x: s.x + cos(angle) * len, y: s.y + sin(angle) * len)
        }
        let m = max(abs(dx), abs(dy))
        return NSPoint(x: s.x + (dx < 0 ? -m : m), y: s.y + (dy < 0 ? -m : m))
    }

    // MARK: 标注

    private func currentWidth() -> CGFloat {
        switch tool {
        case .mosaic: return Palette.mosaicWidths[sizeIndex]
        case .number: return Palette.numberRadius[sizeIndex]
        default: return Palette.lineWidths[sizeIndex]
        }
    }

    /// 鼠标下面可拖动的形状（最上面的那个）
    private func shapeAt(_ p: NSPoint) -> Annotation? {
        guard ![.pen, .mosaic, .eraser].contains(tool) else { return nil }
        return annotations.last { [.rect, .ellipse, .diamond, .line, .arrow].contains($0.tool) && $0.hit(p, radius: 4) }
    }

    private func beginAnnotation(at p: NSPoint, event: NSEvent) {
        redoStack.removeAll()
        if tool == .eraser {
            commitText()
            eraseBatch = []
            phase = .erasing
            erase(at: p)
            return
        }
        // 点到已有的文字/序号：拖动它；双击文字：编辑
        if let hit = annotations.last(where: { ($0.tool == .text || $0.tool == .number) && $0.hitBox.contains(p) }) {
            if hit.tool == .text && event.clickCount == 2 && (tool == .text || tool == .number) {
                commitText()
                startEditing(hit)
                return
            }
            if hit !== editAnno {
                commitText()
                showLive(hit)
            }
            phase = .draggingAnno(hit, last: p)
            return
        }
        // 点到已有的矩形/圆形/菱形/箭头/直线（边框或填充）：拖动它；画笔和马赛克照常下笔
        if let hit = shapeAt(p) {
            commitText()
            showLive(hit)
            phase = .draggingAnno(hit, last: p)
            return
        }
        if editAnno != nil {
            commitText()
            // 序号模式下点别处就直接放下一个序号，不用多点一次
            if tool != .number { return }
        }
        let a = Annotation(tool: tool, color: Palette.colors[colorIndex], width: currentWidth())
        switch tool {
        case .text:
            a.style = textStyle
            a.fontIndex = textFont
            a.fontSize = Palette.textSizes[textSizeIndex]
            let pad = TextRender.padding(a.style, a.fontSize)
            a.points = [NSPoint(x: p.x - pad, y: p.y + a.fontSize * 0.7 + pad)]
            annotations.append(a)
            startEditing(a)
            updateUndoButtons()
            return
        case .number:
            a.number = annotations.filter { $0.tool == .number }.count + 1
            a.numberStyle = NumberStyle(rawValue: Prefs.numberStyle) ?? .solid
            a.points = [p]
            annotations.append(a)
            refresh()
            updateUndoButtons()
            if Prefs.numberText { startNumberLabel(for: a) }
            return
        default:
            a.points = [p, p]
            if tool == .pen || tool == .mosaic { a.points = [p] }
            a.sketch = Prefs.sketch && tool.sketchable
            a.arrowHead = ArrowHead(rawValue: Prefs.arrowHead) ?? .solid
            if [.rect, .ellipse, .diamond].contains(tool) { a.fill = Prefs.fill }
            if tool.sketchable { a.opacity = CGFloat(Prefs.opacity) }
        }
        annotations.append(a)
        phase = .drawing(a)
        PerfMonitor.strokeBegin()
        showLive(a, fresh: true)
    }

    /// 序号旁边的说明文字：和序号同色、白色描边、不带底色，不写字就自动去掉
    private func startNumberLabel(for n: Annotation) {
        let t = Annotation(tool: .text, color: n.color, width: 2)
        t.style = .whiteStroke
        t.fontIndex = Fonts.all.firstIndex { $0.name == L("苹方 粗体") } ?? 0
        t.fontSize = (n.width * 1.35).rounded()
        let h = TextRender.box("字", font: t.font, style: t.style, topLeft: .zero).height
        let gap: CGFloat = n.numberStyle == .glow ? n.width * 0.6 + 6 : 6
        let cy = n.numberStyle == .pin ? n.start.y + n.width * 0.9 : n.start.y
        t.points = [NSPoint(x: n.start.x + n.width + gap, y: cy + h / 2)]
        annotations.append(t)
        startEditing(t)
    }

    private func startEditing(_ a: Annotation) {
        PerfMonitor.context = "截图-打字"
        editAnno = a
        let f = NSTextField(frame: .zero)
        f.isBordered = false
        f.drawsBackground = false
        f.focusRingType = .none
        f.textColor = .clear
        f.font = a.font
        f.stringValue = a.text
        f.delegate = self
        f.cell?.wraps = false
        f.cell?.isScrollable = false
        f.usesSingleLineMode = false
        showLive(a)
        addSubview(f, positioned: .above, relativeTo: liveView)
        editField = f
        syncEditor()
        refocusEditor()
    }

    private func syncEditor() {
        guard let a = editAnno, let f = editField else { return }
        let font = a.font
        // 打字过程中别反复设字体，会打断输入法
        if f.font?.fontName != font.fontName || f.font?.pointSize != font.pointSize { f.font = font }
        let box = TextRender.box(a.text.isEmpty ? " " : a.text, font: font, style: a.style, topLeft: a.start)
        let pad = TextRender.padding(a.style, a.fontSize)
        let fr = NSRect(x: box.minX + pad - 2, y: box.minY + pad, width: max(box.width - pad * 2 + 40, 60), height: box.height - pad * 2 + 2)
        if f.frame != fr { f.frame = fr }
        updateLive()
    }

    private func refocusEditor() {
        guard let f = editField else { return }
        window?.makeFirstResponder(f)
        if let ed = f.currentEditor() as? NSTextView {
            NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(editorChanged), name: NSTextView.didChangeSelectionNotification, object: ed)
            // 光标用蓝色（和虚线框一致），白底黑底都看得见；以前描边主题用白色，白底上看不到
            ed.insertionPointColor = NSColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 1)
            ed.selectedTextAttributes = [.backgroundColor: NSColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 0.35)]
            ed.moveToEndOfDocument(nil)
        }
    }

    func controlTextDidChange(_ obj: Notification) { editorChanged() }

    /// 用字段编辑器里的内容（包含输入法还没上屏的拼音）实时显示
    @objc private func editorChanged() {
        guard let a = editAnno, let f = editField else { return }
        let s = (f.currentEditor() as? NSTextView)?.string ?? f.stringValue
        if s != a.text {
            if PerfMonitor.verbose { PerfMonitor.log("文字变成「\(s)」") }
            a.text = s
            syncEditor()
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        // Shift+回车、⌥+回车换行；直接回车结束输入
        if sel == #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)) {
            textView.insertText("\n", replacementRange: textView.selectedRange())
            return true
        }
        if sel == #selector(NSResponder.insertNewline(_:)) {
            let mods = NSApp.currentEvent?.modifierFlags ?? []
            if mods.contains(.shift) || mods.contains(.option) {
                textView.insertText("\n", replacementRange: textView.selectedRange())
                return true
            }
            commitText()
            return true
        }
        if sel == #selector(NSResponder.cancelOperation(_:)) {
            commitText()
            return true
        }
        return false
    }

    private func commitText() {
        guard let a = editAnno else { return }
        NotificationCenter.default.removeObserver(self, name: NSTextView.didChangeSelectionNotification, object: nil)
        if let ed = editField?.currentEditor() as? NSTextView, ed.hasMarkedText() { ed.unmarkText() }
        if let f = editField { a.text = f.stringValue }
        editField?.removeFromSuperview()
        editField = nil
        editAnno = nil
        PerfMonitor.context = "截图"
        if a.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            annotations.removeAll { $0 === a }
        }
        endLive()
        updateUndoButtons()
        window?.makeFirstResponder(self)
    }

    // MARK: 键盘

    override func cancelOperation(_ sender: Any?) { session?.end() }

    override func keyDown(with event: NSEvent) {
        let cmd = event.modifierFlags.contains(.command)
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 53: // Esc
            session?.end()
        case 36, 76: // 回车
            if selection != nil { doneAction() } else if multiActive { multiDone() }
        case 123, 124, 125, 126: // 方向键微调选区
            guard var s = selection, case .selected = phase else { return }
            let d: CGFloat = shift ? 10 : 1
            switch event.keyCode {
            case 123: s.origin.x -= d
            case 124: s.origin.x += d
            case 125: s.origin.y -= d
            default: s.origin.y += d
            }
            s.origin.x = min(max(s.origin.x, 0), bounds.width - s.width)
            s.origin.y = min(max(s.origin.y, 0), bounds.height - s.height)
            selection = s
            layoutControls()
            refresh()
        default:
            let ch = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if cmd && ch == "z" { shift ? redo() : undo() }
            else if cmd && ch == "c" { if selection != nil { doneAction() } }
            else if cmd && ch == "s" { if selection != nil { saveAction() } }
            else if !cmd && ch == "c" {
                if let c = colorAt(mouse) {
                    let text = ColorFormat.current.format(c.r, c.g, c.b)
                    Output.copyText(text)
                    Toast.show(LF("已复制颜色 %@（%@）", text, ColorNames.name(c.r, c.g, c.b)))
                }
            }
        }
    }
}

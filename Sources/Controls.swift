import Cocoa

/// 截图界面上用的深色小控件

final class HUDPanel: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 0.97).cgColor
        layer?.cornerRadius = 8
        layer?.borderColor = NSColor(white: 1, alpha: 0.12).cgColor
        layer?.borderWidth = 0.5
        shadow = {
            let s = NSShadow()
            s.shadowBlurRadius = 8
            s.shadowColor = NSColor(white: 0, alpha: 0.4)
            s.shadowOffset = NSSize(width: 0, height: -2)
            return s
        }()
    }
    required init?(coder: NSCoder) { fatalError() }
    // 吃掉点击，免得穿透到下面的截图区域
    // 按住空白处（或最左边的拖动柄）可以把工具条拖开
    var onDrag: ((CGVector) -> Void)?
    private var lastDrag: NSPoint?
    override func mouseDown(with event: NSEvent) {
        guard onDrag != nil else { return }
        lastDrag = event.locationInWindow
        NSCursor.closedHand.set()
    }
    override func mouseDragged(with event: NSEvent) {
        guard let last = lastDrag else { return }
        let p = event.locationInWindow
        lastDrag = p
        onDrag?(CGVector(dx: p.x - last.x, dy: p.y - last.y))
    }
    override func mouseUp(with event: NSEvent) {
        if lastDrag != nil { NSCursor.openHand.set() }
        lastDrag = nil
    }
    override func rightMouseDown(with event: NSEvent) {}
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

/// 下拉框：系统默认把选中项对齐到按钮上，按钮贴着屏幕底边（贴边截图）时下面放不下，菜单只剩几行要滚动；
/// 这时改成整块往上弹，放得下就照系统默认
final class UpPopUpButton: NSPopUpButton {
    override func mouseDown(with event: NSEvent) {
        guard isEnabled, let menu, let win = window, let screen = win.screen else { return super.mouseDown(with: event) }
        let r = win.convertToScreen(convert(bounds, to: nil))
        let sel = CGFloat(max(0, indexOfSelectedItem))
        let rowH = menu.size.height / CGFloat(max(1, menu.numberOfItems))
        // 选中项下面还有几行，按默认方式弹出时要往按钮下方伸这么多
        let below = menu.size.height - rowH * (sel + 1)
        if r.minY - below >= screen.visibleFrame.minY { return super.mouseDown(with: event) }
        menu.minimumWidth = r.width
        let top = min(r.maxY + menu.size.height + 4, screen.visibleFrame.maxY)
        menu.popUp(positioning: nil, at: NSPoint(x: r.minX, y: top), in: nil)
    }
}

final class IconButton: NSButton {
    var isOn = false { didSet { updateLook() } }
    var tint: NSColor = NSColor(white: 0.92, alpha: 1) { didSet { updateLook() } }

    init(symbol: String, tip: String, size: CGFloat = 32, pointSize: CGFloat = 15, target: AnyObject?, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(cfg) {
            // textformat 在中文界面会被系统换成「格式」两个字，固定用英文样式「Aa」
            image = symbol == "textformat" ? img.withLocale(Locale(identifier: "en")) : img
            imagePosition = .imageOnly
        } else {
            title = String(tip.prefix(1))
        }
        isBordered = false
        bezelStyle = .regularSquare
        toolTip = tip
        self.target = target
        self.action = action
        wantsLayer = true
        layer?.cornerRadius = 6
        updateLook()
    }
    /// 自己画的图标（模板图，跟着 tint 变色）
    convenience init(image img: NSImage, tip: String, size: CGFloat = 32, target: AnyObject?, action: Selector) {
        self.init(symbol: "", tip: tip, size: size, target: target, action: action)
        title = ""
        image = img
        imagePosition = .imageOnly
    }
    required init?(coder: NSCoder) { fatalError() }

    private func updateLook() {
        contentTintColor = isOn ? .white : tint
        layer?.backgroundColor = isOn ? NSColor(srgbRed: 0.04, green: 0.45, blue: 0.95, alpha: 1).cgColor : NSColor.clear.cgColor
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// 颜色圆点
final class ColorDot: NSButton {
    let color: NSColor
    var isOn = false { didSet { needsDisplay = true } }
    init(color: NSColor, target: AnyObject?, action: Selector) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
        isBordered = false
        title = ""
        self.target = target
        self.action = action
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: isOn ? 2 : 4, dy: isOn ? 2 : 4)
        color.setFill()
        NSBezierPath(ovalIn: r).fill()
        NSColor(white: 1, alpha: isOn ? 1 : 0.35).setStroke()
        let p = NSBezierPath(ovalIn: r.insetBy(dx: 0.75, dy: 0.75))
        p.lineWidth = isOn ? 2 : 1
        p.stroke()
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// 粗细圆点
final class SizeDot: NSButton {
    let dot: CGFloat
    var isOn = false { didSet { needsDisplay = true } }
    init(dot: CGFloat, target: AnyObject?, action: Selector) {
        self.dot = dot
        super.init(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        isBordered = false
        title = ""
        self.target = target
        self.action = action
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        if isOn {
            NSColor(srgbRed: 0.04, green: 0.45, blue: 0.95, alpha: 1).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        }
        NSColor(white: 0.92, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: bounds.midX - dot / 2, y: bounds.midY - dot / 2, width: dot, height: dot)).fill()
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

/// 文字样式预览按钮：直接用该样式画一个「字」
final class StyleChip: NSButton {
    let style: TextStyle
    var color: NSColor = .red { didSet { needsDisplay = true } }
    var isOn = false { didSet { needsDisplay = true } }
    /// 朴素样式：只写样式名，和「小 中 大」那种分段按钮一个样子（不预览颜色和描边）
    var plain = false { didSet { needsDisplay = true } }
    init(style: TextStyle, target: AnyObject?, action: Selector) {
        self.style = style
        let w = max(40, CGFloat(style.name.count) * 13 + 14)
        super.init(frame: NSRect(x: 0, y: 0, width: w, height: 28))
        isBordered = false
        title = ""
        toolTip = style.name
        self.target = target
        self.action = action
    }
    required init?(coder: NSCoder) { fatalError() }
    // 按钮默认是翻转坐标，文字路径按 y 向上画，这里改回来，否则字是倒的
    override var isFlipped: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        if plain {
            let bg = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
            (isOn ? NSColor(srgbRed: 0.04, green: 0.45, blue: 0.95, alpha: 1) : NSColor(white: 1, alpha: 0.08)).setFill()
            bg.fill()
            let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: isOn ? .semibold : .regular), .foregroundColor: NSColor(white: isOn ? 1 : 0.88, alpha: 1)]
            let t = NSAttributedString(string: style.name, attributes: a)
            let sz = t.size()
            t.draw(at: NSPoint(x: bounds.midX - sz.width / 2, y: bounds.midY - sz.height / 2))
            return
        }
        let bg = NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5)
        NSColor(white: isOn ? 0.45 : 0.28, alpha: 1).setFill()
        bg.fill()
        if isOn {
            NSColor(srgbRed: 0.04, green: 0.45, blue: 0.95, alpha: 1).setStroke()
            bg.lineWidth = 2
            bg.stroke()
        }
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        // 按钮上用这个样式写出样式名；白色时几种样式看起来一样，预览改用红色
        let name = style.name
        let f = Fonts.font(0, size: 12)
        let c = Palette.isLight(color) && color.usingColorSpace(.sRGB).map({ $0.blueComponent > 0.8 }) == true ? Palette.colors[0] : color
        let box = TextRender.box(name, font: f, style: style, topLeft: .zero)
        let tl = CGPoint(x: bounds.midX - box.width / 2, y: bounds.midY + box.height / 2)
        TextRender.draw(name, font: f, color: c, style: style, topLeft: tl, in: ctx)
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

func hudLabel(_ s: String, size: CGFloat = 12) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = .systemFont(ofSize: size)
    l.textColor = NSColor(white: 0.92, alpha: 1)
    l.sizeToFit()
    return l
}

func separator(height: CGFloat = 20) -> NSView {
    let v = NSView(frame: NSRect(x: 0, y: 0, width: 9, height: height))
    let line = NSView(frame: NSRect(x: 4, y: 0, width: 1, height: height))
    line.wantsLayer = true
    line.layer?.backgroundColor = NSColor(white: 1, alpha: 0.18).cgColor
    v.addSubview(line)
    return v
}

/// 菜单里的透明度滑杆：左边名字，右边百分比
final class OpacityMenuView: NSView {
    private let onChange: (Double) -> Void
    private let slider: NSSlider
    private let percent = NSTextField(labelWithString: "")
    init(value: Double, onChange: @escaping (Double) -> Void) {
        self.onChange = onChange
        slider = NSSlider(value: value * 100, minValue: 10, maxValue: 100, target: nil, action: nil)
        super.init(frame: .zero)
        let name = NSTextField(labelWithString: L("透明度"))
        name.font = .menuFont(ofSize: 0)
        name.sizeToFit()
        percent.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        percent.textColor = .secondaryLabelColor
        percent.alignment = .right
        slider.controlSize = .small
        slider.target = self
        slider.action = #selector(changed)
        let h: CGFloat = 30
        name.frame.origin = NSPoint(x: 14, y: (h - name.frame.height) / 2)
        slider.frame = NSRect(x: name.frame.maxX + 10, y: (h - 18) / 2, width: 110, height: 18)
        percent.frame = NSRect(x: slider.frame.maxX + 4, y: (h - 16) / 2, width: 42, height: 16)
        setFrameSize(NSSize(width: percent.frame.maxX + 14, height: h))
        [name, slider, percent].forEach(addSubview)
        percent.stringValue = "\(Int((value * 100).rounded()))%"
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func changed() {
        percent.stringValue = "\(Int(slider.doubleValue.rounded()))%"
        onChange(slider.doubleValue / 100)
    }
}

/// 工具条最左边的拖动柄（六个小点），鼠标事件交给所在的 HUDPanel 处理
final class DragGrip: NSView {
    init(tip: String) {
        super.init(frame: NSRect(x: 0, y: 0, width: 14, height: 28))
        toolTip = tip
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 1, alpha: 0.45).setFill()
        for col in 0..<2 {
            for row in 0..<3 {
                NSBezierPath(ovalIn: NSRect(x: 3.5 + CGFloat(col) * 5, y: bounds.midY - 6.25 + CGFloat(row) * 5, width: 2.5, height: 2.5)).fill()
            }
        }
    }
}

/// 把一排控件横向排进面板，返回面板宽度
@discardableResult
func layoutRow(_ views: [NSView], in panel: NSView, height: CGFloat, padding: CGFloat = 6, spacing: CGFloat = 2) -> CGFloat {
    panel.subviews.forEach { $0.removeFromSuperview() }
    var x = padding
    for v in views {
        v.frame.origin = NSPoint(x: x, y: (height - v.frame.height) / 2)
        panel.addSubview(v)
        x += v.frame.width + spacing
    }
    let w = x - spacing + padding
    panel.setFrameSize(NSSize(width: w, height: height))
    return w
}


/// 工具栏里 SF Symbols 没有合适的几个图标，自己画（细线条，和系统图标同一风格）
enum ToolIcons {
    private static func make(_ draw: @escaping (CGFloat) -> Void) -> NSImage {
        let s: CGFloat = 20
        let img = NSImage(size: NSSize(width: s, height: s), flipped: true) { _ in
            NSColor.black.set()
            draw(s)
            return true
        }
        img.isTemplate = true
        return img
    }
    private static func corners(_ r: NSRect, len: CGFloat) {
        let p = NSBezierPath()
        p.lineWidth = 1.5
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        for (cx, cy, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
            p.move(to: NSPoint(x: cx + dx * len, y: cy))
            p.line(to: NSPoint(x: cx, y: cy))
            p.line(to: NSPoint(x: cx, y: cy + dy * len))
        }
        p.stroke()
    }
    private static func text(_ t: String, _ size: CGFloat, weight: NSFont.Weight, center: NSPoint) {
        let a: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: NSColor.black]
        let str = NSAttributedString(string: t, attributes: a)
        let b = str.size()
        str.draw(at: NSPoint(x: center.x - b.width / 2, y: center.y - b.height / 2))
    }

    private static func roundRect(_ r: NSRect, _ rad: CGFloat) {
        let p = NSBezierPath(roundedRect: r, xRadius: rad, yRadius: rad)
        p.lineWidth = 1.5
        p.stroke()
    }
    private static func polyline(_ pts: [NSPoint], width: CGFloat = 1.5) {
        let p = NSBezierPath()
        p.lineWidth = width
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        p.move(to: pts[0])
        pts.dropFirst().forEach { p.line(to: $0) }
        p.stroke()
    }

    /// 识别文字：圆角框里一个「文」
    static let ocr = make { s in
        roundRect(NSRect(x: 3, y: 3, width: s - 6, height: s - 6), 3.5)
        text("文", 10, weight: .regular, center: NSPoint(x: s / 2, y: s / 2))
    }

    /// 长截图：上下两张拼起来的页面，下面一张带向下箭头
    /// 形状：方块和圆圈叠在一起（表示矩形、椭圆、菱形都在这里）
    static let shapes = make { _ in
        roundRect(NSRect(x: 2.5, y: 2.5, width: 10.5, height: 10.5), 2.5)
        let c = NSBezierPath(ovalIn: NSRect(x: 7.5, y: 7.5, width: 10, height: 10))
        c.lineWidth = 1.5
        c.stroke()
    }
    static let longShot = make { _ in
        roundRect(NSRect(x: 5, y: 3, width: 10, height: 6.2), 1.8)
        roundRect(NSRect(x: 5, y: 10.8, width: 10, height: 6.2), 1.8)
        polyline([NSPoint(x: 10, y: 12.3), NSPoint(x: 10, y: 15.4)], width: 1.3)
        polyline([NSPoint(x: 8.4, y: 13.9), NSPoint(x: 10, y: 15.5), NSPoint(x: 11.6, y: 13.9)], width: 1.3)
    }

    /// AI 美化：AI 两个字母 + 右上角小星星
    static let ai = make { s in
        text("AI", 14, weight: .semibold, center: NSPoint(x: 8.5, y: 11))
        let c = NSPoint(x: 16.5, y: 4), r: CGFloat = 3.2, k: CGFloat = 0.9
        let st = NSBezierPath()
        st.move(to: NSPoint(x: c.x, y: c.y - r))
        st.curve(to: NSPoint(x: c.x + r, y: c.y), controlPoint1: NSPoint(x: c.x + k * 0.3, y: c.y - k * 0.3), controlPoint2: NSPoint(x: c.x + k * 0.3, y: c.y - k * 0.3))
        st.curve(to: NSPoint(x: c.x, y: c.y + r), controlPoint1: NSPoint(x: c.x + k * 0.3, y: c.y + k * 0.3), controlPoint2: NSPoint(x: c.x + k * 0.3, y: c.y + k * 0.3))
        st.curve(to: NSPoint(x: c.x - r, y: c.y), controlPoint1: NSPoint(x: c.x - k * 0.3, y: c.y + k * 0.3), controlPoint2: NSPoint(x: c.x - k * 0.3, y: c.y + k * 0.3))
        st.curve(to: NSPoint(x: c.x, y: c.y - r), controlPoint1: NSPoint(x: c.x - k * 0.3, y: c.y - k * 0.3), controlPoint2: NSPoint(x: c.x - k * 0.3, y: c.y - k * 0.3))
        st.fill()
    }
}

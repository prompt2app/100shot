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
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
}

final class IconButton: NSButton {
    var isOn = false { didSet { updateLook() } }
    var tint: NSColor = NSColor(white: 0.92, alpha: 1) { didSet { updateLook() } }

    init(symbol: String, tip: String, size: CGFloat = 32, pointSize: CGFloat = 15, target: AnyObject?, action: Selector) {
        super.init(frame: NSRect(x: 0, y: 0, width: size, height: size))
        let cfg = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        if let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(cfg) {
            image = img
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

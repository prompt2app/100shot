import Cocoa

/// 带壳截图：给截图套上 Mac 窗口、浏览器、MacBook、iPhone、iPad 外壳（全部代码绘制）
enum ShellStyle: Int, CaseIterable {
    case macWindow = 0, browser, macbook, iphone, ipad
    var name: String {
        switch self {
        case .macWindow: return L("Mac 窗口")
        case .browser: return L("浏览器")
        case .macbook: return "MacBook"
        case .iphone: return "iPhone"
        case .ipad: return "iPad"
        }
    }
}

enum ShellBackground: Int, CaseIterable {
    case transparent = 0, sky, sunset, mint, grape, dark, white
    var name: String {
        switch self {
        case .transparent: return L("透明")
        case .sky: return L("天空")
        case .sunset: return L("晚霞")
        case .mint: return L("薄荷")
        case .grape: return L("葡萄")
        case .dark: return L("深空")
        case .white: return L("纯白")
        }
    }
    var colors: [NSColor]? {
        func c(_ h: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((h >> 16) & 0xff) / 255, green: CGFloat((h >> 8) & 0xff) / 255, blue: CGFloat(h & 0xff) / 255, alpha: 1)
        }
        switch self {
        case .transparent: return nil
        case .sky: return [c(0x4FACFE), c(0x00F2FE)]
        case .sunset: return [c(0xFA709A), c(0xFEE140)]
        case .mint: return [c(0x43E97B), c(0x38F9D7)]
        case .grape: return [c(0x667EEA), c(0xF093FB)]
        case .dark: return [c(0x232526), c(0x414345)]
        case .white: return [c(0xF5F5F7), c(0xFFFFFF)]
        }
    }
}

enum Shell {
    /// 生成带壳图片。img 是截图像素，scale 是像素/点
    static func render(_ img: CGImage, scale: CGFloat, style: ShellStyle, background: ShellBackground) -> CGImage? {
        let w = CGFloat(img.width) / scale
        let h = CGFloat(img.height) / scale

        // 1. 外壳尺寸（单位：点），content 是截图在外壳里的位置（外壳左下角为原点）
        var shellSize = CGSize.zero
        var content = CGRect.zero
        var deviceScreen = CGRect.zero
        switch style {
        case .macWindow:
            let bar: CGFloat = 28
            shellSize = CGSize(width: w, height: h + bar)
            content = CGRect(x: 0, y: 0, width: w, height: h)
        case .browser:
            let bar: CGFloat = 44
            shellSize = CGSize(width: w, height: h + bar)
            content = CGRect(x: 0, y: 0, width: w, height: h)
        case .macbook:
            let b = max(10, w * 0.028)
            let screenW = w + b * 2, screenH = h + b * 2 + b * 0.4
            let baseH = max(10, screenW * 0.042)
            shellSize = CGSize(width: screenW * 1.16, height: screenH + baseH)
            content = CGRect(x: (shellSize.width - w) / 2, y: baseH + b, width: w, height: h)
        case .iphone, .ipad:
            // 设备屏幕比例固定（iPhone 19.5:9，iPad 1.43:1），截图按原尺寸放进去，横图自动横屏
            let phone = style == .iphone
            let R: CGFloat = phone ? 19.5 / 9 : 1.43
            let portrait = h >= w
            let safe: CGFloat = phone ? 0.13 : 0   // 灵动岛那一条，按短边比例
            var sw: CGFloat, sh: CGFloat, area: CGRect
            if portrait {
                sw = max(w, h / (R - safe)); sh = sw * R
                area = CGRect(x: 0, y: 0, width: sw, height: sh - sw * safe)
            } else {
                sh = max(h, w / (R - safe * 2)); sw = sh * R
                area = CGRect(x: sh * safe, y: 0, width: sw - sh * safe * 2, height: sh)
            }
            let short = min(sw, sh)
            let b = short * (phone ? 0.045 : 0.05)
            shellSize = CGSize(width: sw + b * 2, height: sh + b * 2)
            deviceScreen = CGRect(x: b, y: b, width: sw, height: sh)
            // 竖屏贴着状态栏下面放，横屏居中
            let x = b + area.minX + (area.width - w) / 2
            let y = portrait ? b + area.maxY - h : b + (area.height - h) / 2
            content = CGRect(x: x, y: y, width: w, height: h)
        }

        // 2. 背景留白
        let hasBG = background.colors != nil
        let pad = hasBG ? max(48, max(shellSize.width, shellSize.height) * 0.08) : 40   // 透明背景也要留出阴影位置
        let total = CGSize(width: shellSize.width + pad * 2, height: shellSize.height + pad * 2)
        let W = Int((total.width * scale).rounded()), H = Int((total.height * scale).rounded())
        let cs = img.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }

        if let cols = background.colors {
            let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: cols.map(\.cgColor) as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: total.height), end: CGPoint(x: total.width, y: 0), options: [])
        }
        ctx.translateBy(x: pad, y: pad)
        let content0 = content
        let shellRect = CGRect(origin: .zero, size: shellSize)

        func shadowed(_ path: CGPath, fill: CGColor, blur: CGFloat = 30, alpha: CGFloat = 0.35) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -blur * 0.35), blur: blur, color: NSColor(white: 0, alpha: alpha).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(fill)
            ctx.fillPath()
            ctx.restoreGState()
        }
        func drawContent(radius: CGFloat, corners: CGRect? = nil) {
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: corners ?? content0, cornerWidth: radius, cornerHeight: radius, transform: nil))
            ctx.clip()
            ctx.interpolationQuality = .high
            ctx.draw(img, in: content0)
            ctx.restoreGState()
        }
        func trafficLights(y: CGFloat) {
            let cols: [UInt32] = [0xFF5F57, 0xFEBC2E, 0x28C840]
            for (i, h) in cols.enumerated() {
                let c = NSColor(srgbRed: CGFloat((h >> 16) & 0xff) / 255, green: CGFloat((h >> 8) & 0xff) / 255, blue: CGFloat(h & 0xff) / 255, alpha: 1)
                ctx.setFillColor(c.cgColor)
                ctx.fillEllipse(in: CGRect(x: 14 + CGFloat(i) * 20 - 6, y: y - 6, width: 12, height: 12))
            }
        }

        switch style {
        case .macWindow, .browser:
            let r: CGFloat = 10
            let body = CGPath(roundedRect: shellRect, cornerWidth: r, cornerHeight: r, transform: nil)
            shadowed(body, fill: NSColor(white: 0.93, alpha: 1).cgColor)
            ctx.saveGState()
            ctx.addPath(body)
            ctx.clip()
            ctx.setFillColor(NSColor(srgbRed: 0.92, green: 0.92, blue: 0.93, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: content0.maxY, width: shellSize.width, height: shellSize.height - content0.maxY))
            ctx.draw(img, in: content0)
            ctx.restoreGState()
            let barMid = content0.maxY + (shellSize.height - content0.maxY) / 2
            trafficLights(y: barMid)
            if style == .browser {
                // 地址栏
                let aw = min(shellSize.width * 0.5, 520), ah: CGFloat = 24
                let addr = CGRect(x: (shellSize.width - aw) / 2, y: barMid - ah / 2, width: aw, height: ah)
                ctx.addPath(CGPath(roundedRect: addr, cornerWidth: 7, cornerHeight: 7, transform: nil))
                ctx.setFillColor(NSColor.white.cgColor)
                ctx.fillPath()
                // 小锁
                let lx = addr.minX + 12, ly = addr.midY
                ctx.setFillColor(NSColor(white: 0.55, alpha: 1).cgColor)
                ctx.fill(CGRect(x: lx - 4, y: ly - 5, width: 8, height: 6))
                ctx.setStrokeColor(NSColor(white: 0.55, alpha: 1).cgColor)
                ctx.setLineWidth(1.3)
                ctx.addArc(center: CGPoint(x: lx, y: ly + 1), radius: 2.6, startAngle: 0, endAngle: .pi, clockwise: false)
                ctx.strokePath()
                for i in 0..<3 {
                    ctx.setFillColor(NSColor(white: 0.62, alpha: 1).cgColor)
                    ctx.fill(CGRect(x: shellSize.width - 28 - CGFloat(i) * 7, y: barMid - 1.2, width: 2.4, height: 2.4))
                }
            }
            // 细边
            ctx.addPath(body)
            ctx.setStrokeColor(NSColor(white: 0, alpha: 0.18).cgColor)
            ctx.setLineWidth(0.8)
            ctx.strokePath()

        case .macbook:
            let b = max(10, content0.width * 0.028)
            let bez = CGRect(x: content0.minX - b, y: content0.minY - b, width: content0.width + b * 2, height: content0.height + b * 2 + b * 0.4)
            let lid = CGPath(roundedRect: bez, cornerWidth: b * 1.4, cornerHeight: b * 1.4, transform: nil)
            shadowed(lid, fill: NSColor(white: 0.07, alpha: 1).cgColor, blur: 26, alpha: 0.3)
            ctx.addPath(lid)
            ctx.setStrokeColor(NSColor(white: 0.45, alpha: 1).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokePath()
            drawContent(radius: 3)
            // 摄像头
            ctx.setFillColor(NSColor(white: 0.22, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: bez.midX - 2.5, y: bez.maxY - b * 0.7 - 2.5, width: 5, height: 5))
            // 底座
            let baseH = bez.minY
            let base = CGMutablePath()
            base.move(to: CGPoint(x: 0, y: baseH * 0.35))
            base.addLine(to: CGPoint(x: shellSize.width, y: baseH * 0.35))
            base.addQuadCurve(to: CGPoint(x: shellSize.width * 0.985, y: 0), control: CGPoint(x: shellSize.width, y: 0))
            base.addLine(to: CGPoint(x: shellSize.width * 0.015, y: 0))
            base.addQuadCurve(to: CGPoint(x: 0, y: baseH * 0.35), control: CGPoint(x: 0, y: 0))
            base.closeSubpath()
            let top = CGRect(x: 0, y: baseH * 0.35, width: shellSize.width, height: baseH * 0.65)
            base.addRoundedRect(in: top, cornerWidth: 3, cornerHeight: 3)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: NSColor(white: 0, alpha: 0.3).cgColor)
            ctx.addPath(base)
            ctx.setFillColor(NSColor(srgbRed: 0.78, green: 0.79, blue: 0.81, alpha: 1).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(base)
            ctx.clip()
            let metal = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                   colors: [NSColor(srgbRed: 0.86, green: 0.87, blue: 0.89, alpha: 1).cgColor,
                                            NSColor(srgbRed: 0.66, green: 0.67, blue: 0.70, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(metal, start: CGPoint(x: 0, y: baseH), end: CGPoint(x: 0, y: 0), options: [])
            // 开合凹槽
            let notchW = shellSize.width * 0.14
            ctx.addPath(CGPath(roundedRect: CGRect(x: (shellSize.width - notchW) / 2, y: baseH * 0.62, width: notchW, height: baseH * 0.38 + 2),
                               cornerWidth: baseH * 0.3, cornerHeight: baseH * 0.3, transform: nil))
            ctx.setFillColor(NSColor(srgbRed: 0.6, green: 0.61, blue: 0.64, alpha: 1).cgColor)
            ctx.fillPath()

        case .iphone, .ipad:
            let phone = style == .iphone
            let scr = deviceScreen
            let short = min(scr.width, scr.height)
            let screenR = short * (phone ? 0.13 : 0.04)
            let outerR = screenR + scr.minX
            let body = CGPath(roundedRect: shellRect, cornerWidth: outerR, cornerHeight: outerR, transform: nil)
            shadowed(body, fill: NSColor(white: 0.06, alpha: 1).cgColor, blur: 28, alpha: 0.35)
            // 金属边
            ctx.addPath(CGPath(roundedRect: shellRect.insetBy(dx: 1, dy: 1), cornerWidth: outerR - 1, cornerHeight: outerR - 1, transform: nil))
            ctx.setStrokeColor(NSColor(srgbRed: 0.55, green: 0.56, blue: 0.6, alpha: 1).cgColor)
            ctx.setLineWidth(2)
            ctx.strokePath()
            // 屏幕：截图放不满的地方用截图边缘的颜色补齐
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: scr, cornerWidth: screenR, cornerHeight: screenR, transform: nil))
            ctx.clip()
            ctx.setFillColor(Shell.edgeColor(img))
            ctx.fill(scr)
            ctx.interpolationQuality = .high
            ctx.draw(img, in: content0)
            ctx.restoreGState()
            let portrait = scr.height >= scr.width
            if phone {
                // 灵动岛
                let iw = short * 0.3, ih = short * 0.085, m = short * 0.03
                let island = portrait
                    ? CGRect(x: scr.midX - iw / 2, y: scr.maxY - m - ih, width: iw, height: ih)
                    : CGRect(x: scr.minX + m, y: scr.midY - iw / 2, width: ih, height: iw)
                ctx.addPath(CGPath(roundedRect: island, cornerWidth: ih / 2, cornerHeight: ih / 2, transform: nil))
                ctx.setFillColor(NSColor.black.cgColor)
                ctx.fillPath()
            } else {
                // 前置摄像头在边框中间
                let c = portrait ? CGPoint(x: scr.midX, y: scr.maxY + scr.minY / 2) : CGPoint(x: scr.minX / 2, y: scr.midY)
                ctx.setFillColor(NSColor(white: 0.2, alpha: 1).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - 3, y: c.y - 3, width: 6, height: 6))
            }
        }
        return ctx.makeImage()
    }

    /// 截图四个角里出现最多的颜色（一般就是页面底色），用来补齐设备屏幕上没铺满的地方
    static func edgeColor(_ img: CGImage) -> CGColor {
        let w = img.width, h = img.height
        var counts: [UInt32: Int] = [:]
        var first: UInt32?
        for (x, y) in [(1, 1), (w - 2, 1), (1, h - 2), (w - 2, h - 2)] {
            guard x >= 0, y >= 0, let px = img.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { continue }
            var buf = [UInt8](repeating: 0, count: 4)
            guard let ctx = CGContext(data: &buf, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
            ctx.draw(px, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            let v = UInt32(buf[0]) << 16 | UInt32(buf[1]) << 8 | UInt32(buf[2])
            counts[v, default: 0] += 1
            if first == nil { first = v }
        }
        guard let top = counts.max(by: { $0.value < $1.value || ($0.value == $1.value && $1.key == first) })?.key else { return NSColor.white.cgColor }
        let v = counts[top] == 1 ? first! : top
        return CGColor(srgbRed: CGFloat(v >> 16 & 0xff) / 255, green: CGFloat(v >> 8 & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }
}

/// 带壳截图窗口：选外壳和背景，实时预览
final class ShellWindow: NSWindow, NSWindowDelegate {
    private static var open: [ShellWindow] = []
    private let source: CGImage
    private let scale: CGFloat
    private var result: CGImage?
    private let preview = NSImageView()
    private let styleControl = NSSegmentedControl(labels: ShellStyle.allCases.map(\.name), trackingMode: .selectOne, target: nil, action: nil)
    private let bgControl = NSSegmentedControl(labels: ShellBackground.allCases.map(\.name), trackingMode: .selectOne, target: nil, action: nil)

    static func open(_ img: CGImage, scale: CGFloat) {
        let w = ShellWindow(img, scale: scale)
        open.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    private init(_ img: CGImage, scale: CGFloat) {
        source = img
        self.scale = scale
        let W: CGFloat = 900, H: CGFloat = 640
        super.init(contentRect: NSRect(x: 0, y: 0, width: W, height: H), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        title = L("带壳截图")
        isReleasedWhenClosed = false
        delegate = self
        minSize = NSSize(width: 700, height: 480)
        center()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))

        preview.frame = NSRect(x: 12, y: 96, width: W - 24, height: H - 108)
        preview.autoresizingMask = [.width, .height]
        preview.imageScaling = .scaleProportionallyDown
        preview.wantsLayer = true
        // 棋盘格背景，透明部分看得出来
        preview.layer?.backgroundColor = NSColor(patternImage: ShellWindow.checker()).cgColor
        preview.layer?.cornerRadius = 6
        root.addSubview(preview)

        let d = UserDefaults.standard
        styleControl.selectedSegment = d.integer(forKey: "shellStyle")
        bgControl.selectedSegment = d.object(forKey: "shellBG2") as? Int ?? ShellBackground.transparent.rawValue
        for (c, y, label) in [(styleControl, 56, L("外壳")), (bgControl, 16, L("背景"))] as [(NSSegmentedControl, CGFloat, String)] {
            let l = NSTextField(labelWithString: label)
            l.frame = NSRect(x: 14, y: y + 3, width: 40, height: 18)
            l.autoresizingMask = [.maxYMargin]
            root.addSubview(l)
            c.target = self
            c.action = #selector(refreshPreview)
            c.sizeToFit()
            c.frame.origin = NSPoint(x: 52, y: y)
            c.autoresizingMask = [.maxYMargin]
            root.addSubview(c)
        }
        var x = W - 12
        for (t, sel) in [(L("AI 美化"), #selector(aiAction)), (L("贴到屏幕"), #selector(pinAction)), (L("另存为…"), #selector(saveAsAction)), (L("保存"), #selector(saveAction)), (L("复制"), #selector(copyAction))] {
            let b = NSButton(title: t, target: self, action: sel)
            b.bezelStyle = .rounded
            b.sizeToFit()
            x -= b.frame.width
            b.frame.origin = NSPoint(x: x, y: 12)
            b.autoresizingMask = [.minXMargin, .maxYMargin]
            if t == L("复制") { b.keyEquivalent = "\r" }
            root.addSubview(b)
            x -= 6
        }
        contentView = root
        refreshPreview()
    }

    private static func checker() -> NSImage {
        let img = NSImage(size: NSSize(width: 16, height: 16))
        img.lockFocus()
        NSColor(white: 0.85, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 16, height: 16).fill()
        NSColor(white: 0.7, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: 8, height: 8).fill()
        NSRect(x: 8, y: 8, width: 8, height: 8).fill()
        img.unlockFocus()
        return img
    }

    @objc private func refreshPreview() {
        let style = ShellStyle(rawValue: max(styleControl.selectedSegment, 0)) ?? .macWindow
        let bg = ShellBackground(rawValue: max(bgControl.selectedSegment, 0)) ?? .transparent
        UserDefaults.standard.set(style.rawValue, forKey: "shellStyle")
        UserDefaults.standard.set(bg.rawValue, forKey: "shellBG2")
        result = Shell.render(source, scale: scale, style: style, background: bg)
        if let r = result { preview.image = Output.nsImage(r, scale: scale) }
    }

    @objc private func copyAction() { if let r = result { Output.copy(r, scale: scale); Toast.show(L("已复制")) } }
    @objc private func saveAction() { if let r = result, let u = Output.save(r) { Toast.show(LF("已保存：%@", u.lastPathComponent)) } }
    @objc private func saveAsAction() { if let r = result { Output.saveAs(r) } }
    @objc private func pinAction() {
        guard let r = result else { return }
        let c = NSEvent.mouseLocation
        let s = NSSize(width: CGFloat(r.width) / scale, height: CGFloat(r.height) / scale)
        PinWindow.pin(r, scale: scale, at: NSRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: min(s.width, 1000), height: min(s.height, 760)))
    }
    @objc private func aiAction() { if let r = result { AIWindow.open(r, scale: scale) } }

    func windowWillClose(_ notification: Notification) {
        ShellWindow.open.removeAll { $0 === self }
    }
}

import Cocoa
import CoreText

enum Tool: Int {
    case none = 0, rect, ellipse, arrow, pen, text, mosaic, number, diamond, line, eraser

    /// 能用手绘风格画的工具
    var sketchable: Bool { [.rect, .ellipse, .arrow, .pen, .diamond, .line].contains(self) }
}

enum Palette {
    static let colors: [NSColor] = [
        NSColor(srgbRed: 1.00, green: 0.23, blue: 0.19, alpha: 1), // 红
        NSColor(srgbRed: 1.00, green: 0.83, blue: 0.00, alpha: 1), // 黄
        NSColor(srgbRed: 0.20, green: 0.78, blue: 0.35, alpha: 1), // 绿
        NSColor(srgbRed: 0.04, green: 0.52, blue: 1.00, alpha: 1), // 蓝
        NSColor(srgbRed: 0.69, green: 0.32, blue: 0.87, alpha: 1), // 紫
        NSColor(srgbRed: 1.00, green: 0.18, blue: 0.47, alpha: 1), // 粉
        NSColor(srgbRed: 1.00, green: 1.00, blue: 1.00, alpha: 1), // 白
        NSColor(srgbRed: 0.08, green: 0.08, blue: 0.09, alpha: 1), // 黑
    ]
    static let lineWidths: [CGFloat] = [2, 4, 7]
    static let mosaicWidths: [CGFloat] = [14, 24, 40]
    static let numberRadius: [CGFloat] = [11, 14, 18]
    static let textSizes: [CGFloat] = [18, 26, 38, 56]
    static let textSizeNames = [L("小"), L("中"), L("大"), L("特大")]

    static func isLight(_ c: NSColor) -> Bool {
        guard let s = c.usingColorSpace(.sRGB) else { return false }
        return 0.299 * s.redComponent + 0.587 * s.greenComponent + 0.114 * s.blueComponent > 0.62
    }
}

// MARK: - 字体

struct FontChoice {
    let name: String
    let font: (CGFloat) -> NSFont?
}

enum Fonts {
    /// 注册 App 里自带的开源字体（OFL 协议）
    static func registerBundled() {
        guard let dir = Bundle.main.resourceURL?.appendingPathComponent("Fonts"),
              let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where ["ttf", "otf"].contains(f.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
        }
    }

    private static func named(_ n: String) -> (CGFloat) -> NSFont? { { NSFont(name: n, size: $0) } }

    /// 思源黑体可变字体，取最粗 900
    private static func notoBlack(_ size: CGFloat) -> NSFont? {
        let wght = 0x7767_6874 // 'wght'
        let desc = CTFontDescriptorCreateWithAttributes([
            kCTFontFamilyNameAttribute: "Noto Sans SC",
            kCTFontVariationAttribute: [wght: 900],
        ] as CFDictionary)
        let f = CTFontCreateWithFontDescriptor(desc, size, nil)
        guard (CTFontCopyFamilyName(f) as String) == "Noto Sans SC" else { return nil }
        return f as NSFont
    }

    static let all: [FontChoice] = {
        let candidates: [FontChoice] = [
            FontChoice(name: L("思源黑体 特粗"), font: notoBlack),
            FontChoice(name: L("苹方 粗体"), font: named("PingFangSC-Semibold")),
            FontChoice(name: L("得意黑"), font: named("SmileySans-Oblique")),
            FontChoice(name: L("站酷快乐体"), font: named("ZCOOLKuaiLe-Regular")),
            FontChoice(name: L("庆科黄油体"), font: named("ZCOOLQingKeHuangYou-Regular")),
            FontChoice(name: L("马善政毛笔"), font: named("MaShanZheng-Regular")),
            FontChoice(name: L("宋体 特粗"), font: named("STSongti-SC-Black")),
            FontChoice(name: L("楷体 粗"), font: named("STKaitiSC-Bold")),
            FontChoice(name: L("手写体"), font: named("HanziPenSC-W5")),
            FontChoice(name: L("苹方 常规"), font: named("PingFangSC-Regular")),
        ]
        return candidates.filter { $0.font(20) != nil }
    }()

    private static var cache: [String: NSFont] = [:]

    static func font(_ index: Int, size: CGFloat) -> NSFont {
        let i = min(max(index, 0), all.count - 1)
        let key = "\(i)-\(size)"
        if let f = cache[key] { return f }
        let f = all[i].font(size) ?? .boldSystemFont(ofSize: size)
        cache[key] = f
        return f
    }
}

// MARK: - 文字样式（参考自媒体封面字）

enum TextStyle: Int, CaseIterable {
    case plain = 0, whiteStroke, bold, label, highlight, shadow

    var name: String {
        switch self {
        case .plain: return L("纯色")
        case .whiteStroke: return L("白描边")
        case .bold: return L("爆款")
        case .label: return L("标签")
        case .highlight: return L("荧光笔")
        case .shadow: return L("投影")
        }
    }
}

/// 文字主题：字体 + 样式 + 颜色 + 字号一键套用（参考常见自媒体平台的文字风格）
struct TextTheme {
    let name: String
    let font: String        // Fonts.all 里的名字，没装这个字体就退回第一个
    let style: TextStyle
    let color: Int          // Palette.colors 下标
    let size: Int           // Palette.textSizes 下标

    /// font 可以写多个候选，用 | 分隔，取第一个装了的
    var fontIndex: Int {
        for n in font.split(separator: "|") { if let i = Fonts.all.firstIndex(where: { $0.name == L(String(n)) }) { return i } }
        return 0
    }

    static let all: [TextTheme] = [
        TextTheme(name: L("爆款标题"), font: "思源黑体 特粗", style: .bold, color: 1, size: 2),
        TextTheme(name: L("小红书"), font: "得意黑", style: .whiteStroke, color: 0, size: 2),
        TextTheme(name: L("抖音字幕"), font: "思源黑体 特粗", style: .bold, color: 6, size: 1),
        TextTheme(name: L("科技蓝标签"), font: "苹方 粗体", style: .label, color: 3, size: 1),
        TextTheme(name: L("重点标记"), font: "苹方 粗体", style: .highlight, color: 1, size: 1),
        TextTheme(name: L("可爱手账"), font: "站酷快乐体", style: .whiteStroke, color: 5, size: 2),
        TextTheme(name: L("国风书法"), font: "马善政毛笔", style: .shadow, color: 7, size: 3),
        TextTheme(name: L("简洁说明"), font: "苹方 常规", style: .plain, color: 0, size: 0),
        TextTheme(name: L("手写笔记"), font: "手写体|站酷快乐体", style: .plain, color: 7, size: 1),
        TextTheme(name: L("白板正文"), font: "苹方 常规", style: .plain, color: 7, size: 1),
    ]

    /// 当前设置正好是哪个主题（手动改过就返回 nil，显示「自定义」）
    static func matching(style: TextStyle, font: Int, color: Int, size: Int) -> Int? {
        all.firstIndex { $0.style == style && $0.fontIndex == font && $0.color == color && $0.size == size }
    }

    /// 菜单里的预览图：用主题本身的样式写出主题名
    /// 预览图画一次就存起来（以前是每次重建选项栏、每次弹菜单都重新描边）
    private static var previewCache: [String: NSImage] = [:]

    func preview() -> NSImage {
        if let img = TextTheme.previewCache[name] { return img }
        let img = makePreview()
        TextTheme.previewCache[name] = img
        return img
    }

    private func makePreview() -> NSImage {
        let f = Fonts.font(fontIndex, size: 17)
        let box = TextRender.box(name, font: f, style: style, topLeft: .zero)
        let size = NSSize(width: ceil(box.width) + 4, height: ceil(box.height) + 4)
        let scale: CGFloat = 2
        guard let ctx = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return NSImage(size: size) }
        ctx.scaleBy(x: scale, y: scale)
        TextRender.draw(name, font: f, color: Palette.colors[color], style: style, topLeft: CGPoint(x: 2, y: size.height - 2), in: ctx)
        guard let cg = ctx.makeImage() else { return NSImage(size: size) }
        return NSImage(cgImage: cg, size: size)
    }
}

enum TextRender {
    struct Layout {
        let path: CGPath   // y 向上，原点在文字框左下角
        let size: CGSize
    }

    /// 排版结果缓存：鼠标每动一下都要算文字框位置，不缓存的话每次都要重新取字形轮廓
    private static var layoutCache: [String: Layout] = [:]
    private static var layoutOrder: [String] = []

    static func layout(_ text: String, font: NSFont) -> Layout {
        let key = "\(font.fontName)|\(font.pointSize)|\(text)"
        if let l = layoutCache[key] { return l }
        let l = makeLayout(text, font: font)
        layoutCache[key] = l; layoutOrder.append(key)
        if layoutOrder.count > 200 { layoutCache.removeValue(forKey: layoutOrder.removeFirst()) }
        return l
    }

    private static func makeLayout(_ text: String, font: NSFont) -> Layout {
        let lines = text.isEmpty ? [" "] : text.components(separatedBy: "\n")
        let ascent = font.ascender
        let descent = -font.descender
        let lineH = ceil(ascent + descent + font.pointSize * 0.12)
        let total = lineH * CGFloat(lines.count)
        let path = CGMutablePath()
        var maxW: CGFloat = 0
        for (i, line) in lines.enumerated() {
            let attr = NSAttributedString(string: line, attributes: [.font: font])
            let ct = CTLineCreateWithAttributedString(attr)
            maxW = max(maxW, CGFloat(CTLineGetTypographicBounds(ct, nil, nil, nil)))
            let baseline = total - CGFloat(i) * lineH - ascent
            guard let runs = CTLineGetGlyphRuns(ct) as? [CTRun] else { continue }
            for run in runs {
                let attrs = CTRunGetAttributes(run) as NSDictionary
                let runFont = attrs[kCTFontAttributeName as String] as! CTFont
                let n = CTRunGetGlyphCount(run)
                var glyphs = [CGGlyph](repeating: 0, count: n)
                var pos = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &pos)
                for k in 0..<n {
                    if let gp = CTFontCreatePathForGlyph(runFont, glyphs[k], nil) {
                        path.addPath(gp, transform: CGAffineTransform(translationX: pos[k].x, y: baseline + pos[k].y))
                    }
                }
            }
        }
        return Layout(path: path, size: CGSize(width: max(ceil(maxW), font.pointSize * 0.5), height: total))
    }

    static func padding(_ style: TextStyle, _ fs: CGFloat) -> CGFloat {
        switch style {
        case .plain: return 2
        case .whiteStroke: return fs * 0.12
        case .bold: return fs * 0.16
        case .label: return fs * 0.35
        case .highlight: return fs * 0.18
        case .shadow: return fs * 0.2
        }
    }

    /// 文字框（含内边距）的位置，topLeft 是左上角
    static func box(_ text: String, font: NSFont, style: TextStyle, topLeft: CGPoint) -> CGRect {
        let lay = layout(text, font: font)
        let pad = padding(style, font.pointSize)
        return CGRect(x: topLeft.x, y: topLeft.y - lay.size.height - pad * 2,
                      width: lay.size.width + pad * 2, height: lay.size.height + pad * 2)
    }

    @discardableResult
    static func draw(_ text: String, font: NSFont, color: NSColor, style: TextStyle, topLeft: CGPoint, in ctx: CGContext) -> CGRect {
        let lay = layout(text, font: font)
        let fs = font.pointSize
        let pad = padding(style, fs)
        let box = CGRect(x: topLeft.x, y: topLeft.y - lay.size.height - pad * 2,
                         width: lay.size.width + pad * 2, height: lay.size.height + pad * 2)
        let c = color.cgColor
        ctx.saveGState()
        defer { ctx.restoreGState() }

        func strokePath(_ width: CGFloat, _ col: CGColor) {
            ctx.addPath(lay.path)
            ctx.setLineWidth(width)
            ctx.setLineJoin(.round)
            ctx.setLineCap(.round)
            ctx.setStrokeColor(col)
            ctx.strokePath()
        }
        func fillPath(_ col: CGColor) {
            ctx.addPath(lay.path)
            ctx.setFillColor(col)
            ctx.fillPath()
        }

        switch style {
        case .label:
            let bg = CGPath(roundedRect: box, cornerWidth: fs * 0.28, cornerHeight: fs * 0.28, transform: nil)
            ctx.addPath(bg)
            ctx.setFillColor(c)
            ctx.fillPath()
        case .highlight:
            // 荧光笔：整行刷一道马克笔色，深色背景上也看得清
            let hl = box.insetBy(dx: 0, dy: pad * 0.5)
            ctx.addPath(CGPath(roundedRect: hl, cornerWidth: 2, cornerHeight: 2, transform: nil))
            ctx.setFillColor(color.withAlphaComponent(0.85).cgColor)
            ctx.fillPath()
        default: break
        }

        ctx.translateBy(x: box.minX + pad, y: box.minY + pad)
        switch style {
        case .plain:
            fillPath(c)
        case .whiteStroke:
            let edge: CGColor = Palette.isLight(color) ? NSColor.black.cgColor : NSColor.white.cgColor
            strokePath(fs * 0.18, edge)
            fillPath(c)
        case .bold:
            // 爆款字：粗黑描边 + 右下硬投影
            ctx.saveGState()
            ctx.translateBy(x: fs * 0.06, y: -fs * 0.06)
            strokePath(fs * 0.16, NSColor.black.cgColor)
            fillPath(NSColor.black.cgColor)
            ctx.restoreGState()
            strokePath(fs * 0.14, NSColor.black.cgColor)
            fillPath(c)
        case .label:
            fillPath(Palette.isLight(color) ? NSColor.black.cgColor : NSColor.white.cgColor)
        case .highlight:
            fillPath(Palette.isLight(color) ? NSColor(white: 0.1, alpha: 1).cgColor : NSColor.white.cgColor)
        case .shadow:
            ctx.setShadow(offset: CGSize(width: 0, height: -fs * 0.06), blur: fs * 0.3, color: NSColor(white: 0, alpha: 0.75).cgColor)
            fillPath(c)
        }
        return box
    }
}

// MARK: - 标注

final class Annotation {
    let tool: Tool
    var color: NSColor
    var width: CGFloat            // 线宽 / 马赛克笔刷 / 序号半径
    var points: [CGPoint] = []
    var text = ""
    var fontIndex = 0
    var fontSize: CGFloat = 26
    var style: TextStyle = .bold
    var number = 0
    var numberStyle: NumberStyle = .solid
    /// 手绘风格（类似 Excalidraw），seed 固定每条线的抖动，重画时形状不会跳
    var sketch = false
    let seed = UInt64.random(in: 1...UInt64.max)
    var arrowHead: ArrowHead = .solid
    var fill: Int = 0                 // 0 不填充，1 淡色（边框色调淡），2 实心（和边框同色）
    var opacity: CGFloat = 1

    init(tool: Tool, color: NSColor, width: CGFloat) {
        self.tool = tool
        self.color = color
        self.width = width
    }

    var start: CGPoint { points.first ?? .zero }
    var end: CGPoint { points.last ?? .zero }

    var font: NSFont { Fonts.font(fontIndex, size: fontSize) }

    /// 文字和序号的范围，用于点选拖动
    var hitBox: CGRect {
        switch tool {
        case .text: return TextRender.box(text, font: font, style: style, topLeft: start)
        case .number:
            let m = width * (numberStyle == .glow ? 1.5 : 1)
            let up = numberStyle == .pin ? width * 1.9 : m
            return CGRect(x: start.x - m, y: start.y - m, width: m * 2, height: m + up)
        default:
            let xs = points.map(\.x), ys = points.map(\.y)
            guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return .zero }
            return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).insetBy(dx: -width, dy: -width)
        }
    }

    func offset(by d: CGVector) {
        points = points.map { CGPoint(x: $0.x + d.dx, y: $0.y + d.dy) }
    }

    func draw(in ctx: CGContext, mosaic: CGImage?, mosaicRect: CGRect) {
        pendingCtx = ctx
        defer { pendingCtx = nil }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let c = color.cgColor
        ctx.setStrokeColor(c)
        ctx.setFillColor(c)
        ctx.setLineWidth(width)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        // 半透明时整组一起变透明，线条交叠处不会更深
        let faded = opacity < 0.99
        if faded { ctx.setAlpha(opacity); ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
        defer { if faded { ctx.endTransparencyLayer() } }

        if fill > 0, let shape = shapePath() {
            // 填充色跟边框走，不会出现黄框配粉底这种打架的配色
            let fc = fill == 2 ? color : color.withAlphaComponent(color.alphaComponent * 0.22)
            ctx.saveGState()
            ctx.addPath(shape)
            ctx.setFillColor(fc.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
        }

        if sketch && tool.sketchable {
            var sk = Sketch(seed: seed)
            sk.draw(self, in: ctx)
            return
        }

        switch tool {
        case .none, .eraser:
            break
        case .diamond:
            let r = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
            let p = CGMutablePath()
            p.addLines(between: [CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.minX, y: r.midY)])
            p.closeSubpath()
            ctx.addPath(p)
            ctx.strokePath()
        case .line:
            ctx.move(to: start); ctx.addLine(to: end)
            ctx.strokePath()
        case .rect:
            let r = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: min(3, r.width / 2), cornerHeight: min(3, r.height / 2), transform: nil))
            ctx.strokePath()
        case .ellipse:
            let r = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
            ctx.strokeEllipse(in: r)
        case .arrow:
            if arrowHead == .solid { drawArrow(ctx) } else { ArrowHeads.draw(self, in: ctx, line: { a, b, c in c.move(to: a); c.addLine(to: b); c.strokePath() }) }
        case .pen:
            ctx.addPath(smoothPath())
            ctx.strokePath()
        case .mosaic:
            guard let mosaic else { break }
            ctx.addPath(smoothPath())
            ctx.setLineWidth(width)
            ctx.replacePathWithStrokedPath()
            ctx.clip()
            ctx.draw(mosaic, in: mosaicRect)
        case .text:
            drawTextCached(ctx)
        case .number:
            drawNumber(ctx)
        }
    }

    /// 文字画好一次就存成图片，后面重画（移动、别的标注变化、打字时其他文字）直接贴图。
    /// 描边字（爆款、小红书、抖音）每次描边很慢，20 个字要十几毫秒
    private var textCache: (key: String, image: CGImage, rect: CGRect)?

    private func drawTextCached(_ ctx: CGContext) {
        let scale = max(1, abs(ctx.userSpaceToDeviceSpaceTransform.a))
        let f = font
        let key = "\(text)|\(f.fontName)|\(f.pointSize)|\(style.rawValue)|\(color.description)|\(scale)"
        let box = TextRender.box(text, font: f, style: style, topLeft: start)
        if let c = textCache, c.key == key {
            ctx.draw(c.image, in: c.rect.offsetBy(dx: box.minX, dy: box.minY))
            return
        }
        let m = ceil(f.pointSize * 0.6)   // 描边、投影会超出文字框，留足边
        let local = CGRect(x: -m, y: -m, width: box.width + m * 2, height: box.height + m * 2)
        let w = Int(ceil(local.width * scale)), h = Int(ceil(local.height * scale))
        guard w > 0, h > 0, w * h < 40_000_000,
              let bctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            TextRender.draw(text, font: f, color: color, style: style, topLeft: start, in: ctx)
            return
        }
        bctx.scaleBy(x: scale, y: scale)
        bctx.translateBy(x: m, y: m)
        TextRender.draw(text, font: f, color: color, style: style, topLeft: CGPoint(x: 0, y: box.height), in: bctx)
        guard let img = bctx.makeImage() else { return }
        let rect = CGRect(x: -m, y: -m, width: CGFloat(w) / scale, height: CGFloat(h) / scale)
        textCache = (key, img, rect)
        ctx.draw(img, in: rect.offsetBy(dx: box.minX, dy: box.minY))
    }

    /// 序号：圆润的粗数字，5 种样式
    private func drawNumber(_ ctx: CGContext) {
        let r = width, c = start
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        let light = Palette.isLight(color)
        var numColor: CGColor = light ? NSColor(white: 0.1, alpha: 1).cgColor : NSColor.white.cgColor
        switch numberStyle {
        case .solid:
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: NSColor(white: 0, alpha: 0.35).cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(max(1.5, r * 0.12))
            ctx.strokeEllipse(in: circle.insetBy(dx: 1, dy: 1))
        case .outline:
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: NSColor(white: 0, alpha: 0.3).cgColor)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: circle)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(max(2, r * 0.18))
            ctx.strokeEllipse(in: circle.insetBy(dx: r * 0.09, dy: r * 0.09))
            numColor = light ? NSColor(white: 0.1, alpha: 1).cgColor : color.cgColor
        case .square:
            let sq = circle.insetBy(dx: r * 0.06, dy: r * 0.06)
            ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: NSColor(white: 0, alpha: 0.3).cgColor)
            ctx.addPath(CGPath(roundedRect: sq, cornerWidth: r * 0.4, cornerHeight: r * 0.4, transform: nil))
            ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
        case .pin:
            // 定位针：圆头 + 往下的尖，尖端指在点击位置下方
            let head = CGPoint(x: c.x, y: c.y + r * 0.9)
            let p = CGMutablePath()
            p.addArc(center: head, radius: r, startAngle: -.pi / 2 - 0.75, endAngle: -.pi / 2 + 0.75, clockwise: true)
            p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r * 0.9), control: CGPoint(x: c.x + r * 0.35, y: c.y - r * 0.2))
            p.addQuadCurve(to: CGPoint(x: head.x + cos(-.pi / 2 - 0.75) * r, y: head.y + sin(-.pi / 2 - 0.75) * r), control: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.2))
            p.closeSubpath()
            ctx.setShadow(offset: CGSize(width: 0, height: -1.5), blur: 4, color: NSColor(white: 0, alpha: 0.35).cgColor)
            ctx.addPath(p)
            ctx.fillPath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            drawDigits(numColor, center: head, r: r * 0.92)
            return
        case .glow:
            ctx.setFillColor(color.withAlphaComponent(0.28).cgColor)
            ctx.fillEllipse(in: circle.insetBy(dx: -r * 0.45, dy: -r * 0.45))
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: circle)
        }
        drawDigits(numColor, center: c, r: r)
    }

    private func drawDigits(_ col: CGColor, center: CGPoint, r: CGFloat) {
        let s = "\(number)"
        var f = NSFont.systemFont(ofSize: r * (s.count > 1 ? 1.0 : 1.2), weight: .heavy)
        if let d = f.fontDescriptor.withDesign(.rounded), let rf = NSFont(descriptor: d, size: f.pointSize) { f = rf }
        let lay = TextRender.layout(s, font: f)
        ctx_fill(lay.path, at: CGPoint(x: center.x - lay.size.width / 2, y: center.y - lay.size.height / 2 + r * 0.03), col)
    }

    private var pendingCtx: CGContext?
    private func ctx_fill(_ path: CGPath, at o: CGPoint, _ col: CGColor) {
        guard let ctx = pendingCtx else { return }
        ctx.saveGState()
        ctx.translateBy(x: o.x, y: o.y)
        ctx.addPath(path)
        ctx.setFillColor(col)
        ctx.fillPath()
        ctx.restoreGState()
    }

    var bounds: CGRect { CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y)) }

    /// 可填充形状的轮廓（填充底色用）
    func shapePath() -> CGPath? {
        let r = bounds
        guard r.width > 1, r.height > 1 else { return nil }
        switch tool {
        case .rect: return CGPath(roundedRect: r, cornerWidth: sketch ? Sketch.cornerRadius(r) : min(3, r.width / 2), cornerHeight: sketch ? Sketch.cornerRadius(r) : min(3, r.height / 2), transform: nil)
        case .ellipse: return CGPath(ellipseIn: r, transform: nil)
        case .diamond:
            let p = CGMutablePath()
            p.addLines(between: [CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.minX, y: r.midY)])
            p.closeSubpath()
            return p
        default: return nil
        }
    }

    /// 橡皮擦用：点 p 是否碰到这个标注
    func hit(_ p: CGPoint, radius: CGFloat) -> Bool {
        switch tool {
        case .text, .number: return hitBox.insetBy(dx: -radius, dy: -radius).contains(p)
        case .pen, .mosaic:
            let r = radius + width / 2
            return points.contains { hypot($0.x - p.x, $0.y - p.y) <= r }
        case .line, .arrow:
            let bow = sketch ? min(hypot(end.x - start.x, end.y - start.y) * 0.035, 14) : 0   // 手绘线是弯的，多留一点
            return Annotation.distance(p, start, end) <= radius + width + bow
        case .rect, .ellipse, .diamond:
            if fill > 0, let sp = shapePath(), sp.contains(p) { return true }
            guard let sp = shapePath() else { return false }
            return sp.copy(strokingWithWidth: radius * 2 + width, lineCap: .round, lineJoin: .round, miterLimit: 1).contains(p)
        case .none, .eraser: return false
        }
    }

    static func distance(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let l2 = dx * dx + dy * dy
        guard l2 > 0 else { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2))
        return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
    }

    func smoothPath() -> CGPath {
        let p = CGMutablePath()
        guard let first = points.first else { return p }
        p.move(to: first)
        if points.count == 1 {
            p.addLine(to: CGPoint(x: first.x + 0.1, y: first.y))
            return p
        }
        for i in 1..<points.count {
            let mid = CGPoint(x: (points[i - 1].x + points[i].x) / 2, y: (points[i - 1].y + points[i].y) / 2)
            p.addQuadCurve(to: mid, control: points[i - 1])
        }
        p.addLine(to: points.last!)
        return p
    }

    private func drawArrow(_ ctx: CGContext) {
        let s = start, e = end
        let dx = e.x - s.x, dy = e.y - s.y
        let len = hypot(dx, dy)
        guard len > 2 else { return }
        let ux = dx / len, uy = dy / len
        let px = -uy, py = ux
        let headLen = min(max(14, width * 4.5), len * 0.6)
        let headHalf = headLen * 0.45
        let shaftHalf = min(width * 0.6, headHalf * 0.6)
        let tailHalf = shaftHalf * 0.35
        let base = CGPoint(x: e.x - ux * headLen, y: e.y - uy * headLen)
        let neck = CGPoint(x: e.x - ux * headLen * 0.82, y: e.y - uy * headLen * 0.82)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: s.x + px * tailHalf, y: s.y + py * tailHalf))
        p.addLine(to: CGPoint(x: neck.x + px * shaftHalf, y: neck.y + py * shaftHalf))
        p.addLine(to: CGPoint(x: base.x + px * headHalf, y: base.y + py * headHalf))
        p.addLine(to: e)
        p.addLine(to: CGPoint(x: base.x - px * headHalf, y: base.y - py * headHalf))
        p.addLine(to: CGPoint(x: neck.x - px * shaftHalf, y: neck.y - py * shaftHalf))
        p.addLine(to: CGPoint(x: s.x - px * tailHalf, y: s.y - py * tailHalf))
        p.closeSubpath()
        ctx.addPath(p)
        ctx.setLineWidth(1)
        ctx.drawPath(using: .fillStroke)
    }
}


// MARK: - 箭头样式（参考 Excalidraw）

enum NumberStyle: Int, CaseIterable {
    case solid = 0, outline, square, pin, glow
    var name: String { [L("实心"), L("描边"), L("方块"), L("定位针"), L("光晕")][rawValue] }
}

enum ArrowHead: Int, CaseIterable {
    case solid = 0, open, triangle, dot, double, none
    var name: String { [L("粗箭头"), L("开口"), L("三角"), L("圆点"), L("双向"), L("直线")][rawValue] }
    /// 下拉里的小图标，直接用真正的画法画，和画出来的样子一致
    var icon: NSImage {
        let img = NSImage(size: NSSize(width: 28, height: 14), flipped: false) { r in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let a = Annotation(tool: .arrow, color: .black, width: 1.6)
            a.arrowHead = self
            a.points = [CGPoint(x: 2, y: r.midY), CGPoint(x: self == .dot ? 22 : 26, y: r.midY)]
            a.draw(in: ctx, mosaic: nil, mosaicRect: .zero)
            return true
        }
        img.isTemplate = true
        return img
    }
}

enum ArrowHeads {
    /// 画杆和箭头。line 负责画一段线（普通模式直线，手绘模式带抖动）
    static func draw(_ a: Annotation, in ctx: CGContext, line: (CGPoint, CGPoint, CGContext) -> Void) {
        let s = a.start, e = a.end
        let len = hypot(e.x - s.x, e.y - s.y)
        guard len > 2 else { return }
        let w = ctx_lineWidth(a)
        let ang = atan2(e.y - s.y, e.x - s.x)
        let head = min(max(14, w * 5), len * 0.45)
        func pt(_ from: CGPoint, _ angle: CGFloat, _ l: CGFloat) -> CGPoint { CGPoint(x: from.x + cos(angle) * l, y: from.y + sin(angle) * l) }
        let spread: CGFloat = .pi / 7.5   // 箭头两翼张开的角度
        switch a.arrowHead {
        case .triangle:
            let tail = pt(e, ang + .pi, head * 0.8)
            line(s, tail, ctx)
            let p = CGMutablePath()
            p.addLines(between: [e, pt(e, ang + .pi - spread, head), pt(e, ang + .pi + spread, head)])
            p.closeSubpath()
            ctx.addPath(p); ctx.drawPath(using: .fillStroke)
        case .dot:
            let r = max(4, w * 1.6)
            line(s, pt(e, ang + .pi, r), ctx)
            ctx.fillEllipse(in: CGRect(x: e.x - r, y: e.y - r, width: r * 2, height: r * 2))
        case .none:
            line(s, e, ctx)
        case .open, .solid, .double:
            line(s, e, ctx)
            line(e, pt(e, ang + .pi - spread, head), ctx)
            line(e, pt(e, ang + .pi + spread, head), ctx)
            if a.arrowHead == .double {
                line(s, pt(s, ang - spread, head), ctx)
                line(s, pt(s, ang + spread, head), ctx)
            }
        }
    }
    private static func ctx_lineWidth(_ a: Annotation) -> CGFloat { a.width }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

// MARK: - 手绘风格（参考 Excalidraw：一笔画下来，轻微抖动和弯曲，转角圆润）

struct Sketch {
    private var state: UInt64
    private var lineWidth: CGFloat = 2   // 当前线宽，两笔错开的距离跟着它走
    init(seed: UInt64) { state = seed }

    /// 可复现的随机数 0..<1
    private mutating func rand() -> CGFloat {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z ^= z >> 31
        return CGFloat(z >> 11) / CGFloat(1 << 53)
    }
    private mutating func off(_ r: CGFloat) -> CGFloat { (rand() * 2 - 1) * r }

    static func cornerRadius(_ r: CGRect) -> CGFloat { min(32, min(r.width, r.height) * 0.22) }

    mutating func draw(_ a: Annotation, in ctx: CGContext) {
        let w = a.width
        lineWidth = w
        ctx.setLineWidth(w)
        let r = a.bounds
        switch a.tool {
        case .rect, .diamond:
            let rect = a.tool == .rect
            let pts = rect ? [CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.minY)]
                           : [CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.minX, y: r.midY)]
            let rad = rect ? Sketch.cornerRadius(r) : min(r.width, r.height) * 0.08
            for _ in 0..<2 {   // 描两遍，每遍抖动不同
                ctx.addPath(roundedPoly(pts, radius: rad, width: w))
                ctx.strokePath()
            }
        case .ellipse:
            ellipse(r, ctx)
        case .line:
            line(a.start, a.end, ctx)
        case .arrow:
            var me = self
            ArrowHeads.draw(a, in: ctx) { p, q, c in me.line(p, q, c) }
        case .pen:
            pen(a.points, width: w, ctx)
        default:
            break
        }
    }

    /// 手绘直线：描两笔，都往同一边弯、弯度不同，中间错开、两头靠拢。弯度有下限，不会碰巧画成直线
    mutating func line(_ p1: CGPoint, _ p2: CGPoint, _ ctx: CGContext) {
        let len = hypot(p2.x - p1.x, p2.y - p1.y)
        guard len > 0.5 else { return }
        let w = lineWidth
        let nx = -(p2.y - p1.y) / len, ny = (p2.x - p1.x) / len
        let side: CGFloat = rand() < 0.5 ? -1 : 1
        let bow = side * min(len * 0.035, 14) * (0.75 + rand() * 0.25)
        let gap = side * min(len * 0.03, 2.5 + w * 0.9)
        let o = min(len * 0.012, 2)
        for i in 0..<2 {
            let b = i == 0 ? bow : bow - gap * (1 + rand() * 0.5)
            // 最弯的地方偏前或偏后一点，不是规整的圆弧
            let skew = off(0.25)
            let a = CGPoint(x: p1.x + off(o), y: p1.y + off(o))
            let z = CGPoint(x: p2.x + off(o * 0.5), y: p2.y + off(o * 0.5))
            ctx.move(to: a)
            ctx.addCurve(to: z,
                         control1: CGPoint(x: a.x + (z.x - a.x) / 3 + nx * b * (1.33 + skew), y: a.y + (z.y - a.y) / 3 + ny * b * (1.33 + skew)),
                         control2: CGPoint(x: a.x + (z.x - a.x) * 2 / 3 + nx * b * (1.33 - skew), y: a.y + (z.y - a.y) * 2 / 3 + ny * b * (1.33 - skew)))
            ctx.strokePath()
        }
    }

    /// 圆角多边形，边上带一点弯曲，一笔连续画完
    mutating func roundedPoly(_ c: [CGPoint], radius: CGFloat, width: CGFloat) -> CGPath {
        let n = c.count
        let p = CGMutablePath()
        func lerp(_ a: CGPoint, _ b: CGPoint, _ d: CGFloat) -> CGPoint {
            let l = max(hypot(b.x - a.x, b.y - a.y), 0.001)
            return CGPoint(x: a.x + (b.x - a.x) * d / l, y: a.y + (b.y - a.y) * d / l)
        }
        let size = c.map { hypot($0.x - c[0].x, $0.y - c[0].y) }.max() ?? 0
        let shake = min(size * 0.02, 2 + width * 0.5)   // 小图形抖得少，免得变形
        let j = c.map { CGPoint(x: $0.x + off(shake), y: $0.y + off(shake)) }
        for i in 0..<n {
            let a = j[i], b = j[(i + 1) % n], nxt = j[(i + 2) % n]
            let len = hypot(b.x - a.x, b.y - a.y)
            let rr = min(radius, len / 2)
            let s0 = lerp(a, b, rr), e0 = lerp(b, a, rr)
            if i == 0 { p.move(to: s0) }
            let bow = (rand() < 0.5 ? -1 : 1) * min(len * 0.015, 5) * (0.5 + rand() * 0.5)
            let nx = -(b.y - a.y) / max(len, 0.001), ny = (b.x - a.x) / max(len, 0.001)
            p.addCurve(to: e0,
                       control1: CGPoint(x: s0.x + (e0.x - s0.x) / 3 + nx * bow, y: s0.y + (e0.y - s0.y) / 3 + ny * bow),
                       control2: CGPoint(x: s0.x + (e0.x - s0.x) * 2 / 3 + nx * bow, y: s0.y + (e0.y - s0.y) * 2 / 3 + ny * bow))
            let len2 = hypot(nxt.x - b.x, nxt.y - b.y)
            p.addQuadCurve(to: lerp(b, nxt, min(radius, len2 / 2)), control: b)
        }
        p.closeSubpath()
        return p
    }

    /// 手绘椭圆：画两圈，每圈形状略有出入，首尾稍微交叠
    mutating func ellipse(_ r: CGRect, _ ctx: CGContext) {
        guard r.width > 1, r.height > 1 else { return }
        let rx = r.width / 2, ry = r.height / 2
        let shake = min(min(rx, ry) * 0.035, 2 + lineWidth * 0.5)
        let n = 9
        for _ in 0..<2 {
            let start = rand() * .pi * 2
            let total = CGFloat.pi * 2 + 0.1 + rand() * 0.15
            var pts: [CGPoint] = []
            for i in 0...n {
                let t = start + total * CGFloat(i) / CGFloat(n), d = off(shake)
                pts.append(CGPoint(x: r.midX + cos(t) * (rx + d), y: r.midY + sin(t) * (ry + d)))
            }
            ctx.addPath(Sketch.catmull(pts))
            ctx.strokePath()
        }
    }

    /// 平滑穿过所有点的曲线
    static func catmull(_ p: [CGPoint], closed: Bool = false) -> CGPath {
        let path = CGMutablePath()
        guard p.count > 1 else { return path }
        path.move(to: p[0])
        Sketch.appendCatmull(path, p)
        if closed { path.closeSubpath() }
        return path
    }

    static func appendCatmull(_ path: CGMutablePath, _ p: [CGPoint]) {
        guard p.count > 1 else { return }
        for i in 0..<(p.count - 1) {
            let p0 = p[max(i - 1, 0)], p1 = p[i], p2 = p[i + 1], p3 = p[min(i + 2, p.count - 1)]
            path.addCurve(to: p2,
                          control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                          control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
        }
    }

    /// 手绘画笔：整条笔画是一个连续的填充轮廓，越快越细、两头收圆，像马克笔
    func pen(_ raw: [CGPoint], width: CGFloat, _ ctx: CGContext) {
        // 去掉挨得太近的点，再做一次平滑
        var pts: [CGPoint] = []
        for p in raw where pts.last.map({ hypot($0.x - p.x, $0.y - p.y) >= 1.5 }) ?? true { pts.append(p) }
        if pts.count > 2 {
            pts = pts.indices.map { i in
                let a = pts[max(i - 1, 0)], b = pts[i], c = pts[min(i + 1, pts.count - 1)]
                return CGPoint(x: (a.x + b.x * 2 + c.x) / 4, y: (a.y + b.y * 2 + c.y) / 4)
            }
        }
        let base = width * 1.6
        guard pts.count > 1 else {
            let p = raw.first ?? .zero
            ctx.fillEllipse(in: CGRect(x: p.x - base / 2, y: p.y - base / 2, width: base, height: base))
            return
        }
        var ws: [CGFloat] = []
        var cur = base
        for i in pts.indices {
            let d = i == 0 ? 0 : hypot(pts[i].x - pts[i - 1].x, pts[i].y - pts[i - 1].y)
            let target = base * (1.15 - min(d / 30, 1) * 0.45)
            cur = i == 0 ? target : cur * 0.75 + target * 0.25
            ws.append(cur / 2)
        }
        var left: [CGPoint] = [], right: [CGPoint] = []
        for i in pts.indices {
            let a = pts[max(i - 1, 0)], b = pts[min(i + 1, pts.count - 1)]
            let l = max(hypot(b.x - a.x, b.y - a.y), 0.001)
            let nx = -(b.y - a.y) / l, ny = (b.x - a.x) / l
            left.append(CGPoint(x: pts[i].x + nx * ws[i], y: pts[i].y + ny * ws[i]))
            right.append(CGPoint(x: pts[i].x - nx * ws[i], y: pts[i].y - ny * ws[i]))
        }
        let path = CGMutablePath()
        path.move(to: left[0])
        Sketch.appendCatmull(path, left)
        path.addLine(to: right.last!)
        Sketch.appendCatmull(path, right.reversed())
        path.closeSubpath()
        ctx.addPath(path)
        ctx.fillPath()
        // 两头画圆，收口圆润
        for (p, w) in [(pts.first!, ws.first!), (pts.last!, ws.last!)] {
            ctx.fillEllipse(in: CGRect(x: p.x - w, y: p.y - w, width: w * 2, height: w * 2))
        }
    }
}

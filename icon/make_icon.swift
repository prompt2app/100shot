import Cocoa
let S: CGFloat = 1024
let ctx = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func c(_ h: UInt32, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255)/255, green: CGFloat(h >> 8 & 255)/255, blue: CGFloat(h & 255)/255, alpha: a) }
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
// 底板（macOS 图标规范：824 方块，圆角 185）
let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
let platePath = CGPath(roundedRect: plate, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0, 0.3))
ctx.addPath(platePath); ctx.setFillColor(c(0xFF5A36)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState(); ctx.addPath(platePath); ctx.clip()
ctx.drawLinearGradient(CGGradient(colorsSpace: cs, colors: [c(0xFF8A3D), c(0xFF4D4D), c(0xE8307A)] as CFArray, locations: [0, 0.5, 1])!,
                       start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])
ctx.restoreGState()
// 中间一张「图」：白色卡片 + 山和太阳
let card = CGRect(x: 262, y: 292, width: 500, height: 400)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: c(0x7A0B2E, 0.35))
ctx.addPath(CGPath(roundedRect: card, cornerWidth: 44, cornerHeight: 44, transform: nil)); ctx.setFillColor(c(0xFFFFFF)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(CGPath(roundedRect: card.insetBy(dx: 30, dy: 30), cornerWidth: 22, cornerHeight: 22, transform: nil)); ctx.clip()
ctx.setFillColor(c(0xFFE9E1)); ctx.fill(card)
let m = CGMutablePath()
m.move(to: CGPoint(x: 292, y: 322)); m.addLine(to: CGPoint(x: 292, y: 400)); m.addLine(to: CGPoint(x: 420, y: 540)); m.addLine(to: CGPoint(x: 520, y: 430))
m.addLine(to: CGPoint(x: 590, y: 500)); m.addLine(to: CGPoint(x: 732, y: 370)); m.addLine(to: CGPoint(x: 732, y: 322)); m.closeSubpath()
ctx.addPath(m); ctx.setFillColor(c(0xFF5A4A)); ctx.fillPath()
ctx.setFillColor(c(0xFFB13D)); ctx.fillEllipse(in: CGRect(x: 580, y: 560, width: 70, height: 70))
ctx.restoreGState()
// 截图选框的四个角
ctx.setStrokeColor(c(0xFFFFFF)); ctx.setLineWidth(40); ctx.setLineCap(.round); ctx.setLineJoin(.round)
let f = CGRect(x: 200, y: 230, width: 624, height: 524), L: CGFloat = 120
for (p, dx, dy) in [(CGPoint(x: f.minX, y: f.maxY), 1.0, -1.0), (CGPoint(x: f.minX, y: f.minY), 1, 1), (CGPoint(x: f.maxX, y: f.minY), -1, 1)] {
    ctx.move(to: CGPoint(x: p.x, y: p.y + dy * L)); ctx.addLine(to: p); ctx.addLine(to: CGPoint(x: p.x + dx * L, y: p.y)); ctx.strokePath()
}
// AI 星光
func star(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
    let p = CGMutablePath(); let k = r * 0.22
    p.move(to: CGPoint(x: cx, y: cy + r))
    p.addQuadCurve(to: CGPoint(x: cx + r, y: cy), control: CGPoint(x: cx + k, y: cy + k))
    p.addQuadCurve(to: CGPoint(x: cx, y: cy - r), control: CGPoint(x: cx + k, y: cy - k))
    p.addQuadCurve(to: CGPoint(x: cx - r, y: cy), control: CGPoint(x: cx - k, y: cy - k))
    p.addQuadCurve(to: CGPoint(x: cx, y: cy + r), control: CGPoint(x: cx - k, y: cy + k))
    ctx.saveGState(); ctx.setShadow(offset: .zero, blur: 18, color: c(0xFFF3B0, 0.9))
    ctx.addPath(p); ctx.setFillColor(c(0xFFFFFF)); ctx.fillPath(); ctx.restoreGState()
}
star(772, 712, 96); star(668, 812, 36)
let img = ctx.makeImage()!
try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "/tmp/icon/icon_1024.png"))

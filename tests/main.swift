import CoreGraphics
import Foundation

// 长截图拼接测试：用合成的「网页」模拟滚动，检查拼出来的图和原图逐像素一致

let W = 120
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rowPixels(_ seed: Int, uniform: Bool) -> [UInt8] {
    var out = [UInt8](repeating: 255, count: W * 4)
    var s = UInt64(seed &* 2_654_435_761 & 0xffff_ffff) | 1
    for x in 0..<W {
        if uniform {
            out[x * 4] = 240; out[x * 4 + 1] = 240; out[x * 4 + 2] = 240
        } else {
            s ^= s << 13; s ^= s >> 7; s ^= s << 17
            out[x * 4] = UInt8(s & 0xff); out[x * 4 + 1] = UInt8((s >> 8) & 0xff); out[x * 4 + 2] = UInt8((s >> 16) & 0xff)
        }
    }
    return out
}

/// 整页内容：每 7 行有 2 行空白（模拟段落间距）
func pageRow(_ y: Int) -> [UInt8] { rowPixels(y + 1000, uniform: y % 7 >= 5) }
func headerRow(_ y: Int) -> [UInt8] { rowPixels(90000 + y, uniform: false) }
func footerRow(_ y: Int) -> [UInt8] { rowPixels(80000 + y, uniform: false) }

func image(rows: [[UInt8]]) -> CGImage {
    let data = rows.flatMap { $0 }
    return CGImage(width: W, height: rows.count, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: W * 4, space: space,
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: CGDataProvider(data: Data(data) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

func viewport(scroll: Int, header: Int, footer: Int, height: Int) -> CGImage {
    let content = height - header - footer
    var rows: [[UInt8]] = []
    for y in 0..<header { rows.append(headerRow(y)) }
    for y in 0..<content { rows.append(pageRow(scroll + y)) }
    for y in 0..<footer { rows.append(footerRow(y)) }
    return image(rows: rows)
}

func pixels(_ img: CGImage) -> [UInt8] {
    var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
    let ctx = CGContext(data: &px, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                        space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
    return px
}

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print((ok ? "✓ " : "✗ ") + name + (detail.isEmpty ? "" : "  " + detail))
    if !ok { failures += 1 }
}

func runCase(name: String, header: Int, footer: Int, height: Int, scrolls: [Int]) {
    let st = Stitcher(colorSpace: space)
    var results: [Stitcher.Result] = []
    for s in scrolls { results.append(st.add(viewport(scroll: s, header: header, footer: footer, height: height))) }
    let maxScroll = scrolls.last!
    let content = height - header - footer
    var expected: [[UInt8]] = []
    for y in 0..<header { expected.append(headerRow(y)) }
    for y in 0..<(maxScroll + content) { expected.append(pageRow(y)) }
    for y in 0..<footer { expected.append(footerRow(y)) }
    guard let out = st.makeImage() else { check(name, false, "没有输出"); return }
    let same = pixels(out) == expected.flatMap { $0 }
    check(name, same && out.height == expected.count, "输出高度 \(out.height)，期望 \(expected.count)，结果 \(results)")
}

runCase(name: "无顶栏底栏，匀速滚动", header: 0, footer: 0, height: 300, scrolls: [0, 100, 200, 300, 400])
runCase(name: "有顶栏和底栏", header: 40, footer: 30, height: 400, scrolls: [0, 120, 240, 360, 480, 600])
runCase(name: "中间有不动的帧（到底了）", header: 40, footer: 30, height: 400, scrolls: [0, 150, 150, 300, 300, 300])
runCase(name: "滚动距离不均匀", header: 25, footer: 0, height: 350, scrolls: [0, 13, 90, 91, 250, 251, 400])
runCase(name: "滚太快没重叠的帧会被跳过", header: 0, footer: 20, height: 300, scrolls: [0, 200, 900, 380, 560])

// 滚太快时应返回 noMatch，拼接不受影响
do {
    let st = Stitcher(colorSpace: space)
    st.add(viewport(scroll: 0, header: 0, footer: 0, height: 300))
    let r = st.add(viewport(scroll: 2000, header: 0, footer: 0, height: 300))
    check("完全不重叠返回 noMatch", r == .noMatch, "\(r)")
}

// 拖选高亮：滚动的同时，屏幕上一段文字的底色变了（终端、网页里一边选中一边滚）
func textRow(_ y: Int, bg: (UInt8, UInt8, UInt8), hl: Range<Int>?) -> [UInt8] {
    var out = [UInt8](repeating: 255, count: W * 4)
    var s = UInt64((y + 7) &* 2_654_435_761 & 0xffff_ffff) | 1
    let blank = y % 9 >= 7
    for x in 0..<W {
        s ^= s << 13; s ^= s >> 7; s ^= s << 17
        var c = bg
        if let r = hl, r.contains(x) { c = (170, 200, 250) }
        if !blank && (s & 7) < 2 { c = (30, 30, 30) }   // 文字笔画
        out[x * 4] = c.0; out[x * 4 + 1] = c.1; out[x * 4 + 2] = c.2
    }
    return out
}
func textViewport(scroll: Int, height: Int, hlRows: Range<Int>, hlCols: Range<Int>) -> [[UInt8]] {
    (0..<height).map { i in textRow(scroll + i, bg: (245, 245, 245), hl: hlRows.contains(i) ? hlCols : nil) }
}
for (label, cols) in [("整行高亮", 0..<W), ("部分高亮", 10..<90)] {
    let st = Stitcher(colorSpace: space)
    let h = 300
    let frames = [(0, 40..<80), (60, 10..<120), (130, 0..<200), (200, 150..<160)]
    var res: [Stitcher.Result] = []
    for (sc, hl) in frames { res.append(st.add(image(rows: textViewport(scroll: sc, height: h, hlRows: hl, hlCols: cols)))) }
    let out = st.makeImage()
    check("滚动时拖选高亮在变（\(label)）", out?.height == 200 + h, "输出高度 \(out?.height ?? 0)，期望 \(200 + h)，结果 \(res)")
}

// 只有高亮变了、内容没滚：不应拼进东西
do {
    let st = Stitcher(colorSpace: space)
    st.add(image(rows: textViewport(scroll: 0, height: 300, hlRows: 0..<0, hlCols: 0..<W)))
    let r = st.add(image(rows: textViewport(scroll: 0, height: 300, hlRows: 20..<200, hlCols: 0..<W)))
    check("只是选中变色没滚动返回 unchanged", r == .unchanged, "\(r)")
}

// 横向长截图：转置后按竖向拼，再转回来，应和整页一致
do {
    let st = Stitcher(colorSpace: space)
    let scrolls = [0, 90, 180, 260]
    for sc in scrolls {
        // 屏幕上看到的是横着的页面（竖向页面转置），程序收到后再转置成竖向来拼
        let screenImg = Stitcher.transpose(viewport(scroll: sc, header: 0, footer: 0, height: 200), colorSpace: space)!
        st.add(Stitcher.transpose(screenImg, colorSpace: space)!)
    }
    let out = Stitcher.transpose(st.makeImage()!, colorSpace: space)!
    let back = Stitcher.transpose(out, colorSpace: space)!
    var expected: [[UInt8]] = []
    for y in 0..<(260 + 200) { expected.append(pageRow(y)) }
    check("横向拼接（转置往返）", out.width == 460 && pixels(back) == expected.flatMap { $0 }, "宽 \(out.width)")
    let tail = st.tailImage(maxRows: 100)!
    check("实时预览取最后 100 行", tail.height == 100 && pixels(tail) == expected[360..<460].flatMap { $0 })
}

print(failures == 0 ? "\n全部通过" : "\n失败 \(failures) 项")
exit(failures == 0 ? 0 : 1)

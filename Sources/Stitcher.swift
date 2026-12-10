import CoreGraphics
import Foundation

/// 长截图拼接：连续截同一区域，找出两帧之间内容滚动了多少，只把新出现的部分接到末尾。
/// 能自动识别固定不动的顶栏和底栏（网页导航条、聊天输入框等），不会重复拼进去。
final class Stitcher {
    struct Frame {
        let width: Int
        let height: Int
        let pixels: [UInt8]       // RGBA，每行 width*4 字节
        let hashes: [UInt64]      // 每行一个指纹
        let informative: [Bool]   // 这一行不是纯色（纯色行到处都能匹配，不能作为依据）
        // 每行切成 K 段分别做指纹，用于宽松比对：页面上有动画、悬浮按钮、选中高亮时，只有少数几段对不上
        var segColor: [UInt64] = []  // 每段颜色指纹 [y*K+k]
        var segEdge: [UInt64] = []   // 每段文字轮廓指纹（只看亮度跳变位置，不管底色）
        var segInfo: [Bool] = []     // 这一段不是纯色
    }

    enum Result: Equatable {
        case first
        case appended(Int)   // 新增了多少行像素
        case unchanged
        case noMatch         // 滚得太快、两帧没有重叠
        case backward        // 往回（往上）滚了：不拼，等滚回来
        case sizeChanged
    }

    let colorSpace: CGColorSpace
    private(set) var first: Frame?
    private var last: Frame?
    private var body: [UInt8] = []
    private(set) var bodyRows = 0
    private var footer = -1
    /// 最近一帧的匹配细节（顶部/底部不动的行数、滚动距离），写日志用
    private(set) var lastDebug = ""

    init(colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!) {
        self.colorSpace = colorSpace
    }

    /// 拼好之后的总高度（像素）
    var totalHeight: Int {
        guard let f = first else { return 0 }
        return footer < 0 ? f.height : f.height + bodyRows
    }

    func makeFrame(_ img: CGImage) -> Frame? {
        let w = img.width, h = img.height
        guard w > 0, h > 0 else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var hashes = [UInt64](repeating: 0, count: h)
        var info = [Bool](repeating: false, count: h)
        px.withUnsafeBufferPointer { p in
            for y in 0..<h {
                let row = y * w * 4
                var hsh: UInt64 = 0xcbf2_9ce4_8422_2325
                let r0 = p[row], g0 = p[row + 1], b0 = p[row + 2]
                var varied = false
                var x = 0
                while x < w * 4 {
                    // 量化掉最低几位，忽略极轻微的色差
                    let r = p[row + x] >> 2, g = p[row + x + 1] >> 2, b = p[row + x + 2] >> 2
                    hsh = (hsh ^ UInt64(r)) &* 0x100_0000_01b3
                    hsh = (hsh ^ UInt64(g)) &* 0x100_0000_01b3
                    hsh = (hsh ^ UInt64(b)) &* 0x100_0000_01b3
                    if !varied && (absDiff(p[row + x], r0) > 12 || absDiff(p[row + x + 1], g0) > 12 || absDiff(p[row + x + 2], b0) > 12) {
                        varied = true
                    }
                    x += 4
                }
                hashes[y] = hsh
                info[y] = varied
            }
        }
        var f = Frame(width: w, height: h, pixels: px, hashes: hashes, informative: info)
        Stitcher.computeSegments(&f)
        return f
    }

    @discardableResult
    func add(_ img: CGImage) -> Result {
        guard let f = makeFrame(img) else { return .noMatch }
        return add(frame: f)
    }

    func add(frame f: Frame) -> Result {
        guard let prev = last else {
            first = f
            last = f
            return .first
        }
        guard f.width == prev.width, f.height == prev.height else { return .sizeChanged }
        let h = f.height
        var t = 0
        while t < h && f.hashes[t] == prev.hashes[t] { t += 1 }
        if t == h { return .unchanged }
        var b = 0
        while b < h - t && f.hashes[h - 1 - b] == prev.hashes[h - 1 - b] { b += 1 }

        var found = Stitcher.findOffset(prev: prev.hashes, new: f.hashes, info: f.informative, top: t, bottom: b)
        var how = ""
        if found == nil {
            // 整行对不上（页面动画、悬浮按钮、拖选高亮等）：分段比对，大部分段对上就算吻合
            switch Stitcher.looseMatch(f, prev) {
            case .scrolled(let d, let lt, let lb, let score):
                found = d; t = lt; b = lb; how = "（分段比对，吻合 \(Int(score * 100))%）"
            case .same(let score):
                // 位置没动，只是画面里有东西在变：换成这一帧做参照，后面滚动时才对得上
                last = f
                lastDebug = "内容没滚，只是画面变了（吻合 \(Int(score * 100))%）"
                return .unchanged
            case .none(let info):
                // 反过来比一次：旧帧的上半部分出现在新帧下面 = 往回滚了
                if case .scrolled(let d, _, _, let sc) = Stitcher.looseMatch(prev, f), d >= 8 {
                    lastDebug = "往回滚了 \(d)（吻合 \(Int(sc * 100))%）"
                    return .backward
                }
                lastDebug = "顶部不动 \(t) 底部不动 \(b) 没找到滚动距离 \(info)"
                return .noMatch
            }
        }
        guard let d = found else {
            lastDebug = "顶部不动 \(t) 底部不动 \(b) 有内容的行 \(f.informative.filter { $0 }.count)/\(h) 没找到滚动距离"
            return .noMatch
        }
        lastDebug = "顶部不动 \(t) 底部不动 \(b) 滚动 \(d)\(how)"
        if footer < 0 { footer = b }
        let fb = min(footer, h - 1)
        // 新出现的内容：底栏上方的 d 行
        let from = max(h - fb - d, 0)
        let to = h - fb
        guard to > from else { return .unchanged }
        let rb = f.width * 4
        body.append(contentsOf: f.pixels[(from * rb)..<(to * rb)])
        bodyRows += to - from
        last = f
        return .appended(to - from)
    }

    /// 找内容向上滚动的距离 d：新帧第 i 行 == 旧帧第 i+d 行
    static func findOffset(prev: [UInt64], new: [UInt64], info: [Bool], top: Int, bottom: Int) -> Int? {
        let h = new.count
        let end = h - bottom
        let m = end - top
        guard m > 6 else { return nil }
        let minOverlap = max(4, m / 12)
        guard m - minOverlap >= 1 else { return nil }
        var best: (d: Int, miss: Double)?
        for d in 1...(m - minOverlap) {
            let n = m - d
            let tolerance = n / 50 + 1
            let needInfo = 3
            var miss = 0, matchedInfo = 0
            var i = 0
            while i < n {
                if new[top + i] == prev[top + d + i] {
                    if info[top + i] { matchedInfo += 1 }
                } else {
                    miss += 1
                    if miss > tolerance { break }
                }
                i += 1
            }
            guard miss <= tolerance, matchedInfo >= needInfo else { continue }
            let ratio = Double(miss) / Double(n)
            if best == nil || ratio < best!.miss - 1e-9 { best = (d, ratio) }
            if miss == 0 { break } // 完全吻合，取滚动最小的那个
        }
        return best?.d
    }

    static let K = 16

    static func computeSegments(_ f: inout Frame) {
        let w = f.width, h = f.height, K = Stitcher.K
        var sc = [UInt64](repeating: 0, count: h * K)
        var se = [UInt64](repeating: 0, count: h * K)
        var si = [Bool](repeating: false, count: h * K)
        let segW = max(1, w / K)
        f.pixels.withUnsafeBufferPointer { p in
            for y in 0..<h {
                let row = y * w * 4
                for k in 0..<K {
                    let x0 = k * segW, x1 = k == K - 1 ? w : min(w, x0 + segW)
                    var hc: UInt64 = 0xcbf2_9ce4_8422_2325
                    var he: UInt64 = 0xcbf2_9ce4_8422_2325
                    var prevL = -1, lo = 255, hi = 0
                    var x = x0
                    while x < x1 {
                        let o = row + x * 4
                        let r = Int(p[o]), g = Int(p[o + 1]), b = Int(p[o + 2])
                        let q: Int = (r >> 3) << 10 | (g >> 3) << 5 | (b >> 3)
                        hc = (hc ^ UInt64(q)) &* 0x100_0000_01b3
                        let l: Int = (r * 30 + g * 59 + b * 11) / 100
                        lo = min(lo, l); hi = max(hi, l)
                        // 亮度跳变（>60，选中底色和普通底色之间一般没这么大）记下位置
                        if prevL >= 0 && abs(l - prevL) > 60 { he = (he ^ UInt64(x - x0)) &* 0x100_0000_01b3 }
                        prevL = l
                        x += 2
                    }
                    sc[y * K + k] = hc
                    se[y * K + k] = he
                    si[y * K + k] = hi - lo > 40
                }
            }
        }
        f.segColor = sc; f.segEdge = se; f.segInfo = si
    }

    enum Loose { case scrolled(Int, Int, Int, Double), same(Double), none(String) }

    /// 分段比对：新帧第 i 行和旧帧第 i+d 行，有内容的段里颜色或轮廓相同的比例
    static func looseMatch(_ f: Frame, _ prev: Frame) -> Loose {
        let h = f.height, K = Stitcher.K
        guard f.segColor.count == h * K, prev.segColor.count == h * K else { return .none("") }
        @inline(__always) func segSame(_ a: Int, _ b: Int) -> Bool { f.segColor[a] == prev.segColor[b] || f.segEdge[a] == prev.segEdge[b] }
        // 一行里几乎所有段都没变，算不动的行（顶栏、底栏）
        func rowStatic(_ y: Int) -> Bool {
            var miss = 0
            for k in 0..<K where !segSame(y * K + k, y * K + k) { miss += 1; if miss > 1 { return false } }
            return true
        }
        var t = 0
        while t < h && rowStatic(t) { t += 1 }
        if t == h { return .same(1) }
        var b = 0
        while b < h - t && rowStatic(h - 1 - b) { b += 1 }
        let m = h - b - t
        guard m > 12 else { return .none("中间可比对的行太少") }

        // 吻合度：分段吻合的比例；页面有大块在变（轮播、动画）时分段吻合会很低，
        // 这时再参考「整行完全相同」的比例，两者取较好的（只会让真实位置更突出）
        func score(_ d: Int) -> (Double, Int) {
            var ok = 0, total = 0, rowSame = 0
            for i in 0..<(m - d) {
                let a = (t + i) * K, bb = (t + d + i) * K
                if f.hashes[t + i] == prev.hashes[t + d + i] && f.informative[t + i] { rowSame += 1 }
                for k in 0..<K where f.segInfo[a + k] || prev.segInfo[bb + k] {
                    total += 1
                    if segSame(a + k, bb + k) { ok += 1 }
                }
            }
            guard total > 0 else { return (0, 0) }
            let seg = Double(ok) / Double(total)
            let row = Double(rowSame) / Double(m - d)
            return (max(seg, (seg + row) / 2), total)
        }
        let s0 = score(0)
        let minOverlap = max(8, m / 6)
        var scores: [(d: Int, s: Double)] = []
        if m - minOverlap >= 1 {
            for d in 1...(m - minOverlap) {
                let (sc, total) = score(d)
                guard total >= max(40, (m - d) * K / 20) else { continue }
                scores.append((d, sc))
                if sc > 0.995 { break }
            }
        }
        let best = scores.max { $0.s < $1.s }
        if let bst = best {
            // 第二好的位置（排除最好位置旁边 ±3 行）：最好的要明显突出，才说明这个位置是真的
            let second = scores.filter { abs($0.d - bst.d) > 3 }.map(\.s).max() ?? 0
            let distinct = bst.s >= 0.2 && bst.s >= second * 2 && bst.s >= second + 0.12
            if bst.s > s0.0 + 0.1 && (bst.s >= 0.7 || distinct) { return .scrolled(bst.d, t, b, bst.s) }
        }
        if s0.0 >= 0.6 { return .same(s0.0) }
        return .none("最好吻合 \(Int((best?.s ?? 0) * 100))% 不动吻合 \(Int(s0.0 * 100))%")
    }

    /// 拼好部分的最后 maxRows 行（实时预览用，不复制整张大图）
    func tailImage(maxRows: Int) -> CGImage? {
        guard let f = first else { return nil }
        let rb = f.width * 4
        let fb = footer < 0 ? 0 : min(footer, f.height - 1)
        let head = f.height - fb
        let total = head + bodyRows
        let start = max(0, total - maxRows)
        var data = [UInt8]()
        data.reserveCapacity((total - start) * rb)
        if start < head { data.append(contentsOf: f.pixels[(start * rb)..<(head * rb)]) }
        let bs = max(0, start - head)
        if bodyRows > bs { data.append(contentsOf: body[(bs * rb)..<(bodyRows * rb)]) }
        let rows = data.count / rb
        guard rows > 0, let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: f.width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rb,
                       space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// 两张图几乎一样（抽样比较行，九成相同）：用来判断画面停稳了没有
    static func nearlySame(_ a: CGImage, _ b: CGImage) -> Bool {
        guard a.width == b.width, a.height == b.height,
              let da = a.dataProvider?.data, let db = b.dataProvider?.data,
              a.bytesPerRow == b.bytesPerRow else { return false }
        let pa = CFDataGetBytePtr(da)!, pb = CFDataGetBytePtr(db)!
        let rb = a.bytesPerRow
        var same = 0, total = 0
        var y = 0
        while y < a.height {
            total += 1
            if memcmp(pa + y * rb, pb + y * rb, a.width * 4) == 0 { same += 1 }
            y += 6
        }
        return total > 0 && Double(same) / Double(total) >= 0.9
    }

    /// 行列互换（横向长截图：先转成竖向拼，拼完再转回来）
    static func transpose(_ img: CGImage, colorSpace: CGColorSpace) -> CGImage? {
        let w = img.width, h = img.height
        var src = [UInt32](repeating: 0, count: w * h)
        let ok: Bool = src.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var dst = [UInt32](repeating: 0, count: w * h)
        src.withUnsafeBufferPointer { s in
            dst.withUnsafeMutableBufferPointer { d in
                for y in 0..<h { for x in 0..<w { d[x * h + y] = s[y * w + x] } }
            }
        }
        let data = dst.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: h, height: w, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: h * 4,
                       space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// 输出拼接结果
    func makeImage() -> CGImage? {
        guard let f = first else { return nil }
        let rb = f.width * 4
        var data: [UInt8]
        let rows: Int
        if footer < 0 {
            data = f.pixels
            rows = f.height
        } else {
            let fb = min(footer, f.height - 1)
            data = Array(f.pixels[0..<((f.height - fb) * rb)])
            data.append(contentsOf: body)
            if fb > 0, let l = last {
                data.append(contentsOf: l.pixels[((l.height - fb) * rb)..<(l.height * rb)])
            }
            rows = f.height - fb + bodyRows + fb
        }
        guard let provider = CGDataProvider(data: Data(data) as CFData) else { return nil }
        return CGImage(width: f.width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rb,
                       space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

@inline(__always) private func absDiff(_ a: UInt8, _ b: UInt8) -> UInt8 { a > b ? a - b : b - a }

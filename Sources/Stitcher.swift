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
    }

    enum Result: Equatable {
        case first
        case appended(Int)   // 新增了多少行像素
        case unchanged
        case noMatch         // 滚得太快、两帧没有重叠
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
        return Frame(width: w, height: h, pixels: px, hashes: hashes, informative: info)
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

        guard let d = Stitcher.findOffset(prev: prev.hashes, new: f.hashes, info: f.informative, top: t, bottom: b) else {
            lastDebug = "顶部不动 \(t) 底部不动 \(b) 有内容的行 \(f.informative.filter { $0 }.count)/\(h) 没找到滚动距离"
            return .noMatch
        }
        lastDebug = "顶部不动 \(t) 底部不动 \(b) 滚动 \(d)"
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
            guard miss <= tolerance, matchedInfo >= 3 else { continue }
            let ratio = Double(miss) / Double(n)
            if best == nil || ratio < best!.miss - 1e-9 { best = (d, ratio) }
            if miss == 0 { break } // 完全吻合，取滚动最小的那个
        }
        return best?.d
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

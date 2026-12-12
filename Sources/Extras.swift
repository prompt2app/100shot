import Cocoa
import UniformTypeIdentifiers

// MARK: - 取色：复制格式 + 颜色名称

enum ColorFormat: Int, CaseIterable {
    case hex = 0, hexNoHash, cssRGB, plainRGB, swiftUI, nsColor, uiColor

    var name: String {
        switch self {
        case .hex: return "#FF6600"
        case .hexNoHash: return "FF6600"
        case .cssRGB: return "rgb(255, 102, 0)"
        case .plainRGB: return "255,102,0"
        case .swiftUI: return "Color(red:green:blue:)"
        case .nsColor: return "NSColor(srgbRed:…)"
        case .uiColor: return "UIColor(red:…)"
        }
    }

    func format(_ r: Int, _ g: Int, _ b: Int) -> String {
        func f(_ v: Int) -> String { String(format: "%.3f", Double(v) / 255) }
        switch self {
        case .hex: return String(format: "#%02X%02X%02X", r, g, b)
        case .hexNoHash: return String(format: "%02X%02X%02X", r, g, b)
        case .cssRGB: return "rgb(\(r), \(g), \(b))"
        case .plainRGB: return "\(r),\(g),\(b)"
        case .swiftUI: return "Color(red: \(f(r)), green: \(f(g)), blue: \(f(b)))"
        case .nsColor: return "NSColor(srgbRed: \(f(r)), green: \(f(g)), blue: \(f(b)), alpha: 1)"
        case .uiColor: return "UIColor(red: \(f(r)), green: \(f(g)), blue: \(f(b)), alpha: 1)"
        }
    }

    static var current: ColorFormat { ColorFormat(rawValue: Prefs.colorFormat) ?? .hex }
}

enum ColorNames {
    private static let table: [(String, Int, Int, Int)] = [
        ("黑色", 0, 0, 0), ("深灰", 64, 64, 64), ("灰色", 128, 128, 128), ("银灰", 192, 192, 192), ("浅灰", 224, 224, 224), ("白色", 255, 255, 255),
        ("红色", 230, 30, 30), ("深红", 139, 0, 0), ("粉红", 255, 182, 193), ("玫红", 255, 0, 127), ("珊瑚红", 255, 127, 80),
        ("橙色", 255, 140, 0), ("橘黄", 255, 165, 0), ("金色", 255, 215, 0), ("黄色", 255, 235, 0), ("米黄", 245, 222, 179), ("卡其", 195, 176, 145),
        ("棕色", 139, 69, 19), ("咖啡", 111, 78, 55), ("橄榄绿", 128, 128, 0), ("黄绿", 154, 205, 50), ("绿色", 40, 180, 60), ("深绿", 0, 100, 0),
        ("薄荷绿", 152, 255, 152), ("青色", 0, 200, 200), ("蓝绿", 0, 128, 128), ("天蓝", 135, 206, 235), ("浅蓝", 173, 216, 230), ("蓝色", 30, 100, 255),
        ("宝蓝", 65, 105, 225), ("深蓝", 0, 0, 139), ("藏青", 0, 0, 80), ("紫色", 128, 0, 128), ("紫罗兰", 138, 43, 226), ("薰衣草", 230, 230, 250), ("洋红", 255, 0, 255),
    ]

    /// 找最接近的颜色名（按人眼加权的 RGB 距离）
    static func name(_ r: Int, _ g: Int, _ b: Int) -> String {
        var best = ("", Int.max)
        for (n, cr, cg, cb) in table {
            let dr = r - cr, dg = g - cg, db = b - cb
            let d = 2 * dr * dr + 4 * dg * dg + 3 * db * db
            if d < best.1 { best = (n, d) }
        }
        return L(best.0)
    }
}

// MARK: - 导出格式

enum ExportFormat: Int, CaseIterable {
    case png = 0, jpg, heic, tiff
    var name: String { ["PNG", "JPG", "HEIC", "TIFF"][rawValue] }
    var ext: String { ["png", "jpg", "heic", "tiff"][rawValue] }
    var utType: UTType { [UTType.png, .jpeg, .heic, .tiff][rawValue] }
    static var current: ExportFormat { ExportFormat(rawValue: Prefs.exportFormat) ?? .png }

    func encode(_ cg: CGImage) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, utType.identifier as CFString, 1, nil) else { return nil }
        var props: [CFString: Any] = [:]
        if self == .jpg || self == .heic { props[kCGImageDestinationLossyCompressionQuality] = Prefs.jpegQuality }
        var img = cg
        if self == .jpg, let flat = ExportFormat.flatten(cg) { img = flat } // JPG 没有透明，垫白底
        CGImageDestinationAddImage(dest, img, props as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    private static func flatten(_ cg: CGImage) -> CGImage? {
        let cs = cg.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let r = CGRect(x: 0, y: 0, width: cg.width, height: cg.height)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(r)
        ctx.draw(cg, in: r)
        return ctx.makeImage()
    }
}

// MARK: - 保存后用指定软件打开（截图时双击 ⌥）

enum OpenWith {
    static var appURL: URL {
        if let p = Prefs.openWithApp, FileManager.default.fileExists(atPath: p) { return URL(fileURLWithPath: p) }
        return URL(fileURLWithPath: "/System/Applications/Preview.app")
    }

    static var appName: String {
        FileManager.default.displayName(atPath: appURL.path).replacingOccurrences(of: ".app", with: "")
    }

    static func open(_ file: URL) {
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open([file], withApplicationAt: appURL, configuration: cfg) { _, err in
            if let err { DispatchQueue.main.async { Toast.show(LF("打开失败：%@", err.localizedDescription)) } }
        }
    }
}

// MARK: - 颜色和字符串互转

extension NSColor {
    convenience init?(hexString: String) {
        var s = hexString.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255, blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    var hexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(c.redComponent * 255), Int(c.greenComponent * 255), Int(c.blueComponent * 255))
    }
}

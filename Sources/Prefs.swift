import Cocoa

/// 所有用户设置，存在 UserDefaults
enum Prefs {
    private static let d = UserDefaults.standard

    static var saveDir: URL {
        get {
            if let p = d.string(forKey: "saveDir"), FileManager.default.fileExists(atPath: p) {
                return URL(fileURLWithPath: p)
            }
            return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
        }
        set { d.set(newValue.path, forKey: "saveDir") }
    }

    static var showCursor: Bool {
        get { d.bool(forKey: "showCursor") }
        set { d.set(newValue, forKey: "showCursor") }
    }

    /// 点「完成」复制到剪贴板的同时，也存一份到保存目录
    // 录屏
    static var recordSystemAudio: Bool {
        get { d.object(forKey: "recordSystemAudio") as? Bool ?? true }
        set { d.set(newValue, forKey: "recordSystemAudio") }
    }
    static var recordMic: Bool {
        get { d.bool(forKey: "recordMic") }
        set { d.set(newValue, forKey: "recordMic") }
    }
    static var recordClicks: Bool {
        get { d.object(forKey: "recordClicks") as? Bool ?? true }
        set { d.set(newValue, forKey: "recordClicks") }
    }
    static var autoSave: Bool {
        get { d.bool(forKey: "autoSave") }
        set { d.set(newValue, forKey: "autoSave") }
    }

    static var cornerRadius: Double {
        get { d.object(forKey: "corner") as? Double ?? 0 }
        set { d.set(newValue, forKey: "corner") }
    }

    static var shadow: Bool {
        get { d.bool(forKey: "shadow") }
        set { d.set(newValue, forKey: "shadow") }
    }

    static var shadowSize: Double {
        get { d.object(forKey: "shadowSize") as? Double ?? 18 }
        set { d.set(newValue, forKey: "shadowSize") }
    }

    static var shadowColor: NSColor {
        get { NSColor(hexString: d.string(forKey: "shadowColor") ?? "") ?? .black }
        set { d.set(newValue.hexString, forKey: "shadowColor") }
    }

    /// 预设尺寸截图（像素）
    static var presetWidth: Int {
        get { d.object(forKey: "presetW") as? Int ?? 400 }
        set { d.set(newValue, forKey: "presetW") }
    }
    static var presetHeight: Int {
        get { d.object(forKey: "presetH") as? Int ?? 300 }
        set { d.set(newValue, forKey: "presetH") }
    }

    static var colorFormat: Int {
        get { d.integer(forKey: "colorFormat") }
        set { d.set(newValue, forKey: "colorFormat") }
    }

    static var exportFormat: Int {
        get { d.integer(forKey: "exportFormat") }
        set { d.set(newValue, forKey: "exportFormat") }
    }
    static var jpegQuality: Double {
        get { d.object(forKey: "jpegQuality") as? Double ?? 0.9 }
        set { d.set(newValue, forKey: "jpegQuality") }
    }

    /// 截图时双击 ⌥：保存并用这个软件打开
    static var openWithApp: String? {
        get { d.string(forKey: "openWithApp") }
        set { d.set(newValue, forKey: "openWithApp") }
    }

    /// 自定义快捷键：id -> "keyCode,carbon修饰键,显示文字"
    static func hotKey(_ id: String) -> (keyCode: Int, modifiers: Int, display: String)? {
        guard let s = d.string(forKey: "hotkey." + id) else { return nil }
        let p = s.split(separator: ",", maxSplits: 2).map(String.init)
        guard p.count == 3, let k = Int(p[0]), let m = Int(p[1]) else { return nil }
        return (k, m, p[2])
    }
    static func setHotKey(_ id: String, _ v: (keyCode: Int, modifiers: Int, display: String)?) {
        if let v { d.set("\(v.keyCode),\(v.modifiers),\(v.display)", forKey: "hotkey." + id) } else { d.removeObject(forKey: "hotkey." + id) }
    }

    /// 形状和画笔用手绘风格（类似 Excalidraw）
    static var sketch: Bool {
        get { d.bool(forKey: "sketch") }
        set { d.set(newValue, forKey: "sketch") }
    }

    static var arrowHead: Int {
        get { d.integer(forKey: "arrowHead") }
        set { d.set(newValue, forKey: "arrowHead") }
    }
    static var fill: Int {
        get { let v = d.integer(forKey: "shapeFill"); return v > 2 ? 1 : v }   // 老版本存的是 1～5 种底色，统一当成「淡色」
        set { d.set(newValue, forKey: "shapeFill") }
    }
    static var opacity: Double {
        get { d.object(forKey: "opacity") as? Double ?? 1 }
        set { d.set(newValue, forKey: "opacity") }
    }

    static var numberStyle: Int {
        get { d.integer(forKey: "numberStyle") }
        set { d.set(newValue, forKey: "numberStyle") }
    }
    /// 放下序号后直接在旁边打字
    static var numberText: Bool {
        get { d.object(forKey: "numberText") as? Bool ?? true }
        set { d.set(newValue, forKey: "numberText") }
    }

    static var magnifier: Bool {
        get { d.object(forKey: "magnifier") as? Bool ?? true }
        set { d.set(newValue, forKey: "magnifier") }
    }

    static var delaySeconds: Int {
        get { d.object(forKey: "delay") as? Int ?? 3 }
        set { d.set(newValue, forKey: "delay") }
    }

    // 标注工具记住上次用的颜色、粗细、文字样式
    static var colorIndex: Int {
        get { d.integer(forKey: "colorIndex") }
        set { d.set(newValue, forKey: "colorIndex") }
    }
    static var sizeIndex: Int {
        get { d.object(forKey: "sizeIndex") as? Int ?? 1 }
        set { d.set(newValue, forKey: "sizeIndex") }
    }
    static var textStyle: Int {
        get { d.object(forKey: "textStyle") as? Int ?? 2 }
        set { d.set(newValue, forKey: "textStyle") }
    }
    static var textFont: Int {
        get { d.object(forKey: "textFont") as? Int ?? 0 }
        set { d.set(newValue, forKey: "textFont") }
    }
    static var textSizeIndex: Int {
        get { d.object(forKey: "textSizeIndex") as? Int ?? 1 }
        set { d.set(newValue, forKey: "textSizeIndex") }
    }

    /// 上次截图区域：屏幕编号 + 屏幕内坐标
    static var lastRegion: (display: UInt32, rect: NSRect)? {
        get {
            guard let s = d.string(forKey: "lastRegion") else { return nil }
            let p = s.split(separator: ",").compactMap { Double($0) }
            guard p.count == 5 else { return nil }
            return (UInt32(p[0]), NSRect(x: p[1], y: p[2], width: p[3], height: p[4]))
        }
        set {
            guard let v = newValue else { d.removeObject(forKey: "lastRegion"); return }
            d.set("\(v.display),\(v.rect.origin.x),\(v.rect.origin.y),\(v.rect.width),\(v.rect.height)", forKey: "lastRegion")
        }
    }

    // AI 美化：选哪家接口；Key、地址、模型每家各存一份（Gemini 沿用老的存储名）
    static var aiProvider: AIProvider {
        get { AIProvider(rawValue: d.string(forKey: "aiProvider") ?? "") ?? .gemini }
        set { d.set(newValue.rawValue, forKey: "aiProvider") }
    }
    private static func aiKeyName(_ n: String) -> String { aiProvider == .gemini ? n : "\(n).\(aiProvider.rawValue)" }
    static var aiBaseURL: String {
        get { d.string(forKey: aiKeyName("aiBaseURL")).flatMap { $0.isEmpty ? nil : $0 } ?? aiProvider.defaultBase }
        set { d.set(newValue, forKey: aiKeyName("aiBaseURL")) }
    }
    static var aiKey: String {
        get { d.string(forKey: aiKeyName("aiKey")) ?? "" }
        set { d.set(newValue, forKey: aiKeyName("aiKey")) }
    }
    static var aiModel: String {
        get { d.string(forKey: aiKeyName("aiModel")).flatMap { $0.isEmpty ? nil : $0 } ?? aiProvider.defaultModel }
        set { d.set(newValue, forKey: aiKeyName("aiModel")) }
    }
    static var aiLastPrompt: String {
        get { d.string(forKey: "aiLastPrompt") ?? "" }
        set { d.set(newValue, forKey: "aiLastPrompt") }
    }
}

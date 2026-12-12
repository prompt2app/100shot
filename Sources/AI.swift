import Cocoa

/// AI 美化支持的接口（都用用户自己的 Key）
enum AIProvider: String, CaseIterable {
    case gemini, qwen, doubao, openai

    var title: String {
        switch self {
        case .gemini: return "Gemini（Nano Banana）"
        case .qwen: return L("阿里云百炼（通义千问图像）")
        case .doubao: return L("豆包（火山方舟 Seedream）")
        case .openai: return L("OpenAI 兼容（gpt-image / 中转站）")
        }
    }
    var defaultBase: String {
        switch self {
        case .gemini: return "https://generativelanguage.googleapis.com"
        case .qwen: return "https://dashscope.aliyuncs.com/api/v1"
        case .doubao: return "https://ark.cn-beijing.volces.com/api/v3"
        case .openai: return "https://api.openai.com/v1"
        }
    }
    var defaultModel: String {
        switch self {
        case .gemini: return "gemini-3.1-flash-image"
        case .qwen: return "qwen-image-3.0"
        case .doubao: return "doubao-seedream-4-0-250828"
        case .openai: return "gpt-image-1"
        }
    }
    var keyHint: String {
        switch self {
        case .gemini: return L("AIza…（在 Google AI Studio 申请）")
        case .qwen: return L("sk-…（在阿里云百炼控制台申请）")
        case .doubao: return L("在火山方舟控制台「API Key 管理」申请")
        case .openai: return L("sk-…（OpenAI 或中转站的 Key）")
        }
    }
}

/// 按设置里选的接口改图，返回图片数据
enum AIClient {
    typealias APIError = GeminiClient.APIError

    struct Configuration {
        let provider = Prefs.aiProvider
        let key = Prefs.aiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = Prefs.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = Prefs.aiModel.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func edit(png: Data, prompt: String, width: Int, height: Int, config: Configuration) async throws -> Data {
        let key = config.key
        guard !key.isEmpty else { throw APIError(message: L("请先填写 API Key")) }
        var base = config.base
        while base.hasSuffix("/") { base.removeLast() }
        let model = config.model
        switch config.provider {
        case .gemini:
            return try await GeminiClient.edit(png: png, prompt: prompt, aspect: GeminiClient.closestAspect(width: width, height: height), base: base, key: key, model: model)
        case .qwen:
            // 通义千问图像编辑：输入图边长 384～3072
            let img = limit(png, maxSide: 3072)
            let body: [String: Any] = [
                "model": model,
                "input": ["messages": [["role": "user", "content": [
                    ["image": "data:image/png;base64,\(img.base64EncodedString())"],
                    ["text": prompt],
                ]]]],
                "parameters": ["n": 1, "watermark": false, "prompt_extend": false],
            ]
            let json = try await post("\(base)/services/aigc/multimodal-generation/generation", key: key, body: body)
            let content = (((json["output"] as? [String: Any])?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
            if let u = content.compactMap({ $0["image"] as? String }).first { return try await download(u) }
            throw APIError(message: L("模型没有返回图片"))
        case .doubao:
            let img = limit(png, maxSide: 4096)
            let body: [String: Any] = [
                "model": model,
                "prompt": prompt,
                "image": "data:image/png;base64,\(img.base64EncodedString())",
                "size": seedreamSize(width: width, height: height),
                "response_format": "b64_json",
                "sequential_image_generation": "disabled",
                "watermark": false,
            ]
            return try await imageFromData(post("\(base)/images/generations", key: key, body: body))
        case .openai:
            let img = limit(png, maxSide: 2048)
            let url = base.hasSuffix("/v1") ? "\(base)/images/edits" : "\(base)/v1/images/edits"
            let boundary = "100shot-\(UUID().uuidString)"
            var form = Data()
            func field(_ name: String, _ value: String) {
                form.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
            }
            field("model", model)
            field("prompt", prompt)
            field("n", "1")
            form.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"image\"; filename=\"screenshot.png\"\r\nContent-Type: image/png\r\n\r\n".data(using: .utf8)!)
            form.append(img)
            form.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
            var req = try request(url, key: key)
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.httpBody = form
            return try await imageFromData(send(req))
        }
    }

    /// Seedream 要给具体宽高：按原图比例，约 2048×2048 的像素量
    static func seedreamSize(width: Int, height: Int) -> String {
        let r = min(16, max(1.0 / 16, Double(width) / Double(max(height, 1))))
        let area = 2048.0 * 2048.0
        var w = (area * r).squareRoot(), h = w / r
        let k = min(1, 4096 / max(w, h)); w *= k; h *= k
        return "\(Int(w / 8) * 8)x\(Int(h / 8) * 8)"
    }

    struct DesignElement: Decodable {
        let name: String
        let kind: String
        let box_2d: [Int]
    }

    static func designElements(png: Data, config: Configuration) async throws -> [DesignElement] {
        struct Layout: Decodable { let layers: [DesignElement] }
        guard config.provider == .gemini else { throw APIError(message: L("设计元素拆分目前需要在 AI 设置中选用 Gemini")) }
        let base = config.base.hasSuffix("/") ? String(config.base.dropLast()) : config.base
        var req = try request("\(base)/v1beta/models/\(config.model):generateContent", key: config.key)
        req.setValue(config.key, forHTTPHeaderField: "x-goog-api-key")
        if req.url?.host == "generativelanguage.googleapis.com" { req.setValue(nil, forHTTPHeaderField: "Authorization") }
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let prompt = """
        Locate editable visual elements in this poster. Return only JSON: {"layers":[{"name":"\(AppLanguage.current == .en ? "short English layer name" : AppLanguage.current == .ja ? "短い日本語のレイヤー名" : "简短中文图层名称")","kind":"text" or "object","box_2d":[ymin,xmin,ymax,xmax]}]}. Use integers 0–1000 from the top left. Return at most 8 tight boxes in front-to-back order. Separate each title or subtitle line, logo, and distinct decorations (including a shape behind a logo). Treat each text line and logo as a whole. Omit the base background, shadows, and tiny details. Do not redraw or export images.
        """
        req.httpBody = try JSONSerialization.data(withJSONObject: ["contents": [["parts": [["text": prompt], ["inlineData": ["mimeType": "image/png", "data": png.base64EncodedString()]]]]], "generationConfig": ["responseModalities": ["TEXT"]]])
        let json = try await send(req)
        let candidates = json["candidates"] as? [[String: Any]] ?? []
        let parts = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        let answer = parts.filter { ($0["thought"] as? Bool) != true }.compactMap { $0["text"] as? String }.joined()
        guard let begin = answer.firstIndex(of: "{"), let end = answer.lastIndex(of: "}"), begin < end,
              let layout = try? JSONDecoder().decode(Layout.self, from: Data(answer[begin...end].utf8)) else {
            throw APIError(message: L("Gemini 没有返回可用的元素位置，可改用按前景拆分"))
        }
        return Array(layout.layers.prefix(8))
    }

    private static func request(_ url: String, key: String) throws -> URLRequest {
        guard let u = URL(string: url) else { throw APIError(message: L("接口地址不正确")) }
        var req = URLRequest(url: u, timeoutInterval: 240)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return req
    }

    private static func post(_ url: String, key: String, body: [String: Any]) async throws -> [String: Any] {
        var req = try request(url, key: key)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(req)
    }

    private static func send(_ req: URLRequest) async throws -> [String: Any] {
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let err = ((json?["error"] as? [String: Any])?["message"] as? String) ?? (json?["message"] as? String)
        if let http = resp as? HTTPURLResponse, http.statusCode >= 300 {
            throw APIError(message: LF("接口返回 %@：%@", "\(http.statusCode)", err ?? String(data: data.prefix(300), encoding: .utf8) ?? ""))
        }
        guard let json else { throw APIError(message: LF("接口返回的内容看不懂：%@", String(data: data.prefix(200), encoding: .utf8) ?? "")) }
        if let err, json["data"] == nil, json["output"] == nil { throw APIError(message: err) }
        return json
    }

    /// OpenAI 格式的返回：data[0].b64_json 或 data[0].url
    private static func imageFromData(_ json: [String: Any]) async throws -> Data {
        let first = (json["data"] as? [[String: Any]])?.first
        if let b64 = first?["b64_json"] as? String, let d = Data(base64Encoded: b64) { return d }
        if let u = first?["url"] as? String { return try await download(u) }
        throw APIError(message: L("模型没有返回图片"))
    }

    private static func download(_ s: String) async throws -> Data {
        guard let u = URL(string: s) else { throw APIError(message: L("返回的图片地址不正确")) }
        let (data, _) = try await URLSession.shared.data(from: u)
        return data
    }

    /// 太大的图先缩小（各家对输入图尺寸有上限）
    static func limit(_ png: Data, maxSide: Int) -> Data {
        guard let rep = NSBitmapImageRep(data: png), let cg = rep.cgImage, max(cg.width, cg.height) > maxSide else { return png }
        let k = Double(maxSide) / Double(max(cg.width, cg.height))
        let w = Int(Double(cg.width) * k), h = Int(Double(cg.height) * k)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return png }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let small = ctx.makeImage() else { return png }
        return NSBitmapImageRep(cgImage: small).representation(using: .png, properties: [:]) ?? png
    }
}

/// Gemini 图片模型（Nano Banana）
enum GeminiClient {
    struct APIError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let aspects: [(String, Double)] = [
        ("1:1", 1), ("2:3", 2.0 / 3), ("3:2", 1.5), ("3:4", 0.75), ("4:3", 4.0 / 3),
        ("4:5", 0.8), ("5:4", 1.25), ("9:16", 9.0 / 16), ("16:9", 16.0 / 9), ("21:9", 21.0 / 9),
    ]

    static func closestAspect(width: Int, height: Int) -> String {
        let r = Double(width) / Double(max(height, 1))
        return aspects.min { abs(log($0.1 / r)) < abs(log($1.1 / r)) }!.0
    }

    static func edit(png: Data, prompt: String, aspect: String, base: String, key: String, model: String) async throws -> Data {
        guard let url = URL(string: "\(base)/v1beta/models/\(model):generateContent") else {
            throw APIError(message: L("接口地址不正确"))
        }
        var req = URLRequest(url: url, timeoutInterval: 240)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        if !base.contains("googleapis.com") {
            // 中转服务一般认 Bearer
            req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [
                    ["text": prompt],
                    ["inlineData": ["mimeType": "image/png", "data": png.base64EncodedString()]],
                ],
            ]],
            "generationConfig": [
                "responseModalities": ["TEXT", "IMAGE"],
                "imageConfig": ["imageSize": "2K", "aspectRatio": aspect],
            ],
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let http = resp as? HTTPURLResponse, http.statusCode >= 300 {
            let msg = ((json?["error"] as? [String: Any])?["message"] as? String) ?? String(data: data.prefix(300), encoding: .utf8) ?? ""
            throw APIError(message: LF("接口返回 %@：%@", "\(http.statusCode)", msg))
        }
        let candidates = json?["candidates"] as? [[String: Any]] ?? []
        var texts: [String] = []
        for c in candidates {
            let parts = (c["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
            for p in parts {
                let inline = (p["inlineData"] ?? p["inline_data"]) as? [String: Any]
                if let b64 = inline?["data"] as? String, let img = Data(base64Encoded: b64) { return img }
                if let t = p["text"] as? String { texts.append(t) }
            }
        }
        throw APIError(message: texts.isEmpty ? L("模型没有返回图片") : LF("模型没有返回图片：%@", String(texts.joined().prefix(200))))
    }
}

enum AIPresets {
    static let keep = L("截图里的所有文字、数字和界面内容必须原样保留，一个字都不能改、不能增删、不能模糊变形。")
    /// 名称 + 显示给用户的要求（发给 AI 时再自动补上 keep，界面上不显示这段长话）
    static let items: [(String, String)] = [
        (L("精美背景"), L("放在柔和高级的渐变背景上，截图加圆角和柔和阴影，四周留出均匀边距，适合发朋友圈、公众号、小红书。")),
        (L("做成封面"), L("以截图为主体做一张吸引眼球的自媒体封面：醒目的背景、适度的装饰，截图放大作为画面焦点，风格现代有质感。")),
        (L("更清晰"), L("处理得更清晰锐利、色彩更干净通透，去掉噪点、模糊和压缩痕迹，布局保持不变。")),
        (L("设备展示"), L("放进一台精致的笔记本电脑或手机屏幕里（按截图比例选设备），做成产品展示图，背景简洁有氛围感。")),
    ]
    static func display(_ p: String) -> String {
        // 去掉自动补的那段「原样保留」，界面上只显示要求本身
        p.replacingOccurrences(of: keep, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static let room = L("保留原照片的户型、门窗位置、房间比例和拍摄视角，将毛坯房改成写实的装修效果照片。不要加文字、水印或拼图。")
    static let roomStyles = [L("现代简约"), L("原木自然"), L("奶油风"), L("轻法式")]

    static func requests(for prompt: String, count: Int, room: Bool) -> [(title: String, prompt: String)] {
        if room {
            return roomStyles.prefix(count).map { ($0, LF("%@ 装修风格：%@。只输出一张完整照片。", prompt, $0)) }
        }
        let text = items.contains { $0.1 == prompt } ? "\(prompt)\(keep)" : prompt
        return (0..<count).map { i in
            (LF("方案 %@", "\(i + 1)"), count == 1 ? text : "\(text) 这是第 \(i + 1) 个独立方案，请做有区分度的风格或细节变化，只输出一张完整图片，不要拼图。")
        }
    }
}

// MARK: - 百截风格的小控件（炭灰深色，和截图工具栏一致）

private enum AIStyle {
    static let bg = NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)
    static let panel = NSColor(white: 1, alpha: 0.06)
    static let line = NSColor(white: 1, alpha: 0.10)
    static let text = NSColor(white: 1, alpha: 0.92)
    static let dim = NSColor(white: 1, alpha: 0.55)
    static let accent = NSColor(srgbRed: 0.10, green: 0.50, blue: 1.00, alpha: 1)
}

/// 胶囊按钮：普通 / 选中（白底黑字）/ 主按钮（蓝底）
private final class AIChip: NSButton {
    enum Kind { case normal, primary }
    let kind: Kind
    var on = false { didSet { needsDisplay = true } }
    private var hover = false
    var icon: String? { didSet { needsDisplay = true } }
    var text: String { didSet { needsDisplay = true } }
    var radius: CGFloat = 0
    var fontSize: CGFloat = 13

    init(_ text: String, icon: String? = nil, kind: Kind = .normal, target: AnyObject?, action: Selector) {
        self.text = text; self.icon = icon; self.kind = kind
        super.init(frame: .zero)
        isBordered = false; title = ""; self.target = target; self.action = action
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
    }
    override func mouseEntered(with event: NSEvent) { hover = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hover = false; needsDisplay = true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    func fit(height: CGFloat) {
        let w = attributed().size().width + (icon == nil ? 0 : fontSize + 6) + 28
        setFrameSize(NSSize(width: ceil(w), height: height))
    }

    private var fg: NSColor {
        if !isEnabled { return AIStyle.dim.withAlphaComponent(0.35) }
        if kind == .primary { return .white }
        return on ? NSColor(white: 0.08, alpha: 1) : AIStyle.text
    }
    private func attributed() -> NSAttributedString {
        NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: fontSize, weight: kind == .primary ? .semibold : .medium), .foregroundColor: fg])
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = radius > 0 ? radius : bounds.height / 2
        let bgc: NSColor
        switch kind {
        case .primary: bgc = isEnabled ? AIStyle.accent.blended(withFraction: hover ? 0.12 : 0, of: .white)! : AIStyle.accent.withAlphaComponent(0.35)
        case .normal: bgc = on ? NSColor(white: 0.95, alpha: 1) : NSColor(white: 1, alpha: hover && isEnabled ? 0.14 : 0.08)
        }
        bgc.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: r, yRadius: r).fill()
        let t = attributed()
        let ts = t.size()
        var w = ts.width
        var img: NSImage?
        if let icon, let sym = NSImage(systemSymbolName: icon, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: fontSize, weight: .semibold)) {
            let tinted = NSImage(size: sym.size, flipped: false) { rect in
                sym.draw(in: rect); self.fg.set(); rect.fill(using: .sourceAtop); return true
            }
            img = tinted
            w += sym.size.width + (text.isEmpty ? 0 : 6)
        }
        var x = (bounds.width - w) / 2
        if let img {
            img.draw(in: NSRect(x: x, y: (bounds.height - img.size.height) / 2, width: img.size.width, height: img.size.height))
            x += img.size.width + (text.isEmpty ? 0 : 6)
        }
        t.draw(at: NSPoint(x: x, y: (bounds.height - ts.height) / 2))
    }
}

/// 放图片的「舞台」：比窗口稍亮的底 + 淡点阵，图片加细亮边和阴影，深色截图也能看清边界
private final class ImageStage: NSView {
    var image: NSImage? { didSet { needsDisplay = true } }
    var busy = false { didSet { needsDisplay = true } }
    override var isFlipped: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds, xRadius: 14, yRadius: 14)
        NSColor(white: 0.2, alpha: 1).setFill()
        path.fill()
        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        NSColor(white: 1, alpha: 0.06).setFill()
        var y: CGFloat = 8
        while y < bounds.height { var x: CGFloat = 8; while x < bounds.width { NSRect(x: x, y: y, width: 1.6, height: 1.6).fill(); x += 16 }; y += 16 }
        NSGraphicsContext.restoreGraphicsState()

        guard let image else { return }
        // 顶部留出「原图/效果」「复制/保存」按钮那一排的位置，按钮不压在图上
        let area = NSRect(x: 28, y: 24, width: bounds.width - 56, height: bounds.height - 24 - 64)
        let k = min(1, area.width / image.size.width, area.height / image.size.height)
        let size = NSSize(width: image.size.width * k, height: image.size.height * k)
        let r = NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height).integral
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow()
        sh.shadowColor = NSColor(white: 0, alpha: 0.55)
        sh.shadowBlurRadius = 18
        sh.shadowOffset = NSSize(width: 0, height: -6)
        sh.set()
        NSColor.black.setFill()
        NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).addClip()
        image.draw(in: r)
        if busy { NSColor(white: 0, alpha: 0.45).setFill(); r.fill() }
        NSGraphicsContext.restoreGraphicsState()
        NSColor(white: 1, alpha: 0.22).setStroke()
        let b = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        b.lineWidth = 1
        b.stroke()
    }
}

private func roundedBox(_ v: NSView, radius: CGFloat = 12, fill: NSColor = AIStyle.panel, border: Bool = true) {
    v.wantsLayer = true
    v.layer?.backgroundColor = fill.cgColor
    v.layer?.cornerRadius = radius
    if border { v.layer?.borderColor = AIStyle.line.cgColor; v.layer?.borderWidth = 1 }
}

/// 菜单栏应用没有「编辑」菜单时，由提示词输入框处理 ⌘A。
private final class AIPromptView: NSTextView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
              event.charactersIgnoringModifiers?.lowercased() == "a" else {
            return super.performKeyEquivalent(with: event)
        }
        selectAll(nil)
        return true
    }
}

final class AIWindow: NSWindow, NSWindowDelegate, NSTextFieldDelegate, NSTextViewDelegate {
    private static var open: [AIWindow] = []

    private let source: CGImage
    private let scale: CGFloat
    private var results: [CGImage] = []
    private let variants = NSPopUpButton(frame: .zero, pullsDown: false)
    private let count = NSPopUpButton(frame: .zero, pullsDown: false)
    private let busyText = NSTextField(labelWithString: L("AI 正在处理…"))
    private var roomMode = false
    private var result: CGImage? {
        let index = variants.indexOfSelectedItem
        return results.indices.contains(index) ? results[index] : nil
    }
    private let imageBox = ImageStage()
    private let busyCard = NSView()
    private var compare: [AIChip] = []         // 原图 / 效果
    private var actions: [AIChip] = []         // 复制 / 保存 / 贴到屏幕
    private let promptView = AIPromptView()
    private var presets: [AIChip] = []
    private var roomPreset: AIChip!
    private var runButton: AIChip!
    private let spinner = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")
    private let keyField = NSSecureTextField()
    private let baseField = NSTextField()
    private let modelField = NSTextField()
    private let providerPop = NSPopUpButton(frame: .zero, pullsDown: false)
    private var configPanel: NSView!
    private var task: Task<Void, Never>?

    static func open(_ img: CGImage, scale: CGFloat, prompt: String? = nil, autoRun: Bool = false) {
        let w = AIWindow(img, scale: scale)
        open.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        if let prompt { w.setPrompt(AIPresets.display(prompt)) }
        if autoRun && !Prefs.aiKey.isEmpty {
            w.run()
        } else {
            w.makeFirstResponder(w.promptView)
        }
    }

    private init(_ img: CGImage, scale: CGFloat) {
        source = img
        self.scale = scale
        let W: CGFloat = 920, H: CGFloat = 660
        super.init(contentRect: NSRect(x: 0, y: 0, width: W, height: H), styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        title = L("AI 美化")
        titlebarAppearsTransparent = true
        appearance = NSAppearance(named: .darkAqua)
        backgroundColor = AIStyle.bg
        isReleasedWhenClosed = false
        delegate = self
        minSize = NSSize(width: 720, height: 540)
        center()

        let root = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        let pad: CGFloat = 18

        // 底部：要求输入框 + 开始按钮
        let inputH: CGFloat = 76
        let runW: CGFloat = 132
        let inputBox = NSView(frame: NSRect(x: pad, y: pad, width: W - pad * 3 - runW, height: inputH))
        roundedBox(inputBox)
        inputBox.autoresizingMask = [.width, .maxYMargin]
        let scroll = NSScrollView(frame: inputBox.bounds.insetBy(dx: 6, dy: 4).offsetBy(dx: -14, dy: 0))
        scroll.frame.size.width = inputBox.bounds.width - 46
        scroll.frame.origin.x = 6
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.borderType = .noBorder
        scroll.autoresizingMask = [.width, .height]
        promptView.frame = scroll.bounds
        promptView.autoresizingMask = [.width]
        promptView.drawsBackground = false
        promptView.font = .systemFont(ofSize: 14)
        promptView.textColor = AIStyle.text
        promptView.insertionPointColor = AIStyle.accent
        promptView.isRichText = false
        promptView.textContainerInset = NSSize(width: 6, height: 8)
        promptView.delegate = self
        scroll.documentView = promptView
        inputBox.addSubview(scroll)
        let mic = AIChip("", icon: "mic.fill", target: self, action: #selector(dictate))
        mic.toolTip = L("语音说需求")
        mic.frame = NSRect(x: inputBox.bounds.width - 38, y: 8, width: 30, height: 30)
        mic.autoresizingMask = [.minXMargin]
        inputBox.addSubview(mic)
        root.addSubview(inputBox)

        runButton = AIChip(L("开始美化"), icon: "sparkles", kind: .primary, target: self, action: #selector(run))
        runButton.radius = 12
        runButton.fontSize = 15
        runButton.keyEquivalent = "\r"
        runButton.frame = NSRect(x: W - pad - runW, y: pad, width: runW, height: inputH)
        runButton.autoresizingMask = [.minXMargin, .maxYMargin]
        root.addSubview(runButton)

        // 预设一排 + 状态 + 设置
        let rowY = pad + inputH + 12
        var x = pad
        for (i, p) in AIPresets.items.enumerated() {
            let c = AIChip(p.0, target: self, action: #selector(presetClicked(_:)))
            c.tag = i
            c.fit(height: 30)
            c.frame.origin = NSPoint(x: x, y: rowY)
            c.autoresizingMask = [.maxYMargin]
            root.addSubview(c)
            presets.append(c)
            x += c.frame.width + 8
        }
        let room = AIChip(L("装修风格"), target: self, action: #selector(roomClicked(_:)))
        room.fit(height: 30)
        room.frame.origin = NSPoint(x: x, y: rowY)
        room.autoresizingMask = [.maxYMargin]
        root.addSubview(room)
        roomPreset = room
        x += room.frame.width + 8
        count.addItems(withTitles: (1...4).map { LF("%@ 张", "\($0)") })
        count.setAccessibilityLabel(L("生成张数"))
        count.toolTip = L("每张单独生成，按所选接口计费")
        count.frame = NSRect(x: x, y: rowY + 2, width: 66, height: 26)
        count.autoresizingMask = [.maxYMargin]
        root.addSubview(count)
        x += 74
        let gear = AIChip("", icon: "gearshape", target: self, action: #selector(toggleConfig))
        gear.toolTip = L("接口设置")
        gear.frame = NSRect(x: W - pad - 30, y: rowY, width: 30, height: 30)
        gear.autoresizingMask = [.minXMargin, .maxYMargin]
        root.addSubview(gear)
        status.font = .systemFont(ofSize: 12)
        status.textColor = AIStyle.dim
        status.alignment = .right
        status.lineBreakMode = .byTruncatingTail
        status.frame = NSRect(x: x + 8, y: rowY + 7, width: W - pad - 40 - x - 8, height: 16)
        status.autoresizingMask = [.width, .maxYMargin]
        root.addSubview(status)

        // 上面：一张大图（原图 / 效果切换）
        let imgBottom = rowY + 30 + 14
        imageBox.frame = NSRect(x: pad, y: imgBottom, width: W - pad * 2, height: H - 34 - imgBottom)
        imageBox.autoresizingMask = [.width, .height]
        imageBox.image = Output.nsImage(img, scale: scale)
        root.addSubview(imageBox)

        var cx = imageBox.frame.minX + 12
        for (i, t) in ["原图", "效果"].enumerated() {
            let c = AIChip(L(t), target: self, action: #selector(compareClicked(_:)))
            c.tag = i
            c.fontSize = 12
            c.fit(height: 26)
            c.frame.origin = NSPoint(x: cx, y: imageBox.frame.maxY - 12 - 26)
            c.autoresizingMask = [.minYMargin, .maxXMargin]
            c.isHidden = true
            root.addSubview(c)
            compare.append(c)
            cx += c.frame.width + 6
        }
        variants.frame = NSRect(x: cx + 2, y: imageBox.frame.maxY - 39, width: 126, height: 28)
        variants.autoresizingMask = [.minYMargin, .maxXMargin]
        variants.target = self
        variants.action = #selector(variantChanged)
        variants.setAccessibilityLabel(L("生成结果"))
        variants.isHidden = true
        root.addSubview(variants)
        var ax = imageBox.frame.maxX - 12
        for (t, icon, sel) in [("贴到屏幕", "pin", #selector(pinResult)), ("保存", "square.and.arrow.down", #selector(saveResult)), ("复制", "doc.on.doc", #selector(copyResult)), ("拆图层", "square.on.square", #selector(splitLayers))] {
            let c = AIChip(L(t), icon: icon, target: self, action: sel)
            c.fontSize = 12
            c.fit(height: 28)
            ax -= c.frame.width
            c.frame.origin = NSPoint(x: ax, y: imageBox.frame.maxY - 12 - 28)
            c.autoresizingMask = [.minYMargin, .minXMargin]
            c.isHidden = sel != #selector(splitLayers)
            if t == "保存" { c.toolTip = L("按住 ⌥ 点击：另存为") }
            if sel == #selector(splitLayers) { c.toolTip = L("拆分当前预览的图片：本机识别前景，再调用当前 AI 接口补全背景（可能计费）") }
            root.addSubview(c)
            actions.append(c)
            ax -= 6
        }

        // 处理中：图上盖暗层，正中一张小卡片（转圈 + 文字），什么颜色的图上都看得清
        busyCard.frame = NSRect(x: imageBox.frame.midX - 100, y: imageBox.frame.midY - 44, width: 200, height: 88)
        roundedBox(busyCard, radius: 14, fill: NSColor(srgbRed: 0.13, green: 0.13, blue: 0.14, alpha: 0.95))
        busyCard.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.frame = NSRect(x: 84, y: 40, width: 32, height: 32)
        busyCard.addSubview(spinner)
        busyText.font = .systemFont(ofSize: 13, weight: .medium)
        busyText.textColor = AIStyle.text
        busyText.alignment = .center
        busyText.frame = NSRect(x: 0, y: 14, width: 200, height: 18)
        busyCard.addSubview(busyText)
        busyCard.isHidden = true
        root.addSubview(busyCard)

        // 接口设置：盖在图片上面的小面板，没填 Key 时自动打开
        let cp = NSView(frame: NSRect(x: 0, y: 0, width: 460, height: 230))
        roundedBox(cp, radius: 14, fill: NSColor(srgbRed: 0.16, green: 0.16, blue: 0.17, alpha: 0.98))
        cp.frame.origin = NSPoint(x: imageBox.frame.midX - 230, y: imageBox.frame.midY - 115)
        cp.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        let head = NSTextField(labelWithString: L("接口设置（用你自己的 Key，只存在本机）"))
        head.font = .systemFont(ofSize: 13, weight: .semibold)
        head.textColor = AIStyle.text
        head.frame = NSRect(x: 18, y: 194, width: 424, height: 18)
        cp.addSubview(head)
        let pl = NSTextField(labelWithString: L("接口"))
        pl.font = .systemFont(ofSize: 12)
        pl.textColor = AIStyle.dim
        pl.frame = NSRect(x: 18, y: 158, width: 70, height: 16)
        cp.addSubview(pl)
        for p in AIProvider.allCases { providerPop.addItem(withTitle: p.title) }
        providerPop.selectItem(at: AIProvider.allCases.firstIndex(of: Prefs.aiProvider) ?? 0)
        providerPop.frame = NSRect(x: 89, y: 152, width: 356, height: 26)
        providerPop.font = .systemFont(ofSize: 12)
        providerPop.target = self
        providerPop.action = #selector(providerChanged)
        cp.addSubview(providerPop)
        for (i, (label, field)) in [("API Key", keyField as NSTextField), (L("接口地址"), baseField), (L("模型"), modelField)].enumerated() {
            let y = 120 - CGFloat(i) * 34
            let l = NSTextField(labelWithString: label)
            l.font = .systemFont(ofSize: 12)
            l.textColor = AIStyle.dim
            l.frame = NSRect(x: 18, y: y + 4, width: 70, height: 16)
            cp.addSubview(l)
            field.frame = NSRect(x: 92, y: y, width: 350, height: 24)
            field.font = .systemFont(ofSize: 12)
            field.delegate = self
            cp.addSubview(field)
        }
        fillConfigFields()
        let done = AIChip(L("完成"), kind: .primary, target: self, action: #selector(toggleConfig))
        done.radius = 8
        done.frame = NSRect(x: 460 - 18 - 80, y: 14, width: 80, height: 28)
        cp.addSubview(done)
        root.addSubview(cp)
        configPanel = cp
        cp.isHidden = !Prefs.aiKey.isEmpty

        contentView = root

        let last = AIPresets.display(Prefs.aiLastPrompt)
        setPrompt(last.isEmpty ? AIPresets.items[0].1 : last)
        status.stringValue = Prefs.aiKey.isEmpty ? L("先填写接口设置") : L("选一个效果，或者直接写要求，一般 10～30 秒")
    }

    private func setPrompt(_ p: String) {
        promptView.string = p
        syncPresets()
    }

    /// 要求和某个预设一样就点亮它，自己改过就都不亮
    private func syncPresets() {
        let t = promptView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        for c in presets { c.on = AIPresets.items[c.tag].1 == t }
    }

    func textDidChange(_ notification: Notification) { syncPresets() }

    @objc private func presetClicked(_ c: AIChip) {
        roomMode = false
        roomPreset.on = false
        setPrompt(AIPresets.items[c.tag].1)
        makeFirstResponder(promptView)
    }

    @objc private func roomClicked(_ c: AIChip) {
        roomMode.toggle()
        c.on = roomMode
        count.selectItem(at: roomMode ? 3 : 0)
        setPrompt(roomMode ? AIPresets.room : AIPresets.items[0].1)
        makeFirstResponder(promptView)
    }

    @objc private func compareClicked(_ c: AIChip) { showResult(c.tag == 1) }
    @objc private func variantChanged() { showResult(true) }

    private func showResult(_ after: Bool) {
        if after, let r = result {
            imageBox.image = NSImage(cgImage: r, size: NSSize(width: r.width, height: r.height))
        } else {
            imageBox.image = Output.nsImage(source, scale: scale)
        }
        compare[0].on = !after
        compare[1].on = after
    }

    private func fillConfigFields() {
        let p = Prefs.aiProvider
        keyField.stringValue = Prefs.aiKey
        keyField.placeholderString = p.keyHint
        baseField.stringValue = Prefs.aiBaseURL
        baseField.placeholderString = p.defaultBase
        modelField.stringValue = Prefs.aiModel
        modelField.placeholderString = p.defaultModel
    }

    @objc private func providerChanged() {
        Prefs.aiProvider = AIProvider.allCases[max(0, providerPop.indexOfSelectedItem)]
        fillConfigFields()
        makeFirstResponder(keyField)
    }

    @objc private func toggleConfig() {
        configPanel.isHidden.toggle()
        if !configPanel.isHidden { makeFirstResponder(keyField) }
        else {
            controlTextDidChange(Notification(name: .init("")))
            status.stringValue = Prefs.aiKey.isEmpty ? L("先填写接口设置") : L("选一个效果，或者直接写要求，一般 10～30 秒")
        }
    }

    // 要求框里回车直接开始，Shift+回车换行
    func textView(_ textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.insertNewline(_:)) && !NSEvent.modifierFlags.contains(.shift) {
            if runButton.isEnabled { run() }
            return true
        }
        return false
    }

    @objc private func dictate() {
        makeFirstResponder(promptView)
        promptView.selectAll(nil)
        NSApp.sendAction(Selector(("startDictation:")), to: nil, from: self)
    }

    func controlTextDidChange(_ obj: Notification) {
        Prefs.aiKey = keyField.stringValue
        Prefs.aiBaseURL = baseField.stringValue
        Prefs.aiModel = modelField.stringValue
    }

    @objc fileprivate func run() {
        guard task == nil else { return }
        let prompt = promptView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { status.stringValue = L("请先写要求"); return }
        guard !Prefs.aiKey.isEmpty else { configPanel.isHidden = false; status.stringValue = L("先填写接口设置"); return }
        guard let png = Output.png(source) else { return }
        if !roomMode { Prefs.aiLastPrompt = prompt }
        controlTextDidChange(Notification(name: .init("")))
        let config = AIClient.Configuration()
        configPanel.isHidden = true
        status.toolTip = nil
        runButton.isEnabled = false
        runButton.text = L("处理中…")
        spinner.startAnimation(nil)
        busyCard.isHidden = false
        imageBox.busy = true
        let requests = AIPresets.requests(for: prompt, count: max(1, count.indexOfSelectedItem + 1), room: roomMode)
        status.stringValue = LF("生成 %@ 张", "\(requests.count)")
        let w = source.width, h = source.height
        task = Task { @MainActor in
            defer {
                task = nil
                runButton.isEnabled = true
                runButton.text = L("再来一次")
                spinner.stopAnimation(nil)
                busyCard.isHidden = true
                imageBox.busy = false
            }
            var generated: [(title: String, image: CGImage)] = []
            do {
                for (index, request) in requests.enumerated() {
                    try Task.checkCancellation()
                    busyText.stringValue = requests.count == 1 ? L("AI 正在处理…") : LF("正在生成第 %@ / %@ 张…", "\(index + 1)", "\(requests.count)")
                    let data = try await AIClient.edit(png: png, prompt: request.prompt, width: w, height: h, config: config)
                    try Task.checkCancellation()
                    guard let cg = NSBitmapImageRep(data: data)?.cgImage else {
                        throw AIClient.APIError(message: L("返回的图片无法读取"))
                    }
                    generated.append((request.title, cg))
                }
                status.stringValue = LF("已生成 %@ 张", "\(generated.count)")
            } catch {
                guard !Task.isCancelled else { return }
                status.stringValue = generated.isEmpty ? error.localizedDescription : LF("已生成 %@/%@ 张，后续生成失败", "\(generated.count)", "\(requests.count)")
                status.toolTip = error.localizedDescription
            }
            if !generated.isEmpty {
                results = generated.map(\.image)
                variants.removeAllItems()
                variants.addItems(withTitles: generated.map(\.title))
                variants.selectItem(at: 0)
                variants.isHidden = results.count <= 1
                (compare + actions).forEach { $0.isHidden = false }
                showResult(true)
            }
        }
    }

    @objc private func splitLayers() {
        guard task == nil else { return }
        let image = compare[1].on ? (result ?? source) : source
        let config = AIClient.Configuration()
        guard !config.key.isEmpty else {
            if configPanel.isHidden { toggleConfig() }
            return
        }
        AILayerWindow.open(image, config: config)
    }

    @objc private func copyResult() {
        guard let r = result else { return }
        Output.copy(r, scale: 1)
        Toast.show(L("已复制"))
    }
    @objc private func saveResult() {
        guard let r = result else { return }
        if NSEvent.modifierFlags.contains(.option) { Output.saveAs(r); return }
        guard let u = Output.save(r) else { return }
        Toast.show(LF("已保存：%@", u.lastPathComponent))
    }
    @objc private func pinResult() {
        guard let r = result else { return }
        let c = NSEvent.mouseLocation
        let s = NSSize(width: CGFloat(r.width) / 2, height: CGFloat(r.height) / 2)
        PinWindow.pin(r, scale: 2, at: NSRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: min(s.width, 900), height: min(s.height, 700)))
    }

    func windowWillClose(_ notification: Notification) {
        task?.cancel()
        AIWindow.open.removeAll { $0 === self }
    }
}

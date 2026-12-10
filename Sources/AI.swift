import Cocoa

/// AI 美化：把截图发给 Gemini 图片模型（Nano Banana），按要求重新出图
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

    static func edit(png: Data, prompt: String, aspect: String) async throws -> Data {
        let key = Prefs.aiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw APIError(message: "请先在下方填写 API Key") }
        var base = Prefs.aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard let url = URL(string: "\(base)/v1beta/models/\(Prefs.aiModel):generateContent") else {
            throw APIError(message: "接口地址不正确")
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
            throw APIError(message: "接口返回 \(http.statusCode)：\(msg)")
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
        throw APIError(message: texts.isEmpty ? "模型没有返回图片" : "模型没有返回图片：\(texts.joined().prefix(200))")
    }
}

enum AIPresets {
    static let keep = "截图里的所有文字、数字和界面内容必须原样保留，一个字都不能改、不能增删、不能模糊变形。"
    static let items: [(String, String)] = [
        ("精美背景", "把这张截图做成适合发朋友圈、公众号、小红书的精美配图：放在柔和高级的渐变背景上，截图本身加圆角和柔和阴影，四周留出均匀边距，整体干净现代。" + keep),
        ("做成封面", "以这张截图为主体，设计一张吸引眼球的自媒体封面图：醒目的背景、适度的装饰元素，截图作为画面焦点放大展示，风格现代、有质感。" + keep),
        ("更清晰", "把这张截图处理得更清晰锐利、色彩更干净通透，去掉噪点、模糊和压缩痕迹，布局保持不变。" + keep),
        ("设备展示", "把这张截图放进一台精致的笔记本电脑或手机屏幕里（按截图比例选合适的设备），做成产品展示图，背景简洁有氛围感。" + keep),
        ("自定义", ""),
    ]
}

final class AIWindow: NSWindow, NSWindowDelegate, NSTextFieldDelegate, NSTextViewDelegate {
    private static var open: [AIWindow] = []

    private let source: CGImage
    private let scale: CGFloat
    private var result: CGImage?
    private let beforeView = NSImageView()
    private let afterView = NSImageView()
    fileprivate let promptView = NSTextView()
    fileprivate let presetControl: NSSegmentedControl
    private let runButton = NSButton(title: "开始美化", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private let status = NSTextField(labelWithString: "")
    private var resultButtons: [NSButton] = []
    private let keyField = NSSecureTextField()
    private var configBox: NSBox!
    private var promptScroll: NSScrollView!
    private var configToggle: NSButton!
    private let baseField = NSTextField()
    private let modelField = NSTextField()
    private var task: Task<Void, Never>?

    static func open(_ img: CGImage, scale: CGFloat, prompt: String? = nil, autoRun: Bool = false) {
        let w = AIWindow(img, scale: scale)
        open.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        if let prompt {
            w.promptView.string = prompt
            w.presetControl.selectedSegment = AIPresets.items.firstIndex { $0.1 == prompt } ?? AIPresets.items.count - 1
        }
        if autoRun && !Prefs.aiKey.isEmpty {
            w.run()
        } else {
            w.makeFirstResponder(w.promptView)
        }
    }

    private init(_ img: CGImage, scale: CGFloat) {
        source = img
        self.scale = scale
        presetControl = NSSegmentedControl(labels: AIPresets.items.map(\.0), trackingMode: .selectOne, target: nil, action: nil)
        let W: CGFloat = 960, H: CGFloat = 640
        super.init(contentRect: NSRect(x: 0, y: 0, width: W, height: H), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        title = "AI 美化"
        isReleasedWhenClosed = false
        delegate = self
        minSize = NSSize(width: 760, height: 560)
        center()

        let root = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))

        // 上面：原图 / 结果
        let imgTop: CGFloat = H - 12, imgBottom: CGFloat = 250
        let half = (W - 36) / 2
        for (i, (v, label)) in [(beforeView, "原图"), (afterView, "美化后")].enumerated() {
            let x = 12 + CGFloat(i) * (half + 12)
            let l = NSTextField(labelWithString: label)
            l.font = .systemFont(ofSize: 12, weight: .semibold)
            l.textColor = .secondaryLabelColor
            l.frame = NSRect(x: x, y: imgTop - 18, width: 200, height: 16)
            l.autoresizingMask = i == 0 ? [.minYMargin] : [.minYMargin, .minXMargin]
            root.addSubview(l)
            v.frame = NSRect(x: x, y: imgBottom, width: half, height: imgTop - 24 - imgBottom)
            v.imageScaling = .scaleProportionallyDown
            v.wantsLayer = true
            v.layer?.backgroundColor = NSColor(white: 0.5, alpha: 0.12).cgColor
            v.layer?.cornerRadius = 6
            v.autoresizingMask = i == 0 ? [.height, .width, .maxXMargin] : [.height, .width, .minXMargin]
            root.addSubview(v)
        }
        beforeView.image = Output.nsImage(img, scale: scale)

        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.isDisplayedWhenStopped = false
        spinner.frame = NSRect(x: 12 + half * 1.5 + 12 - 16, y: imgBottom + (imgTop - imgBottom) / 2 - 16, width: 32, height: 32)
        spinner.autoresizingMask = [.minXMargin, .maxXMargin, .minYMargin, .maxYMargin]
        root.addSubview(spinner)

        // 结果按钮
        var bx = W - 12
        for (t, sel) in [("贴到屏幕", #selector(pinResult)), ("另存为…", #selector(saveAsResult)), ("保存", #selector(saveResult)), ("复制", #selector(copyResult))] {
            let b = NSButton(title: t, target: self, action: sel)
            b.bezelStyle = .rounded
            b.sizeToFit()
            bx -= b.frame.width
            b.frame.origin = NSPoint(x: bx, y: imgBottom - 36)
            b.autoresizingMask = [.minXMargin, .maxYMargin]
            b.isEnabled = false
            bx -= 6
            root.addSubview(b)
            resultButtons.append(b)
        }

        // 中间：预设 + 要求
        presetControl.target = self
        presetControl.action = #selector(presetChanged)
        presetControl.frame.origin = NSPoint(x: 12, y: imgBottom - 34)
        presetControl.sizeToFit()
        presetControl.autoresizingMask = [.maxYMargin]
        root.addSubview(presetControl)

        let scroll = NSScrollView(frame: NSRect(x: 12, y: 96, width: W - 24 - 130, height: imgBottom - 140))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.autoresizingMask = [.width, .maxYMargin]
        promptView.frame = scroll.bounds
        promptView.autoresizingMask = [.width]
        promptView.font = .systemFont(ofSize: 13)
        promptView.isRichText = false
        promptView.textContainerInset = NSSize(width: 4, height: 6)
        promptView.delegate = self
        scroll.documentView = promptView
        root.addSubview(scroll)

        runButton.target = self
        runButton.action = #selector(run)
        runButton.bezelStyle = .rounded
        runButton.keyEquivalent = "\r"
        runButton.frame = NSRect(x: W - 12 - 120, y: 96 + scroll.frame.height - 32, width: 120, height: 32)
        runButton.autoresizingMask = [.minXMargin, .maxYMargin]
        root.addSubview(runButton)
        let mic = NSButton(title: "🎤 语音说需求", target: self, action: #selector(dictate))
        mic.bezelStyle = .rounded
        mic.frame = NSRect(x: W - 12 - 120, y: runButton.frame.minY - 34, width: 120, height: 30)
        status.frame = NSRect(x: W - 12 - 120, y: 96, width: 120, height: mic.frame.minY - 4 - 96)
        mic.autoresizingMask = [.minXMargin, .maxYMargin]
        root.addSubview(mic)

        status.maximumNumberOfLines = 4
        status.lineBreakMode = .byWordWrapping
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.autoresizingMask = [.minXMargin, .maxYMargin]
        root.addSubview(status)

        // 底部：接口设置
        let box = NSBox(frame: NSRect(x: 12, y: 10, width: W - 24, height: 76))
        box.title = "接口设置（Gemini 图片模型，支持官方接口和中转地址）"
        box.autoresizingMask = [.width, .maxYMargin]
        let inner = NSView(frame: box.contentView?.bounds ?? .zero)
        func row(_ label: String, _ field: NSTextField, x: CGFloat, w: CGFloat, value: String, placeholder: String) {
            let l = NSTextField(labelWithString: label)
            l.font = .systemFont(ofSize: 12)
            l.sizeToFit()
            l.frame.origin = NSPoint(x: x, y: 12)
            inner.addSubview(l)
            field.frame = NSRect(x: x + l.frame.width + 4, y: 8, width: w, height: 24)
            field.stringValue = value
            field.placeholderString = placeholder
            field.font = .systemFont(ofSize: 12)
            field.delegate = self
            inner.addSubview(field)
        }
        row("API Key", keyField, x: 8, w: 220, value: Prefs.aiKey, placeholder: "AIza…")
        row("接口地址", baseField, x: 300, w: 280, value: Prefs.aiBaseURL, placeholder: "https://generativelanguage.googleapis.com")
        row("模型", modelField, x: 660, w: 220, value: Prefs.aiModel, placeholder: "gemini-3.1-flash-image")
        box.contentView = inner
        root.addSubview(box)
        configBox = box
        promptScroll = scroll

        // 填过 Key 就把接口设置收起来，右下角留个入口
        configToggle = NSButton(title: "", target: self, action: #selector(toggleConfig))
        configToggle.isBordered = false
        configToggle.font = .systemFont(ofSize: 11)
        configToggle.contentTintColor = .secondaryLabelColor
        configToggle.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        configToggle.imagePosition = .imageLeading
        configToggle.frame = NSRect(x: W - 12 - 120, y: 10, width: 120, height: 20)
        configToggle.autoresizingMask = [.minXMargin, .maxYMargin]
        root.addSubview(configToggle)
        setConfigVisible(Prefs.aiKey.isEmpty)

        contentView = root

        let last = Prefs.aiLastPrompt
        if let i = AIPresets.items.firstIndex(where: { $0.1 == last && !last.isEmpty }) {
            presetControl.selectedSegment = i
            promptView.string = last
        } else if !last.isEmpty {
            presetControl.selectedSegment = AIPresets.items.count - 1
            promptView.string = last
        } else {
            presetControl.selectedSegment = 0
            promptView.string = AIPresets.items[0].1
        }
        status.stringValue = Prefs.aiKey.isEmpty ? "先在下方填写 API Key" : "选好要求后点「开始美化」，一般 10～30 秒"
    }

    @objc private func toggleConfig() { setConfigVisible(configBox.isHidden) }

    private func setConfigVisible(_ v: Bool) {
        configBox.isHidden = !v
        let top = promptScroll.frame.maxY
        let bottom: CGFloat = v ? 96 : 12
        promptScroll.frame = NSRect(x: promptScroll.frame.minX, y: bottom, width: promptScroll.frame.width, height: top - bottom)
        let sTop = status.frame.maxY
        let sBottom: CGFloat = v ? 96 : 36
        status.frame = NSRect(x: status.frame.minX, y: sBottom, width: status.frame.width, height: max(20, sTop - sBottom))
        configToggle.isHidden = v
        configToggle.title = " 接口设置"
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

    @objc private func presetChanged() {
        let i = presetControl.selectedSegment
        guard i >= 0 else { return }
        let p = AIPresets.items[i].1
        promptView.string = p.isEmpty ? "" : p
        if p.isEmpty {
            makeFirstResponder(promptView)
            status.stringValue = "写下你想要的效果，比如：换成深色科技风背景，加上标题「三步搞定」"
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        Prefs.aiKey = keyField.stringValue
        Prefs.aiBaseURL = baseField.stringValue
        Prefs.aiModel = modelField.stringValue
    }

    @objc fileprivate func run() {
        let prompt = promptView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty else { status.stringValue = "请先写要求"; return }
        guard let png = Output.png(source) else { return }
        Prefs.aiLastPrompt = prompt
        controlTextDidChange(Notification(name: .init("")))
        runButton.isEnabled = false
        spinner.startAnimation(nil)
        status.stringValue = "AI 正在处理…"
        let started = Date()
        let aspect = GeminiClient.closestAspect(width: source.width, height: source.height)
        task = Task { @MainActor in
            defer {
                runButton.isEnabled = true
                runButton.title = "再来一次"
                spinner.stopAnimation(nil)
            }
            do {
                let data = try await GeminiClient.edit(png: png, prompt: prompt, aspect: aspect)
                guard let rep = NSBitmapImageRep(data: data), let cg = rep.cgImage else {
                    status.stringValue = "返回的图片无法读取"
                    return
                }
                result = cg
                afterView.image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                resultButtons.forEach { $0.isEnabled = true }
                status.stringValue = "完成，用时 \(Int(Date().timeIntervalSince(started))) 秒（\(cg.width)×\(cg.height)）"
            } catch {
                status.stringValue = error.localizedDescription
            }
        }
    }

    @objc private func copyResult() {
        guard let r = result else { return }
        Output.copy(r, scale: 1)
        Toast.show("已复制")
    }
    @objc private func saveResult() {
        guard let r = result, let u = Output.save(r) else { return }
        Toast.show("已保存：\(u.lastPathComponent)")
    }
    @objc private func saveAsResult() {
        guard let r = result else { return }
        Output.saveAs(r)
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

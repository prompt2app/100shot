import Carbon
import Cocoa
import ServiceManagement

/// 快捷键录制按钮：点一下，按下新的组合键
final class HotKeyRecorder: NSButton {
    let def: HotKeyDef
    private var monitor: Any?

    init(def: HotKeyDef) {
        self.def = def
        super.init(frame: NSRect(x: 0, y: 0, width: 150, height: 24))
        bezelStyle = .rounded
        controlSize = .small
        target = self
        action = #selector(startRecording)
        refreshTitle()
    }
    required init?(coder: NSCoder) { fatalError() }

    func refreshTitle() { title = def.disabled ? "未设置" : def.display }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "空格", kVK_Return: "↩", kVK_Tab: "⇥", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7", kVK_F8: "F8",
        kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    @objc private func startRecording() {
        guard monitor == nil else { return }
        HotKeyCenter.shared.unregisterAll()   // 录制时别触发现有快捷键
        title = "请按快捷键…"
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            self?.handle(e)
            return nil
        }
    }

    private func handle(_ e: NSEvent) {
        let kc = Int(e.keyCode)
        let flags = e.modifierFlags.intersection([.command, .option, .control, .shift])
        if kc == kVK_Escape && flags.isEmpty { stop(); return }
        if (kc == kVK_Delete || kc == kVK_ForwardDelete) && flags.isEmpty {
            Prefs.setHotKey(def.id, (-1, 0, "未设置"))
            stop()
            return
        }
        let isFKey = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12].contains(kc)
        guard !flags.isEmpty || isFKey else {
            title = "要带 ⌘⌥⌃⇧ 之一"
            return
        }
        let key = HotKeyRecorder.specialKeys[kc] ?? (e.charactersIgnoringModifiers ?? "?").uppercased()
        Prefs.setHotKey(def.id, (kc, HotKeys.carbonModifiers(flags), HotKeys.symbols(flags) + key))
        stop()
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        refreshTitle()
        NotificationCenter.default.post(name: HotKeys.changed, object: nil)
    }
}

final class SettingsWindow: NSWindow, NSWindowDelegate, NSTextFieldDelegate {
    static var shared: SettingsWindow?
    private let dirLabel = NSTextField(labelWithString: "")
    private let shadowValue = NSTextField(labelWithString: "")
    private let qualityValue = NSTextField(labelWithString: "")
    private let appButton = NSButton(title: "", target: nil, action: nil)
    private var recorders: [HotKeyRecorder] = []
    private let aiKeyField = NSSecureTextField()
    private let aiBaseField = NSTextField()
    private let aiModelField = NSTextField()
    private let aiProviderPop = NSPopUpButton(frame: .zero, pullsDown: false)

    static func show() {
        if shared == nil { shared = SettingsWindow() }
        NSApp.activate(ignoringOtherApps: true)
        shared?.makeKeyAndOrderFront(nil)
    }

    private init() {
        let W: CGFloat = 560, H: CGFloat = 860
        super.init(contentRect: NSRect(x: 0, y: 0, width: W, height: H), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = "100shot 设置"
        isReleasedWhenClosed = false
        delegate = self
        center()

        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        var y: CGFloat = 18
        func section(_ t: String) {
            let l = NSTextField(labelWithString: t)
            l.font = .systemFont(ofSize: 13, weight: .semibold)
            l.frame = NSRect(x: 24, y: y, width: 480, height: 18)
            root.addSubview(l)
            y += 26
        }
        func label(_ t: String, x: CGFloat = 36, w: CGFloat = 130) {
            let l = NSTextField(labelWithString: t)
            l.frame = NSRect(x: x, y: y + 3, width: w, height: 18)
            root.addSubview(l)
        }
        func check(_ t: String, _ on: Bool, _ sel: Selector) {
            let b = NSButton(checkboxWithTitle: t, target: self, action: sel)
            b.state = on ? .on : .off
            b.frame = NSRect(x: 36, y: y, width: 480, height: 20)
            root.addSubview(b)
            y += 26
        }

        section("快捷键（点按钮后按下新组合键；Delete 清除，Esc 取消）")
        for (i, h) in HotKeys.all.enumerated() {
            let col = CGFloat(i % 2)
            let l = NSTextField(labelWithString: h.title)
            l.frame = NSRect(x: 36 + col * 260, y: y + 3, width: 122, height: 18)
            root.addSubview(l)
            let r = HotKeyRecorder(def: h)
            r.frame = NSRect(x: 158 + col * 260, y: y, width: 100, height: 24)
            root.addSubview(r)
            recorders.append(r)
            if i % 2 == 1 { y += 30 }
        }
        if HotKeys.all.count % 2 == 1 { y += 30 }
        let reset = NSButton(title: "恢复默认快捷键", target: self, action: #selector(resetHotKeys))
        reset.bezelStyle = .rounded
        reset.controlSize = .small
        reset.frame = NSRect(x: 36, y: y, width: 130, height: 24)
        root.addSubview(reset)
        y += 38

        section("截图")
        check("显示放大镜和取色信息", Prefs.magnifier, #selector(toggleMagnifier(_:)))
        check("截图时包含鼠标光标", Prefs.showCursor, #selector(toggleCursor(_:)))
        check("点「完成」时同时保存一份到文件夹", Prefs.autoSave, #selector(toggleAutoSave(_:)))
        check("默认加阴影", Prefs.shadow, #selector(toggleShadow(_:)))

        label("阴影大小", w: 70)
        let slider = NSSlider(value: Prefs.shadowSize, minValue: 6, maxValue: 40, target: self, action: #selector(shadowSizeChanged(_:)))
        slider.frame = NSRect(x: 110, y: y, width: 180, height: 22)
        root.addSubview(slider)
        shadowValue.frame = NSRect(x: 296, y: y + 3, width: 50, height: 18)
        shadowValue.stringValue = "\(Int(Prefs.shadowSize)) pt"
        root.addSubview(shadowValue)
        label("颜色", x: 356, w: 40)
        let well = NSColorWell(frame: NSRect(x: 396, y: y - 1, width: 44, height: 24))
        well.color = Prefs.shadowColor
        well.target = self
        well.action = #selector(shadowColorChanged(_:))
        root.addSubview(well)
        y += 32

        label("延时截图", w: 70)
        let pop = NSPopUpButton(frame: NSRect(x: 106, y: y, width: 100, height: 24))
        for s in [1, 3, 5, 10] { pop.addItem(withTitle: "\(s) 秒"); pop.lastItem?.tag = s }
        pop.selectItem(withTag: Prefs.delaySeconds)
        pop.target = self
        pop.action = #selector(delayChanged(_:))
        root.addSubview(pop)
        y += 32

        label("预设尺寸截图", w: 90)
        let pw = NSTextField(string: "\(Prefs.presetWidth)")
        pw.frame = NSRect(x: 130, y: y, width: 70, height: 22)
        pw.tag = 1
        pw.target = self
        pw.action = #selector(presetChanged(_:))
        root.addSubview(pw)
        label("×", x: 206, w: 14)
        let ph = NSTextField(string: "\(Prefs.presetHeight)")
        ph.frame = NSRect(x: 222, y: y, width: 70, height: 22)
        ph.tag = 2
        ph.target = self
        ph.action = #selector(presetChanged(_:))
        root.addSubview(ph)
        label("像素", x: 298, w: 40)
        y += 32

        label("取色复制格式", w: 90)
        let cf = NSPopUpButton(frame: NSRect(x: 130, y: y, width: 240, height: 24))
        for f in ColorFormat.allCases { cf.addItem(withTitle: f.name) }
        cf.selectItem(at: Prefs.colorFormat)
        cf.target = self
        cf.action = #selector(colorFormatChanged(_:))
        root.addSubview(cf)
        y += 40

        section("保存")
        label("保存位置", w: 70)
        dirLabel.frame = NSRect(x: 110, y: y + 3, width: 300, height: 18)
        dirLabel.lineBreakMode = .byTruncatingMiddle
        dirLabel.stringValue = Prefs.saveDir.path
        root.addSubview(dirLabel)
        let choose = NSButton(title: "更改…", target: self, action: #selector(chooseDir))
        choose.bezelStyle = .rounded
        choose.frame = NSRect(x: 420, y: y - 2, width: 100, height: 28)
        root.addSubview(choose)
        y += 34

        label("图片格式", w: 70)
        let ef = NSPopUpButton(frame: NSRect(x: 106, y: y, width: 100, height: 24))
        for f in ExportFormat.allCases { ef.addItem(withTitle: f.name) }
        ef.selectItem(at: Prefs.exportFormat)
        ef.target = self
        ef.action = #selector(exportFormatChanged(_:))
        root.addSubview(ef)
        label("JPG/HEIC 质量", x: 226, w: 100)
        let q = NSSlider(value: Prefs.jpegQuality, minValue: 0.5, maxValue: 1, target: self, action: #selector(qualityChanged(_:)))
        q.frame = NSRect(x: 326, y: y, width: 130, height: 22)
        root.addSubview(q)
        qualityValue.frame = NSRect(x: 462, y: y + 3, width: 50, height: 18)
        qualityValue.stringValue = "\(Int(Prefs.jpegQuality * 100))%"
        root.addSubview(qualityValue)
        y += 34

        label("截图时双击 ⌥：保存并用", w: 170)
        appButton.frame = NSRect(x: 206, y: y - 2, width: 200, height: 28)
        appButton.bezelStyle = .rounded
        appButton.target = self
        appButton.action = #selector(chooseApp)
        appButton.title = "\(OpenWith.appName) 打开…"
        root.addSubview(appButton)
        y += 44

        section("AI 美化（用你自己的 API Key）")
        label("接口", w: 70)
        for p in AIProvider.allCases { aiProviderPop.addItem(withTitle: p.title) }
        aiProviderPop.selectItem(at: AIProvider.allCases.firstIndex(of: Prefs.aiProvider) ?? 0)
        aiProviderPop.frame = NSRect(x: 107, y: y - 2, width: 300, height: 26)
        aiProviderPop.target = self
        aiProviderPop.action = #selector(aiProviderChanged)
        root.addSubview(aiProviderPop)
        y += 32
        func aiRow(_ t: String, _ f: NSTextField, _ v: String, _ ph: String) {
            label(t, w: 70)
            f.frame = NSRect(x: 110, y: y, width: 410, height: 22)
            f.stringValue = v
            f.placeholderString = ph
            f.delegate = self
            root.addSubview(f)
            y += 30
        }
        aiRow("API Key", aiKeyField, "", "")
        aiRow("接口地址", aiBaseField, "", "")
        aiRow("模型", aiModelField, "", "")
        fillAIFields()
        y += 10

        section("录屏")
        check("录电脑里的声音", Prefs.recordSystemAudio, #selector(toggleRecAudio(_:)))
        check("录麦克风（自己说话）", Prefs.recordMic, #selector(toggleRecMic(_:)))
        if #unavailable(macOS 15.0), let b = root.subviews.last as? NSButton {
            b.isEnabled = false
            b.title = "录麦克风（需要 macOS 15 或更新）"
        }
        check("显示鼠标点击光圈", Prefs.recordClicks, #selector(toggleRecClicks(_:)))
        y += 10

        section("其他")
        check("开机自动启动", SMAppService.mainApp.status == .enabled, #selector(toggleLogin(_:)))

        let note = NSTextField(wrappingLabelWithString: "100shot 是开源免费软件。AI 美化的 Key 只存在本机，不会上传到我们的服务器。")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.frame = NSRect(x: 24, y: y + 6, width: 500, height: 32)
        root.addSubview(note)

        setContentSize(NSSize(width: W, height: y + 50))
        root.frame.size.height = y + 50
        contentView = root
    }

    func controlTextDidChange(_ obj: Notification) {
        Prefs.aiKey = aiKeyField.stringValue
        Prefs.aiBaseURL = aiBaseField.stringValue
        Prefs.aiModel = aiModelField.stringValue
    }

    private func fillAIFields() {
        let p = Prefs.aiProvider
        aiKeyField.stringValue = Prefs.aiKey
        aiKeyField.placeholderString = p.keyHint
        aiBaseField.stringValue = Prefs.aiBaseURL
        aiBaseField.placeholderString = p.defaultBase
        aiModelField.stringValue = Prefs.aiModel
        aiModelField.placeholderString = p.defaultModel
    }

    @objc private func aiProviderChanged() {
        Prefs.aiProvider = AIProvider.allCases[max(0, aiProviderPop.indexOfSelectedItem)]
        fillAIFields()
    }

    @objc private func resetHotKeys() {
        for h in HotKeys.all { Prefs.setHotKey(h.id, nil) }
        recorders.forEach { $0.refreshTitle() }
        NotificationCenter.default.post(name: HotKeys.changed, object: nil)
    }

    func windowWillClose(_ notification: Notification) {
        recorders.forEach { $0.stop() }
    }

    @objc private func toggleRecAudio(_ b: NSButton) { Prefs.recordSystemAudio = b.state == .on }
    @objc private func toggleRecMic(_ b: NSButton) { Prefs.recordMic = b.state == .on }
    @objc private func toggleRecClicks(_ b: NSButton) { Prefs.recordClicks = b.state == .on }
    @objc private func toggleMagnifier(_ b: NSButton) { Prefs.magnifier = b.state == .on }
    @objc private func toggleCursor(_ b: NSButton) { Prefs.showCursor = b.state == .on }
    @objc private func toggleAutoSave(_ b: NSButton) { Prefs.autoSave = b.state == .on }
    @objc private func toggleShadow(_ b: NSButton) { Prefs.shadow = b.state == .on }
    @objc private func shadowSizeChanged(_ s: NSSlider) {
        Prefs.shadowSize = s.doubleValue.rounded()
        shadowValue.stringValue = "\(Int(Prefs.shadowSize)) pt"
    }
    @objc private func shadowColorChanged(_ w: NSColorWell) { Prefs.shadowColor = w.color }
    @objc private func delayChanged(_ p: NSPopUpButton) { Prefs.delaySeconds = p.selectedTag() }
    @objc private func presetChanged(_ f: NSTextField) {
        let v = max(20, min(10000, Int(f.stringValue) ?? 0))
        f.stringValue = "\(v)"
        if f.tag == 1 { Prefs.presetWidth = v } else { Prefs.presetHeight = v }
    }
    @objc private func colorFormatChanged(_ p: NSPopUpButton) { Prefs.colorFormat = p.indexOfSelectedItem }
    @objc private func exportFormatChanged(_ p: NSPopUpButton) { Prefs.exportFormat = p.indexOfSelectedItem }
    @objc private func qualityChanged(_ s: NSSlider) {
        Prefs.jpegQuality = (s.doubleValue * 100).rounded() / 100
        qualityValue.stringValue = "\(Int(Prefs.jpegQuality * 100))%"
    }

    @objc private func chooseDir() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = Prefs.saveDir
        if panel.runModal() == .OK, let u = panel.url {
            Prefs.saveDir = u
            dirLabel.stringValue = u.path
        }
    }

    @objc private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        if panel.runModal() == .OK, let u = panel.url {
            Prefs.openWithApp = u.path
            appButton.title = "\(OpenWith.appName) 打开…"
        }
    }

    @objc private func toggleLogin(_ b: NSButton) {
        do {
            if b.state == .on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            b.state = SMAppService.mainApp.status == .enabled ? .on : .off
            Toast.show("设置失败：\(error.localizedDescription)")
        }
    }
}

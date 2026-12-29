import Cocoa

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var failedHotKeys: [String] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        // 内部测试：别的程序发通知 + 区域（x,y,w,h，主屏左下角为原点），自动长截图一次。
        // 只在本地用 DEBUG_HOOKS=1 ./build.sh 编译时才有，正式版没有（否则别的程序能借用屏幕录制权限）
        #if DEBUG_HOOKS
        DistributedNotificationCenter.default().addObserver(forName: .init("com.prompt2app.100shot.test-longshot"), object: nil, queue: .main) { n in
            guard let r = (n.object as? String)?.split(separator: ",").compactMap({ Double($0) }), r.count == 4, let screen = NSScreen.screens.first else { return }
            LongShotController.startTest(screen: screen, rect: NSRect(x: r[0], y: r[1], width: r[2], height: r[3]))
        }
        DistributedNotificationCenter.default().addObserver(forName: .init("com.prompt2app.100shot.test-type"), object: nil, queue: .main) { n in
            AppDelegate.testTyping(rounds: Int(n.object as? String ?? "") ?? 15)
        }
        // 看选项条效果：object = "工具编号,打开哪个菜单(0 不开 1 下拉 2 调节)"，3.5 秒后自动退出
        DistributedNotificationCenter.default().addObserver(forName: .init("com.prompt2app.100shot.test-options"), object: nil, queue: .main) { n in
            let v = (n.object as? String ?? "").split(separator: ",").compactMap { Int($0) }
            guard v.count == 2, let t = Tool(rawValue: v[0]) else { return }
            CaptureSession.start(preselect: .rect(NSRect(x: 300, y: 250, width: 900, height: 500)))
            // 菜单打开时主队列不走，用定时器才能按时退出
            func after(_ sec: Double, _ f: @escaping () -> Void) { RunLoop.main.add(Timer(timeInterval: sec, repeats: false) { _ in f() }, forMode: .common) }
            after(1) { CaptureSession.current?.views.first?.testPick(t) }
            if v[1] > 0 { after(1.3) { CaptureSession.current?.views.first?.testOpenOptions(v[1] == 1) } }
            after(3.5) { NSApp.mainMenu?.cancelTracking(); CaptureSession.current?.end() }
        }
        #endif
        PerfMonitor.start()
        Fonts.registerBundled()
        setupMenu()
        registerHotKeys()
        NotificationCenter.default.addObserver(self, selector: #selector(hotKeysChanged), name: HotKeys.changed, object: nil)
        if !failedHotKeys.isEmpty {
            Toast.show(LF("快捷键被占用：%@", failedHotKeys.joined(separator: L("、"))), seconds: 4)
        }
        // 首次启动就请求屏幕录制权限
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }

    #if DEBUG_HOOKS
    /// 测试：打开截图界面 → 选区 → 文字工具 → 点一下 → 用搜狗打「nihao 空格」若干轮 → Esc
    static func testTyping(rounds: Int) {
        PerfMonitor.log("测试打字开始，辅助功能权限：\(AXIsProcessTrusted())")
        guard let screen = NSScreen.main else { return }
        let h = screen.frame.height
        CaptureSession.start(preselect: .rect(NSRect(x: 300, y: 200, width: 1000, height: 600)))
        let src = CGEventSource(stateID: .hidSystemState)
        func key(_ code: CGKeyCode) {
            guard CaptureSession.current != nil, NSApp.keyWindow is OverlayWindow else { return }   // 截图界面不在前面就不按，免得打到别的程序里
            CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)?.post(tap: .cghidEventTap)
            CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)?.post(tap: .cghidEventTap)
        }
        func click(_ p: NSPoint) {
            let cg = CGPoint(x: p.x, y: h - p.y)
            CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: cg, mouseButton: .left)?.post(tap: .cghidEventTap)
            CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: cg, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            CaptureSession.current?.views.first?.testPickText()
            click(NSPoint(x: 500, y: 600))
            let seq: [CGKeyCode] = [45, 34, 4, 0, 31, 49]   // n i h a o 空格
            var t = 0.6
            for _ in 0..<rounds { for k in seq { DispatchQueue.main.asyncAfter(deadline: .now() + t) { key(k) }; t += 0.12 } }
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 1) { PerfMonitor.log("测试打字结束，按 Esc"); key(53) }
            DispatchQueue.main.asyncAfter(deadline: .now() + t + 2) { key(53); PerfMonitor.log("测试结束") }
        }
    }
    #endif

    private func action(for id: String) -> () -> Void {
        switch id {
        case "capture": return { CaptureSession.start() }
        case "last": return { CaptureSession.start(preselect: .lastRegion) }
        case "fixed": return { CaptureSession.start(preselect: .fixedSize) }
        case "window": return { CaptureSession.start(intent: .windowUnderMouse) }
        case "delay": return { [weak self] in self?.delayedCapture() }
        case "shell": return { CaptureSession.start(intent: .shell) }
        case "long": return { CaptureSession.start(intent: .longShot) }
        case "ocr": return { CaptureSession.start(intent: .ocr) }
        case "translate": return { CaptureSession.start(intent: .translate) }
        case "record": return { ScreenRecorder.toggle() }
        case "board": return { CaptureSession.startBoard(.screen) }
        default: return {}
        }
    }

    @objc func registerHotKeys() {
        HotKeyCenter.shared.unregisterAll()
        failedHotKeys.removeAll()
        for def in HotKeys.all where !def.disabled {
            if HotKeyCenter.shared.register(keyCode: def.keyCode, modifiers: def.modifiers, action(for: def.id)) == nil {
                failedHotKeys.append(def.display)
            }
        }
        rebuildMenu()
    }

    @objc private func hotKeysChanged() {
        registerHotKeys()
        if !failedHotKeys.isEmpty { Toast.show(LF("快捷键被占用：%@", failedHotKeys.joined(separator: L("、"))), seconds: 4) }
    }

    /// 菜单栏图标：和程序图标同款的选框角 + 星光，模板图自动适配深浅色菜单栏
    static func menuBarIcon() -> NSImage {
        let img = NSImage(size: NSSize(width: 20, height: 18), flipped: false) { _ in
            NSColor.black.set()
            // 选框三个角（右上角留给星光）
            let f = NSRect(x: 2, y: 2.5, width: 15, height: 13), L: CGFloat = 4.2
            let p = NSBezierPath()
            p.lineWidth = 2.2; p.lineCapStyle = .round; p.lineJoinStyle = .round
            for (pt, dx, dy) in [(NSPoint(x: f.minX, y: f.maxY), 1.0, -1.0), (NSPoint(x: f.minX, y: f.minY), 1, 1), (NSPoint(x: f.maxX, y: f.minY), -1, 1)] {
                p.move(to: NSPoint(x: pt.x, y: pt.y + dy * L)); p.line(to: pt); p.line(to: NSPoint(x: pt.x + dx * L, y: pt.y))
            }
            p.stroke()
            // 中间的「100」
            let font = NSFont.systemFont(ofSize: 6.8, weight: .heavy)
            let t = NSAttributedString(string: "100", attributes: [.font: font, .foregroundColor: NSColor.black, .kern: -0.2])
            let sz = t.size()
            t.draw(at: NSPoint(x: f.midX - sz.width / 2, y: f.midY - sz.height / 2 + 0.3))
            // 右上角星光
            let cx: CGFloat = 17.3, cy: CGFloat = 15, r: CGFloat = 3.3, k = r * 0.22
            let s = NSBezierPath()
            s.move(to: NSPoint(x: cx, y: cy + r))
            s.curve(to: NSPoint(x: cx + r, y: cy), controlPoint1: NSPoint(x: cx + k, y: cy + k), controlPoint2: NSPoint(x: cx + k, y: cy + k))
            s.curve(to: NSPoint(x: cx, y: cy - r), controlPoint1: NSPoint(x: cx + k, y: cy - k), controlPoint2: NSPoint(x: cx + k, y: cy - k))
            s.curve(to: NSPoint(x: cx - r, y: cy), controlPoint1: NSPoint(x: cx - k, y: cy - k), controlPoint2: NSPoint(x: cx - k, y: cy - k))
            s.curve(to: NSPoint(x: cx, y: cy + r), controlPoint1: NSPoint(x: cx - k, y: cy + k), controlPoint2: NSPoint(x: cx - k, y: cy + k))
            s.fill()
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = "100shot"
        return img
    }

    private func setupMenu() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let b = statusItem.button {
            b.image = AppDelegate.menuBarIcon()
        }
        rebuildMenu()
    }

    /// 菜单里显示当前快捷键（用户可能改过）
    private func rebuildMenu() {
        guard let statusItem else { return }
        let m = NSMenu()
        func item(_ title: String, _ sel: Selector, _ key: String = "", mods: NSEvent.ModifierFlags = []) {
            let i = NSMenuItem(title: title, action: sel, keyEquivalent: key)
            i.keyEquivalentModifierMask = mods
            i.target = self
            m.addItem(i)
        }
        let sels: [String: Selector] = [
            "capture": #selector(capture), "last": #selector(captureLast), "fixed": #selector(captureFixed),
            "window": #selector(captureWindow), "delay": #selector(captureDelayed), "shell": #selector(captureShell),
            "long": #selector(captureLong), "ocr": #selector(captureOCR), "translate": #selector(captureTranslate), "record": #selector(captureRecord), "board": #selector(screenBoard),
        ]
        for def in HotKeys.all {
            let title = def.id == "long" ? L("长截图（滚动截图）") : def.title
            item(def.disabled ? title : "\(title)    \(def.display)", sels[def.id]!)
        }
        item(L("空白黑板"), #selector(blackboard))
        item(L("空白白板"), #selector(whiteboard))
        m.addItem(.separator())
        item(L("打开图片标注…"), #selector(openImage))
        item(L("打开图片做 AI 美化…"), #selector(openAIImage))
        item(L("打开截图文件夹"), #selector(openFolder))
        item(L("设置…"), #selector(openSettings), ",", mods: [.command])
        m.addItem(.separator())
        item(L("关于 100shot 百截"), #selector(about))
        item(L("反馈问题…"), #selector(feedback))
        item(L("退出"), #selector(quit), "q", mods: [.command])
        statusItem.menu = m
    }

    @objc private func screenBoard() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.startBoard(.screen) } }
    @objc private func blackboard() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.startBoard(.blackboard) } }
    @objc private func whiteboard() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.startBoard(.whiteboard) } }
    @objc private func capture() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.start() } }
    @objc private func captureLast() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.start(preselect: .lastRegion) } }
    @objc private func captureDelayed() { delayedCapture() }
    @objc private func captureLong() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.start(intent: .longShot) } }
    @objc private func captureFixed() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.start(preselect: .fixedSize) } }
    @objc private func captureWindow() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.start(intent: .windowUnderMouse) } }
    @objc private func captureShell() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.start(intent: .shell) } }

    @objc private func openImage() {
        guard let img = chooseImage() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { CaptureSession.startEditing(image: img) }
    }

    @objc private func openAIImage() {
        guard let img = chooseImage() else { return }
        AIWindow.open(img, scale: 1)
    }

    private func chooseImage() -> CGImage? {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let img = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
              ] as CFDictionary) else {
            Toast.show(L("无法打开这张图片"))
            return nil
        }
        return img
    }

    @objc private func captureTranslate() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.start(intent: .translate) } }
    @objc private func captureRecord() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { ScreenRecorder.toggle() } }
    @objc private func captureOCR() { DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { CaptureSession.start(intent: .ocr) } }

    private func delayedCapture() {
        let n = Prefs.delaySeconds
        for i in 0..<n {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(i)) { Toast.show(LF("%@ 秒后截图", "\(n - i)"), seconds: 0.9) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Double(n)) {
            CaptureSession.start(preselect: .fullScreenUnderMouse)
        }
    }

    @objc private func openFolder() { NSWorkspace.shared.open(Prefs.saveDir) }
    @objc private func openSettings() { SettingsWindow.show() }

    /// 程序已经在运行时，再从启动台、Spotlight、访达里打开它：弹出设置窗口（不然看起来像没反应）
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindow.show()
        return false
    }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func feedback() {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        P2AFeedback.open(app: "100shot", version: v, lang: AppLanguage.current == .ja ? "ja" : AppLanguage.current == .en ? "en" : "zh")
    }

    @objc private func about() {
        NSApp.activate(ignoringOtherApps: true)
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppLanguage.current == .zh ? "100shot 百截" : "100shot",
            .applicationVersion: v,
            .credits: NSAttributedString(string: L("免费开源的 Mac 截图工具：截图标注、自媒体风格文字、贴图、识别文字、长截图、AI 美化。\n内置字体：得意黑、站酷快乐体、站酷庆科黄油体、马善政毛笔、思源黑体（均为 SIL OFL 开源协议）。"),
                                         attributes: [.font: NSFont.systemFont(ofSize: 11)]),
        ])
    }
}

// 系统自带的窗口（翻译下载语言包、权限提示等）跟着界面语言走；没在 Info.plist 声明语言时系统一律显示英文
// 只清掉自己写过的，用户在「系统设置 → 语言与地区 → App」里单独设的不动
if AppLanguage.preference == .system {
    if UserDefaults.standard.bool(forKey: "appleLanguagesByApp") {
        UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        UserDefaults.standard.removeObject(forKey: "appleLanguagesByApp")
    }
} else {
    UserDefaults.standard.set([["zh": "zh-Hans", "en": "en", "ja": "ja"][AppLanguage.preference.rawValue] ?? "en"], forKey: "AppleLanguages")
    UserDefaults.standard.set(true, forKey: "appleLanguagesByApp")
}
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

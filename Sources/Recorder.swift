import Cocoa
import ScreenCaptureKit
import AVFoundation
import AVKit

/// 录屏：选好区域后开始录，录电脑声音和麦克风（macOS 15 起），鼠标点击处有光圈；停止后弹出预览窗口，可以剪头尾、导出 GIF、复制、保存
final class ScreenRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    static var current: ScreenRecorder?
    static var isRecording: Bool { current != nil }

    /// 快捷键：没在录就开始选区域，在录就停止
    static func toggle() {
        if let c = current { c.stop() } else { CaptureSession.start(intent: .record) }
    }

    static func start(screen: NSScreen, rect: NSRect) {
        guard current == nil else { return }
        let r = ScreenRecorder(screen: screen, rect: rect.integral)
        current = r
        Task { @MainActor in await r.begin() }
    }

    private let screen: NSScreen
    private let rect: NSRect                  // 屏幕内坐标（左下角为原点）
    private var stream: SCStream?
    private let queue = DispatchQueue(label: "100shot.record")
    private var writer: AVAssetWriter?
    private var videoIn: AVAssetWriterInput?
    private var audioIn: AVAssetWriterInput?
    private var micIn: AVAssetWriterInput?
    private var audioFormat: CMFormatDescription?
    private var micFormat: CMFormatDescription?
    private var firstFrameWait: Date?
    private var started = false
    private var lastVideo: CMSampleBuffer?
    private var stopping = false
    private let url: URL
    private var pxW = 0, pxH = 0
    private var wantAudio = false, wantMic = false

    private var frameWindow: NSWindow?
    private var panel: NSPanel?
    private var timeLabel: NSTextField?
    private var clickWindow: ClickRippleWindow?
    private var clickMonitor: Any?
    private var timer: Timer?
    private var startDate = Date()

    private init(screen: NSScreen, rect: NSRect) {
        self.screen = screen
        self.rect = rect
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        url = FileManager.default.temporaryDirectory.appendingPathComponent("100shot 录屏 \(f.string(from: Date())).mp4")
        super.init()
    }

    private var globalRect: NSRect { rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY) }

    @MainActor private func begin() async {
        wantAudio = Prefs.recordSystemAudio
        if #available(macOS 15.0, *), Prefs.recordMic {
            wantMic = await AVCaptureDevice.requestAccess(for: .audio)
            if !wantMic { Toast.show(L("没有麦克风权限，这次只录画面和电脑声音"), seconds: 2.5) }
        }
        showFrame()
        showPanel()
        if Prefs.recordClicks { startClickRipples() }
        do {
            // 和长截图一样：先把自己的窗口都显示出来，再建过滤器排除 100shot；点击光圈窗口要录进去，单独放行
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            let id = Capturer.displayID(of: screen)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { throw NSError(domain: "100shot", code: 1, userInfo: [NSLocalizedDescriptionKey: L("找不到屏幕")]) }
            let mine = content.applications.filter { $0.processID == getpid() }
            let keep = content.windows.filter { $0.windowID == CGWindowID(clickWindow?.windowNumber ?? -1) }
            let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: keep)

            // 像素尺寸：H.264 要偶数，太大就按比例缩小
            let scale = screen.backingScaleFactor
            var w = Double(rect.width * scale), h = Double(rect.height * scale)
            let k = min(1, 4096 / w, 4096 / h, (4096.0 * 2304) / (w * h))
            w *= k; h *= k
            pxW = max(2, Int(w) / 2 * 2); pxH = max(2, Int(h) / 2 * 2)

            let cfg = SCStreamConfiguration()
            cfg.sourceRect = CGRect(x: rect.minX, y: screen.frame.height - rect.maxY, width: rect.width, height: rect.height)
            cfg.width = pxW
            cfg.height = pxH
            cfg.minimumFrameInterval = CMTime(value: 1, timescale: 30)
            cfg.showsCursor = true
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.colorSpaceName = CGColorSpace.sRGB
            cfg.queueDepth = 6
            cfg.capturesAudio = wantAudio
            cfg.excludesCurrentProcessAudio = true
            cfg.sampleRate = 48000
            cfg.channelCount = 2
            if #available(macOS 15.0, *), wantMic { cfg.captureMicrophone = true }

            let s = SCStream(filter: filter, configuration: cfg, delegate: self)
            try s.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            if wantAudio { try s.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
            if #available(macOS 15.0, *), wantMic { try s.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
            stream = s
            try await s.startCapture()
            startDate = Date()
            timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
            PerfMonitor.log("开始录屏 \(pxW)x\(pxH) 声音:\(wantAudio) 麦克风:\(wantMic)")
        } catch {
            Toast.show(LF("录屏启动失败：%@", error.localizedDescription), seconds: 3)
            teardownUI()
            ScreenRecorder.current = nil
        }
    }

    // MARK: 收到画面和声音（都在 queue 上）

    func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard !stopping, sb.isValid else { return }
        switch type {
        case .screen:
            guard let att = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = att.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete else { return }
            if !started {
                // 等声音格式到了再建文件（声道数要照实际的来），最多等 1 秒
                if firstFrameWait == nil { firstFrameWait = Date() }
                let waited = Date().timeIntervalSince(firstFrameWait!) > 1
                if !waited && ((wantAudio && audioFormat == nil) || (wantMic && micFormat == nil)) { lastVideo = sb; return }
                guard startWriter(at: sb.presentationTimeStamp) else { return }
            }
            if let v = videoIn, v.isReadyForMoreMediaData { v.append(sb) }
            lastVideo = sb
        case .audio:
            if audioFormat == nil { audioFormat = sb.formatDescription }
            if started, let a = audioIn, a.isReadyForMoreMediaData, sb.presentationTimeStamp >= startTime { a.append(sb) }
        default:
            if micFormat == nil { micFormat = sb.formatDescription }
            if started, let m = micIn, m.isReadyForMoreMediaData, sb.presentationTimeStamp >= startTime { m.append(sb) }
        }
    }

    private var startTime = CMTime.zero

    private func audioSettings(_ fmt: CMFormatDescription?) -> [String: Any] {
        var ch = 2
        if let f = fmt, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(f)?.pointee { ch = Int(min(2, max(1, asbd.mChannelsPerFrame))) }
        return [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: ch, AVEncoderBitRateKey: ch == 1 ? 96000 : 160000]
    }

    private func startWriter(at t: CMTime) -> Bool {
        do {
            try? FileManager.default.removeItem(at: url)
            let w = try AVAssetWriter(outputURL: url, fileType: .mp4)
            let v = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: pxW,
                AVVideoHeightKey: pxH,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: max(2_000_000, pxW * pxH * 3),
                    AVVideoExpectedSourceFrameRateKey: 30,
                    AVVideoMaxKeyFrameIntervalKey: 30,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                ],
            ])
            v.expectsMediaDataInRealTime = true
            w.add(v); videoIn = v
            if wantAudio, audioFormat != nil {
                let a = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings(audioFormat), sourceFormatHint: audioFormat)
                a.expectsMediaDataInRealTime = true
                if w.canAdd(a) { w.add(a); audioIn = a }
            }
            if wantMic, micFormat != nil {
                let m = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings(micFormat), sourceFormatHint: micFormat)
                m.expectsMediaDataInRealTime = true
                if w.canAdd(m) { w.add(m); micIn = m }
            }
            guard w.startWriting() else { throw w.error ?? NSError(domain: "100shot", code: 2) }
            w.startSession(atSourceTime: t)
            startTime = t
            writer = w
            started = true
            return true
        } catch {
            PerfMonitor.log("录屏写文件失败：\(error)")
            DispatchQueue.main.async { Toast.show(LF("录屏失败：%@", error.localizedDescription), seconds: 3); self.stop() }
            stopping = true
            return false
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        PerfMonitor.log("录屏被系统停止：\(error.localizedDescription)")
        DispatchQueue.main.async { self.stop() }
    }

    // MARK: 停止

    func stop() {
        guard ScreenRecorder.current === self, !stoppingUI else { return }
        stoppingUI = true
        timer?.invalidate()
        teardownUI()
        let s = stream
        Task {
            try? await s?.stopCapture()
            queue.async { self.finishFile() }
        }
    }
    private var stoppingUI = false

    private func finishFile() {
        stopping = true
        guard let w = writer, started else {
            DispatchQueue.main.async { ScreenRecorder.current = nil; Toast.show(L("没有录到画面")) }
            return
        }
        // 最后一帧补到停止那一刻，不然画面不动的结尾会被截掉
        let end = CMClockGetTime(CMClockGetHostTimeClock())
        if let last = lastVideo, let v = videoIn, v.isReadyForMoreMediaData, end > last.presentationTimeStamp {
            var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: end, decodeTimeStamp: .invalid)
            var copy: CMSampleBuffer?
            if CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: last, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr, let c = copy { v.append(c) }
        }
        lastVideo = nil
        videoIn?.markAsFinished(); audioIn?.markAsFinished(); micIn?.markAsFinished()
        w.endSession(atSourceTime: end)
        let twoTracks = audioIn != nil && micIn != nil
        w.finishWriting { [url] in
            DispatchQueue.main.async {
                ScreenRecorder.current = nil
                if w.status == .completed {
                    RecordResultWindow.open(url, mixAudio: twoTracks)
                } else {
                    Toast.show(LF("录屏保存失败：%@", w.error?.localizedDescription ?? ""), seconds: 3)
                }
            }
        }
    }

    // MARK: 界面：红色虚线框 + 计时条 + 点击光圈

    private func showFrame() {
        let f = globalRect.insetBy(dx: -3, dy: -3)
        let win = NSWindow(contentRect: f, styleMask: .borderless, backing: .buffered, defer: false)
        win.isOpaque = false
        win.backgroundColor = .clear
        win.ignoresMouseEvents = true
        win.level = .screenSaver
        win.hasShadow = false
        win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: f.size))
        v.wantsLayer = true
        let l = CAShapeLayer()
        l.path = CGPath(rect: v.bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        l.fillColor = nil
        l.strokeColor = NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1).cgColor
        l.lineWidth = 2
        l.lineDashPattern = [6, 4]
        v.layer?.addSublayer(l)
        win.contentView = v
        win.orderFrontRegardless()
        frameWindow = win
    }

    private func showPanel() {
        let size = NSSize(width: 170, height: 36)
        let vis = screen.visibleFrame
        var o = NSPoint(x: globalRect.midX - size.width / 2, y: globalRect.minY - size.height - 10)
        if o.y < vis.minY + 4 { o.y = globalRect.maxY + 10 }
        if o.y + size.height > vis.maxY - 4 { o.y = globalRect.minY + 14 }   // 全屏录：放在区域里（不会被录进去）
        o.x = min(max(o.x, vis.minX + 6), vis.maxX - size.width - 6)
        let p = NSPanel(contentRect: NSRect(origin: o, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.level = .screenSaver
        p.hasShadow = true
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .stationary]
        let bg = NSView(frame: NSRect(origin: .zero, size: size))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.94).cgColor
        bg.layer?.cornerRadius = 18
        let dot = NSView(frame: NSRect(x: 14, y: 13, width: 10, height: 10))
        dot.wantsLayer = true
        dot.layer?.backgroundColor = NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1).cgColor
        dot.layer?.cornerRadius = 5
        let blink = CABasicAnimation(keyPath: "opacity")
        blink.fromValue = 1; blink.toValue = 0.25; blink.duration = 0.8; blink.autoreverses = true; blink.repeatCount = .infinity
        dot.layer?.add(blink, forKey: "blink")
        bg.addSubview(dot)
        let t = NSTextField(labelWithString: "00:00")
        t.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        t.textColor = .white
        t.frame = NSRect(x: 30, y: 9, width: 56, height: 18)
        bg.addSubview(t)
        timeLabel = t
        let stopBtn = NSButton(title: L("停止"), target: self, action: #selector(stopClicked))
        stopBtn.isBordered = false
        stopBtn.wantsLayer = true
        stopBtn.layer?.backgroundColor = NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1).cgColor
        stopBtn.layer?.cornerRadius = 12
        stopBtn.attributedTitle = NSAttributedString(string: "■ " + L("停止"), attributes: [.foregroundColor: NSColor.white, .font: NSFont.systemFont(ofSize: 12, weight: .semibold)])
        stopBtn.frame = NSRect(x: 92, y: 6, width: 70, height: 24)
        stopBtn.toolTip = L("停止录屏（再按一次录屏快捷键也行）")
        bg.addSubview(stopBtn)
        p.contentView = bg
        p.orderFrontRegardless()
        panel = p
    }

    @objc private func stopClicked() { stop() }

    private func tick() {
        let s = Int(Date().timeIntervalSince(startDate))
        timeLabel?.stringValue = s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%02d:%02d", s / 60, s % 60)
    }

    private func startClickRipples() {
        let w = ClickRippleWindow(frame: screen.frame)
        w.orderFrontRegardless()
        clickWindow = w
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak w] e in
            w?.ripple(at: NSEvent.mouseLocation, right: e.type == .rightMouseDown)
        }
    }

    private func teardownUI() {
        frameWindow?.orderOut(nil); frameWindow = nil
        panel?.orderOut(nil); panel = nil
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        clickMonitor = nil
        // 光圈窗口晚一点关，最后一下点击（点「停止」）的光圈不会录进去，没关系
        clickWindow?.orderOut(nil); clickWindow = nil
    }
}

/// 鼠标点击光圈：透明、点不到的整屏窗口，录屏时会被录进去
final class ClickRippleWindow: NSWindow {
    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        ignoresMouseEvents = true
        hasShadow = false
        level = .screenSaver
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: frame.size))
        v.wantsLayer = true
        contentView = v
    }

    func ripple(at global: NSPoint, right: Bool) {
        guard frame.contains(global), let layer = contentView?.layer else { return }
        let p = NSPoint(x: global.x - frame.minX, y: global.y - frame.minY)
        let r: CGFloat = 22
        let c = CAShapeLayer()
        c.frame = CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)
        c.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: r * 2, height: r * 2), transform: nil)
        let color = right ? NSColor(srgbRed: 0.2, green: 0.55, blue: 1, alpha: 1) : NSColor(srgbRed: 1, green: 0.75, blue: 0.1, alpha: 1)
        c.fillColor = color.withAlphaComponent(0.35).cgColor
        c.strokeColor = color.cgColor
        c.lineWidth = 3
        layer.addSublayer(c)
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.3; scale.toValue = 1.3
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1; fade.toValue = 0
        let g = CAAnimationGroup()
        g.animations = [scale, fade]
        g.duration = 0.55
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        c.opacity = 0
        CATransaction.begin()
        CATransaction.setCompletionBlock { c.removeFromSuperlayer() }
        c.add(g, forKey: "ripple")
        CATransaction.commit()
    }
}

// MARK: - 录完的预览窗口

final class RecordResultWindow: NSWindow, NSWindowDelegate {
    private static var open: [RecordResultWindow] = []
    private var url: URL
    private let playerView = AVPlayerView()
    private let info = NSTextField(labelWithString: "")
    private var buttons: [NSButton] = []
    private var savedURL: URL?

    static func open(_ url: URL, mixAudio: Bool) {
        let w = RecordResultWindow(url: url)
        open.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        if mixAudio { w.mixDown() } else { w.loaded() }
    }

    private init(url: URL) {
        self.url = url
        let W: CGFloat = 860, H: CGFloat = 560
        super.init(contentRect: NSRect(x: 0, y: 0, width: W, height: H), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        title = L("录屏")
        isReleasedWhenClosed = false
        delegate = self
        minSize = NSSize(width: 560, height: 360)
        center()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        playerView.frame = NSRect(x: 0, y: 52, width: W, height: H - 52)
        playerView.autoresizingMask = [.width, .height]
        playerView.controlsStyle = .inline
        playerView.showsSharingServiceButton = true
        root.addSubview(playerView)

        info.frame = NSRect(x: 14, y: 18, width: 300, height: 16)
        info.font = .systemFont(ofSize: 12)
        info.textColor = .secondaryLabelColor
        info.lineBreakMode = .byTruncatingTail
        info.autoresizingMask = [.width]
        root.addSubview(info)

        var x = W - 12
        for (t, sel, key) in [(L("保存"), #selector(save), "s"), (L("复制"), #selector(copyFile), "c"), (L("导出 GIF"), #selector(exportGIF), ""), (L("剪辑"), #selector(trim), "")].map({ ($0.0, $0.1, $0.2) }) {
            let b = NSButton(title: t, target: self, action: sel)
            b.bezelStyle = .rounded
            if !key.isEmpty { b.keyEquivalent = key; b.keyEquivalentModifierMask = .command }
            b.sizeToFit()
            b.frame.size.width = max(b.frame.width, 76)
            x -= b.frame.width
            b.frame.origin = NSPoint(x: x, y: 11)
            x -= 6
            b.autoresizingMask = [.minXMargin]
            root.addSubview(b)
            buttons.append(b)
        }
        buttons.first?.toolTip = L("保存到截图文件夹（按住 ⌥ 另存为）")
        buttons[1].toolTip = L("复制视频文件，可以直接粘贴到微信、访达")
        contentView = root
    }

    private func setBusy(_ busy: Bool, _ text: String = "") {
        buttons.forEach { $0.isEnabled = !busy }
        if busy { info.stringValue = text }
    }

    /// 电脑声音和麦克风是两条音轨，合成一条（不然很多播放器只放第一条）
    private func mixDown() {
        setBusy(true, L("正在合成声音…"))
        let src = url
        let out = src.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        Task { @MainActor in
            let asset = AVURLAsset(url: src)
            if let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) {
                ex.outputURL = out
                ex.outputFileType = .mp4
                await ex.export()
                if ex.status == .completed {
                    try? FileManager.default.removeItem(at: src)
                    try? FileManager.default.moveItem(at: out, to: src)
                }
            }
            loaded()
        }
    }

    private func loaded() {
        setBusy(false)
        playerView.player = AVPlayer(url: url)
        refreshInfo()
        if Prefs.autoSave { save(nil) }
    }

    private func refreshInfo() {
        let asset = AVURLAsset(url: url)
        Task { @MainActor in
            let d = (try? await asset.load(.duration)).map(CMTimeGetSeconds) ?? 0
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
            let s = Int(d.rounded())
            var t = String(format: L("时长 %d:%02d，%.1f MB"), s / 60, s % 60, Double(size) / 1_000_000)
            if let saved = savedURL { t += LF("，已保存到 %@", saved.deletingLastPathComponent().lastPathComponent) }
            info.stringValue = t
        }
    }

    // MARK: 按钮

    @objc private func trim() {
        guard playerView.canBeginTrimming else { return }
        playerView.beginTrimming { [weak self] result in
            guard let self, result == .okButton, let item = self.playerView.player?.currentItem else { return }
            let start = item.reversePlaybackEndTime.isValid ? item.reversePlaybackEndTime : .zero
            let end = item.forwardPlaybackEndTime.isValid ? item.forwardPlaybackEndTime : item.duration
            self.applyTrim(CMTimeRange(start: start, end: end))
        }
    }

    private func applyTrim(_ range: CMTimeRange) {
        setBusy(true, L("正在剪辑…"))
        let src = url
        let out = src.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".mp4")
        Task { @MainActor in
            let asset = AVURLAsset(url: src)
            guard let ex = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { setBusy(false); return }
            ex.outputURL = out
            ex.outputFileType = .mp4
            ex.timeRange = range
            await ex.export()
            playerView.player = nil
            if ex.status == .completed {
                try? FileManager.default.removeItem(at: src)
                try? FileManager.default.moveItem(at: out, to: src)
                // 已经保存过的话，保存的那份也换成剪好的
                if let saved = savedURL {
                    try? FileManager.default.removeItem(at: saved)
                    try? FileManager.default.copyItem(at: src, to: saved)
                }
                Toast.show(L("已剪好"))
            } else {
                Toast.show(LF("剪辑失败：%@", ex.error?.localizedDescription ?? ""), seconds: 3)
            }
            setBusy(false)
            playerView.player = AVPlayer(url: src)
            refreshInfo()
        }
    }

    private func uniqueURL(_ dir: URL, _ name: String) -> URL {
        var u = dir.appendingPathComponent(name)
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var i = 2
        while FileManager.default.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(base) (\(i)).\(ext)"); i += 1 }
        return u
    }

    @objc private func save(_ sender: Any?) {
        if sender != nil, NSEvent.modifierFlags.contains(.option) {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = url.lastPathComponent
            panel.allowedContentTypes = [.mpeg4Movie]
            panel.directoryURL = Prefs.saveDir
            guard panel.runModal() == .OK, let dest = panel.url else { return }
            try? FileManager.default.removeItem(at: dest)
            do { try FileManager.default.copyItem(at: url, to: dest); savedURL = dest; Toast.show(L("已保存")) }
            catch { Toast.show(LF("保存失败：%@", error.localizedDescription), seconds: 3) }
            refreshInfo()
            return
        }
        if let s = savedURL, FileManager.default.fileExists(atPath: s.path) {
            NSWorkspace.shared.activateFileViewerSelecting([s])
            return
        }
        let dest = uniqueURL(Prefs.saveDir, url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: dest)
            savedURL = dest
            buttons.first?.toolTip = L("已保存，再点一次在访达中显示")
            Toast.show(L("已保存到截图文件夹"))
        } catch { Toast.show(LF("保存失败：%@", error.localizedDescription), seconds: 3) }
        refreshInfo()
    }

    @objc private func copyFile() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.writeObjects([(savedURL ?? url) as NSURL])
        Toast.show(L("已复制视频，可以直接粘贴"))
    }

    @objc private func exportGIF() {
        setBusy(true, L("正在导出 GIF…"))
        let src = url
        let dest = uniqueURL(Prefs.saveDir, url.deletingPathExtension().lastPathComponent + ".gif")
        Task { @MainActor in
            let ok = await GIFExporter.export(src, to: dest) { [weak self] p in self?.info.stringValue = LF("正在导出 GIF… %@%%", "\(Int(p * 100))") }
            setBusy(false)
            refreshInfo()
            if ok {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.writeObjects([dest as NSURL])
                Toast.show(L("GIF 已保存到截图文件夹，并已复制"), seconds: 2.5)
            } else {
                Toast.show(L("GIF 导出失败"), seconds: 2.5)
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        playerView.player?.pause()
        playerView.player = nil
        // 临时文件删掉（保存过的那份留着）
        try? FileManager.default.removeItem(at: url)
        RecordResultWindow.open.removeAll { $0 === self }
    }
}

enum GIFExporter {
    /// 视频转 GIF：宽最多 720，10 帧/秒（超过 30 秒的降到 6 帧/秒），无限循环
    @MainActor static func export(_ src: URL, to dest: URL, progress: @escaping (Double) -> Void) async -> Bool {
        let asset = AVURLAsset(url: src)
        guard let d = try? await asset.load(.duration) else { return false }
        let secs = CMTimeGetSeconds(d)
        guard secs > 0 else { return false }
        let fps: Double = secs > 30 ? 6 : 10
        let count = max(1, Int(secs * fps))
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 720, height: 720)
        let tol = CMTime(value: 1, timescale: 20)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol
        guard let out = CGImageDestinationCreateWithURL(dest as CFURL, "com.compuserve.gif" as CFString, count, nil) else { return false }
        CGImageDestinationSetProperties(out, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let frameProps = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps, kCGImagePropertyGIFUnclampedDelayTime: 1 / fps]] as CFDictionary
        var last: CGImage?
        for i in 0..<count {
            let t = CMTime(seconds: Double(i) / fps, preferredTimescale: 600)
            if let (img, _) = try? await gen.image(at: t) { last = img }
            guard let img = last else { return false }
            CGImageDestinationAddImage(out, img, frameProps)
            if i % 5 == 0 { progress(Double(i) / Double(count)) }
        }
        return CGImageDestinationFinalize(out)
    }
}

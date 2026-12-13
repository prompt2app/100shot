import Cocoa

/// 卡顿监控：一直开着，开销很小。记录写到 ~/Library/Logs/100shot/perf.log
/// - 主线程卡住超过 0.4 秒：后台线程用系统自带的 sample 抓主线程调用栈（hang-时间.txt），同时记下当时 CPU 最高的进程
/// - 按键、点击从发生到程序收到超过 0.1 秒：记下延迟（主线程不忙却延迟大，说明卡在窗口服务器或输入法）
/// - 一次事件处理超过 0.1 秒、一次绘制超过 20 毫秒：记下是哪个
enum PerfMonitor {
    static let dir = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/100shot")
    static let logURL = dir.appendingPathComponent("perf.log")
    private static let queue = DispatchQueue(label: "perf.log")
    private static var lastPong = ProcessInfo.processInfo.systemUptime
    private static let lock = NSLock()
    private static var lastSample: TimeInterval = 0
    private static var sampling = false
    /// 当前在做什么（截图界面、打字……），写进每条记录，方便对上
    static var context = "空闲"
    /// 详细模式（defaults write com.prompt2app.100shot PerfVerbose -bool YES）：每个按键、每次绘制都记
    static var verbose = UserDefaults.standard.bool(forKey: "PerfVerbose")

    static func start() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        rotate()
        log("启动 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "") \(displaysDescription())")
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            log("显示器变了：\(displaysDescription())")
        }
        startWatchdog()
        watchRunLoop()
        watchEventLatency()
    }

    static func log(_ s: String) {
        let line = "\(stamp()) [\(context)] \(s)\n"
        queue.async {
            guard let d = line.data(using: .utf8) else { return }
            if let h = try? FileHandle(forWritingTo: logURL) { h.seekToEndOfFile(); h.write(d); try? h.close() }
            else { try? d.write(to: logURL) }
        }
    }

    private static func stamp() -> String {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss.SSS"; return f.string(from: Date())
    }

    /// 日志超过 2MB 就挪成 perf.old.log
    private static func rotate() {
        let size = (try? FileManager.default.attributesOfItem(atPath: logURL.path)[.size] as? Int) ?? 0
        guard size > 2_000_000 else { return }
        let old = dir.appendingPathComponent("perf.old.log")
        try? FileManager.default.removeItem(at: old)
        try? FileManager.default.moveItem(at: logURL, to: old)
    }

    static func displaysDescription() -> String {
        NSScreen.screens.map { s -> String in
            let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID ?? 0
            let mirror = CGDisplayIsInMirrorSet(id) != 0 ? " 镜像" : ""
            return "\(s.localizedName) \(Int(s.frame.width))x\(Int(s.frame.height))@\(s.backingScaleFactor)x \(s.maximumFramesPerSecond)Hz\(mirror)"
        }.joined(separator: " | ")
    }

    // MARK: 主线程卡住

    private static func startWatchdog() {
        let t = Thread {
            while true {
                Thread.sleep(forTimeInterval: 0.1)
                DispatchQueue.main.async { lock.lock(); lastPong = ProcessInfo.processInfo.systemUptime; lock.unlock() }
                lock.lock(); let stall = ProcessInfo.processInfo.systemUptime - lastPong; lock.unlock()
                if stall > 0.4 { onHang(stall) }
            }
        }
        t.qualityOfService = .userInteractive
        t.start()
    }

    private static func onHang(_ stall: TimeInterval) {
        let now = ProcessInfo.processInfo.systemUptime
        guard !sampling, now - lastSample > 20 else { return }
        sampling = true; lastSample = now
        let name = "hang-\(stamp().replacingOccurrences(of: " ", with: "_").replacingOccurrences(of: ":", with: "")).txt"
        log("主线程卡住 \(Int(stall * 1000))ms，抓调用栈 \(name)；CPU 最高：\(topCPU())")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        p.arguments = ["\(getpid())", "2", "-mayDie", "-file", dir.appendingPathComponent(name).path]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        lock.lock(); let still = ProcessInfo.processInfo.systemUptime - lastPong; lock.unlock()
        log("调用栈已保存，主线程\(still > 0.4 ? "还卡着（\(Int(still * 1000))ms）" : "已恢复")")
        cleanupOldSamples()
        sampling = false
    }

    /// 系统里 CPU 最高的几个进程（看是不是窗口服务器、输入法在忙）
    static func topCPU() -> String {
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Aceo", "pcpu=,comm=", "-r"]
        p.standardOutput = pipe; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return out.split(separator: "\n").prefix(5).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: "，")
    }

    private static func cleanupOldSamples() {
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasPrefix("hang-") }.sorted()
        for f in files.dropLast(10) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
    }

    // MARK: 一次事件处理太久

    private static func watchRunLoop() {
        var begin: CFAbsoluteTime = 0
        // order 用最大值：排在系统提交图层（CATransaction）之后，算上提交和绘制的时间
        let obs = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity([.afterWaiting, .beforeWaiting]).rawValue, true, CFIndex.max) { _, act in
            let now = CFAbsoluteTimeGetCurrent()
            if act == .afterWaiting { begin = now; return }
            if stroke != nil, begin > 0 { stroke!.loops += 1; stroke!.loopMs += (now - begin) * 1000; stroke!.loopMax = max(stroke!.loopMax, (now - begin) * 1000) }
            if begin > 0, now - begin > 0.1 {
                let ev = NSApp.currentEvent.map { "\($0.type.rawValue)" } ?? "-"
                log("主线程一次处理用了 \(Int((now - begin) * 1000))ms（事件类型 \(ev)）")
            }
            begin = 0
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), obs, .commonModes)
    }

    // MARK: 按键、点击延迟

    private static func watchEventLatency() {
        NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .leftMouseUp, .mouseMoved, .leftMouseDragged]) { e in
            let lag = ProcessInfo.processInfo.systemUptime - e.timestamp
            if lag > 0.1 || (verbose && e.type != .mouseMoved && e.type != .leftMouseDragged) {
                let kind = e.type == .keyDown ? "按键" : (e.type == .mouseMoved || e.type == .leftMouseDragged) ? "鼠标移动" : "点击"
                log("\(kind)延迟 \(Int(lag * 1000))ms（从按下到程序收到）")
            }
            return e
        }
    }

    // MARK: 画一笔的流畅度（详细模式下记）

    struct Stroke {
        var events = 0, loops = 0
        var first: TimeInterval = 0, last: TimeInterval = 0, maxGap: TimeInterval = 0
        var lagSum: TimeInterval = 0, lagMax: TimeInterval = 0
        var loopMs = 0.0, loopMax = 0.0
    }
    private static var stroke: Stroke?

    static func strokeBegin() { if verbose { stroke = Stroke() } }

    static func strokeEvent(_ e: NSEvent) {
        guard stroke != nil else { return }
        let now = ProcessInfo.processInfo.systemUptime, lag = now - e.timestamp
        if stroke!.events == 0 { stroke!.first = e.timestamp } else { stroke!.maxGap = max(stroke!.maxGap, e.timestamp - stroke!.last) }
        stroke!.last = e.timestamp
        stroke!.events += 1
        stroke!.lagSum += lag; stroke!.lagMax = max(stroke!.lagMax, lag)
    }

    static func strokeEnd(_ name: String) {
        guard let s = stroke else { return }
        stroke = nil
        guard s.events > 1 else { return }
        let dur = s.last - s.first
        log(String(format: "画%@：%.2f 秒 %d 个拖动事件（%.0f 个/秒，最大间隔 %.0fms），事件延迟平均 %.1fms 最大 %.1fms，每轮处理平均 %.1fms 最大 %.1fms",
                   name, dur, s.events, Double(s.events - 1) / max(dur, 0.001), s.maxGap * 1000,
                   s.lagSum / Double(s.events) * 1000, s.lagMax * 1000, s.loopMs / Double(max(s.loops, 1)), s.loopMax))
    }

    /// 绘制太慢就记一笔
    static func measureDraw(_ name: String, _ size: NSSize, _ body: () -> Void) {
        let t = CFAbsoluteTimeGetCurrent()
        body()
        let ms = (CFAbsoluteTimeGetCurrent() - t) * 1000
        if ms > 20 || (verbose && ms > 2) { log("绘制 \(name) \(Int(size.width))x\(Int(size.height)) 用了 \(Int(ms))ms") }
    }
}

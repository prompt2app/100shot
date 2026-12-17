import Cocoa
import ScreenCaptureKit

/// 一块屏幕的冻结画面
struct ScreenShot {
    let screen: NSScreen
    let displayID: CGDirectDisplayID
    let image: CGImage
    var scale: CGFloat { CGFloat(image.width) / screen.frame.width }
}

enum Capturer {
    static func displayID(of screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    }

    static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { displayID(of: $0) == id }
    }

    /// 截取所有屏幕（不含本软件自己的窗口，贴图除外：贴图是用户钉在屏幕上的内容，要拍进去）
    static func captureAll(keeping pins: Set<Int> = []) async throws -> [ScreenShot] {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let mine = content.applications.filter { $0.processID == getpid() }
        let keep = content.windows.filter { pins.contains(Int($0.windowID)) }
        var shots: [ScreenShot] = []
        for screen in NSScreen.screens {
            let id = displayID(of: screen)
            guard let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let filter = SCContentFilter(display: display, excludingApplications: mine, exceptingWindows: keep)
            let cfg = SCStreamConfiguration()
            let scale = screen.backingScaleFactor
            cfg.width = Int(screen.frame.width * scale)
            cfg.height = Int(screen.frame.height * scale)
            cfg.showsCursor = Prefs.showCursor
            cfg.captureResolution = .best
            // 固定普通 8 位、和屏幕同色彩空间：XDR 屏默认可能给高动态范围格式，盖满全屏时
            // 窗口服务器每帧都要再转换一遍，镜像到外接屏时外接屏明显跟不上
            cfg.pixelFormat = kCVPixelFormatType_32BGRA
            cfg.colorSpaceName = screen.colorSpace?.cgColorSpace?.name ?? CGColorSpace.sRGB
            if #available(macOS 15.0, *) { cfg.captureDynamicRange = .SDR }
            let img = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg)
            PerfMonitor.log("截图格式：\(img.width)x\(img.height) \(img.bitsPerComponent)位/通道 \(img.bitsPerPixel)位/像素 色彩 \(img.colorSpace?.name.map { $0 as String } ?? "无") 浮点 \(img.bitmapInfo.contains(.floatComponents))")
            shots.append(ScreenShot(screen: screen, displayID: id, image: img))
        }
        return shots
    }

    /// 屏幕上所有普通窗口的位置（Cocoa 全局坐标），从前到后排列
    /// pins：贴图的窗口号，虽然是本软件的窗口、层级也高，但也当普通窗口给鼠标选中
    static func windowRects(pins: Set<Int> = []) -> [NSRect] {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return [] }
        let h0 = NSScreen.screens.first?.frame.maxY ?? 0
        let me = getpid()
        // 保留普通窗口、浮动面板和模态窗口，排除菜单栏、程序坞、光标等系统浮层。
        let appLayers = Int(CGWindowLevelForKey(.normalWindow))...Int(CGWindowLevelForKey(.modalPanelWindow))
        var out: [NSRect] = []
        for w in list {
            let isPin = (w[kCGWindowNumber as String] as? Int).map { pins.contains($0) } ?? false
            guard let pid = w[kCGWindowOwnerPID as String] as? Int32,
                  let layer = w[kCGWindowLayer as String] as? Int,
                  isPin || (pid != me && appLayers.contains(layer)),
                  let alpha = w[kCGWindowAlpha as String] as? Double, alpha > 0.01,
                  let bd = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: bd),
                  r.width > 40, r.height > 20 else { continue }
            out.append(NSRect(x: r.minX, y: h0 - r.maxY, width: r.width, height: r.height))
        }
        return out
    }
}

enum Permission {
    /// 检查屏幕录制权限，没有就引导用户去打开
    static func ensureScreenCapture() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        CGRequestScreenCaptureAccess()
        let a = NSAlert()
        a.messageText = L("需要「屏幕录制」权限")
        a.informativeText = L("100shot（百截）需要屏幕录制权限才能截图。\n请在「系统设置 → 隐私与安全性 → 屏幕与系统录音」里打开「100shot」，然后重新截图（有时需要重启100shot）。")
        a.addButton(withTitle: L("打开系统设置"))
        a.addButton(withTitle: L("稍后"))
        NSApp.activate(ignoringOtherApps: true)
        if a.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
        return false
    }

    static var accessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }
}

/// 截图结果的输出：复制、保存
enum Output {
    static func nsImage(_ cg: CGImage, scale: CGFloat) -> NSImage {
        NSImage(cgImage: cg, size: NSSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale))
    }

    /// 按设置里的导出格式编码
    static func encoded(_ cg: CGImage) -> Data? { ExportFormat.current.encode(cg) }

    static func png(_ cg: CGImage) -> Data? {
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }

    static func copy(_ cg: CGImage, scale: CGFloat) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let img = nsImage(cg, scale: scale)
        pb.writeObjects([img])
        if let data = png(cg) { pb.setData(data, forType: .png) }
    }

    static func copyText(_ s: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(s, forType: .string)
    }

    static func fileName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "100shot \(f.string(from: Date())).\(ExportFormat.current.ext)"
    }

    @discardableResult
    static func save(_ cg: CGImage) -> URL? {
        guard let data = encoded(cg) else { return nil }
        let ext = "." + ExportFormat.current.ext
        var url = Prefs.saveDir.appendingPathComponent(fileName())
        var i = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = Prefs.saveDir.appendingPathComponent(fileName().replacingOccurrences(of: ext, with: " (\(i))" + ext))
            i += 1
        }
        do {
            try data.write(to: url)
            return url
        } catch {
            Toast.show(LF("保存失败：%@", error.localizedDescription))
            return nil
        }
    }

    /// 弹出「另存为」窗口
    static func saveAs(_ cg: CGImage) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName()
        panel.allowedContentTypes = [ExportFormat.current.utType]
        panel.directoryURL = Prefs.saveDir
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url, let data = encoded(cg) {
            try? data.write(to: url)
            Toast.show(LF("已保存：%@", url.lastPathComponent))
        }
    }
}

/// 屏幕底部的小提示
enum Toast {
    private static var window: NSWindow?
    private static var hideWork: DispatchWorkItem?

    static func show(_ text: String, seconds: Double = 1.8) {
        hideWork?.cancel()
        window?.orderOut(nil)
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 14, weight: .medium)
        label.textColor = .white
        label.sizeToFit()
        let pad: CGFloat = 16
        let size = NSSize(width: label.frame.width + pad * 2, height: label.frame.height + 18)
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main!
        let origin = NSPoint(x: screen.frame.midX - size.width / 2, y: screen.frame.minY + 120)
        let w = NSWindow(contentRect: NSRect(origin: origin, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.level = .popUpMenu
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let bg = NSView(frame: NSRect(origin: .zero, size: size))
        bg.wantsLayer = true
        bg.layer?.backgroundColor = NSColor(white: 0.1, alpha: 0.88).cgColor
        bg.layer?.cornerRadius = size.height / 2
        label.frame.origin = NSPoint(x: pad, y: 9)
        bg.addSubview(label)
        w.contentView = bg
        w.orderFrontRegardless()
        window = w
        let work = DispatchWorkItem { window?.orderOut(nil); window = nil }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}

import Cocoa
import Vision

/// 识别文字（系统自带 Vision，离线、免费）
final class OCRWindow: NSWindow, NSWindowDelegate {
    private static var open: [OCRWindow] = []
    private let textView = NSTextView()
    private let status = NSTextField(labelWithString: L("识别中…"))

    static func recognize(_ img: CGImage) {
        let w = OCRWindow(img)
        open.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.run(img)
    }

    private init(_ img: CGImage) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 760, height: 460), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        title = L("识别文字")
        isReleasedWhenClosed = false
        delegate = self
        center()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 460))

        // 左边原图，右边文字
        let iv = NSImageView(frame: NSRect(x: 12, y: 50, width: 300, height: 398))
        iv.image = NSImage(cgImage: img, size: .zero)
        iv.imageScaling = .scaleProportionallyDown
        iv.autoresizingMask = [.height]
        iv.wantsLayer = true
        iv.layer?.backgroundColor = NSColor(white: 0.5, alpha: 0.1).cgColor
        root.addSubview(iv)

        let scroll = NSScrollView(frame: NSRect(x: 322, y: 50, width: 426, height: 398))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        textView.frame = scroll.bounds
        textView.autoresizingMask = [.width]
        textView.font = .systemFont(ofSize: 14)
        textView.isRichText = false
        textView.textContainerInset = NSSize(width: 6, height: 8)
        scroll.documentView = textView
        root.addSubview(scroll)

        let copy = NSButton(title: L("复制全部"), target: self, action: #selector(copyAll))
        copy.bezelStyle = .rounded
        copy.keyEquivalent = "\r"
        copy.sizeToFit()
        copy.frame.origin = NSPoint(x: 760 - copy.frame.width - 12, y: 10)
        copy.autoresizingMask = [.minXMargin]
        root.addSubview(copy)

        let merge = NSButton(title: L("合并成一段"), target: self, action: #selector(mergeLines))
        merge.bezelStyle = .rounded
        merge.sizeToFit()
        merge.frame.origin = NSPoint(x: copy.frame.minX - merge.frame.width - 6, y: 10)
        merge.autoresizingMask = [.minXMargin]
        root.addSubview(merge)

        status.frame = NSRect(x: 14, y: 16, width: 300, height: 18)
        status.textColor = .secondaryLabelColor
        root.addSubview(status)
        contentView = root
    }

    private func run(_ img: CGImage) {
        let req = VNRecognizeTextRequest { [weak self] req, err in
            let lines = (req.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
            DispatchQueue.main.async {
                guard let self else { return }
                if let err {
                    self.status.stringValue = LF("识别失败：%@", err.localizedDescription)
                    return
                }
                let text = lines.joined(separator: "\n")
                self.textView.string = text
                if text.isEmpty {
                    self.status.stringValue = L("没有识别到文字")
                } else {
                    Output.copyText(text)
                    self.status.stringValue = LF("共 %@ 行，已自动复制", "\(lines.count)")
                }
            }
        }
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR"]
        DispatchQueue.global(qos: .userInitiated).async {
            try? VNImageRequestHandler(cgImage: img).perform([req])
        }
    }

    @objc private func copyAll() {
        Output.copyText(textView.string)
        Toast.show(L("已复制文字"))
    }

    @objc private func mergeLines() {
        // 中文直接连起来，英文之间补空格
        let lines = textView.string.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var out = ""
        for l in lines {
            if let last = out.last, let first = l.first, last.isASCII && last.isLetter && first.isASCII && first.isLetter {
                out += " "
            }
            out += l
        }
        textView.string = out
    }

    func windowWillClose(_ notification: Notification) {
        OCRWindow.open.removeAll { $0 === self }
    }
}

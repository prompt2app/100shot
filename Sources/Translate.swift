import Cocoa
import SwiftUI
import Vision
import NaturalLanguage
#if canImport(Translation)
import Translation
#endif

/// 截图翻译：系统自带识别文字（Vision）+ 系统翻译（Translation，macOS 15 起，离线免费，不用 Key）
final class TranslateWindow: NSWindow, NSWindowDelegate {
    private static var open: [TranslateWindow] = []
    static let targets: [(String, String)] = [("中文", "zh-Hans"), ("英文", "en"), ("日文", "ja"), ("韩文", "ko"), ("繁体中文", "zh-Hant"), ("法文", "fr"), ("德文", "de"), ("西班牙文", "es"), ("俄文", "ru")]

    private let sourceView = NSTextView()
    private let resultView = NSTextView()
    private let status = NSTextField(labelWithString: L("识别中…"))
    private let targetPop = NSPopUpButton(frame: .zero, pullsDown: false)
    private var bridge: AnyObject?   // TranslateBridge（macOS 15+）

    static func translate(_ img: CGImage) {
        let w = TranslateWindow()
        open.append(w)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.recognize(img)
    }

    private init() {
        let W: CGFloat = 820, H: CGFloat = 480
        super.init(contentRect: NSRect(x: 0, y: 0, width: W, height: H), styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        title = L("截图翻译")
        isReleasedWhenClosed = false
        delegate = self
        minSize = NSSize(width: 560, height: 320)
        center()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: W, height: H))

        // 顶部：翻译成 [语言]
        let l = NSTextField(labelWithString: L("翻译成"))
        l.font = .systemFont(ofSize: 13)
        l.frame = NSRect(x: 14, y: H - 36, width: 48, height: 18)
        l.autoresizingMask = [.minYMargin]
        root.addSubview(l)
        for (name, _) in TranslateWindow.targets { targetPop.addItem(withTitle: L(name)) }
        targetPop.frame = NSRect(x: 64, y: H - 40, width: 120, height: 26)
        targetPop.target = self
        targetPop.action = #selector(targetChanged)
        targetPop.autoresizingMask = [.minYMargin]
        root.addSubview(targetPop)
        status.frame = NSRect(x: 196, y: H - 35, width: W - 210, height: 16)
        status.font = .systemFont(ofSize: 12)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.autoresizingMask = [.width, .minYMargin]
        root.addSubview(status)

        // 中间：左原文（可改，改完点「重新翻译」），右译文
        let half = (W - 38) / 2
        for (i, (tv, label)) in [(sourceView, L("原文（可修改）")), (resultView, L("译文"))].enumerated() {
            let x = 14 + CGFloat(i) * (half + 10)
            let cap = NSTextField(labelWithString: label)
            cap.font = .systemFont(ofSize: 11, weight: .semibold)
            cap.textColor = .secondaryLabelColor
            cap.frame = NSRect(x: x, y: H - 64, width: half, height: 14)
            cap.autoresizingMask = i == 0 ? [.minYMargin, .width] : [.minYMargin, .minXMargin, .width]
            root.addSubview(cap)
            let scroll = NSScrollView(frame: NSRect(x: x, y: 52, width: half, height: H - 72 - 52))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            scroll.autoresizingMask = i == 0 ? [.width, .height, .maxXMargin] : [.width, .height, .minXMargin]
            tv.frame = scroll.bounds
            tv.autoresizingMask = [.width]
            tv.font = .systemFont(ofSize: 14)
            tv.isRichText = false
            tv.textContainerInset = NSSize(width: 6, height: 8)
            scroll.documentView = tv
            root.addSubview(scroll)
        }

        // 底部按钮
        let copy = NSButton(title: L("复制译文"), target: self, action: #selector(copyResult))
        copy.bezelStyle = .rounded
        copy.keyEquivalent = "\r"
        copy.sizeToFit()
        copy.frame.origin = NSPoint(x: W - copy.frame.width - 12, y: 12)
        copy.autoresizingMask = [.minXMargin]
        root.addSubview(copy)
        let again = NSButton(title: L("重新翻译"), target: self, action: #selector(retranslate))
        again.bezelStyle = .rounded
        again.sizeToFit()
        again.frame.origin = NSPoint(x: copy.frame.minX - again.frame.width - 6, y: 12)
        again.autoresizingMask = [.minXMargin]
        root.addSubview(again)
        let copySrc = NSButton(title: L("复制原文"), target: self, action: #selector(copySource))
        copySrc.bezelStyle = .rounded
        copySrc.sizeToFit()
        copySrc.frame.origin = NSPoint(x: 12, y: 12)
        root.addSubview(copySrc)

        contentView = root

        #if canImport(Translation)
        if #available(macOS 15.0, *) {
            let b = TranslateBridge()
            b.onResult = { [weak self] text, err in self?.finished(text, err) }
            let host = NSHostingView(rootView: TranslateHostView(bridge: b))
            host.frame = NSRect(x: 0, y: 0, width: 1, height: 1)
            root.addSubview(host)
            bridge = b
        }
        #endif
    }

    private func recognize(_ img: CGImage) {
        let req = VNRecognizeTextRequest { [weak self] req, err in
            let lines = (req.results as? [VNRecognizedTextObservation] ?? []).compactMap { $0.topCandidates(1).first?.string }
            DispatchQueue.main.async {
                guard let self else { return }
                if let err { self.status.stringValue = LF("识别失败：%@", err.localizedDescription); return }
                let text = lines.joined(separator: "\n")
                self.sourceView.string = text
                if text.isEmpty { self.status.stringValue = L("没有识别到文字"); return }
                // 原文以中文为主就译成英文，否则译成中文
                let target = TranslateWindow.mostlyChinese(text) ? "en" : "zh-Hans"
                self.targetPop.selectItem(at: TranslateWindow.targets.firstIndex { $0.1 == target } ?? 0)
                self.startTranslate()
            }
        }
        req.recognitionLevel = .accurate
        req.usesLanguageCorrection = true
        req.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US", "ja-JP", "ko-KR", "fr-FR", "de-DE", "es-ES", "ru-RU"]
        DispatchQueue.global(qos: .userInitiated).async {
            try? VNImageRequestHandler(cgImage: img).perform([req])
        }
    }

    static func mostlyTraditional(_ s: String) -> Bool {
        let trad = "這個們來說為與時會對還沒麼樣當經過們國們學發開關門長實點從邊見體頭機現語讓於應氣電話車書買賣"
        let simp = "这个们来说为与时会对还没么样当经过们国们学发开关门长实点从边见体头机现语让于应气电话车书买卖"
        var t = 0, sm = 0
        for ch in s { if trad.contains(ch) { t += 1 } else if simp.contains(ch) { sm += 1 } }
        return t > sm
    }

    static func mostlyChinese(_ s: String) -> Bool {
        var han = 0, letters = 0
        for u in s.unicodeScalars {
            if (0x4E00...0x9FFF).contains(u.value) { han += 1 } else if u.properties.isAlphabetic { letters += 1 }
        }
        return han > 0 && han * 2 >= letters
    }

    private func startTranslate() {
        let text = sourceView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { status.stringValue = L("没有要翻译的文字"); return }
        let target = TranslateWindow.targets[max(0, targetPop.indexOfSelectedItem)].1
        #if canImport(Translation)
        if #available(macOS 15.0, *), let b = bridge as? TranslateBridge {
            status.stringValue = L("翻译中…（第一次用某种语言，系统可能会提示下载语言包）")
            // 自己判断原文语言（不让系统猜，系统猜时要弹窗问，批量翻译会直接被取消）
            let rec = NLLanguageRecognizer()
            rec.processString(text)
            var src = rec.dominantLanguage?.rawValue ?? "en"
            if src == "zh-Hans" || src == "zh-Hant" || src.hasPrefix("zh") { src = TranslateWindow.mostlyTraditional(text) ? "zh-Hant" : "zh-Hans" }
            if src == target || (src.hasPrefix("zh") && target.hasPrefix("zh") && src == target) {
                status.stringValue = LF("原文已经是%@了，换个目标语言试试", targetPop.titleOfSelectedItem ?? "")
                return
            }
            b.start(lines: text.components(separatedBy: "\n"), source: src, target: target)
            return
        }
        #endif
        status.stringValue = L("系统翻译需要 macOS 15 或更新的系统")
    }

    private func finished(_ text: String?, _ err: Error?) {
        if let text {
            resultView.string = text
            status.stringValue = L("翻译完成（系统自带翻译，离线进行）")
        } else {
            status.stringValue = LF("翻译失败：%@", err?.localizedDescription ?? L("未知原因"))
        }
    }

    @objc private func targetChanged() { startTranslate() }
    @objc private func retranslate() { startTranslate() }
    @objc private func copyResult() {
        guard !resultView.string.isEmpty else { return }
        Output.copyText(resultView.string)
        Toast.show(L("已复制译文"))
    }
    @objc private func copySource() {
        guard !sourceView.string.isEmpty else { return }
        Output.copyText(sourceView.string)
        Toast.show(L("已复制原文"))
    }

    func windowWillClose(_ notification: Notification) {
        TranslateWindow.open.removeAll { $0 === self }
    }
}

#if canImport(Translation)
/// 系统翻译只能通过 SwiftUI 的 translationTask 拿到会话，这里用一个看不见的小视图接过来
@available(macOS 15.0, *)
final class TranslateBridge: ObservableObject {
    @Published var config: TranslationSession.Configuration?
    var lines: [String] = []
    var onResult: ((String?, Error?) -> Void)?

    func start(lines: [String], source: String, target: String) {
        self.lines = lines
        let src = Locale.Language(identifier: source), lang = Locale.Language(identifier: target)
        if config?.target == lang && config?.source == src { config?.invalidate() }
        else { config = TranslationSession.Configuration(source: src, target: lang) }
    }
}

@available(macOS 15.0, *)
struct TranslateHostView: View {
    @ObservedObject var bridge: TranslateBridge
    var body: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .translationTask(bridge.config) { session in
                let lines = bridge.lines
                do {
                    // 语言包没下载时，这一步会弹出系统的下载提示
                    try await session.prepareTranslation()
                    // 下载框里没点下载就关掉（Done / Esc）：语言包还是没有，这时再调翻译系统会又弹一次框、闪一下就失败，直接停下
                    if let c = bridge.config, let src = c.source, let tgt = c.target,
                       await LanguageAvailability().status(from: src, to: tgt) != .installed {
                        await MainActor.run { bridge.onResult?(nil, NSError(domain: "100shot", code: 1, userInfo: [NSLocalizedDescriptionKey: L("语言包还没下载，点「重新翻译」再下载")])) }
                        return
                    }
                    // 一行一行译，保持原来的分行；空行原样留着
                    let reqs = lines.enumerated().compactMap { i, l in
                        l.trimmingCharacters(in: .whitespaces).isEmpty ? nil : TranslationSession.Request(sourceText: l, clientIdentifier: "\(i)")
                    }
                    let res = try await session.translations(from: reqs)
                    var out = lines.map { $0.trimmingCharacters(in: .whitespaces).isEmpty ? $0 : "" }
                    for r in res { if let id = r.clientIdentifier, let i = Int(id) { out[i] = r.targetText } }
                    let text = out.joined(separator: "\n")
                    await MainActor.run { bridge.onResult?(text, nil) }
                } catch {
                    await MainActor.run { bridge.onResult?(nil, error) }
                }
            }
    }
}
#endif

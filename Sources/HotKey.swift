import Carbon
import Cocoa

/// 全局快捷键（Carbon RegisterEventHotKey，不需要辅助功能权限）
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var installed = false
    private var nextID: UInt32 = 1

    /// 返回快捷键编号；nil 表示被别的软件占用
    @discardableResult
    func register(keyCode: Int, modifiers: Int, _ handler: @escaping () -> Void) -> UInt32? {
        install()
        let id = nextID
        nextID += 1
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x3130_3073), id: id) // '100s'
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), hkID, GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else { return nil }
        handlers[id] = handler
        refs[id] = ref
        return id
    }

    func unregister(_ id: UInt32) {
        if let r = refs[id] { UnregisterEventHotKey(r) }
        refs[id] = nil
        handlers[id] = nil
    }

    func unregisterAll() {
        for (_, r) in refs { UnregisterEventHotKey(r) }
        refs.removeAll()
        handlers.removeAll()
    }

    private func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hk = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            let id = hk.id
            DispatchQueue.main.async { HotKeyCenter.shared.handlers[id]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

/// 快捷键定义：默认值 + 用户在设置里改过的值
struct HotKeyDef {
    let id: String
    let title: String
    let defaultKeyCode: Int
    let defaultModifiers: Int
    let defaultDisplay: String

    var keyCode: Int { Prefs.hotKey(id)?.keyCode ?? defaultKeyCode }
    var modifiers: Int { Prefs.hotKey(id)?.modifiers ?? defaultModifiers }
    var display: String { Prefs.hotKey(id)?.display ?? defaultDisplay }
    var disabled: Bool { keyCode < 0 }
}

enum HotKeys {
    static let capture = HotKeyDef(id: "capture", title: L("截图"), defaultKeyCode: kVK_ANSI_A, defaultModifiers: optionKey, defaultDisplay: "⌥A")
    static let lastRegion = HotKeyDef(id: "last", title: L("截图上次区域"), defaultKeyCode: kVK_ANSI_X, defaultModifiers: optionKey, defaultDisplay: "⌥X")
    static let fixedSize = HotKeyDef(id: "fixed", title: L("预设尺寸截图"), defaultKeyCode: kVK_ANSI_G, defaultModifiers: optionKey, defaultDisplay: "⌥G")
    static let window = HotKeyDef(id: "window", title: L("截图光标下的窗口"), defaultKeyCode: kVK_ANSI_Z, defaultModifiers: optionKey, defaultDisplay: "⌥Z")
    static let delayed = HotKeyDef(id: "delay", title: L("延时截图"), defaultKeyCode: kVK_ANSI_D, defaultModifiers: optionKey, defaultDisplay: "⌥D")
    static let shell = HotKeyDef(id: "shell", title: L("带壳截图"), defaultKeyCode: kVK_ANSI_R, defaultModifiers: optionKey, defaultDisplay: "⌥R")
    static let longShot = HotKeyDef(id: "long", title: L("长截图"), defaultKeyCode: kVK_ANSI_L, defaultModifiers: optionKey, defaultDisplay: "⌥L")
    static let ocr = HotKeyDef(id: "ocr", title: L("截图识别文字"), defaultKeyCode: kVK_ANSI_O, defaultModifiers: optionKey, defaultDisplay: "⌥O")
    static let translate = HotKeyDef(id: "translate", title: L("截图翻译"), defaultKeyCode: kVK_ANSI_T, defaultModifiers: optionKey, defaultDisplay: "⌥T")
    static let record = HotKeyDef(id: "record", title: L("录屏"), defaultKeyCode: kVK_ANSI_V, defaultModifiers: optionKey, defaultDisplay: "⌥V")
    static let board = HotKeyDef(id: "board", title: L("屏幕画板"), defaultKeyCode: kVK_ANSI_B, defaultModifiers: optionKey, defaultDisplay: "⌥B")
    static let all = [capture, lastRegion, fixedSize, window, delayed, shell, longShot, record, ocr, translate, board]

    /// NSEvent 修饰键 → Carbon 修饰键
    static func carbonModifiers(_ f: NSEvent.ModifierFlags) -> Int {
        var m = 0
        if f.contains(.command) { m |= cmdKey }
        if f.contains(.option) { m |= optionKey }
        if f.contains(.control) { m |= controlKey }
        if f.contains(.shift) { m |= shiftKey }
        return m
    }

    static func symbols(_ f: NSEvent.ModifierFlags) -> String {
        var s = ""
        if f.contains(.control) { s += "⌃" }
        if f.contains(.option) { s += "⌥" }
        if f.contains(.shift) { s += "⇧" }
        if f.contains(.command) { s += "⌘" }
        return s
    }

    static let changed = Notification.Name("100shot.hotkeysChanged")
}

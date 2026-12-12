import Foundation

/// 界面语言：简体中文（源码里直接写中文）、English、日本語。
/// 源码里用 L("中文") 和 LF("中文 %@", 参数)，翻译表在 L10nTable.swift（由 scripts/gen-l10n.py 从 i18n/*.tsv 生成）。
enum AppLanguage: String, CaseIterable {
    case system, zh, en, ja

    var title: String {
        switch self {
        case .system: return L("跟随系统")
        case .zh: return "简体中文"
        case .en: return "English"
        case .ja: return "日本語"
        }
    }

    /// 用户选的语言（设置里改，重启后生效）
    static var preference: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: "appLanguage") ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "appLanguage") }
    }

    /// 本次运行实际使用的语言（启动时定下来，不随设置立即变化）
    static let current: AppLanguage = {
        if preference != .system { return preference }
        for id in Locale.preferredLanguages {
            if id.hasPrefix("zh") { return .zh }
            if id.hasPrefix("ja") { return .ja }
            if id.hasPrefix("en") { return .en }
        }
        return .en
    }()
}

/// 翻译一句界面文字；找不到翻译时原样返回中文
func L(_ zh: String) -> String {
    switch AppLanguage.current {
    case .en: return L10nTable.en[zh] ?? zh
    case .ja: return L10nTable.ja[zh] ?? L10nTable.en[zh] ?? zh
    default: return zh
    }
}

/// 带参数的翻译：中文模板里用 %@（参数一律传字符串），译文可用 %1$@ %2$@ 调整顺序
func LF(_ zh: String, _ args: CVarArg...) -> String {
    String(format: L(zh), arguments: args)
}

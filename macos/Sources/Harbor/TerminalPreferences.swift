import AppKit

/// Shared startup/preview defaults. Reading preferences must not migrate or
/// overwrite an existing font choice or a legacy line-height value.
struct TerminalPreferences {
    static let defaultFont = "SF Mono"
    static let defaultSize: CGFloat = 13
    static let defaultLineHeight: CGFloat = 1.5
    let fontName: String
    let fontSize: CGFloat
    let lineHeight: CGFloat

    init(setting: (String) -> String?) {
        fontName = setting("font_family") ?? Self.defaultFont
        func positive(_ key: String, fallback: CGFloat) -> CGFloat {
            guard let raw = setting(key), let value = Double(raw), value.isFinite, value > 0 else { return fallback }
            return CGFloat(value)
        }
        fontSize = positive("font_size", fallback: Self.defaultSize)
        lineHeight = positive("line_height", fallback: Self.defaultLineHeight)
    }
}

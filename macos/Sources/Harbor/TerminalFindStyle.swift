import HarborKit

/// Final .term-line.hit/.hit-cur colors are shared by all four terminal themes.
/// These are an overlay on the real VT rows, not replacement SGR colors.
enum TerminalFindStyle {
    static let all = Theme.RGBA(0xf0a13a,0.16)
    static let current = Theme.RGBA(0xf0a13a,0.42)
    static let outline = Theme.RGBA(0xf0a13a,0.60)
}

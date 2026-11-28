import HarborKit

/// Final .term-line.hit/.hit-cur colors are shared by all four terminal themes.
/// These are an overlay on the real VT rows, not replacement SGR colors.
enum TerminalFindStyle {
    static let all = Theme.RGBA(0xf0a13a,0.16)
    static let current = Theme.RGBA(0xf0a13a,0.42)
    static let outline = Theme.RGBA(0xf0a13a,0.60)

    /// Composite CSS samples in sRGB before the window's display conversion.
    /// Translucent CG fills otherwise blend in the monitor's device space.
    static func composite(_ overlay:Theme.RGBA, over background:Theme.RGBA) -> Theme.RGBA {
        Theme.RGBA(r:overlay.r*overlay.a+background.r*(1-overlay.a),
                   g:overlay.g*overlay.a+background.g*(1-overlay.a),
                   b:overlay.b*overlay.a+background.b*(1-overlay.a))
    }
}

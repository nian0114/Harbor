import HarborKit

/// Presentation follows the authorized broadcast scope; it cannot change that
/// scope or enable input replication. Mix opaque colors in the CSS sRGB space.
struct WorkspacePaneAppearance {
    enum Membership { case none, target, excluded }
    let border: Theme.RGBA
    let inset: Theme.RGBA
    let header: Theme.RGBA
    let opacity: Double

    static func resolve(theme:TermTheme,accent:Theme.RGBA,focused:Bool,
                        membership:Membership,single:Bool,dragging:Bool = false) -> Self {
        let source = dragging && !single
        let target = !single && membership == .target
        let excluded = !single && membership == .excluded
        func mix(_ color:Theme.RGBA,amount:Double) -> Theme.RGBA {
            Theme.RGBA(r:color.r*amount+theme.border.r*(1-amount),
                       g:color.g*amount+theme.border.g*(1-amount),
                       b:color.b*amount+theme.border.b*(1-amount))
        }
        let border: Theme.RGBA
        if single { border = .init(0,0) }
        else if source { border = accent }
        else if excluded { border = theme.border }
        else if target { border = mix(theme.cursor,amount:0.75) }
        else if focused { border = mix(accent,amount:0.62) }
        else { border = theme.border }
        return Self(border:border,inset:theme.cursor.withAlpha(target ? 0.18 : 0),
                    header:target ? theme.cursor : focused ? theme.title : theme.muted,
                    opacity:excluded ? 0.88 : source ? 0.42 : 1)
    }
}

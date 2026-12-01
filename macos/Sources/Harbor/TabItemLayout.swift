import Foundation

/// One set of rectangles for the painted tab content and the close hit target.
/// The later SVG rules override the surrounding .t-close font-size: art is 13,
/// padded by two points per side, inside the tab's one-point border.
struct TabItemLayout {
    let icon, title: CGRect
    let dot, close: CGRect?
    let actions: [CGRect]
    static let horizontalInset: CGFloat = 13 // border1 + padding12
    static let iconSize: CGFloat = 14
    static let closeSize: CGFloat = 17
    static let gap: CGFloat = 7
    static func collapsedWidth(actions: Int) -> CGFloat {
        34 + (actions > 0 ? 4+CGFloat(actions)*26-2 : 0)
    }
    static func idealWidth(titleWidth: CGFloat, hasDot: Bool, closable: Bool, actions: Int = 0) -> CGFloat {
        ceil(horizontalInset*2+iconSize+gap+titleWidth
             + (hasDot ? 8+gap : 0)+(closable ? closeSize+gap : 0)
             + (actions > 0 ? CGFloat(actions)*26+2+gap : 0))
    }
    init(rect: CGRect, hasDot: Bool, closable: Bool, collapsed: Bool = false, actionsCount: Int = 0) {
        if collapsed {
            icon = CGRect(x: rect.minX+10, y: rect.midY-7, width: 14, height: 14)
            title = .zero; dot = nil; close = nil
            let start = icon.maxX+4
            actions = (0..<actionsCount).map { CGRect(x:start+CGFloat($0)*26,
                y:rect.midY-12,width:24,height:24) }
            return
        }
        icon = CGRect(x: rect.minX+Self.horizontalInset,y: rect.midY-7,width: 14,height: 14)
        var end = rect.maxX-Self.horizontalInset
        if closable {
            close = CGRect(x: end-Self.closeSize,y: rect.midY-Self.closeSize/2,width: Self.closeSize,height: Self.closeSize)
            end -= Self.closeSize+Self.gap
        } else { close = nil }
        if actionsCount > 0 {
            let width = CGFloat(actionsCount)*26-2
            actions = (0..<actionsCount).map { CGRect(x: end-width+CGFloat($0)*26, y: rect.midY-12, width: 24, height: 24) }
            end -= width+Self.gap+4
        } else { actions = [] }
        if hasDot {
            dot = CGRect(x: end-8,y: rect.midY-4,width: 8,height: 8)
            end -= 8+Self.gap
        } else { dot = nil }
        title = CGRect(x: icon.maxX+Self.gap,y: rect.midY-8,
                       width: max(0,end-icon.maxX-Self.gap),height: 17)
    }
}

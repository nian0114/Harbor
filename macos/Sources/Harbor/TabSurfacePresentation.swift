import AppKit
import QuartzCore

enum TabSurfacePresentation {
    static func show(_ card:NSView,previous:NSView?,in host:NSView,retaining views:[NSView]) {
        ViewEntrance.removePrevious(in:host)
        if let previous { ViewEntrance.cancel(in:previous) }
        // A detached CAMetalLayer can lose its presented drawable. Keep live
        // surfaces mounted and switch them at full opacity in one transaction.
        CATransaction.begin();CATransaction.setDisableActions(true)
        if previous !== card,previous?.superview === host { previous?.isHidden = true }
        if card.frame != host.bounds { card.frame = host.bounds }
        card.autoresizingMask = [.width,.height]
        if card.superview !== host { host.addSubview(card) }
        ViewEntrance.cancel(in:card)
        card.isHidden = false;card.layer?.opacity = 1
        for old in host.subviews where old !== card && !views.contains(where: { $0 === old }) {
            old.removeFromSuperview()
        }
        PageSwitchTrace.measure("SwitchLayout") { card.layoutSubtreeIfNeeded() }
        // TerminalView schedules its visible surface at the display cadence.
        // Drawing synchronously here can wait for a Metal drawable and stall
        // the same main-thread turn that starts the tab-strip transition.
        card.needsDisplay = true
        CATransaction.commit()
    }
}

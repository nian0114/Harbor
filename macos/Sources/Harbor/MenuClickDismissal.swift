import AppKit

/// A completed left click dismisses a custom menu. Native row buttons retain
/// ownership of valid releases; disabled rows and scrollbars remain inert.
final class MenuClickDismissal {
    private var armed = false
    private weak var pressedButton: NSButton?
    private var scrolling = false
    private weak var pressedToggle: NSButton?

    func shouldDismiss(_ event: NSEvent, in overlay: NSView, toggleAnchor: NSButton? = nil) -> Bool {
        guard let window = overlay.window else { return false }
        switch event.type {
        case .leftMouseDown:
            armed = true
            let hit = WindowOverlay.hit(in: window, at: event.locationInWindow)
            if let toggleAnchor,toggleAnchor.isEnabled,let hit,hit === toggleAnchor || hit.isDescendant(of:toggleAnchor) { pressedToggle = toggleAnchor }
            pressedButton = ancestor(NSButton.self, of: hit, within: overlay)
            scrolling = ancestor(NSScroller.self, of: hit, within: overlay) != nil
            return false
        case .leftMouseUp:
            guard armed else { return false }
            defer { armed = false; pressedButton = nil; pressedToggle = nil; scrolling = false }
            // Tall native menus keep their scrollbar interaction.
            guard !scrolling else { return false }
            let hit = WindowOverlay.hit(in: window, at: event.locationInWindow)
            if let pressedToggle,let hit,pressedToggle.isEnabled,hit === pressedToggle || hit.isDescendant(of:pressedToggle) { return false }
            let releasedButton = ancestor(NSButton.self, of: hit, within: overlay)
            // The same enabled button fires through AppKit; the same disabled
            // button does nothing. Every other completed click cancels.
            if let pressedButton, releasedButton === pressedButton { return false }
            return true
        default:
            return false
        }
    }

    private func ancestor<T: NSView>(_ type: T.Type, of hit: NSView?, within overlay: NSView) -> T? {
        guard let hit, hit === overlay || hit.isDescendant(of: overlay) else { return nil }
        var current: NSView? = hit
        while let view = current, view !== overlay {
            if let control = view as? T { return control }
            current = view.superview
        }
        return nil
    }
}

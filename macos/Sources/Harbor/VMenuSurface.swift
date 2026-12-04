import AppKit

/// Padding and separators belong to the popup, even when they have no action.
/// Do not forward their presses to a file table or terminal behind the menu.
class VMenuSurface: NSView {
    var dismissMenu: (() -> Void)?

    /// All context-menu implementations share one slot in the window. Run the
    /// owner's cleanup, including event monitors, rather than just hide its view.
    static func dismissExisting(in window: NSWindow) {
        for surface in window.contentView?.subviews.compactMap({ $0 as? VMenuSurface }) ?? [] {
            surface.dismissMenu?()
        }
    }

    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
}

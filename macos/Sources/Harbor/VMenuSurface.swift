import AppKit

/// Padding and separators belong to the popup, even when they have no action.
/// Do not forward their presses to a file table or terminal behind the menu.
class VMenuSurface: NSView {
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func rightMouseUp(with event: NSEvent) {}
}

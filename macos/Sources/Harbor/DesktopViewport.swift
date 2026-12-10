import AppKit

/// CSS media queries use the window viewport, not the width left after a
/// sidebar or scroll-view inset. Keep the same boundary across desktop pages.
enum DesktopViewport {
    static func width(of view: NSView) -> CGFloat {
        if let content = view.window?.contentView { return content.bounds.width }
        var root = view
        while let parent = root.superview { root = parent }
        return root.bounds.width
    }
    static func isCompact(_ view: NSView) -> Bool {
        let width = width(of: view)
        return width > 0 && width <= 900
    }
}

/// Update without rebuilding pages or replacing their focused controls.
final class ViewportContentView: NSView {
    var onViewportChange: (() -> Void)?
    var onVisibilityChange: (() -> Void)?
    override func viewDidHide() { super.viewDidHide(); onVisibilityChange?() }
    override func viewDidUnhide() { super.viewDidUnhide(); onVisibilityChange?() }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        onViewportChange?()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onViewportChange?(); onVisibilityChange?()
    }
    override func layout() {
        onViewportChange?()
        super.layout()
    }
}

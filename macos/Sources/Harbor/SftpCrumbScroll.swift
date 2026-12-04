import AppKit

/// Real paths may be longer than a narrow pane. Keep the navigation controls
/// visible and scroll path chips without imposing their width on the window.
final class SftpCrumbScroll: NSScrollView {
    private let stack: NSStackView
    private var lastSignature = ""
    private var lastViewport: CGFloat = -1
    init(stack: NSStackView) {
        self.stack = stack
        super.init(frame: .zero)
        drawsBackground = false
        hasHorizontalScroller = true; autohidesScrollers = true
        scrollerStyle = .overlay
        stack.translatesAutoresizingMaskIntoConstraints = true
        stack.autoresizingMask = []
        stack.frame = NSRect(x: 0, y: 0, width: stack.fittingSize.width, height: max(23,stack.fittingSize.height))
        documentView = stack
        setContentHuggingPriority(.init(1), for: .horizontal)
    }
    required init?(coder: NSCoder) { nil }
    // AppKit's initial preferred-style update can replace the explicitly
    // requested overlay with a17px legacy gutter, clipping this short row.
    override var scrollerStyle:NSScroller.Style {
        get { super.scrollerStyle }
        set { super.scrollerStyle = .overlay }
    }
    override var intrinsicContentSize: NSSize { NSSize(width: 1, height: max(23,stack.fittingSize.height)) }
    override func layout() {
        super.layout()
        let width = max(contentSize.width, stack.fittingSize.width)
        stack.frame = NSRect(x: 0, y: 0, width: width, height: contentSize.height)
        let signature = stack.arrangedSubviews.compactMap { $0.identifier?.rawValue }.joined(separator: "\n")
        if signature != lastSignature || contentSize.width != lastViewport {
            contentView.scroll(to: NSPoint(x: max(0, width - contentSize.width), y: 0))
            lastSignature = signature; lastViewport = contentSize.width
        }
        reflectScrolledClipView(contentView)
    }
}

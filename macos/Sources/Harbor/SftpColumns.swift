import AppKit

/// Constraints keep every page attached; preserve the pane's logical size
/// after AppKit aligns constrained descendants to backing pixels.
final class SftpPaneContainer: NSView {
    override func layout() {
        super.layout()
        for page in subviews where page.frame != bounds {
            page.frame = bounds
            page.needsLayout = true
        }
    }
}

/// Match the browser's two flex contents plus the first pane's 1pt border.
/// NSStackView rounds arranged widths to backing pixels, which can put the
/// whole rounding remainder on either content instead of on their shared edge.
final class SftpColumns: NSView {
    private let left: NSView, right: NSView
    private let singleRemote:Bool
    private let divider = NSView()

    init(left: NSView, right: NSView,singleRemote:Bool = false) {
        self.left = left; self.right = right; self.singleRemote = singleRemote
        super.init(frame: .zero)
        for pane in [left, right] {
            pane.translatesAutoresizingMaskIntoConstraints = false
            pane.autoresizingMask = []
            addSubview(pane)
        }
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.setAccessibilityIdentifier("sftp-divider")
        divider.wantsLayer = true; divider.layer?.hbBg = "line"
        addSubview(divider)
        if singleRemote {
            left.isHidden = true; divider.isHidden = true
            NSLayoutConstraint.activate([right.leadingAnchor.constraint(equalTo:leadingAnchor),right.trailingAnchor.constraint(equalTo:trailingAnchor),right.topAnchor.constraint(equalTo:topAnchor),right.bottomAnchor.constraint(equalTo:bottomAnchor)])
            return
        }
        NSLayoutConstraint.activate([
            left.leadingAnchor.constraint(equalTo: leadingAnchor),
            left.topAnchor.constraint(equalTo: topAnchor),
            left.bottomAnchor.constraint(equalTo: bottomAnchor),
            left.widthAnchor.constraint(equalTo: right.widthAnchor),
            divider.leadingAnchor.constraint(equalTo: left.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.bottomAnchor.constraint(equalTo: bottomAnchor),
            right.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            right.trailingAnchor.constraint(equalTo: trailingAnchor),
            right.topAnchor.constraint(equalTo: topAnchor),
            right.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { nil }
    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        needsLayout = true
    }
    override func layout() {
        super.layout()
        if singleRemote { left.frame = .zero; right.frame = bounds; return }
        // Keep the solver's equal-content constraints, but retain the fractional
        // edge after AppKit's automatic frame alignment to backing pixels.
        let width = max(0, (bounds.width - 1) / 2)
        left.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        divider.frame = NSRect(x: width, y: 0, width: 1, height: bounds.height)
        right.frame = NSRect(x: width + 1, y: 0, width: width, height: bounds.height)
    }
}

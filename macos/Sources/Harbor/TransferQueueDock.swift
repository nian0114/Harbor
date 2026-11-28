import AppKit
import HarborKit

/// Only the newest three completed/cancelled jobs consume queue space. Failed
/// jobs retain their retry action until explicitly cleared; logs are separate.
enum TransferQueueRetention {
    static func retained(_ jobs: [Xfer]) -> [Xfer] {
        let recent = Set(jobs.filter { $0.state == .done || $0.state == .cancel }
            .sorted { $0.finishedSequence < $1.finishedSequence }.suffix(3).map(\.id))
        return jobs.filter { $0.state == .run || $0.state == .fail || recent.contains($0.id) }
    }
}

final class TransferQueueRow: NSStackView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        (Theme.isDark ? Theme.rowLine : Theme.RGBA(0xeef1f4)).color.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }
}

/// A single scroll surface includes both header and rows, as #xferBar does.
/// Internal frames do not add a hidden dock's minimum size to the main window.
final class TransferQueueDock: NSView {
    let header = NSStackView(frame: NSRect(x: 0, y: 0, width: 1400, height: 41))
    let list = VFlippedStack()
    let scroll = NSScrollView()
    private let document = FlippedView()
    private let line = NSView()
    var headerHeight: CGFloat = 31
    var rowsHeight: CGFloat = 0
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.hbBgResolver = { (Theme.isDark ? Theme.subtle : Theme.RGBA(0xf6f8fa)).color.cgColor }
        setAccessibilityIdentifier("xfer-dock")
        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.setAccessibilityIdentifier("xfer-scroll")
        scroll.documentView = document
        header.orientation = .horizontal; header.spacing = 8
        header.edgeInsets = NSEdgeInsets(top: 7, left: 16, bottom: 7, right: 16)
        list.orientation = .vertical; list.spacing = 0; list.alignment = .leading
        document.addSubview(header); document.addSubview(list); addSubview(scroll)
        line.wantsLayer = true; line.layer?.hbBg = "line"; addSubview(line)
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        guard bounds.height > 0 else { return }
        line.frame = NSRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1)
        scroll.frame = NSRect(x: 0, y: 0, width: bounds.width, height: max(0, bounds.height - 1))
        scroll.layoutSubtreeIfNeeded()
        // The document height can reveal a legacy scroller and reduce the clip
        // width. Tile after publishing that height before sizing the rows.
        document.setFrameSize(NSSize(width: scroll.contentSize.width, height: headerHeight + rowsHeight))
        scroll.tile()
        let width = scroll.contentSize.width
        header.frame = NSRect(x: 0, y: 0, width: width, height: headerHeight)
        list.frame = NSRect(x: 0, y: headerHeight, width: width, height: rowsHeight)
        document.setFrameSize(NSSize(width: width, height: headerHeight + rowsHeight))
    }
}

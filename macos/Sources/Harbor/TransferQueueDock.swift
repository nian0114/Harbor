import AppKit
import HarborKit

/// Keep the native target/action and task tag while drawing the canonical
/// cancel glyph. The same control becomes a text retry action after failure.
final class TransferActionButton: NSButton, TactileTarget {
    var tactileStyle: TactileStyle { .icon }
    private(set) var isRetry = false
    private var hovering = false
    private lazy var colors = ControlColorMotion(in:self)
    override var isEnabled: Bool {
        didSet { if !isEnabled { hovering = false }; restyle(animated:false) }
    }
    init(target:AnyObject?,action:Selector) {
        super.init(frame:.zero)
        self.target = target;self.action = action;title = ""
        isBordered = false;bezelStyle = .regularSquare;focusRingType = .exterior
        font = .systemFont(ofSize:12.5);wantsLayer = true
        setAccessibilityLabel(L("取消传输"));toolTip = L("取消传输")
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false);return NSColor.clear.cgColor }
        addTrackingArea(NSTrackingArea(rect:.zero,options:[.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner:self,userInfo:nil))
        restyle(animated:false)
    }
    required init?(coder:NSCoder) { nil }
    func showRetry() {
        isRetry = true;title = L("重试");setAccessibilityLabel(L("重试"));toolTip = L("重试")
        needsDisplay = true
    }
    override func mouseEntered(with event:NSEvent) {
        guard isEnabled else { return }
        hovering = true; restyle(animated:true)
    }
    override func mouseExited(with event:NSEvent) { hovering = false;restyle(animated:true) }
    override func viewDidHide() {
        super.viewDidHide(); hovering = false; restyle(animated:false)
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { hovering = false; restyle(animated:false) }
    }
    private func restyle(animated:Bool) {
        colors.set([hovering && isEnabled ? Theme.btn.color : .clear,
                    Theme.dyn(hovering && isEnabled ? "text" : "text3").withAlphaComponent(isEnabled ? 1 : 0.45)],animated:animated)
    }
    override func draw(_ dirtyRect:NSRect) {
        let palette = colors.colors;guard palette.count == 2 else { return }
        palette[0].setFill();NSBezierPath(roundedRect:bounds,xRadius:7,yRadius:7).fill()
        if isRetry {
            let attributes: [NSAttributedString.Key:Any] = [.font:font!,.foregroundColor:palette[1]]
            let size = (title as NSString).size(withAttributes:attributes)
            (title as NSString).draw(at:NSPoint(x:bounds.midX-size.width/2,y:bounds.midY-size.height/2),withAttributes:attributes)
        } else {
            hbIcon("x",size:13,tint:palette[1]).draw(in:NSRect(x:bounds.midX-6.5,y:bounds.midY-6.5,width:13,height:13))
        }
    }
}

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
        Theme.rowLine.color.setFill()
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
        layer?.hbBg = "subtle"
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

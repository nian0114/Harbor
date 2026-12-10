import AppKit
import CoreText
import HarborKit

/// Keep the native target/action and task tag while drawing the canonical
/// cancel glyph. The same control becomes a text retry action after failure.
final class TransferActionButton: FocusVisibleButton, TactileTarget {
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
    func showResume(_ value:Bool) {
        isRetry=value;title=value ? L("继续") : ""
        setAccessibilityLabel(value ? L("继续传输") : L("取消传输"))
        toolTip=value ? L("校验已传内容并继续") : L("取消传输并清理本任务的未完成文件")
        needsDisplay=true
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
        return jobs.filter { $0.state == .run || $0.state == .fail || $0.state == .paused || recent.contains($0.id) }
    }
}

/// Queue text has one natural line box shared by drawing and row sizing.
/// Updating progress/status must keep the existing field and its AX identity.
final class TransferQueueLabel: VWrappingLabel {
    enum Role { case name, direction, stats }
    private let role: Role
    private var updating = false
    private static let nameFont: NSFont = {
        let base = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .semibold)
        let descriptor = base.fontDescriptor.addingAttributes([
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String):
                [NSNumber(value: 0x77676874): 600]])
        return NSFont(descriptor: descriptor, size: 12.5) ?? base
    }()
    override var stringValue: String {
        get { super.stringValue }
        set {
            guard newValue != super.stringValue else { return }
            super.stringValue=newValue;refresh()
        }
    }
    init(_ value: String, role: Role) {
        self.role = role
        super.init(frame: .zero)
        isEditable = false; isSelectable = false; isBordered = false; drawsBackground = false
        maximumNumberOfLines = 1; lineBreakMode = .byTruncatingTail
        usesGrayscaleText = true
        alignment = role == .stats ? .right : .left
        stringValue = value; refresh()
    }
    required init?(coder: NSCoder) { nil }
    private func refreshInheritedForeground() {
        if role == .name, hbText == "inherit" { textColor = Theme.inheritedTextColor(in: self) }
    }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview(); refreshInheritedForeground()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow(); refreshInheritedForeground()
    }
    private func refresh() {
        guard !updating else { return }
        updating = true
        let size: CGFloat = role == .direction ? 12 : 12.5
        let base = role == .name ? Self.nameFont : role == .stats
            ? NSFont.monospacedSystemFont(ofSize: size, weight: .regular) : NSFont.systemFont(ofSize: size)
        font = base
        let fallback = role == .name ? "PingFangSC-Semibold" : "PingFangSC-Regular"
        let text = NSMutableAttributedString(attributedString: vSystemText(stringValue, font: base,
            fallbackFont: NSFont(name: fallback, size: size) ?? base, breakMode: .byTruncatingTail))
        if text.length > 0, let original = text.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
            as? NSParagraphStyle, let paragraph = original.mutableCopy() as? NSMutableParagraphStyle {
            paragraph.alignment = alignment
            text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        }
        attributedStringValue = text
        invalidateIntrinsicContentSize(); needsDisplay = true
        updating = false
    }
    var naturalTextHeight: CGFloat {
        guard attributedStringValue.length > 0 else { return 0 }
        return (attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
            as? NSParagraphStyle)?.minimumLineHeight ?? 0
    }
}

final class TransferQueueRow: NSStackView {
    override var isFlipped: Bool { true }
    var naturalHeight: CGFloat {
        let content = arrangedSubviews.filter { !$0.isHidden }.map { view -> CGFloat in
            if let label = view as? TransferQueueLabel { return label.naturalTextHeight }
            // The actual cancel/retry target remains 23pt; icons are 13pt.
            return view is NSButton ? 23 : 13
        }.max() ?? 13
        return content + edgeInsets.top + edgeInsets.bottom
    }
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

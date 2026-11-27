import AppKit
import CHarbor
import HarborKit

private final class SidebarDocument: NSView { override var isFlipped: Bool { true } }

/// The account chip stays reachable; only navigation scrolls in a short window.
final class SidebarView: NSView {
    var onSelect: ((Int) -> Void)?
    private var items: [SideItem] = []
    private var orderedItems: [SideItem] = []
    private let navigation = NSScrollView()
    private let document = SidebarDocument()
    private let edge = NSView(), separator = NSView()
    let account = SidebarAccountChip()
    private var accountObserver: NSObjectProtocol?
    var compact = false {
        didSet {
            guard oldValue != compact else { return }
            items.forEach { $0.compact = compact }; account.compact = compact
            needsLayout = true
        }
    }
    init() {
        super.init(frame: .zero)
        wantsLayer = true; layer?.hbBg = "sidebar"
        edge.wantsLayer = true; edge.layer?.hbBg = "line"
        separator.wantsLayer = true; separator.layer?.hbBg = "line"
        separator.setAccessibilityIdentifier("sidebar-separator")
        navigation.drawsBackground = false; navigation.borderType = .noBorder
        navigation.hasVerticalScroller = true; navigation.autohidesScrollers = true
        navigation.scrollerStyle = .overlay; navigation.documentView = document
        navigation.setAccessibilityIdentifier("sidebar-navigation")
        [edge,separator,navigation,account].forEach { addSubview($0) }
        let order = kSections.indices.sorted { a,b in
            func rank(_ index: Int) -> Int { kSections[index].id == "sessions" ? 1 : index == 0 ? 0 : index+1 }
            return rank(a)<rank(b)
        }
        var routed: [Int:SideItem] = [:]
        for index in order {
            let section = kSections[index]
            let row = SideItem(index: index,icon: section.icon,title: section.title)
            row.onTap = { [weak self] index in self?.select(index); self?.onSelect?(index) }
            routed[index] = row; orderedItems.append(row); document.addSubview(row)
        }
        items = kSections.indices.compactMap { routed[$0] }
        account.target = self; account.action = #selector(accountTap)
        accountObserver = NotificationCenter.default.addObserver(forName: .hbSyncChanged,object: nil,queue: .main) {
            [weak self] _ in self?.refreshAccount()
        }
        refreshAccount(); select(0)
    }
    required init?(coder: NSCoder) { nil }
    deinit { if let accountObserver { NotificationCenter.default.removeObserver(accountObserver) } }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); needsLayout = true }
    override func layout() {
        super.layout()
        let width = max(0,bounds.width-21)
        edge.frame = NSRect(x: bounds.maxX-1,y: 0,width: 1,height: bounds.height)
        account.frame = NSRect(x: 10,y: 14,width: width,height: account.intrinsicContentSize.height)
        separator.frame = NSRect(x: 16,y: account.frame.maxY+10,width: max(0,bounds.width-33),height: 1)
        let bottom = separator.frame.maxY+10
        navigation.frame = NSRect(x: 10,y: bottom,width: width,height: max(0,bounds.height-14-bottom))
        let offset = navigation.contentView.bounds.origin.y
        let height = CGFloat(orderedItems.count)*SideItem.rowHeight+CGFloat(max(0,orderedItems.count-1))*2
        document.frame = NSRect(x: 0,y: 0,width: width,height: height)
        // macOS may reserve a legacy scrollbar gutter even when overlay
        // was requested. Fit rows to the actual clip view, especially at 62pt.
        navigation.tile()
        let navigationWidth = navigation.contentView.bounds.width
        document.frame.size.width = navigationWidth
        for (index,row) in orderedItems.enumerated() {
            row.frame = NSRect(x: 0,y: CGFloat(index)*(SideItem.rowHeight+2),width: navigationWidth,height: SideItem.rowHeight)
        }
        navigation.contentView.scroll(to: NSPoint(x: 0,y: min(offset,max(0,height-navigation.contentSize.height))))
        navigation.reflectScrolledClipView(navigation.contentView)
        account.layoutSubtreeIfNeeded()
    }
    @objc private func accountTap() {
        if let index = kSections.firstIndex(where: { $0.id == "account" }) { select(index); onSelect?(index) }
    }
    private func refreshAccount() {
        let service = SyncService.shared
        account.apply(SidebarAccountPresentation(state: service.state,email: service.email,status: service.statusText))
        needsLayout = true
    }
    func select(_ index: Int) {
        guard items.indices.contains(index) else { return }
        for (i,item) in items.enumerated() { item.isOn = i == index }
        _ = items[index].scrollToVisible(items[index].bounds)
    }
}

final class SideItem: NSView {
    var onTap: ((Int) -> Void)?
    var isOn = false { didSet { needsDisplay = true } }
    var compact = false { didSet { needsDisplay = true } }
    let index: Int
    let iconName, title: String
    private(set) var hovered = false
    private var tracking: NSTrackingArea?
    static let font = NSFont.systemFont(ofSize: 13.5)
    static let lineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font))
    static var rowHeight: CGFloat { max(16,lineHeight)+18 }
    var backgroundColor: NSColor? { isOn ? Theme.sidebarAct.color : hovered ? Theme.hover.color : nil }
    var iconSlot: NSRect { NSRect(x: compact ? bounds.midX-9 : 12,y: bounds.midY-8,width: 18,height: 16) }
    var titleRect: NSRect { NSRect(x: 40,y: (bounds.height-Self.lineHeight)/2,width: max(0,bounds.width-52),height: Self.lineHeight) }
    init(index: Int,icon: String,title: String) {
        self.index = index; self.iconName = icon; self.title = title
        super.init(frame: .zero)
        toolTip = title; setAccessibilityIdentifier("sidebar-section-\(index)")
        setAccessibilityElement(true); setAccessibilityRole(.button); setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { nil }
    override func isAccessibilitySelected() -> Bool { isOn }
    override func accessibilityPerformPress() -> Bool { onTap?(index); return true }
    override var isFlipped: Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds,
            options: [.mouseEnteredAndExited,.activeAlways,.inVisibleRect],owner: self,userInfo: nil)
        addTrackingArea(area); tracking = area
    }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func mouseDown(with event: NSEvent) { onTap?(index) }
    override func draw(_ dirty: NSRect) {
        if let backgroundColor {
            backgroundColor.setFill()
            NSBezierPath(roundedRect: bounds,xRadius: 8,yRadius: 8).fill()
        }
        let slot = iconSlot
        if iconName == "braces" {
            let attrs = hbMonoIconAttributes(tint: Theme.text2.color)
            let text = "{ }" as NSString, size = ("{ }" as NSString).size(withAttributes: attrs)
            // Draw the measured glyphs as one line. An 18pt slot may be
            // narrower than the text; a wrapping draw(in:) clips the last brace.
            text.draw(at: NSPoint(x: slot.midX-size.width/2,y: bounds.midY-size.height/2),withAttributes: attrs)
        } else {
            hbIcon(iconName,size: 16,tint: Theme.text2.color).draw(in: NSRect(x: slot.midX-8,y: slot.midY-8,width: 16,height: 16))
        }
        guard !compact else { return }
        let paragraph = NSMutableParagraphStyle(); paragraph.lineBreakMode = .byTruncatingTail
        (title as NSString).draw(in: titleRect,withAttributes: [
            .font:NSFont.systemFont(ofSize: 13.5,weight: isOn ? .semibold : .regular),
            .foregroundColor:Theme.text.color,.paragraphStyle:paragraph])
    }
}

import AppKit
import HarborKit

/// A live index of this window's real session Tabs. Navigation and close actions
/// resolve UUIDs at execution time so a reorder cannot redirect either action.
final class SessionsPage: NSView {
    private weak var owner: MainWindow?
    private let entrySource: (() -> [SessionListItem])?
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private let heading = InheritingTextField(labelWithString: L("会话"))
    private let local = HBtn(L("本地终端"), style: .gray, icon: "terminal")
    private let workspace = HBtn(L("工作区"), style: .gray, icon: "cols")
    private let divider = NSView()
    private var entries: [SessionListItem] = []
    private var cards: [SessionCard] = []
    private var empty: NSView?
    private var emptyWidth: NSLayoutConstraint?
    private var rendered = false
    private var timer: Timer?
    override var isFlipped: Bool { true }

    init(frame: NSRect, owner: MainWindow?, entries: (() -> [SessionListItem])? = nil) {
        self.owner = owner
        self.entrySource = entries
        super.init(frame: frame)
        setAccessibilityIdentifier("sessions-page")
        local.setAccessibilityIdentifier("sessions-new-local")
        workspace.setAccessibilityIdentifier("sessions-new-workspace")
        local.onTap = { [weak self] in self?.owner?.newLocalTab() }
        workspace.onTap = { [weak self] in self?.owner?.openWorkspacePicker() }
        local.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        workspace.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        divider.wantsLayer = true
        divider.layer?.hbBg = "lineStrong"
        addSubview(local)
        addSubview(divider)
        addSubview(workspace)
        heading.font = .systemFont(ofSize: 13, weight: .bold)
        heading.hbText = "inherit"
        addSubview(heading)
        scroll.drawsBackground = false
        vConfigurePageScrolling(scroll)
        scroll.documentView = document
        addSubview(scroll)
        reload()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.window != nil, !self.isHiddenOrHasHiddenAncestor else { return }
            self.reload()
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
    required init?(coder: NSCoder) { nil }
    deinit { timer?.invalidate() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window = window as? MainWindow { owner = window; reload() }
    }
    private func reload() {
        let current = entrySource?() ?? SessionListItem.collect(owner?.tabs ?? [])
        guard !rendered || current != entries else { return }
        rendered = true; entries = current
        document.subviews.forEach { $0.removeFromSuperview() }
        cards = []
        emptyWidth?.isActive = false
        emptyWidth = nil
        empty = nil
        if entries.isEmpty {
            let placeholder = vEmptyState(icon: "terminal", title: L("暂无会话"),
                sub: L("在主机页双击主机建立连接，或新建本地终端 / 工作区分屏。"),
                padding: NSEdgeInsets(top: 40, left: 0, bottom: 40, right: 0))
            placeholder.setAccessibilityIdentifier("sessions-empty")
            placeholder.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(placeholder)
            let width = placeholder.widthAnchor.constraint(equalToConstant: max(1, bounds.width - 36))
            emptyWidth = width
            NSLayoutConstraint.activate([width,
                placeholder.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 18),
                placeholder.topAnchor.constraint(equalTo: document.topAnchor)])
            empty = placeholder
        }
        for entry in entries {
            let card = SessionCard(entry: entry)
            card.onActivate = { [weak self] in
                guard let owner = self?.owner,
                      let index = owner.tabs.firstIndex(where: { $0.id == entry.id }) else { return }
                owner.select(index)
            }
            card.onClose = { [weak self] in self?.owner?.closeTab(id: entry.id) }
            document.addSubview(card)
            cards.append(card)
        }
        needsLayout = true
    }
    override func layout() {
        super.layout()
        // sessionsView uses a .btn-split with two independent commands.
        let first = local.paddedContentSize, second = workspace.paddedContentSize
        let height = max(first.height, second.height)
        local.frame = NSRect(x: 18, y: 12, width: first.width, height: height)
        divider.frame = NSRect(x: local.frame.maxX, y: 12, width: 1, height: height)
        // The trailing half has 8pt horizontal padding instead of 14pt.
        workspace.frame = NSRect(x: divider.frame.maxX, y: 12, width: second.width - 12, height: height)
        heading.frame = NSRect(x: 20, y: 72, width: max(0, bounds.width - 40), height: 18)
        scroll.frame = NSRect(x: 0, y: 100, width: bounds.width, height: max(0, bounds.height - 100))
        let width = scroll.contentSize.width
        let columns = max(1, Int((width - 24) / 312))
        let cardWidth = max(1, (width - 36 - CGFloat(columns - 1) * 12) / CGFloat(columns))
        for (index, card) in cards.enumerated() {
            card.frame = NSRect(x: 18 + CGFloat(index % columns) * (cardWidth + 12),
                                y: CGFloat(index / columns) * 78, width: cardWidth, height: 66)
        }
        let rows = (cards.count + columns - 1) / columns
        document.frame = NSRect(x: 0, y: 0, width: width,
            height: max(scroll.contentSize.height, max(0, CGFloat(rows) * 78 - 12) + 20))
        if let empty {
            emptyWidth?.constant = max(1, width - 36)
            document.layoutSubtreeIfNeeded()
            document.setFrameSize(NSSize(width: width,
                height: max(scroll.contentSize.height, empty.frame.maxY + 20)))
        }
    }
}

final class SessionCard: FocusVisibleButton, TactileTarget {
    var tactileStyle: TactileStyle { .hostCard }
    var onActivate: (() -> Void)?
    var onClose: (() -> Void)?
    private let entry: SessionListItem
    private let close = VIconBtn(icon: "x")
    private let sharedDot = SharingStatusDot()
    private var hovering = false
    private lazy var colorMotion = ControlColorMotion(in: self)
    override var isFlipped: Bool { true }
    init(entry: SessionListItem) {
        self.entry = entry
        super.init(frame: .zero)
        Theme.observeInheritedTextDrawing(in: self)
        title = entry.title
        isBordered = false; wantsLayer = true
        focusRingType = .exterior
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.masksToBounds = false
        vApplySurfaceShadow(self)
        layer?.hbBgResolver = { [weak self] in self?.restyle(animated:false); return NSColor.clear.cgColor }
        target = self; action = #selector(activate)
        setAccessibilityIdentifier("session-open-" + entry.id.uuidString)
        setAccessibilityLabel(entry.title + " · " + entry.detail)
        sharedDot.frame = NSRect(x: 49, y: 11, width: 8, height: 8)
        sharedDot.isHidden = !entry.shared
        sharedDot.pulsing = entry.shared
        addSubview(sharedDot)
        close.setAccessibilityIdentifier("session-close-" + entry.id.uuidString)
        close.toolTip = L("关闭会话")
        close.onTap = { [weak self] in self?.onClose?() }
        addSubview(close)
        close.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            close.widthAnchor.constraint(equalToConstant: 26),
            close.heightAnchor.constraint(equalToConstant: 26),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }
    @objc private func activate() { onActivate?() }
    override func keyDown(with event: NSEvent) {
        if [36,76,49].contains(event.keyCode),
           event.modifierFlags.intersection([.command,.control,.option,.shift]).isEmpty { performClick(nil) }
        else { super.keyDown(with:event) }
    }
    override func mouseEntered(with event: NSEvent) { hovering = true; restyle(animated:true) }
    override func mouseExited(with event: NSEvent) { hovering = false; restyle(animated:true) }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); restyle(animated:false)
    }
    override func layout() {
        super.layout()
        layer?.shadowPath = CGPath(roundedRect:bounds,cornerWidth:10,cornerHeight:10,transform:nil)
    }
    private func restyle(animated:Bool) {
        colorMotion.set([Theme.card.color,hovering ? Theme.cardHover.color : NSColor.clear],animated:animated)
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let border = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        let colors = colorMotion.colors
        guard colors.count == 2 else { return }
        colors[0].setFill(); border.fill()
        colors[1].setStroke()
        border.lineWidth = 1; border.stroke()
        let tile = osTile(entry.icon)
        tile.bg.color.setFill()
        let avatar = NSRect(x: 16, y: 14, width: 38, height: 38)
        NSBezierPath(roundedRect: avatar, xRadius: 10, yRadius: 10).fill()
        hbIcon(tile.icon, size: 20, tint: .white).draw(in: avatar.insetBy(dx: 9, dy: 9),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if !entry.shared {
            entry.state.color.color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 49, y: 11, width: 8, height: 8)).fill()
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        let sharedFont = NSFont.systemFont(ofSize:10.5,weight:.semibold)
        let sharedWidth = entry.shared ? ceil((L("共享中") as NSString).size(withAttributes:[.font:sharedFont]).width)+14 : 0
        let nameWidth = max(0,bounds.width-110-(entry.shared ? sharedWidth+7 : 0))
        (entry.title as NSString).draw(in: NSRect(x: 66, y: 15.5, width: nameWidth, height: 17),
            withAttributes: [.font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
                             .foregroundColor: Theme.inheritedTextColor(in: self), .paragraphStyle: paragraph])
        (entry.detail as NSString).draw(in: NSRect(x: 66, y: 33.5, width: max(0, bounds.width - 110), height: 17),
            withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.text3.color,
                             .paragraphStyle: paragraph])
        if entry.shared {
            let natural = ceil((entry.title as NSString).size(withAttributes:[.font:NSFont.systemFont(ofSize:13.5,weight:.semibold)]).width)
            let tag = NSRect(x:66+min(nameWidth,natural)+7,y:15,width:sharedWidth,height:18)
            Theme.bluePillBg.color.setFill()
            NSBezierPath(roundedRect:tag,xRadius:6,yRadius:6).fill()
            (L("共享中") as NSString).draw(in:tag.insetBy(dx:7,dy:2),
                withAttributes:[.font:sharedFont,.foregroundColor:Theme.blue.color])
        }
    }
}

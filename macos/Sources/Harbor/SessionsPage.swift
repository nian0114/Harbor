import AppKit
import HarborKit

/// A live index of this window's real session Tabs. Navigation and close actions
/// resolve UUIDs at execution time so a reorder cannot redirect either action.
final class SessionsPage: NSView {
    private weak var owner: MainWindow?
    private let scroll = NSScrollView()
    private let document = FlippedView()
    private let heading = NSTextField(labelWithString: L("会话"))
    private let local = HBtn(L("Local 终端"), style: .gray, icon: "terminal")
    private let workspace = HBtn("Workspace", style: .gray, icon: "cols")
    private var entries: [SessionListItem] = []
    private var cards: [SessionCard] = []
    private var empty: NSView?
    private var rendered = false
    private var timer: Timer?
    override var isFlipped: Bool { true }

    init(frame: NSRect, owner: MainWindow?) {
        self.owner = owner
        super.init(frame: frame)
        setAccessibilityIdentifier("sessions-page")
        local.setAccessibilityIdentifier("sessions-new-local")
        workspace.setAccessibilityIdentifier("sessions-new-workspace")
        local.onTap = { [weak self] in self?.owner?.newLocalTab() }
        workspace.onTap = { [weak self] in self?.owner?.openWorkspacePicker() }
        for button in [local, workspace] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            button.widthAnchor.constraint(equalToConstant: max(110, button.intrinsicContentSize.width + 28)).isActive = true
            addSubview(button)
        }
        NSLayoutConstraint.activate([
            local.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            local.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            workspace.leadingAnchor.constraint(equalTo: local.trailingAnchor, constant: 8),
            workspace.centerYAnchor.constraint(equalTo: local.centerYAnchor),
        ])
        heading.font = .systemFont(ofSize: 16, weight: .semibold)
        heading.hbText = "text"
        addSubview(heading)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        addSubview(scroll)
        reload()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.window != nil else { return }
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
        let current = SessionListItem.collect(owner?.tabs ?? [])
        guard !rendered || current != entries else { return }
        rendered = true; entries = current
        document.subviews.forEach { $0.removeFromSuperview() }
        cards = []
        empty = nil
        if entries.isEmpty {
            let placeholder = vEmptyState(icon: "terminal", title: L("暂无会话"),
                sub: L("从 Hosts 建立连接，或新建 Local 终端 / Workspace 分屏。"))
            placeholder.setAccessibilityIdentifier("sessions-empty")
            document.addSubview(placeholder)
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
        heading.frame = NSRect(x: 18, y: 66, width: max(0, bounds.width - 36), height: 24)
        scroll.frame = NSRect(x: 0, y: 100, width: bounds.width, height: max(0, bounds.height - 100))
        let width = scroll.contentSize.width
        let columns = max(1, Int((width - 24) / 332))
        let cardWidth = max(1, (width - 36 - CGFloat(columns - 1) * 12) / CGFloat(columns))
        for (index, card) in cards.enumerated() {
            card.frame = NSRect(x: 18 + CGFloat(index % columns) * (cardWidth + 12),
                                y: CGFloat(index / columns) * 124, width: cardWidth, height: 112)
        }
        let rows = (cards.count + columns - 1) / columns
        document.frame = NSRect(x: 0, y: 0, width: width,
            height: max(scroll.contentSize.height, CGFloat(rows) * 124 + 18))
        if let empty {
            let height = max(180, empty.fittingSize.height)
            empty.frame = NSRect(x: 18, y: 40, width: max(1, width - 36), height: height)
        }
    }
}

private final class SessionCard: NSButton {
    var onActivate: (() -> Void)?
    var onClose: (() -> Void)?
    private let entry: SessionListItem
    private let close = VIconBtn(icon: "x")
    private let sharedDot = SharingStatusDot()
    private var hovering = false
    override var isFlipped: Bool { true }
    init(entry: SessionListItem) {
        self.entry = entry
        super.init(frame: .zero)
        title = entry.title
        isBordered = false
        target = self; action = #selector(activate)
        setAccessibilityIdentifier("session-open-" + entry.id.uuidString)
        setAccessibilityLabel(entry.title + " · " + entry.detail)
        sharedDot.frame = NSRect(x: 51, y: 17, width: 8, height: 8)
        sharedDot.isHidden = !entry.shared
        sharedDot.pulsing = entry.shared
        addSubview(sharedDot)
        close.setAccessibilityIdentifier("session-close-" + entry.id.uuidString)
        close.toolTip = L("关闭会话")
        close.onTap = { [weak self] in self?.onClose?() }
        addSubview(close)
        close.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            close.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
        ])
        addTrackingArea(NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }
    @objc private func activate() { onActivate?() }
    override func mouseEntered(with event: NSEvent) { hovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovering = false; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let border = NSBezierPath(roundedRect: rect, xRadius: 12, yRadius: 12)
        Theme.card.color.setFill(); border.fill()
        (hovering ? Theme.cardHover : Theme.line).color.setStroke()
        border.lineWidth = 1; border.stroke()
        let tile = osTile(entry.icon)
        tile.bg.color.setFill()
        NSBezierPath(roundedRect: NSRect(x: 18, y: 20, width: 38, height: 38), xRadius: 9, yRadius: 9).fill()
        hbIcon(tile.icon, size: 22, tint: .white).draw(in: NSRect(x: 26, y: 28, width: 22, height: 22),
            from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        if !entry.shared {
            entry.state.color.color.setFill()
            NSBezierPath(ovalIn: NSRect(x: 51, y: 17, width: 8, height: 8)).fill()
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (entry.title as NSString).draw(in: NSRect(x: 70, y: 22, width: max(0, bounds.width - 116), height: 22),
            withAttributes: [.font: NSFont.systemFont(ofSize: 13.5, weight: .semibold),
                             .foregroundColor: Theme.text.color, .paragraphStyle: paragraph])
        (entry.detail as NSString).draw(in: NSRect(x: 70, y: 49, width: max(0, bounds.width - 88), height: 36),
            withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.text2.color,
                             .paragraphStyle: paragraph])
        if entry.shared {
            (L("共享中") as NSString).draw(at: NSPoint(x: 70, y: 84),
                withAttributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: Theme.blue.color])
        }
    }
}

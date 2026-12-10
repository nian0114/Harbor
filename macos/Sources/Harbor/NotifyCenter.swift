import AppKit
import CHarbor
import HarborKit

/// 应用内通知中心（FR-13，对齐 linux hb-notify.c + hb-window.c 通知面板）。
/// 数据：newest-first 列表 + 未读数；UI：铃铛弹层 + 红色计数角标。
/// 系统与应用内通知共享通知 ID 和稳定目标 ID。

/// macOS 系统通知接口；测试可注入 recording/no-op 实现。
protocol SystemNotifier {
    /// 命中后由 WatchRoute 在通过 focus/quiet 过滤后调用。
    func post(title: String, body: String, notificationID: UUID?, targetID: UUID?,
              priorityHigh: Bool)
}
/// M8 前的 no-op 实现。
final class NoopSystemNotifier: SystemNotifier {
    func post(title: String, body: String, notificationID: UUID?, targetID: UUID?,
              priorityHigh: Bool) {}
}

struct NotifItem {
    let id = UUID()
    var kind: String     // ok | err | info | pending | share
    var title: String
    var body: String
    var targetID: UUID?  // Stable tab or workspace leaf identity; nil means no jump.
    var time: String     // "HH:MM"
    var unread = true
    var createdAt = Date()
    var readAt: Date?
    var watchEvent: WatchNotificationEvent?
}

/// dev 可观测的 no-op 系统通知（DEBUG/测试：记录本应弹出的系统通知）。
final class RecordingSystemNotifier: SystemNotifier {
    private(set) var calls: [String] = []
    func post(title: String, body: String, notificationID: UUID?, targetID: UUID?,
              priorityHigh: Bool) {
        calls.append("\(priorityHigh ? "high" : "norm")|\(title)|\(body)")
        if calls.count > 200 { calls.removeFirst(calls.count - 200) }
    }
}

final class NotifyCenter {
    static let shared = NotifyCenter()
    /// M8 实现：UNUserNotificationCenter（UNSystemNotifier.swift）。
    /// 仍记录调用，dev `sysnotifs` 可读。
    var system: SystemNotifier
    private(set) var items: [NotifItem] = []
    var onChange: (() -> Void)?
    static let readTTL: TimeInterval = 7*24*60*60
    static let readLimit = 200
    static let totalLimit = 1000
    private let now: () -> Date
    private var viewers: Set<UUID> = []
    private var cleanupTimer: Timer?

    init(system: SystemNotifier = UNSystemNotifier(), now: @escaping () -> Date = Date.init) {
        self.system = system; self.now = now
        let timer = Timer(timeInterval:60,repeats:true) { [weak self] _ in self?.prune() }
        cleanupTimer = timer; RunLoop.main.add(timer,forMode:.common)
    }
    deinit { cleanupTimer?.invalidate() }

    var unread: Int { items.filter { $0.unread }.count }

    private func changed() {
        onChange?()
        NotificationCenter.default.post(
            name: .init("hb-notif-changed"), object: nil)
    }
    @discardableResult
    func post(kind: String, title: String, body: String,
              targetID: UUID?, watchEvent: WatchNotificationEvent? = nil) -> UUID {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        let date = now()
        let item = NotifItem(kind: kind, title: title, body: body,
                             targetID: targetID, time: f.string(from: date),
                             unread:viewers.isEmpty,createdAt:date,readAt:viewers.isEmpty ? nil : date,watchEvent:watchEvent)
        items.insert(item, at: 0)
        pruneItems(at:date)
        changed()
        return item.id
    }
    /// Upgrade the existing item without making it unread or alerting twice.
    func postWatch(_ notice:WatchNotice, hit:hb_watch_hit, target:UUID) -> (id:UUID, alert:Bool, updated:Bool) {
        prune()
        let event = WatchNotificationEvent(hit)
        if let index = items.firstIndex(where: {
            $0.targetID == target && now().timeIntervalSince($0.createdAt) < 30 && $0.watchEvent?.matches(event) == true
        }) {
            let id = items[index].id
            guard event.rank > (items[index].watchEvent?.rank ?? 0) else { return (id,false,false) }
            items[index].kind = notice.kind; items[index].title = notice.title; items[index].body = notice.body
            items[index].watchEvent = event
            changed(); return (id,false,true)
        }
        return (post(kind:notice.kind,title:notice.title,body:notice.body,targetID:target,watchEvent:event),true,true)
    }
    func markRead(_ id: UUID) {
        prune()
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].unread else { return }
        items[index].unread = false
        items[index].readAt = now()
        pruneItems(at:now())
        changed()
    }
    func markAllRead() {
        let date = now(), hadUnread = unread > 0
        for i in items.indices where items[i].unread { items[i].unread = false; items[i].readAt = date }
        let removed = pruneItems(at:date)
        if hadUnread || removed { changed() }
    }
    /// Each open window owns a token; closing one panel must not end another's viewing state.
    func beginViewing() -> UUID {
        let id = UUID(); viewers.insert(id); markAllRead(); return id
    }
    func endViewing(_ id:UUID) { viewers.remove(id) }
    @discardableResult private func pruneItems(at date:Date) -> Bool {
        let before = items.count
        var readCount = 0
        items.removeAll { item in
            guard !item.unread else { return false }
            if date.timeIntervalSince(item.readAt ?? item.createdAt) >= Self.readTTL { return true }
            readCount += 1
            return readCount > Self.readLimit
        }
        if items.count > Self.totalLimit {
            var excess = items.count-Self.totalLimit
            // Prefer old read entries; only an all-unread overflow drops old unread entries.
            for index in items.indices.reversed() where excess > 0 && !items[index].unread {
                items.remove(at:index); excess -= 1
            }
            if excess > 0 { items.removeLast(excess) }
        }
        return before != items.count
    }
    func prune() { if pruneItems(at:now()) { changed() } }
    func clear() { items.removeAll(); changed() }
    /// dev hook：JSON 摘要
    var json: String {
        let arr: [[String: Any]] = items.map {
            ["kind": $0.kind, "title": $0.title, "body": $0.body,
             "time": $0.time, "unread": $0.unread,
             "id": $0.id.uuidString, "target": $0.targetID?.uuidString ?? ""] as [String: Any]
        }
        let d = try? JSONSerialization.data(withJSONObject: arr)
        return d.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}

/// 铃铛弹层：头部（标题/全部已读/清空）与列表共同滚动。
/// 由 MainWindow 挂在铃铛下方，点击行 → markRead + onJump(stable target)。
final class NotifyPanel: NSView {
    var onJump: ((UUID) -> Void)?
    var onClose: (() -> Void)?
    var onSizeChange: (() -> Void)?
    private let listHost = NSScrollView()
    private let document = FlippedView()
    private let header = NotificationHeaderContent()
    private var rows: [NSView] = []
    private let center: NotifyCenter
    private var viewingToken: UUID?
    func beginViewing() {
        guard viewingToken == nil else { return }
        viewingToken = center.beginViewing()
    }
    func endViewing() {
        if let token = viewingToken { center.endViewing(token); viewingToken = nil }
    }
    deinit { endViewing(); NotificationCenter.default.removeObserver(self) }

    init(center: NotifyCenter = .shared) {
        self.center = center
        super.init(frame: NSRect(x: 0, y: 0, width: 380, height: 140))
        wantsLayer = true
        if #available(macOS 14, *) { clipsToBounds = false }
        layer?.hbBg = "card"
        layer?.cornerRadius = 12
        layer?.borderWidth = 1; layer?.hbBorder = "overlayBorder"
        layer?.masksToBounds = false
        vApplyPopupShadow(self, radius: 12)

        let head = header
        let read = head.readAll
        read.target = self; read.action = #selector(onReadAll)
        let clr = head.clear
        clr.target = self; clr.action = #selector(onClear)
        addSubview(listHost)
        listHost.hasVerticalScroller = true
        listHost.autohidesScrollers = true
        listHost.scrollerStyle = .overlay
        listHost.borderType = .noBorder
        listHost.drawsBackground = false
        listHost.automaticallyAdjustsContentInsets = false
        listHost.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        listHost.setAccessibilityIdentifier("notif-scroll")
        document.addSubview(head)
        listHost.documentView = document
        rebuild()
        NotificationCenter.default.addObserver(
            self, selector: #selector(rebuild),
            name: .init("hb-notif-changed"), object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        listHost.frame = bounds.insetBy(dx: 1, dy: 1)
        layoutDocument(width: listHost.contentSize.width)
        let clip = listHost.contentView
        let offset = min(max(0, clip.bounds.minY), max(0, document.bounds.height - clip.bounds.height))
        clip.scroll(to: NSPoint(x: 0, y: offset))
        listHost.reflectScrolledClipView(clip)
        vUpdatePopupShadow(self, radius: 12)
        layer?.masksToBounds = false
    }

    @objc private func onReadAll() {
        center.markAllRead(); rebuild()
    }
    @objc private func onClear() {
        center.clear(); rebuild()
    }
    @objc func rebuild() {
        rows.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        let items = center.items
        if items.isEmpty {
            appendRow(NotificationEmptyContent())
        }

        for n in items {
            let r = NotifRow(item: n)
            r.isCurrent = { [weak self, weak r] in
                guard let self, let r else { return false }
                return self.rows.contains { $0 === r } && self.center.items.contains { $0.id == n.id }
            }
            r.onClick = { [weak self] in
                self?.center.markRead(n.id)
                if let target = n.targetID { self?.onJump?(target) }
            }
            appendRow(r)
        }
        if let onSizeChange { onSizeChange() }
        else { frame.size = fittedSize(width: bounds.width, maximumHeight: 480) }
    }
    private func appendRow(_ row: NSView) {
        rows.append(row)
        document.addSubview(row)
    }
    /// Keep the CSS fractional line boxes through the scroll document. Stack
    /// constraints round each row independently and accumulate visible drift.
    @discardableResult
    private func layoutDocument(width: CGFloat) -> CGFloat {
        let contentWidth = max(1, width - 16)
        header.frame = NSRect(x: 8, y: 8, width: contentWidth, height: header.naturalHeight)
        var y = header.frame.maxY
        for row in rows {
            let height: CGFloat
            if let item = row as? NotifRow {
                height = item.prepareForWidth(contentWidth)
            } else if let empty = row as? NotificationEmptyContent {
                height = empty.height(for: contentWidth)
            } else {
                row.frame.size.width = contentWidth
                row.layoutSubtreeIfNeeded()
                height = row.fittingSize.height
            }
            row.frame = NSRect(x: 8, y: y, width: contentWidth, height: height)
            row.needsLayout = true
            row.layoutSubtreeIfNeeded()
            y += height
        }
        let height = y + 8
        document.frame = NSRect(x: 0, y: 0, width: width, height: height)
        return height
    }
    /// Measure at the real viewport width before anchoring the popup in window.
    func fittedSize(width: CGFloat, maximumHeight: CGFloat) -> NSSize {
        // NSClipView rounds its viewport to backing pixels. Round only the
        // outer popup upward so fractional document content is never clipped;
        // preserve every line/row origin and height inside the document.
        let height = ceil(layoutDocument(width: max(1, width - 2)) + 2)
        return NSSize(width: width, height: min(maximumHeight, 480, height))
    }
    /// 面板外点击 → 关闭（由 MainWindow 的 event monitor 调）。
    func outsideClick() { onClose?() }
}

final class NotifRow: FocusVisibleButton {
    fileprivate var onClick: (() -> Void)?
    fileprivate var isCurrent: (() -> Bool)?
    let notificationID: UUID
    let unread: Bool
    private let titleLabel: NotificationTextLabel
    private let bodyLabel: NotificationTextLabel
    private let timeLabel: NotificationTextLabel
    private let tile = NotificationIconTile()
    private var textWidth: CGFloat = 1
    private(set) var hovered = false { didSet { restyle() } }
    init(item n: NotifItem) {
        self.notificationID = n.id
        self.unread = n.unread
        titleLabel = NotificationTextLabel(n.title, role: .title)
        bodyLabel = NotificationTextLabel(n.body, role: .body)
        timeLabel = NotificationTextLabel(n.time, role: .time)
        super.init(frame: .zero)
        title = ""; isBordered = false
        setButtonType(.momentaryChange)
        target = self; action = #selector(activateNotification)
        sendAction(on: .leftMouseUp)
        setAccessibilityElement(true); setAccessibilityLabel(n.title)
        setAccessibilityHelp(n.body + "\n" + n.time)
        wantsLayer = true
        layer?.cornerRadius = 9
        restyle()
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))

        let iconName: String
        let bgToken: String
        switch n.kind {
        case "ok": iconName = "check"; bgToken = "green"
        case "err": iconName = "x"; bgToken = "red"
        case "share": iconName = "broadcast"; bgToken = "blue"
        case "pending": iconName = "info"; bgToken = "amber"
        default: iconName = "info"; bgToken = "blue"
        }
        tile.setAccessibilityIdentifier("notif-row-tile")
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 8
        tile.layer?.hbBg = bgToken
        tile.icon = hbIcon(iconName, size: 15, tint: .white)

        titleLabel.setAccessibilityIdentifier("notif-row-title")
        bodyLabel.setAccessibilityIdentifier("notif-row-body")
        timeLabel.setAccessibilityIdentifier("notif-row-time")
        [tile, titleLabel, bodyLabel, timeLabel].forEach { addSubview($0) }
        setAccessibilityIdentifier("notif-item")
    }
    required init?(coder: NSCoder) { fatalError() }
    // Preserve the original row's drawing coordinates; NSButton defaults to
    // flipped coordinates even though its tracking supports either orientation.
    override var isFlipped: Bool { false }
    @discardableResult
    fileprivate func prepareForWidth(_ width: CGFloat) -> CGFloat {
        let labels = [titleLabel, bodyLabel, timeLabel]
        textWidth = min(max(1, width - 60), max(1, labels.map(\.naturalTextWidth).max() ?? 1))
        for label in labels { label.preferredMaxLayoutWidth = textWidth }
        let titleHeight = titleLabel.textLayout(width: textWidth).height
        let bodyHeight = bodyLabel.textLayout(width: textWidth).height
        let timeHeight = timeLabel.textLayout(width: textWidth).height
        // Empty CSS blocks have zero line boxes; adjacent vertical margins
        // collapse to the larger three-point time margin.
        let timeTop = titleHeight + (bodyHeight > 0 ? 2 + bodyHeight + 3 : 3)
        return max(30, timeTop + timeHeight) + 20
    }
    override func layout() {
        super.layout()
        _ = prepareForWidth(bounds.width)
        tile.frame = NSRect(x: 10, y: bounds.height - 40, width: 30, height: 30)
        var top: CGFloat = 10
        for label in [titleLabel, bodyLabel, timeLabel] {
            let height = label.textLayout(width: textWidth).height
            label.frame = NSRect(x: 50, y: bounds.height - top - height, width: textWidth, height: height)
            if label === titleLabel { top += height + 2 }
            else if label === bodyLabel { top += height + (height > 0 ? 3 : 1) }
        }
    }
    override func mouseEntered(with e: NSEvent) { hovered = true }
    override func mouseExited(with e: NSEvent) { hovered = false }
    private var canDispatch: Bool {
        isEnabled && window?.isVisible == true && !isHiddenOrHasHiddenAncestor
            && onClick != nil && isCurrent?() == true
    }
    override func draw(_ dirtyRect: NSRect) { /* Layers and text subviews provide the appearance. */ }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Static text and the kind tile belong to one native tracking target.
        super.hitTest(point) == nil ? nil : self
    }
    override func mouseDown(with event: NSEvent) {
        guard event.type == .leftMouseDown, event.window === window, canDispatch else { return }
        super.mouseDown(with: event)
    }
    override func isAccessibilityEnabled() -> Bool { canDispatch }
    override func accessibilityPerformPress() -> Bool {
        guard canDispatch else { return false }
        activateNotification(); return true
    }
    @objc private func activateNotification() {
        // A notification update can detach/rebuild this row while the native
        // button is still tracking. Revalidate immediately before dispatch.
        guard canDispatch else { return }
        onClick?()
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
    private func restyle() {
        layer?.hbBgResolver = { [weak self] in
            guard let self else { return nil }
            if self.unread {
                return (self.hovered ? Theme.notifUnreadHover : Theme.notifUnread).color.cgColor
            }
            return self.hovered ? Theme.notifHover.color.cgColor : nil
        }
    }
}

/// Draw the vector in the tile's backing context. A separate image sublayer at
/// a half-point origin is resampled again and visibly blurs the thin glyph.
final class NotificationIconTile: NSView {
    var icon: NSImage? { didSet { needsDisplay = true } }
    var iconRect: NSRect {
        let size = icon?.size ?? .zero
        return NSRect(x: (bounds.width-size.width)/2, y: (bounds.height-size.height)/2,
                      width: size.width, height: size.height)
    }
    override func draw(_ dirtyRect: NSRect) {
        icon?.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1,
                   respectFlipped: true, hints: nil)
    }
}

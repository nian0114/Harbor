import AppKit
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

    init(system: SystemNotifier = UNSystemNotifier()) { self.system = system }

    var unread: Int { items.filter { $0.unread }.count }

    private func changed() {
        onChange?()
        NotificationCenter.default.post(
            name: .init("hb-notif-changed"), object: nil)
    }
    @discardableResult
    func post(kind: String, title: String, body: String,
              targetID: UUID?) -> UUID {
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        let item = NotifItem(kind: kind, title: title, body: body,
                             targetID: targetID, time: f.string(from: Date()))
        items.insert(item, at: 0)
        changed()
        return item.id
    }
    func markRead(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }),
              items[index].unread else { return }
        items[index].unread = false
        changed()
    }
    func markAllRead() {
        for i in items.indices { items[i].unread = false }
        changed()
    }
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
    private let rowsCol = VFlippedStack()
    private let center: NotifyCenter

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

        let head = NSView()
        head.setAccessibilityIdentifier("notif-header")
        let t = InheritingTextField(labelWithString: L("通知中心"))
        t.font = .systemFont(ofSize: 13.5, weight: .bold)
        t.hbText = "inherit"
        t.setAccessibilityIdentifier("notif-title")
        let read = HBtn(L("全部已读"), style: .ghost, sm: true)
        read.target = self; read.action = #selector(onReadAll)
        let clr = HBtn(L("清空"), style: .ghost, sm: true)
        clr.target = self; clr.action = #selector(onClear)
        read.usesMeasuredContent = true; clr.usesMeasuredContent = true
        let headerHeight = max(t.intrinsicContentSize.height, read.paddedContentSize.height,
                           clr.paddedContentSize.height) + 16
        read.setAccessibilityIdentifier("notif-readall")
        clr.setAccessibilityIdentifier("notif-clear")
        [head, t, read, clr, listHost].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false }
        head.addSubview(t); head.addSubview(read); head.addSubview(clr)
        addSubview(listHost)
        listHost.hasVerticalScroller = true
        listHost.autohidesScrollers = true
        listHost.scrollerStyle = .overlay
        listHost.borderType = .noBorder
        listHost.drawsBackground = false
        listHost.automaticallyAdjustsContentInsets = false
        listHost.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        listHost.setAccessibilityIdentifier("notif-scroll")
        rowsCol.orientation = .vertical
        rowsCol.alignment = .leading
        rowsCol.spacing = 0
        rowsCol.translatesAutoresizingMaskIntoConstraints = false
        let doc = document
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(head); doc.addSubview(rowsCol)
        listHost.documentView = doc
        NSLayoutConstraint.activate([
            head.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 8),
            head.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -8),
            head.topAnchor.constraint(equalTo: doc.topAnchor, constant: 8),
            head.heightAnchor.constraint(equalToConstant: headerHeight),
            t.leadingAnchor.constraint(equalTo: head.leadingAnchor,
                                       constant: 10),
            t.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            clr.trailingAnchor.constraint(equalTo: head.trailingAnchor,
                                          constant: -10),
            clr.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            clr.widthAnchor.constraint(equalToConstant: clr.paddedContentSize.width),
            clr.heightAnchor.constraint(equalToConstant: clr.paddedContentSize.height),
            read.trailingAnchor.constraint(equalTo: clr.leadingAnchor,
                                           constant: -4),
            read.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            read.widthAnchor.constraint(equalToConstant: read.paddedContentSize.width),
            read.heightAnchor.constraint(equalToConstant: read.paddedContentSize.height),
            // CSS padding belongs to the scrolling contents. Only the outer
            // one-point border remains outside the viewport at every offset.
            listHost.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            listHost.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            listHost.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            listHost.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            rowsCol.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: 8),
            rowsCol.trailingAnchor.constraint(equalTo: doc.trailingAnchor, constant: -8),
            rowsCol.topAnchor.constraint(equalTo: head.bottomAnchor),
            // 缺此约束 doc 高度塌成 0 → 列表永远空白
            rowsCol.bottomAnchor.constraint(equalTo: doc.bottomAnchor, constant: -8),
            doc.widthAnchor.constraint(equalTo: listHost.contentView.widthAnchor),
        ])
        rebuild()
        NotificationCenter.default.addObserver(
            self, selector: #selector(rebuild),
            name: .init("hb-notif-changed"), object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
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
        rowsCol.arrangedSubviews.forEach { rowsCol.removeArrangedSubview($0)
            $0.removeFromSuperview() }
        let items = center.items
        if items.isEmpty {
            let wrap = VFlippedStack()
            wrap.orientation = .vertical; wrap.spacing = 0; wrap.alignment = .centerX
            wrap.edgeInsets = NSEdgeInsets(top: 26, left: 26, bottom: 26, right: 26)
            let e = NSTextField(labelWithString: L("暂无通知"))
            e.font = .systemFont(ofSize: 12.5)
            e.hbText = "text3"
            let sub = vWrappedLabel(L("会话完成提醒会出现在这里（FR-13）"),
                font: .systemFont(ofSize: 11.5), token: "text3", alignment: .center)
            wrap.addArrangedSubview(e); wrap.addArrangedSubview(sub)
            sub.widthAnchor.constraint(equalTo: wrap.widthAnchor, constant: -52).isActive = true
            appendRow(wrap)
        }
        for n in items {
            let r = NotifRow(item: n)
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
        row.translatesAutoresizingMaskIntoConstraints = false
        rowsCol.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: rowsCol.widthAnchor).isActive = true
    }
    /// Measure after assigning the actual width, so wrapped message bodies
    /// determine height. The window keeps the same top/right anchor on changes.
    func fittedSize(width: CGFloat, maximumHeight: CGFloat) -> NSSize {
        frame.size.width = width
        // Resolve the actual text widths and their new intrinsic heights in
        // the same sizing transaction, including before the panel is attached.
        for _ in 0..<3 {
            needsLayout = true
            layoutSubtreeIfNeeded()
            document.layoutSubtreeIfNeeded()
        }
        for row in rowsCol.arrangedSubviews.compactMap({ $0 as? NotifRow }) {
            row.prepareForWidth(max(1, width - 18))
        }
        return NSSize(width: width,
            height: min(maximumHeight, 480, ceil(document.fittingSize.height) + 2))
    }
    /// 面板外点击 → 关闭（由 MainWindow 的 event monitor 调）。
    func outsideClick() { onClose?() }
}

final class NotifRow: NSView {
    var onClick: (() -> Void)?
    let notificationID: UUID
    let unread: Bool
    private let bodyLabel: VWrappingLabel
    private(set) var hovered = false { didSet { restyle() } }
    init(item n: NotifItem) {
        self.notificationID = n.id
        self.unread = n.unread
        bodyLabel = vWrappedLabel(n.body, font: .systemFont(ofSize: 12), token: "text2", lineHeight: 17.4)
        super.init(frame: .zero)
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
        let tile = NSView()
        tile.setAccessibilityIdentifier("notif-row-tile")
        tile.wantsLayer = true
        tile.layer?.cornerRadius = 8
        tile.layer?.hbBg = bgToken
        let iv = NSImageView(image: hbIcon(iconName, size: 15, tint: .white))
        iv.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(iv)

        let t = InheritingTextField(labelWithString: n.title)
        t.setAccessibilityIdentifier("notif-row-title")
        t.font = .systemFont(ofSize: 12.5, weight: .semibold)
        t.hbText = "inherit"
        t.lineBreakMode = .byTruncatingTail
        let b = bodyLabel
        b.setAccessibilityIdentifier("notif-row-body")
        let tm = NSTextField(labelWithString: n.time)
        tm.setAccessibilityIdentifier("notif-row-time")
        tm.font = .systemFont(ofSize: 11)
        tm.hbText = "text3"
        [tile, t, b, tm].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            iv.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            iv.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
            tile.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            tile.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            tile.widthAnchor.constraint(equalToConstant: 30),
            tile.heightAnchor.constraint(equalToConstant: 30),
            t.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 10),
            t.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            t.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            b.leadingAnchor.constraint(equalTo: t.leadingAnchor),
            b.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            b.topAnchor.constraint(equalTo: t.bottomAnchor, constant: 2),
            tm.leadingAnchor.constraint(equalTo: t.leadingAnchor),
            tm.topAnchor.constraint(equalTo: b.bottomAnchor, constant: 3),
            tm.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        setAccessibilityIdentifier("notif-item")
    }
    required init?(coder: NSCoder) { fatalError() }
    fileprivate func prepareForWidth(_ width: CGFloat) {
        // A long single-line title can temporarily win the initial horizontal
        // fitting pass. Measure the body at its constrained column width now,
        // before choosing the popup height, rather than after the next runloop.
        bodyLabel.preferredMaxLayoutWidth = max(1, width - 60)
        bodyLabel.invalidateIntrinsicContentSize()
    }
    override func mouseEntered(with e: NSEvent) { hovered = true }
    override func mouseExited(with e: NSEvent) { hovered = false }
    override func mouseDown(with e: NSEvent) { onClick?() }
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

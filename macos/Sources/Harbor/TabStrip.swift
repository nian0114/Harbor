import AppKit
import CHarbor
import HarborKit

// ---------- 标签条（自绘，对齐 prototype .tabstrip/.tab）----------
// 内容定宽 tab：icon14 + 标题13 + 瞬时点 + 13pt关闭图；h34/r8/gap6。
// 会话 tab 激活 = 绿（term.active），Vault/SFTP = 灰蓝；hover 白 6%。
final class TabStrip: NSView {
    var tabs: [TermTab] = [] { didSet { revealSelected() } }
    var selected: Int = 0 { didSet { revealSelected() } }
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onNew: (() -> Void)?
    var onReorder: ((Int, Int) -> Void)?
    let newButton = TitlebarIconButton()
    private let overflowButton = TitlebarIconButton()
    private var scrollOffset: CGFloat = 0
    private var dragID: UUID?
    private var hoverIdx: Int?
    private var hoverClose = false
    private var tracking: NSTrackingArea?
    private let pinnedDots = SharingDotsOverlay()
    private let scrollingDots = SharingDotsOverlay()
    private(set) var sharingDots: [UUID: SharingStatusDot] = [:]

    override var isFlipped: Bool { true }

    private static let titleFont = NSFont.systemFont(ofSize: 13)

    /// 会话页（term/workspace/connect）激活走绿色；pinned/远程桌面/共享观看走灰蓝。
    private func termStyle(_ t: TermTab) -> Bool {
        t.closable && !(t is ShareTab) && !(t is DesktopTab)
    }
    /// tab 图标：会话页 iconName 缺省回退叶图标（terminal/os tile）。
    private func icon(_ t: TermTab) -> String {
        t.iconName ?? t.wsIconName
    }
    /// 瞬时点：共享蓝点优先，其次 watch 角标（4s 自动清）。
    private func dot(_ t: TermTab) -> Theme.RGBA? {
        if t.shareOn { return Theme.dotShare }
        guard let w = t as? WsTab, let b = w.badgeGlyph else { return nil }
        switch b.0 {
        case "×": return Theme.dotErr
        case "✓": return Theme.dotOk
        default:  return Theme.dotPend
        }
    }
    private func titleW(_ t: TermTab) -> CGFloat {
        (t.title as NSString).size(withAttributes:
            [.font: TabStrip.titleFont]).width
    }
    private func idealW(_ t: TermTab) -> CGFloat {
        TabItemLayout.idealWidth(titleWidth: titleW(t),hasDot: dot(t) != nil,closable: t.closable)
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityIdentifier("tab-strip")
        addSubview(pinnedDots); addSubview(scrollingDots)
        for (button, icon, identifier, label, action) in [
            (newButton, "plus", "tab-new", L("新建标签页"), #selector(newTab)),
            (overflowButton, "chevron-d", "tab-overflow", L("所有会话标签页"), #selector(showOverflow))
        ] {
            button.isBordered = false
            button.image = hbIcon(icon, size: 17, tint: Theme.titlebarText.color)
            button.imagePosition = .imageOnly
            button.setAccessibilityIdentifier(identifier)
            button.setAccessibilityLabel(label)
            button.toolTip = label
            button.target = self; button.action = action
            addSubview(button)
        }
        newButton.image = nil
        newButton.title = "+"
        newButton.font = NSFont(name: "Arial",size: 19) ?? .systemFont(ofSize: 19)
        newButton.contentTintColor = Theme.titlebarText.color
        newButton.imagePosition = .noImage
        overflowButton.isHidden = true
    }
    required init?(coder: NSCoder) { nil }
    private var geometry: TabStripLayout {
        TabStripLayout(width: bounds.width, height: bounds.height,
            idealWidths: tabs.map { idealW($0) }, pinnedCount: tabs.prefix { !$0.closable }.count,
            offset: scrollOffset)
    }
    func reloadMetadata() { revealSelected() }
    private func revealSelected() {
        scrollOffset = geometry.offsetRevealing(selected)
        refreshSharingDots()
        needsLayout = true; needsDisplay = true
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        revealSelected()
    }
    override func layout() {
        super.layout()
        let geometry = self.geometry
        scrollOffset = geometry.offset
        newButton.frame = geometry.plus
        overflowButton.frame = geometry.overflow ?? .zero
        overflowButton.isHidden = geometry.overflow == nil
        refreshSharingDots()
    }
    private func refreshSharingDots() {
        let g = geometry
        pinnedDots.frame = NSRect(x: 0, y: 0, width: min(bounds.width, g.viewport.minX), height: bounds.height)
        scrollingDots.frame = g.viewport
        let sharedIDs = Set(tabs.filter(\.shareOn).map(\.id))
        for id in Array(sharingDots.keys) where !sharedIDs.contains(id) {
            sharingDots.removeValue(forKey: id)?.removeFromSuperview()
        }
        for (i, tab) in tabs.enumerated() where tab.shareOn {
            guard let rect = contentLayout(i, rect: g.rects[i]).dot else { continue }
            let dot = sharingDots[tab.id] ?? SharingStatusDot()
            sharingDots[tab.id] = dot
            let parent = i < g.pinnedCount ? pinnedDots : scrollingDots
            if dot.superview !== parent { parent.addSubview(dot) }
            dot.frame = rect.offsetBy(dx: -parent.frame.minX, dy: 0)
            dot.isHidden = !parent.bounds.intersects(dot.frame)
            dot.pulsing = true
        }
    }
    @objc private func newTab() { onNew?() }
    @objc private func showOverflow() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for tab in tabs where tab.closable {
            let item = NSMenuItem(title: tab.title, action: #selector(selectOverflow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = tab.id
            item.identifier = NSUserInterfaceItemIdentifier("tab-select-" + tab.id.uuidString)
            item.state = tabs.indices.contains(selected) && tabs[selected].id == tab.id ? .on : .off
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: .zero, in: overflowButton)
    }
    @objc private func selectOverflow(_ item: NSMenuItem) {
        guard let id = item.representedObject as? UUID,
              let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        onSelect?(index)
    }
    override func scrollWheel(with event: NSEvent) {
        guard geometry.maximumOffset > 0 else { super.scrollWheel(with: event); return }
        let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            ? event.scrollingDeltaX : event.scrollingDeltaY
        scrollOffset = min(geometry.maximumOffset, max(0, scrollOffset - delta * (event.hasPreciseScrollingDeltas ? 1 : 20)))
        hoverIdx = nil; hoverClose = false
        needsLayout = true; needsDisplay = true
    }
    #if DEBUG
    var devState: String {
        let g = geometry
        let data: [String: Any] = ["offset": g.offset, "maximumOffset": g.maximumOffset,
            "plus": NSStringFromRect(g.plus), "viewport": NSStringFromRect(g.viewport),
            "overflow": g.overflow != nil,
            "tabs": tabs.enumerated().map { i, tab in
                let item = contentLayout(i,rect: g.rects[i])
                return ["id": tab.id.uuidString, "index": i, "rect": NSStringFromRect(g.rects[i]),
                 "visible": g.isFullyVisible(i), "pinned": !tab.closable,
                 "title": tab.title, "titleWidth": titleW(tab), "iconRect": NSStringFromRect(item.icon),
                 "titleRect": NSStringFromRect(item.title), "closeRect": item.close.map(NSStringFromRect) ?? "",
                 "dotRect": item.dot.map(NSStringFromRect) ?? "", "selected": selected == i,
                 "closeHovered": hoverIdx == i && hoverClose,
                 "dotColor": dot(tab).map { d in String(format: "#%02x%02x%02x",
                    Int((d.r*255).rounded()),Int((d.g*255).rounded()),Int((d.b*255).rounded())) } ?? ""] as [String: Any]
            }]
        let json = try? JSONSerialization.data(withJSONObject: data)
        return json.flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
    #endif

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let t = tracking { removeTrackingArea(t) }
        let t = NSTrackingArea(rect: bounds,
            options: [.mouseMoved, .mouseEnteredAndExited,
                      .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(t)
        tracking = t
    }
    private func refreshHover(_ p: NSPoint) {
        let layout = geometry
        let idx = layout.hit(p)
        let close = idx.flatMap { contentLayout($0,rect: layout.rects[$0]).close }?.contains(p) ?? false
        if idx != hoverIdx || close != hoverClose {
            hoverIdx = idx; hoverClose = close; needsDisplay = true
        }
    }
    override func mouseMoved(with e: NSEvent) {
        refreshHover(convert(e.locationInWindow, from: nil))
    }
    override func mouseExited(with e: NSEvent) {
        hoverIdx = nil; hoverClose = false
        needsDisplay = true
    }

    override func draw(_ r: NSRect) {
        Theme.titlebar.color.setFill(); NSBezierPath.fill(bounds)
        let layout = geometry
        for (i, t) in tabs.enumerated() {
            let rc = layout.rects[i]
            let scrolling = i >= layout.pinnedCount
            if scrolling && !rc.intersects(layout.viewport) { continue }
            NSGraphicsContext.saveGraphicsState()
            if scrolling { NSBezierPath(rect: layout.viewport).addClip() }
            let sel = i == selected
            let term = termStyle(t)
            // 底 + 边框
            let bg: NSColor
            let border: NSColor
            if sel && term {
                bg = Theme.tabTermBg.color
                border = Theme.tabTermLine.color
            } else if sel {
                bg = Theme.titlebarTab.color
                border = NSColor.white.withAlphaComponent(0.08)
            } else if i == hoverIdx {
                bg = NSColor.white.withAlphaComponent(0.06)
                border = .clear
            } else {
                bg = .clear; border = .clear
            }
            let path = NSBezierPath(roundedRect: rc.insetBy(dx: 0.5, dy: 0.5),
                                    xRadius: 8, yRadius: 8)
            bg.setFill(); path.fill()
            if border != .clear {
                border.setStroke(); path.lineWidth = 1; path.stroke()
            }
            let fg = (sel && term) ? Theme.tabTermFg.color
                                   : Theme.titlebarText.color
            let item = contentLayout(i,rect: rc)
            hbIcon(icon(t),size: 14,tint: fg.withAlphaComponent(0.9)).draw(in: item.icon)
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail
            (t.title as NSString).draw(in: item.title,
                withAttributes: [.font: TabStrip.titleFont,.foregroundColor: fg,.paragraphStyle: para])
            // 瞬时点（共享蓝 / watch 绿红琥珀）
            if !t.shareOn, let d = dot(t), let dr = item.dot {
                let sh = NSShadow()
                sh.shadowColor = d.color
                sh.shadowBlurRadius = 6
                sh.shadowOffset = .zero
                NSGraphicsContext.saveGraphicsState()
                sh.set()
                d.color.setFill()
                NSBezierPath(ovalIn: dr).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
            // 关闭 ×
            if let close = item.close {
                if i == hoverIdx && hoverClose {
                    NSColor.white.withAlphaComponent(0.12).setFill()
                    NSBezierPath(roundedRect: close,xRadius: 4,yRadius: 4).fill()
                }
                hbIcon("x",size: 13,tint: fg.withAlphaComponent(
                    i == hoverIdx && hoverClose ? 1 : 0.5)).draw(in: close.insetBy(dx: 2,dy: 2))
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    private func contentLayout(_ index: Int,rect: NSRect) -> TabItemLayout {
        TabItemLayout(rect: rect,hasDot: dot(tabs[index]) != nil,closable: tabs[index].closable)
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let layout = geometry
        guard let index = layout.hit(point) else { return }
        let tab = tabs[index]
        if contentLayout(index,rect: layout.rects[index]).close?.contains(point) == true { onClose?(index); return }
        onSelect?(index)
        if tab.closable { dragID = tab.id }
    }
    override func mouseDragged(with event: NSEvent) {
        guard let id = dragID, let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        let point = convert(event.locationInWindow, from: nil)
        let layout = geometry
        if point.x < layout.viewport.minX + 18 { scrollOffset = max(0, scrollOffset - 14) }
        else if point.x > layout.viewport.maxX - 18 { scrollOffset = min(layout.maximumOffset, scrollOffset + 14) }
        needsLayout = true; needsDisplay = true
        if let destination = geometry.hit(point), destination != from, tabs[destination].closable {
            onReorder?(from, destination)
        }
    }
    override func mouseUp(with event: NSEvent) { dragID = nil }
}

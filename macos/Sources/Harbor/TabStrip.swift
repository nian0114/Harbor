import AppKit
import CHarbor
import HarborKit

// ---------- 标签条（自绘，对齐 prototype .tabstrip/.tab）----------
// 内容定宽 tab：icon 13 + 标题 13px + 瞬时点 + ×；h34 圆角 8 间距 6；
// 会话 tab 激活 = 绿（term.active），Vault/SFTP = 灰蓝；hover 白 6%。
final class TabStrip: NSView {
    var tabs: [TermTab] = [] { didSet { revealSelected() } }
    var selected: Int = 0 { didSet { revealSelected() } }
    var onSelect: ((Int) -> Void)?
    var onClose: ((Int) -> Void)?
    var onNew: (() -> Void)?
    var onReorder: ((Int, Int) -> Void)?
    let newButton = NSButton()
    private let overflowButton = NSButton()
    private var scrollOffset: CGFloat = 0
    private var dragID: UUID?
    private var hoverIdx: Int?
    private var hoverClose = false
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }

    private static let tabH: CGFloat = 34
    private static let gap: CGFloat = 6
    private static let padX: CGFloat = 12
    private static let innerGap: CGFloat = 7
    private static let minW: CGFloat = 84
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
        var w = TabStrip.padX * 2 + 13 + TabStrip.innerGap + titleW(t)
        if dot(t) != nil { w += 8 + TabStrip.innerGap }
        if t.closable { w += 15 + TabStrip.innerGap }
        return ceil(w)
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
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
                ["id": tab.id.uuidString, "index": i, "rect": NSStringFromRect(g.rects[i]),
                 "visible": g.isFullyVisible(i), "pinned": !tab.closable] as [String: Any]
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
        let close = idx.map { tabs[$0].closable && p.x > layout.rects[$0].maxX - 24 } ?? false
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
            var x = rc.minX + TabStrip.padX
            // 图标 14px
            let img = hbIcon(icon(t), size: 14,
                             tint: fg.withAlphaComponent(0.9))
            img.draw(in: NSRect(x: x, y: rc.midY - 7,
                                width: 14, height: 14))
            x += 14 + TabStrip.innerGap
            // 关闭 ×（右侧固定位）
            let closeW: CGFloat = t.closable ? 15 + TabStrip.innerGap : 0
            let dotW: CGFloat = dot(t) != nil ? 8 + TabStrip.innerGap : 0
            // 标题（截断）
            let tw = max(0, rc.width - TabStrip.padX * 2 - 13 -
                         TabStrip.innerGap - closeW - dotW)
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail
            (t.title as NSString).draw(
                in: NSRect(x: x, y: rc.midY - 8, width: tw, height: 17),
                withAttributes: [.font: TabStrip.titleFont,
                                 .foregroundColor: fg,
                                 .paragraphStyle: para])
            x += tw + TabStrip.innerGap
            // 瞬时点（共享蓝 / watch 绿红琥珀）
            if let d = dot(t) {
                let dr = NSRect(x: x, y: rc.midY - 4, width: 8, height: 8)
                let sh = NSShadow()
                sh.shadowColor = d.color
                sh.shadowBlurRadius = 6
                sh.shadowOffset = .zero
                NSGraphicsContext.saveGraphicsState()
                sh.set()
                d.color.setFill()
                NSBezierPath(ovalIn: dr).fill()
                NSGraphicsContext.restoreGraphicsState()
                x += 8 + TabStrip.innerGap
            }
            // 关闭 ×
            if t.closable {
                let cr = NSRect(x: rc.maxX - TabStrip.padX - 15,
                                y: rc.midY - 8, width: 15, height: 16)
                if i == hoverIdx && hoverClose {
                    NSColor.white.withAlphaComponent(0.12).setFill()
                    NSBezierPath(roundedRect: cr.insetBy(dx: -2, dy: -1),
                                 xRadius: 4, yRadius: 4).fill()
                }
                hbIcon("x", size: 11, tint: fg.withAlphaComponent(
                    i == hoverIdx && hoverClose ? 1 : 0.5)).draw(
                    in: NSRect(x: cr.midX - 5.5, y: cr.midY - 5.5,
                               width: 11, height: 11))
            }
            NSGraphicsContext.restoreGraphicsState()
        }
    }
    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let layout = geometry
        guard let index = layout.hit(point) else { return }
        let tab = tabs[index]
        if tab.closable && point.x > layout.rects[index].maxX - 24 { onClose?(index); return }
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

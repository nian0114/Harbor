import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class WindowChromeTests: XCTestCase {
    private func settle(_ view: NSView) { for _ in 0..<5 { view.layoutSubtreeIfNeeded() } }
    func testSkinSwitchRefreshesChromeWhilePlusRemainsHovered() throws {
        let oldID = Theme.appThemeID,oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:600,height:52))
        let bar = WindowChromeBar(strip:strip,sidebar:TitlebarIconButton(),bell:TitlebarIconButton())
        let first = TermTab(title:"First",view:NSView()),second = TermTab(title:"Second",view:NSView())
        strip.tabs = [first,second]
        let window = NSWindow(contentRect:bar.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = bar
        defer { window.close() }
        func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        strip.newButton.mouseEntered(with:event)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            Theme.reapply(); settle(bar)
            let separator = try XCTUnwrap(descendants(bar).first { $0.accessibilityIdentifier()=="titlebar-separator" })
            XCTAssertEqual(separator.frame,NSRect(x:0,y:0,width:1400,height:1))
            XCTAssertEqual(separator.layer?.backgroundColor,skin.color("titlebar-border").color.cgColor)
            XCTAssertNil(separator.hitTest(.zero))
            XCTAssertEqual(strip.newButton.contentTintColor,skin.color("titlebar-tab-text").color)
            strip.newButton.isEnabled = false
            XCTAssertEqual(strip.newButton.contentTintColor,skin.color("titlebar-text").color)
            XCTAssertNil(strip.newButton.layer?.backgroundColor)
            strip.newButton.isEnabled = true
            XCTAssertEqual(strip.newButton.contentTintColor,skin.color("titlebar-tab-text").color)
            strip.selected = 1; settle(bar)
            let cells = descendants(strip).compactMap { $0 as? TabCell }
            let active = try XCTUnwrap(cells.first { $0.accessibilityIdentifier()=="tab-"+second.id.uuidString })
            let inactive = try XCTUnwrap(cells.first { $0.accessibilityIdentifier()=="tab-"+first.id.uuidString })
            XCTAssertNotNil(active.shadow); XCTAssertNil(inactive.shadow)
            XCTAssertEqual(active.shadow?.shadowColor as? NSColor,skin.color("titlebar-tab-shadow-color").color)
            XCTAssertEqual(active.shadow?.shadowBlurRadius,skin.isDark ? 2 : 1.5)
            XCTAssertEqual(active.layer?.shadowPath?.boundingBox,active.bounds.insetBy(dx:0.5,dy:0.5))
            bar.frame.size.width = 900; settle(bar)
            XCTAssertEqual(separator.frame.width,900)
            XCTAssertEqual(active.layer?.shadowPath?.boundingBox,active.bounds.insetBy(dx:0.5,dy:0.5))
            bar.frame.size.width = 1400; settle(bar)
        }
        strip.newButton.mouseExited(with:event)
        XCTAssertEqual(strip.newButton.contentTintColor,Theme.titlebarText.color)
    }
    func testActualUnreadTransitionsKeepFullCountAndDoNotInterceptBellClicks() throws {
        let center = NotifyCenter(system: NoopSystemNotifier())
        let bell = TitlebarIconButton(frame: NSRect(x: 0,y: 0,width: 33,height: 30))
        let badge = UnreadBadge(); bell.addSubview(badge)
        center.onChange = { badge.setCount(center.unread) }
        var widths: [Int:CGFloat] = [:]
        for index in 1...137 {
            center.post(kind: "info",title: "Fixture \(index)",body: "Body",targetID: nil)
            if [1,9,10,99,100,137].contains(index) {
                settle(bell); widths[index] = badge.frame.width
                XCTAssertEqual(badge.label.stringValue,String(index))
                XCTAssertFalse(badge.isHidden)
                XCTAssertEqual(badge.frame.height,16)
                XCTAssertEqual(badge.frame.maxX,bell.bounds.maxX)
                if bell.isFlipped { XCTAssertEqual(badge.frame.minY,bell.bounds.minY) }
                else { XCTAssertEqual(badge.frame.maxY,bell.bounds.maxY) }
                XCTAssertNil(badge.hitTest(NSPoint(x: badge.bounds.midX,y: badge.bounds.midY)))
                let text = badge.label.alignmentRect(forFrame: badge.label.frame)
                XCTAssertEqual(text.minX,4,accuracy: 0.5)
                XCTAssertGreaterThanOrEqual(text.width,(String(index) as NSString).size(withAttributes: [.font:badge.label.font!]).width)
                XCTAssertEqual(badge.label.font?.pointSize,10)
                XCTAssertEqual(badge.layer?.cornerRadius,8)
                XCTAssertTrue(badge.layer?.animationKeys()?.isEmpty ?? true)
            }
        }
        XCTAssertGreaterThan(try XCTUnwrap(widths[100]),try XCTUnwrap(widths[99]))
        let id = try XCTUnwrap(center.items.last?.id); center.markRead(id)
        XCTAssertEqual(badge.label.stringValue,"136")
        center.markAllRead(); XCTAssertTrue(badge.isHidden)
        center.post(kind: "ok",title: "New",body: "Body",targetID: nil); settle(bell)
        XCTAssertEqual(badge.label.stringValue,"1"); XCTAssertEqual(badge.frame.width,widths[1])
        center.clear(); XCTAssertTrue(badge.isHidden)
        badge.setCount(10000); settle(bell)
        XCTAssertEqual(badge.label.stringValue,"10000")
        XCTAssertGreaterThan(badge.frame.width,bell.bounds.width)
        XCTAssertEqual(bell.layer?.masksToBounds,false)
    }
    func testBarResizingKeepsRightPaddingAndBothControlGroupsApart() {
        let strip = TabStrip(),side = TitlebarIconButton(),bell = TitlebarIconButton()
        let bar = WindowChromeBar(strip: strip,sidebar: side,bell: bell)
        for width: CGFloat in [1400,900,640,1400] {
            bar.frame.size = NSSize(width: width,height: 52); settle(bar)
            XCTAssertTrue(side.isHidden); XCTAssertNil(side.superview)
            XCTAssertEqual(bell.frame.size,NSSize(width: 33,height: 30))
            XCTAssertEqual(bell.frame.midY,26.5)
            XCTAssertEqual(width-bell.frame.maxX,14)
            XCTAssertEqual(bell.frame.minX-strip.frame.maxX,10)
            XCTAssertEqual(strip.frame.minX,84)
            XCTAssertGreaterThanOrEqual(strip.frame.width,0)
        }
    }
    func testButtonsUseImmediateHoverAndClearWhenDisabled() throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved,location: .zero,
            modifierFlags: [],timestamp: 0,windowNumber: 0,context: nil,eventNumber: 0,clickCount: 0,pressure: 0))
        for button in [TitlebarIconButton()] {
            button.mouseEntered(with: event)
            XCTAssertEqual(button.layer?.backgroundColor,NSColor.white.withAlphaComponent(0.08).cgColor)
            XCTAssertEqual(button.layer?.cornerRadius,7)
            XCTAssertTrue(button.layer?.animationKeys()?.isEmpty ?? true)
            button.isEnabled = false; XCTAssertNil(button.layer?.backgroundColor)
            button.mouseExited(with: event); button.isEnabled = true
            XCTAssertNil(button.layer?.backgroundColor)
        }
    }
}

import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class WindowChromeTests: XCTestCase {
    private func settle(_ view: NSView) { for _ in 0..<5 { view.layoutSubtreeIfNeeded() } }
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
            XCTAssertEqual(side.frame.size,NSSize(width: 33,height: 30))
            XCTAssertEqual(bell.frame.size,NSSize(width: 33,height: 30))
            XCTAssertEqual(bell.frame.midY,26)
            XCTAssertEqual(width-bell.frame.maxX,14)
            XCTAssertEqual(bell.frame.minX-side.frame.maxX,6)
            XCTAssertEqual(side.frame.minX-strip.frame.maxX,10)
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

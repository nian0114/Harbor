import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class NotificationLayoutTests: XCTestCase {
    private var center: NotifyCenter!
    override func setUp() { center = NotifyCenter(system: NoopSystemNotifier()) }
    override func tearDown() { center = nil }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    func testEmptyPanelFitsItsContentAtTheTop() throws {
        let panel = NotifyPanel(center: center)
        for _ in 0..<5 { panel.layoutSubtreeIfNeeded() }
        XCTAssertLessThan(panel.bounds.height, 180)
        let title = try XCTUnwrap(descendants(panel).compactMap { $0 as? NSTextField }.first { $0.stringValue == L("暂无通知") })
        let subtitle = try XCTUnwrap(descendants(panel).compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("FR-13") })
        let rect = panel.convert(title.alignmentRect(forFrame: title.frame), from: title.superview)
        XCTAssertLessThan(panel.bounds.maxY-rect.maxY, 90)
        XCTAssertEqual(title.font?.pointSize, 12.5)
        XCTAssertEqual(title.textColor, Theme.text3.color)
        XCTAssertEqual(subtitle.font?.pointSize, 11.5)
        let scroll = try XCTUnwrap(title.enclosingScrollView)
        XCTAssertEqual(scroll.documentView?.isFlipped, true)
    }
    func testNotificationRowsFillWidthAndClearingShrinksThePanel() throws {
        let panel = NotifyPanel(center: center)
        let initial = panel.bounds.height
        for i in 0..<12 {
            center.post(kind: "info", title: "Fixture \(i)",
                body: "Long notification body with enough words to wrap across multiple lines at the actual panel width.", targetID: nil)
        }
        for _ in 0..<5 { panel.layoutSubtreeIfNeeded() }
        let rows = descendants(panel).filter { $0.accessibilityIdentifier() == "notif-item" }
        XCTAssertEqual(rows.count, 12)
        XCTAssertGreaterThan(panel.bounds.height, initial)
        XCTAssertLessThanOrEqual(panel.bounds.height, 480)
        let scroll = try XCTUnwrap(rows.first?.enclosingScrollView)
        XCTAssertGreaterThan(scroll.documentView?.bounds.height ?? 0, scroll.contentSize.height)
        // The whole panel scrolls; eight-point padding is inside its document.
        for row in rows { XCTAssertEqual(row.bounds.width, scroll.contentSize.width - 16, accuracy: 0.5) }
        // The newest item must be at the visual top, not at the bottom of an
        // unflipped NSScrollView document.
        let title = try XCTUnwrap(descendants(rows[0]).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("Fixture") })
        XCTAssertEqual(title.stringValue, "Fixture 11")
        let clear = try XCTUnwrap(descendants(panel).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "notif-clear" })
        clear.performClick(nil)
        XCTAssertTrue(center.items.isEmpty)
        XCTAssertEqual(panel.bounds.height, initial, accuracy: 1)
    }
    func testSizingHonorsTheViewportAndRowClicksKeepStableTargetsAfterNewMessages() throws {
        let target = UUID()
        let id = center.post(kind: "ok", title: "Target fixture", body: String(repeating: "wrapped text ", count: 10), targetID: target)
        let panel = NotifyPanel(center: center)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 250),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0
        window.isMovableByWindowBackground = false
        window.contentView!.addSubview(panel); window.orderBack(nil)
        defer { window.close() }
        var jumped: UUID?
        panel.onJump = { jumped = $0 }
        for i in 0..<10 { center.post(kind: "info", title: "New \(i)", body: "New body", targetID: nil) }
        panel.frame.size = panel.fittedSize(width: 260, maximumHeight: 210)
        XCTAssertEqual(panel.bounds.height, 210)
        XCTAssertEqual(panel.bounds.width, 260)
        let row = try XCTUnwrap(descendants(panel).first { view in
            view.accessibilityIdentifier() == "notif-item" && descendants(view).contains {
                ($0 as? NSTextField)?.stringValue == "Target fixture"
            }
        })
        panel.layoutSubtreeIfNeeded()
        row.scrollToVisible(row.bounds)
        let point = row.convert(NSPoint(x: 4, y: row.bounds.midY), to: nil)
        let up = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp, location: point,
            modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
        NSApp.postEvent(up, atStart: true)
        let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point,
            modifierFlags: [], timestamp: 1, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        window.sendEvent(down)
        XCTAssertEqual(jumped, target)
        XCTAssertEqual(center.items.first { $0.id == id }?.unread, false)
        XCTAssertTrue(center.items.filter { $0.id != id }.allSatisfy(\.unread))
    }

    func testHeaderButtonsUseMeasuredSmallPaddingAndNativeHeight() throws {
        let panel=NotifyPanel(center:center)
        for _ in 0..<5 { panel.layoutSubtreeIfNeeded() }
        let buttons=descendants(panel).compactMap { $0 as? HBtn }.filter { $0.accessibilityIdentifier().hasPrefix("notif-") }
        XCTAssertEqual(buttons.count,2)
        for button in buttons {
            XCTAssertTrue(button.usesMeasuredContent)
            XCTAssertEqual(button.frame.size,button.paddedContentSize)
            let head=try XCTUnwrap(button.superview)
            XCTAssertEqual(head.bounds.height,button.paddedContentSize.height+16,accuracy:0.5)
        }
    }
    func testUnreadAndReadHoverUseIndependentImmediateColors() throws {
        let previous=Theme.mode;defer { Theme.mode=previous;Theme.reapply() };Theme.mode = .light
        center.post(kind:"ok",title:"State fixture",body:"Wrapped body",targetID:nil)
        let panel=NotifyPanel(center:center)
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0))
        func row() throws -> NSView { try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier()=="notif-item" }) }
        let unread=try row();XCTAssertEqual(unread.layer?.backgroundColor,Theme.RGBA(0xf0f6ff).color.cgColor)
        unread.mouseEntered(with:event)
        XCTAssertEqual(unread.layer?.backgroundColor,Theme.RGBA(0xe5effc).color.cgColor)
        XCTAssertTrue(unread.layer?.animationKeys()?.isEmpty ?? true)
        XCTAssertEqual(Theme.sel,Theme.RGBA(0xeaf2fd))
        Theme.mode = .dark;Theme.reapply()
        XCTAssertEqual(unread.layer?.backgroundColor,Theme.RGBA(0x2b3a55).color.cgColor)
        Theme.mode = .light;Theme.reapply();unread.mouseExited(with:event)
        XCTAssertEqual(unread.layer?.backgroundColor,Theme.RGBA(0xf0f6ff).color.cgColor)
        center.markAllRead();let read=try row();read.mouseEntered(with:event)
        XCTAssertEqual(read.layer?.backgroundColor,Theme.RGBA(0xf2f5f9).color.cgColor)
        read.mouseExited(with:event);XCTAssertNil(read.layer?.backgroundColor)
    }
    func testRowKeepsTenPointTitleAndTimePaddingWhileBodyWraps() throws {
        center.post(kind:"info",title:"Layout title",body:String(repeating:"Notification wrapping words ",count:10),targetID:nil)
        let panel=NotifyPanel(center:center)
        panel.frame.size=panel.fittedSize(width:360,maximumHeight:480)
        for _ in 0..<5 { panel.layoutSubtreeIfNeeded() }
        let row=try XCTUnwrap(descendants(panel).first { $0.accessibilityIdentifier()=="notif-item" })
        let fields=descendants(row).compactMap { $0 as? NSTextField }
        let title=try XCTUnwrap(fields.first { $0.stringValue=="Layout title" })
        let time=try XCTUnwrap(fields.first { $0.stringValue==center.items[0].time })
        let titleRect=row.convert(title.alignmentRect(forFrame:title.frame),from:title.superview)
        let timeRect=row.convert(time.alignmentRect(forFrame:time.frame),from:time.superview)
        XCTAssertEqual(row.bounds.maxY-titleRect.maxY,10,accuracy:0.5)
        XCTAssertEqual(timeRect.minY,10,accuracy:0.5)
        let body=try XCTUnwrap(fields.compactMap { $0 as? VWrappingLabel }.first { $0.accessibilityIdentifier() == "notif-row-body" })
        let para=try XCTUnwrap(body.attributedStringValue.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)
        XCTAssertEqual(para.minimumLineHeight,17.4,accuracy:0.01);XCTAssertEqual(para.maximumLineHeight,17.4,accuracy:0.01)
        XCTAssertGreaterThan(body.frame.height,30)
    }
    func testNativePanelShadowSurvivesAttachmentAndResizing() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        Theme.appThemeID = "harbor-light"; Theme.mode = .light
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:700,height:500),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        defer { window.close() }
        let panel=NotifyPanel(center:center);window.contentView!.addSubview(panel)
        for width: CGFloat in [380,320,380] {
            panel.frame.size=panel.fittedSize(width:width,maximumHeight:430);panel.needsLayout=true;panel.layoutSubtreeIfNeeded()
            let shadow=try XCTUnwrap(panel.shadow)
            XCTAssertEqual(shadow.shadowBlurRadius,25)
            XCTAssertEqual(shadow.shadowOffset,NSSize(width:0,height:-18))
            let color=try XCTUnwrap((shadow.shadowColor as? NSColor)?.usingColorSpace(.sRGB))
            XCTAssertEqual(color.redComponent,12.0/255,accuracy:0.0001);XCTAssertEqual(color.alphaComponent,0.22,accuracy:0.0001)
            XCTAssertEqual(panel.layer?.masksToBounds,false)
            XCTAssertEqual(panel.layer?.shadowPath?.boundingBox.width,width)
        }
        withExtendedLifetime(window) {}
    }
}

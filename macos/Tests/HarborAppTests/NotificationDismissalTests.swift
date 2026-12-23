import AppKit
import XCTest
@testable import Harbor

final class NotificationDismissalTests:AppControllerTestCase {
    private final class Receiver:NSView {
        var clicks = 0
        override func acceptsFirstMouse(for event:NSEvent?) -> Bool { true }
        override func mouseDown(with event:NSEvent) { clicks += 1 }
        override func rightMouseDown(with event:NSEvent) { clicks += 1 }
        override func otherMouseDown(with event:NSEvent) { clicks += 1 }
    }
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(_ body:(MainWindow,NSView,NSButton)throws->Void) throws {
        NotifyCenter.shared.clear()
        let reduce = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        let window = MainWindow(); window.isReleasedWhenClosed = false; window.alphaValue = 0; window.orderBack(nil)
        defer { window.close(); NotifyCenter.shared.clear(); ViewEntrance.devReduceMotion = reduce }
        let root = try XCTUnwrap(window.contentView)
        let bell = try XCTUnwrap(all(root).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "bell" })
        try body(window,root,bell)
    }
    private func event(_ type:NSEvent.EventType,_ point:NSPoint,_ window:NSWindow)throws->NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:1,
            windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1))
    }
    func testAllOutsideMouseButtonsDismissAndStillReachTheClickedControl() throws {
        try fixture { window,root,bell in
            let receiver = Receiver(frame:NSRect(x:10,y:100,width:100,height:100)); root.addSubview(receiver)
            for type:NSEvent.EventType in [.leftMouseDown,.rightMouseDown,.otherMouseDown] {
                bell.performClick(nil)
                XCTAssertTrue(root.subviews.contains { $0 is NotifyPanel })
                let point = receiver.convert(NSPoint(x:20,y:20),to:nil)
                window.sendEvent(try event(type,point,window))
                XCTAssertFalse(root.subviews.contains { $0 is NotifyPanel })
                XCTAssertEqual(receiver.clicks,type == .leftMouseDown ? 1 : type == .rightMouseDown ? 2 : 3,"Native event \(type.rawValue) must still reach its receiver")
            }
            XCTAssertEqual(receiver.clicks,3,"Dismissal must not swallow the original event")
            NotifyCenter.shared.post(kind:"ok",title:"after close",body:"",targetID:nil)
            XCTAssertEqual(NotifyCenter.shared.unread,1,"Closing must release the viewing token")
        }
    }
    func testRealBellMarksReadAndPanelInteriorDoesNotDismiss() throws {
        try fixture { window,root,bell in
            NotifyCenter.shared.post(kind:"ok",title:"before opening",body:"",targetID:nil)
            bell.performClick(nil)
            let panel = try XCTUnwrap(root.subviews.compactMap { $0 as? NotifyPanel }.first)
            XCTAssertEqual(NotifyCenter.shared.unread,0)
            let point = panel.convert(NSPoint(x:2,y:2),to:nil)
            window.sendEvent(try event(.rightMouseDown,point,window))
            XCTAssertTrue(panel.superview === root)
            NotifyCenter.shared.post(kind:"ok",title:"while viewing",body:"",targetID:nil)
            XCTAssertEqual(NotifyCenter.shared.unread,0)
            bell.performClick(nil); XCTAssertNil(panel.superview)
        }
    }
    func testLosingWindowFocusDismissesAndEndsViewing() throws {
        try fixture { window,root,bell in
            bell.performClick(nil)
            window.windowDidResignKey(Notification(name:NSWindow.didResignKeyNotification,object:window))
            XCTAssertFalse(root.subviews.contains { $0 is NotifyPanel })
            NotifyCenter.shared.post(kind:"ok",title:"background",body:"",targetID:nil)
            XCTAssertEqual(NotifyCenter.shared.unread,1)
        }
    }
    func testEveryWindowBellTracksChangesAndClosingOnePanelKeepsTheOther() throws {
        NotifyCenter.shared.clear()
        let reduce = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        let first = MainWindow(), second = MainWindow()
        for window in [first, second] {
            window.isReleasedWhenClosed = false; window.alphaValue = 0; window.orderBack(nil)
        }
        defer {
            first.close(); second.close(); NotifyCenter.shared.clear()
            ViewEntrance.devReduceMotion = reduce
        }
        let root1 = try XCTUnwrap(first.contentView), root2 = try XCTUnwrap(second.contentView)
        func badge(_ root: NSView) throws -> UnreadBadge {
            try XCTUnwrap(all(root).compactMap { $0 as? UnreadBadge }.first)
        }
        let badge1 = try badge(root1), badge2 = try badge(root2)
        let bell1 = try XCTUnwrap(all(root1).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "bell" })
        let bell2 = try XCTUnwrap(all(root2).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "bell" })
        NotifyCenter.shared.post(kind:"ok",title:"first",body:"",targetID:nil)
        XCTAssertEqual(badge1.count,1); XCTAssertEqual(badge2.count,1)
        bell1.performClick(nil); bell2.performClick(nil)
        let panel1 = try XCTUnwrap(root1.subviews.compactMap { $0 as? NotifyPanel }.first)
        let panel2 = try XCTUnwrap(root2.subviews.compactMap { $0 as? NotifyPanel }.first)
        NotifyCenter.shared.post(kind:"ok",title:"both viewing",body:"",targetID:nil)
        XCTAssertEqual(badge1.count,0); XCTAssertEqual(badge2.count,0)
        bell1.performClick(nil)
        XCTAssertNil(panel1.superview); XCTAssertTrue(panel2.superview === root2)
        NotifyCenter.shared.post(kind:"ok",title:"second still viewing",body:"",targetID:nil)
        XCTAssertEqual(badge1.count,0); XCTAssertEqual(badge2.count,0)
        bell2.performClick(nil)
        XCTAssertNil(panel2.superview)
        NotifyCenter.shared.post(kind:"ok",title:"background",body:"",targetID:nil)
        XCTAssertEqual(badge1.count,1); XCTAssertEqual(badge2.count,1)
    }
}

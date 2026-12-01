import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class IconCopyFeedbackTests: XCTestCase {
    func testNamedPasteboardAndLatestSuccessfulClickOwnTheFeedbackWithoutMovingTheButton() {
        let pasteboard = NSPasteboard(name: .init("IconCopyFeedbackTests-"+UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let button = VIconBtn(icon:"link")
        button.toolTip = L("复制指纹"); button.frame = NSRect(x:10,y:12,width:28,height:28)
        let frame = button.frame
        var timers: [(TimeInterval, () -> Void)] = [], failures = 0
        let controller = IconCopyFeedback(button:button,value:{ "SHA256:exact fingerprint" },
            write:{ ClipboardCopy.write($0,to:pasteboard) },schedule:{ timers.append(($0,$1)) },failure:{ failures += 1 })
        button.performClick(nil)
        XCTAssertEqual(pasteboard.string(forType:.string),"SHA256:exact fingerprint")
        XCTAssertTrue(button.showsCopySuccess); XCTAssertEqual(button.toolTip,L("已复制 ✓"))
        XCTAssertEqual(button.accessibilityLabel(),L("已复制 ✓")); XCTAssertEqual(button.frame,frame)
        XCTAssertEqual(timers[0].0,1.4)
        XCTAssertTrue(controller.perform()); timers[0].1()
        XCTAssertTrue(button.showsCopySuccess,"An old timer must not clear the newer click")
        button.mouseEntered(with:NSEvent()); button.mouseExited(with:NSEvent())
        button.viewDidChangeEffectiveAppearance()
        XCTAssertTrue(button.showsCopySuccess); XCTAssertEqual(button.frame,frame)
        timers[1].1()
        XCTAssertFalse(button.showsCopySuccess); XCTAssertEqual(button.toolTip,L("复制指纹"))
        XCTAssertEqual(button.accessibilityLabel(),L("复制指纹")); XCTAssertEqual(failures,0)
    }

    func testFailureImmediatelyClearsSuccessAndDismissalDoesNotRetainTheControl() {
        weak var weakButton: VIconBtn?
        weak var weakController: IconCopyFeedback?
        var accepted = true, failures = 0, timers: [() -> Void] = []
        autoreleasepool {
            let button = VIconBtn(icon:"link"); button.toolTip = L("复制指纹")
            weakButton = button
            let controller = IconCopyFeedback(button:button,value:{ "fp" },
                write:{ _ in accepted },schedule:{ _,action in timers.append(action) },failure:{ failures += 1 })
            weakController = controller
            XCTAssertTrue(controller.perform()); XCTAssertTrue(button.showsCopySuccess)
            accepted = false
            XCTAssertFalse(controller.perform()); XCTAssertFalse(button.showsCopySuccess)
            XCTAssertEqual(button.toolTip,L("复制指纹")); XCTAssertEqual(failures,1)
            timers[0](); XCTAssertFalse(button.showsCopySuccess)
        }
        XCTAssertNil(weakButton); XCTAssertNil(weakController)
        timers[0]() // Expiry after a row is recycled must be harmless.
    }
}

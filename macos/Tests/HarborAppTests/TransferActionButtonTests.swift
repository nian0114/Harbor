import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TransferActionButtonTests: XCTestCase {
    private final class Receiver: NSObject {
        var tags: [Int] = []
        @objc func recordTaskAction(_ sender:NSButton) { tags.append(sender.tag) }
    }
    func testCancelBecomesRetryWithoutReplacingTheTargetTaskOrKeyboardFocus() {
        let receiver = Receiver()
        let button = TransferActionButton(target:receiver,action:#selector(Receiver.recordTaskAction(_:)))
        button.tag = 42;button.frame = NSRect(x:20,y:20,width:23,height:23)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:300,height:100),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;window.contentView!.addSubview(button)
        defer { window.close() }
        XCTAssertTrue(window.makeFirstResponder(button))
        button.performClick(nil);XCTAssertEqual(receiver.tags,[42])
        button.showRetry();button.frame.size.width = 46
        XCTAssertTrue(button.isRetry);XCTAssertEqual(button.title,L("重试"))
        XCTAssertTrue(window.firstResponder === button)
        button.isEnabled = false;button.performClick(nil)
        XCTAssertEqual(receiver.tags,[42])
        button.isEnabled = true;button.performClick(nil)
        XCTAssertEqual(receiver.tags,[42,42]);XCTAssertEqual(button.tag,42)
        XCTAssertEqual(button.accessibilityLabel(),L("重试"))
    }
}

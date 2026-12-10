import AppKit
import XCTest
@testable import Harbor

final class TerminalPreviewVisibilityTests: XCTestCase {
    private final class VisibleWindow: NSWindow {
        override var isVisible: Bool { true }
        override var occlusionState: NSWindow.OcclusionState { .visible }
    }
    private func cursorChanges(_ terminal: TerminalView) -> Bool {
        let initial = terminal.appearanceInfo["cursorOn"] as? Bool
        XCTAssertNotNil(initial)
        let deadline = Date(timeIntervalSinceNow:1)
        while Date() < deadline {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02))
            if terminal.appearanceInfo["cursorOn"] as? Bool != initial { return true }
        }
        return false
    }
    func testPreviewBlinkDoesNotInvalidateDetachedOrHiddenAppearancePages() {
        _ = NSApplication.shared
        let preview = TerminalView(preview:true)
        XCTAssertFalse(cursorChanges(preview),"An unmounted appearance page must stay idle")
        let window = VisibleWindow(contentRect:NSRect(x:0,y:0,width:600,height:400),
            styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        let container = NSView(frame:window.contentView!.bounds)
        window.contentView!.addSubview(container); container.addSubview(preview)
        defer { window.close() }
        XCTAssertTrue(cursorChanges(preview),"The visible preview should still blink")
        container.isHidden = true
        XCTAssertFalse(cursorChanges(preview),"A hidden appearance page must stop invalidating its preview")
        container.isHidden = false
        XCTAssertTrue(cursorChanges(preview),"Reopening appearance resumes the preview")
    }
}

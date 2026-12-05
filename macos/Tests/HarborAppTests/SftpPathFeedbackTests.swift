import AppKit
import HarborKit
import QuartzCore
import XCTest
@testable import Harbor

final class SftpPathFeedbackTests: AppControllerTestCase {
    private final class ActionSink: NSObject {
        var calls = 0
        @objc func activate(_ sender: Any?) { calls += 1 }
    }
    func testPathHoverIsImmediateAndNeverOptsIntoGenericPressFeedback() throws {
        let reduced = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = reduced; TactileFeedback.finishAll() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 200),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.orderBack(nil)
        defer { window.close() }
        let crumb = CrumbChip("projects"), arrow = NavGlyph("‹"), sink = ActionSink()
        for (index, button) in [crumb as NSButton, arrow].enumerated() {
            button.frame = NSRect(x: 40+CGFloat(index)*200, y: 80,
                                  width: button.intrinsicContentSize.width, height: button.intrinsicContentSize.height)
            button.target = sink; button.action = #selector(ActionSink.activate(_:))
            window.contentView!.addSubview(button)
            let frame = button.frame
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
            let feedback = TactileFeedback.forView(button)
            XCTAssertNil(TactileFeedback.target(from: button), "Path controls have no generic active selector")
            // Follow the appearance observer's real ordering: capture the old
            // layer, deliver the native hover handler, then its deferred work.
            feedback?.animateAppearanceAfterEvent()
            button.mouseEntered(with: event)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            XCTAssertNil(button.layer?.animation(forKey: "harbor-tactile-backgroundColor"))
            feedback?.update(hovered: true, pressed: true)
            XCTAssertTrue(CATransform3DIsIdentity(button.layer!.transform))
            XCTAssertNil(button.layer?.animation(forKey: "harbor-tactile-transform"))
            XCTAssertEqual(button.frame, frame); XCTAssertEqual(sink.calls, index)
            button.mouseExited(with: event)
            button.performClick(nil); XCTAssertEqual(sink.calls, index+1)
            button.isEnabled = false; button.performClick(nil); XCTAssertEqual(sink.calls, index+1)
            feedback?.finish()
        }
    }
}

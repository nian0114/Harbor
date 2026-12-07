#if DEBUG
import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class DevHoverTargetTests: XCTestCase {
    private final class Probe: HBtn {
        var entered = 0, moved = 0, exited = 0, clicked = 0
        override func mouseEntered(with event: NSEvent) { entered += 1; super.mouseEntered(with: event) }
        override func mouseMoved(with event: NSEvent) { moved += 1 }
        override func mouseExited(with event: NSEvent) { exited += 1; super.mouseExited(with: event) }
    }

    func testHitHoverUsesFlippedParentCoordinatesAndTargetsTheRowButtonWithoutClickingItsNamesake() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let root = FlippedView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        window.contentView = root
        let toolbar = Probe(L("连接")); toolbar.frame = NSRect(x: 20, y: 20, width: 70, height: 30)
        root.addSubview(toolbar)
        let row = NSView(frame: NSRect(x: 160, y: 310, width: 640, height: 52)); root.addSubview(row)
        let button = Probe(L("连接")); button.frame = NSRect(x: 15, y: 7, width: 68, height: 30)
        button.onTap = { button.clicked += 1 }; row.addSubview(button)
        let point = NSPoint(x: 30, y: 22)
        XCTAssertEqual(DevServer.dispatchCaptureHover(in: row, at: point, leaving: false, hit: false), "OK")
        XCTAssertEqual(button.entered, 0)
        XCTAssertEqual(DevServer.dispatchCaptureHover(in: row, at: point, leaving: false, hit: true), "OK target=Probe")
        XCTAssertEqual(button.entered, 1); XCTAssertEqual(button.moved, 1)
        XCTAssertEqual(toolbar.entered, 0); XCTAssertEqual(button.clicked, 0)
        XCTAssertEqual(DevServer.dispatchCaptureHover(in: row, at: point, leaving: true, hit: true), "OK target=Probe")
        XCTAssertEqual(button.exited, 1); XCTAssertEqual(button.clicked, 0)
        button.onTap = nil
    }

    func testOutsideDetachedAndHiddenControlsCannotReceiveTargetedHover() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 250),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 250)); window.contentView = root
        let button = Probe(L("连接")); button.frame = NSRect(x: 40, y: 30, width: 70, height: 30)
        root.addSubview(button); button.isHidden = true
        XCTAssertEqual(DevServer.dispatchCaptureHover(in: root, at: NSPoint(x: 60, y: 40), leaving: false, hit: true), "OK target=NSView")
        XCTAssertEqual(DevServer.dispatchCaptureHover(in: root, at: NSPoint(x: -1, y: 40), leaving: false, hit: true), "ERR point outside view")
        button.removeFromSuperview()
        XCTAssertEqual(DevServer.dispatchCaptureHover(in: button, at: NSPoint(x: 20, y: 10), leaving: false, hit: true), "ERR no window")
        XCTAssertEqual(button.entered, 0); XCTAssertEqual(button.clicked, 0)
    }
}
#endif

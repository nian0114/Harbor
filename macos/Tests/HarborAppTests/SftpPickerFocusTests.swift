import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SftpPickerFocusTests: XCTestCase {
    func testKeyboardTargetFocusUsesTheSkinBorderAndThreePointRingWithoutActivating() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; ViewEntrance.devReduceMotion = reduced; Theme.reapply() }
        ViewEntrance.devReduceMotion = true
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 80)); root.wantsLayer = true
        let row = SftpHostRow(.init(id: nil, name: "Local", subtitle: "fixture", group: "", os: "local"))
        row.frame = NSRect(x: 10, y: 25, width: 340, height: 30); root.addSubview(row)
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = root; window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        let hover = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        var activations = 0
        let target = FocusActionTarget { activations += 1 }; row.target = target; row.action = #selector(FocusActionTarget.fire)
        func pixel(_ x: Int) throws -> [Int] {
            let canvas = try XCTUnwrap(UICaptureBitmap(width: 360, height: 80)); canvas.paint(root, in: root.bounds)
            let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
            var value = [Int](repeating: 0, count: 4); image.getPixel(&value, atX: x, y: 40); return Array(value.prefix(3))
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            root.layer?.backgroundColor = Theme.content.color.cgColor; Theme.reapply()
            XCTAssertTrue(window.makeFirstResponder(row)); root.layoutSubtreeIfNeeded(); Theme.reapply()
            XCTAssertTrue(window.firstResponder === row)
            XCTAssertEqual(activations, 0)
            XCTAssertEqual(try pixel(10), [skin.color("blue").r, skin.color("blue").g, skin.color("blue").b].map { Int(($0*255).rounded()) })
            let ring = skin.color("accent-ring"), bg = skin.color("content")
            let composite = zip([ring.r, ring.g, ring.b], [bg.r, bg.g, bg.b]).map { Int((($0*ring.a+$1*(1-ring.a))*255).rounded()) }
            for x in [7, 8, 9] { XCTAssertTrue(zip(try pixel(x), composite).allSatisfy { abs($0-$1) <= 1 }, "\(skin.id): ring at \(x)") }
            row.mouseEntered(with: hover); Theme.reapply()
            XCTAssertEqual(row.layer?.shadowColor?.alpha, 0, "Focus replaces the hover card shadow")
            XCTAssertEqual(try pixel(10), [skin.color("blue").r, skin.color("blue").g, skin.color("blue").b].map { Int(($0*255).rounded()) })
            XCTAssertTrue(zip(try pixel(8), composite).allSatisfy { abs($0-$1) <= 1 })
            row.mouseExited(with: hover)
            window.makeFirstResponder(nil)
            let background = [bg.r, bg.g, bg.b].map { Int(($0*255).rounded()) }
            XCTAssertEqual(try pixel(8), background, "Blur must remove the ring")
        }
        let space = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        row.keyDown(with: space); XCTAssertEqual(activations, 1)
    }
}

private final class FocusActionTarget: NSObject {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    @objc func fire() { action() }
}

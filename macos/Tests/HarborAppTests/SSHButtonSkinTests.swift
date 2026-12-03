import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHButtonSkinTests: XCTestCase {
    private func surface(_ button: SSHFlowButton) throws -> NSColor {
        let canvas = try XCTUnwrap(UICaptureBitmap(width: Int(button.bounds.width), height: Int(button.bounds.height)))
        canvas.paint(button, in: button.bounds)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(canvas.png)))
        var pixel = [Int](repeating: 0, count: 4)
        bitmap.getPixel(&pixel, atX: 5, y: 5)
        return NSColor(srgbRed: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255,
            blue: Double(pixel[2]) / 255, alpha: Double(pixel[3]) / 255)
    }

    private func check(_ color: NSColor, _ expected: NSColor, file: StaticString = #filePath, line: UInt = #line) throws {
        let target = try XCTUnwrap(expected.usingColorSpace(.sRGB), file: file, line: line)
        XCTAssertEqual(color.redComponent, target.redComponent, accuracy: 1 / 255, file: file, line: line)
        XCTAssertEqual(color.greenComponent, target.greenComponent, accuracy: 1 / 255, file: file, line: line)
        XCTAssertEqual(color.blueComponent, target.blueComponent, accuracy: 1 / 255, file: file, line: line)
    }

    func testSplitHoverUsesTheAccentHoverTokenAndCannotSurviveHideDisableOrDetach() throws {
        let old = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        ViewEntrance.devReduceMotion = true
        let button = SSHFlowButton("Continue", kind: .primary)
        button.joinsSplit = true; button.frame = NSRect(x: 0, y: 0, width: 100, height: 36)
        let window = NSWindow(contentRect: button.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = button; window.orderFrontRegardless()
        defer { window.close() }
        let event = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
        button.mouseEntered(with: event)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            try check(surface(button), Theme.primaryHover.color)
        }
        var calls = 0; button.fire = { calls += 1 }
        button.performClick(nil); XCTAssertEqual(calls, 1)
        button.isHidden = true; button.isHidden = false
        try check(surface(button), Theme.blue.color)
        button.mouseEntered(with: event); button.isEnabled = false
        try check(surface(button), Theme.blue.color)
        button.mouseEntered(with: event)
        button.performClick(nil); XCTAssertEqual(calls, 1)
        button.isEnabled = true
        try check(surface(button), Theme.blue.color)
        button.mouseEntered(with: event); button.removeFromSuperview()
        try check(surface(button), Theme.blue.color)
        XCTAssertEqual(button.frame.size, NSSize(width: 100, height: 36))
    }
}

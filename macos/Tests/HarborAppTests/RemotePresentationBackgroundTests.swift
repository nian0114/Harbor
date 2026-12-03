import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class RemotePresentationBackgroundTests: XCTestCase {
    func testPopoutBackgroundSurvivesThemeChangesAndRestoresWithoutReplacingTheCanvas() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let tab = DesktopTab(hostId: UUID().uuidString, title: "fixture")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { tab.kill(); window.close() }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let canvas = try XCTUnwrap(all(tab.view).compactMap { $0 as? RdCanvasView }.first)
        let viewport = try XCTUnwrap(canvas.enclosingScrollView)
        let wrap = try XCTUnwrap(viewport.superview)
        let desktop = try XCTUnwrap(wrap.superview)
        // No connection or remote framebuffer is needed to check letterboxing.
        desktop.isHidden = false
        func assertBackground(_ expected: [Int], _ skin: String) throws {
            desktop.frame = NSRect(x: 0, y: 0, width: 1400, height: 900)
            desktop.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(UICaptureBitmap(width: 1400, height: 900))
            bitmap.paint(desktop, in: desktop.bounds)
            let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(bitmap.png)))
            var pixel = [Int](repeating: 0, count: 4); image.getPixel(&pixel, atX: 5, y: 450)
            XCTAssertEqual(Array(pixel.prefix(3)), expected, skin)
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            try assertBackground([16, 20, 31], skin.id + " docked")
            tab.moveToPopout(present: false)
            XCTAssertTrue(canvas.window === tab.popoutWindow)
            try assertBackground([10, 14, 24], skin.id + " popout")
            Theme.reapply()
            try assertBackground([10, 14, 24], skin.id + " recolored popout")
            tab.restoreFromPopout(activate: false)
            XCTAssertTrue(canvas.window === window)
            try assertBackground([16, 20, 31], skin.id + " returned")
        }
    }
}

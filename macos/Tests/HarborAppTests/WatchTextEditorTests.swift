import AppKit
import XCTest
@testable import Harbor

final class WatchTextEditorTests: XCTestCase {
    func testRulesAndSampleEditorsDrawTheirActualTextAndWrapAtTheClipWidth() throws {
        for (width, height): (CGFloat, CGFloat) in [(470, 76), (430, 140)] {
            let editor = NSTextView(); editor.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            let scroll = WatchTextEditor.scroll(editor: editor, width: width, height: height)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; defer { window.close() }
            window.contentView = scroll; scroll.frame = NSRect(x: 0, y: 0, width: width, height: height)
            scroll.layoutSubtreeIfNeeded()
            func bitmap() throws -> Data {
                scroll.displayIfNeeded()
                let bitmap = try XCTUnwrap(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
                scroll.cacheDisplay(in: scroll.bounds, to: bitmap)
                return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            }
            let empty = try bitmap()
            editor.string = "fixture: ^HARBOR_WATCH_DONE$\nActual sample output"
            editor.layoutManager?.ensureLayout(for: editor.textContainer!)
            XCTAssertGreaterThan(editor.frame.width, width - 30)
            XCTAssertGreaterThan(editor.visibleRect.width, width - 30)
            XCTAssertTrue(editor.textContainer?.widthTracksTextView == true)
            XCTAssertGreaterThan(editor.layoutManager!.usedRect(for: editor.textContainer!).height, 20)
            XCTAssertNotEqual(try bitmap(), empty)
            editor.string = String(repeating: "long visible rule ", count: 120)
            editor.layoutManager?.ensureLayout(for: editor.textContainer!)
            XCTAssertGreaterThan(editor.frame.height, height)
            XCTAssertLessThanOrEqual(editor.frame.width, scroll.bounds.width)
        }
    }
}

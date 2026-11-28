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
            let accessory = NSView(); accessory.translatesAutoresizingMaskIntoConstraints = false
            accessory.addSubview(scroll)
            NSLayoutConstraint.activate([
                accessory.widthAnchor.constraint(equalToConstant: width),
                scroll.topAnchor.constraint(equalTo: accessory.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: accessory.bottomAnchor),
                scroll.leadingAnchor.constraint(equalTo: accessory.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: accessory.trailingAnchor),
            ])
            DialogRegistry.sizeAccessory(accessory)
            window.contentView!.addSubview(accessory)
            scroll.layoutSubtreeIfNeeded()
            XCTAssertEqual(editor.frame.width, scroll.contentView.bounds.width, accuracy: 1)
            XCTAssertEqual(editor.visibleRect.minX, 0, accuracy: 1)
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

import AppKit
import XCTest
@testable import Harbor

final class WatchTextEditorTests: XCTestCase {
    func testCompactRulesSurfaceKeepsTwoLinesAndScrollsLongDraftAcrossResize() throws {
        let editor = NSTextView()
        let twoLines = "ok: ^HARBOR_DONE$\n!bad: ^HARBOR_FAILED$"
        editor.string = twoLines
        let storage = try XCTUnwrap(editor.textStorage)
        let surface = WatchTextEditor.rulesSurface(editor: editor)
        surface.translatesAutoresizingMaskIntoConstraints = false
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        root.addSubview(surface)
        let width = surface.widthAnchor.constraint(equalToConstant: 474)
        NSLayoutConstraint.activate([width,
            surface.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            surface.topAnchor.constraint(equalTo: root.topAnchor)])
        let scroll = try XCTUnwrap(surface.subviews.first as? NSScrollView)
        let container = try XCTUnwrap(editor.textContainer)
        let manager = try XCTUnwrap(editor.layoutManager)
        func settle() {
            for _ in 0..<4 { root.needsLayout = true; root.layoutSubtreeIfNeeded(); scroll.tile() }
            manager.ensureLayout(for: container)
        }
        settle()
        XCTAssertEqual(surface.frame.height, 52, accuracy: 0.01)
        XCTAssertEqual(scroll.contentSize.height, 50, accuracy: 0.01)
        XCTAssertLessThanOrEqual(manager.usedRect(for: container).maxY + editor.textContainerInset.height,
                                 scroll.contentSize.height)
        XCTAssertTrue(scroll.documentView === editor)
        XCTAssertTrue(editor.textStorage === storage)
        XCTAssertEqual(editor.string, twoLines)

        let draft = String(repeating: "rule: ^HARBOR_WATCH_LONG_OUTPUT_WITH_A_SUFFIX$\n", count: 16)
        editor.string = draft
        let selection = NSRange(location: 2, length: 4)
        editor.setSelectedRange(selection)
        var heights: [CGFloat] = []
        for value: CGFloat in [474, 234, 474] {
            width.constant = value; settle()
            heights.append(manager.usedRect(for: container).height)
            XCTAssertEqual(surface.frame.height, 52, accuracy: 0.01)
            XCTAssertGreaterThan(editor.frame.height, scroll.contentSize.height)
            XCTAssertEqual(editor.frame.width, scroll.contentSize.width, accuracy: 0.5)
            XCTAssertEqual(editor.string, draft)
            XCTAssertEqual(editor.selectedRange(), selection)
            XCTAssertTrue(editor.textStorage === storage)
        }
        XCTAssertGreaterThan(heights[1], heights[0])
        XCTAssertEqual(heights[0], heights[2], accuracy: 0.5)
    }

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

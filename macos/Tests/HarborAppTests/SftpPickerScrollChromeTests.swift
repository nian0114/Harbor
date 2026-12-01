import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpPickerScrollChromeTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ view: NSView, until: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            view.layoutSubtreeIfNeeded()
        } while !until() && Date() < end
    }
    private func mount(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view; settle(view)
        return window
    }
    private func field(_ id: String, in view: NSView) throws -> NSTextField {
        try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? NSTextField)
    }
    private func color(_ view: NSView, at point: NSPoint) throws -> NSColor {
        view.needsDisplay = true
        view.displayIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let x = min(bitmap.pixelsWide - 1, max(0, Int(point.x / view.bounds.width * CGFloat(bitmap.pixelsWide))))
        let y = min(bitmap.pixelsHigh - 1, max(0, Int(point.y / view.bounds.height * CGFloat(bitmap.pixelsHigh))))
        return try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
    }
    private func assertColor(_ actual: NSColor, _ expected: NSColor, file: StaticString = #filePath, line: UInt = #line) {
        let expected = expected.usingColorSpace(.sRGB)!
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.01, file: file, line: line)
    }

    func testPickerAndBrowserFiltersShareMetricsAndPickerFiltersWithoutReturn() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        for (key, value) in ["name": "picker-query-fixture", "address": "fixture.invalid", "proto": "ssh", "user": "tester"] {
            hb_obj_set_str(object, key, value)
        }
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let id = String(cString: hb_obj_id(object)); defer { _ = hb_vault_delete(Vault.shared.vault, id) }
        let view = SftpView(); let window = mount(view); defer { view.teardown(); window.close() }
        view.panes[1].pick(nil); settle(view) { view.panes[1].state == .browse }
        view.panes[1].devFilter(""); settle(view)
        let picker = try field("sftp-selfilter-0", in: view)
        let browser = try field("sftp-filterfield-1", in: view)
        let pickerBox = try XCTUnwrap(picker.superview as? ModalFieldBox)
        let browserBox = try XCTUnwrap(browser.superview as? ModalFieldBox)
        for field in [picker, browser] {
            XCTAssertFalse(field.isBordered); XCTAssertFalse(field.drawsBackground)
            XCTAssertEqual(field.focusRingType, .none)
            XCTAssertEqual(field.font?.pointSize, 13)
            XCTAssertEqual((field.placeholderAttributedString?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 13)
            let alignment = field.alignmentRect(forFrame: field.frame)
            XCTAssertEqual(alignment.height, field.intrinsicContentSize.height, accuracy: 0.5)
            XCTAssertEqual(alignment.midY, field.superview!.bounds.midY, accuracy: 0.5)
        }
        for box in [pickerBox, browserBox] {
            XCTAssertEqual(box.bounds.height, 36, accuracy: 0.5)
            XCTAssertEqual(box.layer?.cornerRadius, 8)
            XCTAssertEqual(box.layer?.borderWidth, 1)
        }
        XCTAssertEqual(pickerBox.convert(pickerBox.bounds, to: view).minY,
                       browserBox.convert(browserBox.bounds, to: view).minY, accuracy: 0.5)
        XCTAssertEqual(pickerBox.convert(pickerBox.bounds, to: view.panes[0].container).minX, 16, accuracy: 0.5)
        window.makeFirstResponder(picker)
        let editor = try XCTUnwrap(picker.currentEditor() as? NSTextView)
        editor.selectAll(nil); editor.insertText("unmatched-picker-query", replacementRange: editor.selectedRange()); settle(view)
        let container = try XCTUnwrap(editor.textContainer), manager = try XCTUnwrap(editor.layoutManager)
        manager.ensureLayout(for: container)
        let renderedLine = editor.convert(manager.usedRect(for: container).offsetBy(dx: editor.textContainerOrigin.x, dy: editor.textContainerOrigin.y), to: pickerBox)
        XCTAssertEqual(renderedLine.midY, pickerBox.bounds.midY, accuracy: 0.5)
        XCTAssertTrue(descendants(view).compactMap { $0 as? HostItem }.filter { !$0.isHiddenOrHasHiddenAncestor }.isEmpty)
        editor.selectAll(nil); editor.insertText("picker-query-fixture", replacementRange: editor.selectedRange()); settle(view)
        XCTAssertEqual(descendants(view).compactMap { $0 as? HostItem }.filter { !$0.isHiddenOrHasHiddenAncestor }.count, 1)
    }

    func testHeaderCornerAndPersistentScrollerUseTheTableSurfacesInBothThemes() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for i in 0..<80 { try Data().write(to: directory.appendingPathComponent(String(format: "file-%03d.txt", i))) }
        let view = SftpView(); let window = mount(view); defer { view.teardown(); window.close() }
        let pane = view.panes[1]; pane.pick(nil); settle(view) { pane.state == .browse }
        pane.browseTo(directory.path, nav: true); settle(view) { pane.shown.count == 80 }
        let scroll = try XCTUnwrap(pane.table.enclosingScrollView)
        let header = try XCTUnwrap(pane.table.headerView)
        let previous = Theme.mode; defer { Theme.mode = previous; Theme.reapply() }
        scroll.autohidesScrollers = false
        for mode: Theme.Mode in [.light, .dark] {
            Theme.mode = mode; Theme.reapply()
            for style: NSScroller.Style in [.legacy, .overlay] {
                scroll.scrollerStyle = style; settle(view)
                XCTAssertEqual(scroll.verticalScroller?.scrollerStyle, style)
                if style == .legacy {
                    let corner = try XCTUnwrap(pane.table.cornerView)
                    let cornerRect = corner.convert(corner.bounds, to: scroll)
                    let headerRect = header.convert(header.bounds, to: scroll)
                    XCTAssertEqual(cornerRect.minY, headerRect.minY, accuracy: 0.5)
                    XCTAssertEqual(cornerRect.height, headerRect.height, accuracy: 0.5)
                    assertColor(try color(corner, at: NSPoint(x: corner.bounds.midX, y: corner.bounds.midY)),
                                try color(header, at: NSPoint(x: 4, y: header.bounds.midY)))
                    for y in [CGFloat(0.25), corner.bounds.height - 0.25] {
                        assertColor(try color(corner, at: NSPoint(x: corner.bounds.midX, y: y)),
                                    try color(header, at: NSPoint(x: 4, y: y)))
                    }
                    let scroller = try XCTUnwrap(scroll.verticalScroller)
                    // Compare composited pixels so a transparent native slot
                    // is measured against the actual file background.
                    assertColor(try color(scroll, at: scroller.convert(NSPoint(x: scroller.bounds.midX, y: scroller.bounds.maxY - 10), to: scroll)),
                                try color(scroll, at: NSPoint(x: 4, y: scroll.bounds.midY)))
                }
            }
        }
    }
}

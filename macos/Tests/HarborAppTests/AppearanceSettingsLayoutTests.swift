import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class AppearanceSettingsLayoutTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func mount() -> (NSWindow, AppearancePanel) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = AppearancePanel(); window.contentView = page
        for _ in 0..<8 { page.layoutSubtreeIfNeeded() }
        return (window, page)
    }
    func testAdditionalPreferencesUseFullWidthSharedSurfacesInANarrowWindow() throws {
        let (window, page) = mount(); defer { window.close() }
        for id in ["appearance-ui-theme", "appearance-language", "appearance-font-family",
                   "appearance-scrollback", "appearance-cursor-style", "appearance-sftp-concurrency"] {
            let input = try XCTUnwrap(descendants(page).compactMap { $0 as? NSControl }.first { $0.accessibilityIdentifier() == id })
            let surface = try XCTUnwrap(input.superview as? ModalFieldBox)
            XCTAssertEqual(surface.bounds.height, input is NSPopUpButton ? 38 : 36, accuracy: 0.5)
            XCTAssertGreaterThan(surface.bounds.width, 400)
            XCTAssertEqual(input.font?.pointSize, 13)
            let rect = surface.convert(surface.bounds, to: page)
            XCTAssertGreaterThanOrEqual(rect.minX, 0); XCTAssertLessThanOrEqual(rect.maxX, page.bounds.width)
        }
        let backup = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "bk-export" } as? HBtn)
        XCTAssertEqual(backup.bounds.height, backup.paddedContentSize.height, accuracy: 0.5)
        XCTAssertTrue(descendants(page).compactMap { $0 as? HBtn }.contains { $0.accessibilityIdentifier() == "appearance-shortcuts-reset" })
    }
    func testShortcutActionsAndTheLastBackupRowRemainReachableAfterResizing() throws {
        let (window, page) = mount(); defer { window.close() }
        let scroll = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "appearance-scroll" } as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        for width: CGFloat in [640, 1200, 640] {
            window.setContentSize(NSSize(width: width, height: 480))
            for _ in 0..<10 { page.layoutSubtreeIfNeeded() }
            let capture = descendants(page).compactMap { $0 as? ShortcutCapButton }
            XCTAssertEqual(capture.count, ShortcutTable.rows.indices.filter(ShortcutTable.editable).count)
            for control in capture {
                XCTAssertGreaterThanOrEqual(control.bounds.height, 32)
                let rect = control.convert(control.bounds, to: document)
                XCTAssertGreaterThanOrEqual(rect.minX, 0); XCTAssertLessThanOrEqual(rect.maxX, document.bounds.width)
            }
            scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, document.bounds.height-scroll.contentSize.height)))
            let backup = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "bk-import" })
            XCTAssertTrue(document.visibleRect.contains(backup.convert(backup.bounds, to: document)))
        }
    }
}

import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class SnippetRefreshEditingTests: XCTestCase {
    private func views(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }

    private func checkVaultRefreshWhileEditing(history: Bool) throws {
        _ = NSApplication.shared
        let vault = try XCTUnwrap(Vault.shared.vault)
        let page = SnippetsPage(frame: NSRect(x: 0, y: 0, width: 1200, height: 848))
        let window = NSWindow(contentRect: page.bounds, styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = page
        defer { window.close() }
        if history {
            try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == "snip-hist" } as? HBtn)
                .performClick(nil)
        }
        let searchID = history ? "hist-search" : "snip-search"
        let input = try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == searchID } as? NSTextField)
        let field = try XCTUnwrap(input.superview as? VField)
        field.stringValue = "retained"
        field.onChange?()
        XCTAssertTrue(window.makeFirstResponder(input))
        let editor = try XCTUnwrap(input.currentEditor() as? NSTextView)
        let selection = NSRange(location: 2, length: 4)
        editor.setSelectedRange(selection)

        // Exercise the real encrypted Vault write and its asynchronous page notification,
        // as with an incoming sync update while the user is filtering either subpage.
        let object = try XCTUnwrap(hb_obj_new("snippet"))
        defer { hb_obj_free(object) }
        let id = String(cString: hb_obj_id(object))
        defer { _ = hb_vault_delete(vault, id) }
        let changed = expectation(forNotification: .hbVaultChanged, object: nil) {
            $0.userInfo?["id"] as? String == id && $0.userInfo?["type"] as? String == "snippet"
        }
        let refreshed = history ? nil : expectation(for: NSPredicate { _, _ in
            self.views(page).contains { $0.accessibilityIdentifier() == "snip-card-" + id }
        }, evaluatedWith: page)
        hb_obj_set_str(object, "title", "retained incoming")
        hb_obj_set_str(object, "body", "echo retained")
        hb_obj_set_str(object, "scope", "global")
        XCTAssertEqual(hb_vault_put(vault, object), HB_OK)
        // Model notifications arrive before the page's coalesced presentation.
        wait(for: [changed] + [refreshed].compactMap { $0 }, timeout: 3)

        let current = try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == searchID } as? NSTextField)
        XCTAssertTrue(current === input, "Data refresh must retain the native search control")
        XCTAssertTrue(window.firstResponder === editor, "An incoming update must not interrupt typing")
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertEqual(editor.string, "retained")
        XCTAssertEqual((current.superview as? VField)?.stringValue, "retained")
        if history {
            let back = try XCTUnwrap(views(page).first { $0.accessibilityIdentifier() == "hist-back" } as? HBtn)
            back.performClick(nil)
            XCTAssertNotNil(views(page).first { $0.accessibilityIdentifier() == "snip-search" })
        } else {
            XCTAssertNotNil(views(page).first { $0.accessibilityIdentifier() == "snip-card-" + id },
                            "The filtered result must still incorporate the incoming object")
        }
    }

    func testIncomingSnippetRetainsActiveSnippetSearchAndUpdatesFilteredResults() throws {
        try checkVaultRefreshWhileEditing(history: false)
    }

    func testIncomingSnippetRetainsActiveHistorySearchAndBackNavigation() throws {
        try checkVaultRefreshWhileEditing(history: true)
    }
}

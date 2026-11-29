import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class DeletionFeedbackTimingTests: XCTestCase {
    func testSlowDeletionRefreshDoesNotShortenTheVisibleNineSecondUndoWindow() throws {
        let object = try XCTUnwrap(hb_obj_new("snippet")); defer { hb_obj_free(object) }
        hb_obj_set_str(object, "title", "Isolated deletion timing fixture")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let id = String(cString: hb_obj_id(object)); defer { _ = hb_vault_delete(Vault.shared.vault, id) }
        let window = NSWindow(contentRect: NSRect(x: 20, y: 80, width: 600, height: 340), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let source = NSView(frame: window.contentView!.bounds); window.contentView!.addSubview(source)
        defer { OperationFeedback.dismissAll(in: window); window.close() }
        var restored = false
        var now: TimeInterval = 100
        DeletionFeedback.delete(id: id, type: "snippet", title: "Isolated deletion timing fixture", from: source,
            onDeleted: { now += 3 }, onUndo: { restored = true }, clock: { now }, didChange: {})
        let card = try XCTUnwrap(window.contentView!.subviews.flatMap(\.subviews).compactMap { $0 as? SftpToast }.first)
        now += 8.999
        XCTAssertEqual(card.phase, .visible)
        card.actionButton?.performClick(nil)
        XCTAssertTrue(restored)
        var value: OpaquePointer?
        XCTAssertEqual(hb_vault_get(Vault.shared.vault, id, &value), HB_OK)
        let actual = try XCTUnwrap(value); defer { hb_obj_free(actual) }
        XCTAssertFalse(hb_obj_tombstone(actual))
    }
}

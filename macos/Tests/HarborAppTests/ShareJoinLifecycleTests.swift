import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ShareJoinLifecycleTests: XCTestCase {
    private let draft = "  harbor://share/isolated-join#c2VjcmV0  "
    private func window() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }
    func testInvalidInputStaysInTheSheetWithoutStartingAConnection() {
        var starts = 0
        let dialog = ShareJoinDialog(join: { _, _, _ in starts += 1; return {} }, onReady: { _ in XCTFail() })
        let parent = window(); dialog.present(in: parent)
        defer { dialog.modal.dismiss(false); parent.close() }
        dialog.submit.performClick(nil)
        XCTAssertEqual(starts, 0); XCTAssertFalse(dialog.error.isHidden)
        dialog.link.stringValue = draft; dialog.code.stringValue = "invalid"
        dialog.submit.performClick(nil)
        XCTAssertEqual(starts, 0); XCTAssertTrue(dialog.submit.isEnabled)
        XCTAssertEqual(dialog.link.stringValue, draft)
        XCTAssertTrue(parent.attachedSheet?.contentView === dialog.modal)
    }
    func testNetworkFailureKeepsBothDraftsAndPreventsDuplicateSubmission() throws {
        var completions: [ShareJoinDialog.Completion] = []
        var requests: [(String, String)] = []
        let dialog = ShareJoinDialog(join: { link, code, complete in
            requests.append((link, code)); completions.append(complete); return {}
        }, onReady: { _ in XCTFail() })
        let parent = window(); dialog.present(in: parent)
        defer { dialog.modal.dismiss(false); parent.close() }
        dialog.link.stringValue = draft; dialog.code.stringValue = "482 913"
        dialog.submit.performClick(nil); dialog.submit.performClick(nil)
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.0, draft.trimmingCharacters(in: .whitespaces))
        XCTAssertEqual(requests.first?.1, "482913")
        XCTAssertFalse(dialog.submit.isEnabled)
        try XCTUnwrap(completions.first)(nil, "Relay unavailable")
        XCTAssertEqual(dialog.error.stringValue, "Relay unavailable")
        XCTAssertTrue(dialog.submit.isEnabled); XCTAssertTrue(dialog.link.isEnabled)
        XCTAssertEqual(dialog.link.stringValue, draft); XCTAssertEqual(dialog.code.stringValue, "482 913")
        XCTAssertTrue(parent.attachedSheet?.contentView === dialog.modal)
        dialog.submit.performClick(nil)
        XCTAssertEqual(requests.count, 2)
    }
    func testCancellationRevokesThePendingRequestAndReleasesALatePeer() throws {
        var completion: ShareJoinDialog.Completion?
        var cancels = 0, released = 0, opened = 0
        let dialog = ShareJoinDialog(join: { _, _, done in
            completion = done; return { cancels += 1 }
        }, release: { context in
            released += 1; ShareService.shared.releasePeer(context)
        }, onReady: { _ in opened += 1 })
        let parent = window(); dialog.present(in: parent)
        defer { dialog.modal.dismiss(false); parent.close() }
        dialog.link.stringValue = draft; dialog.code.stringValue = "482913"
        dialog.submit.performClick(nil); dialog.modal.dismiss(false)
        XCTAssertEqual(cancels, 1)
        let key = [UInt8](repeating: 25, count: 32)
        let owner = try XCTUnwrap(key.withUnsafeBufferPointer { hb_share_owner_new("late-join", $0.baseAddress, Int32(HB_SHARE_VIEW)) })
        defer { hb_share_owner_free(owner) }
        let meta = try XCTUnwrap(hb_share_owner_meta(owner, "Fixture", "host", "Device"))
        defer { free(meta) }
        var error = HB_OK
        let engine = try XCTUnwrap(key.withUnsafeBufferPointer { hb_share_peer_new_member("late-join", $0.baseAddress, meta, "peer", "Fixture", &error) })
        let peer = ShareService.PeerCtx(id: "late-join", role: "member", eng: engine, cb: nil)
        try XCTUnwrap(completion)(peer, nil)
        XCTAssertEqual(opened, 0); XCTAssertEqual(released, 1); XCTAssertNil(peer.eng)
    }
    func testSynchronousFailureCannotLeaveAnOldCancellationAttachedToRetry() {
        var starts = 0, cancellations: [Int] = []
        let dialog = ShareJoinDialog(join: { _, _, completion in
            starts += 1; let attempt = starts
            if attempt == 1 { completion(nil, "Invalid link secret") }
            return { cancellations.append(attempt) }
        }, onReady: { _ in XCTFail() })
        let parent = window(); dialog.present(in: parent)
        defer { dialog.modal.dismiss(false); parent.close() }
        dialog.link.stringValue = draft; dialog.code.stringValue = "482913"
        dialog.submit.performClick(nil)
        XCTAssertTrue(dialog.submit.isEnabled)
        dialog.submit.performClick(nil); dialog.modal.dismiss(false)
        XCTAssertEqual(cancellations, [2])
    }
    func testSuccessfulConnectionIsDeliveredAfterDismissalWithoutCancellingIt() throws {
        let key = [UInt8](repeating: 26, count: 32)
        let owner = try XCTUnwrap(key.withUnsafeBufferPointer { hb_share_owner_new("ready-join", $0.baseAddress, Int32(HB_SHARE_VIEW)) })
        defer { hb_share_owner_free(owner) }
        let meta = try XCTUnwrap(hb_share_owner_meta(owner, "Fixture", "host", "Device"))
        defer { free(meta) }
        var error = HB_OK
        let engine = try XCTUnwrap(key.withUnsafeBufferPointer { hb_share_peer_new_member("ready-join", $0.baseAddress, meta, "peer", "Fixture", &error) })
        let peer = ShareService.PeerCtx(id: "ready-join", role: "member", eng: engine, cb: nil)
        defer { ShareService.shared.releasePeer(peer) }
        let ready = expectation(description: "Deliver the established peer after closing the sheet")
        var cancellations = 0
        let parent = window()
        let dialog = ShareJoinDialog(join: { _, _, completion in
            completion(peer, nil); return { cancellations += 1 }
        }, onReady: { context in
            XCTAssertTrue(context === peer); XCTAssertFalse(context.dead)
            XCTAssertNil(parent.attachedSheet)
            ready.fulfill()
        })
        dialog.present(in: parent)
        defer { dialog.modal.dismiss(false); parent.close() }
        dialog.link.stringValue = draft; dialog.code.stringValue = "482913"
        dialog.submit.performClick(nil)
        wait(for: [ready], timeout: 2)
        XCTAssertEqual(cancellations, 0)
    }
}

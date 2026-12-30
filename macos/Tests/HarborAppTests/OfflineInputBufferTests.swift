import AppKit
import HarborKit
import CHarbor
import XCTest
@testable import Harbor

final class OfflineInputBufferTests: XCTestCase {
    func testRecoveryBannerUsesThemeColors() {
        let old = Theme.appThemeID
        defer { Theme.appThemeID = old; Theme.reapply() }
        let banner = SSHRecoveryBanner()
        let buffer = OfflineInputBuffer(limit: 8)
        banner.update(connected:false, buffer:buffer)
        for theme in ["harbor-light", "midnight-slate"] {
            Theme.appThemeID = theme
            Theme.reapply()
            XCTAssertEqual(banner.layer?.backgroundColor, Theme.pillWaitBg.color.cgColor)
            XCTAssertEqual(banner.message.textColor, Theme.pillWaitFg.color)
            banner.update(connected:true, buffer:buffer)
            XCTAssertEqual(banner.layer?.backgroundColor, Theme.greenPillBg.color.cgColor)
            XCTAssertEqual(banner.message.textColor, Theme.greenPillFg.color)
            XCTAssertNotEqual(banner.layer?.backgroundColor, Theme.pillWaitBg.color.cgColor)
            banner.update(connected:false, buffer:buffer)
        }
        XCTAssertFalse(buffer.append(.paste("123456789")))
        banner.update(connected:true, buffer:buffer)
        XCTAssertEqual(banner.layer?.backgroundColor, Theme.pillWaitBg.color.cgColor)
    }

    func testRecoveryDismissesOnlyAfterEmptyReconnect() {
        let banner = SSHRecoveryBanner(), pending = SSHRecoveryBanner()
        let buffer = OfflineInputBuffer()
        let dismissed = expectation(description:"Empty reconnect timed out")
        banner.onClose = { dismissed.fulfill() }
        pending.onClose = { XCTFail("Buffered input must stay visible") }
        banner.update(connected:true,buffer:buffer)
        XCTAssertTrue(banner.send.isHidden && banner.discard.isHidden)
        pending.update(connected:true,buffer:buffer)
        buffer.append(.paste("pending"))
        pending.update(connected:false,buffer:buffer)
        XCTAssertFalse(pending.send.isEnabled)
        XCTAssertTrue(pending.discard.isEnabled)
        pending.update(connected:true,buffer:buffer)
        XCTAssertFalse(pending.send.isHidden || pending.discard.isHidden)
        XCTAssertTrue(pending.send.isEnabled)
        wait(for:[dismissed],timeout:4)
        XCTAssertEqual(buffer.entries.count,1)
    }

    func testBoundedPasteIsAtomicAndDiscardClearsState() {
        let buffer = OfflineInputBuffer(limit: 8)
        XCTAssertTrue(buffer.append(.paste("abc")))
        XCTAssertFalse(buffer.append(.paste("0123456789")))
        XCTAssertEqual(buffer.entries.count, 1); XCTAssertEqual(buffer.bytes, 3); XCTAssertTrue(buffer.full)
        buffer.clear()
        XCTAssertEqual(buffer.entries.count, 0); XCTAssertEqual(buffer.bytes, 0); XCTAssertFalse(buffer.full)
    }
    func testOfflineTypingAndPasteAreCapturedWithoutBroadcastOrWireWrites() throws {
        final class Output { var count = 0 }
        let vt = try XCTUnwrap(hb_vt_new(8, 60, 10)), output = Output(), buffer = OfflineInputBuffer()
        hb_vt_set_output_fn(vt, { _, count, context in
            Unmanaged<Output>.fromOpaque(context!).takeUnretainedValue().count += count
        }, Unmanaged.passUnretained(output).toOpaque())
        let terminal = TerminalView(); terminal.extVt = vt; terminal.extWritable = true
        defer { terminal.extVt = nil; hb_vt_free(vt) }
        var mirrored = 0; terminal.inputMirror = { _ in mirrored += 1 }
        terminal.offlineInput = { buffer.append($0) }
        terminal.insertText("offline", replacementRange: NSRange(location: NSNotFound, length: 0))
        terminal.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertEqual(buffer.entries.count, 8)
        XCTAssertEqual(output.count, 0); XCTAssertEqual(mirrored, 0)
    }
    func testBufferDoesNotReplayAutomaticallyOrIntoAStaleRevision() throws {
        let session = Session(shell: "/bin/cat", rows: 8, cols: 60, scrollback: 10)
        defer { session.close() }
        let buffer = OfflineInputBuffer(); buffer.append(.paste("buffer-marker"))
        let revision = buffer.revision
        buffer.append(.key(1, 0))
        XCTAssertFalse(buffer.replay(to: session, revision: revision))
        XCTAssertEqual(buffer.entries.count, 2)
        let deadline = Date(timeIntervalSinceNow: 3)
        while !session.inputContext(pane: UUID()).allowed && Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        XCTAssertTrue(buffer.replay(to: session, revision: buffer.revision))
        XCTAssertTrue(buffer.entries.isEmpty)
        let received = expectation(description: "Original PTY receives the buffered line")
        func poll() {
            let text = hb_vt_get_text(session.vt, 0, 0, 7, 59, false)
            let value = text.map { String(cString: $0) } ?? ""; free(text)
            if value.components(separatedBy: "buffer-marker").count >= 3 {
                received.fulfill()
            } else if Date() >= deadline { XCTFail("PTY did not receive the buffered input"); received.fulfill() }
            else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.02, execute: poll) }
        }
        poll(); wait(for: [received], timeout: 4)
    }
}

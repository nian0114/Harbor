import AppKit
import XCTest
import CHarbor
@testable import Harbor

final class TerminalInputTests: XCTestCase {
    private func key(_ code: UInt16, _ characters: String,
                     flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                         timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters,
                         isARepeat: false, keyCode: code)!
    }

    func testExitedLocalSessionRejectsKeyboardAndIME() throws {
        let session = Session(shell: "/usr/bin/true", rows: 24, cols: 80, scrollback: 100)
        XCTAssertNotNil(session.sess)
        let exited = expectation(description: "PTY exited")
        session.onEvent = { event in
            if event.type == HB_SESS_EV_EXIT { exited.fulfill() }
        }
        wait(for: [exited], timeout: 5)
        XCTAssertFalse(session.alive)
        let terminal = TerminalView()
        terminal.session = session
        var mirrored = 0
        terminal.inputMirror = { _ in mirrored += 1 }
        terminal.handleKey(key(0, "a"))
        terminal.handleKey(key(36, "\r"))
        terminal.handleKey(key(8, "c", flags: .control))
        terminal.insertText("ended input", replacementRange: NSRange(location: NSNotFound, length: 0))
        terminal.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        terminal.setMarkedText("composition", selectedRange: NSRange(location: 0, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertEqual(mirrored, 0)
        XCTAssertFalse(terminal.hasMarkedText())
        terminal.selectAll(nil) // Selection remains available after exit.
        session.onEvent = nil
    }

    func testBusyLocalProgramStillReceivesInput() {
        let session = Session(shell: "/bin/cat", rows: 24, cols: 80, scrollback: 100)
        XCTAssertNotNil(session.sess)
        XCTAssertTrue(session.alive)
        let terminal = TerminalView()
        terminal.session = session
        let output = expectation(description: "cat received input")
        var received = false
        session.onEvent = { event in
            guard event.type == HB_SESS_EV_OUTPUT, let vt = session.vt else { return }
            hb_vt_lock(vt)
            let text = hb_vt_get_text(vt, 0, 0, 23, 79, false)
            let contents = text.map { String(cString: $0) } ?? ""
            free(text)
            hb_vt_unlock(vt)
            if !received && contents.contains("harbor-input-check") {
                received = true
                output.fulfill()
            }
        }
        var mirrored = 0
        terminal.inputMirror = { _ in mirrored += 1 }
        terminal.insertText("harbor-input-check\n",
                            replacementRange: NSRange(location: NSNotFound, length: 0))
        wait(for: [output], timeout: 5)
        XCTAssertGreaterThan(mirrored, 0)
        session.onEvent = nil
        session.close()
    }

    func testReadOnlyPeerReportsInputWithoutBroadcasting() throws {
        let vt = try XCTUnwrap(hb_vt_new(24, 80, 100))
        defer { hb_vt_free(vt) }
        let terminal = TerminalView()
        terminal.extVt = vt
        terminal.extWritable = false
        defer { terminal.extVt = nil }
        var feedback = ""
        var mirrored = 0
        terminal.onDeadInput = { feedback += $0 }
        terminal.inputMirror = { _ in mirrored += 1 }
        terminal.insertText("read only",
                            replacementRange: NSRange(location: NSNotFound, length: 0))
        terminal.handleKey(key(36, "\r"))
        XCTAssertEqual(feedback, "read only")
        XCTAssertEqual(mirrored, 0)
    }
}

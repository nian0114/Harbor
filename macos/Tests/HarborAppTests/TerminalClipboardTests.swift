import XCTest
import CHarbor
@testable import Harbor

final class TerminalClipboardTests:XCTestCase {
    func testOnlyEnabledClipboardEventsCanWriteAndNeverRead() throws {
        var event=hb_sess_event();event.type=HB_SESS_EV_CLIPBOARD;event.text=strdup("remote-copy")
        defer { free(event.text) }
        var writes:[String]=[]
        XCTAssertFalse(TerminalClipboard.receive(event,allowed:false) { writes.append($0);return true })
        XCTAssertTrue(writes.isEmpty)
        XCTAssertTrue(TerminalClipboard.receive(event,allowed:true) { writes.append($0);return true })
        XCTAssertEqual(writes,["remote-copy"])
        event.type=HB_SESS_EV_OUTPUT
        XCTAssertFalse(TerminalClipboard.receive(event,allowed:true) { _ in XCTFail("Output is not a clipboard request");return true })
    }
}

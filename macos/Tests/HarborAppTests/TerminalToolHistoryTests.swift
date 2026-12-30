import XCTest
import CHarbor
import HarborFrameTestSupport
@testable import Harbor

final class TerminalToolHistoryTests: XCTestCase {
    func testRemoteHistoryOnDedicatedChannel() throws {
        let dir = URL(fileURLWithPath:"/tmp/hb-board-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false)
        defer { try? FileManager.default.removeItem(at:dir) }
        try "pwd\n".write(to:dir.appendingPathComponent(".bash_history"),atomically:true,encoding:.utf8)
        try ": 100:0;ls\n".write(to:dir.appendingPathComponent(".zsh_history"),atomically:true,encoding:.utf8)
        var status:Int32 = 0
        guard let fixture = hb_test_sshd_start_home(&status,dir.path) else { throw XCTSkip("sshd unavailable \(status)") }
        defer { hb_test_sshd_stop(fixture) }
        var options = hb_ssh_opts()
        hb_test_sshd_options(fixture,&options)
        options.mode = HB_SSH_MODE_SHELL
        let native = try XCTUnwrap(hb_session_new_ssh(&options,24,80,100))
        defer { hb_session_close(native); hb_session_free(native) }
        var ev = hb_sess_event()
        let deadline = Date(timeIntervalSinceNow:12)
        while Date() < deadline {
            guard hb_session_next_event(native,&ev) else { Thread.sleep(forTimeInterval:0.01); continue }
            defer { hb_sess_event_clear(&ev) }
            if ev.type == HB_SESS_EV_CONNECTED {
                XCTAssertTrue(hb_session_request_shell_history(native,42))
            } else if ev.type == HB_SESS_EV_SHELL_HISTORY {
                XCTAssertEqual(ev.code,42)
                XCTAssertTrue(ev.text.str.contains("pwd"))
                XCTAssertTrue(ev.text2.str.contains(": 100:0;ls"))
                return
            }
        }
        XCTFail("No SSH history response")
    }
    func testConsentIsSessionScopedAndRevocable() {
        let a = TerminalToolHistory(), b = TerminalToolHistory()
        a.record("pwd")
        let request = a.begin()
        b.complete(request,"foreign",nil)
        XCTAssertTrue(b.bash.isEmpty)
        a.revoke()
        let next = a.begin()
        a.complete(request,"late",nil)
        XCTAssertTrue(a.loading)
        a.complete(next,"#12345\nwhoami",": 12345:0;ls -l")
        XCTAssertEqual(a.bash,["whoami"])
        XCTAssertEqual(a.zsh,["ls -l"])
        a.revoke()
        XCTAssertEqual(a.current,["pwd"])
        XCTAssertFalse(a.allowed)
        XCTAssertTrue(a.bash.isEmpty && a.zsh.isEmpty)
        a.reset()
        XCTAssertTrue(a.current.isEmpty)
    }
    func testMultilineAndControlCharacters() {
        let text = " hidden\necho \\\ncontinued\nbad\u{1b}control\nls -la"
        XCTAssertEqual(TerminalToolHistory.parse(text,extended:true),["ls -la"])
    }
    func testBoundedRegularFileOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let file = dir.appendingPathComponent("history")
        try (String(repeating:"x",count:40000)+"\npwd\n").write(to:file,atomically:true,encoding:.utf8)
        let tail = try XCTUnwrap(TerminalToolHistory.tail(file))
        XCTAssertEqual(tail.utf8.count,32768)
        XCTAssertEqual(TerminalToolHistory.parse(tail,extended:false),["pwd"])
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:file)
        XCTAssertNil(TerminalToolHistory.tail(link))
        XCTAssertNil(TerminalToolHistory.tail(dir))
    }
}

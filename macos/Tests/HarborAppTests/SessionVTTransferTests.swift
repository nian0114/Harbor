import CHarbor
import XCTest
@testable import Harbor

final class SessionVTTransferTests: XCTestCase {
    func testQuickRestartAfterReconnectDoesNotReuseFreedTerminal() throws {
        let controller = ConnCtl(mode: .shell, quickTarget: "test@127.0.0.1:1", window: nil)
        defer { controller.cancel(); controller.join() }
        controller.start(rows: 24, cols: 80)
        let first = try XCTUnwrap(controller.sess)
        let original = try XCTUnwrap(first.vt)
        first.close()
        let deadline = Date(timeIntervalSinceNow: 3)
        while !first.exited && Date() < deadline {
            first.drain()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertTrue(first.exited)
        controller.reconnectNow()
        let second = try XCTUnwrap(controller.sess)
        XCTAssertNil(first.vt)
        XCTAssertEqual(second.vt, original)

        // Quick tabs restart directly on wake, bypassing reconnectNow().
        controller.start(rows: 30, cols: 90)
        XCTAssertNil(second.vt)
        let current = try XCTUnwrap(controller.sess?.vt)
        var rows: Int32 = 0, cols: Int32 = 0
        hb_vt_size(current, &rows, &cols)
        XCTAssertEqual(rows, 30)
        XCTAssertEqual(cols, 90)
    }

    func testLiveSessionRejectsTransferWithoutTrappingOrLosingItsVT() throws {
        let session = Session(shell: "/bin/cat", rows: 24, cols: 80, scrollback: 100)
        defer { session.free_() }
        let original = try XCTUnwrap(session.vt)
        XCTAssertNil(session.stealVt())
        XCTAssertEqual(session.vt, original)
        XCTAssertTrue(session.alive)
    }
    func testExitedSessionTransfersExactlyOnceAndNullableAccessorsStaySafe() throws {
        let session = Session(shell: "/bin/cat", rows: 24, cols: 80, scrollback: 100)
        defer { session.free_() }
        let original = try XCTUnwrap(session.vt)
        session.close()
        let deadline = Date(timeIntervalSinceNow: 3)
        while !session.exited && Date() < deadline {
            session.drain(); RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertTrue(session.exited)
        let transferred = try XCTUnwrap(session.stealVt())
        defer { hb_vt_free(transferred) }
        XCTAssertEqual(transferred, original)
        XCTAssertNil(session.vt); XCTAssertNil(session.stealVt())
        session.free_()
        XCTAssertNil(session.vt); XCTAssertNil(session.stealVt())
    }
}

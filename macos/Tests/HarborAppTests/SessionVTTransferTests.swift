import CHarbor
import XCTest
@testable import Harbor

final class SessionVTTransferTests: XCTestCase {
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

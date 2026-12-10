import CHarbor
import XCTest
@testable import Harbor

final class SessionDrainTests: XCTestCase {
    func testBusyPTYKeepsEventOrderAndLetsMainQueueWorkRun() throws {
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        defer { session.free_() }
        let native = try XCTUnwrap(session.sess)
        var titles: [Int] = []
        var countWhenOtherWorkRan: Int?
        session.onEvent = { event in
            guard event.type == HB_SESS_EV_TITLE,
                  let value = Int(event.text.str.replacingOccurrences(of: "drain-", with: "")) else { return }
            titles.append(value)
            if titles.count == 1 {
                DispatchQueue.main.async { countWhenOtherWorkRan = titles.count }
            }
        }
        let command = "i=0; while [ $i -lt 500 ]; do printf '\\033]0;drain-%s\\007' $i; i=$((i+1)); done; exit\n"
        command.withCString { hb_session_write(native, $0, command.utf8.count) }
        let end = Date(timeIntervalSinceNow: 5)
        while (!session.exited || titles.count < 500) && Date() < end {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        XCTAssertEqual(titles, Array(0..<500))
        XCTAssertTrue(session.exited)
        XCTAssertLessThan(try XCTUnwrap(countWhenOtherWorkRan), 500)
    }
}

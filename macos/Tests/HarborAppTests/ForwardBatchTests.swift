import XCTest
@testable import Harbor

final class ForwardBatchTests: XCTestCase {
    func testMixedStartReportsSubmittedThenActualCompletionOnce() {
        var states = ["good": FwdStatus(state: .connecting),
                      "bad": FwdStatus(state: .failed, message: "denied")]
        var calls: [(ForwardBatch.Snapshot, Bool, Bool)] = []
        var executed: [String] = []
        let batch = ForwardBatch(ids: ["good", "bad", "good"], status: { states[$0]! },
            execute: { executed.append($0) }, report: { calls.append(($0, $1, $2)) })
        batch.begin()
        XCTAssertEqual(executed, ["good", "bad"])
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].0.total, 2)
        XCTAssertEqual(calls[0].0.pending, 1)
        XCTAssertEqual(calls[0].0.failed, 1)
        XCTAssertEqual(calls[0].0.listening, 0)
        XCTAssertEqual(calls[0].0.failureMessage, "denied")
        XCTAssertFalse(calls[0].1)
        batch.update(); XCTAssertEqual(calls.count, 1)
        states["good"] = FwdStatus(state: .listening, boundPort: 1234)
        batch.update(); batch.update()
        XCTAssertEqual(calls.count, 2)
        XCTAssertTrue(calls[1].1)
        XCTAssertEqual(calls[1].0.pending, 0)
        XCTAssertEqual(calls[1].0.listening, 1)
        XCTAssertEqual(calls[1].0.failed, 1)
    }
    func testDeadlineKeepsReconnectingPendingInsteadOfClaimingSuccess() {
        var now: TimeInterval = 0
        var calls: [(ForwardBatch.Snapshot, Bool, Bool)] = []
        let batch = ForwardBatch(ids: ["slow"], clock: { now },
            status: { _ in FwdStatus(state: .reconnecting) }, execute: { _ in },
            report: { calls.append(($0, $1, $2)) })
        batch.begin()
        now = 29; batch.update(); XCTAssertEqual(calls.count, 1)
        now = 30; batch.update()
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[1].0.pending, 1)
        XCTAssertEqual(calls[1].0.listening, 0)
        XCTAssertTrue(calls[1].1); XCTAssertTrue(calls[1].2)
        batch.update(); XCTAssertEqual(calls.count, 2)
    }
    func testSupersededBatchCannotPublishLateCompletion() {
        var state = FwdStatus(state: .connecting)
        var calls = 0
        let batch = ForwardBatch(ids: ["a"], status: { _ in state }, execute: { _ in },
                                 report: { _, _, _ in calls += 1 })
        batch.begin(); XCTAssertEqual(calls, 1)
        batch.cancel()
        state = FwdStatus(state: .listening)
        batch.update(); batch.begin()
        XCTAssertEqual(calls, 1)
    }
    func testStoreCallbacksDuringSubmissionCannotFinishAnIncompleteBatch() {
        var states: [String: FwdStatus] = [:]
        var reports: [ForwardBatch.Snapshot] = []
        var batch: ForwardBatch!
        batch = ForwardBatch(ids: ["first", "second"],
            status: { states[$0] ?? FwdStatus() }, execute: { id in
                states[id] = FwdStatus(state: .listening)
                batch.update()
            }, report: { snapshot, final, _ in
                XCTAssertTrue(final)
                reports.append(snapshot)
            })
        batch.begin()
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports[0].listening, 2)
        batch = nil
    }
    func testStopCountsRealStatesIncludingAnAlreadyStoppedRule() {
        var states = ["active": FwdStatus(state: .listening), "idle": FwdStatus()]
        var reports: [ForwardBatch.Snapshot] = []
        let batch = ForwardBatch(ids: ["active", "idle"], status: { states[$0]! },
            execute: { states[$0] = FwdStatus(state: .stopped) },
            report: { snapshot, final, timedOut in
                XCTAssertTrue(final); XCTAssertFalse(timedOut)
                reports.append(snapshot)
            })
        batch.begin()
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports[0].stopped, 2)
        XCTAssertEqual(reports[0].listening, 0)
        XCTAssertEqual(reports[0].pending, 0)
    }
}

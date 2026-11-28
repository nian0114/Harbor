import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ShareLifecycleTests: XCTestCase {
    func testStopWaitsForServerAndCoalescesReentrantObservers() {
        let operation = ShareStopOperation()
        var results: [ShareStopOperation.Result] = []
        operation.observe { result in
            results.append(result)
            operation.observe { results.append($0) }
            operation.finish(status: 500)
        }
        operation.observe { results.append($0) }
        XCTAssertTrue(results.isEmpty)
        operation.finish(status: 200)
        operation.finish(status: 0)
        XCTAssertEqual(results, [.confirmed, .confirmed, .confirmed])
    }

    func testNetworkAuthAndServerFailuresNeverClaimRemoteDisconnection() {
        for status in [0, 401, 403, 404, 500, 204] {
            let operation = ShareStopOperation()
            var result: ShareStopOperation.Result?
            operation.observe { result = $0 }
            operation.finish(status: status)
            XCTAssertEqual(result, .localOnly(status: status))
            XCTAssertTrue(result?.isWarning == true)
            XCTAssertTrue(result?.message == L("本机已停止共享；服务端尚未确认结束，请检查网络或账号状态。"))
        }
    }

    func testStoppingMissingShareDoesNotReportServerConfirmed() {
        var result: ShareStopOperation.Result?
        ShareService.shared.stop("absent-lifecycle-test") { result = $0 }
        XCTAssertEqual(result, .alreadyStopped)
    }

    func testModeChangeOnEndedShareReportsFailureWithoutSuccess() {
        var called = false
        ShareService.shared.setMode("absent-lifecycle-test", HB_SHARE_COLLAB) { error in
            called = true; XCTAssertNotNil(error)
        }
        XCTAssertTrue(called)
    }

    func testCancelledPendingPostDeletesOnlyAfterCreationAndNeverMarksActive() throws {
        var requests: [(String, String, ((Int, String?) -> Void)?)] = []
        let account = ShareService.Account(signedIn: { true }, server: { "http://127.0.0.1:1" },
            token: { "isolated-test" }, copyKey: { $0 = [UInt8](repeating: 7, count: 32); return true },
            deviceId: { "test-device" }, deviceName: { "Lifecycle regression" })
        let service = ShareService(account: account) { method, path, _, _, callback in
            requests.append((method, path, callback))
        }
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        defer { session.close(); session.free_() }
        var startErrors = 0, stopResults: [ShareStopOperation.Result] = []
        service.start(sess: session, title: "Local", host: "localhost", mode: HB_SHARE_VIEW) { sid, error in
            XCTAssertNil(sid); XCTAssertNotNil(error); startErrors += 1
        }
        let id = try XCTUnwrap(service.shareForSession(session))
        var duplicateResults = 0
        service.start(sess: session, title: "Duplicate", host: "localhost", mode: HB_SHARE_COLLAB) { sid, error in
            XCTAssertNil(sid); XCTAssertNotNil(error); duplicateResults += 1
        }
        XCTAssertEqual(duplicateResults, 0)
        XCTAssertFalse(service.sessionShared(session))
        XCTAssertEqual(requests.map { $0.0 }, ["POST"])
        service.stop(id) { stopResults.append($0) }
        service.stop(id) { stopResults.append($0) }
        XCTAssertNil(service.shareForSession(session))
        XCTAssertEqual(startErrors, 1)
        XCTAssertEqual(duplicateResults, 1)
        XCTAssertTrue(stopResults.isEmpty)
        XCTAssertEqual(requests.map { $0.0 }, ["POST"])
        requests[0].2?(200, nil)
        XCTAssertEqual(requests.map { $0.0 }, ["POST", "DELETE"])
        XCTAssertEqual(requests[1].1, "/v1/shares/" + id)
        requests[1].2?(403, nil)
        XCTAssertEqual(stopResults, [.localOnly(status: 403), .localOnly(status: 403)])
        XCTAssertFalse(service.sessionShared(session))
    }

    func testFailedPostAfterCancellationCompletesWithoutDeletingUncreatedShare() throws {
        var post: ((Int, String?) -> Void)?
        var methods: [String] = []
        let account = ShareService.Account(signedIn: { true }, server: { nil }, token: { "test" },
            copyKey: { $0 = [UInt8](repeating: 9, count: 32); return true }, deviceId: { nil }, deviceName: { "Test" })
        let service = ShareService(account: account) { method, _, _, _, cb in methods.append(method); post = cb }
        let session = Session(shell: "/bin/sh", rows: 24, cols: 80, scrollback: 100)
        defer { session.close(); session.free_() }
        service.start(sess: session, title: "Local", host: "localhost", mode: HB_SHARE_VIEW)
        let id = try XCTUnwrap(service.shareForSession(session))
        var result: ShareStopOperation.Result?
        service.stop(id) { result = $0 }
        XCTAssertNil(result)
        post?(500, nil)
        XCTAssertEqual(result, .localOnly(status: 0))
        XCTAssertEqual(methods, ["POST"])
    }

}

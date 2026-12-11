import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemoteAppFallbackTests: XCTestCase {
    private func send(_ controller: RemoteAppFallbackController, key: String, stage: hb_rd_rail_stage = HB_RD_RAIL_UNAVAILABLE) {
        var event = hb_rd_event(); event.type = HB_RD_EV_RAIL; event.code = Int32(stage.rawValue)
        key.withCString { event.text = UnsafeMutablePointer(mutating:$0); controller.receive(event) }
    }
    func testReadinessFailuresDeferExactlyOneDesktopFallbackUntilDrainReturns() {
        for reason in RemoteAppFallbackReason.allCases {
            var deferred: [() -> Void] = [], applied: [RemoteAppFallbackReason] = []
            let controller = RemoteAppFallbackController(schedule:{ deferred.append($0) },isCurrent:{ true },fallback:{ applied.append($0) })
            send(controller,key:reason.rawValue); send(controller,key:reason.rawValue)
            XCTAssertTrue(applied.isEmpty); XCTAssertEqual(deferred.count,1)
            deferred[0](); deferred[0](); XCTAssertEqual(applied,[reason])
        }
    }
    func testLateCompletionCannotSwitchANewAttemptOrAnEditedOrClosedTab() {
        var current = true, deferred: [() -> Void] = [], calls = 0
        let controller = RemoteAppFallbackController(schedule:{ deferred.append($0) },isCurrent:{ current },fallback:{ _ in calls += 1 })
        send(controller,key:"channel_unavailable"); current = false; deferred[0](); XCTAssertEqual(calls,0)
        let closed = RemoteAppFallbackController(schedule:{ deferred.append($0) },isCurrent:{ true },fallback:{ _ in calls += 1 })
        send(closed,key:"desktop_not_ready"); closed.cancel(); deferred[1](); XCTAssertEqual(calls,0)
    }
    func testLaunchDenialUnknownExecuteAndProtocolErrorsNeverSelectReadinessFallback() {
        var deferred: [() -> Void] = []
        let controller = RemoteAppFallbackController(schedule:{ deferred.append($0) },isCurrent:{ true },fallback:{ _ in XCTFail("Unexpected fallback") })
        for key in ["not_in_allowlist","file_not_found","session_locked","execution_failed","execute_response_timeout","channel_disconnected","view_only","invalid_window_order",""] {
            send(controller,key:key); send(controller,key:key,stage:HB_RD_RAIL_EXEC_FAILED)
        }
        send(controller,key:"desktop_not_ready",stage:HB_RD_RAIL_EXEC_FAILED)
        XCTAssertTrue(deferred.isEmpty)
        send(controller,key:"desktop_not_ready"); XCTAssertEqual(deferred.count,1)
    }
}

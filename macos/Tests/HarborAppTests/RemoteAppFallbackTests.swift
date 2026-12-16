import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemoteAppFallbackTests: XCTestCase {
    func testReadinessOrLaunchResultSupersedesPendingDesktopSwitch() {
        for stage in [HB_RD_RAIL_READY, HB_RD_RAIL_APP_STARTED, HB_RD_RAIL_EXEC_FAILED] {
            for modal in [false,true] {
                var blocked = modal, actions: [() -> Void] = []
                let controller = RemoteAppFallbackController(schedule:{ actions.append($0) },
                    isCurrent:{ true },blocked:{ blocked },fallback:{ _ in XCTFail("Stale desktop switch") })
                send(controller,key:"desktop_not_ready")
                XCTAssertEqual(actions.count,1)
                if modal { actions.removeFirst()() }
                send(controller,key:"",stage:stage)
                blocked = false
                controller.modalDismissed()
                actions.forEach { $0() }
            }
        }
    }
    func testDisconnectOnlyFallsBackBetweenNegotiationAndReadiness() {
        var connected = hb_rd_event(); connected.type = HB_RD_EV_CONNECTED
        var lost = hb_rd_event(); lost.type = HB_RD_EV_ERROR; lost.code = Int32(HB_RD_ERR_DISCONNECTED.rawValue)
        var auth = lost; auth.code = Int32(HB_RD_ERR_AUTH.rawValue)
        var negotiated = hb_rd_event(); negotiated.type = HB_RD_EV_RAIL; negotiated.code = Int32(HB_RD_RAIL_NEGOTIATED.rawValue)
        var ready = negotiated; ready.code = Int32(HB_RD_RAIL_READY.rawValue)
        var failed = negotiated; failed.code = Int32(HB_RD_RAIL_EXEC_FAILED.rawValue)
        for prefix in [[connected],[negotiated],[connected,negotiated,ready],[connected,negotiated,failed],[connected,negotiated,auth]] {
            let controller = RemoteAppFallbackController(schedule:{ _ in XCTFail("Unexpected reconnect") },isCurrent:{ true },fallback:{ _ in })
            (prefix + [lost]).forEach(controller.receive)
        }
        var deferred: [() -> Void] = [], applied: [RemoteAppFallbackReason] = []
        let controller = RemoteAppFallbackController(schedule:{ deferred.append($0) },isCurrent:{ true },fallback:{ applied.append($0) })
        [negotiated,connected,lost,lost].forEach(controller.receive)
        XCTAssertEqual(deferred.count,1)
        deferred.forEach { $0() }
        XCTAssertEqual(applied,[.desktopNotReady])
    }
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
    func testModalDefersFallbackUntilDismissalAndRechecksAttempt() throws {
        for outcome in ["resume","replace","cancel"] {
            var blocked = true, current = true, actions: [() -> Void] = []
            var applied: [RemoteAppFallbackReason] = []
            let controller = RemoteAppFallbackController(schedule:{ actions.append($0) },
                isCurrent:{ current },blocked:{ blocked },fallback:{ applied.append($0) })
            send(controller,key:"desktop_not_ready")
            try XCTUnwrap(actions.first)()
            XCTAssertTrue(applied.isEmpty)
            controller.modalDismissed()
            try XCTUnwrap(actions.last)() // Another sheet is still open.
            XCTAssertTrue(applied.isEmpty)
            blocked = false
            controller.modalDismissed()
            controller.modalDismissed()
            XCTAssertEqual(actions.count,3)
            if outcome == "replace" { current = false }
            if outcome == "cancel" { controller.cancel() }
            try XCTUnwrap(actions.last)()
            XCTAssertEqual(applied,outcome == "resume" ? [.desktopNotReady] : [])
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

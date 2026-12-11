import AppKit
import CHarbor
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class RemotePointerReleaseTests: XCTestCase {
    private func fixture(remoteApp: Bool = false) throws -> RdSession {
        var options = hb_rd_opts(); options.proto = remoteApp ? HB_RD_RDP : HB_RD_VNC
        options.port = 1; options.connect_timeout_s = 1; options.noninteractive = true
        let session = "app.exe".withCString { program in
            options.remote_app = remoteApp ? program : nil
            return "127.0.0.1".withCString { options.host = $0; return RdSession(opts:&options) }
        }
        let deadline = Date(timeIntervalSinceNow:5)
        while !session.exited && Date() < deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.005)) }
        guard session.exited else {
            session.free_(); XCTFail("Loopback fixture worker did not exit")
            throw NSError(domain:"RemotePointerReleaseTests",code:1)
        }
        session.stopSource()
        return session
    }
    private func take(_ session: RdSession) -> [Int]? {
        var x: Int32 = 0, y: Int32 = 0, buttons: UInt32 = 0
        guard hb_test_rd_take_pointer(session.rd,&x,&y,&buttons) else { return nil }
        return [Int(x),Int(y),Int(buttons)]
    }
    func testCanvasFocusReleaseKeepsTheLastRemotePointerAndDoesNotRepeat() throws {
        let session = try fixture(); defer { session.free_() }
        let canvas = RdCanvasView(frame:.zero)
        canvas.onInput = { if case .releaseAll = $0 { session.releasePointer() } }
        session.pointer(640,480,1); XCTAssertEqual(take(session),[640,480,1])
        session.pointer(732,521,1); XCTAssertEqual(take(session),[732,521,1])
        canvas.releasePressedInput()
        XCTAssertEqual(take(session),[732,521,0],"Focus release must not warp to the desktop origin")
        canvas.releasePressedInput(); XCTAssertNil(take(session))
    }
    func testHoverWheelAndReleasedButtonsDoNotCreateSpuriousReleaseMovement() throws {
        let session = try fixture(); defer { session.free_() }
        session.releasePointer(); XCTAssertNil(take(session))
        for mask: UInt32 in [0,8,16,32,64] {
            session.pointer(73,51,mask); _ = take(session)
            session.releasePointer(); XCTAssertNil(take(session))
        }
        session.pointer(80,90,7); _ = take(session)
        session.releasePointer(); XCTAssertEqual(take(session),[80,90,0])
        session.pointer(81,91,1); _ = take(session)
        session.pointer(82,92,0); _ = take(session)
        session.releasePointer(); XCTAssertNil(take(session))
    }
    func testPeerDragCancellationCanClearCanvasStateBeforeSessionReleasesButtons() throws {
        let session = try fixture(); defer { session.free_() }
        let canvas = RdCanvasView(frame:.zero)
        canvas.onInput = { if case .releaseAll = $0 { session.releasePointer() } }
        session.pointer(211,123,5); _ = take(session)
        canvas.releasePressedInput(releasePointer:false); XCTAssertNil(take(session))
        canvas.releasePressedInput(); XCTAssertEqual(take(session),[211,123,0])
    }
    func testQueuedPointerFinishUpdatesReleasePositionAndRetainsPendingButtonsUntilReleased() throws {
        let session = try fixture(remoteApp:true); defer { session.free_() }
        session.pointer(11,23,5); _ = take(session)
        XCTAssertTrue(session.finishRemoteMove(10,generation:1,interaction:1,rect:CGRect(x:40,y:70,width:400,height:200),
            pointer:CGPoint(x:701.7,y:502.2),pointerDriven:true))
        session.releasePointer()
        XCTAssertEqual(take(session),[702,502,0],"A queued finish can still be revoked; keep a safe release at its final pointer")
        session.releasePointer(); XCTAssertNil(take(session))
    }
    func testKeyboardAndRejectedFinishesLeaveTheLastSentPointerIntact() throws {
        let session = try fixture(remoteApp:true); defer { session.free_() }
        let rect = CGRect(x:40,y:70,width:400,height:200), point = CGPoint(x:700,y:500)
        session.pointer(211,123,2); _ = take(session)
        XCTAssertTrue(session.finishRemoteMove(10,generation:1,interaction:1,rect:rect,pointer:point,pointerDriven:false))
        session.releasePointer(); XCTAssertEqual(take(session),[211,123,0])
        session.pointer(311,223,1); _ = take(session)
        XCTAssertFalse(session.finishRemoteMove(10,generation:0,interaction:2,rect:rect,pointer:point,pointerDriven:true))
        session.releasePointer(); XCTAssertEqual(take(session),[311,223,0])
    }
}

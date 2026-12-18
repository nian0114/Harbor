import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class SSHReconnectSizeTests: XCTestCase {
    private func withController(_ body: (ConnCtl) throws -> Void) throws {
        // A bound, non-listening loopback socket reserves a target that cannot
        // connect to a real SSH server or enter an authentication dialog.
        let fd = socket(AF_INET, SOCK_STREAM, 0); XCTAssertGreaterThanOrEqual(fd,0)
        defer { close(fd) }
        var address = sockaddr_in(); address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET); address.sin_addr.s_addr = inet_addr("127.0.0.1")
        XCTAssertEqual(withUnsafePointer(to:&address) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.bind(fd,$0,socklen_t(MemoryLayout<sockaddr_in>.size)) }
        },0)
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        XCTAssertEqual(withUnsafeMutablePointer(to:&address) {
            $0.withMemoryRebound(to:sockaddr.self,capacity:1) { getsockname(fd,$0,&length) }
        },0)
        let controller = ConnCtl(mode:.shell,quickTarget:"fixture@127.0.0.1:\(UInt16(bigEndian:address.sin_port))",window:nil)
        defer { controller.cancel(); controller.join() }
        controller.start(rows:37,cols:109)
        try body(controller)
    }

    func testRecoveryRetriesFailedHandshakeButStopsOnAuthError() throws {
        try withController { controller in
            var event = hb_sess_event()
            event.type = HB_SESS_EV_ERROR
            event.code = Int32(HB_SSH_ERR_REFUSED.rawValue)
            controller.handleEvent(&event)
            XCTAssertFalse(controller.reconnectPending)

            event.type = HB_SESS_EV_CONNECTED
            controller.handleEvent(&event)
            event.type = HB_SESS_EV_ERROR
            event.code = Int32(HB_SSH_ERR_DISCONNECTED.rawValue)
            controller.handleEvent(&event)
            XCTAssertTrue(controller.reconnectPending)
            controller.reconnectNow()
            event.code = Int32(HB_SSH_ERR_HANDSHAKE.rawValue)
            controller.handleEvent(&event)
            XCTAssertTrue(controller.reconnectPending)
            controller.reconnectNow()
            event.code = Int32(HB_SSH_ERR_AUTH.rawValue)
            controller.handleEvent(&event)
            XCTAssertFalse(controller.reconnectPending)
        }
    }

    func testReconnectUsesCurrentVTSizeInsteadOfTheInitialOrDefaultSize() throws {
        try withController { controller in
            let old = try XCTUnwrap(controller.sess), vt = try XCTUnwrap(old.vt)
            hb_vt_resize(vt,53,137)
            controller.reconnectNow()
            let replacement = try XCTUnwrap(controller.sess)
            XCTAssertFalse(old === replacement)
            var rows:Int32 = 0, cols:Int32 = 0
            hb_vt_size(try XCTUnwrap(replacement.vt),&rows,&cols)
            XCTAssertEqual(rows,53); XCTAssertEqual(cols,137)
        }
    }
}

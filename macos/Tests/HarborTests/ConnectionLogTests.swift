import XCTest
import CHarbor
@testable import HarborKit

final class ConnectionLogTests: XCTestCase {
    private func withVault(_ test: (OpaquePointer) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var key = [UInt8](repeating: 0x39, count: 32)
        var pointer: OpaquePointer?
        XCTAssertEqual(hb_vault_open(directory.appendingPathComponent("vault.db").path, &key, &pointer), HB_OK)
        let vault = try XCTUnwrap(pointer)
        defer { hb_vault_close(vault) }
        try test(vault)
    }
    private func records(_ vault: OpaquePointer) throws -> [[String: Any]] {
        var text: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(hb_vault_log_export_json(vault, &text), HB_OK)
        let json = try XCTUnwrap(text)
        defer { free(json) }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(String(cString: json).utf8)) as? [[String: Any]])
    }
    func testProtocolsShareConnectingConnectedAndNormalCloseSemantics() throws {
        try withVault { vault in
            for proto in ["SSH", "SFTP", "RDP/Tunnel", "VNC"] {
                var now: TimeInterval = 100
                let log = ConnectionLog(vault: vault, user: "fixture", host: "same-name", hostID: proto,
                                        proto: proto, clock: { now })
                var recent = try XCTUnwrap(ConnectionLog.latest(for: proto, in: vault))
                XCTAssertEqual(recent.result, "connecting")
                XCTAssertEqual(recent.duration, -1)
                now = 104
                log.connected()
                recent = try XCTUnwrap(ConnectionLog.latest(for: proto, in: vault))
                XCTAssertEqual(recent.result, "ok")
                XCTAssertEqual(recent.duration, -1)
                XCTAssertEqual(LogFormat.result(recent.result, durationS: recent.duration).1, "on")
                XCTAssertEqual(hb_vault_log_set_saved(vault, log.id, true), HB_OK)
                now = 112.9
                log.finish("ok", reason: nil)
                recent = try XCTUnwrap(ConnectionLog.latest(for: proto, in: vault))
                XCTAssertEqual(recent.result, "ok")
                XCTAssertEqual(recent.duration, 12) // includes handshake, not just the connected phase
            }
            let rows = try records(vault)
            XCTAssertEqual(rows.count, 4)
            // Legacy bookmark storage remains readable, but FR-10 excludes it
            // from exported audit records regardless of the stored value.
            XCTAssertTrue(rows.allSatisfy { $0["saved"] == nil })
        }
    }
    func testFailureCannotBecomeSuccessOnExitOrDisposal() throws {
        try withVault { vault in
            let log = ConnectionLog(vault: vault, user: "u", host: "h", hostID: "stable", proto: "SSH")
            log.connected()
            log.finish("error", reason: "connection reset")
            log.connected()
            log.finish("ok", reason: nil)
            let rows = try records(vault)
            XCTAssertEqual(rows.count, 1)
            XCTAssertEqual(rows[0]["result"] as? String, "error")
            XCTAssertEqual(rows[0]["reason"] as? String, "connection reset")
        }
    }
    func testRecentConnectionUsesHostIdentityAndIgnoresFileTransfer() throws {
        try withVault { vault in
            let first = ConnectionLog(vault: vault, user: "u", host: "duplicate", hostID: "first", proto: "SSH")
            first.finish("timeout", reason: "original attempt")
            let alias = ConnectionLog(vault: vault, user: "u", host: "duplicate", hostID: "second", proto: "RDP")
            alias.connected()
            _ = TransferLog(user: "u", host: "duplicate", hostID: "first", paths: "source → target")
                .append(to: vault, outcome: .completed, duration: 2)
            XCTAssertEqual(ConnectionLog.latest(for: "first", in: vault)?.result, "timeout")
            XCTAssertEqual(ConnectionLog.latest(for: "second", in: vault)?.result, "ok")
            XCTAssertNil(ConnectionLog.latest(for: "missing", in: vault))
            XCTAssertNil(ConnectionLog.latest(for: "", in: vault))
            let latest=ConnectionLog.latestByHost(in: vault)
            XCTAssertEqual(Set(latest.keys),Set(["first","second"]))
            XCTAssertEqual(latest["first"]?.result,"timeout")
            XCTAssertEqual(latest["second"]?.result,"ok")
            alias.finish("ok", reason: nil)
        }
    }
    func testResultRemainsIndependentFromDurationAndLegacyClosedIsSuccessful() {
        XCTAssertEqual(LogFormat.result("ok", durationS: -1).1, "on")
        XCTAssertEqual(LogFormat.result("error", durationS: -1).1, "err")
        XCTAssertEqual(LogFormat.result("closed", durationS: 3).1, "on")
        XCTAssertEqual(LogFormat.result("cancelled", durationS: 0).1, "off")
        XCTAssertEqual(LogFormat.result("interrupted", durationS: 9).1, "wait")
    }
    func testFailureReasonRedactsSensitivePaths() throws {
        try withVault { vault in
            let log = ConnectionLog(vault: vault, user: "u", host: "h", hostID: "stable", proto: "SSH")
            log.finish("error", reason: "cannot open '/Users/alice/N36_SECRET_PATH/key'")
            let rows = try records(vault)
            XCTAssertEqual(rows.count, 1)
            let reason = try XCTUnwrap(rows[0]["reason"] as? String)
            XCTAssertFalse(reason.contains("/Users/alice"))
            XCTAssertFalse(reason.contains("N36_SECRET_PATH"))
            XCTAssertEqual(reason, "cannot open '…'")
        }
    }
}

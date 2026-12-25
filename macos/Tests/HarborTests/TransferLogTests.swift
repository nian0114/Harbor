import XCTest
import CHarbor
@testable import HarborKit

final class TransferLogTests: XCTestCase {
    func testFinalOutcomesPersistSeparatelyFromConnectionLogs() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var key = [UInt8](repeating: 0x52, count: 32)
        var pointer: OpaquePointer?
        XCTAssertEqual(hb_vault_open(directory.appendingPathComponent("vault.db").path, &key, &pointer), HB_OK)
        let vault = try XCTUnwrap(pointer)
        defer { hb_vault_close(vault) }
        for outcome in TransferLog.Outcome.allCases {
            let log = TransferLog(user: "deploy", host: "file · source → destination", hostID: "ssh-destination",
                                  paths: "/original/source/file → /original/destination/file")
            XCTAssertEqual(log.append(to: vault, outcome: outcome, duration: -1,
                error: outcome == .failed ? "permission denied" : nil), HB_OK)
        }
        var text: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(hb_vault_log_export_json(vault, &text), HB_OK)
        let json = try XCTUnwrap(text)
        defer { free(json) }
        let records = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(String(cString: json).utf8)) as? [[String: Any]])
        XCTAssertEqual(records.count, 4)
        XCTAssertEqual(Set(records.compactMap { $0["result"] as? String }), Set(["ok", "error", "cancelled", "skipped"]))
        for record in records {
            XCTAssertEqual(record["proto"] as? String, "SFTP/Transfer")
            XCTAssertEqual(record["host_id"] as? String, "ssh-destination")
            XCTAssertEqual(record["duration_s"] as? Int, 0)
            XCTAssertTrue((record["reason"] as? String)?.hasPrefix("… → …") == true)
            if record["result"] as? String == "error" {
                XCTAssertTrue((record["reason"] as? String)?.hasSuffix("permission denied") == true)
            } else {
                XCTAssertEqual(record["reason"] as? String, "… → …")
            }
        }
    }

    func testSensitivePathsAndErrorsAreRedacted() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var key = [UInt8](repeating: 0x52, count: 32)
        var pointer: OpaquePointer?
        XCTAssertEqual(hb_vault_open(directory.appendingPathComponent("vault.db").path, &key, &pointer), HB_OK)
        let vault = try XCTUnwrap(pointer)
        defer { hb_vault_close(vault) }
        let log = TransferLog(user: "deploy", host: "file · source → destination", hostID: "ssh-destination",
            paths: "/Users/alice/N36_LOCAL_SECRET/source.txt → /srv/N36_REMOTE_SECRET/destination.txt")
        XCTAssertEqual(log.append(to: vault, outcome: .completed, duration: 1), HB_OK)
        XCTAssertEqual(log.append(to: vault, outcome: .failed, duration: 2,
            error: "open '/Users/alice/N36_LOCAL_SECRET/source.txt' failed: permission denied"), HB_OK)
        var text: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(hb_vault_log_export_json(vault, &text), HB_OK)
        let json = try XCTUnwrap(text)
        defer { free(json) }
        let exported = String(cString: json)
        for secret in ["/Users/alice", "N36_LOCAL_SECRET", "/srv/N36_REMOTE_SECRET", "source.txt", "destination.txt"] {
            XCTAssertFalse(exported.contains(secret), "export leaked \(secret)")
        }
        let records = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(exported.utf8)) as? [[String: Any]])
        XCTAssertEqual(records.count, 2)
        XCTAssertTrue(records.allSatisfy { ($0["reason"] as? String)?.hasPrefix("… → …") == true })
        XCTAssertTrue(records.contains { $0["reason"] as? String == "… → …" })
        XCTAssertTrue(records.contains { ($0["reason"] as? String)?.hasSuffix("permission denied") == true })
    }
}

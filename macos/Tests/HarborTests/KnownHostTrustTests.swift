import XCTest
import Foundation
import SQLite3
import CHarbor
@testable import HarborKit

final class KnownHostTrustTests: XCTestCase {
    private var vault: OpaquePointer!
    private var directory: URL!
    private let key = Data(repeating: 0x35, count: 32).base64EncodedString()
    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-trust-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let dek = [UInt8](repeating: 0x24, count: 32)
        XCTAssertEqual(dek.withUnsafeBufferPointer {
            hb_vault_open(directory.appendingPathComponent("vault.db").path, $0.baseAddress, &vault)
        }, HB_OK)
    }
    override func tearDownWithError() throws {
        hb_vault_close(vault)
        try FileManager.default.removeItem(at: directory)
    }
    private func records() -> [(id: String, host: String, port: Int64, type: String, key: String)] {
        var objects: UnsafeMutablePointer<OpaquePointer?>?; var count = 0
        XCTAssertEqual(hb_vault_list(vault, "known", &objects, &count), HB_OK)
        defer { hb_obj_list_free(objects, count) }
        return (0..<count).map {
            let o = objects![$0]!
            return (String(cString: hb_obj_id(o)), String(cString: hb_obj_get_str(o, "host")),
                    hb_obj_get_int(o, "port", 22), String(cString: hb_obj_get_str(o, "keytype")),
                    String(cString: hb_obj_get_str(o, "key")))
        }
    }
    func testSavesRealEndpointAndKeepsIdentityWhenReplacingAcceptedKey() throws {
        XCTAssertEqual(KnownHostTrust.save(vault: vault, line: "[example.test]:2222 ssh-ed25519 \(key)", fingerprint: "SHA256:first"), HB_OK)
        let first = try XCTUnwrap(records().first)
        let replacement = Data(repeating: 0x46, count: 32).base64EncodedString()
        XCTAssertEqual(KnownHostTrust.save(vault: vault, line: "[example.test]:2222 ssh-ed25519 \(replacement)", fingerprint: "SHA256:second"), HB_OK)
        let result = records()
        XCTAssertEqual(result.count, 1); XCTAssertEqual(result[0].id, first.id)
        XCTAssertEqual(result[0].host, "example.test"); XCTAssertEqual(result[0].port, 2222)
        XCTAssertEqual(result[0].key, replacement)
    }
    func testDifferentAlgorithmsOnOneEndpointRemainSeparate() {
        for type in ["ssh-ed25519", "ssh-rsa"] {
            XCTAssertEqual(KnownHostTrust.save(vault: vault, line: "example.test \(type) \(key)", fingerprint: "SHA256:fixture"), HB_OK)
        }
        XCTAssertEqual(Set(records().map(\.type)), ["ssh-ed25519", "ssh-rsa"])
    }
    func testBracketedAndBareIPv6RetainAddressAndPort() {
        for endpoint in ["[::1]:2222", "2001:db8::1"] {
            XCTAssertEqual(KnownHostTrust.save(vault: vault, line: "\(endpoint) ssh-ed25519 \(key)", fingerprint: "SHA256:fixture"), HB_OK)
        }
        XCTAssertTrue(records().contains { $0.host == "::1" && $0.port == 2222 })
        XCTAssertTrue(records().contains { $0.host == "2001:db8::1" && $0.port == 22 })
    }
    func testMalformedInputDoesNotCreateTrust() {
        for line in ["", "example.test ssh-ed25519", "[::1]:0 ssh-ed25519 \(key)", "host,other ssh-ed25519 \(key)", "host ssh-ed25519 invalid!"] {
            XCTAssertEqual(KnownHostTrust.save(vault: vault, line: line, fingerprint: "SHA256:fixture"), HB_ERR_INVALID)
        }
        XCTAssertTrue(records().isEmpty)
    }
    func testWriteFailureReturnsErrorAndPreservesThePreviouslyAcceptedKey() throws {
        XCTAssertEqual(KnownHostTrust.save(vault: vault, line: "host ssh-ed25519 \(key)", fingerprint: "SHA256:old"), HB_OK)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(directory.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER deny_trust BEFORE UPDATE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END", nil, nil, nil), SQLITE_OK)
        let next = Data(repeating: 0x55, count: 32).base64EncodedString()
        XCTAssertEqual(KnownHostTrust.save(vault: vault, line: "host ssh-ed25519 \(next)", fingerprint: "SHA256:new"), HB_ERR_DB)
        XCTAssertEqual(try XCTUnwrap(records().first).key, key)
    }
}

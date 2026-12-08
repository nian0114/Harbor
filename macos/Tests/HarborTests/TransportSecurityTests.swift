import Foundation
import XCTest
@testable import HarborKit

final class TransportSecurityTests: XCTestCase {
    func testTLS13AndOriginIsolationIncludingLoopbackExceptions() {
        let cfg = URLSessionConfiguration.ephemeral
        TransportSecurity.configure(cfg)
        XCTAssertEqual(cfg.tlsMinimumSupportedProtocolVersion, .TLSv13)
        XCTAssertEqual(TransportSecurity.origin(URL(string: "wss://example.com/path")!), "https://example.com:443")
        XCTAssertEqual(TransportSecurity.origin(URL(string: "https://example.com:443/")!), "https://example.com:443")
        XCTAssertNotEqual(TransportSecurity.origin(URL(string: "https://example.com:8443/")!), "https://example.com:443")
        for address in ["http://example.com", "ws://127.attacker.com", "http://127.0.0.1.attacker.com", "https://u:p@example.com"] {
            XCTAssertNil(TransportSecurity.origin(URL(string: address)!))
        }
        for address in ["http://127.0.0.1:8787", "http://localhost:8787", "ws://[::1]:8787"] {
            XCTAssertNotNil(TransportSecurity.origin(URL(string: address)!))
        }
        XCTAssertNil(SyncKit.checkServer("http://127.attacker.com"))
    }
    func testPinsRequireSystemTrustPersistAndRejectChangedKeys() throws {
        var saved: [String: String] = [:]
        let pins = CertificatePins(load: { saved[$0] }, save: { saved[$0] = $1 })
        XCTAssertThrowsError(try pins.validate(origin: "a", pin: "first", trusted: false))
        XCTAssertTrue(saved.isEmpty)
        try pins.validate(origin: "a", pin: "first", trusted: true)
        try pins.validate(origin: "a", pin: "first", trusted: true)
        XCTAssertThrowsError(try pins.validate(origin: "a", pin: "changed", trusted: true))
        XCTAssertEqual(saved["a"], "first")
        try pins.validate(origin: "b", pin: "changed", trusted: true)
        XCTAssertEqual(saved["b"], "changed")
    }
    func testPinStorageFailureDoesNotAcceptTheConnection() {
        let pins = CertificatePins(load: { _ in nil }, save: { _, _ in throw CocoaError(.fileWriteNoPermission) })
        XCTAssertThrowsError(try pins.validate(origin: "a", pin: "first", trusted: true))
    }
    func testSPKIExtractsStableKeysAndRejectsTruncatedCertificates() throws {
        func certificate(_ serial: UInt8) -> Data {
            let tbs: [UInt8] = [0xa0,3,2,1,2,2,1,serial,0x30,0,0x30,0,0x30,0,0x30,0,0x30,3,2,1,9]
            return Data([0x30,UInt8(tbs.count+2),0x30,UInt8(tbs.count)] + tbs)
        }
        let first = try TransportSecurity.publicKeyPin(der: certificate(1))
        XCTAssertEqual(first, try TransportSecurity.publicKeyPin(der: certificate(2)))
        XCTAssertTrue(first.hasPrefix("sha256/"))
        for length in 0..<certificate(1).count {
            XCTAssertThrowsError(try TransportSecurity.publicKeyPin(der: certificate(1).prefix(length)))
        }
    }
}

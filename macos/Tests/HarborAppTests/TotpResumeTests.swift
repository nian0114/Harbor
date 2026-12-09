import Foundation
import Security
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TotpResumeTests: XCTestCase {
    private final class Transport: URLProtocol {
        static var status = 200, body = #"{"totp_enabled":true}"#
        static var requests: [URLRequest] = []
        static var delayed: Transport?
        static var delayStatus = false
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            if request.url?.path == "/v1/totp/status" {
                DispatchQueue.main.async {
                    Self.requests.append(self.request)
                    if Self.delayStatus { Self.delayed = self }
                    else { self.deliver(Self.status, Self.body) }
                }
            } else { deliver(200, #"{"objects":[],"next":0,"more":false}"#) }
        }
        func deliver(_ status: Int, _ body: String) {
            let response = HTTPURLResponse(url: request.url!, statusCode: status,
                httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"application/json"])!
            client?.urlProtocol(self,didReceive:response,cacheStoragePolicy:.notAllowed)
            client?.urlProtocol(self,didLoad:Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }
    private func resumed() throws -> SyncService {
        let sync = try XCTUnwrap(hb_sync_new(Vault.shared.vault)); defer { hb_sync_free(sync) }
        XCTAssertEqual(hb_sync_set_account(sync,"resume-account","fixture@example.invalid","http://127.0.0.1:1","resume-device"),HB_OK)
        let payload = Data((Data(repeating:0x42,count:32).base64EncodedString()+".resume-token").utf8)
        let credentials = LocalSecretStore(read: { (errSecSuccess,payload) },write: { _ in errSecSuccess })
        let configuration = URLSessionConfiguration.ephemeral; configuration.protocolClasses = [Transport.self]
        return SyncService(configuration:configuration,credentialStore:credentials)
    }
    private func settle(_ predicate: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow:3)
        while !predicate() && Date() < deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01)) }
        XCTAssertTrue(predicate())
    }
    override func tearDown() {
        Transport.requests = []; Transport.delayed = nil; Transport.delayStatus = false
        Transport.status = 200; Transport.body = #"{"totp_enabled":true}"#
        super.tearDown()
    }
    func testResumeReadsAuthoritativeStatusWithSavedBearerAndRejectsMalformedState() throws {
        let service = try resumed(); defer { _ = service.logout(false) }
        settle { service.totpStatus == true }
        XCTAssertEqual(Transport.requests.count,1)
        XCTAssertEqual(Transport.requests.first?.httpMethod,"GET")
        XCTAssertEqual(Transport.requests.first?.value(forHTTPHeaderField:"Authorization"),"Bearer resume-token")
        Transport.body = #"{"totp_enabled":false}"#
        let refreshed = expectation(description:"updated server state")
        service.refreshTotpStatus { result in XCTAssertTrue(result.ok); refreshed.fulfill() }
        wait(for:[refreshed],timeout:3); XCTAssertEqual(service.totpStatus,false)
        Transport.body = #"{"totp_enabled":1}"#
        let rejected = expectation(description:"malformed state")
        service.refreshTotpStatus { result in XCTAssertFalse(result.ok); rejected.fulfill() }
        wait(for:[rejected],timeout:3); XCTAssertEqual(service.totpStatus,false)
    }
    func testUnsupportedServerRemainsUnknownAndLateResponseCannotRestoreLoggedOutState() throws {
        Transport.status = 404; Transport.body = #"{"error":"not_found"}"#
        let service = try resumed()
        settle { Transport.requests.count == 1 && !service.isBusy }
        XCTAssertNil(service.totpStatus)
        Transport.delayStatus = true
        service.refreshTotpStatus()
        settle { Transport.delayed != nil }
        _ = service.logout(false)
        Transport.delayed?.deliver(200,#"{"totp_enabled":true}"#)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05))
        XCTAssertNil(service.totpStatus); XCTAssertEqual(service.state,.signedOut)
    }
}

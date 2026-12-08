import Foundation
import CHarbor
import XCTest
@testable import Harbor

final class RecoveryRequestRoutingTests: XCTestCase {
    private final class Transport: URLProtocol {
        static var reply: ((URLRequest) throws -> (Int, Data))?
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            do {
                let (status, data) = try XCTUnwrap(Self.reply)(request)
                let response = HTTPURLResponse(url: request.url!, statusCode: status,
                    httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
                client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            } catch { client?.urlProtocol(self, didFailWithError: error) }
        }
        override func stopLoading() {}
    }

    func testSignedOutRecoveryFinishesOnTheRequestedServerAndPreservesItsResponse() throws {
        XCTAssertEqual(hb_core_init(), 0)
        var registration: UnsafeMutablePointer<CChar>?, words: UnsafeMutablePointer<CChar>?
        var key = [UInt8](repeating: 0, count: 32)
        XCTAssertEqual(hb_sync_register_body("recover@example.invalid", "old-password", "fixture", "macos",
            2, 64 * 1024 * 1024, &registration, &words, &key), HB_OK)
        defer { free(registration); free(words); _ = memset_s(&key, key.count, 0, key.count) }
        let json = try XCTUnwrap(String(cString: try XCTUnwrap(registration)).data(using: .utf8))
        let record = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        let start = try JSONSerialization.data(withJSONObject: ["recovery_token": "fixture-recovery",
            "wrapped_vk_rc": try XCTUnwrap(record["wrapped_vk_rc"])])
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [Transport.self]
        let service = SyncService(configuration: cfg, resume: false)
        XCTAssertEqual(service.state, .signedOut); XCTAssertNil(service.server)
        let requestedServer = "https://recovery.example.invalid/custom"
        var paths: [String] = []
        Transport.reply = { request in
            let url = try XCTUnwrap(request.url)
            XCTAssertEqual(url.host, "recovery.example.invalid")
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
            paths.append(url.path)
            if url.path.hasSuffix("/start") { return (200, start) }
            return (429, Data(#"{"error":"rate_limited","retry_after":7}"#.utf8))
        }
        defer { Transport.reply = nil }
        let completed = expectation(description: "recover finish response")
        service.recover(server: requestedServer, email: "recover@example.invalid",
            words: String(cString: try XCTUnwrap(words)), newPassword: "new-password") { result in
                XCTAssertFalse(result.ok)
                XCTAssertEqual(result.code, "rate_limited")
                XCTAssertEqual(result.retryAfter, 7)
                completed.fulfill()
            }
        wait(for: [completed], timeout: 15)
        XCTAssertEqual(paths, ["/custom/v1/recover/start", "/custom/v1/recover/finish"])
        XCTAssertEqual(service.state, .signedOut)
        XCTAssertFalse(service.isBusy)
    }
}

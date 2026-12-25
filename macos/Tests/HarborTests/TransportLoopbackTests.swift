import Foundation
import Security
import XCTest
@testable import HarborKit

private final class LoopbackChallenge: NSObject, URLSessionDelegate, @unchecked Sendable {
    let policy = TransportSecurity()
    let anchor: SecCertificate?

    init(_ anchor: SecCertificate?) { self.anchor = anchor }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if let anchor, let trust = challenge.protectionSpace.serverTrust {
            // Trust only this request's fixture certificate, never install a system root.
            XCTAssertEqual(SecTrustSetAnchorCertificates(trust, [anchor] as CFArray), errSecSuccess)
        }
        policy.urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }
}

final class TransportLoopbackTests: XCTestCase {
    func testTLSChallengeAndKeychainPin() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                               attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let port = Int.random(in: 49152...65535)
        let url = try XCTUnwrap(URL(string: "https://localhost:\(port)/"))
        let policy = TransportSecurity()
        guard try policy.savedPin(for: url) == nil else { throw XCTSkip("Test origin already pinned") }
        defer { _ = policy.forgetPin(for: url) }
        let paths = ["/opt/homebrew/opt/openssl@3/bin/openssl", "/usr/local/opt/openssl@3/bin/openssl",
                     "/opt/homebrew/bin/openssl", "/usr/local/bin/openssl"]
        guard let tool = paths.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
        else { throw XCTSkip("Loopback TLS tests require Homebrew OpenSSL") }
        func openssl(_ args: [String]) throws -> Process {
            let p = Process()
            p.currentDirectoryURL = root
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            return p
        }
        func request(key: String, trusted: Bool, accepted: Bool, approve: Bool = false) async throws {
            let generate = FileManager.default.fileExists(atPath: root.appendingPathComponent(key).path)
                ? ["-key", key] : ["-newkey", "rsa:2048", "-keyout", key]
            let cert = try openssl(["req", "-x509", "-new", "-nodes", "-days", "1", "-subj", "/CN=localhost",
                                    "-addext", "subjectAltName=DNS:localhost", "-addext", "extendedKeyUsage=serverAuth",
                                    "-out", "leaf.pem"] + generate)
            cert.waitUntilExit()
            XCTAssertEqual(cert.terminationStatus, 0)
            let der = try openssl(["x509", "-in", "leaf.pem", "-outform", "der", "-out", "leaf.der"])
            der.waitUntilExit()
            let data = try Data(contentsOf: root.appendingPathComponent("leaf.der"))
            let leaf = try XCTUnwrap(SecCertificateCreateWithData(nil, data as CFData))
            let server = try openssl(["s_server", "-accept", "127.0.0.1:\(port)", "-cert", "leaf.pem",
                                      "-key", key, "-www", "-tls1_3", "-quiet"])
            defer { if server.isRunning { server.terminate() }; server.waitUntilExit() }
            try await Task.sleep(nanoseconds: 250_000_000)
            guard server.isRunning else { return XCTFail("Loopback server failed to bind") }
            let delegate = LoopbackChallenge(trusted ? leaf : nil)
            let config = URLSessionConfiguration.ephemeral
            TransportSecurity.configure(config)
            config.timeoutIntervalForRequest = 5
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            defer { session.invalidateAndCancel() }
            do {
                let (_, response) = try await session.data(from: url)
                XCTAssertTrue(accepted)
                XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                XCTAssertEqual(try policy.savedPin(for: url), try TransportSecurity.publicKeyPin(der: data))
            } catch {
                XCTAssertFalse(accepted, "\(error)")
                XCTAssertNotNil(delegate.policy.failure(for: url))
                if approve {
                    let fingerprint = try XCTUnwrap(delegate.policy.pendingFingerprint(for: url))
                    XCTAssertThrowsError(try delegate.policy.trustCertificate(for: url, fingerprint: fingerprint + "00"))
                    try delegate.policy.trustCertificate(for: url, fingerprint: fingerprint)
                    let retry = URLSession(configuration: config, delegate: LoopbackChallenge(nil), delegateQueue: nil)
                    defer { retry.invalidateAndCancel() }
                    let (_, response) = try await retry.data(from: url)
                    XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
                    XCTAssertEqual(try policy.savedPin(for: url), "cert-sha256/" + fingerprint)
                }
            }
        }
        try await request(key: "server.key", trusted: false, accepted: false)
        XCTAssertNil(try policy.savedPin(for: url))
        try await request(key: "server.key", trusted: false, accepted: false, approve: true)
        try await request(key: "server.key", trusted: false, accepted: false)
        XCTAssertTrue(policy.forgetPin(for: url))
        try await request(key: "server.key", trusted: true, accepted: true)
        let first = try XCTUnwrap(policy.savedPin(for: url))
        try await request(key: "server.key", trusted: true, accepted: true)
        try await request(key: "new.key", trusted: true, accepted: false)
        XCTAssertEqual(try policy.savedPin(for: url), first)
    }
}

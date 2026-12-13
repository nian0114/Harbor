import XCTest
@testable import HarborKit

final class SSHQuickTargetTests: XCTestCase {
    func testInlinePasswordsAreNotQuickTargets() throws {
        for raw in ["demo:example@host", "ssh demo:example@[fe80::1]:2222", "ssh://demo:example@host"] {
            XCTAssertNil(SSHQuickTarget(raw))
            XCTAssertNil(HostConnectIntent.resolve(raw,hosts:[]))
        }
        let target = try XCTUnwrap(SSHQuickTarget("DOMAIN\\demo@[fe80::1]:2222"))
        XCTAssertEqual(SSHQuickTarget(target.canonical),target)
    }

    func testMissingUserStaysMissingAndIPv6RoundTrips() throws {
        for raw in ["192.0.2.4","example.invalid:2222","ssh [fe80::1]:2200","fe80::1"] {
            let value = try XCTUnwrap(SSHQuickTarget(raw))
            XCTAssertEqual(value.user,""); XCTAssertEqual(value.host.user,"")
            XCTAssertEqual(SSHQuickTarget(value.canonical),value)
        }
        let user = try XCTUnwrap(SSHQuickTarget(" SSH deploy-admin@example.invalid:2222 "))
        XCTAssertEqual(user.user,"deploy-admin"); XCTAssertEqual(user.port,2222)
        XCTAssertEqual(user.address,"example.invalid")
    }
    func testExplicitAddressCannotFallBackToSavedUserOrNameMatches() {
        var saved = HostRec(id:"old"); saved.name = "production.example.invalid"; saved.address = "198.51.100.3"; saved.user = "deploy"
        for raw in ["other@example.invalid","example.invalid:2222","ssh example.invalid"] {
            XCTAssertEqual(HostConnectIntent.resolve(raw,hosts:[saved],visible:[saved],selectedID:saved.id),.quick(SSHQuickTarget.normalized(raw).target))
        }
        XCTAssertEqual(HostConnectIntent.resolve(saved.name,hosts:[saved]),.saved(saved.id))
        XCTAssertEqual(HostConnectIntent.resolve("production",hosts:[saved]),.saved(saved.id))
        for raw in ["ssh ","SSH ","ssh user@host command","host:0","host:65536","user@@host","ssh -p 22 host","host\u{0}"] {
            XCTAssertNil(SSHQuickTarget(raw),raw)
            XCTAssertNil(HostConnectIntent.resolve(raw,hosts:[saved],selectedID:saved.id),raw)
        }
    }
}

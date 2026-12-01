import XCTest
@testable import HarborKit

final class HostConnectIntentTests: XCTestCase {
    private func host(_ id: String, _ name: String, user: String = "") -> HostRec {
        var host = HostRec(id: id)
        host.name = name; host.address = "192.0.2.1"; host.user = user
        return host
    }

    func testSearchIncludesUserProtocolAndTrimsWhitespace() {
        let value = host("one", "production", user: "deploy-admin")
        XCTAssertTrue(value.match("  dpa  "))
        XCTAssertTrue(value.match(" SSH "))
        XCTAssertFalse(value.match("no match"))
    }
    func testSavedNameWinsOverRawTargetAndStaleSelection() {
        let one = host("one", "web-01"), stale = host("stale", "database")
        XCTAssertEqual(HostConnectIntent.resolve(" WEB-01 ", hosts: [stale, one], selectedID: stale.id), .saved(one.id))
        XCTAssertEqual(HostConnectIntent.resolve("web", hosts: [stale, one], selectedID: stale.id), .saved(one.id))
    }
    func testVisibleUserMatchDoesNotConnectTheOldSelectedRow() {
        let old = host("old", "db", user: "root"), shown = host("shown", "app", user: "deploy")
        XCTAssertEqual(HostConnectIntent.resolve("deploy", hosts: [old, shown], visible: [shown], selectedID: old.id), .saved(shown.id))
    }
    func testExactNameCanResolveOutsideTheCurrentGroup() {
        let one = host("one", "web-01"), other = host("other", "database")
        XCTAssertEqual(HostConnectIntent.resolve("web-01", hosts: [one, other], visible: [other]), .saved(one.id))
    }
    func testTemporaryTargetsUseTheCoreAddressGrammar() {
        for query in ["deploy@127.0.0.1:2222", "192.0.2.1", "user@[::1]:2200", "[fe80::1]", "fe80::1"] {
            XCTAssertEqual(HostConnectIntent.resolve(query, hosts: []), .quick(query))
        }
    }
    func testOptionalSSHPrefixProducesTheSameValidatedTarget() {
        for query in ["root@10.10.21.10", "deploy@example.com:2222", "user@[::1]:2200", "[fe80::1]", "fe80::1"] {
            for prefix in ["ssh ", "  ssh   ", "ssh\t"] {
                XCTAssertEqual(HostConnectIntent.resolve(prefix+query+"  ", hosts: []), .quick(query))
            }
        }
        let saved = host("one", "web-01")
        XCTAssertEqual(HostConnectIntent.resolve("ssh web-01", hosts:[saved]), .saved(saved.id))
    }
    func testInvalidQueriesNeverFallBackToSelection() {
        let old = host("old", "database")
        for query in ["@host", "user@", "host:abc", "host:0", "host:65536", "[::1", "user@@host", "bad host", "host/path", "ssh ", "ssh -p 2222 user@host", "ssh user@host command", "ssh user@host:0", "ssh user@@host", "ssh user@host\ncommand"] {
            XCTAssertNil(HostConnectIntent.resolve(query, hosts: [old], visible: [], selectedID: old.id), query)
        }
    }
    func testEmptyInputOnlyUsesAVisibleSelection() {
        let one = host("one", "web-01")
        XCTAssertEqual(HostConnectIntent.resolve("  ", hosts: [one], selectedID: one.id), .saved(one.id))
        XCTAssertNil(HostConnectIntent.resolve("", hosts: [one], visible: [], selectedID: one.id))
    }
}

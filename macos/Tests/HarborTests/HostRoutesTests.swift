import XCTest
@testable import HarborKit

final class HostRoutesTests: XCTestCase {
    private func host(_ id: String, proto: String = "ssh", via: String = "", jumps: [String] = []) -> HostRec {
        var host = HostRec(id: id)
        host.proto = proto; host.address = "192.0.2.1"
        host.via = via; host.jumps = jumps
        return host
    }
    func testOnlyUsableSSHRecordsAreEligible() {
        XCTAssertTrue(HostRoutes.isSSH(host("ssh")))
        XCTAssertTrue(HostRoutes.isSSH(host("legacy", proto: "")))
        for proto in ["local", "rdp", "vnc"] { XCTAssertFalse(HostRoutes.isSSH(host(proto, proto: proto))) }
        var missing = host("missing"); missing.address = " \n"
        XCTAssertFalse(HostRoutes.isSSH(missing))
        missing.address = "host"; missing.port = 65536
        XCTAssertFalse(HostRoutes.isSSH(missing))
    }
    func testOrderedJumpsWinAndLegacyViaMigratesForSSHOnly() {
        XCTAssertEqual(HostRoutes.jumps(for: host("legacy", via: "a")), ["a"])
        XCTAssertEqual(HostRoutes.jumps(for: host("ordered", via: "old", jumps: ["b", "a"])), ["b", "a"])
        XCTAssertEqual(HostRoutes.jumps(for: host("desktop", proto: "rdp", via: "a")), [])
    }
    func testMissingAndNonSSHDependenciesAreRejected() {
        XCTAssertEqual(HostRoutes.validate(["missing"], targetID: "target", hosts: []), .unavailable("missing"))
        XCTAssertEqual(HostRoutes.validate(["rdp"], targetID: "target", hosts: [host("rdp", proto: "rdp")]), .unavailable("rdp"))
        XCTAssertEqual(HostRoutes.validate(["a"], targetID: "target", hosts: [host("a", via: "missing")]), .unavailable("missing"))
    }
    func testDirectIndirectAndIndependentDependencyCyclesAreRejected() {
        XCTAssertEqual(HostRoutes.validate(["target"], targetID: "target", hosts: []), .cycle)
        XCTAssertEqual(HostRoutes.validate(["a"], targetID: "target", hosts: [host("a", via: "target")]), .cycle)
        XCTAssertEqual(HostRoutes.validate(["a"], targetID: nil, hosts: [host("a", via: "b"), host("b", via: "a")]), .cycle)
        XCTAssertEqual(HostRoutes.validate(["a", "a"], targetID: nil, hosts: [host("a")]), .cycle)
    }
    func testSharedDependencyIsNotMistakenForACycle() {
        XCTAssertNil(HostRoutes.validate(["a", "b"], targetID: "target", hosts:
            [host("a", via: "common"), host("b", via: "common"), host("common")]))
    }
}

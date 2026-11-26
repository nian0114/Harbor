import XCTest
@testable import HarborKit

final class NewTabTargetsTests: XCTestCase {
    private func host(_ id: String, proto: String = "ssh") -> HostRec {
        var host = HostRec(id: id)
        host.proto = proto; host.address = "127.0.0.1"
        return host
    }
    func testOnlySupportedValidProtocolsBecomeConnectionTargets() {
        let ssh = host("ssh"), legacy = host("legacy", proto: "")
        let rdp = host("rdp", proto: "rdp"), vnc = host("vnc", proto: "vnc")
        let local = host("local", proto: "local"), serial = host("serial", proto: "serial")
        let hosts = [ssh, legacy, rdp, vnc, local, serial]
        XCTAssertEqual(NewTabTargets.kind(of: ssh, hosts: hosts), .ssh)
        XCTAssertEqual(NewTabTargets.kind(of: legacy, hosts: hosts), .ssh)
        XCTAssertEqual(NewTabTargets.kind(of: rdp, hosts: hosts), .rdp)
        XCTAssertEqual(NewTabTargets.kind(of: vnc, hosts: hosts), .vnc)
        XCTAssertNil(NewTabTargets.kind(of: local, hosts: hosts))
        XCTAssertNil(NewTabTargets.kind(of: serial, hosts: hosts))
    }
    func testMissingAddressInvalidPortAndBrokenJumpsAreNotOffered() {
        var invalid = host("bad")
        invalid.address = "  "
        XCTAssertNil(NewTabTargets.kind(of: invalid, hosts: [invalid]))
        invalid.address = "127.0.0.1"; invalid.port = 65536
        XCTAssertNil(NewTabTargets.kind(of: invalid, hosts: [invalid]))
        invalid.port = 22; invalid.jumps = ["gone"]
        XCTAssertNil(NewTabTargets.kind(of: invalid, hosts: [invalid]))
        invalid.jumps = [invalid.id]
        XCTAssertNil(NewTabTargets.kind(of: invalid, hosts: [invalid]))
    }
    func testDesktopTunnelRequiresAValidSshDependency() {
        var desktop = host("desktop", proto: "rdp")
        desktop.tunnel = "ssh"; desktop.via = "jump"
        XCTAssertNil(NewTabTargets.kind(of: desktop, hosts: [desktop]))
        let wrong = host("jump", proto: "vnc")
        XCTAssertNil(NewTabTargets.kind(of: desktop, hosts: [desktop, wrong]))
        let jump = host("jump")
        XCTAssertEqual(NewTabTargets.kind(of: desktop, hosts: [desktop, jump]), .rdp)
        desktop.proto = "vnc"
        XCTAssertEqual(NewTabTargets.kind(of: desktop, hosts: [desktop, jump]), .vnc)
    }
}

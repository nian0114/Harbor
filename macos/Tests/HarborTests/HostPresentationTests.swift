import XCTest
@testable import HarborKit

final class HostPresentationTests: XCTestCase {
    func testProtocolChangesDropStalePlatformMetadataButKeepSSHDistributions() {
        XCTAssertEqual(HostPresentation.os(for: "rdp", previousProtocol: "ssh", previousOS: "ubuntu"), "rdp")
        XCTAssertEqual(HostPresentation.os(for: "vnc", previousProtocol: "rdp", previousOS: "windows"), "vnc")
        XCTAssertEqual(HostPresentation.os(for: "local", previousProtocol: "ssh", previousOS: "ubuntu"), "local")
        XCTAssertEqual(HostPresentation.os(for: "ssh", previousProtocol: "rdp", previousOS: "windows"), "generic")
        XCTAssertEqual(HostPresentation.os(for: "ssh", previousProtocol: "ssh", previousOS: "ubuntu"), "ubuntu")
        XCTAssertEqual(HostPresentation.os(for: "ssh", previousProtocol: nil, previousOS: ""), "generic")
    }
    func testSubtitlesDescribeTheActualLocalShellOrResolvedTunnel() {
        var host = HostRec(id: "fixture"); host.proto = "local"
        XCTAssertEqual(HostPresentation.subtitle(host, shellName: "fish"), String(format: L("本机 shell · %@"), "fish"))
        host.proto = "rdp"; host.tunnel = "ssh"; host.via = "gateway-id"; host.group = "lab"
        XCTAssertEqual(HostPresentation.subtitle(host, viaName: "gateway"), String(format: L("%@ · 经由 %@ 隧道"), "rdp", "gateway") + " · Windows · lab")
        XCTAssertFalse(HostPresentation.subtitle(host).contains("gateway-id"))
        host.proto = "ssh"; host.tunnel = ""; host.via = ""; host.group = ""; host.user = "deploy"
        XCTAssertEqual(HostPresentation.subtitle(host), "ssh, deploy")
        XCTAssertEqual(HostPresentation.localShellName(environment: ["SHELL":"/usr/local/bin/fish"]), "fish")
        XCTAssertFalse(HostPresentation.localShellName(environment: [:]).isEmpty)
    }
    func testLinuxVersionIsDisplayedButWindowsVersionsAreCollapsed() {
        var host=HostRec(id:"fixture");host.os="debian";host.osPretty="Debian GNU/Linux 13 (trixie)"
        XCTAssertEqual(HostPresentation.systemName(host),host.osPretty)
        XCTAssertTrue(HostPresentation.subtitle(host).contains(host.osPretty))
        host.os="windows";host.osPretty="Microsoft Windows Server 2025"
        XCTAssertEqual(HostPresentation.systemName(host),"Windows")
        XCTAssertFalse(HostPresentation.subtitle(host).contains("2025"))
        host.os="generic";host.osPretty="";host.proto="rdp"
        XCTAssertEqual(HostPresentation.systemName(host),"Windows")
    }
}

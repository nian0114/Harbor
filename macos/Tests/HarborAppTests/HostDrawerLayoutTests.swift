import AppKit
import XCTest
import HarborKit
import CHarbor
@testable import Harbor

final class HostDrawerLayoutTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func settle(_ view: NSView) { for _ in 0..<5 { view.needsLayout=true;view.layoutSubtreeIfNeeded() } }
    func testLongValuesWrapAndFooterRemainsFixedAtShortHeight() throws {
        var host=HostRec(id: "long-detail");host.name="Long fixture";host.address=String(repeating: "long-address-",count: 30);host.user=String(repeating: "long-user-",count: 20)
        let drawer=HostDrawer(host: host,store: HostStore(),frame: NSRect(x: 0,y: 0,width: 400,height: 480));settle(drawer)
        let row=try XCTUnwrap(all(drawer).compactMap { $0 as? HostDrawerRow }.first { $0.accessibilityIdentifier()=="drawer-row-address" })
        XCTAssertEqual(row.valueLabel.stringValue,host.address+":22")
        XCTAssertEqual(row.valueLabel.lineBreakMode,.byCharWrapping)
        XCTAssertEqual(row.valueLabel.font?.pointSize,12.5)
        XCTAssertEqual(row.valueLabel.font?.fontName,vCodeFont(size:12.5).fontName)
        XCTAssertTrue(row.valueLabel.isSelectable)
        XCTAssertGreaterThan(row.frame.height,70)
        let scroll=try XCTUnwrap(all(drawer).compactMap { $0 as? NSScrollView }.first)
        let document=try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(document.frame.height,scroll.contentSize.height)
        let footer=try XCTUnwrap(all(drawer).first { $0.accessibilityIdentifier()=="drawer-footer" })
        XCTAssertEqual(footer.frame.maxY,479,accuracy: 0.5)
        XCTAssertEqual(scroll.frame.maxY,footer.frame.minY,accuracy: 0.5)
        XCTAssertEqual(all(drawer).filter { $0.accessibilityIdentifier()=="drawer-row-recent" }.count,1)
        let hint=try XCTUnwrap(all(drawer).first { $0.accessibilityIdentifier()=="drawer-fingerprint-hint" })
        XCTAssertGreaterThan(hint.frame.height,35)
        XCTAssertFalse(all(drawer).compactMap { $0 as? NSTextField }.contains { $0.stringValue==L("E2EE 已同步") })
    }
    func testAuthenticationAndRouteUseRealFieldsWithoutInventedBiometricsOrEndpoints() {
        var host=HostRec(id: "ssh");host.address="target.invalid";host.user="deploy";host.auth="key"
        XCTAssertFalse(HostDetailPresentation.authentication(host).contains("Touch ID"))
        XCTAssertTrue(HostDetailPresentation.authentication(host,keyName: "actual-key",confirm: true,biometric: true).contains("actual-key · Touch ID"))
        var gateway=HostRec(id: "gateway");gateway.address="gateway.invalid";gateway.port=2200;gateway.user="jump"
        host.tunnel="ssh";host.via=gateway.id
        XCTAssertEqual(HostDetailPresentation.route(host,hosts: [gateway]),"jump@gateway.invalid:2200 → deploy@target.invalid:22")
        XCTAssertFalse(HostDetailPresentation.route(host,hosts: [gateway]).contains("127.0.0.1"))
        host.proto="local";XCTAssertEqual(HostDetailPresentation.authentication(host),L("本机用户"))
    }
    func testSavedFingerprintsMatchHostAndPortAndNeverUsePrototypeValues() throws {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url,withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        var key=[UInt8](repeating: 0x71,count: 32);var pointer: OpaquePointer?
        XCTAssertEqual(hb_vault_open(url.appendingPathComponent("vault.db").path,&key,&pointer),HB_OK)
        let vault=try XCTUnwrap(pointer);defer { hb_vault_close(vault) }
        var host=HostRec(id: "target");host.address="target.invalid";host.port=2200
        let object=try XCTUnwrap(hb_obj_new("known"));defer { hb_obj_free(object) }
        hb_obj_set_str(object,"host",host.address);hb_obj_set_int(object,"port",2200)
        hb_obj_set_str(object,"keytype","ssh-ed25519");hb_obj_set_str(object,"fingerprint","SHA256:actual-vault-fixture")
        XCTAssertEqual(hb_vault_put(vault,object),HB_OK)
        XCTAssertEqual(HostDetailPresentation.fingerprints(host,in: vault),["ssh-ed25519 SHA256:actual-vault-fixture"])
        host.port=22;XCTAssertTrue(HostDetailPresentation.fingerprints(host,in: vault).isEmpty)
    }
}

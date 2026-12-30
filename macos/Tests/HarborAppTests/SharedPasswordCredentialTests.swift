import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SharedPasswordCredentialTests:XCTestCase {
    func testRestoredPasswordTracksCurrentLogin() throws {
        let vault = try XCTUnwrap(Vault.shared.vault), store = HostStore()
        var host = HostRec(id:"")
        host.name = UUID().uuidString; host.address = "host.invalid"
        host.user = "fixture"; host.auth = "password"
        host.id = hb_obj_id(try XCTUnwrap(store.apply(host))).str
        defer { Vault.shared.delete(host.id) }
        let persistence = QuickSSHHostStore()
        XCTAssertNil(persistence.savedSSHPassword(for:host))
        XCTAssertEqual(hb_vault_set_secret(vault,host.id,"password","fixture"),HB_OK)
        XCTAssertEqual(persistence.savedSSHPassword(for:host),"fixture")
        XCTAssertEqual(hb_vault_set_secret(vault,host.id,"password","updated"),HB_OK)
        XCTAssertEqual(persistence.savedSSHPassword(for:host),"updated")
        host.user = "different"
        XCTAssertNil(persistence.savedSSHPassword(for:host))
        host.user = "fixture"
        XCTAssertEqual(hb_vault_set_secret(vault,host.id,"password",nil),HB_OK)
        XCTAssertNil(persistence.savedSSHPassword(for:host))
    }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testSharedCredentialOverridesOldHostPasswordAndSurvivesHostEditing() throws {
        let vault = try XCTUnwrap(Vault.shared.vault), store = HostStore()
        let credential = try XCTUnwrap(hb_obj_new("cred")); defer { hb_obj_free(credential) }
        let cid = hb_obj_id(credential).str
        hb_obj_set_str(credential,"name","Shared login fixture")
        XCTAssertEqual(hb_vault_create_credential(vault,credential,"shared fixture"),HB_OK)
        defer { Vault.shared.delete(cid) }
        var host = HostRec(id:""); host.name = UUID().uuidString; host.address = "host.invalid"
        host.user = "fixture"; host.auth = "password"; host.credentialId = cid
        host.id = hb_obj_id(try XCTUnwrap(store.apply(host))).str
        defer { Vault.shared.delete(host.id) }
        XCTAssertEqual(hb_vault_set_secret(vault,host.id,"password","stale fixture"),HB_OK)
        XCTAssertEqual(Vault.shared.hostPassword(host.id),"shared fixture")
        let form = HostForm(frame:NSRect(x:0,y:0,width:540,height:800)); form.fill(host)
        let picker = try XCTUnwrap(all(form).first { $0.accessibilityIdentifier() == "hf-credential" } as? NSPopUpButton)
        XCTAssertEqual(picker.selectedItem?.representedObject as? String,cid)
        XCTAssertEqual((all(form).first { $0.accessibilityIdentifier() == "hf-password" } as? NSSecureTextField)?.isEnabled,false)
        Vault.shared.delete(cid)
        XCTAssertNil(Vault.shared.hostPassword(host.id),"Never send an obsolete host-local password for a missing shared credential")
    }

}

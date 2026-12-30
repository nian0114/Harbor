import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TeamVaultTests:XCTestCase {
    func testLongRequestCodeDoesNotExpandTeamVault() throws {
        let panel = TeamVaultPanel(selected:nil)
        let buttons = all(panel).compactMap { $0 as? HBtn }
        let join = try XCTUnwrap(buttons.first { $0.titleText == L("加入") })
        XCTAssertGreaterThanOrEqual(join.fittingSize.height,30)
        join.performClick(nil)
        let field = try XCTUnwrap(all(panel).compactMap { $0 as? TeamVaultField }.first)
        let width = panel.fittingSize.width
        let code = String(repeating:"A",count:4096)
        field.stringValue = code
        XCTAssertEqual(panel.fittingSize.width,width,accuracy:1)
        XCTAssertEqual(field.stringValue,code)
        XCTAssertTrue(field.isSelectable)
    }
    private let account="4680bbdf-271a-42ea-811f-1c845cc08eaa"
    private let endpoint="http://127.0.0.1:39876"
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    func testPublicIdentityCodesBindServerAccountAndPinnedFingerprint() throws {
        var ownerKey=[UInt8](repeating:7,count:32),memberKey=[UInt8](repeating:8,count:32)
        var state:UnsafeMutablePointer<CChar>?,packet:UnsafeMutablePointer<CChar>?,invite:UnsafeMutablePointer<CChar>?
        defer { hb_secret_free(state);free(packet);free(invite) }
        XCTAssertEqual(hb_team_create(endpoint,account,&ownerKey,"Identity fixture",&state,&packet),HB_OK)
        XCTAssertEqual(hb_team_invite(state,&invite),HB_OK)
        let code=String(cString:try XCTUnwrap(invite)),preview=try XCTUnwrap(TeamIdentityCode.preview(code))
        XCTAssertTrue(preview.contains(endpoint));XCTAssertTrue(preview.contains(account));XCTAssertTrue(preview.contains("SHA256:"))
        XCTAssertFalse(code.contains(Data(ownerKey).base64EncodedString()))
        var member:UnsafeMutablePointer<CChar>?,request:UnsafeMutablePointer<CChar>?
        defer { hb_secret_free(member);free(request) }
        let memberID="e137cbb8-d643-4be8-996a-9f48a43c2aef"
        XCTAssertEqual(hb_team_join(endpoint,memberID,&memberKey,code,&member,&request),HB_OK)
        let requestPreview=try XCTUnwrap(TeamIdentityCode.preview(String(cString:try XCTUnwrap(request))))
        XCTAssertTrue(requestPreview.contains(memberID));XCTAssertFalse(requestPreview.contains(account))
        XCTAssertNotEqual(requestPreview.components(separatedBy:"\n").last,preview.components(separatedBy:"\n").last)
        XCTAssertNil(TeamIdentityCode.preview("harbor-team-v1.invalid"))
    }
    func testTeamCredentialUsesTheHostPickerAndHasOnlyTeamManagementActions() throws {
        let vault=try XCTUnwrap(Vault.shared.vault),sync=try XCTUnwrap(hb_sync_new(vault))
        defer { _=hb_sync_logout_local(sync);hb_sync_free(sync) }
        XCTAssertEqual(hb_sync_set_account(sync,account,"fixture@example.test",endpoint,"fixture-device"),HB_OK)
        var key=[UInt8](repeating:91,count:32),state:UnsafeMutablePointer<CChar>?,body:UnsafeMutablePointer<CChar>?,active:UnsafeMutablePointer<CChar>?
        defer { hb_secret_free(state);free(body);hb_secret_free(active) }
        XCTAssertEqual(hb_team_create(endpoint,account,&key,"Team UI fixture",&state,&body),HB_OK)
        XCTAssertEqual(hb_team_apply(state,&key,body,&active),HB_OK)
        free(body);body=nil
        let itemID="844138e1-0490-45bf-bf65-70963065a4bf"
        let operation="{\"op\":\"put\",\"item\":{\"id\":\"\(itemID)\",\"type\":\"cred\",\"data\":{\"name\":\"Team password fixture\"},\"secret\":{\"password\":\"synthetic team password\"}}}"
        XCTAssertEqual(hb_team_prepare(active,&key,operation,&body),HB_OK)
        hb_secret_free(state);state=nil;XCTAssertEqual(hb_team_apply(active,&key,body,&state),HB_OK)
        var access:UnsafeMutablePointer<CChar>?
        XCTAssertEqual(hb_team_store(vault,state,&access),HB_OK);let accessID=String(cString:try XCTUnwrap(access));free(access)
        defer { _=hb_vault_delete(vault,accessID) }
        let reference="team:"+accessID+":"+itemID
        let form=HostForm(frame:NSRect(x:0,y:0,width:540,height:800))
        var host=HostRec(id:"");host.name="Team host fixture";host.address="host.invalid";host.user="fixture";host.auth="password";host.credentialId=reference
        form.fill(host)
        let picker=try XCTUnwrap(all(form).first { $0.accessibilityIdentifier()=="hf-credential" } as? NSPopUpButton)
        XCTAssertEqual(picker.selectedItem?.representedObject as? String,reference)
        XCTAssertTrue(picker.selectedItem?.title.contains("Team UI fixture") ?? false)
        let page=KeychainPage(frame:NSRect(x:0,y:0,width:1100,height:800))
        let table=try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
        var actions:NSView?
        for row in 0..<page.numberOfRows(in:table) {
            if let name=page.tableView(table,viewFor:table.tableColumns[0],row:row),
               all(name).compactMap({$0 as? NSTextField}).contains(where: { $0.stringValue.contains("Team password fixture") }) {
                actions=page.tableView(table,viewFor:table.tableColumns.last,row:row);break
            }
        }
        let buttons=all(try XCTUnwrap(actions)).compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count,1);XCTAssertEqual(buttons.first?.toolTip,L("在团队库中管理"))
        hb_team_suspend(vault,accessID)
        XCTAssertNil(hb_vault_get_secret(vault,reference,"password"))
    }
    func testRolePolicyDoesNotGrantEditorsMembershipManagementOrViewersWrites() {
        let viewer=TeamVaultSummary(accessID:"fixture",info:["status":"active","role":"viewer"])
        let editor=TeamVaultSummary(accessID:"fixture",info:["status":"active","role":"editor"])
        let owner=TeamVaultSummary(accessID:"fixture",info:["status":"active","role":"owner"])
        XCTAssertFalse(viewer.editable);XCTAssertFalse(viewer.owner)
        XCTAssertTrue(editor.editable);XCTAssertFalse(editor.owner)
        XCTAssertTrue(owner.editable);XCTAssertTrue(owner.owner)
        XCTAssertFalse(TeamVaultSummary(accessID:"fixture",info:["status":"revoked","role":"editor"]).editable)
    }
}

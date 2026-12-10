import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class OptionalCredentialsTests:XCTestCase {
    private var ids:[String] = []
    override func setUp() { super.setUp(); _ = NSApplication.shared }
    override func tearDown() { ids.forEach { Vault.shared.delete($0) }; super.tearDown() }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func control<T:NSView>(_ id:String,_ view:NSView,as type:T.Type) throws -> T {
        try XCTUnwrap(all(view).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func host(auth:String = "ask",user:String = "") throws -> HostRec {
        var value = HostRec(id:""); value.name = "Optional credential fixture"; value.address = "example.invalid"
        value.user = user; value.auth = auth
        let store = HostStore(); let object = try XCTUnwrap(store.apply(value)); value.id = hb_obj_id(object).str; ids.append(value.id); return value
    }
    private func read(_ id:String) throws -> HostRec {
        let store = HostStore(); store.reload(); return try XCTUnwrap(store.hosts.first { $0.id == id })
    }
    private func key(_ name:String) throws -> String {
        let object = try XCTUnwrap(hb_obj_new("key")); defer { hb_obj_free(object) }
        hb_obj_set_str(object,"name",name); hb_obj_set_str(object,"keytype","ed25519")
        hb_obj_set_bool(object,"confirm",true); XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id = hb_obj_id(object).str; ids.append(id); return id
    }
    func testNewHostDefaultsToAskAndSavesAnEmptyUsernameWithoutHiddenCredentials() throws {
        let form = HostForm(frame:NSRect(x:0,y:0,width:520,height:640))
        let auth = try control("hf-auth",form,as:NSPopUpButton.self)
        XCTAssertEqual(auth.titleOfSelectedItem,L("每次连接时输入（不保存）"))
        XCTAssertFalse(all(form).contains { $0.accessibilityIdentifier() == "hf-password" })
        let field = try control("hf-address",form,as:NSTextField.self); field.stringValue = "example.invalid"
        form.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:field))
        var saved:HostRec?; form.onSave = { value,password in saved = value; XCTAssertNil(password) }
        try control("hf-save",form,as:NSButton.self).performClick(nil)
        XCTAssertEqual(saved?.auth,"ask"); XCTAssertEqual(saved?.user,""); XCTAssertEqual(saved?.keyId,"")
        let user = try control("hf-user",form,as:NSTextField.self)
        XCTAssertEqual(user.placeholderAttributedString?.string ?? user.placeholderString,L("留空则连接时输入"))
    }
    func testKeyPickerShowsSpecificKeyMetadataAndNeverFallsBackAfterDeletion() throws {
        let first = try key("First explicit key"), second = try key("Second explicit key")
        var record = try host(auth:"key",user:"deploy"); record.keyId = second; record.identityFile = "/isolated/legacy-fallback-key"
        let form = HostForm(frame:NSRect(x:0,y:0,width:520,height:640)); form.fill(record)
        let picker = try control("hf-key",form,as:NSPopUpButton.self)
        XCTAssertTrue(picker.titleOfSelectedItem?.contains("Second explicit key · ed25519") == true)
        XCTAssertTrue(picker.titleOfSelectedItem?.contains(L("每次使用需确认")) == true)
        var saved:HostRec?; form.onSave = { value,_ in saved = value }
        try control("hf-save",form,as:NSButton.self).performClick(nil); XCTAssertEqual(saved?.keyId,second)
        Vault.shared.delete(second)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.02))
        XCTAssertEqual(picker.indexOfSelectedItem,0)
        XCTAssertTrue(picker.itemTitles.contains { $0.contains("First explicit key") })
        XCTAssertFalse(try control("hf-save",form,as:NSButton.self).isEnabled)
        XCTAssertNotEqual(saved?.keyId,first)
    }
    func testSavedHostsBeginHandshakeAfterUsernameIsAvailable() throws {
        for value in [try host(),try host(auth:"ask",user:"deploy"),try host(auth:"password",user:"deploy")] {
            let tab = SSHTab(hostId:value.id,quickTarget:nil,window:nil,title:value.label)
            tab.startSession(); if value.user.isEmpty { XCTAssertNil(tab.conn.sess) } else { XCTAssertNotNil(tab.conn.sess) }
            let page = try XCTUnwrap(tab.onboarding)
            if value.user.isEmpty { XCTAssertEqual(page.phase,.username) }
            else { XCTAssertTrue(page.phase == .connecting || page.phase == .failed) }
            XCTAssertEqual(page.host.id,value.id)
            if value.auth == "ask" { XCTAssertTrue(page.preferNoSave) }
            tab.kill()
        }
        let legacy = try host(auth:"auto",user:"deploy")
        XCTAssertFalse(HostCredentialPolicy.needsOnboarding(legacy))
    }
    func testEditingAnExistingIdentityFileDoesNotSelectAnUnrelatedVaultKey() throws {
        _ = try key("Unrelated vault key")
        var value = try host(auth:"key",user:"deploy"); value.identityFile = "/isolated/existing-key"
        let form = HostForm(frame:NSRect(x:0,y:0,width:520,height:640)); form.fill(value)
        XCTAssertEqual(try control("hf-key-source",form,as:NSPopUpButton.self).indexOfSelectedItem,1)
        XCTAssertFalse(all(form).contains { $0.accessibilityIdentifier() == "hf-key" })
        XCTAssertEqual(try control("hf-idfile",form,as:NSTextField.self).stringValue,value.identityFile)
        var saved:HostRec?; form.onSave = { record,_ in saved = record }
        try control("hf-save",form,as:NSButton.self).performClick(nil)
        XCTAssertEqual(saved?.keyId,""); XCTAssertEqual(saved?.identityFile,value.identityFile)
    }
    func testKeySourcesAreExclusiveAndOnlyTheVisibleSourceIsSaved() throws {
        let keyID = try key("Explicit identity")
        var value = try host(auth:"key",user:"root"); value.keyId=keyID; value.identityFile="/ignored/legacy-key"
        let form=HostForm(frame:NSRect(x:0,y:0,width:520,height:640));form.fill(value)
        XCTAssertFalse(all(form).contains { $0.accessibilityIdentifier() == "hf-idfile" })
        var saved:HostRec?;form.onSave={ saved=$0; XCTAssertNil($1) }
        try control("hf-save",form,as:NSButton.self).performClick(nil)
        XCTAssertEqual(saved?.keyId,keyID);XCTAssertEqual(saved?.identityFile,"")
        let source=try control("hf-key-source",form,as:NSPopUpButton.self)
        source.selectItem(at:1);source.sendAction(source.action,to:source.target)
        XCTAssertFalse(all(form).contains { $0.accessibilityIdentifier() == "hf-key" })
        XCTAssertFalse(all(form).contains { $0.accessibilityIdentifier() == "hf-keygen" })
        try control("hf-save",form,as:NSButton.self).performClick(nil)
        XCTAssertEqual(saved?.keyId,"");XCTAssertEqual(saved?.identityFile,"/ignored/legacy-key")
        source.selectItem(at:0);source.sendAction(source.action,to:source.target)
        XCTAssertTrue(try control("hf-key",form,as:NSPopUpButton.self).titleOfSelectedItem?.contains("Explicit identity") == true)
    }
    func testCertificateModeExplainsThePrivateKeyAndRequiresACertificateFileForFileSource() throws {
        _ = try key("Ordinary key without a certificate")
        var value=try host(auth:"cert",user:"root")
        let form=HostForm(frame:NSRect(x:0,y:0,width:520,height:640));form.fill(value)
        XCTAssertFalse(all(form).contains { $0.accessibilityIdentifier() == "hf-keygen" || $0.accessibilityIdentifier() == "hf-keyimport" })
        XCTAssertFalse(try control("hf-save",form,as:NSButton.self).isEnabled)
        value.identityFile="/isolated/private-key";form.fill(value)
        XCTAssertFalse(try control("hf-save",form,as:NSButton.self).isEnabled)
        let certificate=try control("hf-certfile",form,as:NSTextField.self)
        certificate.stringValue="/isolated/user-cert.pub"
        form.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:certificate))
        var saved:HostRec?;form.onSave={ saved=$0; XCTAssertNil($1) }
        try control("hf-save",form,as:NSButton.self).performClick(nil)
        XCTAssertEqual(saved?.auth,"cert");XCTAssertEqual(saved?.keyId,"")
        XCTAssertEqual(saved?.identityFile,value.identityFile);XCTAssertEqual(saved?.certificateFile,certificate.stringValue)
    }
    func testAutomaticAndAgentModesDoNotPresentAnUnusedVaultKeyPicker() throws {
        for mode in ["auto","agent","none"] {
            let form=HostForm(frame:NSRect(x:0,y:0,width:520,height:640));form.fill(try host(auth:mode,user:"root"))
            XCTAssertFalse(all(form).contains { $0.accessibilityIdentifier() == "hf-key" || $0.accessibilityIdentifier() == "hf-keygen" })
            XCTAssertEqual(all(form).contains { $0.accessibilityIdentifier() == "hf-idfile" },mode == "auto")
        }
    }
    func testSftpPickerDoesNotInventALocalAccountForAnOptionalRemoteUsername() throws {
        let value = try host()
        let picker = SftpHostPicker(side:0)
        let target = try XCTUnwrap(picker.visibleTargets.first { $0.id == value.id })
        XCTAssertTrue(target.subtitle.contains("example.invalid:22"))
        XCTAssertTrue(target.subtitle.contains(L("连接时输入")))
        XCTAssertFalse(target.subtitle.contains(NSUserName() + "@"))
    }
    func testContinueAndReturnNeverMutateAnExistingHostOrItsOldPassword() throws {
        let value = try host(); Vault.shared.setSecret(value.id,"password","old encrypted password")
        let page = SSHOnboardingPage(host:value)
        defer { page.invalidate() }
        page.username.stringValue = "one-shot-user"
        let editor = NSTextView()
        XCTAssertTrue(page.control(page.username,textView:editor,doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertTrue(page.preferNoSave); XCTAssertEqual(page.phase,.connecting)
        XCTAssertEqual(try control("ssh-onboarding-submit",page,as:SSHFlowButton.self).text,L("继续"))
        var answer:String?
        page.askSecret(.init(passphrase:false,target:true,password:true,title:"Password:",attempt:1)) { answer = $0 }
        page.passwordBox.stringValue = "transient password"
        XCTAssertTrue(page.control(page.password,textView:editor,doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(answer,"transient password"); XCTAssertEqual(page.host.id,value.id); XCTAssertEqual(page.host.user,"one-shot-user")
        let stored = try read(value.id)
        XCTAssertEqual(stored.user,""); XCTAssertEqual(stored.auth,"ask")
        XCTAssertEqual(Vault.shared.secret(value.id,"password"),"old encrypted password")
    }
    func testUsernameStepContinuePropagatesNoSaveAndAlternateUpdatesSameRecord() throws {
        let value = try host()
        let page = SSHOnboardingPage(host:value); defer { page.invalidate() }
        page.username.stringValue = "saved-user"; page.submit(save:false)
        XCTAssertTrue(page.preferNoSave)
        page.askSecret(.init(passphrase:false,target:true,password:true,title:"Password:",attempt:1)) { _ in }
        page.passwordBox.stringValue = "saved password"
        try control("ssh-onboarding-more",page,as:NSButton.self).performClick(nil)
        let alternate = try control("ssh-onboarding-continue",page,as:SSHFlowButton.self)
        XCTAssertEqual(alternate.text,L("继续并保存"))
        alternate.performClick(nil)
        XCTAssertEqual(try read(value.id).user,"")
        XCTAssertNil(Vault.shared.secret(value.id,"password"))
        page.connected()
        let stored = try read(value.id)
        XCTAssertEqual(stored.user,"saved-user"); XCTAssertEqual(stored.auth,"password")
        XCTAssertEqual(Vault.shared.secret(value.id,"password"),"saved password")
        XCTAssertEqual(page.host.id,value.id)
    }
    func testChangedTargetCannotConsumeAnAlreadyOpenPasswordPrompt() throws {
        let value = try host(auth:"ask",user:"deploy")
        let page = SSHOnboardingPage(host:value); defer { page.invalidate() }
        var replies = 0
        page.askSecret(.init(passphrase:false,target:true,password:true,title:"Password:",attempt:1)) { _ in replies += 1 }
        page.passwordBox.stringValue = "never-send-after-edit"
        let object = try XCTUnwrap(Vault.shared.get(value.id)); defer { hb_obj_free(object) }
        hb_obj_set_int(object,"port",2223); Vault.shared.put(object)
        page.submit(save:true)
        XCTAssertEqual(replies,0); XCTAssertEqual(page.phase,.authentication)
        XCTAssertEqual(page.passwordBox.stringValue,"never-send-after-edit")
        XCTAssertNil(Vault.shared.secret(value.id,"password"))
    }
    func testNonShellUsernamePromptDoesNotConnectOrPersistAndCancelCannotResume() throws {
        let value = try host(auth:"key")
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:600),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let connection = ConnCtl(mode:.sftp,hostId:value.id,window:window)
        connection.start(rows:24,cols:80); connection.start(rows:24,cols:80)
        XCTAssertNil(connection.sess)
        let sheet = try XCTUnwrap(window.attachedSheet)
        XCTAssertNotNil(try control("ssh-prompt-username",sheet.contentView!,as:NSTextField.self))
        connection.cancel()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03))
        XCTAssertNil(window.attachedSheet); XCTAssertNil(connection.sess)
        XCTAssertEqual(try read(value.id).user,"")
    }
}

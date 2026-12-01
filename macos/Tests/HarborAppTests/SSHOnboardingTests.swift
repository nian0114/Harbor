import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SSHOnboardingTests: XCTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func mount(_ view:NSView) -> NSWindow {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:600),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = view
        for _ in 0..<3 { view.layoutSubtreeIfNeeded() }; return window
    }
    private func button(_ id:String,in page:NSView) throws -> NSButton {
        try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="ssh-onboarding-"+id })
    }
    func testUsernameIsAnInlineStepAndOnlyFinalContinueCanConnect() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("example.invalid:2222")),persistence:QuickSSHHostStore(vault:nil))
        let window = mount(page); defer { page.invalidate(); window.close() }
        var targets:[HostRec] = []
        page.onConnect = { host,password in targets.append(host); XCTAssertEqual(password,"one-shot") }
        XCTAssertEqual(page.phase,.username); XCTAssertEqual(page.progress.nodes.count,2)
        page.submit(save:true); XCTAssertEqual(page.phase,.username); XCTAssertTrue(targets.isEmpty)
        page.username.stringValue = "deploy"; page.submit(save:true)
        XCTAssertEqual(page.phase,.authentication); XCTAssertEqual(page.progress.nodes.count,4)
        XCTAssertTrue(page.host.id.isEmpty); XCTAssertTrue(targets.isEmpty)
        XCTAssertNil(page.progress.current)
        page.passwordBox.stringValue = "one-shot"
        page.submit(save:false); page.submit(save:false)
        XCTAssertEqual(targets.count,1); XCTAssertTrue(targets[0].id.isEmpty)
        XCTAssertEqual(targets[0].user,"deploy"); XCTAssertEqual(targets[0].port,2222)
        XCTAssertEqual(page.passwordBox.stringValue,""); XCTAssertTrue(page.busy)
        page.invalidate(); page.submit(save:false); XCTAssertEqual(targets.count,1)
    }
    func testFailedSaveDoesNotStartConnectionAndKeepsSecretForRetry() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil))
        let window = mount(page); defer { page.invalidate(); window.close() }
        var calls = 0; page.onConnect = { _,_ in calls += 1 }
        page.passwordBox.stringValue = "retry me"; page.submit(save:true)
        XCTAssertEqual(calls,0); XCTAssertEqual(page.phase,.authentication)
        XCTAssertEqual(page.passwordBox.stringValue,"retry me"); XCTAssertFalse(page.busy)
        XCTAssertTrue(all(page).contains { $0.accessibilityIdentifier()=="ssh-onboarding-error" && !$0.isHidden })
        page.submit(save:false); XCTAssertEqual(calls,1)
    }
    func testEyePreservesNativeEditorSelectionFontAndCenterline() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")))
        let window = mount(page); defer { page.invalidate(); window.close() }
        page.passwordBox.stringValue = "secret123"; window.makeFirstResponder(page.password)
        let secure = try XCTUnwrap(page.password.currentEditor() as? NSTextView)
        secure.setSelectedRange(NSRange(location:2,length:3))
        let before = page.password.alignmentRect(forFrame:page.password.frame)
        try button("password-eye",in:page).performClick(nil)
        let field = try XCTUnwrap(page.passwordBox.activeField)
        XCTAssertTrue(page.passwordBox.isRevealed)
        XCTAssertEqual(field.stringValue,"secret123")
        XCTAssertEqual((field.currentEditor() as? NSTextView)?.selectedRange(),NSRange(location:2,length:3))
        XCTAssertEqual(field.font?.pointSize,13.5)
        XCTAssertEqual(field.alignmentRect(forFrame:field.frame).midY,before.midY,accuracy:0.5)
        try button("password-eye",in:page).performClick(nil)
        XCTAssertFalse(page.passwordBox.isRevealed); XCTAssertEqual(page.passwordBox.stringValue,"secret123")
    }
    func testFocusMotionKeepsEditorAndSelectionWhileReversingAndReducingMotion() throws {
        let field = NSTextField()
        let box = SSHFloatingField("Username",control:field)
        let window = mount(box); window.orderFrontRegardless()
        let previous = ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion = previous; window.close() }
        window.makeFirstResponder(nil); box.layoutSubtreeIfNeeded()
        let outline = try XCTUnwrap(box.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        let idle = outline.strokeColor
        field.stringValue = "deploy"; window.makeFirstResponder(field); box.layoutSubtreeIfNeeded()
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location:1,length:3))
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        XCTAssertNotEqual(outline.strokeColor,idle)
        XCTAssertTrue(field.currentEditor() === editor)
        XCTAssertEqual(editor.selectedRange(),NSRange(location:1,length:3))
        window.makeFirstResponder(nil); box.needsLayout = true; box.layoutSubtreeIfNeeded()
        ViewEntrance.devReduceMotion = true
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        XCTAssertEqual(outline.strokeColor,idle)
        XCTAssertEqual(field.stringValue,"deploy")
    }
    func testMenuArrowReversalKeepsFinalStateAndCleansUpOnReducedMotionAndDetach() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("example.invalid")))
        let window = mount(page); window.orderFrontRegardless()
        let previous = ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion = previous; page.invalidate(); window.close() }
        let more = try XCTUnwrap(try button("more",in:page) as? SSHFlowButton)
        more.performClick(nil)
        XCTAssertTrue(more.glyphRotated)
        let chevron = try XCTUnwrap(more.layer?.sublayers?.first { $0.animation(forKey:"harbor-auth-chevron") != nil })
        more.performClick(nil)
        XCTAssertFalse(more.glyphRotated)
        XCTAssertEqual(chevron.value(forKeyPath:"transform.rotation.z") as? Double,0)
        more.performClick(nil); ViewEntrance.devReduceMotion = true
        XCTAssertNil(chevron.animation(forKey:"harbor-auth-chevron"))
        ViewEntrance.devReduceMotion = false; more.performClick(nil)
        page.removeFromSuperview()
        XCTAssertNil(chevron.animation(forKey:"harbor-auth-chevron"))
    }
    func testClosingInlineChallengeRejectsExactlyOnceAndNeverTrustsByDefault() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")))
        let window = mount(page); defer { page.invalidate(); window.close() }
        var responses:[Bool] = []
        page.askHostKey(.init(changed:true,host:"example.invalid:22",fingerprint:"SHA256:fixture",line:"")) { responses.append($0) }
        XCTAssertEqual(page.phase,.hostKey)
        XCTAssertTrue(window.firstResponder === (try button("close",in:page)))
        try button("close",in:page).performClick(nil)
        page.invalidate(); try button("trust",in:page).performClick(nil)
        XCTAssertEqual(responses,[false])
    }
    func testUnsavedTabCannotStartNetworkingBeforeCredentialsAreSubmitted() {
        for raw in ["example.invalid","user@example.invalid"] {
            let tab = SSHTab(hostId:nil,quickTarget:raw,window:nil,title:raw)
            tab.startSession(); XCTAssertNil(tab.session); XCTAssertNil(tab.conn.sess)
            XCTAssertNotNil(tab.onboarding); tab.kill()
        }
    }
    func testDeletedKeyCannotSilentlySelectAnotherCredential() throws {
        let first = try XCTUnwrap(hb_obj_new("key")), second = try XCTUnwrap(hb_obj_new("key"))
        defer { hb_obj_free(first); hb_obj_free(second) }
        for (object,name) in [(first,"onboarding-key-one"),(second,"onboarding-key-two")] {
            hb_obj_set_str(object,"name",name); hb_obj_set_str(object,"keytype","ed25519")
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        }
        let ids = [hb_obj_id(first).str,hb_obj_id(second).str]
        defer { ids.forEach { _ = hb_vault_delete(Vault.shared.vault,$0) } }
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")))
        let window = mount(page); defer { page.invalidate(); window.close() }
        try button("key-mode",in:page).performClick(nil)
        let item = try XCTUnwrap(page.keyPicker.itemArray.first { $0.representedObject as? String == ids[0] })
        page.keyPicker.select(item)
        XCTAssertTrue(NSApp.sendAction(page.keyPicker.action!,to:page.keyPicker.target,from:page.keyPicker))
        XCTAssertEqual(hb_vault_delete(Vault.shared.vault,ids[0]),HB_OK)
        var calls = 0; page.onConnect = { _,_ in calls += 1 }
        page.submit(save:false)
        XCTAssertEqual(calls,0); XCTAssertEqual(page.phase,.authentication)
        XCTAssertNil(page.keyPicker.selectedItem?.representedObject)
        XCTAssertTrue(page.keyPicker.itemArray.contains { $0.representedObject as? String == ids[1] })
    }
    func testWorkspaceShowsTerminalStatusOnlyAfterOnboardingConnects() throws {
        let leaf = SSHTab(hostId:nil,quickTarget:"deploy@example.invalid",window:nil,title:"fixture")
        let workspace = Workspace(seed:leaf)
        let window = mount(workspace.view); defer { leaf.kill(); window.close() }
        workspace.layoutNow()
        let label = try XCTUnwrap(all(workspace.view).compactMap { $0 as? NSTextField }.first { $0.stringValue == "xterm-256color" })
        XCTAssertTrue(label.isHiddenOrHasHiddenAncestor)
        leaf.connConnected(leaf.conn); workspace.layoutNow()
        XCTAssertNil(leaf.onboarding); XCTAssertFalse(label.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(label.superview?.superview?.frame.height,25)
    }
}

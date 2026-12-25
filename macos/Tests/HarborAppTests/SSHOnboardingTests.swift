import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SSHOnboardingTests: XCTestCase {
    func testFloatingFieldSkinAndFocusTakePrecedenceOverRetryCaptionWithoutLosingInput() throws {
        let oldID = Theme.appThemeID,oldMode = Theme.mode,oldReduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = true
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; ViewEntrance.devReduceMotion = oldReduced; Theme.reapply() }
        let field = NSSecureTextField(string:"ephemeral fixture")
        let box = SSHFloatingField("Password",control:field,secure:true)
        let window = mount(box); defer { window.close() }
        func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
        let caption = try XCTUnwrap(all(box).compactMap { $0 as? NSTextField }.first { $0.stringValue=="Password" })
        let halo = try XCTUnwrap(box.layer?.sublayers?.first { $0.name=="ssh-field-focus-halo" })
        for skin in AppTheme.all {
            window.makeFirstResponder(nil)
            NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            box.hasError = true
            XCTAssertEqual(caption.textColor,skin.color("red-text").color)
            XCTAssertTrue(window.makeFirstResponder(field))
            NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
            box.layoutSubtreeIfNeeded()
            XCTAssertTrue(box.isInputFocused)
            XCTAssertEqual(caption.textColor,skin.color("blue").color)
            XCTAssertEqual(halo.borderColor,skin.color("accent-ring").color.cgColor)
            XCTAssertEqual(halo.borderWidth,3)
            XCTAssertEqual(halo.frame,box.bounds.insetBy(dx:-3,dy:-3))
            window.makeFirstResponder(nil)
            NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
            XCTAssertEqual(caption.textColor,skin.color("red-text").color)
            box.hasError = false
            XCTAssertEqual(caption.textColor,skin.color("text-3").color)
            XCTAssertEqual(box.stringValue,"ephemeral fixture")
        }
    }
    func testConnectedPauseCanBeClosedAndCannotLaterInstallTheTerminal() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil))
        let window = mount(page); window.orderFrontRegardless()
        let previous = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = previous; page.invalidate(); window.close() }
        var ready = false, closed = false
        page.onClose = { closed = true; page.invalidate() }
        page.connected { ready = true }; page.layoutSubtreeIfNeeded()
        let close = try button("close",in:page)
        XCTAssertFalse(close.isHiddenOrHasHiddenAncestor); XCTAssertFalse(ready)
        close.performClick(nil)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.5))
        XCTAssertTrue(closed); XCTAssertFalse(ready)
    }
    func testDeclinedClosePreservesPendingAuthenticationAndPasswordInput() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil))
        let window = mount(page); defer { page.invalidate(); window.close() }
        var answers:[String?] = [], requests = 0
        challenge(page) { answers.append($0) }
        page.passwordBox.stringValue = "ephemeral-answer"
        // The owner keeps its tab when the user cancels the running-session alert.
        page.onClose = { requests += 1 }
        try button("close",in:page).performClick(nil)
        XCTAssertEqual(requests,1); XCTAssertTrue(answers.isEmpty)
        XCTAssertEqual(page.passwordBox.stringValue,"ephemeral-answer")
        page.submit(save:false)
        XCTAssertEqual(answers,["ephemeral-answer"])
    }
    func testDeclinedClosePreservesConnectedHandoff() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil))
        let window = mount(page); window.orderFrontRegardless()
        let previous = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = previous; page.invalidate(); window.close() }
        var requests = 0, ready = false
        page.onClose = { requests += 1 }
        page.connected { ready = true }; page.layoutSubtreeIfNeeded()
        try button("close",in:page).performClick(nil)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.5))
        XCTAssertEqual(requests,1); XCTAssertTrue(ready)
    }
    func testConnectedPauseCompletesAfterNodePopAndRestartConcealsSecret() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil))
        let window = mount(page); window.orderFrontRegardless()
        let previous = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = previous; page.invalidate(); window.close() }
        challenge(page); page.passwordBox.stringValue = "ephemeral-only"
        try button("password-eye",in:page).performClick(nil)
        XCTAssertTrue(page.passwordBox.isRevealed)
        page.failed("Rejected",details:nil); page.startOver()
        XCTAssertFalse(page.passwordBox.isRevealed); XCTAssertEqual(page.passwordBox.stringValue,"")
        challenge(page)
        XCTAssertTrue(page.passwordBox.activeField === page.password)
        let complete = expectation(description:"connected node animation completes")
        page.connected { complete.fulfill() }
        wait(for:[complete],timeout:1)
    }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func mount(_ view:NSView) -> NSWindow {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:600),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = view
        for _ in 0..<3 { view.layoutSubtreeIfNeeded() }; return window
    }
    private func button(_ id:String,in page:NSView) throws -> NSButton {
        try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="ssh-onboarding-"+id })
    }
    private func challenge(_ page: SSHOnboardingPage, attempt: Int = 1, reply: @escaping (String?) -> Void = {_ in}) {
        page.askSecret(.init(passphrase:false,target:true,password:true,title:"Password:",attempt:attempt),reply:reply)
        page.layoutSubtreeIfNeeded()
    }
    func testLogGlyphsFollowRealStagesWithoutEnteringCopiedTextOrResettingSelection() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")))
        let window = mount(page); defer { page.invalidate(); window.close() }
        // The text deliberately suggests a different stage: glyphs must use
        // protocol codes, including when translations or hop prefixes change.
        page.append("TCP: localized resolver fixture",stage:0,error:false)
        page.append("解析: localized TCP fixture",stage:1,error:false)
        let log = try XCTUnwrap(all(page).compactMap { $0 as? SSHLogView }.first)
        let selection = NSRange(location:0,length:3)
        log.textView.setSelectedRange(selection)
        page.append("handshake fixture",stage:2,error:false)
        page.append("rejected fixture",stage:3,error:true)
        XCTAssertEqual(log.iconNames,["globe","plug","key","x"])
        XCTAssertEqual(log.textView.selectedRange(),selection)
        XCTAssertEqual(log.stringValue,"TCP: localized resolver fixture\n解析: localized TCP fixture\nhandshake fixture\nrejected fixture")
        XCTAssertFalse(Icons.icon("globe").subs.isEmpty)
    }
    func testUsernameStartsRealHandshakeBeforeRequestingCredentialsAndNeverSavesEarly() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("example.invalid:2222")),persistence:QuickSSHHostStore(vault:nil))
        let window = mount(page); defer { page.invalidate(); window.close() }
        var targets:[HostRec] = []
        page.onConnect = { host,password in targets.append(host); XCTAssertNil(password) }
        XCTAssertEqual(page.phase,.username); XCTAssertEqual(page.progress.nodes.count,2)
        page.submit(save:true); XCTAssertEqual(page.phase,.username); XCTAssertTrue(targets.isEmpty)
        page.username.stringValue = "deploy"; page.submit(save:true)
        XCTAssertEqual(page.phase,.connecting); XCTAssertTrue(page.busy)
        XCTAssertEqual(targets.count,1); XCTAssertTrue(targets[0].id.isEmpty)
        XCTAssertEqual(targets[0].user,"deploy"); XCTAssertEqual(targets[0].port,2222)
        var answers:[String?] = []; challenge(page) { answers.append($0) }
        page.passwordBox.stringValue = "one-shot"; page.submit(save:false); page.submit(save:false)
        XCTAssertEqual(answers,["one-shot"]); XCTAssertEqual(targets.count,1)
        XCTAssertEqual(page.passwordBox.stringValue,""); XCTAssertTrue(page.busy)
        page.invalidate(); page.submit(save:false); XCTAssertEqual(targets.count,1)
    }
    func testFailedConnectionCannotPersistRequestedHostAndPassword() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")),persistence:QuickSSHHostStore(vault:nil))
        let window = mount(page); defer { page.invalidate(); window.close() }
        var received:String?; challenge(page) { received = $0 }
        page.passwordBox.stringValue = "never-save-wrong"; page.submit(save:true)
        XCTAssertEqual(received,"never-save-wrong"); XCTAssertEqual(page.phase,.connecting)
        XCTAssertTrue(page.host.id.isEmpty); XCTAssertEqual(page.passwordBox.stringValue,"")
        page.failed("Rejected",details:"actual server reason")
        XCTAssertEqual(page.phase,.failed); XCTAssertFalse(page.busy); XCTAssertTrue(page.host.id.isEmpty)
        var calls = 0; page.onConnect = { _,_ in calls += 1 }; page.startOver()
        XCTAssertEqual(calls,1); XCTAssertEqual(page.authAttempt,0); XCTAssertEqual(page.phase,.connecting)
    }
    func testRetriesInsertStableNodesAndOtpDoesNotBecomeAnotherPasswordAttempt() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")))
        let window = mount(page); defer { page.invalidate(); window.close() }
        challenge(page); let plug = page.progress.nodes[0], term = page.progress.nodes.last!
        for count in 1...3 {
            if count > 1 { challenge(page,attempt:count) }
            XCTAssertEqual(page.authAttempt,count); XCTAssertEqual(page.progress.model.map(\.key),["plug"]+(1...count).map { "auth-\($0)" }+["term"])
            XCTAssertEqual(page.passwordBox.caption,L("密码"))
            XCTAssertEqual(page.password.placeholderString,page.passwordBox.revealed?.placeholderString)
            XCTAssertEqual(page.password.placeholderString,count == 1 ? L("请输入密码") : String(format:L("密码错误，请重试（%d/3）"),count))
            XCTAssertTrue(page.progress.nodes.first === plug); XCTAssertTrue(page.progress.nodes.last === term)
            page.passwordBox.stringValue = "rejected"; page.submit(save:false)
        }
        page.askSecret(.init(passphrase:false,target:true,password:false,title:"Verification code:",attempt:3)) { _ in }
        XCTAssertEqual(page.phase,.secret); XCTAssertEqual(page.authAttempt,3)
        XCTAssertFalse(page.passwordBox.hasError)
        page.failed("Actual authentication failure",details:nil); page.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.progress.fraction,1); XCTAssertEqual(page.progress.model.last?.icon,"stepFail")
        XCTAssertFalse(try button("restart",in:page).isHidden)
        XCTAssertFalse(try button("edit",in:page).isHidden)
    }
    func testOtpBeforePasswordDoesNotInventRejectedPasswordAttempts() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")))
        let window = mount(page); defer { page.invalidate(); window.close() }
        page.askSecret(.init(passphrase:false,target:true,password:false,title:"Verification code:",attempt:1)) { _ in }
        page.passwordBox.stringValue = "123456"; page.submit(save:false)
        challenge(page,attempt:2)
        XCTAssertEqual(page.authAttempt,1)
        XCTAssertFalse(page.passwordBox.hasError)
        XCTAssertEqual(page.progress.model.filter { $0.key.hasPrefix("auth-") }.count,1)
    }
    func testTcpFailureCannotInventACompletedAuthenticationNode() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@127.0.0.1:1")))
        let window = mount(page); defer { page.invalidate(); window.close() }
        page.failed("Connection refused",details:"actual transport error"); page.layoutSubtreeIfNeeded()
        XCTAssertEqual(page.progress.model.map(\.key),["plug","term"])
        XCTAssertEqual(page.progress.model.last?.icon,"stepFail")
    }
    func testTrustChoicesAndChangedKeyBlockAreDistinctAndSingleUse() throws {
        for choice in ["trust-once","trust"] {
            let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")))
            let window = mount(page); defer { page.invalidate(); window.close() }
            var answers:[ConnCtl.HostKeyDecision] = []
            page.askHostKey(.init(changed:false,host:"example.invalid:22",fingerprint:"SHA256:fixture",line:"example.invalid ssh-ed25519 TEST")) { answers.append($0) }
            page.layoutSubtreeIfNeeded(); XCTAssertEqual(page.progress.model.map(\.key),["plug","tofu","term"])
            try button(choice,in:page).performClick(nil); try button(choice,in:page).performClick(nil)
            XCTAssertEqual(answers,[choice == "trust" ? .save : .once])
            challenge(page); XCTAssertEqual(page.progress.model.map(\.key),["plug","tofu","auth-1","term"])
        }
    }
    func testEyePreservesNativeEditorSelectionFontAndCenterline() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")))
        let window = mount(page); defer { page.invalidate(); window.close() }
        challenge(page)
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
        var responses:[ConnCtl.HostKeyDecision] = []
        page.askHostKey(.init(changed:true,host:"example.invalid:22",fingerprint:"SHA256:fixture",line:"")) { responses.append($0) }
        XCTAssertEqual(page.phase,.hostKey)
        XCTAssertTrue(window.firstResponder === (try button("close",in:page)))
        try button("close",in:page).performClick(nil)
        page.invalidate(); try button("trust",in:page).performClick(nil)
        XCTAssertEqual(responses,[.reject])
    }
    func testFailureMovesKeyboardFocusToRecoveryAndKeepsCloseReachable() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")))
        let window = mount(page); window.makeKeyAndOrderFront(nil)
        defer { page.invalidate(); window.close() }
        let restart = try button("restart",in:page), edit = try button("edit",in:page)
        let close = try button("close",in:page)
        XCTAssertTrue(window.makeFirstResponder(page))
        page.failed("Connection refused",details:"fixture detail")
        XCTAssertEqual(page.phase,.failed)
        XCTAssertTrue(window.firstResponder === restart)
        XCTAssertFalse(restart.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(edit.isHiddenOrHasHiddenAncestor)
        func tab(_ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:modifiers,
                timestamp:0,windowNumber:window.windowNumber,context:nil,
                characters:"\t",charactersIgnoringModifiers:"\t",isARepeat:false,keyCode:48))
        }
        var visited: [NSView] = [try XCTUnwrap(window.firstResponder as? NSView)]
        for _ in 0..<8 {
            XCTAssertTrue(FormKeyboardNavigation.handle(try tab(),in:window))
            let next = try XCTUnwrap(window.firstResponder as? NSView)
            visited.append(next)
            if next === restart { break }
        }
        XCTAssertTrue(visited.contains { $0 === close })
        XCTAssertTrue(visited.contains { $0 === edit })
        XCTAssertTrue(visited.contains { $0 === restart })
        XCTAssertGreaterThan(visited.count,3,"Tab must traverse the failure details and recovery actions")
        let previous = try XCTUnwrap(visited.dropLast().last)
        XCTAssertTrue(FormKeyboardNavigation.handle(try tab(.shift),in:window))
        XCTAssertTrue(window.firstResponder === previous)
        var closed = 0; page.onClose = { closed += 1 }
        let escape = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],
            timestamp:0,windowNumber:window.windowNumber,context:nil,
            characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53))
        window.sendEvent(escape)
        XCTAssertEqual(closed,1)
    }
    func testMissingUsernameNeverStartsNetworkButKnownUsernameBeginsHandshake() {
        let tab = SSHTab(hostId:nil,quickTarget:"example.invalid",window:nil,title:"fixture")
        tab.startSession(); XCTAssertNil(tab.session); XCTAssertNil(tab.conn.sess)
        XCTAssertEqual(tab.onboarding?.phase,.username); tab.kill()
        let known = SSHTab(hostId:nil,quickTarget:"user@127.0.0.1:1",window:nil,title:"fixture")
        known.startSession(); XCTAssertNotNil(known.conn.sess); XCTAssertTrue(known.onboarding?.phase == .connecting || known.onboarding?.phase == .failed); known.kill()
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
        challenge(page)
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
        let presented = expectation(for: NSPredicate { _, _ in
            !label.isHiddenOrHasHiddenAncestor
        }, evaluatedWith: workspace.view)
        wait(for: [presented], timeout: 2)
        workspace.layoutNow()
        XCTAssertNil(leaf.onboarding); XCTAssertFalse(label.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(label.superview?.superview?.frame.height,27)
    }
}

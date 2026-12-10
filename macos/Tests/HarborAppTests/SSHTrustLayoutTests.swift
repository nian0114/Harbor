import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHTrustLayoutTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    private func control(_ id: String, in page: NSView) throws -> NSView {
        try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "ssh-onboarding-" + id })
    }
    private func page() throws -> SSHOnboardingPage {
        let view = SSHOnboardingPage(target: try XCTUnwrap(SSHQuickTarget("deploy@example.invalid")), persistence: QuickSSHHostStore(vault: nil))
        view.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        return view
    }
    func testConfirmationFollowsTheFullFingerprintAndPrecedesActionsAcrossSkins() throws {
        let page = try page()
        let old = Theme.appThemeID, mode = Theme.mode
        defer { page.invalidate(); Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let full = "SHA256:0123456789abcdefghijklmnopqrstuvwxyzABCDEFGH"
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            page.askHostKey(.init(changed: false, host: "example.invalid:22", fingerprint: full, line: "example.invalid ssh-ed25519 TEST")) { _ in }
            page.layoutSubtreeIfNeeded()
            let prompt = try XCTUnwrap(control("trust-confirmation", in: page) as? NSTextField)
            let fingerprint = try XCTUnwrap(control("fingerprint", in: page) as? NSTextField)
            let box = try XCTUnwrap(fingerprint.superview), trust = try XCTUnwrap(box.superview)
            let desc = try XCTUnwrap(all(trust).compactMap { $0 as? NSTextField }.first { $0.stringValue.contains("ssh-ed25519") })
            XCTAssertFalse(prompt.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(prompt.stringValue, L("是否将此主机添加到已知主机列表？"))
            XCTAssertEqual(prompt.font?.pointSize, 12.5)
            let attributes = prompt.attributedStringValue.attributes(at: 0, effectiveRange: nil)
            XCTAssertEqual((attributes[.font] as? NSFont)?.pointSize, 12.5)
            XCTAssertEqual((attributes[.foregroundColor] as? NSColor)?.usingColorSpace(.sRGB), skin.color("text-2").color.usingColorSpace(.sRGB))
            let style = try XCTUnwrap(prompt.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertEqual(style.minimumLineHeight, 20.625); XCTAssertEqual(style.maximumLineHeight, 20.625)
            let textRect = prompt.alignmentRect(forFrame: prompt.frame)
            XCTAssertEqual(box.frame.minY - textRect.maxY, 9, accuracy: 0.01)
            let fpRect = try XCTUnwrap(page.documentView).convert(box.bounds, from: box)
            let promptRect = try XCTUnwrap(page.documentView).convert(textRect, from: trust)
            let button = try control("trust", in: page)
            let actions = try XCTUnwrap(button.superview)
            let actionRect = try XCTUnwrap(page.documentView).convert(actions.bounds, from: actions)
            XCTAssertGreaterThan(promptRect.minY, fpRect.maxY)
            XCTAssertEqual(actionRect.minY - promptRect.maxY, 24, accuracy: 0.01)
            XCTAssertEqual(fingerprint.stringValue, full); XCTAssertTrue(fingerprint.isSelectable)
            XCTAssertTrue(desc.stringValue.contains(L("请通过电话 / 控制台等带外渠道核对指纹后再信任，防止中间人攻击。")))
        }
    }
    func testChangedKeysHideConfirmationAndCannotBeAccepted() throws {
        let page = try page(); defer { page.invalidate() }
        var responses: [ConnCtl.HostKeyDecision] = []
        page.askHostKey(.init(changed: true, host: "example.invalid:22", fingerprint: "SHA256:changed", line: "example.invalid ssh-ed25519 TEST")) { responses.append($0) }
        page.layoutSubtreeIfNeeded()
        XCTAssertTrue(try control("trust-confirmation", in: page).isHiddenOrHasHiddenAncestor)
        for id in ["trust", "trust-once"] {
            let button = try XCTUnwrap(control(id, in: page) as? NSButton)
            XCTAssertTrue(button.isHiddenOrHasHiddenAncestor); button.performClick(nil)
        }
        XCTAssertTrue(responses.isEmpty); XCTAssertEqual(page.phase, .hostKey)
        XCTAssertFalse(try control("fingerprint", in: page).isHiddenOrHasHiddenAncestor)
    }
    private func mounted(_ run:(NSWindow,SSHOnboardingPage)throws->Void) throws {
        let view=try page()
        let window=NSWindow(contentRect:view.frame,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=view
        defer { view.invalidate();window.close() }
        try run(window,view)
    }
    private func enter(_ window:NSWindow,modifiers:NSEvent.ModifierFlags = []) throws -> NSEvent {
        try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:modifiers,timestamp:0,
            windowNumber:window.windowNumber,context:nil,characters:"\r",charactersIgnoringModifiers:"\r",isARepeat:false,keyCode:36))
    }
    func testFirstUseReturnAddsAndContinuesExactlyOnceInsteadOfClosing() throws {
        try mounted { window,page in
            var answers:[ConnCtl.HostKeyDecision]=[], closed=false
            page.onClose={ closed=true }
            page.askHostKey(.init(changed:false,host:"example.invalid:22",fingerprint:"SHA256:fixture",line:"example.invalid ssh-ed25519 TEST")) { answers.append($0) }
            let primary=try control("trust",in:page)
            XCTAssertTrue(window.firstResponder === primary)
            XCTAssertTrue(window.performKeyEquivalent(with:try enter(window)))
            XCTAssertEqual(answers,[.save]);XCTAssertFalse(closed);XCTAssertEqual(page.phase,.connecting)
            _ = window.performKeyEquivalent(with:try enter(window))
            XCTAssertEqual(answers,[.save]);XCTAssertFalse(closed)
        }
    }
    func testReturnStillUsesThePrimaryActionAfterSelectingTheFingerprint() throws {
        try mounted { window,page in
            var answers:[ConnCtl.HostKeyDecision]=[]
            page.askHostKey(.init(changed:false,host:"example.invalid:22",fingerprint:"SHA256:fixture",line:"example.invalid ssh-ed25519 TEST")) { answers.append($0) }
            XCTAssertTrue(window.makeFirstResponder(try control("fingerprint",in:page)))
            XCTAssertTrue(window.performKeyEquivalent(with:try enter(window)))
            XCTAssertEqual(answers,[.save])
        }
    }
    func testChangedKeysAndInvalidatedChallengesNeverAcquireAnAcceptShortcut() throws {
        try mounted { window,page in
            var answers:[ConnCtl.HostKeyDecision]=[]
            page.askHostKey(.init(changed:true,host:"example.invalid:22",fingerprint:"SHA256:changed",line:"")) { answers.append($0) }
            XCTAssertTrue(window.firstResponder === (try control("close",in:page)))
            _ = window.performKeyEquivalent(with:try enter(window))
            XCTAssertTrue(answers.isEmpty)
            page.invalidate()
            _ = window.performKeyEquivalent(with:try enter(window))
            XCTAssertEqual(answers,[.reject])
        }
    }
    func testEscapeClosesAndRejectsAnUnknownHostInsteadOfAcceptingIt() throws {
        try mounted { window,page in
            var answers:[ConnCtl.HostKeyDecision]=[], closed=false
            page.onClose={ closed=true;page.invalidate() }
            page.askHostKey(.init(changed:false,host:"example.invalid:22",fingerprint:"SHA256:fixture",line:"example.invalid ssh-ed25519 TEST")) { answers.append($0) }
            page.cancelOperation(nil)
            XCTAssertTrue(closed);XCTAssertEqual(answers,[.reject])
            _ = window.performKeyEquivalent(with:try enter(window));XCTAssertEqual(answers,[.reject])
        }
    }
}

import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SSHCredentialPromptTests:XCTestCase {
    func testModalRetriesBeforeReplyAndClearsInput() throws {
        let parent = NSWindow()
        parent.isReleasedWhenClosed = false
        var writes = [String](), replies = [String?]()
        let modal = ConnCtl.presentSecret(.init(passphrase: true, target: true, password: false,
            title: "Passphrase", attempt: 1, remember: { writes.append($0); return writes.count == 2 }),
            pin: false, in: parent) { replies.append($0) }
        defer { modal.dismiss(false); parent.close() }
        let field = try XCTUnwrap(all(modal).compactMap { $0 as? NSSecureTextField }.first)
        let toggle = try XCTUnwrap(all(modal).compactMap { $0 as? VSwitch }.first)
        XCTAssertFalse(toggle.isOn)
        toggle.setOn(true)
        field.stringValue = "fixture"
        modal.dismiss(true)
        XCTAssertTrue(replies.isEmpty)
        XCTAssertEqual(field.stringValue, "fixture")
        modal.dismiss(true)
        XCTAssertEqual(writes, ["fixture", "fixture"])
        XCTAssertEqual(replies, ["fixture"])
        XCTAssertEqual(field.stringValue, "")
    }

    func testModalChallengeAndPINNeverOfferRemember() {
        for pin in [false, true] {
            let parent = NSWindow()
            parent.isReleasedWhenClosed = false
            let modal = ConnCtl.presentSecret(.init(passphrase: false, target: true, password: false,
                title: "Challenge", attempt: 1, remember: { _ in XCTFail(); return false }),
                pin: pin, in: parent) { XCTAssertNil($0) }
            XCTAssertFalse(all(modal).contains { $0 is VSwitch })
            modal.dismiss(false)
            parent.close()
        }
    }

    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testPrivateKeyPassphraseRememberFailureRetainsThePromptAndRetryUsesSameReply() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("fixture@host.invalid")),persistence:QuickSSHHostStore(vault:nil))
        defer { page.invalidate() }
        var canSave = false, saved:[String] = [], replies:[String?] = []
        page.askSecret(.init(passphrase:true,target:true,password:false,title:"Passphrase",attempt:1,remember:{ value in
            if canSave { saved.append(value) }; return canSave
        })) { replies.append($0) }
        let remember = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "ssh-onboarding-remember-passphrase" } as? NSButton)
        XCTAssertFalse(remember.isHidden); remember.state = .on
        page.passwordBox.stringValue = "passphrase fixture"; page.submit(save:false)
        XCTAssertTrue(replies.isEmpty); XCTAssertEqual(page.passwordBox.stringValue,"passphrase fixture")
        canSave = true; page.submit(save:false)
        XCTAssertEqual(saved,["passphrase fixture"]); XCTAssertEqual(replies.count,1)
        XCTAssertEqual(replies.first!,"passphrase fixture"); XCTAssertEqual(page.passwordBox.stringValue,"")
    }

}

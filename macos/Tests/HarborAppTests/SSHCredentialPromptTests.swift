import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SSHCredentialPromptTests:AppControllerTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testPrivateKeyPassphraseRememberFailureRetainsThePromptAndRetryUsesSameReply() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("fixture@host.invalid")),persistence:QuickSSHHostStore(vault:nil))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = page
        defer { page.invalidate(); window.close() }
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

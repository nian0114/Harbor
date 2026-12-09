import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SSHRandomartTests:AppControllerTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testRandomartRemainsSeparateFromTheCopyableFingerprint() throws {
        let page = SSHOnboardingPage(target:try XCTUnwrap(SSHQuickTarget("fixture@host.invalid")),persistence:QuickSSHHostStore(vault:nil))
        defer { page.invalidate() }
        page.askHostKey(.init(changed:false,host:"host.invalid:22",fingerprint:"SHA256:fixture",line:"host.invalid ssh-ed25519 fixture",randomart:"+---+\n| . |\n+---+")) { _ in }
        let art = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "ssh-onboarding-randomart" } as? NSTextField)
        XCTAssertTrue(art.stringValue.contains("| . |")); XCTAssertFalse(art.isHidden)
        XCTAssertGreaterThan(art.intrinsicContentSize.height,30)
        let fingerprint = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "ssh-onboarding-fingerprint" } as? NSTextField)
        XCTAssertEqual(fingerprint.stringValue,"SHA256:fixture")
    }

}

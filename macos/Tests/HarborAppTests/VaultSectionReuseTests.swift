import AppKit
import XCTest
@testable import Harbor

final class VaultSectionReuseTests: AppControllerTestCase {
    func testBrowserReturnReusesTheSamePageAndRepeatedSelectionDoesNotRebuild() throws {
        let window = MainWindow(startServices: false)
        defer { window.close() }
        let tab = window.vaultTab
        let hosts = try XCTUnwrap(tab.sectionArea.subviews.first)
        tab.showSection(0)
        XCTAssertTrue(tab.sectionArea.subviews.first === hosts)
        let keychain = try XCTUnwrap(kSections.firstIndex { $0.id == "keychain" })
        tab.showSection(keychain)
        XCTAssertFalse(tab.sectionArea.subviews.first === hosts)
        tab.showSection(0)
        XCTAssertTrue(tab.sectionArea.subviews.first === hosts)
        tab.resetBrowserStateAfterVaultWipe()
        tab.showSection(0)
        XCTAssertFalse(tab.sectionArea.subviews.first === hosts, "Wipe must not restore a cached browser")
    }
}

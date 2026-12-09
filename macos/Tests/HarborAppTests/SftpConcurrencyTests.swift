import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpConcurrencyTests:AppControllerTestCase {
    func testConcurrencyUpdatesExistingViewAndAcceptsBothStoredTypes() {
        let vault = Vault.shared, old = vault.setting("sftp_concurrency") ?? "3"
        defer { vault.setSetting("sftp_concurrency",old) }
        let view = SftpView()
        vault.setSettingsInt("sftp_concurrency",7); view.applyConcurrency(); XCTAssertEqual(view.conc,7)
        vault.setSetting("sftp_concurrency","6"); view.applyConcurrency(); XCTAssertEqual(view.conc,6)
        vault.setSettingsInt("sftp_concurrency",100); view.applyConcurrency(); XCTAssertEqual(view.conc,8)
        view.teardown()
    }
}

import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class AccountStatusTests: XCTestCase {
    func testUnknownTotpDoesNotStartSetupOrOpenTheDisableSheet() {
        XCTAssertNil(SyncService.shared.totpStatus)
        let before = SyncService.shared.isBusy
        let page = AccountPage(frame: .zero)
        page.openTotp()
        XCTAssertEqual(SyncService.shared.isBusy, before)
        XCTAssertNil(page.window?.attachedSheet)
        XCTAssertEqual(AccountStatusText.totp(nil), L("TOTP 两步验证状态待确认"))
        XCTAssertEqual(AccountStatusText.totp(false), L("TOTP 两步验证未开启"))
        XCTAssertEqual(AccountStatusText.totp(true), L("TOTP 两步验证已开启"))
        XCTAssertEqual(AccountStatusText.totpAction(nil), L("两步验证（需确认状态）"))
        XCTAssertEqual(AccountStatusText.totpAction(true), L("关闭两步验证"))
        XCTAssertEqual(AccountStatusText.totpAction(false), L("开启两步验证"))
    }
}

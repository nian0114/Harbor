import HarborKit
import XCTest
@testable import Harbor

final class AccountDeviceListTests: XCTestCase {
    func testEmptySuccessStaysLoadedAndDoesNotRequestAgainUntilExplicitReload() throws {
        let list = AccountDeviceList(); list.activate(account: "account-a")
        let request = try XCTUnwrap(list.begin()); XCTAssertNil(list.begin())
        XCTAssertTrue(list.finish(request, devices: [], error: nil))
        XCTAssertEqual(list.phase, .loaded); XCTAssertTrue(list.devices.isEmpty)
        list.activate(account: "account-a"); XCTAssertNil(list.begin())
        list.reload(); XCTAssertNotNil(list.begin())
    }
    func testFailureHasAnExplicitRetryAndIgnoresThePreviousResponseAfterRetry() throws {
        let list = AccountDeviceList(); list.activate(account: "account-a")
        let first = try XCTUnwrap(list.begin())
        XCTAssertTrue(list.finish(first, devices: nil, error: "offline"))
        XCTAssertEqual(list.phase, .failed); XCTAssertEqual(list.error, "offline"); XCTAssertNil(list.begin())
        list.reload(); let second = try XCTUnwrap(list.begin())
        XCTAssertFalse(list.finish(first, devices: [], error: nil))
        XCTAssertEqual(list.phase, .loading)
        XCTAssertTrue(list.finish(second, devices: [], error: nil)); XCTAssertNil(list.error)
    }
    func testAccountChangeOrLogoutClearsDevicesAndRejectsStaleRequests() throws {
        let list = AccountDeviceList(); list.activate(account: "account-a")
        let devices = SyncKit.parseDevices("{\"devices\":[{\"id\":\"a-device\",\"name\":\"Private device\"}]}")
        XCTAssertTrue(list.finish(try XCTUnwrap(list.begin()), devices: devices, error: nil))
        XCTAssertEqual(list.devices.map(\.id), ["a-device"])
        list.reload(); let old = try XCTUnwrap(list.begin())
        list.activate(account: "account-b"); XCTAssertTrue(list.devices.isEmpty)
        XCTAssertFalse(list.finish(old, devices: devices, error: nil))
        let current = try XCTUnwrap(list.begin()); list.activate(account: nil)
        XCTAssertFalse(list.finish(current, devices: devices, error: nil)); XCTAssertNil(list.begin())
        XCTAssertTrue(list.devices.isEmpty)
    }
}

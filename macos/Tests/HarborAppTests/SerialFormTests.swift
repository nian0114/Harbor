import AppKit
import XCTest
@testable import Harbor

final class SerialFormTests: XCTestCase {
    func testRefreshPreservesSettingsAndNeverSwitchesARemovedPortToAnotherDevice() throws {
        _ = NSApplication.shared
        var devices = ["/dev/cu.a","/dev/cu.b"]
        let form = SerialForm(discover:{ devices })
        form.device.selectItem(at:1); form.baud.selectItem(withTitle:"9600"); form.parity.selectItem(at:2)
        XCTAssertEqual(form.configuration?.device,"/dev/cu.b")
        devices.append("/dev/cu.c"); form.refresh()
        XCTAssertEqual(form.configuration?.device,"/dev/cu.b")
        XCTAssertEqual(form.configuration?.baud,9600); XCTAssertEqual(form.configuration?.parity,2)
        devices.removeAll { $0 == "/dev/cu.b" }; form.refresh()
        XCTAssertNil(form.configuration)
        devices.append("/dev/cu.b"); form.refresh()
        XCTAssertEqual(form.configuration?.device,"/dev/cu.b")
        XCTAssertEqual(form.configuration?.baud,9600)
    }
    func testEmptyDevicesRemainAnEditableFormWithNoImplicitConnection() {
        _ = NSApplication.shared
        let form = SerialForm(discover:{ [] })
        XCTAssertNil(form.configuration); XCTAssertFalse(form.device.isEnabled)
        XCTAssertTrue(form.baud.isEnabled)
    }
}

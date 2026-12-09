import Foundation
import CHarbor
import XCTest
@testable import HarborKit

final class SerialConfigurationTests: XCTestCase {
    func testDefaultsAndNativeOptionsPreserveTheExactDevice() {
        let configuration = SerialConfiguration(device:"/dev/cu.usbserial-001")
        XCTAssertTrue(configuration.isValid)
        XCTAssertEqual(configuration.summary,"cu.usbserial-001 · 115200 · 8N1")
        configuration.withOptions { native in
            XCTAssertEqual(String(cString:native.device),configuration.device)
            XCTAssertEqual(native.baud,115200); XCTAssertEqual(native.data_bits,8)
            XCTAssertEqual(native.parity,HB_SERIAL_PARITY_NONE); XCTAssertEqual(native.stop_bits,1)
            XCTAssertEqual(native.flow,HB_SERIAL_FLOW_NONE)
        }
    }
    func testInvalidSettingsAndNulPathsAreRejected() {
        var value = SerialConfiguration(device:"/dev/cu.test")
        value.baud = 12345; XCTAssertFalse(value.isValid)
        value.baud = 9600; value.dataBits = 9; XCTAssertFalse(value.isValid)
        value.dataBits = 8; value.parity = 3; XCTAssertFalse(value.isValid)
        value.parity = 0; value.stopBits = 3; XCTAssertFalse(value.isValid)
        value.stopBits = 1; value.flow = -1; XCTAssertFalse(value.isValid)
        XCTAssertFalse(SerialConfiguration(device:"/tmp/file").isValid)
        XCTAssertFalse(SerialConfiguration(device:"/dev/cu.test\0suffix").isValid)
    }
    func testDiscoveryFiltersAndSortsCalloutPortsWithoutRunningCommands() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        for name in ["cu.z","tty.usb","cu.a","disk0"] { try Data().write(to:dir.appendingPathComponent(name)) }
        XCTAssertEqual(SerialConfiguration.devices(in:dir),["cu.a","cu.z"].map { dir.appendingPathComponent($0).path })
    }
}

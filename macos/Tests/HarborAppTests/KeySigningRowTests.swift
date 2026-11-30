import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class KeySigningRowTests: XCTestCase {
    private func views(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(views) }
    private func check(available: Bool, turnOff: Bool = false) throws {
        let oldCapability = Biometric.canEvaluate
        let oldReason = Biometric.unavailableReason
        Biometric.canEvaluate = { available }
        Biometric.unavailableReason = { "Touch ID unavailable on this test device" }
        defer { Biometric.canEvaluate = oldCapability; Biometric.unavailableReason = oldReason }
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false
        let page = KeychainPage(frame: parent.contentView!.bounds)
        parent.contentView = page
        XCTAssertTrue(NSApp.sendAction(NSSelectorFromString("genKey"), to: page, from: nil))
        let sheet = try XCTUnwrap(parent.attachedSheet)
        let modal = try XCTUnwrap(sheet.contentView as? HModal)
        defer {
            modal.dismiss(false)
            sheet.orderOut(nil); parent.close()
        }
        for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
        let all = views(modal)
        let toggle = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "kgen-confirm" } as? VSwitch)
        XCTAssertEqual(toggle.isOn, available)
        XCTAssertEqual(toggle.isEnabled, available)
        XCTAssertFalse(toggle.green)
        XCTAssertEqual(toggle.bounds.size, NSSize(width: 38, height: 22))
        let row = try XCTUnwrap(toggle.superview)
        XCTAssertEqual(toggle.frame.maxX, row.bounds.maxX, accuracy: 0.5)
        let detail = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "kgen-confirm-detail" } as? NSTextField)
        XCTAssertEqual(detail.font?.pointSize, 11.5)
        XCTAssertEqual(detail.stringValue, available ? "macOS Touch ID" : Biometric.unavailableReason())
        XCTAssertLessThan(detail.convert(detail.bounds, to: row).maxX, toggle.frame.minX)
        if turnOff { XCTAssertTrue(toggle.accessibilityPerformPress()); XCTAssertFalse(toggle.isOn) }
        if !available { XCTAssertFalse(toggle.accessibilityPerformPress()); XCTAssertFalse(toggle.isOn) }
        let type = try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "kgen-type" } as? NSPopUpButton)
        XCTAssertFalse(try XCTUnwrap(type.item(at: 4)).isEnabled)
        let name = "signing-row-" + UUID().uuidString
        try XCTUnwrap(all.first { $0.accessibilityIdentifier() == "kgen-name" } as? NSTextField).stringValue = name
        modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }.last?.performClick(nil)
        let keys = Vault.shared.list("key")
        defer { keys.forEach { hb_obj_free($0) } }
        let saved = try XCTUnwrap(keys.first { hb_obj_get_str($0, "name").str == name })
        defer { Vault.shared.delete(hb_obj_id(saved).str) }
        XCTAssertEqual(hb_obj_get_bool(saved, "confirm", false), available && !turnOff)
    }
    func testAvailableDeviceDefaultsOnAndPersistsConfirmation() throws { try check(available: true) }
    func testAvailableDeviceCanOptOutAndPersistsOff() throws { try check(available: true, turnOff: true) }
    func testUnavailableDeviceExplainsAndCannotEnableConfirmation() throws { try check(available: false) }
}

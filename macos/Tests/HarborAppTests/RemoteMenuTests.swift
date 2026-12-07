import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemoteMenuTests: XCTestCase {
    func testEachDropdownOnlyChangesItsOwnSettingAndUsesActualDepthStatus() {
        let tab = DesktopTab(hostId:UUID().uuidString,title:"Menu fixture")
        defer { tab.kill() }
        let original = tab.remoteSettings
        let resolution = tab.remoteMenuEntries(.resolution)
        XCTAssertEqual(resolution.filter { !$0.sep && !$0.header }.count,7)
        XCTAssertEqual(resolution.filter(\.checked).count,1)
        resolution[2].fire?()
        XCTAssertEqual(tab.remoteSettings.resolution,"1280x720")
        XCTAssertEqual(tab.remoteSettings.clipboard,original.clipboard)
        XCTAssertEqual(tab.remoteSettings.colorDepth,original.colorDepth)
        let color = tab.remoteMenuEntries(.color)
        XCTAssertEqual(color.filter { !$0.header }.count,4)
        color[3].fire?(); XCTAssertEqual(tab.remoteSettings.colorDepth,16)
        XCTAssertTrue(tab.remoteMenuEntries(.color)[3].checked)
        let clipboard = tab.remoteMenuEntries(.clipboard)
        XCTAssertEqual(clipboard.filter { !$0.header }.count,4)
        clipboard.last?.fire?(); XCTAssertEqual(tab.remoteSettings.clipboard,.none)
        XCTAssertEqual(tab.remoteSettings.resolution,"1280x720")
        XCTAssertEqual(tab.remoteSettings.audio,original.audio)
        tab.kill(); XCTAssertFalse(color[1].validate?() ?? true)
    }
    func testDockedToolbarHasSeparateDropdownsAndNoCanvasBadgeOrGear() throws {
        let tab = DesktopTab(hostId:UUID().uuidString,title:"Toolbar fixture")
        defer { tab.kill() }
        func all(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(all) }
        let views = all(tab.view)
        for id in ["rd-open-resolution","rd-open-color","rd-open-clipboard","rd-toggle-audio"] {
            XCTAssertNotNil(views.first { $0.accessibilityIdentifier() == id })
        }
        XCTAssertNil(views.first { $0.accessibilityIdentifier() == "rd-status-badge" })
        XCTAssertNil(views.first { $0.accessibilityIdentifier() == "rd-settings" })
        let controls = views.compactMap { $0 as? NSButton }
        let resolution = try XCTUnwrap(controls.first { $0.accessibilityIdentifier() == "rd-open-resolution" })
        let color = try XCTUnwrap(controls.first { $0.accessibilityIdentifier() == "rd-open-color" })
        XCTAssertNotEqual(resolution.action,color.action)
    }
}

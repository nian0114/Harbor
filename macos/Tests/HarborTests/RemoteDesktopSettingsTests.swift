import XCTest
import CHarbor
@testable import HarborKit

final class RemoteDesktopSettingsTests: XCTestCase {
    func testNegotiatedColorDepthKeepsTheRequestedPreference() {
        let saved = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        Lang.apply("zh_CN")
        let translations = [L("请求 %d-bit"): "Requested %d-bit",
                            L("实际 %d-bit"): "Actual %d-bit",
                            L("实际 %d-bit（请求 %d-bit）"): "Actual %d-bit (requested %d-bit)"]
        Lang.apply("en", enTable:translations)
        defer { Lang.apply(saved.0.rawValue, preferredLanguages:[saved.1], enTable:saved.2) }
        var settings = RemoteDesktopSettings(); settings.colorDepth = 16
        XCTAssertEqual(settings.colorDepthStatus(actual:nil), "Requested 16-bit")
        XCTAssertEqual(settings.colorDepthStatus(actual:16), "Actual 16-bit")
        XCTAssertEqual(settings.colorDepthStatus(actual:32), "Actual 32-bit (requested 16-bit)")
        XCTAssertEqual(settings.colorDepth, 16)
    }
    func testLegacyDefaultsAndInvalidSyncedValuesRemainSafe() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        XCTAssertEqual(RemoteDesktopSettings.read(object),RemoteDesktopSettings())
        hb_obj_set_str(object,"rd_resolution","invalid"); hb_obj_set_int(object,"rd_color_depth",123)
        hb_obj_set_int(object,"rd_custom_width",Int64.max); hb_obj_set_int(object,"rd_custom_height",0)
        hb_obj_set_str(object,"rd_clipboard","invalid")
        XCTAssertEqual(RemoteDesktopSettings.read(object),RemoteDesktopSettings())
    }
    func testEveryClipboardDirectionAndCustomDisplayRoundTrips() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        for policy in RemoteDesktopSettings.Clipboard.allCases {
            var value = RemoteDesktopSettings(); value.resolution = "custom"; value.customWidth = 1921; value.customHeight = 1081
            value.colorDepth = 16; value.audio = false; value.clipboard = policy; value.toolbarPinned = false
            value.write(object); XCTAssertEqual(RemoteDesktopSettings.read(object),value)
            XCTAssertEqual(value.dimensions(width:1,height:1).0,1921)
        }
        XCTAssertTrue(RemoteDesktopSettings.Clipboard.a2b.sends); XCTAssertFalse(RemoteDesktopSettings.Clipboard.a2b.receives)
        XCTAssertFalse(RemoteDesktopSettings.Clipboard.b2a.sends); XCTAssertTrue(RemoteDesktopSettings.Clipboard.b2a.receives)
        XCTAssertFalse(RemoteDesktopSettings.Clipboard.none.sends); XCTAssertFalse(RemoteDesktopSettings.Clipboard.none.receives)
        let auto = RemoteDesktopSettings().dimensions(width:1399,height:859)
        XCTAssertEqual(auto.0,1398); XCTAssertEqual(auto.1,858)
    }
}

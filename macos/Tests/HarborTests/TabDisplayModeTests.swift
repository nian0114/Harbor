import XCTest
@testable import HarborKit
final class TabDisplayModeTests: XCTestCase {
    func testThreePoliciesPreserveActiveTabAndAlwaysCompactInactivePinsWithSessions() {
        let widths:[CGFloat] = [156,80,180,200]
        XCTAssertEqual(TabDisplayMode.auto.collapsed(widths:widths,available:900,selected:2,pinned:2),[0,1])
        XCTAssertEqual(TabDisplayMode.auto.collapsed(widths:widths,available:400,selected:2,pinned:2),[0,1,3])
        XCTAssertEqual(TabDisplayMode.never.collapsed(widths:widths,available:400,selected:2,pinned:2),[0,1])
        XCTAssertEqual(TabDisplayMode.always.collapsed(widths:widths,available:900,selected:2,pinned:2),[0,1,3])
        for mode in TabDisplayMode.allCases {
            for selected in 0...1 {
                XCTAssertEqual(mode.collapsed(widths:[156,80],available:900,selected:selected,pinned:2),[0,1])
                XCTAssertTrue(mode.collapsed(widths:widths,available:400,selected:selected,pinned:2).isSuperset(of:[0,1]))
            }
        }
        XCTAssertEqual(TabDisplayMode(setting:"bad"),.auto)
    }
    func testRetiredShortcutRowsDoNotChangeExistingOverrideKeys() {
        let rows = ShortcutTable.effective(["new-local@2=cmd+opt+t","tab-next@6=cmd+opt+n","tab-next@8=ctrl+shift+tab","find@1=cmd+g","focus-mode@13=cmd+m"])
        XCTAssertFalse(rows.contains { ["find","focus-mode"].contains($0.id) })
        XCTAssertEqual(rows.first { $0.id == "new-local" }?.mods,SC_M_CMD|SC_M_OPT)
        let next = rows.filter { $0.id == "tab-next" }
        XCTAssertEqual(next.map(\.key),["n","tab"])
        var overrides:[String] = []
        ShortcutTable.setOverride(&overrides,idx:ShortcutTable.rows.firstIndex { $0.id == "new-local" }!,accel:"cmd+t")
        XCTAssertEqual(overrides,["new-local@2=cmd+t"])
    }
}

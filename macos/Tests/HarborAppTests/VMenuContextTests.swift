import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class VMenuContextTests: XCTestCase {
    func testThemedMenusFollowSkinAndDismissExactlyOnce() throws {
        let old = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = oldMode; Theme.reapply() }
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:480),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { VMenu.close(); window.close() }
        let anchor = NSView(frame:NSRect(x:25,y:430,width:120,height:30)); window.contentView!.addSubview(anchor)
        var closed = 0, fired = 0
        VMenu.show(anchor:anchor,entries:[VMenuEntry("Fixture",icon:"copy",shortcut:"⌘D",validate:{ false },fire:{ fired += 1 })],style:.titlebar,onClose:{ closed += 1 })
        let menu = try XCTUnwrap(window.contentView?.subviews.compactMap { $0 as? VMenuPanel }.first)
        XCTAssertGreaterThanOrEqual(menu.frame.width,216)
        let tint = try XCTUnwrap(descendants(menu).first { $0.accessibilityIdentifier() == "vmenu-tint" })
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            XCTAssertEqual(menu.layer?.borderColor,skin.color("tab-menu-border").color.cgColor)
            XCTAssertEqual(menu.layer?.backgroundColor,skin.color("tab-menu-bg").color.cgColor)
            XCTAssertEqual(tint.layer?.backgroundColor,skin.color("tab-menu-bg").color.cgColor)
            XCTAssertEqual(menu.shadow?.shadowColor,skin.color("tab-menu-shadow-color").color)
            let expected:CGFloat = skin.id == "nordic-mist" ? 21 : ["harbor-light","warm-sand"].contains(skin.id) ? 23 : 26
            XCTAssertEqual(menu.shadow?.shadowBlurRadius,expected)
        }
        let item = try XCTUnwrap(descendants(menu).compactMap { $0 as? VMenuItem }.first)
        XCTAssertTrue(item.accessibilityPerformPress()); XCTAssertEqual(fired,0); XCTAssertEqual(closed,1)
        VMenu.close(); XCTAssertEqual(closed,1)
    }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
}

import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class AppThemeSelectionTests:XCTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testSixCardsSelectOneSkinWithoutChangingTerminalAndAdaptToNarrowWindows() throws {
        var saved:OpaquePointer?;XCTAssertEqual(hb_vault_settings(Vault.shared.vault,&saved),HB_OK)
        defer { if let saved { _ = hb_vault_put(Vault.shared.vault,saved);hb_obj_free(saved) } }
        Vault.shared.setSetting("theme","nord")
        Vault.shared.setSetting("font_family","Menlo")
        let page=AppearancePanel(),window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=page;defer { window.close() }
        let cards=all(page).compactMap { $0 as? AppearanceAppThemeButton }
        XCTAssertEqual(cards.count,6)
        for card in cards {
            card.performClick(nil)
            XCTAssertEqual(Vault.shared.setting("app_theme"),card.skin.id)
            XCTAssertEqual(Vault.shared.setting("ui_theme"),card.skin.isDark ? "dark" : "light")
            XCTAssertEqual(Vault.shared.setting("theme"),"nord")
            XCTAssertEqual(cards.filter { $0.state == .on }.count,1)
            XCTAssertEqual(card.state,.on)
        }
        for width in [1400,680,1400] {
            window.setContentSize(.init(width:width,height:900))
            for _ in 0..<6 { page.layoutSubtreeIfNeeded() }
            let grid=try XCTUnwrap(all(page).first { $0 is AppearanceAppThemeGrid })
            let rows=Set(cards.map { Int($0.frame.minY.rounded()) })
            XCTAssertEqual(rows.count,width == 680 ? 3 : 2)
            for card in cards { XCTAssertTrue(grid.bounds.contains(card.frame));XCTAssertGreaterThan(card.frame.width,140) }
        }
        let reset=try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "appearance-reset" } as? HBtn)
        reset.performClick(nil)
        let fonts=try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "appearance-font-family" } as? NSPopUpButton)
        XCTAssertEqual(fonts.selectedItem?.representedObject as? String,"SF Mono")
        XCTAssertEqual(all(page).compactMap { $0 as? TerminalView }.first?.fontName,"SF Mono")
        XCTAssertEqual(Vault.shared.setting("app_theme"),"harbor-light")

    }
}

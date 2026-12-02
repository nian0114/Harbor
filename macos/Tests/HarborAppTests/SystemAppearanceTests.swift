import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SystemAppearanceTests:XCTestCase {
    func testFollowingSystemDoesNotRecursivelyAssignApplicationAppearance() throws {
        _ = NSApplication.shared
        let previousAppearance=NSApp.appearance,mode=Theme.mode,skin=Theme.appThemeID
        var saved:OpaquePointer?;XCTAssertEqual(hb_vault_settings(Vault.shared.vault,&saved),HB_OK)
        Theme.mode = .dark;NSApp.appearance=NSAppearance(named:.darkAqua)
        Vault.shared.setSetting("ui_theme","system")
        let app=App();var callbacks=0
        let observer=NSApp.observe(\.effectiveAppearance) { _,_ in
            callbacks += 1
            // Bound the callback for a useful assertion even if the guard regresses.
            if callbacks < 8,Theme.mode == .system { app.applyTheme() }
        }
        defer {
            observer.invalidate();Theme.mode=mode;Theme.appThemeID=skin;NSApp.appearance=previousAppearance
            if let saved { _ = hb_vault_put(Vault.shared.vault,saved);hb_obj_free(saved) }
        }
        app.applyTheme()
        XCTAssertNil(NSApp.appearance);XCTAssertEqual(Theme.mode,.system)
        XCTAssertLessThan(callbacks,3)
        let first=callbacks
        app.applyTheme();app.applyTheme()
        XCTAssertEqual(callbacks,first,"Reapplying an unchanged system policy must not assign appearance again")
    }
}

import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalPreferencesTests: XCTestCase {
    func testMissingMenloChoosesAnAvailableNamedFallbackBeforeTheGenericFont() throws {
        let monaco = try XCTUnwrap(NSFont(name:"Courier",size:17))
        let later = try XCTUnwrap(NSFont(name:"Courier New",size:17))
        let registry = ["Monaco":monaco,"Consolas":later]
        let resolved = TerminalPreferences.resolvedFont("Menlo",size:17) { name,size in
            XCTAssertEqual(size,17); return registry[name]
        }
        XCTAssertEqual(resolved.fontName,monaco.fontName)
        XCTAssertEqual(resolved.pointSize,17)
    }
    func testMissingFiraUsesAvailableSFMonoWithoutChangingTheSavedFontChoice() throws {
        let available = try XCTUnwrap(NSFont(name:"Courier",size:19))
        let stored = ["font_family":"Fira Code","font_size":"19"]
        let preferences = TerminalPreferences { stored[$0] }
        let resolved = TerminalPreferences.resolvedFont(preferences.fontName,size:preferences.fontSize) { name,size in
            name == "SF Mono" && size == 19 ? available : nil
        }
        XCTAssertEqual(resolved.fontName,available.fontName)
        XCTAssertEqual(preferences.fontName,"Fira Code")
    }
    func testDefaultsAndInvalidValuesUseThirteenAndOnePointFive() {
        for stored in [[:], ["font_size":"nan", "line_height":"-1"]] {
            let preferences = TerminalPreferences { stored[$0] }
            XCTAssertEqual(preferences.fontSize, 13)
            XCTAssertEqual(preferences.lineHeight, 1.5)
            XCTAssertEqual(preferences.fontName, "SF Mono")
        }
        let terminal = TerminalView()
        XCTAssertEqual(TerminalPreferences { $0 == "font_family" ? "Monospace" : nil }.fontName, "system")
        XCTAssertEqual(terminal.fontSize, 13)
        XCTAssertEqual(terminal.lineHeight, 1.5)
        XCTAssertEqual(terminal.cellSizePx().height, 19.5)
        XCTAssertGreaterThan(terminal.cellSizePx().width, 0)
    }
    func testSavedPreferencesIncludingLegacyLineHeightAreNotClampedOrRewritten() {
        let stored = ["font_family":"Menlo", "font_size":"17", "line_height":"1.15"]
        let preferences = TerminalPreferences { stored[$0] }
        XCTAssertEqual(preferences.fontName, "Menlo")
        XCTAssertEqual(preferences.fontSize, 17)
        XCTAssertEqual(preferences.lineHeight, 1.15)
    }
    func testNumericPreferencesFromOtherPlatformsAreReadWithoutChangingTheirTypes() throws {
        let object = try XCTUnwrap(hb_obj_new("settings")); defer { hb_obj_free(object) }
        hb_obj_set_int(object, "font_size", 19)
        hb_obj_set_double(object, "line_height", 1.8)
        hb_obj_set_str(object, "font_family", "Menlo")
        let preferences = TerminalPreferences { TerminalPreferences.setting(from: object, key: $0) }
        XCTAssertEqual(preferences.fontSize, 19)
        XCTAssertEqual(preferences.lineHeight, 1.8)
        XCTAssertEqual(preferences.fontName, "Menlo")
        XCTAssertEqual(hb_obj_get_int(object, "font_size", -1), 19)
        XCTAssertNil(hb_obj_get_str(object, "font_size"))
    }
    func testFontChangesRecomputeAndNotifyRealGridSize() {
        let terminal = TerminalView()
        terminal.frame = NSRect(x: 0, y: 0, width: 800, height: 400)
        terminal.fontName = "SF Mono"
        var last: (Int, Int)?
        terminal.onSizeChange = { last = ($0, $1) }
        // Menlo and Courier New can produce the same integer column count
        // at800px. Exercise an actual grid-size change, not a font-name change
        // that correctly needs no PTY resize notification.
        terminal.fontName = "Helvetica"
        let resized = expectation(description:"Settled font geometry reaches the size observer")
        DispatchQueue.main.async { resized.fulfill() }
        wait(for:[resized],timeout:2)
        XCTAssertEqual(last?.0, terminal.rows())
        XCTAssertEqual(last?.1, terminal.cols())
    }
    func testSystemFontIsAStableSettingResolvedByTheCurrentOperatingSystem() {
        let preferences = TerminalPreferences { $0 == "font_family" ? "system" : nil }
        XCTAssertEqual(preferences.fontName,"system")
        let terminal = TerminalView();terminal.fontName = preferences.fontName
        XCTAssertEqual(terminal.appearanceInfo["resolvedFont"] as? String,(NSFont.userFixedPitchFont(ofSize:13) ?? NSFont.monospacedSystemFont(ofSize:13,weight:.regular)).fontName)
        XCTAssertEqual(TerminalPreferences.resolvedFont("Menlo",size:17).fontName,NSFont(name:"Menlo",size:17)?.fontName)
        XCTAssertEqual(TerminalPreferences { $0 == "font_family" ? "SF Mono" : nil }.fontName,"SF Mono")
        let named = TerminalPreferences.resolvedFont("SF Mono",size:13)
        XCTAssertTrue(["SF Mono", "JetBrains Mono", "Menlo"].contains(named.familyName ?? ""))
    }
    func testReapplyingUnchangedPreferencesPreservesLayoutsAndThemeCallbacks() {
        let terminal = TerminalView()
        let before = terminal.appearanceInfo["layoutGeneration"] as? Int
        var changes = 0
        terminal.onThemeChange = { changes += 1 }
        for _ in 0..<20 {
            terminal.fontName = TerminalPreferences.defaultFont
            terminal.fontSize = TerminalPreferences.defaultSize
            terminal.lineHeight = TerminalPreferences.defaultLineHeight
            terminal.theme = .for("harbor")
        }
        XCTAssertEqual(terminal.appearanceInfo["layoutGeneration"] as? Int, before)
        XCTAssertEqual(changes, 0)
        terminal.fontSize += 1
        XCTAssertNotEqual(terminal.appearanceInfo["layoutGeneration"] as? Int, before)
        terminal.theme = .for("nord")
        XCTAssertEqual(changes, 1)
    }

}

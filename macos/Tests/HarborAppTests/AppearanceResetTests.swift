import AppKit
import CHarbor
import HarborKit
import SQLite3
import XCTest
@testable import Harbor

final class AppearanceResetTests: XCTestCase {
    func testResetClearsAutocompleteAtomicallyAndPreservesOtherSettings() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hb-appearance-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = directory.appendingPathComponent("vault.db").path
        var vault: OpaquePointer?
        let key = [UInt8](repeating: 0x37, count: 32)
        XCTAssertEqual(key.withUnsafeBufferPointer { hb_vault_open(path, $0.baseAddress, &vault) }, HB_OK)
        let handle = try XCTUnwrap(vault)
        defer { hb_vault_close(handle) }
        var object: OpaquePointer?
        XCTAssertEqual(hb_vault_settings(handle, &object), HB_OK)
        let settings = try XCTUnwrap(object)
        defer { hb_obj_free(settings) }
        hb_obj_set_str(settings, "theme", "ubuntu")
        hb_obj_set_str(settings, "font_size", "19")
        hb_obj_set_str(settings, "line_height", "1.9")
        hb_obj_set_str(settings, "font_family", "Menlo")
        hb_obj_set_bool(settings, "autocomplete", true)
        hb_obj_set_str(settings,"app_theme","forest-night")
        hb_obj_set_str(settings,"ui_theme","dark")
        XCTAssertEqual(hb_vault_put(handle, settings), HB_OK)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER deny_settings BEFORE UPDATE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END", nil, nil, nil), SQLITE_OK)
        XCTAssertFalse(TerminalPreferences.reset(in: handle))
        XCTAssertFalse(TerminalPreferences.setAppTheme("nordic-mist",mode:.light,in:handle))
        func assertValues(theme: String, size: String, height: String, autocomplete: Bool) throws {
            var raw: OpaquePointer?
            XCTAssertEqual(hb_vault_settings(handle, &raw), HB_OK)
            let read = try XCTUnwrap(raw); defer { hb_obj_free(read) }
            XCTAssertEqual(String(cString: hb_obj_get_str(read, "theme")), theme)
            XCTAssertEqual(Double(TerminalPreferences.setting(from: read, key: "font_size") ?? ""), Double(size))
            XCTAssertEqual(Double(TerminalPreferences.setting(from: read, key: "line_height") ?? ""), Double(height))
            XCTAssertEqual(hb_obj_get_bool(read, "autocomplete", false), autocomplete)
            XCTAssertEqual(String(cString: hb_obj_get_str(read, "font_family")), theme == "harbor" ? "SF Mono" : "Menlo")
            XCTAssertEqual(String(cString:hb_obj_get_str(read,"app_theme")),theme == "harbor" ? "harbor-light" : "forest-night")
            XCTAssertEqual(String(cString:hb_obj_get_str(read,"ui_theme")),theme == "harbor" ? "light" : "dark")
        }
        try assertValues(theme: "ubuntu", size: "19", height: "1.9", autocomplete: true)
        XCTAssertEqual(sqlite3_exec(db, "DROP TRIGGER deny_settings", nil, nil, nil), SQLITE_OK)
        XCTAssertTrue(TerminalPreferences.reset(in: handle))
        try assertValues(theme: "harbor", size: "13", height: "1.5", autocomplete: false)
        var rawNumeric: OpaquePointer?
        XCTAssertEqual(hb_vault_settings(handle, &rawNumeric), HB_OK)
        let numeric = try XCTUnwrap(rawNumeric); defer { hb_obj_free(numeric) }
        XCTAssertNil(hb_obj_get_str(numeric, "font_size"))
        XCTAssertNil(hb_obj_get_str(numeric, "line_height"))
        XCTAssertEqual(hb_obj_get_int(numeric, "font_size", -1), 13)
        XCTAssertEqual(hb_obj_get_double(numeric, "line_height", -1), 1.5)
    }
}

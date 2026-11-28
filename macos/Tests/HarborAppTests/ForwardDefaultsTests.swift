import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class ForwardDefaultsTests: XCTestCase {
    private func fields(_ view: NSView) -> [String: NSTextField] {
        var result: [String: NSTextField] = [:]
        func visit(_ v: NSView) {
            if let field = v as? NSTextField { result[field.accessibilityIdentifier()] = field }
            v.subviews.forEach(visit)
        }
        visit(view); return result
    }
    func testNewFormUsesActualBaselineValuesAndCommandPreview() throws {
        let form = ForwardForm(frame: .zero), values = fields(form)
        XCTAssertEqual(values["fwdf-bind"]?.stringValue, "127.0.0.1")
        XCTAssertEqual(values["fwdf-port"]?.stringValue, "15432")
        XCTAssertEqual(values["fwdf-dest"]?.stringValue, "db.internal")
        XCTAssertEqual(values["fwdf-dport"]?.stringValue, "5432")
        XCTAssertTrue(values["fwdf-cmd"]!.stringValue.contains("127.0.0.1:15432:db.internal:5432"))
    }
    func testEditingKeepsExistingEndpointsAndDoesNotReapplyNewDefaults() throws {
        let rule = try XCTUnwrap(hb_obj_new("forward")); defer { hb_obj_free(rule) }
        hb_obj_set_str(rule, "kind", "remote")
        hb_obj_set_str(rule, "bind_addr", "0.0.0.0")
        hb_obj_set_int(rule, "bind_port", 13306)
        hb_obj_set_str(rule, "dest_addr", "legacy.internal")
        hb_obj_set_int(rule, "dest_port", 3306)
        let form = ForwardForm(frame: .zero); form.fill(rule)
        let values = fields(form)
        XCTAssertEqual(values["fwdf-bind"]?.stringValue, "0.0.0.0")
        XCTAssertEqual(values["fwdf-port"]?.stringValue, "13306")
        XCTAssertEqual(values["fwdf-dest"]?.stringValue, "legacy.internal")
        XCTAssertEqual(values["fwdf-dport"]?.stringValue, "3306")
    }
}

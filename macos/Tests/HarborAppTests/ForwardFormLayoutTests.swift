import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ForwardFormLayoutTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(descendants)
    }
    private func control<T: NSView>(_ id: String, in view: NSView, as type: T.Type) throws -> T {
        try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func mounted() -> (HModal, ForwardForm) {
        let modal = HModal(title: "Forward layout")
        let form = ForwardForm(frame: .zero)
        form.install(in: modal)
        modal.frame = NSRect(x: 0, y: 0, width: 520, height: 650)
        for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
        return (modal, form)
    }

    func testLabeledFieldsFillModalWithWeightedEndpointColumns() throws {
        let (modal, form) = mounted()
        let kind = try control("fwdf-kind", in: form, as: NSPopUpButton.self)
        let via = try control("fwdf-via", in: form, as: NSPopUpButton.self)
        XCTAssertEqual(kind.numberOfItems, 3)
        for input in [kind, via] {
            let box = try XCTUnwrap(input.superview as? ModalFieldBox)
            XCTAssertEqual(box.frame.width, 231.5, accuracy: 0.5)
            XCTAssertEqual(box.frame.height, 38, accuracy: 0.5)
        }
        for pair in [("fwdf-bind", "fwdf-port"), ("fwdf-dest", "fwdf-dport")] {
            let a = try control(pair.0, in: form, as: NSTextField.self)
            let b = try control(pair.1, in: form, as: NSTextField.self)
            let ab = try XCTUnwrap(a.superview), bb = try XCTUnwrap(b.superview)
            let ar = form.convert(ab.bounds, from: ab), br = form.convert(bb.bounds, from: bb)
            XCTAssertEqual(ar.width, (474-11)*1.7/2.7, accuracy: 0.5)
            XCTAssertEqual(ar.width, br.width*1.7, accuracy: 1.7)
            XCTAssertEqual(br.minX - ar.maxX, 11, accuracy: 0.5)
            XCTAssertEqual(ar.minY, br.minY, accuracy: 0.5)
            for (id, rect) in [(pair.0, ar), (pair.1, br)] {
                let label = try control(id + "-label", in: form, as: NSTextField.self)
                let lr = form.convert(label.bounds, from: label)
                XCTAssertGreaterThanOrEqual(lr.minY, rect.maxY + 4)
                XCTAssertEqual(label.font?.pointSize, 12)
            }
        }
        XCTAssertEqual(modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }.count, 3)
        let start = try control("fwdf-savestart", in: modal, as: HBtn.self)
        XCTAssertEqual(start.style, .primary)
        XCTAssertEqual(start.frame.height, start.paddedContentSize.height, accuracy: 0.5)
        XCTAssertTrue(start.target === form)
        XCTAssertEqual(start.keyEquivalent, "\r")
    }

    func testDynamicKindHidesDestinationsWithoutDiscardingDraft() throws {
        let (_, form) = mounted()
        let kind = try control("fwdf-kind", in: form, as: NSPopUpButton.self)
        let dest = try control("fwdf-dest", in: form, as: NSTextField.self)
        dest.stringValue = "keep.internal"
        kind.selectItem(at: 2); kind.sendAction(kind.action, to: kind.target)
        XCTAssertTrue(dest.isHiddenOrHasHiddenAncestor)
        let command = try control("fwdf-cmd", in: form, as: NSTextField.self)
        XCTAssertTrue(command.stringValue.contains("-D"))
        kind.selectItem(at: 0); kind.sendAction(kind.action, to: kind.target)
        XCTAssertFalse(dest.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(dest.stringValue, "keep.internal")
        XCTAssertTrue(command.stringValue.contains("keep.internal"))
    }

    func testCommandDetailsAreOptionalAndErrorsDoNotReserveBlankRows() throws {
        let (_, form) = mounted()
        XCTAssertFalse(descendants(form).contains { $0.accessibilityIdentifier() == "fwdf-cmd" && !$0.isHiddenOrHasHiddenAncestor })
        let details = try control("fwdf-command-toggle", in: form, as: HBtn.self)
        details.performClick(nil)
        let command = try control("fwdf-cmd", in: form, as: NSTextField.self)
        XCTAssertFalse(command.isHiddenOrHasHiddenAncestor)
        details.performClick(nil)
        XCTAssertTrue(command.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(descendants(form).contains { $0.accessibilityIdentifier() == "fwdf-err" && !$0.isHiddenOrHasHiddenAncestor })
        form.reportSaveFailure()
        let error = try control("fwdf-err", in: form, as: NSTextField.self)
        XCTAssertFalse(error.isHidden)
        XCTAssertFalse(error.stringValue.isEmpty)
    }

    func testAutostartUsesSharedSwitchAndPreservesStoredOptIn() throws {
        let (_, form) = mounted()
        let toggle = try control("fwdf-auto", in: form, as: VSwitch.self)
        XCTAssertFalse(toggle.isOn)
        let rule = try XCTUnwrap(hb_obj_new("forward")); defer { hb_obj_free(rule) }
        hb_obj_set_str(rule, "kind", "remote")
        hb_obj_set_bool(rule, "autostart", true)
        form.fill(rule)
        XCTAssertTrue(toggle.isOn)
        XCTAssertTrue(toggle.accessibilityPerformPress())
        XCTAssertFalse(toggle.isOn)
    }
}

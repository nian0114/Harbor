import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class ModalHierarchyTests: XCTestCase {
    private final class Target: NSObject {
        var values: [Int] = []
        @objc func choose(_ sender: ModalSegmentedControl) { values.append(sender.selectedIndex) }
    }
    func testPermissionSegmentsDispatchOnceAndRespectDisabledOrHiddenState() throws {
        _ = NSApplication.shared
        let control = ModalSegmentedControl(["View", "Collaborate"]), target = Target()
        control.target = target; control.action = #selector(Target.choose(_:))
        let buttons = control.subviews.compactMap { $0 as? HBtn }
        XCTAssertEqual(buttons.count, 2)
        buttons[1].performClick(nil)
        XCTAssertEqual(control.selectedIndex, 1); XCTAssertEqual(target.values, [1])
        control.isEnabled = false; buttons[0].performClick(nil)
        XCTAssertEqual(control.selectedIndex, 1); XCTAssertEqual(target.values, [1])
        control.selectedIndex = 0 // A service refresh is display-only.
        XCTAssertEqual(target.values, [1])
        control.isEnabled = true; control.isHidden = true; buttons[1].performClick(nil)
        XCTAssertEqual(control.selectedIndex, 0); XCTAssertEqual(target.values, [1])
    }
    func testAdvancedSectionKeepsTheSameEditorAndDraftWhileChangingNaturalHeight() throws {
        _ = NSApplication.shared
        let window = ModalWindow(contentRect: NSRect(x: 0, y: 0, width: 500, height: 400),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let section = ModalAdvancedSection("Advanced", id: "fixture-advanced")
        let field = NSTextField(string: "retained draft")
        section.addBody(formLabeledGroup("Pattern", input: formField(field)))
        section.translatesAutoresizingMaskIntoConstraints = false; window.contentView!.addSubview(section)
        NSLayoutConstraint.activate([
            section.widthAnchor.constraint(equalToConstant: 450),
            section.leadingAnchor.constraint(equalTo: window.contentView!.leadingAnchor),
            section.topAnchor.constraint(equalTo: window.contentView!.topAnchor),
        ])
        for _ in 0..<4 { window.contentView?.layoutSubtreeIfNeeded() }
        let collapsed = section.frame.height
        XCTAssertTrue(section.body.isHidden)
        section.setExpanded(true)
        for _ in 0..<4 { window.contentView?.layoutSubtreeIfNeeded() }
        XCTAssertGreaterThan(section.frame.height, collapsed+36)
        window.makeFirstResponder(field)
        section.setExpanded(false)
        XCTAssertFalse(field.currentEditor() === window.firstResponder)
        section.setExpanded(true)
        XCTAssertEqual(field.stringValue, "retained draft")
        XCTAssertTrue(field.isDescendant(of: section))
    }
}

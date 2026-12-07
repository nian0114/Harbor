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
    func testRetainedPermissionSegmentsPaintTheCurrentSkinAfterEachThemeSwitch() throws {
        _ = NSApplication.shared
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let control = ModalSegmentedControl(["View", "Collaborate"])
        control.frame = NSRect(x: 0, y: 0, width: 360, height: 38); control.selectedIndex = 1
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            control.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(UICaptureBitmap(width: 360, height: 38)); bitmap.paint(control, in: control.bounds)
            let image = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(bitmap.png)))
            var selected = [Int](repeating: 0, count: image.samplesPerPixel)
            image.getPixel(&selected, atX: 190, y: 19)
            let expected = Theme.card
            for (actual, value) in zip(selected.prefix(3), [expected.r, expected.g, expected.b]) {
                XCTAssertEqual(Double(actual), value*255, accuracy: 2, skin.id)
            }
            XCTAssertEqual(control.selectedIndex, 1)
        }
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

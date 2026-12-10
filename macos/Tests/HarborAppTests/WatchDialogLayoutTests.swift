import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WatchDialogLayoutTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func open() throws -> (NSWindow, TermTab, NSWindow) {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        parent.isReleasedWhenClosed = false; parent.makeKeyAndOrderFront(nil)
        let leaf = TermTab(title: "Watch fixture", view: parent.contentView!)
        WatchDialog.present(leaf: leaf)
        return (parent, leaf, try XCTUnwrap(parent.attachedSheet))
    }
    private func cleanup(_ window: NSWindow) {
        if let child = window.attachedSheet { cleanup(child) }
        if let modal = window.contentView as? HModal { modal.dismiss(false) }
        else if let parent = window.sheetParent { parent.endSheet(window) }
        DialogRegistry.shared.untrack(window); window.orderOut(nil)
        if window.sheetParent == nil { window.close() }
    }
    func testMonitorUsesSharedRightAlignedSwitchesAndFixedActionsInAShortWindow() throws {
        let (parent, leaf, sheet) = try open(); defer { withExtendedLifetime(leaf) {}; cleanup(parent) }
        let modal = try XCTUnwrap(sheet.contentView as? HModal)
        for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
        XCTAssertEqual(sheet.frame.width, 540, accuracy: 0.5)
        XCTAssertLessThanOrEqual(sheet.frame.height, 412.8)
        let switches = descendants(modal).compactMap { $0 as? VSwitch }
        XCTAssertEqual(switches.count, 10)
        XCTAssertTrue(sheet.firstResponder === switches.first)
        for control in switches {
            var ancestor = control.superview
            while let view = ancestor, !(view is ModalAdvancedSection) { ancestor = view.superview }
            let inset: CGFloat = ancestor == nil ? 23 : 36
            XCTAssertEqual(control.convert(control.bounds, to: modal).maxX,
                           modal.bounds.maxX-inset, accuracy: 0.5)
        }
        XCTAssertTrue(switches.allSatisfy { $0.frame.size == NSSize(width: 38, height: 22) })
        XCTAssertEqual(modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }.count, 2)
        XCTAssertEqual(modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }.last?.keyEquivalentModifierMask, .command)
        XCTAssertTrue(modal.bounds.contains(modal.foot.frame))
        let text = try XCTUnwrap(descendants(modal).compactMap { $0 as? NSTextView }.first)
        let advanced = try XCTUnwrap(descendants(modal).compactMap { $0 as? ModalAdvancedSection }.first)
        advanced.setExpanded(true)
        modal.refitToContent(); modal.layoutSubtreeIfNeeded()
        var ancestor = text.superview
        while let view = ancestor, !(view is ModalFieldBox) { ancestor = view.superview }
        let surface = try XCTUnwrap(ancestor as? ModalFieldBox)
        XCTAssertEqual(surface.frame.height, 52, accuracy: 0.5)
        sheet.makeFirstResponder(text)
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: sheet)
        XCTAssertTrue(surface.isInputFocused)
    }
    func testTesterIsASharedChildModalAndClosingItKeepsTheMonitorDraft() throws {
        let (parent, leaf, watch) = try open(); defer { withExtendedLifetime(leaf) {}; cleanup(parent) }
        let rules = try XCTUnwrap(descendants(watch.contentView!).compactMap { $0 as? NSTextView }.first)
        rules.string = "invalid draft ["
        WatchTester.present(leaf: leaf, signals: leaf.watchSignals)
        let child = try XCTUnwrap(watch.attachedSheet)
        let modal = try XCTUnwrap(child.contentView as? HModal)
        for _ in 0..<5 { modal.layoutSubtreeIfNeeded() }
        XCTAssertLessThanOrEqual(child.frame.width, floor(watch.contentView!.bounds.width * 0.92))
        XCTAssertLessThanOrEqual(child.frame.height, floor(watch.contentView!.bounds.height * 0.86))
        XCTAssertEqual(modal.foot.arrangedSubviews.compactMap { $0 as? HBtn }.count, 2)
        modal.cancelOperation(nil)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertNil(watch.attachedSheet)
        XCTAssertTrue(parent.attachedSheet === watch)
        XCTAssertEqual(rules.string, "invalid draft [")
    }
}

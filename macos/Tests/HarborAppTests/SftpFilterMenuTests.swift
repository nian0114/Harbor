import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SftpFilterMenuTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ view: NSView, until: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            view.layoutSubtreeIfNeeded()
        } while !until() && Date() < end
    }
    private func control<T: NSView>(_ id: String, in root: NSView, as type: T.Type) throws -> T {
        try XCTUnwrap(descendants(root).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func withBrowser(_ body: (SftpView, NSWindow, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("notes".utf8).write(to: directory.appendingPathComponent("notes.md"))
        try Data().write(to: directory.appendingPathComponent("other.txt"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let view = SftpView()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { view.closeMenus(); view.teardown(); window.close() }
        for pane in view.panes {
            pane.pick(nil); settle(view) { pane.state == .browse }
            pane.browseTo(directory.path, nav: true); settle(view) { pane.shown.count == 2 }
        }
        try body(view, window, directory)
    }

    func testFilterUsesPrototypeFieldAndHidingEndsNativeEditing() throws {
        try withBrowser { view, window, _ in
            for side in 0...1 {
                let field = try control("sftp-filterfield-\(side)", in: view, as: NSTextField.self)
                let toggle = try control("sftp-filter-\(side)", in: view, as: NSButton.self)
                toggle.performClick(nil); settle(view)
                let box = try XCTUnwrap(field.superview as? ModalFieldBox)
                XCTAssertEqual(box.bounds.height, 36, accuracy: 0.5)
                XCTAssertEqual(box.layer?.cornerRadius, 8)
                XCTAssertEqual(box.layer?.borderWidth, 1)
                XCTAssertEqual(field.font?.pointSize, 13)
                XCTAssertFalse(field.isBordered); XCTAssertFalse(field.drawsBackground)
                XCTAssertEqual(field.focusRingType, .none)
                let pane = view.panes[side].container
                let rect = box.convert(box.bounds, to: pane)
                XCTAssertEqual(rect.minX, 16, accuracy: 0.5)
                XCTAssertEqual(pane.bounds.maxX - rect.maxX, 16, accuracy: 0.5)
                XCTAssertNotNil(field.currentEditor())
                view.panes[side].devFilter("notes"); settle(view)
                XCTAssertEqual(view.panes[side].shown.map(\.name), ["notes.md"])
                toggle.performClick(nil); settle(view)
                XCTAssertNil(field.currentEditor())
                XCTAssertEqual(field.stringValue, "")
                XCTAssertEqual(view.panes[side].shown.count, 2)
                XCTAssertFalse(window.firstResponder === field)
            }
        }
    }

    func testActionsEndFieldEditorRestoreSelectionAndKeepFirstRowClickableAfterResize() throws {
        try withBrowser { view, window, _ in
            for side in 0...1 {
                let pane = view.panes[side]
                let field = try control("sftp-filterfield-\(side)", in: view, as: NSTextField.self)
                let actions = try control("sftp-actions-\(side)", in: view, as: NSButton.self)
                XCTAssertEqual(actions.focusRingType, .none)
                pane.devFilter("notes"); settle(view)
                let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
                editor.setSelectedRange(NSRange(location: 1, length: 3))
                pane.devSelect([0])
                actions.performClick(nil); settle(view)
                XCTAssertNil(field.currentEditor(), "Native editor must not draw above the menu")
                let panel = try control("sftp-menu-\(side)", in: view, as: NSView.self)
                let first = try control("sftp-menuitem-\(side)-0", in: panel, as: NSButton.self)
                func checkHit() {
                    let point = first.convert(NSPoint(x: first.bounds.midX, y: first.bounds.midY), to: view)
                    let hit = view.hitTest(point)
                    XCTAssertTrue(hit === first || hit?.isDescendant(of: first) == true)
                    XCTAssertGreaterThanOrEqual(panel.frame.minX, 8)
                    XCTAssertLessThanOrEqual(panel.frame.maxX, view.bounds.maxX - 8)
                    XCTAssertGreaterThanOrEqual(panel.frame.minY, 8)
                    XCTAssertLessThanOrEqual(panel.frame.maxY, view.bounds.maxY - 8)
                }
                checkHit()
                window.setContentSize(NSSize(width: 800, height: 600)); settle(view); checkHit()
                pane.closeActions(); settle(view)
                XCTAssertEqual(field.stringValue, "notes")
                XCTAssertEqual((field.currentEditor() as? NSTextView)?.selectedRange(), NSRange(location: 1, length: 3))
                window.setContentSize(NSSize(width: 1400, height: 900)); settle(view)
            }
        }
    }

    func testMenuRefreshWorksWithActiveFilterAndDoesNotLoseQuery() throws {
        try withBrowser { view, _, directory in
            let pane = view.panes[1]
            pane.devFilter("notes"); settle(view)
            try Data().write(to: directory.appendingPathComponent("notes-2.md"))
            let actions = try control("sftp-actions-1", in: view, as: NSButton.self)
            actions.performClick(nil); settle(view)
            let refresh = try control("sftp-menuitem-1-5", in: view, as: NSButton.self)
            refresh.performClick(nil); settle(view) { pane.shown.count == 2 }
            XCTAssertFalse(pane.isMenuOpen)
            XCTAssertEqual(Set(pane.shown.map(\.name)), ["notes.md", "notes-2.md"])
            let field = try control("sftp-filterfield-1", in: view, as: NSTextField.self)
            XCTAssertEqual(field.stringValue, "notes")
        }
    }

    func testDisabledDeleteRetainsDangerRoleAndMenuRowsKeepVerticalPadding() throws {
        let oldID=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=oldID;Theme.mode=mode;Theme.reapply() }
        try withBrowser { view, window, directory in
            for side in 0...1 {
                let pane = view.panes[side]
                pane.devSelect([])
                let actions = try control("sftp-actions-\(side)", in: view, as: NSButton.self)
                actions.performClick(nil); settle(view)
                let item = try control("sftp-menuitem-\(side)-3", in: view, as: NSButton.self)
                let label = try XCTUnwrap(item.subviews.compactMap { $0 as? NSTextField }.first)
                XCTAssertFalse(item.isEnabled)
                let refresh=try control("sftp-menuitem-\(side)-5",in:view,as:NSButton.self)
                let close=try control("sftp-menuitem-\(side)-11",in:view,as:NSButton.self)
                let closeLabel=try XCTUnwrap(close.subviews.compactMap { $0 as? NSTextField }.first)
                let event=try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
                for row in [item,refresh,close] { row.mouseEntered(with:event) }
                for skin in AppTheme.all {
                    Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark:.light;Theme.reapply()
                    XCTAssertEqual(label.textColor?.usingColorSpace(.sRGB),skin.color("red-text").color.usingColorSpace(.sRGB))
                    XCTAssertEqual(closeLabel.textColor?.usingColorSpace(.sRGB),skin.color("red-text").color.usingColorSpace(.sRGB))
                    XCTAssertEqual(item.layer?.backgroundColor?.alpha ?? 0,0)
                    XCTAssertEqual(refresh.layer?.backgroundColor,skin.color("hover-bg").color.cgColor)
                    XCTAssertEqual(close.layer?.backgroundColor,skin.color("red-soft").color.cgColor)
                    XCTAssertTrue(pane.isMenuOpen);XCTAssertEqual(pane.state,.browse)
                }
                for row in [item,refresh,close] { row.mouseExited(with:event);XCTAssertEqual(row.layer?.backgroundColor?.alpha ?? 0,0) }
                XCTAssertGreaterThanOrEqual(label.frame.minY, 8)
                XCTAssertGreaterThanOrEqual(item.bounds.maxY - label.frame.maxY, 8)
                item.performClick(nil); settle(view)
                XCTAssertTrue(pane.isMenuOpen)
                XCTAssertNil(view.window?.attachedSheet)
                XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("notes.md").path))
                XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("other.txt").path))
                pane.closeActions()
            }
        }
    }
}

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
                view.panes[side].devFilter("notes")
                settle(view) { view.panes[side].shown.map(\.name) == ["notes.md"] }
                XCTAssertEqual(view.panes[side].shown.map(\.name), ["notes.md"])
                toggle.performClick(nil); settle(view)
                XCTAssertNil(field.currentEditor())
                XCTAssertEqual(field.stringValue, "notes")
                XCTAssertEqual(view.panes[side].shown.map(\.name), ["notes.md"])
                XCTAssertFalse(window.firstResponder === field)
            }
        }
    }

    func testCollapsingFileFilterKeepsQuerySelectionAndOtherPaneIndependent() throws {
        try withBrowser { view, window, directory in
            for side in 0...1 {
                let pane = view.panes[side], other = view.panes[side ^ 1]
                let field = try control("sftp-filterfield-\(side)", in: view, as: NSTextField.self)
                let toggle = try control("sftp-filter-\(side)", in: view, as: NSButton.self)
                let otherField = try control("sftp-filterfield-\(side ^ 1)", in: view, as: NSTextField.self)
                other.devFilter("other"); settle(view) { other.shown.map(\.name) == ["other.txt"] }
                other.devSelect([0])
                pane.devFilter("notes"); settle(view) { pane.shown.map(\.name) == ["notes.md"] }
                pane.devSelect([0])
                let cwd = pane.cwd
                toggle.performClick(nil); settle(view)
                XCTAssertTrue(field.isHiddenOrHasHiddenAncestor)
                XCTAssertNil(field.currentEditor())
                XCTAssertEqual(field.stringValue, "notes")
                XCTAssertEqual(pane.shown.map(\.name), ["notes.md"])
                XCTAssertEqual(pane.selItems().map(\.name), ["notes.md"])
                let added = directory.appendingPathComponent("notes-new.md")
                try Data().write(to: added)
                defer { try? FileManager.default.removeItem(at: added) }
                pane.actRefresh(); settle(view) { pane.shown.count == 2 }
                XCTAssertEqual(Set(pane.shown.map(\.name)), Set(["notes.md", "notes-new.md"]))
                XCTAssertEqual(pane.selItems().map(\.name), ["notes.md"])
                try FileManager.default.removeItem(at: added)
                pane.actRefresh(); settle(view) { pane.shown.map(\.name) == ["notes.md"] }
                toggle.performClick(nil); settle(view)
                XCTAssertFalse(field.isHiddenOrHasHiddenAncestor)
                let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
                XCTAssertTrue(window.firstResponder === editor)
                XCTAssertEqual(editor.string, "notes")
                editor.selectAll(nil); editor.insertText("missing", replacementRange: editor.selectedRange())
                settle(view) { pane.shown.isEmpty }
                XCTAssertEqual(field.stringValue, "missing")
                XCTAssertTrue(pane.shown.isEmpty)
                toggle.performClick(nil); settle(view)
                XCTAssertEqual(field.stringValue, "missing")
                XCTAssertTrue(pane.shown.isEmpty)
                toggle.performClick(nil); settle(view)
                let reopened = try XCTUnwrap(field.currentEditor() as? NSTextView)
                reopened.selectAll(nil); reopened.insertText("", replacementRange: reopened.selectedRange())
                settle(view) { pane.shown.count == 2 }
                XCTAssertEqual(pane.shown.count, 2)
                XCTAssertTrue(pane.selItems().isEmpty)
                XCTAssertEqual(pane.cwd, cwd)
                XCTAssertEqual(otherField.stringValue, "other")
                XCTAssertEqual(other.shown.map(\.name), ["other.txt"])
                XCTAssertEqual(other.selItems().map(\.name), ["other.txt"])
                toggle.performClick(nil); settle(view)
            }
        }
    }

    func testDetachedActionsCannotExecuteOrCloseAReplacementMenu() throws {
        try withBrowser { view, _, _ in
            for side in 0...1 {
                let pane = view.panes[side]
                let actions = try control("sftp-actions-\(side)", in: view, as: NSButton.self)
                actions.performClick(nil); settle(view)
                let stale = try control("sftp-menuitem-\(side)-9", in: view, as: NSButton.self)
                pane.closeActions(restoreFocus: false)
                actions.performClick(nil); settle(view)
                let replacement = try control("sftp-menu-\(side)", in: view, as: NSView.self)
                pane.devSelect([])
                stale.performClick(nil)
                XCTAssertFalse(stale.accessibilityPerformPress())
                XCTAssertEqual(pane.selItems().count, 0)
                XCTAssertTrue(pane.isMenuOpen)
                XCTAssertTrue(replacement.window === view.window)

                let current = try control("sftp-menuitem-\(side)-9", in: replacement, as: NSButton.self)
                XCTAssertTrue(current.accessibilityPerformPress())
                XCTAssertEqual(pane.selItems().count, 2)
                XCTAssertFalse(pane.isMenuOpen)
                actions.performClick(nil); settle(view); pane.devSelect([])
                current.performClick(nil)
                XCTAssertFalse(current.accessibilityPerformPress())
                XCTAssertEqual(pane.selItems().count, 0)
                XCTAssertTrue(pane.isMenuOpen)
                pane.closeActions(restoreFocus: false)
            }
        }
    }

    func testOpeningActionsReplacesTheOtherPaneMenuWithoutResettingPaneState() throws {
        try withBrowser { view, _, _ in
            for pane in view.panes { pane.devFilter("notes"); pane.devSelect([0]) }
            settle(view)
            let first = try control("sftp-actions-0", in: view, as: NSButton.self)
            let second = try control("sftp-actions-1", in: view, as: NSButton.self)
            first.performClick(nil); settle(view)
            let oldPanel = try control("sftp-menu-0", in: view, as: NSView.self)
            second.performClick(nil); settle(view)
            XCTAssertFalse(view.panes[0].isMenuOpen)
            XCTAssertTrue(view.panes[1].isMenuOpen)
            XCTAssertNil(oldPanel.window)
            XCTAssertEqual(view.subviews.compactMap { $0 as? VMenuSurface }.count, 1)
            for side in 0...1 {
                XCTAssertEqual(try control("sftp-filterfield-\(side)", in: view, as: NSTextField.self).stringValue, "notes")
                XCTAssertEqual(view.panes[side].selItems().map(\.name), ["notes.md"])
            }
        }
    }

    func testGenericAndSftpMenusReplaceEachOtherWithoutClosingNotifications() throws {
        try withBrowser { view, window, _ in
            let center = NotifyCenter(system: NoopSystemNotifier())
            center.post(kind: "info", title: "Fixture", body: "Retained notification", targetID: nil)
            let notifications = NotifyPanel(center: center)
            WindowOverlay.attach(notifications, to: view, order: .notification)
            defer { VMenu.close() }
            for side in 0...1 {
                let actions = try control("sftp-actions-\(side)", in: view, as: NSButton.self)
                actions.performClick(nil); settle(view)
                VMenu.show(anchor: actions, entries: [VMenuEntry("Fixture")]); settle(view)
                XCTAssertFalse(view.panes[side].isMenuOpen)
                XCTAssertTrue(VMenu.isOpen(in: window))
                XCTAssertEqual(view.subviews.compactMap { $0 as? VMenuSurface }.count, 1)
                let old = try XCTUnwrap(descendants(view).compactMap { $0 as? VMenuItem }.first)
                actions.performClick(nil); settle(view)
                XCTAssertFalse(VMenu.isOpen(in: window))
                XCTAssertTrue(view.panes[side].isMenuOpen)
                XCTAssertEqual(view.subviews.compactMap { $0 as? VMenuSurface }.count, 1)
                XCTAssertFalse(old.accessibilityPerformPress())
                XCTAssertTrue(view.panes[side].isMenuOpen)
                XCTAssertTrue(notifications.window === window)
                XCTAssertEqual(center.items.count, 1)
                XCTAssertTrue(center.items[0].unread)
                view.panes[side].closeActions(restoreFocus: false)
            }
        }
    }

    func testDisabledActionRejectsAccessibilityAndDirectActionDispatch() throws {
        try withBrowser { view, _, directory in
            for side in 0...1 {
                let pane = view.panes[side]
                pane.devSelect([])
                try control("sftp-actions-\(side)", in: view, as: NSButton.self).performClick(nil)
                settle(view)
                // Disabled copy is harmless even if dispatched; no delete or file edit.
                let copy = try control("sftp-menuitem-\(side)-1", in: view, as: NSButton.self)
                XCTAssertFalse(copy.isEnabled)
                XCTAssertFalse(copy.accessibilityPerformPress())
                NSApp.sendAction(try XCTUnwrap(copy.action), to: copy.target, from: copy)
                XCTAssertTrue(pane.isMenuOpen)
                XCTAssertEqual(pane.selItems().count, 0)
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted(), ["notes.md", "other.txt"])
                pane.closeActions(restoreFocus: false)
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
        try withBrowser { view, window, directory in
            let pane = view.panes[1]
            pane.devFilter("notes"); settle(view)
            try Data().write(to: directory.appendingPathComponent("notes-2.md"))
            let actions = try control("sftp-actions-1", in: view, as: NSButton.self)
            actions.performClick(nil); settle(view)
            let refresh = try control("sftp-menuitem-1-5", in: view, as: NSButton.self)
            // The wrapping label is decoration: an actual press on its text
            // must reach the same native button as a press on row padding.
            window.alphaValue = 0; window.orderBack(nil)
            let label = try XCTUnwrap(refresh.subviews.compactMap { $0 as? NSTextField }.first)
            let point = label.convert(NSPoint(x: label.bounds.midX, y: label.bounds.midY), to: view)
            let hit = view.hitTest(point)
            XCTAssertTrue(hit === refresh || hit?.isDescendant(of: refresh) == true)
            let location = view.convert(point, to: nil)
            func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 1,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
            }
            NSApp.postEvent(try mouse(.leftMouseUp), atStart: true)
            window.sendEvent(try mouse(.leftMouseDown))
            while let pending = NSApp.nextEvent(matching: .leftMouseUp, until: Date(), inMode: .default, dequeue: true) { window.sendEvent(pending) }
            settle(view) { pane.shown.count == 2 }
            XCTAssertFalse(pane.isMenuOpen)
            XCTAssertEqual(Set(pane.shown.map(\.name)), ["notes.md", "notes-2.md"])
            let field = try control("sftp-filterfield-1", in: view, as: NSTextField.self)
            XCTAssertEqual(field.stringValue, "notes")
        }
    }

    func testActionsUseBorderBoxInsetsAndSkinAwareSurfaceAndSeparators() throws {
        let oldID = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = mode; Theme.reapply() }
        try withBrowser { view, window, _ in
            for side in 0...1 {
                let pane = view.panes[side]
                try control("sftp-actions-\(side)", in: view, as: NSButton.self).performClick(nil)
                settle(view)
                let panel = try control("sftp-menu-\(side)", in: view, as: NSView.self)
                let rows = descendants(panel).filter {
                    ($0.accessibilityIdentifier() ?? "").hasPrefix("sftp-menuitem-\(side)-")
                }
                XCTAssertEqual(rows.count, 10)
                let first = try XCTUnwrap(rows.first), last = try XCTUnwrap(rows.last)
                let stack = try XCTUnwrap(first.superview)
                for row in rows {
                    let rect = panel.convert(row.bounds, from: row)
                    XCTAssertEqual(rect.minX, 7)
                    XCTAssertEqual(panel.bounds.maxX - rect.maxX, 7)
                }
                XCTAssertEqual(stack.convert(first.bounds, from: first).minY, 7)
                XCTAssertEqual(stack.bounds.maxY - stack.convert(last.bounds, from: last).maxY, 7)
                let lines = descendants(panel).filter { $0.bounds.height == 1 && $0.layer?.backgroundColor == Theme.line.color.cgColor }
                XCTAssertEqual(lines.count, 2)
                for line in lines {
                    let rect = panel.convert(line.bounds, from: line)
                    XCTAssertEqual(rect.minX, 15)
                    XCTAssertEqual(panel.bounds.maxX - rect.maxX, 15)
                    let wrap = try XCTUnwrap(line.superview)
                    XCTAssertEqual(wrap.bounds.height, 11)
                    XCTAssertEqual(line.frame.minY, 5)
                }
                for skin in AppTheme.all {
                    Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
                    XCTAssertEqual(panel.layer?.borderWidth, 1)
                    XCTAssertEqual(panel.layer?.borderColor, skin.color("overlay-border").color.cgColor)
                    XCTAssertEqual(panel.layer?.backgroundColor, skin.color("card").color.cgColor)
                    XCTAssertEqual(panel.layer?.cornerRadius, 10)
                    XCTAssertEqual(panel.shadow?.shadowColor as? NSColor, Theme.c("shadow-pop-color").color)
                    XCTAssertEqual(panel.shadow?.shadowBlurRadius, skin.isDark ? 30 : 25)
                    XCTAssertEqual(panel.shadow?.shadowOffset, NSSize(width: 0, height: skin.isDark ? -22 : -18))
                    XCTAssertEqual(panel.layer?.sublayers?.filter { $0.name == "harbor-pop-contact" }.count, 1)
                    for line in lines { XCTAssertEqual(line.layer?.backgroundColor, skin.color("line").color.cgColor) }
                    XCTAssertTrue(pane.isMenuOpen); XCTAssertEqual(pane.shown.count, 2)
                }
                window.setContentSize(NSSize(width: 800, height: 600)); settle(view)
                XCTAssertEqual(panel.layer?.shadowPath?.boundingBox, panel.bounds)
                pane.closeActions(restoreFocus: false)
                window.setContentSize(NSSize(width: 1400, height: 900)); settle(view)
            }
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
                XCTAssertEqual(label.font?.fontName, "ArialMT")
                XCTAssertEqual(label.font?.pointSize, 13)
                XCTAssertEqual(item.bounds.height, 34)
                let textRect = label.alignmentRect(forFrame: label.frame)
                XCTAssertEqual(textRect.height, 18, accuracy: 0.01)
                XCTAssertEqual(textRect.minY, 8, accuracy: 0.01)
                XCTAssertEqual(item.bounds.maxY - textRect.maxY, 8, accuracy: 0.01)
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

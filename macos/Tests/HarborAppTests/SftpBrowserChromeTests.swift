import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpBrowserChromeTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    private func settle(_ view: NSView, until: () -> Bool = { true }) {
        let end = Date(timeIntervalSinceNow: 4)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            for _ in 0..<4 { view.layoutSubtreeIfNeeded() }
        } while !until() && Date() < end
    }
    private func mount(_ view: NSView, width: CGFloat = 1400, height: CGFloat = 700) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = window.contentView!.bounds; view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(view); settle(view)
        return window
    }
    func testDividerCannotBeCoveredByEitherPaneAndWindowCanShrink() throws {
        let view = SftpView(); let window = mount(view); defer { window.close() }
        let divider = try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == "sftp-divider" })
        for width: CGFloat in [1400, 640, 900] {
            window.setContentSize(NSSize(width: width, height: 480)); settle(view)
            XCTAssertEqual(view.bounds.width, width)
            let line = divider.convert(divider.bounds, to: view)
            let left = view.panes[0].container.convert(view.panes[0].container.bounds, to: view)
            let right = view.panes[1].container.convert(view.panes[1].container.bounds, to: view)
            XCTAssertEqual(line.width, 1); XCTAssertEqual(left.maxX, line.minX); XCTAssertEqual(right.minX, line.maxX)
        }
    }

    func testBrowserHeaderKeepsTenPointActionGapAndReachableFilterAtNarrowWidths() throws {
        let view = SftpView(), window = mount(view)
        defer { view.teardown(); window.close() }
        let pane = view.panes[0]; pane.pick(nil)
        settle(view) { pane.state == .browse }
        XCTAssertEqual(pane.state, .browse)
        let head = try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == "sftp-browse-head-0" })
        let filter = try XCTUnwrap(descendants(head).first { $0.accessibilityIdentifier() == "sftp-filter-0" } as? NSButton)
        let actions = try XCTUnwrap(descendants(head).first { $0.accessibilityIdentifier() == "sftp-actions-0" } as? NSButton)
        let cwd = pane.cwd
        for width: CGFloat in [1400, 640, 900] {
            window.setContentSize(NSSize(width: width, height: 480)); settle(view)
            for open in [true, false] {
                filter.performClick(nil); settle(view)
                let f = head.convert(filter.bounds, from: filter), a = head.convert(actions.bounds, from: actions)
                XCTAssertEqual(a.minX - f.maxX, 10, accuracy: 0.01)
                XCTAssertEqual(a.maxX, head.bounds.maxX, accuracy: 0.01)
                XCTAssertEqual(f.midY, head.bounds.midY, accuracy: 0.01)
                XCTAssertEqual(a.midY, head.bounds.midY, accuracy: 0.01)
                XCTAssertGreaterThanOrEqual(f.minX, 0)
                XCTAssertTrue(head.hitTest(head.convert(NSPoint(x: f.midX, y: f.midY), to: head.superview)) === filter)
                XCTAssertTrue(head.hitTest(head.convert(NSPoint(x: a.midX, y: a.midY), to: head.superview)) === actions)
                let field = try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == "sftp-filterfield-0" })
                XCTAssertEqual(field.isHiddenOrHasHiddenAncestor, !open)
                XCTAssertEqual(pane.cwd, cwd)
                if open {
                    let r = view.convert(field.bounds, from: field), h = view.convert(head.bounds, from: head)
                    XCTAssertLessThanOrEqual(r.maxY, h.minY, "Filter must remain below the action header")
                }
            }
        }
    }

    func testHostPickerUsesCompactSingleLineTargets() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        for (key, value) in ["name": "chrome fixture", "address": "fixture.invalid", "proto": "ssh", "user": "tester"] { hb_obj_set_str(object, key, value) }
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let id = String(cString: hb_obj_id(object)); defer { _ = hb_vault_delete(Vault.shared.vault, id) }
        let view = SftpView(); let window = mount(view); defer { window.close() }
        let row = try XCTUnwrap(descendants(view).compactMap { $0 as? SftpHostRow }.first { $0.identifier?.rawValue == id })
        XCTAssertEqual(row.name.font?.pointSize, 12.5)
        XCTAssertEqual(row.subtitle.font?.pointSize, 11)
        XCTAssertEqual(row.subtitle.stringValue, "ssh · tester@fixture.invalid:22")
        XCTAssertEqual(row.frame.height, 30, accuracy: 0.5)
        XCTAssertTrue(descendants(row).contains { $0.frame.size == NSSize(width: 18, height: 18) })
        let title = row.name.alignmentRect(forFrame: row.name.frame)
        let sub = row.subtitle.alignmentRect(forFrame: row.subtitle.frame)
        XCTAssertEqual(title.minY+row.name.firstBaselineOffsetFromTop,
                       sub.minY+row.subtitle.firstBaselineOffsetFromTop, accuracy: 0.5)

    }

    func testSelectedFileNameUsesExplicitColorAndDeselectRestoresBodyInheritance() throws {
        let old=Theme.appThemeID,mode=Theme.mode,reduced=ViewEntrance.devReduceMotion
        defer { Theme.clearInheritedTextPresentation();Theme.appThemeID=old;Theme.mode=mode;ViewEntrance.devReduceMotion=reduced;Theme.reapply() }
        Theme.appThemeID="harbor-light";Theme.mode = .light;ViewEntrance.devReduceMotion=false;Theme.reapply()
        let dir=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        for name in ["one.txt","two.txt"] { try Data().write(to:dir.appendingPathComponent(name)) }
        let view=SftpView(),window=mount(view);window.orderFrontRegardless()
        defer { view.teardown();window.close() }
        let pane=view.panes[0];pane.pick(nil);settle(view) { pane.state == .browse }
        pane.browseTo(dir.path,nav:true);settle(view) { pane.shown.count == 2 }
        pane.table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
        let selected=try XCTUnwrap(pane.table.view(atColumn:0,row:0,makeIfNecessary:true) as? SftpFileCell)
        let other=try XCTUnwrap(pane.table.view(atColumn:0,row:1,makeIfNecessary:true) as? SftpFileCell)
        let motion=InheritedTextMotion(in:view,initial:Theme.text)
        Theme.appThemeID="midnight-slate";Theme.mode = .dark;motion.change(to:Theme.text,animated:true);Theme.reapply()
        XCTAssertEqual(selected.l.textColor,Theme.text.color)
        XCTAssertNotEqual(other.l.textColor,Theme.text.color)
        pane.table.deselectAll(nil)
        XCTAssertEqual(selected.l.textColor,other.l.textColor)
        XCTAssertEqual(selected.l.stringValue,"one.txt");XCTAssertEqual(pane.shown.count,2)
    }

    func testLongBreadcrumbsScrollWithoutImposingAWindowMinimumOrResettingManualScroll() {
        let stack = NSStackView(); stack.orientation = .horizontal; stack.spacing = 6
        for i in 0..<8 {
            let chip = CrumbChip("directory-\(i)"); chip.identifier = .init("/\(i)")
            chip.translatesAutoresizingMaskIntoConstraints = false
            chip.widthAnchor.constraint(equalToConstant: 100).isActive = true
            chip.heightAnchor.constraint(equalToConstant: 23).isActive = true; stack.addArrangedSubview(chip)
        }
        let scroll = SftpCrumbScroll(stack: stack)
        let window = mount(scroll, width: 200, height: 23); defer { window.close() }
        XCTAssertEqual(scroll.bounds.width, 200)
        XCTAssertGreaterThan(scroll.contentView.bounds.minX, 0)
        scroll.contentView.scroll(to: .zero); scroll.reflectScrolledClipView(scroll.contentView)
        scroll.needsLayout = true; settle(scroll)
        XCTAssertEqual(scroll.contentView.bounds.minX, 0)
        XCTAssertEqual(NavGlyph("‹").intrinsicContentSize, NSSize(width: 19, height: 23))
    }

    func testActualFilesPreserveHiddenAndMultiselectionAndExposePermissionColumn() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in [".hidden", "notes.md", "other.txt"] { try Data(name.utf8).write(to: dir.appendingPathComponent(name)) }
        let view = SftpView(); let window = mount(view, width: 640); defer { view.teardown(); window.close() }
        let pane = view.panes[0]; pane.pick(nil); settle(view) { pane.state == .browse }
        pane.browseTo(dir.path, nav: true); settle(view) { pane.shown.count == 3 }
        XCTAssertEqual(pane.shown.count, 3); XCTAssertTrue(pane.devState.contains("hidden=true"))
        XCTAssertTrue(pane.table.allowsMultipleSelection)
        pane.table.selectRowIndexes(IndexSet([0, 2]), byExtendingSelection: false)
        XCTAssertEqual(pane.table.numberOfSelectedRows, 2)
        pane.actRefresh(); settle(view) { pane.table.numberOfSelectedRows == 2 }
        XCTAssertEqual(pane.table.numberOfSelectedRows, 2)
        XCTAssertEqual(pane.table.tableColumns.map { $0.identifier.rawValue }, ["name", "mtime", "size", "kind", "mode"])
        XCTAssertTrue(pane.table.enclosingScrollView?.hasHorizontalScroller == true)
        let scroll = try XCTUnwrap(pane.table.enclosingScrollView)
        XCTAssertGreaterThan(pane.table.frame.width, scroll.contentView.bounds.width)
        let permission = pane.table.rect(ofColumn: 4)
        scroll.contentView.scroll(to: NSPoint(x: pane.table.frame.width - scroll.contentView.bounds.width, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertGreaterThan(scroll.contentView.bounds.minX, 0)
        XCTAssertLessThanOrEqual(permission.maxX, scroll.contentView.bounds.maxX + 1)
        XCTAssertGreaterThanOrEqual(permission.minX, scroll.contentView.bounds.minX)
        let header = try XCTUnwrap(pane.table.headerView)
        XCTAssertEqual(header.convert(header.headerRect(ofColumn: 4), to: scroll).minX,
                       pane.table.convert(permission, to: scroll).minX, accuracy: 1)
        XCTAssertEqual(window.contentView?.frame.width, 640)
        window.setContentSize(NSSize(width: 1400, height: 700)); settle(view)
        XCTAssertEqual(pane.table.frame.width, scroll.contentView.bounds.width, accuracy: 1)
        pane.actHidden(); settle(view) { pane.shown.count == 2 }; XCTAssertEqual(pane.shown.count, 2)
        pane.actHidden(); settle(view) { pane.shown.count == 3 }; XCTAssertEqual(pane.shown.count, 3)
    }
}

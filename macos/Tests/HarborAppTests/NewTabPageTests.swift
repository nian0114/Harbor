import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class NewTabPageTests: XCTestCase {
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func settle(_ view:NSView) { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03)); view.layoutSubtreeIfNeeded() }
    func testQueryKeepsThePageOpaqueAndRetainsItsEditorAndSelection() throws {
        let saved = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = false
        defer { ViewEntrance.devReduceMotion = saved }
        let page = NewTabPage(store:HostStore(vault:nil))
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = page
        defer { window.close() }
        window.orderFrontRegardless(); settle(page); window.makeFirstResponder(page.search)
        let editor = try XCTUnwrap(page.search.currentEditor() as? NSTextView)
        editor.insertText("fixture",replacementRange:NSRange(location:0,length:0))
        editor.setSelectedRange(NSRange(location:2,length:3))
        page.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:page.search))
        XCTAssertNil(page.layer?.animation(forKey:"harbor-newtab-entry"))
        XCTAssertEqual(page.layer?.opacity,1)
        XCTAssertTrue(page.search.currentEditor() === editor)
        XCTAssertEqual(editor.selectedRange(),NSRange(location:2,length:3))
        XCTAssertEqual(page.search.stringValue,"fixture")
        page.layer?.removeAnimation(forKey:"harbor-newtab-entry"); page.reload()
        XCTAssertNil(page.layer?.animation(forKey:"harbor-newtab-entry"))
        page.clearSearch()
        XCTAssertEqual(page.search.stringValue,"")
        XCTAssertTrue(page.search.currentEditor() === editor)
        XCTAssertNil(page.layer?.animation(forKey:"harbor-newtab-entry"))
        XCTAssertEqual(page.layer?.opacity,1)
        ViewEntrance.devReduceMotion = true
        page.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification,object:page.search))
        XCTAssertNil(page.layer?.animation(forKey:"harbor-newtab-entry"))
    }
    func testEmptyReturnRefreshesTheFirstLegalRecentTargetBeforeConnecting() throws {
        var ids: [String] = []
        defer { ids.forEach { _ = hb_vault_delete(Vault.shared.vault, $0) } }
        func host(_ name: String, proto: String, last: Int64) throws -> String {
            let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
            hb_obj_set_str(object,"name",name); hb_obj_set_str(object,"proto",proto)
            hb_obj_set_int(object,"last_connected",last)
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
            let id = String(cString:hb_obj_id(object)); ids.append(id); return id
        }
        let first = try host("Recent Local",proto:"local",last:4_000_000_002_000)
        let next = try host("Next Local",proto:"local",last:4_000_000_001_000)
        let invalid = try host("Unsupported serial",proto:"serial",last:4_000_000_003_000)
        let page = NewTabPage()
        XCTAssertEqual(page.visibleHosts.first?.id,first)
        XCTAssertFalse(page.visibleHosts.contains { $0.id == invalid })
        var opened: [HostConnectIntent] = []; page.onConnect = { opened.append($0) }
        // Leave the visible page stale, as when another window removes a host.
        XCTAssertEqual(hb_vault_delete(Vault.shared.vault,first),HB_OK)
        page.search.stringValue = " \t "
        XCTAssertTrue(page.control(page.search,textView:NSTextView(),doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(opened,[.saved(next)])
        XCTAssertEqual(page.visibleHosts.first?.id,next)
    }
    func testQuickResultShowsOnlyTheEndpointAndKeepsTheConnectionIntent() throws {
        let page = NewTabPage(store: HostStore(vault: nil))
        var opened: [HostConnectIntent] = []
        page.onConnect = { opened.append($0) }
        for (query, endpoint) in [("new-host.example:2222", "new-host.example:2222"),
                                  ("ssh demo@new-host.example:2222", "demo@new-host.example:2222")] {
            page.search.stringValue = query
            page.reload()
            let row = try XCTUnwrap(descendants(page).first {
                $0.accessibilityIdentifier() == "new-tab-quick-connect"
            } as? NSButton)
            XCTAssertEqual(row.accessibilityLabel(), "new-host.example · SSH " + endpoint)
            XCTAssertEqual(row.accessibilityHelp(), L("输入凭据连接"))
            XCTAssertTrue(opened.isEmpty)
            row.performClick(nil)
            XCTAssertEqual(opened, [.quick(endpoint)])
            opened.removeAll()
        }
    }
    func testEmptyLibraryReturnDoesNotInventAQuickConnection() {
        let page = NewTabPage(store:HostStore(vault:nil))
        XCTAssertTrue(page.visibleHosts.isEmpty)
        var opened: [HostConnectIntent] = []; page.onConnect = { opened.append($0) }
        XCTAssertTrue(page.control(page.search,textView:NSTextView(),doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertTrue(opened.isEmpty)
    }
    func testRealSearchUpdatesWithoutReturnAndRejectsADeletedRow() throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        for (key,value) in ["name":"New Tab fixture","address":"fixture.invalid","proto":"ssh","user":"tester","group":"newtab-group"] { hb_obj_set_str(object,key,value) }
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,object),HB_OK)
        let id = String(cString:hb_obj_id(object)); defer { _ = hb_vault_delete(Vault.shared.vault,id) }
        let page = NewTabPage()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = page; defer { window.close() }
        settle(page); window.makeFirstResponder(page.search)
        let editor = try XCTUnwrap(page.search.currentEditor() as? NSTextView)
        editor.insertText("newtab-group",replacementRange:NSRange(location:0,length:0)); settle(page)
        XCTAssertEqual(page.visibleHosts.map(\.id),[id])
        let row = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "new-tab-recent-"+id } as? NSButton)
        XCTAssertEqual(row.frame.height,62); XCTAssertFalse(row.isFlipped)
        var opened = false; page.onConnect = { _ in opened = true }
        XCTAssertEqual(hb_vault_delete(Vault.shared.vault,id),HB_OK)
        row.performClick(nil); XCTAssertFalse(opened)
        page.clearSearch(); XCTAssertEqual(page.search.stringValue,"")
        XCTAssertTrue(window.firstResponder is NSTextView)
    }
    func testEmptyTabIdentityCanBeReusedWithoutListingTheEmptyPageAsASession() {
        let empty = NewTab()
        XCTAssertTrue(SessionListItem.collect([empty]).isEmpty)
        let terminal = WsTab(leaf:TermTab.local(rows:24,cols:80))
        terminal.adoptEmptyTabIdentity(empty.id)
        XCTAssertEqual(terminal.id,empty.id)
        XCTAssertEqual(SessionListItem.collect([terminal]).map(\.id),[empty.id])
    }
    func testNoMatchClearAndFourQuickActionsRemainReachableAtNarrowWidth() throws {
        let page = NewTabPage()
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:420),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = page; defer { window.close() }
        page.search.stringValue = "no matching new tab fixture"; page.reload(); settle(page)
        XCTAssertNotNil(descendants(page).first { $0.accessibilityIdentifier() == "new-tab-empty" })
        let clear = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "new-tab-clear" } as? NSButton)
        let empty = try XCTUnwrap(clear.superview)
        empty.layoutSubtreeIfNeeded()
        XCTAssertEqual(clear.frame.size,try XCTUnwrap(clear as? HBtn).paddedContentSize)
        XCTAssertGreaterThanOrEqual(empty.bounds.height-clear.frame.maxY,34)
        let scroll = try XCTUnwrap(empty.enclosingScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThanOrEqual(document.bounds.height,empty.frame.maxY+48)
        scroll.contentView.scroll(to:NSPoint(x:0,y:max(0,document.bounds.height-scroll.contentSize.height)))
        XCTAssertTrue(clear.convert(clear.bounds,to:document).intersects(scroll.contentView.bounds))
        clear.performClick(nil); XCTAssertEqual(page.search.stringValue,"")
        var calls: [String] = []
        page.onLocal = { calls.append("local") }
        page.onWorkspace = { calls.append("workspace") }
        page.onCollaboration = { calls.append("collaboration") }
        page.onNewHost = { calls.append("host") }
        for id in ["new-tab-local","new-tab-workspace","new-tab-collaboration","new-tab-host"] {
            let button = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == id } as? NSButton)
            XCTAssertGreaterThan(button.bounds.width,100); button.performClick(nil)
        }
        XCTAssertEqual(calls,["local","workspace","collaboration","host"])
    }
}

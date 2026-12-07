import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class TabContextTests: XCTestCase {
    func testCustomTitleSurvivesAutomaticTitlesAndWorkspaceSync() {
        let leaf = TermTab(title:"Shell",view:NSView()), tab = WsTab(leaf:TermTab(title:"Original",view:NSView()))
        XCTAssertTrue(leaf.rename("  My shell  "))
        leaf.title = "OSC title"
        XCTAssertEqual(leaf.title,"My shell")
        XCTAssertFalse(leaf.rename("  ")); XCTAssertFalse(leaf.rename("My shell"))
        XCTAssertTrue(tab.rename(String(repeating:String(UnicodeScalar(0x754c)!),count:45)))
        tab.ws.focusedLeaf?.title = "Server title"; tab.syncFromWorkspace()
        XCTAssertEqual(tab.title,String(repeating:String(UnicodeScalar(0x754c)!),count:40))
        XCTAssertEqual(tab.ws.focusedLeaf?.title,"Server title")
    }
    func testContextDoesNotSelectAndRejectsStaleTarget() {
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:600,height:52))
        let first = TermTab(title:"First",view:NSView()), second = TermTab(title:"Second",view:NSView())
        strip.tabs = [first,second]; strip.selected = 0
        var closed: [Int] = []; strip.onClose = { closed.append($0) }
        let menu = strip.contextEntries(for:second)
        XCTAssertEqual(menu.filter { !$0.sep }.count,2); XCTAssertEqual(strip.selected,0)
        XCTAssertTrue(menu.last?.validate?() == true)
        menu.last?.fire?(); XCTAssertEqual(closed,[1]); XCTAssertEqual(strip.selected,0)
        strip.tabs = [first]
        XCTAssertFalse(menu.last?.validate?() ?? true)
        menu.last?.fire?(); XCTAssertEqual(closed,[1])
        first.closable = false; XCTAssertTrue(strip.contextEntries(for:first).isEmpty)
    }
    func testRenameRetainsDraftAcrossRefreshAndEscapeCancels() throws {
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:600,height:52))
        let first = TermTab(title:"First",view:NSView()), second = TermTab(title:"Second",view:NSView())
        strip.tabs = [first,second]; strip.selected = 0; strip.displayMode = .always
        let window = NSWindow(contentRect:strip.bounds,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = strip
        defer { window.close() }
        strip.layoutSubtreeIfNeeded()
        strip.beginRename(second); strip.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap(descendants(strip).compactMap { $0 as? TabCell }.first { $0.renameField != nil })
        let field = try XCTUnwrap(cell.renameField); field.stringValue = "Draft"
        second.title = "Updated automatically"; strip.reloadMetadata(); strip.layoutSubtreeIfNeeded()
        XCTAssertTrue(cell.renameField === field); XCTAssertEqual(field.stringValue,"Draft")
        XCTAssertEqual(field.frame.size,NSSize(width:136,height:22)); XCTAssertEqual(strip.selected,0)
        XCTAssertGreaterThan(cell.frame.width,136)
        XCTAssertTrue(cell.control(field,textView:NSTextView(),doCommandBy:#selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(second.title,"Updated automatically")
        strip.beginRename(second); cell.renameField?.stringValue = "Saved"; cell.finishRename(commit:true)
        XCTAssertEqual(second.title,"Saved"); XCTAssertNil(strip.renamingID)
        strip.beginRename(second); cell.renameField?.stringValue = "Cancelled at window level"
        XCTAssertTrue(strip.cancelRename()); XCTAssertEqual(second.title,"Saved")
        XCTAssertFalse(strip.cancelRename())
        strip.beginRename(second); strip.tabs = [first]
        XCTAssertNil(strip.renamingID); XCTAssertEqual(second.title,"Saved")
    }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
}

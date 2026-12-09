import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TabWindowControllerTests:AppControllerTestCase {
    private func fixture(_ body:(MainWindow,MainWindow)throws->Void) rethrows {
        let a = MainWindow(startServices:false), b = MainWindow(startServices:false)
        a.isReleasedWhenClosed = false; b.isReleasedWhenClosed = false
        defer { a.cancelDocking(); b.cancelDocking(); a.close(); b.close() }
        try body(a,b)
    }
    func testActualWindowHandoffAndReturnKeepTheLiveTerminalAndOutput() throws {
        try fixture { source,target in
            source.newLocalTab()
            let tab = try XCTUnwrap(source.tabs.last as? WsTab), leaf = try XCTUnwrap(tab.ws.focusedLeaf)
            let session = try XCTUnwrap(leaf.session), terminal = try XCTUnwrap(leaf.term), vt = try XCTUnwrap(session.vt)
            _ = tab.rename("Moved live terminal"); leaf.watchOn = true
            let output = "window-handoff-output"
            output.withCString { hb_vt_feed(vt,$0,output.utf8.count) }
            XCTAssertTrue(source.moveTab(tab,to:target,at:0))
            XCTAssertEqual(source.tabs.count,2); XCTAssertTrue(source.tabs[source.selTab] === source.vaultTab)
            XCTAssertTrue(target.tabs[target.selTab] === tab); XCTAssertTrue(tab.view.superview === target.content)
            XCTAssertTrue(terminal.window === target); XCTAssertTrue(session.alive)
            XCTAssertTrue(target.moveTab(tab,to:source,at:source.tabs.count))
            XCTAssertTrue(source.tabs[source.selTab] === tab); XCTAssertTrue(terminal.window === source)
            XCTAssertTrue(leaf.session === session); XCTAssertTrue(leaf.term === terminal); XCTAssertEqual(session.vt,vt)
            XCTAssertEqual(tab.title,"Moved live terminal"); XCTAssertTrue(leaf.watchOn)
            let text = hb_vt_get_text(vt,0,0,Int32(terminal.rows()-1),Int32(terminal.cols()-1),false)
            defer { free(text) }
            XCTAssertTrue(text.map { String(cString:$0).contains(output) } ?? false)
        }
    }
    func testMovedNewTabCreatesItsSessionInTheReceivingWindow() throws {
        try fixture { source,target in
            source.newTabPage()
            let tab = try XCTUnwrap(source.tabs.last as? NewTab)
            XCTAssertTrue(source.moveTab(tab,to:target,at:2))
            tab.page.onLocal?()
            XCTAssertEqual(source.tabs.count,2)
            XCTAssertEqual(target.tabs.count,3); XCTAssertTrue(target.tabs[target.selTab] is WsTab)
            XCTAssertFalse(target.tabs.contains { $0 === tab })
        }
    }
    func testBackgroundWorkspaceMoveRetainsSourceSelectionAndRebindsEveryLeaf() throws {
        final class Leaf:TermTab {
            weak var owner:MainWindow?
            override func startSession() {}
            override func didMove(to window:MainWindow) { owner = window }
        }
        try fixture { source,target in
            let first = Leaf(title:"First",view:NSView()), second = Leaf(title:"Second",view:NSView())
            source.openWorkspace(leaves:[first,second])
            let tab = try XCTUnwrap(source.tabs.last as? WsTab), model = tab.ws.model
            tab.ws.focus(try XCTUnwrap(tab.ws.leafById(second.wsLeafId)),grab:false)
            source.select(0); source.strip.layoutSubtreeIfNeeded()
            let responder = source.firstResponder
            XCTAssertTrue(source.moveTab(tab,to:target,at:2))
            XCTAssertEqual(source.selTab,0); XCTAssertTrue(source.firstResponder === responder)
            XCTAssertTrue(tab.ws.model === model); XCTAssertTrue(tab.ws.focusedLeaf === second)
            XCTAssertTrue(first.owner === target); XCTAssertTrue(second.owner === target)
            XCTAssertTrue(tab.view.window === target)
        }
    }
    func testPinnedAndSameWindowHandoffsDoNotChangeEitherWindow() {
        fixture { source,target in
            source.newTabPage()
            let original = source.tabs.map(\.id), receiving = target.tabs.map(\.id)
            XCTAssertFalse(source.moveTab(source.vaultTab,to:target,at:2))
            XCTAssertFalse(source.moveTab(source.sftpTab,to:target,at:2))
            XCTAssertFalse(source.moveTab(source.tabs.last!,to:source,at:2))
            XCTAssertEqual(source.tabs.map(\.id),original); XCTAssertEqual(target.tabs.map(\.id),receiving)
        }
    }
}

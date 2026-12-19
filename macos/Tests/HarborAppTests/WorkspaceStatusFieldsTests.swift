import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceStatusFieldsTests:XCTestCase {
    private final class LiveLeaf:TermTab {
        var ended=false
        override var wsDead:Bool { ended }
    }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func control<T:NSView>(_ id:String,in view:NSView,as type:T.Type) throws -> T {
        try XCTUnwrap(all(view).first { $0.accessibilityIdentifier() == id } as? T)
    }
    private func mount(_ tab:WsTab) -> NSWindow {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:848),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=tab.view;tab.ws.layoutNow();return window
    }

    func testWorkspaceUsesDedicatedFieldsAndThirtyThreePointStatusHeight() throws {
        let tab=WsTab(leaves:[TermTab.local(rows:24,cols:80),TermTab.local(rows:24,cols:80)])
        let window=mount(tab);defer { window.close() }
        let status=try control("terminal-status",in:tab.view,as:NSView.self)
        XCTAssertEqual(status.frame.height,33)
        for field in ["state","term","encoding","watch","share"] {
            XCTAssertTrue(try control("terminal-status-"+field,in:status,as:NSTextField.self).isHiddenOrHasHiddenAncestor,field)
        }
        let summary=try control("terminal-status-scrollback",in:status,as:NSTextField.self)
        XCTAssertEqual(summary.stringValue,String(format:L("%d 分屏 · ⌘D / ⌘⇧D 分屏 · ⌘⇧B 广播"),2))
        let broadcast=try control("workspace-broadcast",in:status,as:NSButton.self)
        XCTAssertFalse(broadcast.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual((broadcast as? WorkspaceStatusButton)?.titleText,L("键盘广播：关"))
        XCTAssertEqual((broadcast.superview as? NSStackView)?.spacing,10)
        let separator=try control("workspace-status-separator",in:status,as:NSView.self)
        XCTAssertEqual(separator.frame.size,NSSize(width:1,height:14))
        XCTAssertFalse(separator.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(window.isVisible)
    }

    func testSplitActionsUpdateTotalAndDemotionRestoresSingleTerminalMetadata() throws {
        let first=TermTab.local(rows:24,cols:80),second=TermTab.local(rows:24,cols:80),tab=WsTab(leaves:[first,second])
        let window=mount(tab);defer { window.close() }
        let right=try control("workspace-split-right",in:tab.view,as:NSButton.self)
        right.performClick(nil);tab.ws.layoutNow()
        let picker=try XCTUnwrap(tab.ws.focusedLeaf as? WorkspacePickerTab)
        let summary=try control("terminal-status-scrollback",in:tab.view,as:NSTextField.self)
        XCTAssertEqual(summary.stringValue,String(format:L("%d 分屏 · ⌘D / ⌘⇧D 分屏 · ⌘⇧B 广播"),3))
        XCTAssertTrue(tab.ws.closeLeaf(picker.wsLeafId))
        XCTAssertTrue(tab.ws.closeLeaf(second.wsLeafId));tab.ws.layoutNow()
        XCTAssertEqual(try control("terminal-status",in:tab.view,as:NSView.self).frame.height,27)
        XCTAssertTrue(try control("terminal-status-watch",in:tab.view,as:NSTextField.self).isHiddenOrHasHiddenAncestor)
        for field in ["state","term","encoding"] {
            XCTAssertFalse(try control("terminal-status-"+field,in:tab.view,as:NSTextField.self).isHiddenOrHasHiddenAncestor,field)
        }
        XCTAssertTrue(try control("workspace-broadcast",in:tab.view,as:NSButton.self).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try control("workspace-status-separator",in:tab.view,as:NSView.self).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(right.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(summary.stringValue.contains("10,000"))
        XCTAssertTrue(tab.ws.focusedLeaf === first);XCTAssertNil(first.session)
        XCTAssertFalse(window.isVisible)
    }

    func testLiveDenominatorCountsUnconnectedNonEndedPanesWithoutAuthorizingThem() throws {
        let ready=LiveLeaf(title:"Ready",view:NSView()),pending=LiveLeaf(title:"Pending",view:NSView())
        let ended=LiveLeaf(title:"Ended",view:NSView());ended.ended=true
        let picker=WorkspacePickerTab(),tab=WsTab(leaves:[ready,pending,ended,picker])
        let window=mount(tab);defer { window.close() }
        XCTAssertEqual(tab.ws.broadcastLivePaneCount,2)
        pending.ended=true;pending.onChange?()
        XCTAssertEqual(tab.ws.broadcastLivePaneCount,1)
        ended.ended=false;ended.onChange?()
        XCTAssertEqual(tab.ws.broadcastLivePaneCount,2)
        XCTAssertFalse(tab.ws.broadcast);XCTAssertTrue(tab.ws.broadcastTargets.isEmpty)
        XCTAssertTrue(tab.allSessions.isEmpty,"A display count must never instantiate or authorize a session")
        XCTAssertFalse(window.isVisible)
    }
}

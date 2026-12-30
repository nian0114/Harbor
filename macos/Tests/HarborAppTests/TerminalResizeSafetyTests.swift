import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TerminalResizeSafetyTests: XCTestCase {
    private func settle() {
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.08))
    }
    private func frame(_ term:TerminalView, rows:Int = 24, cols:Int = 80) -> NSRect {
        let cell = term.cellSizePx()
        return NSRect(x:0,y:0,width:term.padX*2+(CGFloat(cols)+0.1)*cell.width,
                      height:term.padY*2+(CGFloat(rows)+0.1)*cell.height)
    }
    func testUnmeasuredLayoutDoesNotResizeTheSessionOrBreakPromptHistory() throws {
        let term = TerminalView(), session = Session(shell:"/bin/cat",rows:24,cols:80,scrollback:100)
        let vt = try XCTUnwrap(session.vt)
        term.session = session
        term.onSizeChange = { hb_session_resize(session.sess,Int32($0),Int32($1)) }
        defer { term.onSizeChange = nil; term.session = nil; session.free_() }
        term.frame = frame(term); settle()
        for size in [NSSize.zero, NSSize(width:term.padX*2,height:400), NSSize(width:800,height:term.padY*2)] {
            term.setFrameSize(size); settle()
            var rows:Int32 = 0, cols:Int32 = 0
            hb_vt_size(vt,&rows,&cols)
            XCTAssertEqual(rows,24,"An unmeasured layout must not reach the backend")
            XCTAssertEqual(cols,80,"An unmeasured layout must not reach the backend")
        }
        term.setFrameSize(.zero); settle()
        let prompt = "nian@NianMacBook ~ %"
        prompt.withCString { hb_vt_feed(vt,$0,prompt.utf8.count) }
        term.frame = frame(term); settle()
        let text = try XCTUnwrap(hb_vt_get_text(vt,0,0,0,79,false)); defer { free(text) }
        XCTAssertTrue(String(cString:text).hasPrefix(prompt),"Restoring width cannot repair prompt bytes wrapped at one column")
        XCTAssertEqual(hb_vt_scrollback_count(vt),0)
    }
    func testClosingLeftPaneExpandsSurvivingSessionWithoutSettingsRefresh() throws {
        let left = TermTab.local(rows:24,cols:80), right = TermTab.local(rows:24,cols:80)
        let workspace = Workspace(seed:left)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:700),
                              styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.contentView = workspace.view
        defer { workspace.killAll(); window.close() }
        XCTAssertTrue(workspace.insertPane(right,beside:left.wsLeafId,zone:.right))
        workspace.layoutNow(); settle()
        let term = try XCTUnwrap(right.term)
        let splitCols = term.cols()
        let session = Session(shell:"/bin/cat",rows:Int32(term.rows()),cols:Int32(splitCols),scrollback:100)
        term.session = session
        defer { term.session = nil; session.free_() }
        let vt = try XCTUnwrap(session.vt)
        settle()
        XCTAssertTrue(workspace.closeLeaf(left.wsLeafId))
        settle()
        XCTAssertGreaterThan(term.cols(),splitCols)
        var rows:Int32 = 0, cols:Int32 = 0
        hb_vt_size(vt,&rows,&cols)
        XCTAssertEqual(Int(cols),term.cols())
        XCTAssertEqual(Int(rows),term.rows())
    }
    func testWorkspaceRebuildNeverPublishesUnmeasuredGeometry() throws {
        for zone:WsModel.Dock in [.right,.bottom] {
            let a = TermTab.local(rows:24,cols:80), b = TermTab.local(rows:24,cols:80)
            let workspace = Workspace(seed:a)
            let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false; window.contentView = workspace.view
            defer { a.term?.onSizeChange = nil; b.term?.onSizeChange = nil; workspace.killAll(); window.close() }
            for leaf in [a,b] {
                let term = try XCTUnwrap(leaf.term)
                term.onSizeChange = { rows,cols in
                    XCTAssertGreaterThan(rows,1,"A normal-sized workspace must never send a collapsed layout to the PTY")
                    XCTAssertGreaterThan(cols,1,"A normal-sized workspace must never send a collapsed layout to the PTY")
                }
            }
            workspace.layoutNow(); settle()
            XCTAssertTrue(workspace.insertPane(b,beside:a.wsLeafId,zone:zone)); workspace.layoutNow(); settle()
            workspace.model.root.frac = 0.18; workspace.layoutNow(); settle()
            workspace.model.root.frac = 0.82; workspace.layoutNow(); settle()
            workspace.balancePanes(); settle()
            let moved = try XCTUnwrap(workspace.takePane(b.wsLeafId)); workspace.layoutNow(); settle()
            XCTAssertTrue(workspace.insertPane(moved,beside:a.wsLeafId,zone:zone)); workspace.layoutNow(); settle()
            XCTAssertNil(a.session); XCTAssertNil(b.session)
        }
    }
    func testOnlyTheSettledGridIsPublishedButARealOneCellViewportStillWorks() {
        let term = TerminalView()
        var sizes:[[Int]] = []
        term.onSizeChange = { sizes.append([$0,$1]) }
        term.frame = frame(term); settle(); sizes.removeAll()
        term.frame = frame(term,rows:1,cols:1)
        term.frame = frame(term,rows:30,cols:100)
        settle()
        XCTAssertEqual(sizes,[[30,100]],"A transient but valid one-cell frame must also be coalesced")
        sizes.removeAll()
        term.frame = frame(term,rows:1,cols:1); settle()
        XCTAssertEqual(sizes,[[1,1]],"A stable one-cell viewport remains a supported size")
    }
    func testStartupUsesMeasuredOrLastValidGridAndNeverTheRenderingPlaceholder() {
        let term = TerminalView()
        XCTAssertEqual(term.rows(),1); XCTAssertEqual(term.cols(),1)
        XCTAssertEqual(term.sessionGrid().rows,24); XCTAssertEqual(term.sessionGrid().cols,80)
        term.frame = frame(term,rows:30,cols:100); settle()
        term.frame = .zero; settle()
        XCTAssertEqual(term.sessionGrid().rows,30); XCTAssertEqual(term.sessionGrid().cols,100)
        term.frame = frame(term,rows:1,cols:1)
        XCTAssertEqual(term.sessionGrid().rows,1); XCTAssertEqual(term.sessionGrid().cols,1)
    }
    func testQueuedFitUsesTheCurrentObserverAndResynchronizesAnUnchangedGrid() {
        let term = TerminalView()
        var old:[[Int]] = [], current:[[Int]] = []
        term.onSizeChange = { old.append([$0,$1]) }
        term.frame = frame(term)
        term.onSizeChange = nil
        settle()
        XCTAssertTrue(old.isEmpty)
        term.onSizeChange = { current.append([$0,$1]) }
        settle()
        XCTAssertEqual(current,[[24,80]])
        term.frame = frame(term,cols:100)
        term.onSizeChange = { old.append([$0,$1]) }
        settle()
        XCTAssertEqual(current,[[24,80]])
        XCTAssertEqual(old,[[24,100]])
    }
    func testReplacingASessionResynchronizesTheGridWithoutAnotherFrameChange() throws {
        let term = TerminalView()
        let first = Session(shell:"/bin/cat",rows:24,cols:80,scrollback:10)
        let second = Session(shell:"/bin/cat",rows:24,cols:80,scrollback:10)
        defer { term.onSizeChange = nil; term.session = nil; first.free_(); second.free_() }
        term.onSizeChange = { [weak term] rows,cols in
            if let session = term?.session { hb_session_resize(session.sess,Int32(rows),Int32(cols)) }
        }
        term.session = first; term.frame = frame(term,rows:30,cols:100); settle()
        term.session = second; settle()
        var rows:Int32 = 0, cols:Int32 = 0
        hb_vt_size(try XCTUnwrap(second.vt),&rows,&cols)
        XCTAssertEqual(rows,30); XCTAssertEqual(cols,100)
    }
}

import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabDragSourceTests:XCTestCase {
    private final class AnimationWindow:NSWindow {
        override var isVisible:Bool { true }
        override var backingScaleFactor:CGFloat { 1 }
    }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func cell(_ strip:TabStrip,_ tab:TermTab) throws -> TabCell {
        try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier()=="tab-"+tab.id.uuidString })
    }
    func testSourceOpacityIsImmediateAndSurvivesMetadataHoverSelectionAndCompactLayout() throws {
        let oldTheme=Theme.appThemeID,oldMode=Theme.mode
        defer { Theme.appThemeID=oldTheme;Theme.mode=oldMode;Theme.reapply() }
        let strip=TabStrip(frame:NSRect(x:0,y:0,width:900,height:52)),source=TermTab(title:"Source",view:NSView()),peer=TermTab(title:"Peer",view:NSView())
        strip.tabs=[source,peer];strip.selected=0;strip.layoutSubtreeIfNeeded()
        let a=try cell(strip,source),b=try cell(strip,peer),frame=a.frame
        let fade=CABasicAnimation(keyPath:"opacity");fade.fromValue=0;fade.toValue=1;fade.duration=60;a.layer?.add(fade,forKey:"opacity")
        strip.setTerminalDragSource(source.id)
        XCTAssertEqual(a.alphaValue,0.45);XCTAssertEqual(b.alphaValue,1);XCTAssertNil(a.layer?.animation(forKey:"opacity"))
        XCTAssertEqual(a.layer?.opacity ?? -1,0.45,accuracy:0.000001)
        XCTAssertEqual(a.frame,frame);XCTAssertEqual(strip.tabs.map(\.id),[source.id,peer.id])
        for skin in ["harbor-light","nordic-mist","warm-sand","midnight-slate","graphite-pro","forest-night"] {
            Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark : .light;Theme.reapply()
            XCTAssertEqual(a.alphaValue,0.45);XCTAssertEqual(a.layer?.opacity ?? -1,0.45,accuracy:0.000001)
        }
        strip.selected=1;strip.reloadMetadata();strip.layoutSubtreeIfNeeded()
        let event=NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0)!
        a.mouseEntered(with:event);strip.layoutSubtreeIfNeeded();XCTAssertEqual(a.alphaValue,0.45)
        a.mouseExited(with:event);strip.displayMode = .always;strip.frame.size.width=500;strip.layoutSubtreeIfNeeded()
        XCTAssertEqual(a.alphaValue,0.45);XCTAssertTrue(try cell(strip,source) === a);XCTAssertEqual(b.alphaValue,1)
        strip.cancelDragTracking();XCTAssertNil(strip.terminalDragSource);XCTAssertEqual(a.alphaValue,1)
    }
    func testChangingSourceCancelAndRemovingTheSourceRestoreEveryCell() throws {
        let strip=TabStrip(frame:NSRect(x:0,y:0,width:900,height:52)),source=TermTab(title:"Source",view:NSView()),peer=TermTab(title:"Peer",view:NSView())
        strip.tabs=[source,peer];strip.layoutSubtreeIfNeeded();let a=try cell(strip,source),b=try cell(strip,peer)
        strip.setTerminalDragSource(source.id);strip.setTerminalDragSource(peer.id)
        XCTAssertEqual(a.alphaValue,1);XCTAssertEqual(b.alphaValue,0.45)
        strip.setTerminalDragSource(UUID());XCTAssertNil(strip.terminalDragSource);XCTAssertEqual(b.alphaValue,1)
        strip.setTerminalDragSource(source.id);strip.tabs=[peer];strip.layoutSubtreeIfNeeded()
        XCTAssertNil(strip.terminalDragSource);XCTAssertEqual(a.alphaValue,1);XCTAssertEqual(b.alphaValue,1)
        strip.tabs=[source,peer];strip.layoutSubtreeIfNeeded();strip.setTerminalDragSource(peer.id);strip.cancelDragTracking()
        XCTAssertTrue(all(strip).compactMap { $0 as? TabCell }.allSatisfy { $0.alphaValue==1 })
    }
    func testHidingOrDetachingTheStripClearsTheSourceBeforeItCanBeShownAgain() throws {
        let root=NSView(frame:NSRect(x:0,y:0,width:900,height:200)),strip=TabStrip(frame:NSRect(x:0,y:0,width:900,height:52)),source=TermTab(title:"Source",view:NSView())
        root.addSubview(strip);strip.tabs=[source];strip.layoutSubtreeIfNeeded();let a=try cell(strip,source)
        strip.setTerminalDragSource(source.id);strip.isHidden=true
        XCTAssertNil(strip.terminalDragSource);XCTAssertEqual(a.alphaValue,1)
        strip.isHidden=false;strip.setTerminalDragSource(source.id);strip.removeFromSuperview()
        XCTAssertNil(strip.terminalDragSource);XCTAssertEqual(a.alphaValue,1)
        root.addSubview(strip);strip.layoutSubtreeIfNeeded();XCTAssertEqual(a.alphaValue,1)
    }
    func testEntranceAndReorderAnimationsCannotOverwriteTheDragOpacity() throws {
        let strip=TabStrip(frame:NSRect(x:0,y:0,width:900,height:52)),source=TermTab(title:"Source",view:NSView()),peer=TermTab(title:"Peer",view:NSView())
        let window=AnimationWindow(contentRect:strip.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=strip;defer { strip.cancelDragTracking();window.close() }
        strip.tabs=[source,peer];strip.setTerminalDragSource(source.id);strip.layoutSubtreeIfNeeded()
        let a=try cell(strip,source)
        XCTAssertEqual(a.alphaValue,0.45)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.34));XCTAssertEqual(a.alphaValue,0.45)
        strip.tabs=[peer,source];strip.selected=1;strip.layoutSubtreeIfNeeded()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.28))
        XCTAssertTrue(try cell(strip,source) === a);XCTAssertEqual(a.alphaValue,0.45)
        XCTAssertEqual(strip.tabs.map(\.id),[peer.id,source.id]);strip.cancelDragTracking();XCTAssertEqual(a.alphaValue,1)
    }
    private final class IdleLeaf:TermTab { override func startSession() {} }
    func testOnlyASingleSessionWithAWorkspacePeerIsEligibleForMergePresentation() {
        let leaf=TermTab.local(rows:24,cols:80),source=WsTab(leaf:leaf),peer=WsTab(leaf:IdleLeaf(title:"Peer",view:NSView())),pinned=TermTab(title:"Pinned",view:NSView())
        pinned.closable=false;defer { source.kill();peer.kill() }
        XCTAssertFalse(MainWindow.terminalTabDragIsEligible(source.id,tabs:[pinned,source,peer]))
        leaf.startSession();XCTAssertTrue(leaf.session?.alive == true)
        XCTAssertTrue(MainWindow.terminalTabDragIsEligible(source.id,tabs:[pinned,source,peer]))
        XCTAssertFalse(MainWindow.terminalTabDragIsEligible(source.id,tabs:[pinned,source]))
        XCTAssertFalse(MainWindow.terminalTabDragIsEligible(pinned.id,tabs:[pinned,source,peer]))
        XCTAssertTrue(source.ws.splitFocused(horizontal:true))
        XCTAssertFalse(MainWindow.terminalTabDragIsEligible(source.id,tabs:[source,peer]))
    }
}

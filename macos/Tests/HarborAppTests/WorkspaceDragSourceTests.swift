import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceDragSourceTests:XCTestCase {
    func testSourceBorderWinsWhileExcludedOpacityKeepsItsCSSSpecificity() {
        let theme=TermTheme.for("harbor"),accent=Theme.RGBA(0x3b8bff)
        for membership in [WorkspacePaneAppearance.Membership.none,.target,.excluded] {
            let style=WorkspacePaneAppearance.resolve(theme:theme,accent:accent,focused:true,membership:membership,single:false,dragging:true)
            XCTAssertEqual(style.border,accent)
            XCTAssertEqual(style.opacity,membership == .excluded ? 0.88 : 0.42)
            XCTAssertEqual(style.inset.a,membership == .target ? 0.18 : 0)
            XCTAssertEqual(style.header,membership == .target ? theme.cursor : theme.title)
        }
    }
    func testSingleTerminalNeverAcquiresWorkspaceDragPresentation() {
        let style=WorkspacePaneAppearance.resolve(theme:TermTheme.for("harbor"),accent:.init(0x3b8bff),focused:true,membership:.none,single:true,dragging:true)
        XCTAssertEqual(style.border.a,0);XCTAssertEqual(style.opacity,1)
    }
    private final class IdleLeaf:TermTab { override func startSession() {} }
    private func event(_ type:NSEvent.EventType,_ x:CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with:type,location:CGPoint(x:x,y:20),modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1)!
    }
    func testHeaderBeginsOnceAtEightAndCancelsWithoutADesktopCursor() {
        let header=WorkspacePaneHeader(frame:NSRect(x:0,y:0,width:300,height:32))
        var begins=0,moves=0,ends=0,cancels=0,selects=0
        header.onSelect={selects+=1};header.onDragBegin={begins+=1}
        header.onDrag={_,ended in if ended { ends+=1 } else { moves+=1 }}
        header.onDragCancelled={cancels+=1}
        header.mouseDown(with:event(.leftMouseDown,0))
        header.mouseDragged(with:event(.leftMouseDragged,7));XCTAssertEqual(begins,0)
        header.mouseDragged(with:event(.leftMouseDragged,8));header.mouseDragged(with:event(.leftMouseDragged,10))
        XCTAssertEqual(begins,1);XCTAssertEqual(moves,2)
        header.cancelDragTracking();XCTAssertEqual(cancels,1)
        header.mouseUp(with:event(.leftMouseUp,10));XCTAssertEqual(ends,0)
        header.mouseDown(with:event(.leftMouseDown,20));header.mouseDragged(with:event(.leftMouseDragged,28));header.mouseUp(with:event(.leftMouseUp,28))
        XCTAssertEqual(begins,2);XCTAssertEqual(ends,1);XCTAssertEqual(cancels,1);XCTAssertEqual(selects,2)
        XCTAssertFalse(header.mouseDownCanMoveWindow);XCTAssertNil(header.window)
    }
    func testSourceOutlineAndThemeChangesRestoreTheOriginalVisualRoles() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        let pane=WorkspacePaneView(frame:NSRect(x:0,y:0,width:300,height:200)),theme=TermTheme.for("harbor")
        pane.layer?.borderWidth=1.5;pane.layer?.cornerRadius=8
        pane.configureAppearance(theme:theme,focused:false,membership:.none,single:false)
        pane.setDragSource(true);pane.layoutSubtreeIfNeeded()
        let dash=try XCTUnwrap(pane.layer?.sublayers?.first { $0.name=="workspace-drag-source" } as? CAShapeLayer)
        XCTAssertFalse(dash.isHidden);XCTAssertEqual(dash.lineWidth,1.5)
        XCTAssertEqual(dash.lineDashPattern,[4.5,4.5]);XCTAssertEqual(dash.path?.boundingBoxOfPath,NSRect(x:0.75,y:0.75,width:298.5,height:198.5))
        XCTAssertEqual(pane.alphaValue,0.42);XCTAssertEqual(pane.layer?.borderColor?.alpha,0)
        for skin in ["harbor-light","nordic-mist","warm-sand","midnight-slate","graphite-pro","forest-night"] {
            Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark : .light;Theme.reapply()
            XCTAssertEqual(dash.strokeColor,Theme.blue.color.cgColor)
        }
        pane.configureAppearance(theme:theme,focused:true,membership:.excluded,single:false)
        XCTAssertEqual(pane.alphaValue,0.88);XCTAssertFalse(dash.isHidden)
        pane.setDragSource(false)
        XCTAssertTrue(dash.isHidden);XCTAssertEqual(pane.alphaValue,0.88);XCTAssertEqual(pane.layer?.borderColor,theme.border.color.cgColor)
        pane.configureAppearance(theme:theme,focused:false,membership:.none,single:false)
        XCTAssertEqual(pane.alphaValue,1)
    }
    func testFeedbackHandoffHideAndDetachNeverLeaveTheSourceDimmed() throws {
        let a=IdleLeaf(title:"left",view:NSView()),b=IdleLeaf(title:"right",view:NSView()),ws=Workspace(seed:a),feedback=WorkspacePaneDragFeedback()
        ws.view.frame=NSRect(x:0,y:0,width:1000,height:700)
        let window=NSWindow(contentRect:ws.view.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=ws.view
        defer { feedback.clear();ws.killAll();window.close() }
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right));ws.layoutNow()
        let first=try XCTUnwrap(a.view.superview as? WorkspacePaneView),second=try XCTUnwrap(b.view.superview as? WorkspacePaneView),head=try XCTUnwrap(second.subviews.first as? WorkspacePaneHeader)
        feedback.begin(source:first);XCTAssertEqual(first.alphaValue,0.42)
        feedback.begin(source:second);XCTAssertEqual(first.alphaValue,1);XCTAssertEqual(second.alphaValue,0.42)
        // This test injects standalone feedback on a hidden component window;
        // production identity/window gating has its own MainWindow regression.
        head.permitsPointerTracking=nil
        head.onDragBegin={feedback.begin(source:second)};head.onDragCancelled={feedback.clear()}
        head.mouseDown(with:event(.leftMouseDown,0));head.mouseDragged(with:event(.leftMouseDragged,8))
        head.isHidden=true
        XCTAssertFalse(feedback.isActive);XCTAssertEqual(second.alphaValue,1)
        head.isHidden=false;head.mouseDown(with:event(.leftMouseDown,0));head.mouseDragged(with:event(.leftMouseDragged,8))
        XCTAssertTrue(feedback.isActive);head.removeFromSuperview()
        XCTAssertFalse(feedback.isActive);XCTAssertEqual(second.alphaValue,1)
        XCTAssertNil(a.session);XCTAssertNil(b.session);XCTAssertFalse(ws.broadcast);XCTAssertFalse(window.isVisible)
    }
    func testPaneHideAndRemovalCancelTheGestureAndAllowAFreshDrag() throws {
        let pane=WorkspacePaneView(frame:NSRect(x:0,y:0,width:300,height:200)),head=WorkspacePaneHeader(frame:NSRect(x:0,y:0,width:300,height:32)),host=NSView()
        let feedback=WorkspacePaneDragFeedback()
        defer { feedback.clear();head.onDragBegin=nil;head.onDragCancelled=nil;head.onDrag=nil }
        pane.configureAppearance(theme:TermTheme.for("harbor"),focused:true,membership:.none,single:false)
        host.addSubview(pane);pane.addSubview(head)
        var drops=0
        head.onDragBegin={feedback.begin(source:pane)};head.onDragCancelled={feedback.clear()}
        head.onDrag={_,ended in if ended { drops+=1;feedback.clear() }}
        for action in 0..<3 {
            head.mouseDown(with:event(.leftMouseDown,0));head.mouseDragged(with:event(.leftMouseDragged,8))
            XCTAssertTrue(feedback.isActive)
            if action==0 { pane.isHidden=true }
            else if action==1 { pane.removeFromSuperview() }
            else { feedback.clear() }
            XCTAssertFalse(feedback.isActive);XCTAssertEqual(pane.alphaValue,1)
            head.mouseDragged(with:event(.leftMouseDragged,30));head.mouseUp(with:event(.leftMouseUp,30))
            XCTAssertEqual(drops,0)
            pane.isHidden=false
            if pane.superview == nil { host.addSubview(pane) }
        }
        head.mouseDown(with:event(.leftMouseDown,0));head.mouseDragged(with:event(.leftMouseDragged,8));head.mouseUp(with:event(.leftMouseUp,8))
        XCTAssertEqual(drops,1);XCTAssertFalse(feedback.isActive);XCTAssertEqual(pane.alphaValue,1)
    }
    func testCancellationDuringActivationDoesNotDispatchAStaleMoveOrDrop() {
        let head=WorkspacePaneHeader(frame:NSRect(x:0,y:0,width:300,height:32))
        var moves=0,cancels=0
        head.onDragBegin={head.cancelDragTracking()};head.onDragCancelled={cancels+=1}
        head.onDrag={_,_ in moves+=1}
        head.mouseDown(with:event(.leftMouseDown,0));head.mouseDragged(with:event(.leftMouseDragged,8));head.mouseUp(with:event(.leftMouseUp,20))
        XCTAssertEqual(moves,0);XCTAssertEqual(cancels,1)
        head.onDragBegin=nil;head.onDragCancelled=nil;head.onDrag=nil
    }
}

import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceDragGhostTests:XCTestCase {
    private final class OneXWindow:NSWindow { override var backingScaleFactor:CGFloat { 1 } }
    private final class RetinaWindow:NSWindow { override var backingScaleFactor:CGFloat { 2 } }
    private final class FlippedRoot:NSView { override var isFlipped:Bool { true } }
    private final class StripeRoot:NSView {
        override func draw(_ dirtyRect:NSRect) {
            NSColor.black.setFill();bounds.fill()
            NSColor.white.setFill();NSRect(x:bounds.midX,y:0,width:bounds.width/2,height:bounds.height).fill()
        }
    }
    func testPointerAnchoringAndDynamicHintsPreserveCSSInsetsWithoutAnimation() throws {
        let root=NSView(frame:NSRect(x:0,y:0,width:1400,height:900)),ghost=WorkspaceDragGhost(frame:.zero)
        let window=OneXWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root;defer { ghost.removeFromSuperview();window.close() }
        ghost.setContent(title:"prod",hint:.move);ghost.present(in:root,at:NSPoint(x:300,y:600))
        let before=ghost.frame
        XCTAssertEqual(before.minX,312);XCTAssertEqual(before.maxY,616)
        XCTAssertEqual(ghost.icon.frame.width,13);XCTAssertEqual(ghost.icon.frame.minX,14)
        XCTAssertEqual(ghost.titleLabel.frame.minX-ghost.icon.frame.maxX,9)
        XCTAssertEqual(ghost.titleLabel.frame.minX,36)
        XCTAssertEqual(ghost.titleLabel.frame.minY-ghost.hintLabel.frame.maxY,1)
        XCTAssertEqual(ghost.frame.width-ghost.titleLabel.frame.maxX,14,accuracy:1e-6)
        XCTAssertEqual(ghost.surface.bounds.height-ghost.titleLabel.frame.maxY,9)
        ghost.setContent(title:"prod",hint:.dock(.left))
        XCTAssertLessThan(ghost.frame.width,before.width);XCTAssertEqual(ghost.frame.minX,312);XCTAssertEqual(ghost.frame.maxY,616)
        XCTAssertEqual(ghost.hintLabel.stringValue,L("停靠到左侧"))
        XCTAssertNil(ghost.hitTest(.zero));XCTAssertFalse(ghost.acceptsFirstResponder)
        XCTAssertTrue(ghost.layer?.animationKeys()?.isEmpty ?? true);XCTAssertEqual(ghost.layer?.zPosition,210)
        let flipped=FlippedRoot(frame:root.bounds)
        ghost.present(in:flipped,at:NSPoint(x:300,y:300))
        XCTAssertEqual(ghost.frame.minX,312);XCTAssertEqual(ghost.frame.minY,284)
        XCTAssertFalse(window.isVisible)
    }
    func testRetainedGhostTracksSixSkinsAndBothBackingBorderWidths() throws {
        let old=Theme.appThemeID,mode=Theme.mode;defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        let ghost=WorkspaceDragGhost(frame:.zero)
        ghost.setContent(title:"prod",hint:.dock(.center))
        for skin in ["harbor-light","nordic-mist","warm-sand","midnight-slate","graphite-pro","forest-night"] {
            Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark : .light;Theme.reapply()
            XCTAssertEqual(ghost.surface.layer?.borderColor,Theme.blue.color.cgColor)
            XCTAssertEqual(ghost.titleLabel.textColor,Theme.c("text").color)
            XCTAssertEqual(ghost.hintLabel.textColor,Theme.c("accent-text").color)
            let tint=try XCTUnwrap(ghost.surface.layer?.sublayers?.first { $0.backgroundColor?.alpha == 0.94 })
            XCTAssertEqual(tint.backgroundColor,Theme.card.withAlpha(0.94).color.cgColor)
            XCTAssertEqual(ghost.surface.layer?.cornerRadius,10)
            XCTAssertEqual(ghost.shadow?.shadowColor as? NSColor,Theme.c("shadow-pop-color").color)
            XCTAssertEqual(ghost.shadow?.shadowBlurRadius,Theme.isDark ? 30 : 25)
        }
        XCTAssertEqual(WorkspaceDragGhost.borderWidth(scale:1),1);XCTAssertEqual(WorkspaceDragGhost.borderWidth(scale:2),1.5)
    }
    func testBackdropNeverRecapturesTheGhostAndIsReleasedOnCancellation() throws {
        let root=StripeRoot(frame:NSRect(x:0,y:0,width:800,height:400)),pane=WorkspacePaneView(frame:NSRect(x:0,y:0,width:100,height:100)),feedback=WorkspacePaneDragFeedback()
        pane.configureAppearance(theme:TermTheme.for("harbor"),focused:true,membership:.none,single:false)
        feedback.begin(source:pane);let ghost=feedback.ghost
        ghost.setContent(title:"prod",hint:.dock(.center));ghost.present(in:root,at:NSPoint(x:340,y:200))
        let first=try XCTUnwrap(ghost.backdropImage),bytes=try XCTUnwrap(first.dataProvider?.data)
        ghost.present(in:root,at:NSPoint(x:340,y:200))
        let again=try XCTUnwrap(ghost.backdropImage)
        XCTAssertEqual(bytes as Data,try XCTUnwrap(again.dataProvider?.data) as Data)
        XCTAssertNil(ghost.hitTest(NSPoint(x:10,y:10)))
        feedback.clear();XCTAssertNil(ghost.superview);XCTAssertNil(ghost.backdropImage);XCTAssertFalse(feedback.isActive)
    }
    func testGaussianBackdropUsesEightLogicalPixelsAtOneAndTwoTimesScale() throws {
        func profile(_ scale:Int) throws -> [Int] {
            let context=try XCTUnwrap(CGContext(data:nil,width:512*scale,height:96*scale,bitsPerComponent:8,bytesPerRow:512*scale*4,space:CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(NSColor.black.cgColor);context.fill(CGRect(x:0,y:0,width:512*scale,height:96*scale))
            context.setFillColor(NSColor.white.cgColor);context.fill(CGRect(x:256*scale,y:0,width:256*scale,height:96*scale))
            let image=try XCTUnwrap(context.makeImage()),blur=try XCTUnwrap(WorkspaceDragGhost.blurredBackdrop(image,scale:CGFloat(scale),crop:CGRect(x:224*scale,y:16*scale,width:64*scale,height:64*scale)))
            // Read the explicitly RGBA8/sRGB output. colorAt() creates a
            // calibrated NSColor and would transform these samples a second time.
            let data=try XCTUnwrap(blur.dataProvider?.data) as Data
            return [24,32,40].map { x in Int(data[32*scale*blur.bytesPerRow+x*scale*4]) }
        }
        let one=try profile(1),two=try profile(2)
        XCTAssertTrue((25...65).contains(one[0]),"\(one)");XCTAssertTrue((115...140).contains(one[1]),"\(one)")
        XCTAssertTrue((195...235).contains(one[2]),"\(one)")
        for (a,b) in zip(one,two) { XCTAssertLessThanOrEqual(abs(a-b),5) }
    }
    func testSourceTitlesUseTheActualHostShellAndEmptyPaneRoles() {
        let local=TermTab(title:"ignored tab title",view:NSView()),picker=WorkspacePickerTab()
        XCTAssertEqual(local.wsDragTitle,local.wsBarTitle)
        XCTAssertEqual(picker.wsDragTitle,L("空白分屏"))
        let ssh=SSHTab(hostId:nil,quickTarget:nil,window:nil,title:"Production DB")
        XCTAssertEqual(ssh.wsDragTitle,"Production DB");XCTAssertNil(ssh.session)
        ssh.title="OSC shell title"
        XCTAssertEqual(ssh.wsDragTitle,"Production DB")
    }
    func testMixedScriptLineBoxesKeepTheReferenceTitleAndHintSpacing() {
        let ghost=WorkspaceDragGhost(frame:.zero)
        ghost.setContent(title:"10.88.2.11",hint:.move)
        XCTAssertEqual(ghost.frame.height,50);XCTAssertEqual(ghost.titleLabel.frame.height,15)
        XCTAssertEqual(ghost.hintLabel.frame.height,16)
        ghost.setContent(title:"Local · zsh",hint:.move)
        XCTAssertEqual(ghost.frame.height,50)
        var middleDot:UniChar=0x00b7,glyph:CGGlyph=0
        XCTAssertTrue(CTFontGetGlyphsForCharacters(ghost.hintLabel.font!,&middleDot,&glyph,1))
        XCTAssertNotEqual(glyph,0)
        ghost.setContent(title:WorkspacePickerTab().wsDragTitle,hint:.move)
        XCTAssertEqual(ghost.frame.height,52);XCTAssertEqual(ghost.titleLabel.frame.height,17)
        XCTAssertEqual(ghost.titleLabel.frame.minY-ghost.hintLabel.frame.maxY,1)
        ghost.setContent(title:"prod🙂",hint:.tabMove)
        XCTAssertGreaterThan(ghost.titleLabel.naturalWidth,0)
    }
    func testTabGestureCancellationHideAndRemovalNeverSelectOnTheOldRelease() throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        defer { ViewEntrance.devReduceMotion=reduced }
        let root=NSView(frame:NSRect(x:0,y:0,width:900,height:400)),strip=TabStrip(frame:NSRect(x:0,y:0,width:800,height:40))
        let first=TermTab(title:"first",view:NSView()),second=TermTab(title:"second",view:NSView())
        root.addSubview(strip);strip.tabs=[first,second]
        let window=OneXWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root;defer { strip.onSelect=nil;window.close() }
        window.alphaValue=0;window.orderBack(nil)
        var selections:[Int]=[]
        strip.onSelect={selections.append($0)}
        for action in 0..<4 {
            root.layoutSubtreeIfNeeded()
            let rect=try XCTUnwrap(strip.rectForTab(second.id)),point=NSPoint(x:rect.minX+20,y:rect.midY)
            func event(_ type:NSEvent.EventType) -> NSEvent {
                NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1)!
            }
            strip.mouseDown(with:event(.leftMouseDown))
            if action==0 { strip.cancelDragTracking() }
            else if action==1 { strip.isHidden=true }
            else if action==2 { strip.removeFromSuperview() }
            else { strip.tabs=[first] }
            strip.mouseUp(with:event(.leftMouseUp));XCTAssertTrue(selections.isEmpty)
            strip.isHidden=false
            if strip.superview == nil { root.addSubview(strip) }
            strip.tabs=[first,second]
        }
        root.layoutSubtreeIfNeeded()
        let rect=try XCTUnwrap(strip.rectForTab(second.id)),point=NSPoint(x:rect.minX+20,y:rect.midY)
        for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
            let event=NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:type == .leftMouseUp ? 0 : 1)!
            if type == .leftMouseDown { strip.mouseDown(with:event) } else { strip.mouseUp(with:event) }
        }
        XCTAssertEqual(selections,[1]);XCTAssertTrue(window.isVisible)
    }
    func testRightEdgeShrinksToWholeWordsAndWrapsWithEachLinesOwnFontMetrics() {
        let root=NSView(frame:NSRect(x:0,y:0,width:1400,height:900)),ghost=WorkspaceDragGhost(frame:.zero)
        ghost.setContent(title:"Local",hint:.tabDock(.right))
        ghost.present(in:root,at:NSPoint(x:1389,y:456.5))
        XCTAssertEqual(ghost.frame.minX,1401)
        XCTAssertEqual(ghost.frame.width,108.109375,accuracy:0.03)
        XCTAssertEqual(ghost.frame.height,79);XCTAssertEqual(ghost.hintLabel.frame.height,45)
        XCTAssertEqual(ghost.titleLabel.frame.height,15);XCTAssertNil(ghost.backdropImage)
        ghost.present(in:root,at:NSPoint(x:1000,y:456.5))
        XCTAssertEqual(ghost.frame.height,50);XCTAssertEqual(ghost.hintLabel.frame.height,16)
        XCTAssertGreaterThan(ghost.frame.width,180);ghost.removeFromSuperview()
    }
    func testRetinaBackingKeepsFractionalLineBoxesAndBorderInsets() {
        let root=NSView(frame:NSRect(x:0,y:0,width:1400,height:900)),ghost=WorkspaceDragGhost(frame:.zero)
        let window=RetinaWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root;defer { ghost.removeFromSuperview();window.close() }
        ghost.setContent(title:"10.88.2.11",hint:.move);ghost.present(in:root,at:NSPoint(x:300,y:600))
        XCTAssertEqual(ghost.surface.layer?.borderWidth,1.5);XCTAssertEqual(ghost.frame.height,49.5)
        XCTAssertEqual(ghost.titleLabel.frame.height,14.5);XCTAssertEqual(ghost.hintLabel.frame.height,15)
        XCTAssertEqual(ghost.titleLabel.frame.minX,36.5);XCTAssertEqual(ghost.frame.width,269.6484375,accuracy:0.01)
        ghost.setContent(title:WorkspacePickerTab().wsDragTitle,hint:.move)
        XCTAssertEqual(ghost.titleLabel.frame.height,18);XCTAssertEqual(ghost.frame.height,53)
        XCTAssertEqual(ghost.frame.maxY,616);XCTAssertFalse(window.isVisible)
    }
}

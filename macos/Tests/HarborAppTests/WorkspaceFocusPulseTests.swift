import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceFocusPulseTests: XCTestCase {
    private final class IdleLeaf: TermTab { override func startSession() {} }
    private func pulse(_ pane:WorkspacePaneView) throws -> CAShapeLayer {
        try XCTUnwrap(pane.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first { $0.opacity == 0 })
    }
    func testPulseBorderStartsInsideThePanePaddingEdgeAndDoesNotFillItsInterior() throws {
        let pane=WorkspacePaneView(frame:NSRect(x:0,y:0,width:300,height:200))
        pane.layer?.borderWidth=1.5;pane.layer?.cornerRadius=8;pane.layoutSubtreeIfNeeded()
        let pulse=try pulse(pane)
        // 1.5pt native pane border + CSS inset2 + half the pulse's1pt stroke.
        XCTAssertEqual(pulse.path?.boundingBoxOfPath,NSRect(x:4,y:4,width:292,height:192))
        XCTAssertNil(pulse.shadowPath,"A filled full-pane shadow would color terminal output behind the ring")
        let halo=try XCTUnwrap(pulse.sublayers?.first { $0.name == "workspace-focus-glow" })
        let mask=try XCTUnwrap(halo.mask as? CAShapeLayer)
        XCTAssertEqual(mask.fillRule,.evenOdd)
        let path=try XCTUnwrap(mask.path)
        XCTAssertFalse(path.contains(CGPoint(x:150,y:100),using:.evenOdd))
        XCTAssertTrue(path.contains(CGPoint(x:2,y:100),using:.evenOdd))
        pane.frame.size=NSSize(width:400,height:250);pane.layoutSubtreeIfNeeded()
        XCTAssertEqual(pulse.path?.boundingBoxOfPath,NSRect(x:4,y:4,width:392,height:242))
    }
    func testTerminalThemeUpdatesOnlyThePulseBorderWhileGlowStaysFixed() throws {
        let pane=WorkspacePaneView(frame:NSRect(x:0,y:0,width:300,height:200))
        pane.layer?.borderWidth=1.5;pane.layoutSubtreeIfNeeded()
        for id in ["harbor","nord","catppuccin","gruvbox","everforest","solarized","paper-warm","light","ubuntu"] {
            let theme=TermTheme.for(id)
            pane.configureAppearance(theme:theme,focused:true,membership:.none,single:false)
            let pulse=try pulse(pane)
            XCTAssertEqual(pulse.strokeColor,theme.cursor.color.cgColor,id)
            let halo=try XCTUnwrap(pulse.sublayers?.first { $0.name == "workspace-focus-glow" })
            XCTAssertEqual(halo.shadowColor,Theme.RGBA(0x3fd97f,0).color.cgColor,id)
            XCTAssertEqual(halo.shadowRadius,9);XCTAssertEqual(halo.shadowOffset,.zero)
            XCTAssertEqual(pulse.opacity,0)
        }
    }
    func testChangingFocusedPaneCancelsItsPreviousPulseWithoutShowingWindows() throws {
        let a=IdleLeaf(title:"left",view:NSView()),b=IdleLeaf(title:"right",view:NSView()),ws=Workspace(seed:a)
        ws.view.frame=NSRect(x:0,y:0,width:1000,height:700)
        defer { ws.killAll() }
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right));ws.layoutNow()
        ws.focus(try XCTUnwrap(ws.model.leaf(a.wsLeafId)),grab:false)
        let pane=try XCTUnwrap(a.view.superview as? WorkspacePaneView),p=try pulse(pane)
        // Simulate a retained in-flight layer, without a visible desktop window.
        let animation=CABasicAnimation(keyPath:"opacity");animation.duration=10
        p.add(animation,forKey:"harbor-focus")
        ws.focus(try XCTUnwrap(ws.model.leaf(a.wsLeafId)),grab:false)
        XCTAssertNotNil(p.animation(forKey:"harbor-focus"),"Selecting the same pane should not restart or cancel its pulse")
        ws.focus(try XCTUnwrap(ws.model.leaf(b.wsLeafId)),grab:false)
        XCTAssertNil(p.animation(forKey:"harbor-focus"))
        XCTAssertNil(a.session);XCTAssertNil(b.session);XCTAssertNil(ws.view.window)
    }
    func testDeclaredPulseHasFixedGlowAndMatching420msEaseOutOnBothLayers() throws {
        let animations=WorkspaceFocusPulse.animations()
        for group in [animations.outline,animations.glow] {
            XCTAssertEqual(group.duration,0.42);XCTAssertEqual(group.fillMode,.both)
            XCTAssertEqual(group.timingFunction,CAMediaTimingFunction(name:.easeOut))
            XCTAssertTrue(group.isRemovedOnCompletion)
        }
        let fade=try XCTUnwrap(animations.outline.animations?.first as? CABasicAnimation)
        XCTAssertEqual(fade.keyPath,"opacity");XCTAssertEqual(fade.fromValue as? Double,0.75);XCTAssertEqual(fade.toValue as? Double,0)
        let radius=try XCTUnwrap(animations.glow.animations?.first as? CABasicAnimation)
        XCTAssertEqual(radius.keyPath,"shadowRadius");XCTAssertEqual(radius.fromValue as? Double,6);XCTAssertEqual(radius.toValue as? Double,9)
        let color=try XCTUnwrap(animations.glow.animations?.last as? CABasicAnimation)
        XCTAssertEqual(color.keyPath,"shadowColor")
        XCTAssertEqual(color.fromValue as! CGColor,Theme.RGBA(0x3fd97f,0.24).color.cgColor)
        XCTAssertEqual(color.toValue as! CGColor,Theme.RGBA(0x3fd97f,0).color.cgColor)
    }
    func testReducedMotionAndDetachingCancelBothManagedPulseLayersOffscreen() throws {
        let old=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=false
        defer { ViewEntrance.devReduceMotion=old }
        let pane=WorkspacePaneView(frame:NSRect(x:0,y:0,width:300,height:200)),canvas=NSView(frame:pane.bounds)
        canvas.addSubview(pane)
        let window=NSWindow(contentRect:canvas.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=canvas;defer { window.close() }
        pane.layoutSubtreeIfNeeded();pane.pulseFocus()
        let pulse=try pulse(pane),halo=try XCTUnwrap(pulse.sublayers?.first)
        XCTAssertNil(pulse.animation(forKey:"harbor-focus"),"Never-shown panes must not start pulse animations")
        func installDeclaredAnimations() {
            let animations=WorkspaceFocusPulse.animations()
            ViewEntrance.add(animations.outline,to:pulse,key:"harbor-focus",owner:pane)
            ViewEntrance.add(animations.glow,to:halo,key:"harbor-focus",owner:pane)
        }
        installDeclaredAnimations();XCTAssertNotNil(pulse.animation(forKey:"harbor-focus"))
        ViewEntrance.devReduceMotion=true
        XCTAssertNil(pulse.animation(forKey:"harbor-focus"));XCTAssertNil(halo.animation(forKey:"harbor-focus"))
        ViewEntrance.devReduceMotion=false;installDeclaredAnimations();pane.removeFromSuperview()
        XCTAssertNil(pulse.animation(forKey:"harbor-focus"));XCTAssertNil(halo.animation(forKey:"harbor-focus"))
        XCTAssertFalse(window.isVisible)
    }

}

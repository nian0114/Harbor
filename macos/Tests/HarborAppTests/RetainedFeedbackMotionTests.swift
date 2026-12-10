import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class RetainedFeedbackMotionTests:AppControllerTestCase {
    private final class MotionWindow:NSWindow { var shown=false;override var isVisible:Bool { shown } }
    private final class IdleLeaf:TermTab { override func startSession() {} }
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func event()->NSEvent { NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0)! }
    private func fixture(_ body:(MotionWindow,NSView)throws->Void) throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let root=NSView(frame:NSRect(x:0,y:0,width:1400,height:900))
        let window=MotionWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root
        defer { TactileFeedback.finishAll();window.shown=false;window.close();ViewEntrance.devReduceMotion=reduced }
        try body(window,root)
    }
    func testWorkspaceStatusColorsKeepTheirOwn140And150msTransitionsInReducedMotion() throws {
        try fixture { window,root in
            for kind in [WorkspaceStatusButton.Kind.broadcast,.mini] {
                let button=WorkspaceStatusButton("Feedback",icon:"cols",kind:kind,target:nil,action:#selector(NSObject.description))
                root.addSubview(button);button.frame=NSRect(x:30,y:30,width:160,height:22);window.shown=true
                button.mouseEntered(with:event());XCTAssertTrue(button.isColorAnimating)
                XCTAssertEqual(button.transitionDuration,kind == .broadcast ? 0.15:0.14)
                button.isHidden=true;XCTAssertFalse(button.isColorAnimating)
                button.isHidden=false;button.mouseEntered(with:event());XCTAssertTrue(button.isColorAnimating)
                button.removeFromSuperview();XCTAssertFalse(button.isColorAnimating)
            }
        }
    }
    func testActionAndBroadcastPillOpacityContinueButUnmountStillCancels() throws {
        try fixture { window,root in
            let action=WorkspacePaneAction(icon:"eye",target:nil,action:#selector(NSObject.description))
            let pill=WorkspaceBroadcastPill(target:nil,action:#selector(NSObject.description));pill.included=false
            for view in [action,pill] { root.addSubview(view);view.frame=NSRect(x:20,y:20,width:100,height:20) }
            window.shown=true
            for (button,key,duration) in [(action as NSButton,"pane-action-opacity",0.14),(pill as NSButton,"pane-pill-opacity",0.15)] {
                button.mouseEntered(with:event())
                let animation=try XCTUnwrap(button.layer?.animation(forKey:key) as? CABasicAnimation)
                XCTAssertEqual(animation.duration,duration)
                ViewEntrance.devReduceMotion=true;XCTAssertNotNil(button.layer?.animation(forKey:key))
                button.removeFromSuperview();XCTAssertNil(button.layer?.animation(forKey:key))
            }
        }
    }
    func testPaneActionGroupKeepsIts160msFadeAndDelayedHideWithImmediateInputGate() throws {
        try fixture { window,root in
            let a=IdleLeaf(title:"Source",view:NSView()),b=IdleLeaf(title:"Peer",view:NSView()),ws=Workspace(seed:a)
            defer { ws.killAll() }
            ws.view.frame=root.bounds;root.addSubview(ws.view)
            XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right));ws.layoutNow()
            let pane=try XCTUnwrap(b.view.superview as? WorkspacePaneView),group=try XCTUnwrap(pane.actionGroup)
            window.shown=true;pane.mouseEntered(with:event())
            let transition=try XCTUnwrap(group.layer?.animation(forKey:"harbor-actions") as? CAAnimationGroup)
            XCTAssertEqual(transition.duration,0.16)
            let buttons=group.arrangedSubviews.compactMap { $0 as? NSButton }
            XCTAssertTrue(buttons.allSatisfy { $0.isEnabled })
            pane.mouseExited(with:event());XCTAssertFalse(group.isHidden)
            XCTAssertTrue(buttons.allSatisfy { !$0.isEnabled })
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.19));XCTAssertTrue(group.isHidden)
        }
    }
    func testPickerHoverKeeps140msTransformAndDisabledStateCancelsIt() throws {
        try fixture { window,root in
            let tab=WorkspacePickerTab(),picker=tab.view
            picker.frame=root.bounds;root.addSubview(picker);picker.layoutSubtreeIfNeeded()
            let row=try XCTUnwrap(all(picker).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="pane-pick-local" })
            window.shown=true;row.mouseEntered(with:event())
            let motion=try XCTUnwrap(row.layer?.animation(forKey:"workspace-picker-hover") as? CABasicAnimation)
            XCTAssertEqual(motion.duration,0.14)
            XCTAssertEqual((row.layer?.value(forKeyPath:"transform.translation.y") as? NSNumber)?.doubleValue,-1)
            row.isEnabled=false;XCTAssertNil(row.layer?.animation(forKey:"workspace-picker-hover"))
            XCTAssertEqual((row.layer?.value(forKeyPath:"transform.translation.y") as? NSNumber)?.doubleValue,0)
        }
    }
    func testTitlebarAndInheritedBodyColorsRemainAnimatedUnderReducedMotion() throws {
        let skin=Theme.appThemeID,mode=Theme.mode
        defer { Theme.clearInheritedTextPresentation();Theme.appThemeID=skin;Theme.mode=mode;Theme.reapply() }
        Theme.appThemeID="harbor-light";Theme.mode = .light;Theme.reapply()
        try fixture { window,root in
            let chrome=WindowChromeBar(strip:TabStrip(),sidebar:TitlebarIconButton(),bell:TitlebarIconButton());root.addSubview(chrome)
            let motion=InheritedTextMotion(in:root,initial:Theme.text),initial=Theme.text.color
            window.shown=true;chrome.setPaneDropActive(true)
            XCTAssertLessThan(chrome.displayedDropColors[1].alphaComponent,1)
            chrome.setPaneDropActive(false);XCTAssertEqual(chrome.displayedDropColors[1].alphaComponent,0)
            Theme.appThemeID="midnight-slate";Theme.mode = .dark;motion.change(to:Theme.text,animated:true);Theme.reapply()
            let current=try XCTUnwrap(motion.currentColor.usingColorSpace(.sRGB)),target=try XCTUnwrap(Theme.text.color.usingColorSpace(.sRGB))
            XCTAssertEqual(current.redComponent,try XCTUnwrap(initial.usingColorSpace(.sRGB)).redComponent,accuracy:0.03)
            XCTAssertLessThan(current.redComponent,target.redComponent-0.1)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.22))
            XCTAssertEqual(motion.currentColor.usingColorSpace(.sRGB)?.redComponent,target.redComponent)
        }
    }
    func testAnActiveTitlebarKeepsIts150msTransitionWhenThemeVariablesChange() throws {
        let skin=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=skin;Theme.mode=mode;Theme.reapply() }
        Theme.appThemeID="harbor-light";Theme.mode = .light;Theme.reapply()
        try fixture { window,root in
            let chrome=WindowChromeBar(strip:TabStrip(),sidebar:TitlebarIconButton(),bell:TitlebarIconButton());root.addSubview(chrome)
            chrome.setPaneDropActive(true) // Unshown initial state resolves directly.
            let initial=chrome.displayedDropColors
            window.shown=true;Theme.appThemeID="midnight-slate";Theme.mode = .dark;Theme.reapply()
            let starting=chrome.displayedDropColors
            for (before,after) in zip(initial,starting) {
                XCTAssertEqual(before.usingColorSpace(.sRGB)!.redComponent,after.usingColorSpace(.sRGB)!.redComponent,accuracy:0.03)
            }
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.18))
            XCTAssertNotEqual(chrome.displayedDropColors,initial)
            XCTAssertEqual(chrome.displayedDropColors[1],Theme.blue.color.usingColorSpace(.sRGB))
            chrome.setPaneDropActive(false)
            XCTAssertEqual(chrome.displayedDropColors[0],Theme.c("titlebar").color.usingColorSpace(.sRGB))
        }
    }
    func testResizer160msColourDoesNotJumpWhileItsGeometryChangesImmediately() throws {
        try fixture { window,root in
            let a=IdleLeaf(title:"Source",view:NSView()),b=IdleLeaf(title:"Peer",view:NSView()),ws=Workspace(seed:a)
            defer { ws.killAll() };ws.view.frame=root.bounds;root.addSubview(ws.view)
            XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right));ws.layoutNow()
            let split=try XCTUnwrap(all(ws.view).compactMap { $0 as? NSSplitView }.first)
            let bitmap=try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:6,pixelsHigh:100,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0))
            let context=try XCTUnwrap(NSGraphicsContext(bitmapImageRep:bitmap))
            func alpha()->CGFloat {
                NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=context
                NSColor.clear.setFill();NSRect(x:0,y:0,width:6,height:100).fill(using:.copy)
                split.drawDivider(in:NSRect(x:0,y:0,width:6,height:100));NSGraphicsContext.restoreGraphicsState()
                return bitmap.colorAt(x:3,y:50)!.alphaComponent
            }
            let first = try XCTUnwrap(split.arrangedSubviews.first)
            let point = split.isVertical ? NSPoint(x:first.frame.maxX+3,y:split.bounds.midY)
                : NSPoint(x:split.bounds.midX,y:first.frame.maxY+3)
            let entered = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:split.convert(point,to:nil),
                modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
            window.shown=true;split.mouseEntered(with:entered);XCTAssertLessThan(alpha(),0.999)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.2));XCTAssertEqual(alpha(),1,accuracy:0.01)
            split.viewDidHide();XCTAssertEqual(alpha(),0,accuracy:0.01)
        }
    }
    func testPaneActionPressKeeps140msWhileOrdinaryButtonsOnlyKeepTheStaticTransform() throws {
        try fixture { window,root in
            let action=WorkspacePaneAction(icon:"eye",target:nil,action:#selector(NSObject.description)),ordinary=HBtn("Ordinary")
            for view in [action as NSView,ordinary] { root.addSubview(view);view.frame=NSRect(x:0,y:0,width:100,height:30) }
            window.shown=true
            let feedback=try XCTUnwrap(TactileFeedback.forView(action));feedback.update(hovered:true,pressed:true)
            XCTAssertEqual(action.layer?.transform.m11 ?? 0,0.88,accuracy:0.00001)
            let motion=try XCTUnwrap(action.layer?.animation(forKey:"harbor-tactile-transform") as? CABasicAnimation)
            XCTAssertEqual(motion.duration,0.14)
            ViewEntrance.devReduceMotion=true;XCTAssertNotNil(action.layer?.animation(forKey:"harbor-tactile-transform"))
            TactileFeedback.forView(ordinary)?.update(hovered:true,pressed:true)
            XCTAssertEqual(ordinary.layer?.transform.m11 ?? 0,0.962,accuracy:0.00001)
            XCTAssertNil(ordinary.layer?.animation(forKey:"harbor-tactile-transform"))
            feedback.finish();XCTAssertNil(action.layer?.animation(forKey:"harbor-tactile-transform"))
            XCTAssertEqual(action.layer?.transform.m11,1)
        }
    }
}

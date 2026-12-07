import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspacePaneActionTests: XCTestCase {
    private final class IdleLeaf: TermTab { override func startSession() {} }
    private func event() -> NSEvent {
        NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0)!
    }
    func testPaneActionGeometryMatchesItsTwentyPointHitRectAndTenPointGaps() throws {
        let a=IdleLeaf(title:"left",view:NSView()),b=IdleLeaf(title:"right",view:NSView()),ws=Workspace(seed:a)
        ws.view.frame=NSRect(x:0,y:0,width:1000,height:700);defer { ws.killAll() }
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right));ws.layoutNow()
        let pane=try XCTUnwrap(b.view.superview as? WorkspacePaneView),group=try XCTUnwrap(pane.actionGroup)
        pane.mouseEntered(with:event());pane.layoutSubtreeIfNeeded()
        let buttons=group.arrangedSubviews.compactMap { $0 as? NSButton }.filter { !$0.isHidden }
        XCTAssertEqual(group.spacing,10);XCTAssertEqual(buttons.count,3)
        for button in buttons {
            XCTAssertEqual(button.frame.size,NSSize(width:20,height:20))
            XCTAssertEqual(button.layer?.cornerRadius,4)
            XCTAssertEqual(button.alphaValue,0.78,accuracy:0.0001)
        }
        XCTAssertNil(a.session);XCTAssertNil(b.session);XCTAssertNil(ws.view.window)
    }
    func testHoverKeepsPaneActionBackgroundTransparent() throws {
        let a=IdleLeaf(title:"left",view:NSView()),b=IdleLeaf(title:"right",view:NSView()),ws=Workspace(seed:a)
        ws.view.frame=NSRect(x:0,y:0,width:1000,height:700);defer { ws.killAll() }
        XCTAssertTrue(ws.insertPane(b,beside:a.wsLeafId,zone:.right));ws.layoutNow()
        let pane=try XCTUnwrap(b.view.superview as? WorkspacePaneView),group=try XCTUnwrap(pane.actionGroup)
        pane.mouseEntered(with:event());let button=try XCTUnwrap(group.arrangedSubviews.first as? NSButton)
        button.mouseEntered(with:event())
        XCTAssertEqual(try XCTUnwrap(button.layer?.backgroundColor?.alpha),0,accuracy:0.0001)
        XCTAssertEqual(button.alphaValue,1)
    }
    func testThemeHoverSelectedAndBroadcastStatesUseIndependentColorRoles() throws {
        let button=WorkspacePaneAction(icon:"broadcast",target:nil,action:#selector(NSObject.description))
        for id in ["harbor","nord","catppuccin","gruvbox","everforest","solarized","paper-warm","light","ubuntu"] {
            let theme=TermTheme.for(id)
            button.mouseExited(with:event());button.broadcasting=false;button.mode = .plain
            button.applyTheme(theme);button.inheritedForeground=theme.title
            XCTAssertEqual(button.visualStyle.foreground,theme.title);XCTAssertEqual(button.alphaValue,0.78)
            button.mouseEntered(with:event())
            XCTAssertEqual(button.visualStyle.foreground,theme.fg);XCTAssertEqual(button.alphaValue,1)
            button.mode = .share
            XCTAssertEqual(button.visualStyle.foreground,Theme.RGBA(0x5ca8ff),id)
            button.broadcasting=true
            XCTAssertEqual(button.visualStyle.foreground,theme.cursor,"Broadcast hover has higher CSS specificity than share-on")
            button.broadcasting=false;button.mode = .on
            XCTAssertEqual(button.visualStyle.foreground,theme.cursor)
            button.mouseExited(with:event());XCTAssertEqual(button.alphaValue,1)
        }
        let close=WorkspacePaneAction(icon:"x",isClose:true,target:nil,action:#selector(NSObject.description))
        close.broadcasting=true;close.mouseEntered(with:event())
        XCTAssertEqual(close.visualStyle.foreground,Theme.RGBA(0xff7b72))
        XCTAssertEqual(close.layer?.backgroundColor?.alpha,0)
    }
    func testKeyboardFocusDrawsTheCurrentAccentOutlineAndBlurRestoresBaseOpacity() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        let button=WorkspacePaneAction(icon:"eye",target:nil,action:#selector(NSObject.description)),canvas=NSView(frame:NSRect(x:0,y:0,width:100,height:100))
        canvas.addSubview(button)
        let window=NSWindow(contentRect:canvas.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=canvas;defer { window.close() }
        button.frame=NSRect(x:30,y:30,width:20,height:20);button.layoutSubtreeIfNeeded()
        let outline=try XCTUnwrap(button.layer?.sublayers?.first { $0.name == "pane-action-focus" } as? CAShapeLayer)
        let tab = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48))
        KeyboardFocusVisibility.observe(tab, in: window)
        XCTAssertTrue(window.makeFirstResponder(button));XCTAssertFalse(outline.isHidden);XCTAssertEqual(button.alphaValue,1)
        XCTAssertEqual(outline.lineWidth,1.5)
        XCTAssertEqual(outline.path?.boundingBoxOfPath,NSRect(x:-2.75,y:-2.75,width:25.5,height:25.5))
        for skin in ["harbor-light","nordic-mist","warm-sand","midnight-slate","graphite-pro","forest-night"] {
            Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark : .light;Theme.reapply()
            XCTAssertEqual(outline.strokeColor,Theme.blue.color.cgColor)
        }
        XCTAssertTrue(window.makeFirstResponder(nil));XCTAssertTrue(outline.isHidden);XCTAssertEqual(button.alphaValue,0.78)
        XCTAssertFalse(window.isVisible)
    }
    func testPaneActionsOptIntoTheirOwnPressScaleAndTimingOnly() {
        let button=WorkspacePaneAction(icon:"eye",target:nil,action:#selector(NSObject.description))
        XCTAssertEqual(button.tactileStyle.scale,0.88)
        XCTAssertEqual(button.tactileStyle.pressDuration,0.14);XCTAssertEqual(button.tactileStyle.releaseDuration,0.14)
        XCTAssertEqual(button.tactileStyle.down,0);XCTAssertEqual(button.tactileStyle.lift,0)
        // Ordinary terminal toolbar controls retain their existing tactile contract.
        let toolbar=TBtn("fixture")
        XCTAssertEqual(toolbar.tactileStyle.scale,0.962);XCTAssertEqual(toolbar.tactileStyle.pressDuration,0.065)
    }

    private final class Counter: NSObject {
        var calls=0
        @objc func activate(_ sender:Any?) { calls+=1 }
    }
    func testNativeButtonDispatchOccursOnceAndRespectsDisabledActions() {
        let counter=Counter(),button=WorkspacePaneAction(icon:"eye",target:nil,action:#selector(Counter.activate(_:)))
        button.target=counter;button.setAccessibilityLabel("fixture")
        XCTAssertEqual(button.accessibilityRole(),.button)
        button.performClick(nil);XCTAssertEqual(counter.calls,1)
        button.isEnabled=false;button.performClick(nil);XCTAssertEqual(counter.calls,1)
    }

    func testDisablingHoveredActionsClearsFeedbackWhileRetainingOnAndShareState() throws {
        for mode in [TBtn.Mode.plain, .on, .share] {
            for close in [false, true] {
                let button=WorkspacePaneAction(icon:close ? "x" : "eye",isClose:close,target:nil,action:#selector(NSObject.description))
                let theme=TermTheme.for("harbor")
                button.inheritedForeground=theme.muted;button.applyTheme(theme);button.mode=mode
                button.mouseEntered(with:event())
                XCTAssertEqual(button.alphaValue,1)
                button.isEnabled=false
                let expected=mode == .on ? theme.cursor : mode == .share ? Theme.RGBA(0x5ca8ff) : theme.muted
                XCTAssertEqual(button.visualStyle.foreground,expected)
                XCTAssertEqual(button.alphaValue,mode == .plain ? 0.78 : 1)
                button.isEnabled=true
                XCTAssertEqual(button.visualStyle.foreground,expected,"Re-enabling must not restore stale hover")
                button.mouseEntered(with:event())
                XCTAssertEqual(button.visualStyle.foreground,close ? Theme.RGBA(0xff7b72) : mode == .plain ? theme.fg : expected)
            }
        }
    }

    func testDisabledPointerEventsCannotSeedHoverOrDispatchWhenReenabled() {
        let counter=Counter(),button=WorkspacePaneAction(icon:"x",isClose:true,target:nil,action:#selector(Counter.activate(_:)))
        button.target=counter
        for theme in TermTheme.all {
            button.mouseExited(with:event());button.applyTheme(theme);button.inheritedForeground=theme.title
            button.isEnabled=false
            button.mouseEntered(with:event());button.performClick(nil)
            XCTAssertEqual(button.visualStyle.foreground,theme.title)
            XCTAssertEqual(button.alphaValue,0.78)
            button.isEnabled=true
            XCTAssertEqual(button.visualStyle.foreground,theme.title)
            XCTAssertEqual(button.alphaValue,0.78)
        }
        XCTAssertEqual(counter.calls,0)
        button.performClick(nil);XCTAssertEqual(counter.calls,1)
    }

    private final class MotionWindow: NSWindow {
        var simulatedVisible=false
        override var isVisible: Bool { simulatedVisible }
        var desktopVisible: Bool { super.isVisible }
    }
    func testDisablingMidHoverImmediatelyRendersIdleColorAndRemovesOpacityMotion() throws {
        let reduced=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=false
        defer { ViewEntrance.devReduceMotion=reduced }
        let canvas=NSView(frame:NSRect(x:0,y:0,width:100,height:40))
        let window=MotionWindow(contentRect:canvas.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=canvas
        defer { window.simulatedVisible=false;window.close() }
        let button=WorkspacePaneAction(icon:"x",isClose:true,target:nil,action:#selector(NSObject.description))
        let idle=WorkspacePaneAction(icon:"x",isClose:true,target:nil,action:#selector(NSObject.description))
        canvas.addSubview(button);canvas.addSubview(idle)
        button.frame=NSRect(x:10,y:10,width:20,height:20);idle.frame=NSRect(x:50,y:10,width:20,height:20)
        canvas.layoutSubtreeIfNeeded();idle.isEnabled=false;window.simulatedVisible=true
        button.mouseEntered(with:event())
        XCTAssertNotNil(button.layer?.animation(forKey:"pane-action-opacity"))
        button.isEnabled=false
        XCTAssertNil(button.layer?.animation(forKey:"pane-action-opacity"))
        func pixels(_ view:NSView) throws -> Data {
            let bitmap=try XCTUnwrap(UICaptureBitmap(width:20,height:20));bitmap.paint(view,in:view.bounds)
            return try XCTUnwrap(bitmap.png)
        }
        XCTAssertEqual(try pixels(button),try pixels(idle),"Disabling must snap the painted icon to idle, not just change the target color")
        XCTAssertFalse(window.desktopVisible)
    }

}

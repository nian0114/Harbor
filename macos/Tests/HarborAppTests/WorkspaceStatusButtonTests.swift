import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceStatusButtonTests:XCTestCase {
    private func event()->NSEvent { NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0)! }
    private func all(_ v:NSView)->[NSView] { [v]+v.subviews.flatMap(all) }
    func testRealWorkspaceFooterUsesReferenceButtonMetrics() throws {
        let tab=WsTab(leaves:[TermTab.local(rows:24,cols:80),TermTab.local(rows:24,cols:80)])
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:848),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=tab.view;defer { window.close() };tab.ws.layoutNow()
        for (id,width,radius) in [("workspace-broadcast",107.0,6.0),("workspace-split-right",79.0,5.0),("workspace-split-down",79.0,5.0),("workspace-grid",53.671875,5.0)] {
            let button=try XCTUnwrap(all(tab.view).first { $0.accessibilityIdentifier()==id } as? NSButton)
            XCTAssertEqual(button.frame.height,22,id);XCTAssertEqual(button.frame.width,width,accuracy:0.5,id)
            XCTAssertEqual(button.layer?.cornerRadius,CGFloat(radius))
            let font=(button as? TBtn)?.contentFont ?? button.font
            XCTAssertEqual(font?.pointSize,11,id)
            XCTAssertNil(TactileFeedback.target(from:button),"Workspace status controls have no press-scale rule")
            let hint=id == "workspace-broadcast" ? L("切换键盘输入广播 (⌘⇧B)")
                : id == "workspace-split-right" ? L("向右分屏 (⌘D)")
                : id == "workspace-split-down" ? L("向下分屏 (⌘⇧D)") : L("一键 2×2 四宫格布局")
            XCTAssertTrue(button.toolTip?.contains(hint) == true)
        }
        XCTAssertFalse(tab.ws.broadcast);XCTAssertTrue(tab.allSessions.isEmpty);XCTAssertFalse(window.isVisible)
    }

    func testThemeAndOnHoverSpecificityUseOpaqueEighteenAndFortySixPercentMixes() {
        let broadcast=WorkspaceStatusButton(L("键盘广播：关"),icon:"broadcast",kind:.broadcast,target:nil,action:#selector(NSObject.description))
        let mini=WorkspaceStatusButton(L("向右分屏"),icon:"cols",kind:.mini,target:nil,action:#selector(NSObject.description))
        for name in ["harbor","nord","catppuccin","gruvbox","everforest","solarized","paper-warm","light","ubuntu"] {
            let theme=TermTheme.for(name)
            broadcast.isOn=false;broadcast.mouseExited(with:event());broadcast.applyTheme(theme)
            XCTAssertEqual(broadcast.visualStyle.background,theme.line)
            XCTAssertEqual(broadcast.visualStyle.border,theme.border);XCTAssertEqual(broadcast.visualStyle.foreground,theme.title)
            broadcast.mouseEntered(with:event())
            XCTAssertEqual(broadcast.visualStyle.background,theme.border);XCTAssertEqual(broadcast.visualStyle.foreground,theme.fg)
            broadcast.isOn=true
            let on=broadcast.visualStyle
            XCTAssertEqual(on.foreground,theme.cursor)
            XCTAssertEqual(on.background.r,theme.cursor.r*0.18+theme.bg.r*0.82,accuracy:0.000001)
            XCTAssertEqual(on.background.g,theme.cursor.g*0.18+theme.bg.g*0.82,accuracy:0.000001)
            XCTAssertEqual(on.background.b,theme.cursor.b*0.18+theme.bg.b*0.82,accuracy:0.000001)
            XCTAssertEqual(on.border.r,theme.cursor.r*0.46+theme.border.r*0.54,accuracy:0.000001)
            XCTAssertEqual(on.background.a,1);XCTAssertEqual(on.border.a,1)
            broadcast.mouseExited(with:event());XCTAssertEqual(broadcast.visualStyle,on,"on wins over hover in the final CSS cascade")
            mini.mouseExited(with:event());mini.applyTheme(theme)
            XCTAssertEqual(mini.visualStyle.background.a,0);XCTAssertEqual(mini.visualStyle.border.a,0)
            XCTAssertEqual(mini.visualStyle.foreground,theme.muted)
            mini.mouseEntered(with:event())
            XCTAssertEqual(mini.visualStyle.background,theme.line);XCTAssertEqual(mini.visualStyle.border,theme.border)
            XCTAssertEqual(mini.visualStyle.foreground,theme.fg)
        }
        XCTAssertEqual(broadcast.contentFont.fontName,"Arial-BoldMT");XCTAssertEqual(mini.contentFont.fontName,"ArialMT")
        XCTAssertEqual(broadcast.transitionDuration,0.15);XCTAssertEqual(mini.transitionDuration,0.14)
    }

    private final class Counter:NSObject { var calls=0;@objc func press(_ sender:Any?) { calls+=1 } }
    private final class ScaleWindow:NSWindow {
        var scale:CGFloat=1
        override var backingScaleFactor:CGFloat { scale }
    }
    func testRoundedBroadcastCountsRemainWholeAtBothBackingScalesWithoutOverflowingNarrowButtons() throws {
        let button=WorkspaceStatusButton(String(format:L("键盘广播中 · %d/%d 屏"),2,2),icon:"broadcast",kind:.broadcast,target:nil,action:#selector(NSObject.description))
        let canvas=NSView(frame:NSRect(x:0,y:0,width:200,height:50)),window=ScaleWindow(contentRect:canvas.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=canvas;canvas.addSubview(button);defer { window.close() }
        let label=try XCTUnwrap(button.subviews.first as? WorkspaceChromeLabel)
        for scale:CGFloat in [1,2] {
            window.scale=scale
            button.frame.size=NSSize(width:(button.intrinsicContentSize.width*scale).rounded()/scale,height:22)
            button.needsLayout=true;button.layoutSubtreeIfNeeded()
            XCTAssertGreaterThanOrEqual(label.frame.width,label.naturalWidth)
            XCTAssertLessThanOrEqual(label.frame.maxX,button.bounds.width-10.5, "Only the rounding fraction may enter the right padding")
        }
        // Exercise a collapsed control directly: parent Auto Layout otherwise
        // restores its required intrinsic width before this test can inspect it.
        button.frame.size=NSSize(width:10,height:22);button.layout()
        XCTAssertEqual(button.bounds.width,10)
        XCTAssertEqual(label.frame.width,0)
        XCTAssertFalse(window.isVisible)
    }

    func testNativeAccessibilityAndFocusKeepSingleDispatchAndDisabledProtection() throws {
        let counter=Counter(),button=WorkspaceStatusButton(L("向右分屏"),icon:"cols",kind:.mini,target:nil,action:#selector(Counter.press(_:)))
        button.target=counter
        let canvas=NSView(frame:NSRect(x:0,y:0,width:140,height:50)),window=NSWindow(contentRect:canvas.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=canvas;defer { window.close() }
        canvas.addSubview(button);button.frame=NSRect(x:10,y:10,width:79,height:22)
        XCTAssertTrue(window.makeFirstResponder(button));XCTAssertEqual(button.accessibilityRole(),.button)
        XCTAssertEqual(button.accessibilityLabel(),L("向右分屏"))
        button.performClick(nil);XCTAssertEqual(counter.calls,1)
        XCTAssertTrue(button.accessibilityPerformPress());XCTAssertEqual(counter.calls,2)
        button.isEnabled=false;button.performClick(nil);_ = button.accessibilityPerformPress()
        XCTAssertEqual(counter.calls,2);XCTAssertFalse(button.acceptsFirstResponder)
        XCTAssertNil(TactileFeedback.target(from:button))
        XCTAssertTrue(CATransform3DEqualToTransform(button.layer!.transform,CATransform3DIdentity))
        XCTAssertFalse(window.isVisible)
    }

    private final class MotionWindow:NSWindow {
        var simulatedVisible=false
        override var isVisible:Bool { simulatedVisible }
        var desktopVisible:Bool { super.isVisible }
    }
    func testColorReversalAndReducedMotionKeepTransitionsButHideDetachStillClearTimers() throws {
        let old=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=false;defer { ViewEntrance.devReduceMotion=old }
        var now:TimeInterval = 0
        let button=WorkspaceStatusButton(L("键盘广播：关"),icon:"broadcast",kind:.broadcast,target:nil,
                                         action:#selector(NSObject.description),motionClock:{ now })
        let canvas=NSView(frame:NSRect(x:0,y:0,width:150,height:50)),window=MotionWindow(contentRect:canvas.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=canvas;defer { window.simulatedVisible=false;window.close() }
        canvas.addSubview(button);button.frame=NSRect(x:10,y:10,width:107,height:22)
        window.simulatedVisible=true
        button.mouseEntered(with:event());XCTAssertTrue(button.isColorAnimating)
        now += 0.04
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        let rendered=try XCTUnwrap(button.layer?.backgroundColor)
        XCTAssertNotEqual(rendered,TermTheme.for("harbor").line.color.cgColor)
        XCTAssertNotEqual(rendered,TermTheme.for("harbor").border.color.cgColor)
        let foreground=try XCTUnwrap((button.subviews.first as? WorkspaceChromeLabel)?.textColor)
        XCTAssertNotEqual(foreground,TermTheme.for("harbor").title.color)
        XCTAssertNotEqual(foreground,TermTheme.for("harbor").fg.color)
        button.mouseExited(with:event());XCTAssertTrue(button.isColorAnimating)
        XCTAssertEqual(try XCTUnwrap(button.layer?.backgroundColor).components![0],rendered.components![0],accuracy:0.01)
        button.isHidden=true;XCTAssertFalse(button.isColorAnimating)
        XCTAssertEqual(button.layer?.backgroundColor,TermTheme.for("harbor").line.color.cgColor)
        button.isHidden=false;button.mouseEntered(with:event());XCTAssertTrue(button.isColorAnimating)
        button.removeFromSuperview();XCTAssertFalse(button.isColorAnimating)
        canvas.addSubview(button);button.isOn=true;XCTAssertTrue(button.isColorAnimating)
        ViewEntrance.devReduceMotion=true;button.isOn=false
        XCTAssertTrue(button.isColorAnimating)
        now += 0.18
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.18));XCTAssertFalse(button.isColorAnimating)
        XCTAssertEqual(button.layer?.backgroundColor,TermTheme.for("harbor").line.color.cgColor)
        XCTAssertFalse(window.desktopVisible)
    }
}

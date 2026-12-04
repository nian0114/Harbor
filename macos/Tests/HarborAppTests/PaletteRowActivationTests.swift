import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class PaletteRowActivationTests:AppControllerTestCase {
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(_ body:(MainWindow,NSView,PalRow)throws->Void) throws {
        let reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900))
        window.alphaValue=0;window.orderBack(nil);window.makeKey()
        defer { Palette.close(in:window);TactileFeedback.finishAll();window.close();ViewEntrance.devReduceMotion=reduce }
        let root=try XCTUnwrap(window.contentView);window.showSectionByName("hosts");root.layoutSubtreeIfNeeded()
        try XCTUnwrap(all(root).first { $0.accessibilityIdentifier()=="hosts-palette" } as? NSButton).performClick(nil)
        root.layoutSubtreeIfNeeded()
        try body(window,root,try XCTUnwrap(all(root).compactMap { $0 as? PalRow }.first))
    }
    private func event(_ type:NSEvent.EventType,_ point:NSPoint,_ window:NSWindow)->NSEvent {
        NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:1,windowNumber:window.windowNumber,
            context:nil,eventNumber:17,clickCount:1,pressure:type == .leftMouseUp ? 0:1)!
    }
    private func drain(_ window:NSWindow) {
        while let pending=NSApp.nextEvent(matching:[.leftMouseUp,.leftMouseDragged],until:Date(),inMode:.default,dequeue:true) { window.sendEvent(pending) }
    }
    private func click(_ row:PalRow,local:NSPoint,window:NSWindow,outside:Bool) {
        let start=row.convert(local,to:nil),end=row.convert(NSPoint(x:row.bounds.maxX+30,y:row.bounds.midY),to:nil)
        NSApp.postEvent(event(.leftMouseUp,outside ? end:start,window),atStart:true)
        if outside { NSApp.postEvent(event(.leftMouseDragged,end,window),atStart:true) }
        let hit=window.contentView!.hitTest(window.contentView!.convert(start,from:nil))
        XCTAssertTrue(hit === row || hit?.isDescendant(of:row)==true)
        hit?.mouseDown(with:event(.leftMouseDown,start,window));drain(window)
    }
    func testDraggingOutsideDoesNotExecuteTheCommand() throws {
        try fixture { window,_,row in
            var calls=0;row.onClick={ calls += 1 };let focus=window.firstResponder
            click(row,local:NSPoint(x:4,y:row.bounds.midY),window:window,outside:true)
            XCTAssertEqual(calls,0)
            XCTAssertTrue(window.firstResponder === focus)
        }
    }
    func testHeldPressWaitsForTheNativeReleaseBeforeExecutingOnce() throws {
        try fixture { window,_,row in
            var calls=0,held:Int?;row.onClick={ calls += 1 }
            let start=row.convert(NSPoint(x:4,y:row.bounds.midY),to:nil)
            let inspect=Timer(timeInterval:0.02,repeats:false) { _ in held=calls }
            let release=Timer(timeInterval:0.06,repeats:false) { _ in NSApp.postEvent(self.event(.leftMouseUp,start,window),atStart:true) }
            for timer in [inspect,release] { RunLoop.main.add(timer,forMode:.eventTracking);RunLoop.main.add(timer,forMode:.common) }
            defer { inspect.invalidate();release.invalidate();drain(window) }
            let hit=window.contentView!.hitTest(window.contentView!.convert(start,from:nil))
            XCTAssertTrue(hit === row || hit?.isDescendant(of:row)==true)
            hit?.mouseDown(with:event(.leftMouseDown,start,window))
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.1));drain(window)
            XCTAssertEqual(held,0);XCTAssertEqual(calls,1)
        }
    }
    func testTextIconAndPaddingUseOneNativeReleaseTarget() throws {
        for part in ["padding","pal-row-icon","text"] {
            try fixture { window,_,row in
                var calls=0;row.onClick={ calls += 1 }
                let point:NSPoint
                if part=="padding" { point=NSPoint(x:4,y:row.bounds.midY) }
                else {
                    let view=try XCTUnwrap(all(row).first { part=="text" ? ($0 as? NSTextField)?.stringValue==Palette.devItems.first?.title : $0.accessibilityIdentifier()==part })
                    point=row.convert(NSPoint(x:view.bounds.midX,y:view.bounds.midY),from:view)
                }
                XCTAssertTrue(row.hitTest(row.convert(point,to:row.superview)) === row)
                click(row,local:point,window:window,outside:false);XCTAssertEqual(calls,1)
            }
        }
    }
    func testFilteredOldRowCannotExecuteTheReplacementResult() throws {
        try fixture { window,root,row in
            let original=window.vaultTab.currentSection,start=row.convert(NSPoint(x:4,y:row.bounds.midY),to:nil)
            Palette.devType(L("外观与终端"));root.layoutSubtreeIfNeeded();XCTAssertNil(row.window)
            NSApp.postEvent(event(.leftMouseUp,start,window),atStart:true)
            row.mouseDown(with:event(.leftMouseDown,start,window));drain(window)
            XCTAssertTrue(Palette.isOpen(in:window))
            XCTAssertEqual(window.vaultTab.currentSection,original)
        }
    }
    func testAccessiblePressRunsTheCurrentResultAndCannotRepeatThroughTheOldRow() throws {
        try fixture { window,_,row in
            XCTAssertTrue(row.accessibilityPerformPress());XCTAssertFalse(Palette.isOpen(in:window))
            XCTAssertFalse(row.accessibilityPerformPress());row.performClick(nil)
            XCTAssertFalse(Palette.isOpen(in:window))
        }
    }
    func testReplacedReparentedHiddenDisabledAndForeignRowsCannotRun() throws {
        for state in ["replaced","reparented","hidden","disabled","hidden-window","foreign-window"] {
            try fixture { window,root,row in
                let point=row.convert(NSPoint(x:4,y:row.bounds.midY),to:nil)
                var calls=0;row.onClick={ calls += 1 }
                let foreign=NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:300),styleMask:.borderless,backing:.buffered,defer:false)
                foreign.isReleasedWhenClosed=false;defer { foreign.close() }
                if state=="replaced" || state=="reparented" { Palette.devType(L("外观与终端")) }
                if state=="reparented" { root.addSubview(row) }
                if state=="hidden" { row.isHidden=true }
                if state=="disabled" { row.isEnabled=false }
                if state=="hidden-window" { window.orderOut(nil) }
                NSApp.postEvent(event(.leftMouseUp,point,window),atStart:true)
                row.mouseDown(with:event(.leftMouseDown,point,state=="foreign-window" ? foreign:window));drain(window)
                if state != "foreign-window" { XCTAssertFalse(row.accessibilityPerformPress());row.performClick(nil) }
                XCTAssertEqual(calls,0,state)
            }
        }
    }
}

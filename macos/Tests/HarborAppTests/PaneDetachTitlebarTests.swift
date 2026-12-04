import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class PaneDetachTitlebarTests:XCTestCase {
    private final class AnimationWindow:NSWindow { override var isVisible:Bool { true } }
    private func bar() -> WindowChromeBar { WindowChromeBar(strip:TabStrip(),sidebar:TitlebarIconButton(),bell:TitlebarIconButton()) }
    func testInsetRingCornersArePaintedOnceAndBlueLeavesTheBottomSeparatorIntact() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark : .light;Theme.reapply()
            let chrome=bar();chrome.setPaneDropActive(true);chrome.layoutSubtreeIfNeeded()
            let canvas=try XCTUnwrap(UICaptureBitmap(width:1400,height:52));canvas.paint(chrome,in:chrome.bounds)
            let bitmap=try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(canvas.png)))
            func rgb(_ x:Int,_ y:Int) -> [Int] { var p=[Int](repeating:0,count:4);bitmap.getPixel(&p,atX:x,y:y);return Array(p.prefix(3)) }
            XCTAssertEqual(rgb(0,0),rgb(700,0));XCTAssertEqual(rgb(1399,0),rgb(700,0))
            let blue=Theme.blue
            for y in [49,50] {
                for (a,b) in zip(rgb(700,y),[blue.r,blue.g,blue.b]) { XCTAssertEqual(Double(a),b*255,accuracy:1) }
            }
            XCTAssertNotEqual(rgb(700,51),rgb(700,50))
        }
    }
    func testDetachUsesInclusiveWholeTitlebarWidthAndEightPointsBelowWithNoUpperYBound() {
        let rect=NSRect(x:100,y:800,width:1400,height:52)
        for x:CGFloat in [100,120,184,800,1480,1500] {
            for y:CGFloat in [792,800,826,852,100000] { XCTAssertTrue(WindowChromeBar.paneDetachHit(NSPoint(x:x,y:y),titlebar:rect)) }
            XCTAssertFalse(WindowChromeBar.paneDetachHit(NSPoint(x:x,y:791.999),titlebar:rect))
        }
        for x:CGFloat in [99.999,1500.001] { XCTAssertFalse(WindowChromeBar.paneDetachHit(NSPoint(x:x,y:826),titlebar:rect)) }
        let root=NSView(frame:NSRect(x:0,y:0,width:1600,height:1000)),chrome=bar();root.addSubview(chrome);chrome.frame.origin=rect.origin
        XCTAssertTrue(chrome.acceptsPaneDetach(at:NSPoint(x:120,y:792)))
        chrome.isHidden=true;XCTAssertFalse(chrome.acceptsPaneDetach(at:NSPoint(x:120,y:792)))
    }
    func testRetainedWholeSurfaceAndInsetRolesRefreshAcrossEverySkinWithoutChangingTabs() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        let chrome=bar(),strip=chrome.strip,a=TermTab(title:"First",view:NSView()),b=TermTab(title:"Second",view:NSView())
        strip.tabs=[a,b];strip.selected=1;chrome.layoutSubtreeIfNeeded();let frames=strip.subviews.map(\.frame)
        chrome.setPaneDropActive(true)
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark : .light;Theme.reapply()
            let colors=chrome.displayedDropColors,c=colors[0].usingColorSpace(.sRGB)!,accent=Theme.blue,base=Theme.c("titlebar")
            XCTAssertTrue(chrome.paneDropActive);XCTAssertEqual(c.redComponent,accent.r*0.14+base.r*0.86,accuracy:0.000001)
            XCTAssertEqual(c.greenComponent,accent.g*0.14+base.g*0.86,accuracy:0.000001)
            XCTAssertEqual(c.blueComponent,accent.b*0.14+base.b*0.86,accuracy:0.000001)
            XCTAssertEqual(colors[1],Theme.blue.color.usingColorSpace(.sRGB));XCTAssertEqual(colors[2],Theme.c("accent-border").color.usingColorSpace(.sRGB))
            XCTAssertEqual(chrome.layer?.backgroundColor,colors[0].cgColor)
            XCTAssertEqual(strip.layer?.backgroundColor,NSColor.clear.cgColor)
            chrome.layoutSubtreeIfNeeded();XCTAssertEqual(strip.subviews.map(\.frame),frames)
            XCTAssertEqual(strip.selected,1);XCTAssertEqual(strip.tabs.map(\.id),[a.id,b.id]);XCTAssertEqual(chrome.alphaValue,1)
        }
        chrome.setPaneDropActive(false);XCTAssertFalse(chrome.paneDropActive)
        XCTAssertEqual(chrome.displayedDropColors[0],Theme.c("titlebar").color.usingColorSpace(.sRGB))
        XCTAssertEqual(chrome.displayedDropColors[1].alphaComponent,0);XCTAssertEqual(chrome.displayedDropColors[2].alphaComponent,0)
        strip.removeFromSuperview();XCTAssertEqual(strip.layer?.backgroundColor,Theme.c("titlebar").color.cgColor)
    }
    func testEntryInterpolatesFor150msAndReducedMotionKeepsItWhileExitRestoresImmediately() {
        let old=Theme.appThemeID,mode=Theme.mode,reduced=ViewEntrance.devReduceMotion
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply();ViewEntrance.devReduceMotion=reduced }
        Theme.appThemeID="harbor-light";Theme.mode = .light;ViewEntrance.devReduceMotion=false
        let chrome=bar(),window=AnimationWindow(contentRect:chrome.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=chrome;defer { window.close() }
        let frame=chrome.frame,before=chrome.displayedDropColors[0]
        chrome.setPaneDropActive(true);RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        XCTAssertNotEqual(chrome.displayedDropColors[0],before)
        XCTAssertGreaterThan(chrome.displayedDropColors[1].alphaComponent,0);XCTAssertLessThan(chrome.displayedDropColors[1].alphaComponent,1)
        chrome.setPaneDropActive(false)
        XCTAssertEqual(chrome.displayedDropColors[0],before);XCTAssertEqual(chrome.displayedDropColors[1].alphaComponent,0)
        chrome.setPaneDropActive(true);RunLoop.main.run(until:Date(timeIntervalSinceNow:0.17))
        XCTAssertEqual(chrome.displayedDropColors[1].alphaComponent,1)
        chrome.setPaneDropActive(false);chrome.setPaneDropActive(true);ViewEntrance.devReduceMotion=true
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.025))
        XCTAssertGreaterThan(chrome.displayedDropColors[1].alphaComponent,0);XCTAssertLessThan(chrome.displayedDropColors[1].alphaComponent,1)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.16));XCTAssertEqual(chrome.displayedDropColors[1].alphaComponent,1)
        XCTAssertEqual(chrome.frame,frame);XCTAssertEqual(chrome.alphaValue,1)
        XCTAssertTrue(chrome.layer?.animationKeys()?.isEmpty ?? true)
    }
    func testHideDetachAndWindowRemovalClearFeedbackBeforeShowingAgainWithoutInterceptingInput() throws {
        let root=NSView(frame:NSRect(x:0,y:0,width:1400,height:900)),chrome=bar()
        root.addSubview(chrome);chrome.setPaneDropActive(true);chrome.isHidden=true
        XCTAssertFalse(chrome.paneDropActive);XCTAssertEqual(chrome.displayedDropColors[1].alphaComponent,0)
        chrome.isHidden=false;chrome.setPaneDropActive(true);chrome.removeFromSuperview();XCTAssertFalse(chrome.paneDropActive)
        let window=NSWindow(contentRect:root.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=root;defer { window.close() }
        root.addSubview(chrome);chrome.setPaneDropActive(true);window.contentView=NSView();XCTAssertFalse(chrome.paneDropActive)
        window.contentView=root;chrome.layoutSubtreeIfNeeded()
        let point=NSPoint(x:chrome.bell.frame.midX,y:chrome.bell.frame.midY),before=chrome.hitTest(point)
        chrome.setPaneDropActive(true);XCTAssertTrue(chrome.hitTest(point) === before)
        XCTAssertTrue(before === chrome.bell);XCTAssertEqual(chrome.subviews.count,3)
    }
}

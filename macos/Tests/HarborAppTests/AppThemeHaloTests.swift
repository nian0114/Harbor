import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class AppThemeHaloTests: XCTestCase {
    private final class Root: NSView {
        override var isFlipped: Bool { true }
        override func draw(_ rect: NSRect) { Theme.card.color.setFill(); bounds.fill() }
    }
    private func assertColor(_ image: NSBitmapImageRep, x: Int, y: Int, expected: NSColor,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        var pixel = [Int](repeating:0,count:4); image.getPixel(&pixel,atX:x,y:y)
        let want = try XCTUnwrap(expected.usingColorSpace(.sRGB))
        for (got,value) in zip(pixel.prefix(3),[want.redComponent,want.greenComponent,want.blueComponent]) {
            XCTAssertEqual(CGFloat(got)/255,value,accuracy:2.1/255,file:file,line:line)
        }
    }
    private func over(_ fg: NSColor, _ bg: NSColor) -> NSColor {
        let f=fg.usingColorSpace(.sRGB)!,b=bg.usingColorSpace(.sRGB)!,a=f.alphaComponent
        return NSColor(srgbRed:f.redComponent*a+b.redComponent*(1-a),green:f.greenComponent*a+b.greenComponent*(1-a),blue:f.blueComponent*a+b.blueComponent*(1-a),alpha:1)
    }
    func testFirstGridCardPaintsTwoPixelHaloOutsideAndLeavesInteriorCleanForAllSkins() throws {
        let previous=Theme.appThemeID,mode=Theme.mode,reduced=ViewEntrance.devReduceMotion
        defer { Theme.appThemeID=previous;Theme.mode=mode;ViewEntrance.devReduceMotion=reduced;Theme.reapply() }
        ViewEntrance.devReduceMotion=true
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark : .light;Theme.reapply()
            let root=Root(frame:NSRect(x:0,y:0,width:1200,height:300))
            let cards=AppTheme.all.map(AppearanceAppThemeButton.init(skin:))
            let grid=AppearanceAppThemeGrid(buttons:cards);grid.translatesAutoresizingMaskIntoConstraints=true
            grid.frame=NSRect(x:20,y:20,width:1120,height:222);root.addSubview(grid);root.layoutSubtreeIfNeeded()
            let card=cards[0];card.state = .on;card.layoutSubtreeIfNeeded()
            let canvas=try XCTUnwrap(UICaptureBitmap(width:1200,height:300));canvas.paint(root,in:root.bounds)
            let image=try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(canvas.png)))
            let ring=over(Theme.c("accent-ring").color,Theme.card.color)
            for x in [18,19] { try assertColor(image,x:x,y:70,expected:ring) }
            for y in [18,19] { try assertColor(image,x:150,y:y,expected:ring) }
            for x in [22,23] { try assertColor(image,x:x,y:70,expected:Theme.card.color) }
            try assertColor(image,x:17,y:70,expected:Theme.card.color)
            card.state = .off
            let off=try XCTUnwrap(UICaptureBitmap(width:1200,height:300));off.paint(root,in:root.bounds)
            let unselected=try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(off.png)))
            try assertColor(unselected,x:19,y:70,expected:Theme.card.color)
        }
    }
    func testVisibleSelectionUsesFinalCascadeTimingAndCancelsForReducedMotionAndDetach() throws {
        let reduced=ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion=reduced }
        ViewEntrance.devReduceMotion=false
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:500,height:200),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        defer { window.close() }
        let card=AppearanceAppThemeButton(skin:AppTheme.all[0]);card.frame=NSRect(x:20,y:20,width:360,height:106)
        window.contentView!.addSubview(card);window.orderFront(nil);card.layoutSubtreeIfNeeded()
        card.state = .on
        let halo=try XCTUnwrap(card.layer?.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
        XCTAssertEqual(halo.lineWidth,2)
        XCTAssertEqual(halo.path?.boundingBoxOfPath,card.bounds.insetBy(dx:-1,dy:-1))
        let fade=try XCTUnwrap(halo.animation(forKey:"harbor-app-theme-halo") as? CABasicAnimation)
        XCTAssertEqual(fade.duration,0.2)
        var p1=[Float](repeating:0,count:2),p2=p1
        fade.timingFunction?.getControlPoint(at:1,values:&p1);fade.timingFunction?.getControlPoint(at:2,values:&p2)
        XCTAssertEqual(p1[0],0.25);XCTAssertEqual(p1[1],0.1);XCTAssertEqual(p2[0],0.25);XCTAssertEqual(p2[1],1)
        ViewEntrance.devReduceMotion=true
        XCTAssertNil(halo.animation(forKey:"harbor-app-theme-halo"))
        card.state = .off;XCTAssertEqual(halo.opacity,0)
        ViewEntrance.devReduceMotion=false;card.state = .on
        XCTAssertNotNil(halo.animation(forKey:"harbor-app-theme-halo"))
        card.isHidden=true
        XCTAssertNil(halo.animation(forKey:"harbor-app-theme-halo"))
        card.isHidden=false;card.state = .off
        card.removeFromSuperview()
        XCTAssertNil(halo.animation(forKey:"harbor-app-theme-halo"))
    }
}

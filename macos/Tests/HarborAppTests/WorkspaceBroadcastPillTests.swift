import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkspaceBroadcastPillTests: XCTestCase {
    private func event() -> NSEvent {
        NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0)!
    }
    func testPillUsesTextMetricsAndIndependentIncludedExcludedHoverColors() {
        let oldChoice=Lang.appliedChoice,oldCode=Lang.activeCode,oldTable=Lang.table
        Lang.apply("zh_CN")
        defer { Lang.apply(oldChoice.rawValue,preferredLanguages:[oldCode],enTable:oldTable) }
        let pill=WorkspaceBroadcastPill(target:nil,action:#selector(NSObject.description))
        for id in ["harbor","nord","catppuccin","gruvbox","everforest","solarized","paper-warm","light","ubuntu"] {
            let theme=TermTheme.for(id)
            pill.applyTheme(theme);pill.included=true;pill.mouseExited(with:event())
            XCTAssertEqual(pill.title,"● "+L("广播中"));XCTAssertEqual(pill.foreground,theme.cursor)
            XCTAssertEqual(pill.alphaValue,0.92);XCTAssertEqual(pill.contentFont.pointSize,11.5)
            XCTAssertEqual(pill.intrinsicContentSize.width,48.65625,accuracy:0.05)
            XCTAssertEqual(pill.intrinsicContentSize.height,16)
            pill.mouseEntered(with:event());XCTAssertEqual(pill.alphaValue,1);XCTAssertEqual(pill.foreground,theme.cursor)
            pill.included=false;pill.mouseExited(with:event())
            XCTAssertEqual(pill.title,L("已排除"));XCTAssertEqual(pill.foreground,theme.muted)
            XCTAssertEqual(pill.alphaValue,0.92);XCTAssertEqual(pill.intrinsicContentSize.width,38.5,accuracy:0.05)
            pill.mouseEntered(with:event());XCTAssertEqual(pill.foreground,theme.title);XCTAssertEqual(pill.alphaValue,1)
        }
    }
    private final class Counter:NSObject { var calls=0;@objc func click(_ sender:Any?) { calls+=1 } }
    func testNativeDispatchAndAccessibilityStayIndependentOfPressFeedback() {
        let counter=Counter(),pill=WorkspaceBroadcastPill(target:nil,action:#selector(Counter.click(_:)))
        pill.target=counter;XCTAssertNil(TactileFeedback.target(from:pill))
        XCTAssertEqual(pill.accessibilityRole(),.button);XCTAssertEqual(pill.accessibilityLabel(),L("广播中"))
        pill.performClick(nil);XCTAssertEqual(counter.calls,1)
        pill.included=false;XCTAssertEqual(pill.accessibilityLabel(),L("已排除"))
        pill.isEnabled=false;pill.performClick(nil);XCTAssertEqual(counter.calls,1)
        XCTAssertTrue(CATransform3DEqualToTransform(pill.layer?.transform ?? CATransform3DIdentity,CATransform3DIdentity))
    }
    func testHiddenAndDetachedPillsClearHoverImmediately() {
        let pill=WorkspaceBroadcastPill(target:nil,action:#selector(NSObject.description)),host=NSView(frame:NSRect(x:0,y:0,width:100,height:50))
        host.addSubview(pill)
        let window=NSWindow(contentRect:host.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=host;defer { window.close() }
        pill.mouseEntered(with:event());XCTAssertEqual(pill.alphaValue,1)
        pill.isHidden=true;XCTAssertEqual(pill.alphaValue,0.92)
        pill.isHidden=false;pill.mouseEntered(with:event());XCTAssertEqual(pill.alphaValue,1)
        pill.removeFromSuperview();XCTAssertEqual(pill.alphaValue,0.92);XCTAssertFalse(window.isVisible)
    }
    func testUnlaidOutAndCollapsedPillsNeverGiveTheirLabelNegativeGeometry() {
        let pill=WorkspaceBroadcastPill(target:nil,action:#selector(NSObject.description))
        for size in [NSSize.zero,NSSize(width:2,height:16),NSSize(width:50,height:16)] {
            pill.frame.size=size;pill.needsLayout=true;pill.layoutSubtreeIfNeeded()
            for label in pill.subviews {
                XCTAssertGreaterThanOrEqual(label.frame.width,0)
                XCTAssertGreaterThanOrEqual(label.frame.height,0)
                XCTAssertTrue(label.frame.minX.isFinite);XCTAssertTrue(label.frame.minY.isFinite)
            }
        }
    }

}

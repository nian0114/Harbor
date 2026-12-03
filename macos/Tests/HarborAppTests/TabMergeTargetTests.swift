import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TabMergeTargetTests:XCTestCase {
    private final class AnimationWindow:NSWindow { override var isVisible:Bool { true } }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func cell(_ strip:TabStrip,_ tab:TermTab) throws -> TabCell {
        try XCTUnwrap(all(strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier()=="tab-"+tab.id.uuidString })
    }
    func testMergeOverridesSelectedTerminalAndInactiveColorsAcrossAllRetainedSkins() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        let strip=TabStrip(frame:NSRect(x:0,y:0,width:900,height:52)),source=WsTab(leaf:TermTab(title:"Source",view:NSView())),target=WsTab(leaf:TermTab(title:"Target",view:NSView()))
        strip.tabs=[source,target];strip.layoutSubtreeIfNeeded();let view=try cell(strip,target),original=view.frame
        strip.setTerminalDragSource(source.id);strip.setTerminalMergeTarget(target.id)
        for selected in [0,1] {
            strip.selected=selected;strip.reloadMetadata();strip.layoutSubtreeIfNeeded()
            for skin in ["harbor-light","nordic-mist","warm-sand","midnight-slate","graphite-pro","forest-night"] {
                Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark : .light;Theme.reapply()
                let a=Theme.blue,b=Theme.titlebarTab,bg=view.displayedColors[0].usingColorSpace(.sRGB)!
                XCTAssertTrue(view.isMergeTarget);XCTAssertEqual(strip.selected,selected)
                XCTAssertEqual(bg.redComponent,a.r*0.24+b.r*0.76,accuracy:0.000001)
                XCTAssertEqual(bg.greenComponent,a.g*0.24+b.g*0.76,accuracy:0.000001)
                XCTAssertEqual(bg.blueComponent,a.b*0.24+b.b*0.76,accuracy:0.000001)
                XCTAssertEqual(view.displayedColors[1],Theme.c("titlebarTabText").color.usingColorSpace(.sRGB))
                let shadowRole=selected==0 ? "accent-glow" : "titlebar-tab-shadow-color"
                XCTAssertEqual(view.displayedMergeInset.alphaComponent,selected==0 ? 1 : 0)
                XCTAssertEqual(view.layer?.shadowRadius,selected==0 ? 6 : Theme.isDark ? 2 : 1.5)
                XCTAssertEqual(view.layer?.shadowOffset,selected==0 ? .zero : NSSize(width:0,height:1))
                XCTAssertEqual(view.layer?.shadowOpacity,Float(Theme.c(shadowRole).a))
                XCTAssertEqual(view.layer?.shadowColor,Theme.c(shadowRole).color.withAlphaComponent(1).cgColor)
                XCTAssertEqual(view.alphaValue,1);XCTAssertEqual(try cell(strip,source).alphaValue,0.45)
                XCTAssertTrue(try cell(strip,target) === view)
            }
        }
        strip.selected=0;strip.layoutSubtreeIfNeeded();XCTAssertEqual(view.frame,original)
        strip.cancelDragTracking();XCTAssertFalse(view.isMergeTarget);XCTAssertEqual(view.displayedMergeInset.alphaComponent,0)
        XCTAssertEqual(view.displayedColors[0].alphaComponent,0);XCTAssertEqual(view.layer?.shadowOpacity,0)
    }
    func testTargetSwitchInvalidAndFullTargetsRemovalAndCancelNeverChangeSelection() throws {
        let strip=TabStrip(frame:NSRect(x:0,y:0,width:900,height:52)),source=WsTab(leaf:TermTab(title:"Source",view:NSView())),a=WsTab(leaf:TermTab(title:"A",view:NSView())),b=WsTab(leaf:TermTab(title:"B",view:NSView())),invalid=TermTab(title:"Vault",view:NSView())
        strip.tabs=[source,a,b,invalid];strip.selected=0;strip.layoutSubtreeIfNeeded()
        strip.setTerminalDragSource(source.id);strip.setTerminalMergeTarget(a.id)
        strip.setTerminalMergeTarget(b.id)
        XCTAssertFalse(try cell(strip,a).isMergeTarget);XCTAssertTrue(try cell(strip,b).isMergeTarget)
        for id in [source.id,invalid.id,UUID()] { strip.setTerminalMergeTarget(id);XCTAssertNil(strip.terminalMergeTarget) }
        strip.setTerminalMergeTarget(a.id)
        while a.ws.model.canSplit { XCTAssertTrue(a.ws.splitFocused(horizontal:true)) }
        strip.reloadMetadata();strip.layoutSubtreeIfNeeded();XCTAssertNil(strip.terminalMergeTarget)
        strip.setTerminalMergeTarget(a.id);XCTAssertNil(strip.terminalMergeTarget)
        strip.setTerminalMergeTarget(b.id);strip.tabs=[source,a,invalid];strip.layoutSubtreeIfNeeded()
        XCTAssertNil(strip.terminalMergeTarget);XCTAssertEqual(strip.selected,0)
        XCTAssertEqual(strip.tabs.map(\.id),[source.id,a.id,invalid.id])
    }
    func testHidingDetachingOrMakingTheTargetTheNewSourceCleansItsAppearance() throws {
        let root=NSView(frame:NSRect(x:0,y:0,width:900,height:200)),strip=TabStrip(frame:NSRect(x:0,y:0,width:900,height:52)),source=WsTab(leaf:TermTab(title:"Source",view:NSView())),target=WsTab(leaf:TermTab(title:"Target",view:NSView()))
        root.addSubview(strip);strip.tabs=[source,target];strip.layoutSubtreeIfNeeded();let view=try cell(strip,target)
        strip.setTerminalDragSource(source.id);strip.setTerminalMergeTarget(target.id);strip.isHidden=true
        XCTAssertNil(strip.terminalMergeTarget);XCTAssertFalse(view.isMergeTarget)
        strip.isHidden=false;strip.setTerminalDragSource(source.id);strip.setTerminalMergeTarget(target.id);strip.removeFromSuperview()
        XCTAssertNil(strip.terminalMergeTarget);XCTAssertFalse(view.isMergeTarget)
        root.addSubview(strip);strip.setTerminalDragSource(source.id);strip.setTerminalMergeTarget(target.id);strip.setTerminalDragSource(target.id)
        XCTAssertNil(strip.terminalMergeTarget);XCTAssertFalse(view.isMergeTarget);XCTAssertEqual(view.alphaValue,0.45)
    }
    func testColorAndInsetInterpolateShadowUses180msEaseAndReducedMotionFinishes() throws {
        let old=Theme.appThemeID,mode=Theme.mode,reduced=ViewEntrance.devReduceMotion
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply();ViewEntrance.devReduceMotion=reduced }
        Theme.appThemeID="harbor-light";Theme.mode = .light;ViewEntrance.devReduceMotion=false
        let strip=TabStrip(frame:NSRect(x:0,y:0,width:900,height:52)),source=WsTab(leaf:TermTab(title:"Source",view:NSView())),target=WsTab(leaf:TermTab(title:"Target",view:NSView()))
        let window=AnimationWindow(contentRect:strip.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=strip;defer { strip.cancelDragTracking();window.close() }
        strip.tabs=[source,target];strip.layoutSubtreeIfNeeded();RunLoop.main.run(until:Date(timeIntervalSinceNow:0.34))
        let view=try cell(strip,target),before=view.displayedColors[0]
        strip.setTerminalDragSource(source.id);strip.setTerminalMergeTarget(target.id)
        let shadow=try XCTUnwrap(view.layer?.animation(forKey:"tab-merge-shadow") as? CAAnimationGroup)
        XCTAssertEqual(shadow.duration,0.18);var points=[Float](repeating:0,count:2)
        shadow.timingFunction?.getControlPoint(at:1,values:&points);XCTAssertEqual(points,[0.25,0.1])
        shadow.timingFunction?.getControlPoint(at:2,values:&points);XCTAssertEqual(points,[0.25,1])
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.045))
        XCTAssertNotEqual(view.displayedColors[0],before)
        XCTAssertGreaterThan(view.displayedMergeInset.alphaComponent,0);XCTAssertLessThan(view.displayedMergeInset.alphaComponent,1)
        strip.setTerminalMergeTarget(nil)
        let alpha=view.displayedMergeInset.alphaComponent;XCTAssertGreaterThan(alpha,0)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.21))
        XCTAssertEqual(view.displayedMergeInset.alphaComponent,0);XCTAssertNil(view.layer?.animation(forKey:"tab-merge-shadow"))
        strip.setTerminalMergeTarget(target.id);ViewEntrance.devReduceMotion=true
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.025))
        XCTAssertEqual(view.displayedMergeInset.alphaComponent,1);XCTAssertNil(view.layer?.animation(forKey:"tab-merge-shadow"))
        strip.isHidden=true;XCTAssertFalse(view.isMergeTarget);XCTAssertEqual(view.displayedMergeInset.alphaComponent,0)
    }
}

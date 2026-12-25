import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class TitlebarContentBoxTests:AppControllerTestCase {
    func testFullScreenHidesSystemToolbarAboveCustomTabs() {
        let window = MainWindow(startServices:false)
        defer { window.close() }
        let proposed: NSApplication.PresentationOptions = [.fullScreen, .autoHideDock]
        let options = window.window(window, willUseFullScreenPresentationOptions:proposed)
        XCTAssertTrue(options.isSuperset(of:proposed))
        XCTAssertTrue(options.contains([.autoHideToolbar, .autoHideMenuBar]))
        XCTAssertFalse(window.strip.isHiddenOrHasHiddenAncestor)
    }
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    func testPublicTitlebarCentersTabsAndControlsAboveItsOnePointBottomBorder() throws {
        let old=Theme.appThemeID,mode=Theme.mode,reduce=ViewEntrance.devReduceMotion;ViewEntrance.devReduceMotion=true
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply();ViewEntrance.devReduceMotion=reduce }
        let window=MainWindow();window.isReleasedWhenClosed=false;window.setContentSize(NSSize(width:1400,height:900))
        window.alphaValue=0;window.orderBack(nil);defer { window.close() }
        window.newTabPage()
        let root=try XCTUnwrap(window.contentView),bar=try XCTUnwrap(window.strip.superview as? WindowChromeBar)
        let original=window.tabs,active=window.tabs[window.selTab],strip=window.strip
        for skin in ["harbor-light","midnight-slate"] {
            Theme.appThemeID=skin;Theme.mode=AppTheme.for(skin).isDark ? .dark:.light;Theme.reapply()
            for width:CGFloat in [1400,640,1400] {
                window.setContentSize(NSSize(width:width,height:900))
                for _ in 0..<4 { root.layoutSubtreeIfNeeded() }
                XCTAssertEqual(root.bounds.size,NSSize(width:width,height:900))
                XCTAssertEqual(bar.bounds.height,52)
                XCTAssertEqual(strip.frame.minY,1);XCTAssertEqual(strip.frame.height,51)
                XCTAssertEqual(strip.frame.maxY,bar.bounds.maxY)
                XCTAssertEqual(bar.bell.frame.midY,26.5)
                XCTAssertEqual(bar.bell.frame.midY,strip.frame.midY)
                let cells=all(strip).compactMap { $0 as? TabCell }.filter { !$0.isHiddenOrHasHiddenAncestor }
                XCTAssertFalse(cells.isEmpty)
                for cell in cells {
                    let rect=bar.convert(cell.bounds,from:cell)
                    XCTAssertEqual(bar.bounds.maxY-rect.maxY,8.5,accuracy:0.01)
                    XCTAssertEqual(rect.height,34,accuracy:0.01)
                }
                let cell=try XCTUnwrap(cells.first { $0.accessibilityIdentifier()=="tab-"+active.id.uuidString })
                let local=try XCTUnwrap(TabItemLayout(rect:cell.bounds,hasDot:false,closable:true).close)
                let close=bar.convert(local,from:cell)
                XCTAssertEqual(bar.bounds.maxY-close.maxY,17,accuracy:0.01)
                XCTAssertEqual(close.size,NSSize(width:17,height:17))
                XCTAssertTrue(WindowOverlay.hit(in:window,at:cell.convert(NSPoint(x:local.midX,y:local.midY),to:nil)) === cell)
                XCTAssertEqual(window.tabs.count,original.count)
                for (before,after) in zip(original,window.tabs) { XCTAssertTrue(before === after) }
                XCTAssertTrue(window.tabs[window.selTab] === active)
            }
        }
    }
}

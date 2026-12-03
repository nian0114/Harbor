import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SplitButtonSkinTests:XCTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func pixel(_ view:NSView,x:Int,y:Int) throws -> [Int] {
        let canvas=try XCTUnwrap(UICaptureBitmap(width:Int(view.bounds.width),height:Int(view.bounds.height)))
        canvas.paint(view,in:view.bounds)
        let image=try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(canvas.png)))
        var value=[Int](repeating:0,count:4);image.getPixel(&value,atX:x,y:y);return value
    }
    func testRetainedHostsAndSharedSplitPaintOnePointSemanticSeamAcrossAllSkins() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        let page=HostsPage(frame:NSRect(x:0,y:0,width:1200,height:848));page.layoutSubtreeIfNeeded()
        let hostsDivider=try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="hosts-split-divider" })
        let main=try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="hosts-new" } as? HBtn)
        let dropdown=try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="hosts-import" } as? HBtn)
        let shared=VSplit(L("新建转发"),icon:"plus");shared.size();shared.layoutSubtreeIfNeeded()
        let sharedDivider=try XCTUnwrap(shared.subviews.first { !($0 is NSButton) })
        var fired=0;shared.main.onTap={ fired+=1 }
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark : .light;Theme.reapply()
            for divider in [hostsDivider,sharedDivider] {
                XCTAssertEqual(divider.bounds.width,1)
                let rgb=try pixel(divider,x:0,y:Int(divider.bounds.midY))
                let want=skin.color("line-strong")
                for (actual,expected) in zip(rgb.prefix(3),[want.r,want.g,want.b]) { XCTAssertEqual(Double(actual),expected*255,accuracy:1.1,skin.id) }
            }
            XCTAssertTrue(main.target === page);XCTAssertTrue(dropdown.target === page)
            XCTAssertNotEqual(main.action,dropdown.action)
            XCTAssertLessThanOrEqual(shared.main.frame.maxX,shared.dd.frame.minX)
            shared.main.performClick(nil)
        }
        XCTAssertEqual(fired,6)
    }
}

import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class E2eeContentBoxTests:XCTestCase {
    private final class ActionTarget:NSObject {
        var calls=0
        @objc func run() { calls += 1 }
    }
    func testBorderBoxSurvivesWrapResizeAndRetainsTheAction() throws {
        let target=ActionTarget(),banner=E2eeBannerView(title:L("端到端加密同步已开启 — 服务端零知识"),
            subtitle:String(repeating:"Actual encryption detail ",count:10),actionTitle:L("恢复码"),target:target,action:#selector(ActionTarget.run))
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:800),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;defer { window.close() }
        banner.translatesAutoresizingMaskIntoConstraints=false;window.contentView!.addSubview(banner)
        let width=banner.widthAnchor.constraint(equalToConstant:560)
        NSLayoutConstraint.activate([width,banner.leadingAnchor.constraint(equalTo:window.contentView!.leadingAnchor),banner.topAnchor.constraint(equalTo:window.contentView!.topAnchor)])
        let row=try XCTUnwrap(banner.subviews.first as? NSStackView),button=try XCTUnwrap(row.arrangedSubviews.last as? HBtn)
        var heights:[CGFloat]=[]
        for value:CGFloat in [560,320,560] {
            width.constant=value
            for _ in 0..<4 { window.contentView!.layoutSubtreeIfNeeded() }
            XCTAssertEqual(row.frame.minX,19,accuracy:0.01)
            XCTAssertEqual(banner.bounds.maxX-row.frame.maxX,19,accuracy:0.01)
            XCTAssertEqual(row.frame.minY,15,accuracy:0.01)
            XCTAssertEqual(banner.bounds.maxY-row.frame.maxY,15,accuracy:0.01)
            XCTAssertEqual(row.spacing,12)
            let buttonRect=banner.convert(button.bounds,from:button)
            XCTAssertGreaterThanOrEqual(buttonRect.minX,row.frame.minX)
            XCTAssertEqual(buttonRect.maxX,banner.bounds.maxX-19,accuracy:0.01)
            XCTAssertEqual(row.arrangedSubviews.first?.bounds.size,NSSize(width:26,height:26))
            XCTAssertTrue(row.arrangedSubviews.last === button);button.performClick(nil)
            heights.append(banner.bounds.height)
        }
        XCTAssertGreaterThan(heights[1],heights[0]);XCTAssertEqual(heights[0],heights[2]);XCTAssertEqual(target.calls,3)
    }
}

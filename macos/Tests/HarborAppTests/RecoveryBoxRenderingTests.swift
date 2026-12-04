import AppKit
import HarborKit
import XCTest
@testable import Harbor
final class RecoveryBoxRenderingTests:XCTestCase {
    func testPublicFixtureWordsUseTheBrowserBorderBoxAndVisibleBaselineAfterRefill() throws {
        let old=Theme.appThemeID,mode=Theme.mode
        defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        Theme.appThemeID="harbor-light";Theme.mode = .light;Theme.reapply()
        let words="harbor maple tunnel velvet cipher anchor quartz relay socket beacon velvet harbor falcon cipher meadow tunnel anchor quartz socket beacon maple falcon meadow velvet".split(separator:" ").map(String.init)
        let root=NSView(frame:NSRect(x:0,y:0,width:1400,height:900)),box=RecoveryWordBox(frame:.zero)
        root.wantsLayer=true;root.layer?.hbBg="content";root.addSubview(box);box.translatesAutoresizingMaskIntoConstraints=false
        NSLayoutConstraint.activate([box.widthAnchor.constraint(equalToConstant:476),box.leadingAnchor.constraint(equalTo:root.leadingAnchor),box.topAnchor.constraint(equalTo:root.topAnchor)])
        for clear in [false,true] {
            if clear { box.setWords([]);XCTAssertEqual(box.label.stringValue,"") };box.setWords(words)
            for _ in 0..<5 { root.layoutSubtreeIfNeeded() }
            XCTAssertEqual(box.bounds.height,126)
            let label=box.label.alignmentRect(forFrame:box.label.frame)
            XCTAssertEqual(label,NSRect(x:13,y:13,width:450,height:100))
            XCTAssertTrue(box.label.isSelectable)
            XCTAssertEqual(SyncKit.splitWords(box.label.stringValue),words)
            let backdrop=NSView(frame:root.bounds);backdrop.wantsLayer=true;backdrop.layer?.hbBg="content"
            let image=try XCTUnwrap(UICaptureBitmap(width:1400,height:900));image.paint(backdrop,in:root.bounds)
            image.paint(box,in:NSRect(x:80,y:900-80-box.bounds.height,width:box.bounds.width,height:box.bounds.height))
            let bitmap=try XCTUnwrap(NSBitmapImageRep(data:try XCTUnwrap(image.png)))
            var background=[Int](repeating:0,count:bitmap.samplesPerPixel);bitmap.getPixel(&background,atX:100,y:90)
            var firstInk=119,pixel=background
            for y in 93..<119 { for x in 100..<530 {
                bitmap.getPixel(&pixel,atX:x,y:y)
                if zip(pixel.prefix(3),background.prefix(3)).map({abs($0-$1)}).max()!>40 { firstInk=min(firstInk,y) }
            } }
            XCTAssertEqual(firstInk,100,"Actual visible recovery words must use the frozen browser baseline")
        }
    }
}

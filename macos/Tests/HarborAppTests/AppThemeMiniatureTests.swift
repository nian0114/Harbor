import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class AppThemeMiniatureTests: XCTestCase {
    private final class BackingScaleWindow: NSWindow {
        var scale: CGFloat = 1
        override var backingScaleFactor: CGFloat { scale }
    }
    private func image(_ view: NSView) throws -> NSBitmapImageRep {
        let canvas = try XCTUnwrap(UICaptureBitmap(width: Int(view.bounds.width), height: Int(view.bounds.height)))
        canvas.paint(view, in: view.bounds)
        return try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
    }
    private func color(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) throws -> NSColor {
        var pixel = [Int](repeating: 0, count: 4)
        image.getPixel(&pixel, atX: x, y: y)
        return NSColor(srgbRed: CGFloat(pixel[0])/255, green: CGFloat(pixel[1])/255,
                       blue: CGFloat(pixel[2])/255, alpha: CGFloat(pixel[3])/255)
    }
    private func assertColor(_ image: NSBitmapImageRep, x: Int, y: Int, expected: NSColor,
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let got = try color(image,x,y), want = try XCTUnwrap(expected.usingColorSpace(.sRGB))
        XCTAssertEqual(got.redComponent,want.redComponent,accuracy: 2.1/255,file:file,line:line)
        XCTAssertEqual(got.greenComponent,want.greenComponent,accuracy: 2.1/255,file:file,line:line)
        XCTAssertEqual(got.blueComponent,want.blueComponent,accuracy: 2.1/255,file:file,line:line)
    }
    private func over(_ fg: NSColor, alpha: CGFloat, _ bg: NSColor) -> NSColor {
        let a = fg.usingColorSpace(.sRGB)!, b = bg.usingColorSpace(.sRGB)!
        return NSColor(srgbRed: a.redComponent*alpha+b.redComponent*(1-alpha),
                       green: a.greenComponent*alpha+b.greenComponent*(1-alpha),
                       blue: a.blueComponent*alpha+b.blueComponent*(1-alpha), alpha: 1)
    }
    func testAllSixPreviewsPaintTrafficThreeSidebarLinesAndFourHostIcons() throws {
        let previous = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = previous; Theme.mode = mode; Theme.reapply() }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            let card = AppearanceAppThemeButton(skin: skin)
            card.frame = NSRect(x: 0,y: 0,width: 360,height: 106)
            let bitmap = try image(card)
            for (x,hex) in [(18,0xff5f57),(25,0xfebc2e),(32,0x28c840)] {
                try assertColor(bitmap,x:x,y:17,expected:over(Theme.RGBA(UInt32(hex)).color,alpha:0.75,skin.color("titlebar").color))
            }
            try assertColor(bitmap,x:20,y:31,expected:over(skin.color("blue").color,alpha:0.75,skin.color("sidebar").color))
            for y in [38,45] {
                try assertColor(bitmap,x:20,y:y,expected:over(skin.color("text").color,alpha:0.25,skin.color("sidebar").color))
            }
            for (x,y,ink) in [(105,37,skin.color("blue").color),
                              (230,37,Theme.RGBA(0xe95420).color),
                              (105,55,Theme.RGBA(0x22a06b).color),
                              (230,55,Theme.RGBA(0xf0a13a).color)] {
                try assertColor(bitmap,x:x,y:y,expected:ink)
            }
            try assertColor(bitmap,x:200,y:9,expected:over(NSColor(srgbRed:128/255,green:128/255,blue:128/255,alpha:1),alpha:0.22,Theme.card.color))
        }
    }

    func testDescriptionIsPaintedForEveryUnselectedThemeAndExposedToAccessibility() throws {
        let tags = [L("默认 · 海港青"),L("全浅色"),L("暖浅色"),L("暗色"),L("暗灰"),L("护眼暗绿")]
        for (skin,tag) in zip(AppTheme.all,tags) {
            let card = AppearanceAppThemeButton(skin:skin)
            card.frame = NSRect(x:0,y:0,width:360,height:106); card.state = .off
            XCTAssertEqual(card.intrinsicContentSize.height,106)
            XCTAssertTrue(card.accessibilityLabel()?.contains(tag) == true)
            let bitmap = try image(card), background = try XCTUnwrap(Theme.card.color.usingColorSpace(.sRGB))
            var ink = 0
            for y in 80..<98 { for x in 260..<351 {
                let value = try color(bitmap,x,y)
                if abs(value.redComponent-background.redComponent)>0.05
                    || abs(value.greenComponent-background.greenComponent)>0.05
                    || abs(value.blueComponent-background.blueComponent)>0.05 { ink += 1 }
            } }
            XCTAssertGreaterThan(ink,8,skin.id)
        }
    }

    func testMovingBetweenBackingScalesKeepsThePreview64PointsAndResolvesTheCSSBorderBox() throws {
        let card = AppearanceAppThemeButton(skin: AppTheme.all[0])
        let window = BackingScaleWindow(contentRect: NSRect(x:0,y:0,width:360,height:120),
                                        styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = card
        defer { window.close() }
        for (scale,height,inset) in [(CGFloat(1),CGFloat(106),CGFloat(9)),(2,106.5,9.5),(1,106,9)] {
            window.scale = scale; card.viewDidChangeBackingProperties()
            XCTAssertEqual(card.intrinsicContentSize.height,height)
            XCTAssertEqual(card.previewRect.height,64)
            XCTAssertEqual(card.previewRect.minX,inset)
            XCTAssertEqual(card.previewRect.width,360-2*inset)
        }
    }

    func testBackingScaleChangeReflowsRetainedGridWithFractionalMetadataHeight() throws {
        let window = BackingScaleWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),
                                        styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let cards = AppTheme.all.map(AppearanceAppThemeButton.init(skin:))
        let grid = AppearanceAppThemeGrid(buttons:cards)
        grid.translatesAutoresizingMaskIntoConstraints = true
        grid.frame = NSRect(x:20,y:20,width:1120,height:300)
        window.contentView!.addSubview(grid)
        let height = try XCTUnwrap(grid.constraints.first { $0.firstAttribute == .height && $0.secondItem == nil })
        for (scale,rowHeight) in [(CGFloat(1),CGFloat(106)),(2,106.5),(1,106)] {
            window.scale = scale
            cards.forEach { $0.viewDidChangeBackingProperties() }
            grid.layoutSubtreeIfNeeded()
            XCTAssertEqual(height.constant,2*rowHeight+10)
            XCTAssertTrue(zip(cards,grid.subviews).allSatisfy { $0 === $1 })
            XCTAssertTrue(cards.allSatisfy { $0.frame.height == rowHeight })
            XCTAssertEqual(cards[3].frame.minY,rowHeight+10)
        }
    }
}

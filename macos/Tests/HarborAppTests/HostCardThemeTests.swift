import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostCardThemeTests: XCTestCase {
    func testRetainedAndReusedCardNamesRenderTheSemanticTextColorInEverySkin() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 340, height: 106))
        root.wantsLayer = true
        let card = HostCard(frame: NSRect(x: 20, y: 20, width: 300, height: 66)); root.addSubview(card)
        let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = root; window.orderFrontRegardless()
        defer { window.close() }
        var host = HostRec(id: "title-color"); host.name = "MMMMMMMM"; host.os = "ubuntu"
        card.host = host
        let name = try XCTUnwrap(card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == host.name })
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            root.layer?.backgroundColor = Theme.content.color.cgColor; Theme.reapply()
            for reused in [false, true] {
                if reused { host.id = "reused-" + skin.id; card.host = host }
                XCTAssertTrue(card.subviews.contains { $0 === name })
                XCTAssertEqual(name.textColor?.usingColorSpace(.sRGB), skin.color("text").color.usingColorSpace(.sRGB))
                let canvas = try XCTUnwrap(UICaptureBitmap(width: 340, height: 106)); canvas.paint(root, in: root.bounds)
                let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
                let frame = root.convert(name.bounds, from: name)
                let expected = [skin.color("text").r, skin.color("text").g, skin.color("text").b].map { Int(($0*255).rounded()) }
                var ink = 0
                for y in Int(root.bounds.height-frame.maxY)..<Int(root.bounds.height-frame.minY) {
                    for x in Int(frame.minX)..<Int(frame.maxX) {
                        var pixel = [Int](repeating: 0, count: 4); image.getPixel(&pixel, atX: x, y: y)
                        if Array(pixel.prefix(3)) == expected { ink += 1 }
                    }
                }
                XCTAssertGreaterThan(ink, 10, "\(skin.id), reused=\(reused): actual glyph ink must use text")
            }
        }
    }
}

import AppKit
import XCTest
import HarborKit
@testable import Harbor

private final class IconRasterView: NSView {
    let icon: NSImage
    let usesFlippedCoordinates: Bool
    init(_ icon: NSImage, flipped: Bool = false) {
        self.icon = icon; self.usesFlippedCoordinates = flipped
        super.init(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
    }
    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { usesFlippedCoordinates }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.white.setFill(); bounds.fill()
        icon.draw(in: NSRect(x: (40-icon.size.width)/2, y: (40-icon.size.height)/2,
                             width: icon.size.width, height: icon.size.height))
    }
}

final class IconRasterTests: XCTestCase {
    private func render(_ image: NSImage, flipped: Bool = false) throws -> NSBitmapImageRep {
        let view = IconRasterView(image, flipped: flipped)
        let bitmap = try XCTUnwrap(UICaptureBitmap(width: 40, height: 40))
        bitmap.paint(view, in: view.bounds)
        return try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(bitmap.png)))
    }
    private func red(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> Int {
        var pixel = [Int](repeating: 0, count: 4); image.getPixel(&pixel, atX: x, y: y); return pixel[0]
    }
    func testThirteenPointListKeepsRoundDotsAtHalfPointOrigin() throws {
        let image = try render(hbIcon("list", size: 13, tint: NSColor(srgbRed: 28.0/255, green: 35.0/255, blue: 51.0/255, alpha: 1)))
        // The 13pt image is centered at a half-point origin. Its SVG dots land
        // near x=15.6; the former NSImage cache reduced their ink to ~252/255.
        XCTAssertLessThan((12..<28).flatMap { y in (15...16).map { red(image, $0, y) } }.min()!, 220)
    }
    func testVectorImageRespectsFlippedViewCoordinates() throws {
        let icon = hbIcon("folder", size: 20, tint: .black)
        let normal = try render(icon), flipped = try render(icon, flipped: true)
        for y in 0..<40 { for x in 0..<40 {
            XCTAssertEqual(red(normal, x, y), red(flipped, x, y), "\(x),\(y)")
        } }
    }
    func testThirteenPointDownSplitHasAVisibleHorizontalDivider() throws {
        let image = try render(hbIcon("rows", size: 13, tint: .black))
        // Test the actual small Tab glyph, including its horizontal divider.
        // An absent catalog entry renders blank; substituting cols draws only
        // a vertical divider and also fails this span check.
        let span = (19...20).map { y in (17...23).filter { red(image, $0, y) < 180 }.count }.max()!
        XCTAssertGreaterThanOrEqual(span, 6)
        XCTAssertLessThan((15...17).map { red(image, 20, $0) }.min()!, 180)
        XCTAssertLessThan((23...25).map { red(image, 20, $0) }.min()!, 180)
    }
    func testReusingImageResolvesTheCurrentDynamicTint() throws {
        let previous = Theme.mode; defer { Theme.mode = previous }
        let icon = hbIcon("plus", size: 20, tint: Theme.dyn("blue"))
        Theme.mode = .light; let light = try render(icon)
        Theme.mode = .dark; let dark = try render(icon)
        XCTAssertNotEqual(red(light, 20, 20), red(dark, 20, 20))
    }
    func testInlineIconUsesInheritedPresentationAndExplicitAncestorScope() throws {
        let previous = Theme.mode
        defer { Theme.clearInheritedTextPresentation(); Theme.mode = previous }
        Theme.mode = .light
        let scope = NSView(frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        let owner = NSImageView(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
        scope.addSubview(owner)
        let icon = hbInheritedIcon("plus", size: 20, in: owner)
        let intermediate = Theme.RGBA(0xc02030)
        Theme.presentInheritedText(intermediate, toward: Theme.text)
        let inherited = try render(icon)
        let expected = try render(hbIcon("plus", size: 20, tint: intermediate.color))
        XCTAssertEqual(red(inherited, 20, 20), red(expected, 20, 20))
        scope.hbForegroundScope = "text2"
        let explicit = try render(icon)
        let expectedExplicit = try render(hbIcon("plus", size: 20, tint: Theme.text2.color))
        XCTAssertEqual(red(explicit, 20, 20), red(expectedExplicit, 20, 20))
        XCTAssertNotEqual(red(inherited, 20, 20), red(explicit, 20, 20))
        scope.hbForegroundScope = nil
        XCTAssertEqual(red(try render(icon), 20, 20), red(expected, 20, 20))
    }
}

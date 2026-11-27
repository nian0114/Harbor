import AppKit
import XCTest
import HarborKit
@testable import Harbor

private final class CaptureSwatch: NSView {
    let color: NSColor
    init(_ color: NSColor) {
        self.color = color
        super.init(frame: NSRect(x: 0, y: 0, width: 32, height: 32))
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) { color.setFill(); bounds.fill() }
}

final class UICaptureBitmapTests: XCTestCase {
    private func pixel(_ bitmap: NSBitmapImageRep, _ x: Int, _ y: Int) -> [Int] {
        var values = [Int](repeating: 0, count: 4)
        bitmap.getPixel(&values, atX: x, y: y)
        return Array(values.prefix(3))
    }

    func testCachedSwatchesKeepSourceSRGBSamplesThroughPNG() throws {
        for hex: UInt32 in [0x222939, 0x39415a, 0x0a0f1e, 0x300a24, 0x002b36, 0xf7f9fb] {
            let canvas = try XCTUnwrap(UICaptureBitmap(width: 32, height: 32))
            let view = CaptureSwatch(Theme.RGBA(hex).color)
            canvas.paint(view, in: view.bounds)
            let decoded = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
            let expected = [Int(hex >> 16 & 255), Int(hex >> 8 & 255), Int(hex & 255)]
            for (actual, target) in zip(pixel(decoded, 16, 16), expected) {
                XCTAssertEqual(Double(actual), Double(target), accuracy: 1)
            }
            XCTAssertEqual(decoded.pixelsWide, 32)
            XCTAssertEqual(decoded.pixelsHigh, 32)
            XCTAssertEqual(decoded.cgImage?.colorSpace?.name, CGColorSpace.sRGB)
        }
    }

    func testOverlayFramesKeepAppKitBottomLeftCoordinates() throws {
        let canvas = try XCTUnwrap(UICaptureBitmap(width: 32, height: 32))
        canvas.paint(CaptureSwatch(Theme.RGBA(0xff0000).color), in: NSRect(x: 0, y: 0, width: 32, height: 32))
        canvas.paint(CaptureSwatch(Theme.RGBA(0x0000ff).color), in: NSRect(x: 8, y: 20, width: 8, height: 8))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
        XCTAssertEqual(pixel(decoded, 10, 6), [0, 0, 255])
        XCTAssertEqual(pixel(decoded, 10, 26), [255, 0, 0])
    }
}

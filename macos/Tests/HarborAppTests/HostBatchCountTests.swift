import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class HostBatchCountTests: XCTestCase {
    func testDigitsStayCenteredInTheTwentyPointCapsule() throws {
        _ = NSApplication.shared
        let badge = HostBatchCountLabel(2)
        for value in ["2", "12", "128"] {
            badge.stringValue = value
            badge.frame = NSRect(x: 0, y: 0, width: max(20, badge.intrinsicContentSize.width+12), height: 20)
            badge.layoutSubtreeIfNeeded()
            let capture = try XCTUnwrap(UICaptureBitmap(width: Int(ceil(badge.bounds.width)), height: 20))
            capture.paint(badge, in: badge.bounds)
            let image = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(capture.png)))
            var top = 20, bottom = -1, left = image.pixelsWide, right = -1
            var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
            for y in 0..<20 { for x in 0..<image.pixelsWide {
                image.getPixel(&pixel, atX: x, y: y)
                if pixel[0] > 220 && pixel[1] > 220 && pixel[2] > 220 && pixel.last! > 220 {
                    top = min(top, y); bottom = max(bottom, y); left = min(left, x); right = max(right, x)
                }
            } }
            XCTAssertGreaterThan(bottom, top, value)
            XCTAssertEqual(CGFloat(top+bottom+1)/2, 10, accuracy: 1, value)
            XCTAssertEqual(CGFloat(left+right+1)/2, badge.bounds.midX, accuracy: 1, value)
            XCTAssertEqual(badge.alignmentRect(forFrame: badge.frame), badge.frame)
        }
    }
}

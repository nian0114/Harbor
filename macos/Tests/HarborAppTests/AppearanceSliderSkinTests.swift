import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class AppearanceSliderSkinTests: XCTestCase {
    func testRetainedNativeSliderPaintsCurrentSkinTrackAndThumb() throws {
        let skin = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply() }
        let slider = appearanceSlider(value: 0, min: 0, max: 10)
        slider.frame = NSRect(x: 0, y: 0, width: 300, height: 21)
        for app in AppTheme.all {
            Theme.appThemeID = app.id; Theme.mode = app.isDark ? .dark : .light; Theme.reapply()
            let canvas = try XCTUnwrap(UICaptureBitmap(width: 300, height: 21))
            canvas.paint(slider, in: slider.bounds)
            let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
            for (x, color) in [(8, app.color("card")), (289, app.color("accent-2"))] {
                var pixel = [Int](repeating: 0, count: 4); image.getPixel(&pixel, atX: x, y: 10)
                for (actual, expected) in zip(pixel.prefix(3), [color.r, color.g, color.b]) {
                    XCTAssertEqual(Double(actual)/255, expected, accuracy: 3.0/255, app.id)
                }
                XCTAssertEqual(pixel[3], 255)
            }
        }
    }
    func testRestyledSliderKeepsNativeStepLimitsAndAccessibilityActions() {
        let slider = appearanceSlider(value: 13, min: 10, max: 20)
        slider.numberOfTickMarks = 11; slider.allowsTickMarkValuesOnly = true; slider.isContinuous = true
        XCTAssertTrue(slider.accessibilityPerformIncrement()); XCTAssertEqual(slider.doubleValue, 14)
        XCTAssertTrue(slider.accessibilityPerformDecrement()); XCTAssertEqual(slider.doubleValue, 13)
        slider.doubleValue = 20
        XCTAssertTrue(slider.accessibilityPerformIncrement()); XCTAssertEqual(slider.doubleValue, 20)
        slider.doubleValue = 10
        XCTAssertTrue(slider.accessibilityPerformDecrement()); XCTAssertEqual(slider.doubleValue, 10)
    }
}

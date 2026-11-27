import AppKit
import XCTest
@testable import HarborKit

final class ThemeColorSpaceTests: XCTestCase {
    func testWebPaletteComponentsRemainUnchangedInSRGB() throws {
        for palette in [Theme.light, Theme.dark] {
            for (name, rgba) in palette {
                let color = try XCTUnwrap(rgba.color.usingColorSpace(.sRGB))
                XCTAssertEqual(color.redComponent, rgba.r, accuracy: 0.00001, name)
                XCTAssertEqual(color.greenComponent, rgba.g, accuracy: 0.00001, name)
                XCTAssertEqual(color.blueComponent, rgba.b, accuracy: 0.00001, name)
                XCTAssertEqual(color.alphaComponent, rgba.a, accuracy: 0.00001, name)
            }
        }
    }

    func testTerminalColorsSurviveSRGBRasterAndPNGEncoding() throws {
        let colors = [Theme.titlebar, Theme.titlebarTab] + TermTheme.all.flatMap { [$0.bg, $0.cursor, $0.dim] }
        for rgba in colors {
            let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16,
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            rgba.color.setFill()
            NSRect(x: 0, y: 0, width: 16, height: 16).fill()
            NSGraphicsContext.restoreGraphicsState()
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
            let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            let decoded = try XCTUnwrap(NSBitmapImageRep(data: png))
            // Inspect encoded samples, not colorAt(), which applies AppKit's
            // color-object interpretation to the decoded bitmap again.
            var pixel = [Int](repeating: 0, count: 4)
            decoded.getPixel(&pixel, atX: 8, y: 8)
            for (actual, expected) in zip(pixel.prefix(3), [rgba.r, rgba.g, rgba.b]) {
                XCTAssertEqual(Double(actual), (expected * 255).rounded(), accuracy: 1)
            }
        }
    }

    func testDynamicColorPreservesDarkPaletteAndAlpha() throws {
        let previous = Theme.mode
        defer { Theme.mode = previous }
        for mode in [Theme.Mode.light, .dark] {
            Theme.mode = mode
            let color = try XCTUnwrap(Theme.dyn("titlebar").usingColorSpace(.sRGB))
            let expected = Theme.c("titlebar")
            XCTAssertEqual(color.redComponent, expected.r, accuracy: 0.00001)
            XCTAssertEqual(color.greenComponent, expected.g, accuracy: 0.00001)
            XCTAssertEqual(color.blueComponent, expected.b, accuracy: 0.00001)
        }
        let translucent = try XCTUnwrap(Theme.RGBA(0x3fd97f, 0.30).color.usingColorSpace(.sRGB))
        XCTAssertEqual(translucent.alphaComponent, 0.30, accuracy: 0.00001)
    }
}

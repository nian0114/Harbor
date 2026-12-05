import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class FormFocusOverflowTests: XCTestCase {
    func testCornerSetupAndChangesKeepFocusSpreadOutsideTheInput() throws {
        guard #available(macOS 14, *) else { throw XCTSkip("NSView clipping flag requires macOS14") }
        let surface = formField(NSTextField(string: "retained"))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 220),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let group = formLabeledGroup("Field", input: surface)
        group.frame = NSRect(x: 30, y: 50, width: 260, height: group.fittingSize.height)
        window.contentView!.addSubview(group)
        for radius: CGFloat in [8, 10, 6, 8] {
            surface.focusCornerRadius = radius
            for _ in 0..<3 { window.contentView!.layoutSubtreeIfNeeded() }
            XCTAssertFalse(surface.clipsToBounds)
            XCTAssertFalse(try XCTUnwrap(surface.layer).masksToBounds)
            XCTAssertEqual(surface.layer?.cornerRadius, radius)
            let halo = try XCTUnwrap(surface.layer?.sublayers?.first { $0.borderWidth == 3 })
            XCTAssertEqual(halo.cornerRadius, radius + 3)
            XCTAssertEqual(surface.bounds.height, 36)
        }
    }

    func testFocusedHaloActuallyPaintsThreePixelsOutsideTheSurfaceAcrossSkins() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, appearance = NSApp.appearance
        defer { Theme.appThemeID = skin; Theme.mode = mode; NSApp.appearance = appearance; Theme.reapply() }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light
            NSApp.appearance = NSAppearance(named: skin.isDark ? .darkAqua : .aqua); Theme.reapply()
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 220))
            root.wantsLayer = true; root.layer?.hbBg = "content"
            let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = root
            defer { window.close() }
            let field = NSTextField(string: "fixture"), surface = formField(field)
            surface.frame = NSRect(x: 30, y: 50, width: 260, height: 36); root.addSubview(surface)
            XCTAssertTrue(window.makeFirstResponder(field)); window.update()
            root.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(UICaptureBitmap(width: 400, height: 220))
            root.effectiveAppearance.performAsCurrentDrawingAppearance { bitmap.paint(root, in: root.bounds) }
            let png = try XCTUnwrap(bitmap.png), image = try XCTUnwrap(NSBitmapImageRep(data: png))
            XCTAssertEqual(image.bitsPerSample, 8); XCTAssertGreaterThanOrEqual(image.samplesPerPixel, 3)
            let ring = Theme.c("accent-ring"), background = Theme.c("content")
            let expected = [ring.r * ring.a + background.r * (1-ring.a),
                            ring.g * ring.a + background.g * (1-ring.a),
                            ring.b * ring.a + background.b * (1-ring.a)]
            func assertPixel(_ x: Int, _ y: Int, _ rgb: [Double], file: StaticString = #filePath, line: UInt = #line) throws {
                // Compare encoded sRGB bytes. colorAt creates a calibrated
                // NSColor whose subsequent conversion alters these samples.
                var samples = [UInt](repeating: 0, count: image.samplesPerPixel)
                image.getPixel(&samples, atX: x, y: y)
                for (actual, target) in zip(samples.prefix(3), rgb) {
                    XCTAssertEqual(Double(actual), target * 255, accuracy: 1.1, skin.id, file: file, line: line)
                }
            }
            for spread in 1...3 {
                try assertPixel(160, 134-spread, expected)
                try assertPixel(30-spread, 152, expected)
            }
            try assertPixel(160, 130, [background.r, background.g, background.b])
            XCTAssertEqual(field.stringValue, "fixture"); XCTAssertTrue(surface.isInputFocused)
        }
    }
}

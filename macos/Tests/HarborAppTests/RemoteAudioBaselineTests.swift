import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class RemoteAudioBaselineTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testDescriptionInkUsesTheActualBrowserBaselineOnEveryWrappedLine() throws {
        let language = (Lang.appliedChoice, Lang.activeCode, Lang.table)
        let skin = Theme.appThemeID, mode = Theme.mode, appearance = NSApp.appearance
        defer {
            Lang.apply(language.0.rawValue, preferredLanguages: [language.1], enTable: language.2)
            Theme.appThemeID = skin; Theme.mode = mode; NSApp.appearance = appearance; Theme.reapply()
        }
        Theme.appThemeID = "harbor-light"; Theme.mode = .light
        NSApp.appearance = NSAppearance(named: .aqua); Theme.reapply()
        let build = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        let bundle = try XCTUnwrap(Bundle(url: build.appendingPathComponent("Harbor.app")))
        // Independent Chrome Range/baseline-marker and1x ink measurements.
        // The box coordinates are relative to the description's alignment rect.
        for (code, width, expected) in [
            ("en", 474, NSRect(x: 1, y: 2, width: 324, height: 11)),
            ("en", 274, NSRect(x: 0, y: 2, width: 219, height: 22)),
            ("en", 234, NSRect(x: 1, y: 2, width: 182, height: 22)),
            ("zh_CN", 474, NSRect(x: 0, y: 2, width: 218, height: 11)),
            ("zh_CN", 274, NSRect(x: 0, y: 2, width: 218, height: 11)),
            ("zh_CN", 234, NSRect(x: 0, y: 2, width: 184, height: 27))] {
            Lang.apply(code, bundle: bundle)
            let editor = RemoteSettingsEditor(session: true)
            let root = NSView(frame: NSRect(x: 0, y: 0, width: 520, height: 900))
            root.wantsLayer = true; root.layer?.hbBg = "content"; root.addSubview(editor)
            let window = NSWindow(contentRect: root.bounds, styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; window.contentView = root
            defer { window.close() }
            for _ in 0..<5 {
                editor.frame = NSRect(x: 20, y: 20, width: CGFloat(width), height: editor.requiredHeight)
                editor.layoutSubtreeIfNeeded()
            }
            let label = try XCTUnwrap(all(editor).first { $0.accessibilityIdentifier() == "rd-audio-detail" } as? NSTextField)
            let rect = root.convert(label.alignmentRect(forFrame: label.frame), from: label.superview)
            let bitmap = try XCTUnwrap(UICaptureBitmap(width: 520, height: 900))
            root.effectiveAppearance.performAsCurrentDrawingAppearance { bitmap.paint(root, in: root.bounds) }
            let image = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(bitmap.png)))
            var background = [Int](repeating: 0, count: 4); image.getPixel(&background, atX: 0, y: 0)
            var points: [NSPoint] = []
            for y in 0..<Int(rect.height) { for x in 0..<Int(rect.width) {
                var pixel = [Int](repeating: 0, count: 4)
                image.getPixel(&pixel, atX: Int(rect.minX)+x, y: Int(root.bounds.height-rect.maxY)+y)
                if zip(pixel.prefix(3), background.prefix(3)).contains(where: { abs($0-$1)>16 }) {
                    points.append(NSPoint(x: x, y: y))
                }
            } }
            let minX = try XCTUnwrap(points.map(\.x).min()), minY = try XCTUnwrap(points.map(\.y).min())
            let maxX = try XCTUnwrap(points.map(\.x).max())+1, maxY = try XCTUnwrap(points.map(\.y).max())+1
            XCTAssertEqual(minY, expected.minY, "\(code), \(width)pt: first-line ink")
            XCTAssertEqual(maxY, expected.maxY, "\(code), \(width)pt: last-line ink")
            // Horizontal antialiasing threshold can differ by one pixel;
            // that is separate from the verified vertical baseline correction.
            XCTAssertEqual(minX, expected.minX, accuracy: 1)
            XCTAssertEqual(maxX, expected.maxX, accuracy: 1)
        }
    }
}

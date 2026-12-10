import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class CustomTextSelectionTests: XCTestCase {
    private let message = "\u{79c1}\u{94a5}\u{5728}\u{672c}\u{673a}\u{52a0}\u{5bc6}\u{5b58}\u{50a8} macOS Keychain; encrypted sync (FR-11)."

    private func labels() -> [NSTextField] {
        let hint = vHintBox(message).subviews.compactMap { $0 as? NSTextField }.first!
        let rounded = vWrappedLabel(message, font: .systemFont(ofSize: 12), token: "text3")
        rounded.usesRoundedTextBaseline = true
        return [hint, rounded, VMenuTypography.label(message, token: "text")]
    }

    /// Paint only the control's glyph pass, excluding the native field editor
    /// subview. Once selection begins, all visible ink must come from the editor.
    private func glyphInk(_ label: NSTextField) throws -> Int {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
            pixelsWide: Int(ceil(label.bounds.width)), pixelsHigh: Int(ceil(label.bounds.height)),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let graphics = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        graphics.cgContext.clear(label.bounds)
        label.draw(label.bounds)
        graphics.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return ink(in: bitmap)
    }

    private func ink(in bitmap: NSBitmapImageRep) -> Int {
        var ink = 0, pixel = [Int](repeating: 0, count: 4)
        for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide {
            bitmap.getPixel(&pixel, atX: x, y: y)
            if pixel[3] > 20 { ink += 1 }
        } }
        return ink
    }

    private func fixture(_ body: (NSWindow, NSView) throws -> Void) rethrows {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 240),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = window.contentView!
        root.wantsLayer = true
        defer { window.makeFirstResponder(nil); window.close() }
        try body(window, root)
    }

    func testSelectingCustomTextHandsOffGlyphsAndPreservesNativeCopy() throws {
        try fixture { window, root in
            for label in labels() {
                label.removeFromSuperview()
                label.frame = NSRect(x: 12, y: 20, width: 680, height: 80)
                root.addSubview(label)
                XCTAssertTrue(label.isSelectable)
                XCTAssertGreaterThan(try glyphInk(label), 20)

                label.selectText(nil)
                let editor = try XCTUnwrap(label.currentEditor() as? NSTextView)
                XCTAssertFalse(editor.isEditable)
                for range in [NSRange(location: 3, length: 12), NSRange(location: 0, length: 0),
                              NSRange(location: 0, length: (message as NSString).length)] {
                    editor.setSelectedRange(range)
                    XCTAssertEqual(try glyphInk(label), 0,
                        "\(type(of: label)) must not paint a second baseline behind the editor")
                    if range.length > 0 {
                        let pasteboard = NSPasteboard.withUniqueName()
                        defer { pasteboard.releaseGlobally() }
                        let types = editor.writablePasteboardTypes
                        pasteboard.declareTypes(types, owner: nil)
                        XCTAssertTrue(editor.writeSelection(to: pasteboard, types: types))
                        XCTAssertEqual(pasteboard.string(forType: .string), (message as NSString).substring(with: range))
                    }
                }
                // The editor really paints text; suppressing both painters
                // would hide the symptom but lose the selected content.
                editor.setSelectedRange(NSRange(location: 0, length: 0))
                let image = try XCTUnwrap(UICaptureBitmap(width: 680, height: 80))
                image.paint(editor, in: editor.bounds)
                let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.png)))
                XCTAssertGreaterThan(ink(in: bitmap), 20)
                XCTAssertTrue(window.makeFirstResponder(nil))
                XCTAssertNil(label.currentEditor())
                XCTAssertGreaterThan(try glyphInk(label), 20)
                XCTAssertEqual(label.stringValue, message)
                label.removeFromSuperview()
            }
        }
    }

    func testSelectionRemainsSingleDuringResizeAndThemeRefresh() throws {
        let skin = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply() }
        try fixture { window, root in
            for label in labels() {
                label.removeFromSuperview()
                label.frame = NSRect(x: 12, y: 20, width: 680, height: 140)
                root.addSubview(label)
                label.selectText(nil)
                for theme in ["harbor-light", "midnight-slate"] {
                    Theme.appThemeID = theme
                    Theme.mode = AppTheme.for(theme).isDark ? .dark : .light
                    Theme.reapply()
                    for width: CGFloat in [680, 220, 410, 680] {
                        label.setFrameSize(NSSize(width: width, height: 140))
                        root.layoutSubtreeIfNeeded()
                        let editor = try XCTUnwrap(label.currentEditor() as? NSTextView)
                        editor.setSelectedRange(NSRange(location: 0, length: (message as NSString).length))
                        XCTAssertEqual(editor.string, message)
                        XCTAssertEqual(try glyphInk(label), 0)
                    }
                }
                XCTAssertTrue(window.makeFirstResponder(nil))
                XCTAssertGreaterThan(try glyphInk(label), 20)
                label.removeFromSuperview()
            }
        }
    }
}

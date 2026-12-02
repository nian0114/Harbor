import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SkinControlColorTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func image(_ view: NSView) throws -> NSBitmapImageRep {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data: nil, width: Int(view.bounds.width), height: Int(view.bounds.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(Theme.card.color.cgColor)
        context.fill(view.bounds)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: view.isFlipped)
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        return NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
    }
    private func check(_ image: NSBitmapImageRep, x: Int, y: Int, color: Theme.RGBA, over: Theme.RGBA, file: StaticString = #filePath, line: UInt = #line) throws {
        // Read the encoded sRGB channels; colorAt's calibrated NSColor would
        // apply a second ColorSync transform to these already tagged samples.
        var pixel = [Int](repeating: 0, count: 4)
        image.getPixel(&pixel, atX: x, y: y)
        let alpha = color.a
        for (actual, foreground, background) in [(Double(pixel[0])/255, color.r, over.r), (Double(pixel[1])/255, color.g, over.g), (Double(pixel[2])/255, color.b, over.b)] {
            XCTAssertEqual(actual, foreground * alpha + background * (1-alpha), accuracy: 1.1/255, file: file, line: line)
        }
    }

    func testRetainedQuickCardAndSftpHoverUseTheCurrentSkinInActualDrawing() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; ViewEntrance.devReduceMotion = reduced; Theme.reapply() }
        ViewEntrance.devReduceMotion = true
        let page = NewTabPage(store: HostStore(vault: nil))
        let quick = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "new-tab-local" })
        quick.frame = NSRect(x: 0, y: 0, width: 300, height: 68)
        let target = SftpHostRow(.init(id: nil, name: "Local", subtitle: "Fixture", group: "", os: "local"))
        target.frame = NSRect(x: 0, y: 0, width: 300, height: 30)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        quick.mouseEntered(with: event); target.mouseEntered(with: event)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            let card = skin.color("card")
            let quickImage = try image(quick), targetImage = try image(target)
            try check(quickImage, x: 0, y: 34, color: skin.color("accent-border"), over: card)
            try check(quickImage, x: 18, y: 34, color: skin.color("accent-soft"), over: card)
            try check(targetImage, x: 0, y: 15, color: skin.color("line-strong"), over: card)
            XCTAssertEqual(quick.frame.size, NSSize(width: 300, height: 68))
            XCTAssertEqual(target.frame.size, NSSize(width: 300, height: 30))
        }
    }

    func testFocusedFieldKeepsEditingAndResolvesRingWhileSuppressedSearchStaysSuppressed() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 200), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let field = VField(placeholder: "Fixture", width: 240)
        field.frame.origin = NSPoint(x: 20, y: 30); window.contentView!.addSubview(field)
        field.entry.stringValue = "Retained text"; window.makeFirstResponder(field.entry)
        let editor = try XCTUnwrap(field.entry.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 3, length: 4))
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: window)
        let halo = try XCTUnwrap(field.layer?.sublayers?.first { $0.borderWidth == 3 })
        let suppressed = ModalFieldBox(frame: .zero); suppressed.focusRingAlpha = 0
        let hiddenHalo = try XCTUnwrap(suppressed.layer?.sublayers?.first { $0.borderWidth == 3 })
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            XCTAssertEqual(halo.borderColor, skin.color("accent-ring").color.cgColor)
            XCTAssertFalse(halo.isHidden); XCTAssertEqual(halo.borderWidth, 3)
            XCTAssertEqual(hiddenHalo.borderColor?.alpha, 0)
            XCTAssertTrue(field.entry.currentEditor() === editor)
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 3, length: 4))
            XCTAssertEqual(field.entry.stringValue, "Retained text")
        }
    }
}

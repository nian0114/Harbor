import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SftpPickerArrowHoverTests: AppControllerTestCase {
    private func paint(_ row: SftpHostRow) throws -> NSBitmapImageRep {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil,
            pixelsWide: Int(row.bounds.width * 2), pixelsHigh: 60, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context; context.cgContext.scaleBy(x: 2, y: 2)
        row.draw(row.bounds)
        return bitmap
    }
    private func closestArrowInk(_ bitmap: NSBitmapImageRep, to target: NSColor) throws -> CGFloat {
        let expected = try XCTUnwrap(target.usingColorSpace(.sRGB))
        var error = CGFloat.greatestFiniteMagnitude
        for y in 17..<43 { for x in (bitmap.pixelsWide - 44)..<(bitmap.pixelsWide - 18) {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.5 else { continue }
            error = min(error, abs(color.redComponent - expected.redComponent)
                + abs(color.greenComponent - expected.greenComponent)
                + abs(color.blueComponent - expected.blueComponent))
        } }
        return error
    }
    func testArrowChangesImmediatelyWhileItsContainerKeepsTheColorTransition() throws {
        let skin = Theme.appThemeID, mode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = skin; Theme.mode = mode; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        ViewEntrance.devReduceMotion = false
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 100),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.alphaValue = 0; window.orderBack(nil)
        defer { window.close() }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        for theme in AppTheme.all {
            Theme.appThemeID = theme.id; Theme.mode = theme.isDark ? .dark : .light; Theme.reapply()
            let row = SftpHostRow(.init(id: "fixture", name: "Fixture host", subtitle: "tester@example.test", group: "prod", os: "ubuntu"))
            row.frame = NSRect(x: 0, y: 20, width: 687.5, height: 30)
            window.contentView!.addSubview(row); row.layoutSubtreeIfNeeded()
            row.mouseEntered(with: event)
            let entered = try paint(row)
            XCTAssertLessThan(try closestArrowInk(entered, to: Theme.blue.color), 0.04, "\(theme.id): arrow has no CSS color transition")
            XCTAssertLessThan(entered.colorAt(x: 80, y: 30)!.alphaComponent, 0.95, "Container background should still be fading in")
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.2))
            row.mouseExited(with: event)
            let exited = try paint(row)
            XCTAssertLessThan(try closestArrowInk(exited, to: Theme.text3.color), 0.04, "\(theme.id): arrow must also restore immediately")
            XCTAssertGreaterThan(exited.colorAt(x: 80, y: 30)!.alphaComponent, 0.05, "Container background should still be fading out")
            row.removeFromSuperview()
        }
    }
}

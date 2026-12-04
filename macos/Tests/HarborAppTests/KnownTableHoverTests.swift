import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class KnownTableHoverTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testActualKnownListRowUsesTheActiveSkinForImmediateHoverAndExit() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let object = try XCTUnwrap(Vault.shared.newObj("known")); defer { hb_obj_free(object) }
        hb_obj_set_str(object, "host", "hover-fixture.example")
        hb_obj_set_str(object, "keytype", "ssh-ed25519")
        hb_obj_set_str(object, "fingerprint", "SHA256:hover-fixture")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let id = hb_obj_id(object).str; defer { Vault.shared.delete(id) }
        let state = KnownBrowserState(); state.grid = false
        let page = KnownPage(frame: NSRect(x: 0, y: 0, width: 1400, height: 900), browserState: state)
        let window = NSWindow(contentRect: page.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = page
        defer { window.close() }
        for _ in 0..<4 { page.layoutSubtreeIfNeeded() }
        let table = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "known-table" } as? NSTableView)
        XCTAssertEqual(table.numberOfRows, 1)
        let row = try XCTUnwrap(table.rowView(atRow: 0, makeIfNecessary: true) as? KnownHostTableRowView)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        func assertFill(_ token: String, file: StaticString = #filePath, line: UInt = #line) throws {
            let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
                bytesPerRow: 32, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: row.isFlipped)
            row.drawBackground(in: NSRect(x: 0, y: 0, width: 8, height: 8))
            NSGraphicsContext.restoreGraphicsState()
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            let offset = (4*8+4)*4
            let actual = NSColor(srgbRed: CGFloat(pixels[offset])/255, green: CGFloat(pixels[offset+1])/255,
                                 blue: CGFloat(pixels[offset+2])/255, alpha: 1)
            let expected = try XCTUnwrap(Theme.c(token).color.usingColorSpace(.sRGB))
            XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 1/255, file: file, line: line)
            XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 1/255, file: file, line: line)
            XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 1/255, file: file, line: line)
        }
        row.mouseEntered(with: event)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            try assertFill("hover-bg")
            row.mouseExited(with: event); try assertFill("card")
            row.mouseEntered(with: event); try assertFill("hover-bg")
            XCTAssertTrue(table.rowView(atRow: 0, makeIfNecessary: false) === row)
            XCTAssertEqual(table.numberOfRows, 1)
            XCTAssertFalse(state.grid)
        }
    }
}

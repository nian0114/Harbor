import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class KeycapNewTabSkinTests: XCTestCase {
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
    private func pixel(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> [Int] {
        var rgba = [Int](repeating: 0, count: 4)
        image.getPixel(&rgba, atX: x, y: y); return rgba
    }
    private func check(_ image: NSBitmapImageRep, _ x: Int, _ y: Int, _ color: Theme.RGBA, over card: Theme.RGBA = Theme.card, file: StaticString = #filePath, line: UInt = #line) {
        let rgba = pixel(image, x, y)
        for (channel, value, background) in [(0, color.r, card.r), (1, color.g, card.g), (2, color.b, card.b)] {
            XCTAssertEqual(Double(rgba[channel]), (value*color.a+background*(1-color.a))*255, accuracy: 1.1, file: file, line: line)
        }
    }
    func testRetainedKeycapsKeepDistinctSurfacesAndActionsWhileSwitchingSkins() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        var calls = 0
        let action = KeycapHint("F2") { calls += 1 }, hint = KeycapHint("esc")
        let page = NewTabPage(store: HostStore(vault: nil))
        let escape = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "new-tab-escape" })
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        for (index, skin) in AppTheme.all.enumerated() {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for keycap in [action, hint] {
                XCTAssertEqual(keycap.layer?.backgroundColor, skin.color("input-bg").color.cgColor)
                XCTAssertEqual(keycap.layer?.borderColor, skin.color("line").color.cgColor)
                XCTAssertEqual(keycap.layer?.cornerRadius, 5); XCTAssertEqual(keycap.layer?.borderWidth, 1)
                XCTAssertEqual(keycap.font?.pointSize, 11)
            }
            XCTAssertEqual(escape.layer?.backgroundColor, skin.color("surface-2").color.cgColor)
            XCTAssertEqual(escape.layer?.borderColor, skin.color("line").color.cgColor)
            XCTAssertEqual((escape.subviews.first as? NSTextField)?.font?.pointSize, 10)
            XCTAssertTrue(action.acceptsFirstResponder); XCTAssertFalse(hint.acceptsFirstResponder)
            action.mouseEntered(with: event)
            XCTAssertEqual(action.layer?.borderColor, skin.color("blue").color.cgColor)
            action.performClick(nil); XCTAssertEqual(calls, index+1)
            action.mouseExited(with: event)
            XCTAssertEqual(action.layer?.borderColor, skin.color("line").color.cgColor)
        }
    }
    func testActualHostShortcutPaintsTheSearchSurfaceAcrossAllSkins() throws {
        _ = NSApplication.shared
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let page = HostsPage(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
        let hint = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "hosts-palette" } as? KeycapHint)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            page.layoutSubtreeIfNeeded(); hint.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(UICaptureBitmap(width: 36, height: 22))
            bitmap.paint(hint, in: hint.bounds)
            let image = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(bitmap.png)))
            var rgba = [Int](repeating: 0, count: image.samplesPerPixel)
            image.getPixel(&rgba, atX: 5, y: 10)
            let expected = Theme.subtle
            for (actual, channel) in zip(rgba.prefix(3), [expected.r, expected.g, expected.b]) {
                XCTAssertEqual(Double(actual), channel*255, accuracy: 2, skin.id)
            }
            XCTAssertEqual(hint.layer?.backgroundColor, hint.superview?.layer?.backgroundColor)
        }
    }

    func testRetainedRecentRowsDrawSkinSeparatorsAndTunnelTagWithoutChangingRouting() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        var ids: [String] = []
        defer { ids.forEach { _ = hb_vault_delete(Vault.shared.vault, $0) }; Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        func host(_ name: String, proto: String, last: Int64, via: String? = nil) throws -> String {
            let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
            for (key, value) in ["name":name, "address":"192.0.2.42", "proto":proto, "user":"fixture"] { hb_obj_set_str(object, key, value) }
            hb_obj_set_int(object, "last_connected", last)
            if let via { hb_obj_set_str(object, "tunnel", "ssh"); hb_obj_set_str(object, "via", via) }
            XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
            let id = String(cString: hb_obj_id(object)); ids.append(id); return id
        }
        let via = try host("Skin jump fixture", proto: "ssh", last: 4_000_000_001_000)
        let id = try host("Skin tunnel fixture", proto: "rdp", last: 4_000_000_002_000, via: via)
        let page = NewTabPage()
        let row = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "new-tab-recent-"+id } as? NSButton)
        let last = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "new-tab-recent-"+page.visibleHosts.last!.id } as? NSButton)
        row.frame = NSRect(x: 0, y: 0, width: 500, height: 63)
        last.frame = NSRect(x: 0, y: 0, width: 500, height: 62)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved, location:.zero, modifierFlags:[],
            timestamp:0, windowNumber:0, context:nil, eventNumber:0, clickCount:0, pressure:0))
        var opened: [HostConnectIntent] = []; page.onConnect = { opened.append($0) }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            let bitmap = try image(row), lastBitmap = try image(last)
            check(bitmap, 250, 62, skin.color("line-soft"))
            check(bitmap, 250, 61, skin.color("card"))
            check(lastBitmap, 250, 61, skin.color("card"))
            check(bitmap, 457, 31, skin.color("green-soft"))
            row.mouseEntered(with:event)
            check(try image(row), 457, 31, skin.color("green-soft"), over:skin.color("hover-bg"))
            row.mouseExited(with:event)
            let text = skin.color("green-text")
            let expected = [text.r, text.g, text.b].map { Int(($0*255).rounded()) }
            let textPixels = (22..<41).flatMap { y in (432..<453).map { x in pixel(bitmap, x, y) } }
            XCTAssertTrue(textPixels.contains { p in zip(p.prefix(3), expected).allSatisfy { abs($0-$1) <= 2 } }, skin.id)
            XCTAssertEqual(row.frame.size, NSSize(width: 500, height: 63))
            row.performClick(nil)
            XCTAssertEqual(opened.last, .saved(id))
        }
        XCTAssertEqual(opened.count, AppTheme.all.count)
    }
}

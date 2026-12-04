import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpTargetIconTests: AppControllerTestCase {
    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    func testTransferTargetUsesSSHContainerColorWithoutReplacingTheActualOSIcon() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        var ids: [String: String] = [:]
        defer { ids.values.forEach { Vault.shared.delete($0) } }
        for os in ["ubuntu", "generic"] {
            let object = try XCTUnwrap(Vault.shared.newObj("host")); defer { hb_obj_free(object) }
            for (key, value) in ["name": os + " target", "address": os + ".invalid", "proto": "ssh", "os": os] {
                hb_obj_set_str(object, key, value)
            }
            XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
            ids[os] = hb_obj_id(object).str
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        var picks = 0
        var picked: TransferTargetIntent.Target?
        let picker = SftpTargetPicker(names: ["notes.md"], sourceHostID: nil, window: window,
                                      choose: { picked = $0; picks += 1 }, cancel: {})
        defer { picker.dismiss() }
        let root = try XCTUnwrap(window.attachedSheet?.contentView)
        for _ in 0..<5 { root.layoutSubtreeIfNeeded() }
        let rows = try ["local", "ubuntu", "generic"].map { os -> (String, HostItem, NSView, NSImageView) in
            let id = os == "local" ? "sftp-target-local" : "sftp-target-" + ids[os]!
            let row = try XCTUnwrap(all(root).first { $0.accessibilityIdentifier() == id } as? HostItem)
            let tile = try XCTUnwrap(row.subviews.first { $0.frame.size == NSSize(width: 38, height: 38) })
            let icon = try XCTUnwrap(tile.subviews.first as? NSImageView)
            return (os, row, tile, icon)
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for (os, row, tile, icon) in rows {
                let color = try XCTUnwrap(tile.layer?.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
                let expected = (os == "local" ? Theme.RGBA(0x3b4559) : Theme.c("ubuntu")).color.usingColorSpace(.sRGB)!
                XCTAssertEqual(color.redComponent, expected.redComponent, accuracy: 1/255)
                XCTAssertEqual(color.greenComponent, expected.greenComponent, accuracy: 1/255)
                XCTAssertEqual(color.blueComponent, expected.blueComponent, accuracy: 1/255)
                XCTAssertEqual(icon.image?.tiffRepresentation, hbIcon(osTile(os).icon, size: 20, tint: .white).tiffRepresentation)
                XCTAssertEqual(tile.frame.minX, 12)
                XCTAssertEqual(tile.frame.size, NSSize(width: 38, height: 38))
                XCTAssertEqual(tile.frame.midY, row.bounds.midY)
                XCTAssertGreaterThanOrEqual(row.frame.height, 58)
                XCTAssertEqual(picks, 0)
            }
        }
        try XCTUnwrap(rows.first { $0.0 == "generic" }).1.performClick(nil)
        let deadline = Date(timeIntervalSinceNow: 3)
        while picked == nil && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        XCTAssertEqual(picked, .ssh(ids["generic"]!))
        XCTAssertEqual(picks, 1)
    }
}

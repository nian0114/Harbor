import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

private final class PickerActionCounter: NSObject {
    var calls = 0
    @objc func click(_ sender:Any?) { calls += 1 }
}

final class WorkspacePickerLayoutTests: XCTestCase {
    private func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
    private func settle(_ v: NSView) { for _ in 0..<4 { v.needsLayout = true; v.layoutSubtreeIfNeeded() } }
    func testPickerHasCompactIconRowsAndKeepsItsWholeContentScrollable() throws {
        var host = HostRec(id: ""); host.proto = "ssh"; host.address = "127.0.0.1"; host.name = "Picker fixture"; host.os = "ubuntu"; host.user = "fixture"; host.auth = "ask"
        let store = HostStore()
        let object = try XCTUnwrap(store.apply(host)), id = String(cString: hb_obj_id(object))
        defer { withExtendedLifetime(store) { Vault.shared.delete(id) } }
        let tab = WorkspacePickerTab(), page = tab.view
        page.frame = NSRect(x: 0, y: 0, width: 689, height: 771)
        let window = NSWindow(contentRect: page.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = page
        defer { tab.kill(); window.close() }
        settle(page); XCTAssertFalse(window.isVisible); XCTAssertNil(tab.session)
        let scroll = try XCTUnwrap(all(page).compactMap { $0 as? NSScrollView }.first)
        let local = try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "pane-pick-local" })
        let ssh = try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "pane-pick-" + id })
        XCTAssertEqual(local.frame.width, 320); XCTAssertEqual(local.frame.height, 48)
        XCTAssertEqual(ssh.frame.width, 320); XCTAssertEqual(ssh.frame.height, 44)
        let tile = try XCTUnwrap(all(local).first { $0.accessibilityIdentifier() == "pane-pick-icon" })
        XCTAssertEqual(tile.frame.size, NSSize(width: 24, height: 24))
        XCTAssertEqual(try XCTUnwrap(all(tile).compactMap { $0 as? NSImageView }.first).frame.size, NSSize(width: 20, height: 20))
        let name = try XCTUnwrap(all(ssh).compactMap { $0 as? NSTextField }.first { $0.stringValue == "Picker fixture" })
        let sub = try XCTUnwrap(all(ssh).compactMap { $0 as? NSTextField }.first { $0.stringValue == "ssh · fixture" })
        XCTAssertEqual(name.font?.pointSize, 12.5); XCTAssertEqual(sub.font?.pointSize, 11)
        let nr = ssh.convert(name.alignmentRect(forFrame: name.frame), from: name.superview)
        XCTAssertEqual(nr.minX, 46, accuracy: 0.01)
        for width: CGFloat in [240, 689] {
            page.frame.size = NSSize(width: width, height: 100); settle(page)
            XCTAssertEqual(scroll.frame, page.bounds.insetBy(dx: 18, dy: 18))
            XCTAssertEqual(ssh.frame.width, min(320, scroll.contentSize.width))
            let document = try XCTUnwrap(scroll.documentView)
            XCTAssertGreaterThan(document.frame.height, scroll.contentSize.height)
            XCTAssertGreaterThanOrEqual(ssh.frame.minY, 0)
            XCTAssertLessThanOrEqual(ssh.frame.maxY, document.frame.height)
        }
    }
    func testVaultUpdatesRetainTheLocalRowAndLiveTerminalThemeRoles() throws {
        let tab = WorkspacePickerTab(), page = tab.view
        page.frame = NSRect(x: 0, y: 0, width: 500, height: 600); settle(page)
        defer { tab.kill() }
        let local = try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "pane-pick-local" })
        let title = try XCTUnwrap(all(local).compactMap { $0 as? NSTextField }.first { $0.stringValue.hasPrefix("Local · ") })
        let subtitle = try XCTUnwrap(all(local).compactMap { $0 as? NSTextField }.first { $0.stringValue == L("本机终端") })
        for value in TermTheme.all {
            tab.applyTheme(value)
            XCTAssertEqual(title.textColor, value.fg.color); XCTAssertEqual(subtitle.textColor, value.muted.color)
        }
        NotificationCenter.default.post(name: .hbVaultChanged, object: nil, userInfo: ["type": "host"]); settle(page)
        XCTAssertTrue(all(page).contains { $0 === local })
        XCTAssertEqual(local.accessibilityLabel(), title.stringValue + " · " + subtitle.stringValue)
    }
    func testRowsRetainNativeActionsAndClearTheirOwnHoverAcrossSkinsAndLifecycle() throws {
        let old = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = old; Theme.mode = mode; Theme.reapply() }
        let tab = WorkspacePickerTab(), page = tab.view
        page.frame = NSRect(x:0,y:0,width:500,height:600)
        let window = NSWindow(contentRect:page.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = page
        defer { tab.kill(); window.close() }
        settle(page)
        let row = try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "pane-pick-local" })
        let counter = PickerActionCounter(); row.target = counter; row.action = #selector(PickerActionCounter.click(_:))
        XCTAssertTrue(window.makeFirstResponder(row))
        XCTAssertTrue(row.hitTest(NSPoint(x:row.frame.midX,y:row.frame.midY)) === row)
        row.performClick(nil); XCTAssertEqual(counter.calls,1)
        let entered = try XCTUnwrap(NSEvent.enterExitEvent(with:.mouseEntered,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,trackingNumber:0,userData:nil))
        func sampleBorder(_ expected:NSColor) throws {
            let rep = try XCTUnwrap(row.bitmapImageRepForCachingDisplay(in:row.bounds)?.retagging(with:.sRGB))
            row.cacheDisplay(in:row.bounds,to:rep)
            var pixel = [UInt](repeating:0,count:rep.samplesPerPixel)
            rep.getPixel(&pixel,atX:0,y:rep.pixelsHigh/2)
            let color = try XCTUnwrap(expected.usingColorSpace(.sRGB))
            for (actual,value) in zip(pixel,[color.redComponent,color.greenComponent,color.blueComponent]) {
                XCTAssertEqual(Double(actual),Double(value*255),accuracy:2)
            }
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            let before = row.frame
            row.mouseEntered(with:entered)
            XCTAssertEqual(row.layer?.value(forKeyPath:"transform.translation.y") as? CGFloat,-1)
            XCTAssertEqual(row.frame,before)
            try sampleBorder(skin.color("blue").color)
            row.isEnabled = false; row.performClick(nil); XCTAssertEqual(counter.calls,1)
            XCTAssertEqual(row.layer?.value(forKeyPath:"transform.translation.y") as? CGFloat,0)
            try sampleBorder(TermTheme.for("harbor").border.color)
            row.isEnabled = true; row.mouseEntered(with:entered); row.isHidden = true
            XCTAssertEqual(row.layer?.value(forKeyPath:"transform.translation.y") as? CGFloat,0)
            row.isHidden = false
        }
        XCTAssertTrue(window.makeFirstResponder(row))
        NotificationCenter.default.post(name:.hbVaultChanged,object:nil,userInfo:["type":"host"]); settle(page)
        XCTAssertTrue(window.firstResponder === row)
    }

    func testBlankUsernameAndLongNamesKeepAccessibleTextInANarrowPane() throws {
        let store = HostStore()
        var host = HostRec(id: ""); host.name = String(repeating:"Long host name ",count:30)
        host.proto = "ssh"; host.address = "127.0.0.1"; host.user = ""; host.auth = "ask"
        let object = try XCTUnwrap(store.apply(host)), id = String(cString:hb_obj_id(object))
        defer { withExtendedLifetime(store) { Vault.shared.delete(id) } }
        let tab = WorkspacePickerTab(), page = tab.view
        page.frame = NSRect(x:0,y:0,width:180,height:240); settle(page)
        defer { tab.kill() }
        let row = try XCTUnwrap(all(page).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "pane-pick-"+id })
        let subtitle = "ssh · "+L("连接时输入")
        XCTAssertEqual(row.frame.height,48); XCTAssertEqual(row.frame.width,144)
        XCTAssertEqual(row.accessibilityLabel(),host.name+" · "+subtitle)
        for label in all(row).compactMap({ $0 as? NSTextField }) {
            XCTAssertLessThanOrEqual(label.frame.maxX,row.bounds.width-12)
            XCTAssertEqual(label.toolTip,label.stringValue)
        }
        XCTAssertNil(tab.session)
    }

}

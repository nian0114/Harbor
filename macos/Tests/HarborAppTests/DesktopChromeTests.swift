import AppKit
import CHarbor
import SQLite3
import HarborKit
import XCTest
@testable import Harbor

final class DesktopChromeTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    func testCapabilityContrastAndStageUseReadableLocalChrome() throws {
        let tab = DesktopTab(hostId: UUID().uuidString, title: "fixture")
        let fields = descendants(tab.view).compactMap { $0 as? NSTextField }
        let sec = try XCTUnwrap(fields.first { $0.accessibilityIdentifier() == "rd-sec" })
        XCTAssertEqual(sec.font?.pointSize, 12)
        let color = try XCTUnwrap(sec.textColor?.usingColorSpace(.sRGB))
        XCTAssertEqual(color.redComponent, 125.0/255, accuracy: 0.001)
        XCTAssertEqual(color.greenComponent, 184.0/255, accuracy: 0.001)
        let page = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? SSHOnboardingPage }.first)
        XCTAssertTrue(page === tab.onboarding)
        XCTAssertTrue(descendants(page).contains { $0 is SSHLogView })
        XCTAssertEqual(page.progress.model.last?.icon, "stepFail")
    }
    func testFrameSurfaceTracksNativeFocusAndResizeOutsideScrollClip() throws {
        let tab = DesktopTab(hostId: UUID().uuidString, title: "frame fixture")
        var settings = tab.remoteSettings; settings.resolution = "1280x720"
        XCTAssertTrue(tab.applyRemoteSettings(settings))
        let canvas = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? RdCanvasView }.first)
        let surface = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? RdFrameSurface }.first)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        tab.view.frame = window.contentView!.bounds
        tab.view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(tab.view)
        surface.superview!.superview!.isHidden = false
        window.contentView!.layoutSubtreeIfNeeded()
        canvas.setSize(320, 200)
        XCTAssertFalse(surface.isDescendant(of: canvas.enclosingScrollView!))
        window.makeFirstResponder(canvas)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        XCTAssertTrue(surface.focused)
        XCTAssertEqual(surface.layer?.cornerRadius, 10)
        let r = canvas.drawRect()
        let expected = canvas.convert(NSRect(x: r.x, y: r.y, width: r.w, height: r.h), to: surface.superview).insetBy(dx: -2, dy: -2)
        XCTAssertEqual(surface.frame, expected)
        XCTAssertEqual(surface.shadow?.shadowBlurRadius, 20)
        XCTAssertEqual(surface.shadow?.shadowOffset.height, -10)
        window.setContentSize(NSSize(width: 800, height: 600))
        window.contentView!.layoutSubtreeIfNeeded()
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertFalse(canvas.focusRingVisible)
        let resigned=expectation(description:"Native responder change reaches the presentation callback")
        DispatchQueue.main.async { resigned.fulfill() }
        wait(for:[resigned],timeout:2)
        XCTAssertFalse(surface.focused)
        XCTAssertEqual(surface.layer?.cornerRadius, 8)
    }
    func testResolutionPresentationRoundTripKeepsTheCanvasAndInputMapping() throws {
        let tab = DesktopTab(hostId:UUID().uuidString,title:"presentation fixture")
        let canvas = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? RdCanvasView }.first)
        let surface = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? RdFrameSurface }.first)
        let scroll = try XCTUnwrap(canvas.enclosingScrollView)
        let wrap = try XCTUnwrap(scroll.superview)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:1000,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { tab.kill(); window.close() }
        wrap.superview?.isHidden = false
        canvas.setSize(1024,640)
        for resolution in ["auto","1280x720","auto"] {
            var settings = tab.remoteSettings; settings.resolution = resolution
            XCTAssertTrue(tab.applyRemoteSettings(settings))
            window.makeFirstResponder(window.contentView)
            for _ in 0..<4 { window.contentView!.layoutSubtreeIfNeeded() }
            let rect = scroll.convert(scroll.bounds,to:wrap)
            XCTAssertEqual(rect.minX,resolution == "auto" ? 0 : 14,accuracy:0.5)
            XCTAssertEqual(wrap.bounds.maxX-rect.maxX,resolution == "auto" ? 0 : 14,accuracy:0.5)
            XCTAssertEqual(canvas.frameCornerRadius,resolution == "auto" ? 0 : 8)
            XCTAssertEqual(surface.layer?.cornerRadius,resolution == "auto" ? 0 : 8)
            XCTAssertEqual(surface.shadow == nil,resolution == "auto")
            let image = canvas.drawRect()
            let point = try XCTUnwrap(canvas.fbPoint(NSPoint(x:image.x+image.w/2,y:image.y+image.h/2)))
            XCTAssertEqual(point.0,512); XCTAssertEqual(point.1,320)
            window.makeFirstResponder(canvas)
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
            XCTAssertTrue(surface.focused)
            XCTAssertEqual(surface.layer?.cornerRadius,resolution == "auto" ? 2 : 10)
            XCTAssertNotNil(surface.shadow)
        }
    }
    func testQualitySaveFailureRetainsSelectionAndPersistedValue() throws {
        let vault = try XCTUnwrap(Vault.shared.vault)
        let host = try XCTUnwrap(hb_obj_new("host"))
        defer { hb_obj_free(host) }
        hb_obj_set_str(host, "proto", "rdp")
        hb_obj_set_str(host, "rd_quality", "balanced")
        XCTAssertEqual(hb_vault_put(vault, host), HB_OK)
        let id = String(cString: hb_obj_id(host))
        let tab = DesktopTab(hostId: id, title: "quality fixture")
        let popup = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? RdQualityPopup }.first)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(Vault.shared.dataDir.appendingPathComponent("vault.db").path, &db), SQLITE_OK)
        defer { sqlite3_close(db); Vault.shared.delete(id) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TRIGGER deny_quality BEFORE UPDATE ON objects BEGIN SELECT RAISE(ABORT,'denied'); END", nil, nil, nil), SQLITE_OK)
        defer { sqlite3_exec(db, "DROP TRIGGER deny_quality", nil, nil, nil) }
        popup.selectItem(at: 2)
        popup.sendAction(popup.action, to: popup.target)
        XCTAssertEqual(popup.indexOfSelectedItem, 1)
        let saved = try XCTUnwrap(Vault.shared.get(id)); defer { hb_obj_free(saved) }
        XCTAssertEqual(hb_obj_get_str(saved, "rd_quality").str, "balanced")
    }

    func testRetainedFramebufferFitsAfterResizeWithoutReceivingAnotherFrame() throws {
        let tab = DesktopTab(hostId: UUID().uuidString, title: "retained framebuffer")
        let canvas = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? RdCanvasView }.first)
        let scroll = try XCTUnwrap(canvas.enclosingScrollView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 700), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = tab.view
        defer { tab.kill(); window.close() }
        scroll.superview?.superview?.isHidden = false
        window.contentView!.layoutSubtreeIfNeeded()
        canvas.setSize(1024, 640)
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        XCTAssertEqual(canvas.frame.width, scroll.contentSize.width, accuracy: 0.5)
        window.setContentSize(NSSize(width: 640, height: 400))
        for _ in 0..<4 { window.contentView!.layoutSubtreeIfNeeded() }
        XCTAssertEqual(canvas.frame.origin, .zero)
        XCTAssertEqual(canvas.frame.width, scroll.contentSize.width, accuracy: 0.5)
        XCTAssertEqual(canvas.frame.height, scroll.contentSize.height, accuracy: 0.5)
        XCTAssertEqual(scroll.contentView.bounds.origin, .zero)
        let r = canvas.drawRect()
        XCTAssertGreaterThanOrEqual(r.x, 0); XCTAssertGreaterThanOrEqual(r.y, 0)
        XCTAssertLessThanOrEqual(r.x+r.w, scroll.contentSize.width+0.5)
        XCTAssertLessThanOrEqual(r.y+r.h, scroll.contentSize.height+0.5)
    }

    func testMountingDesktopFailureDoesNotResizeItsParentWindow() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 820), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let tab = DesktopTab(hostId: UUID().uuidString, title: "failure window size")
        defer { tab.kill(); window.close() }
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1400, height: 768))
        content.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(content)
        tab.view.frame = content.bounds; tab.view.autoresizingMask = [.width, .height]
        content.addSubview(tab.view)
        tab.startSession()
        for _ in 0..<5 { window.contentView!.layoutSubtreeIfNeeded() }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.08))
        XCTAssertEqual(window.frame.size, NSSize(width: 1400, height: 820))
    }

}

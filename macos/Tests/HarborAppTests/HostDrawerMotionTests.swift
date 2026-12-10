import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class HostDrawerMotionTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func spin(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)); CATransaction.flush()
    }
    private func drawer(in window: NSWindow) throws -> HostDrawer {
        try XCTUnwrap(descendants(window.contentView!).compactMap { $0 as? HostDrawer }.first)
    }
    private func snapshot(_ window: NSWindow, name: String) throws {
        window.contentView!.layoutSubtreeIfNeeded()
        guard let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] else { return }
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        let view = window.contentView!
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(
            to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    private func withPage(width: CGFloat = 640, _ body: (NSWindow, HostsPage, String) throws -> Void) throws {
        let object = try XCTUnwrap(hb_obj_new("host")); defer { hb_obj_free(object) }
        hb_obj_set_str(object, "name", "Drawer motion isolated fixture")
        hb_obj_set_str(object, "proto", "local")
        hb_obj_set_str(object, "os", "local")
        XCTAssertEqual(hb_vault_put(Vault.shared.vault, object), HB_OK)
        let id = String(cString: hb_obj_id(object)); defer { _ = hb_vault_delete(Vault.shared.vault, id) }
        let window = NSWindow(contentRect: NSRect(x: 30, y: 90, width: width, height: 480),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let page = HostsPage(frame: window.contentView!.bounds)
        page.autoresizingMask = [.width, .height]; window.contentView!.addSubview(page)
        window.orderFrontRegardless(); window.contentView!.layoutSubtreeIfNeeded()
        defer { page.closeDrawer(); window.close() }
        try body(window, page, id)
    }
    func testEntranceUsesEffectiveDrawerCascadeAndFinalModelGeometry() throws {
        try withPage { window, page, id in
            XCTAssertTrue(page.devSelect(id: id))
            let drawer = try XCTUnwrap(descendants(window.contentView!).compactMap { $0 as? HostDrawer }.first)
            XCTAssertEqual(drawer.frame.minX, window.contentView!.bounds.width - 400, accuracy: 0.1)
            XCTAssertEqual(drawer.frame.height, window.contentView!.bounds.height)
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let group = try XCTUnwrap(drawer.layer?.animation(forKey: "drawer-entrance") as? CAAnimationGroup)
            XCTAssertEqual(group.duration, 0.22)
            let animations = try XCTUnwrap(group.animations as? [CABasicAnimation])
            let motion = try XCTUnwrap(animations.first { $0.keyPath == "transform.translation.x" })
            let opacity = try XCTUnwrap(animations.first { $0.keyPath == "opacity" })
            XCTAssertEqual((motion.fromValue as? NSNumber)?.doubleValue, 40)
            XCTAssertEqual((motion.toValue as? NSNumber)?.doubleValue, 0)
            XCTAssertEqual((opacity.fromValue as? NSNumber)?.doubleValue, 0.5)
            XCTAssertEqual((opacity.toValue as? NSNumber)?.doubleValue, 1)
        }
    }
    func testBackdropFadesTheWholeDrawerAndCloseClearsBothAnimations() throws {
        try withPage { window, page, id in
            XCTAssertTrue(page.devSelect(id: id))
            let overlay = try XCTUnwrap(descendants(window.contentView!).compactMap { $0 as? HostDrawerOverlay }.first)
            overlay.startEntrance(reduceMotion: false)
            let fade = try XCTUnwrap(overlay.layer?.animation(forKey: "drawer-backdrop") as? CAAnimationGroup)
            XCTAssertEqual(fade.duration, 0.18)
            let opacity = try XCTUnwrap(fade.animations?.compactMap { $0 as? CABasicAnimation }.first { $0.keyPath == "opacity" })
            XCTAssertEqual((opacity.fromValue as? NSNumber)?.doubleValue, 0)
            XCTAssertEqual(overlay.layer?.opacity, 1)
            page.closeDrawer()
            XCTAssertNil(overlay.layer?.animation(forKey: "drawer-backdrop"))
            XCTAssertNil(overlay.drawer.layer?.animation(forKey: "drawer-entrance"))
            XCTAssertTrue(page.devSelect(id: id))
            let reopened = try XCTUnwrap(descendants(window.contentView!).compactMap { $0 as? HostDrawerOverlay }.first)
            reopened.startEntrance(reduceMotion: true)
            XCTAssertNil(reopened.layer?.animation(forKey: "drawer-backdrop"))
            XCTAssertNil(reopened.drawer.layer?.animation(forKey: "drawer-entrance"))
        }
    }
    func testNarrowWindowCapsDrawerAtNinetyTwoPercentAndKeepsRightFullHeight() throws {
        try withPage(width: 320) { window, page, id in
            XCTAssertTrue(page.devSelect(id: id)); window.contentView!.layoutSubtreeIfNeeded()
            let drawer = try XCTUnwrap(descendants(window.contentView!).compactMap { $0 as? HostDrawer }.first)
            let actualWidth = window.contentView!.bounds.width // Native controls may enforce a wider minimum.
            XCTAssertLessThan(actualWidth, 400 / 0.92)
            XCTAssertEqual(drawer.frame.width, actualWidth * 0.92, accuracy: 0.1)
            XCTAssertEqual(drawer.frame.maxX, actualWidth, accuracy: 0.1)
            XCTAssertEqual(drawer.frame.height, 480)
            try snapshot(window, name: "drawer-narrow-layout")
            window.setContentSize(NSSize(width: 760, height: 540))
            window.contentView!.layoutSubtreeIfNeeded()
            XCTAssertEqual(drawer.frame.width, 400, accuracy: 0.1)
            XCTAssertEqual(drawer.frame.maxX, 760, accuracy: 0.1)
            XCTAssertEqual(drawer.frame.height, 540)
        }
    }
    func testActualPresentationFadesAndMovesTogetherThenRemovesTheAnimation() throws {
        try withPage { window, page, id in
            XCTAssertTrue(page.devSelect(id: id))
            let drawer = try drawer(in: window)
            drawer.startEntrance(reduceMotion: false)
            let group = try XCTUnwrap(drawer.layer?.animation(forKey: "drawer-entrance") as? CAAnimationGroup)
            var point: [Float] = [0, 0]
            let timing = try XCTUnwrap(group.timingFunction)
            timing.getControlPoint(at: 1, values: &point); XCTAssertEqual(point, [0.25, 0.1])
            timing.getControlPoint(at: 2, values: &point); XCTAssertEqual(point, [0.25, 1])
            CATransaction.flush()
            var samples: [[String: Double]] = []
            let start = CACurrentMediaTime()
            while CACurrentMediaTime() - start < 0.36 {
                if let presentation = drawer.layer?.presentation() {
                    samples.append(["elapsed": CACurrentMediaTime() - start,
                                    "x": presentation.transform.m41, "opacity": Double(presentation.opacity)])
                }
                spin(0.008)
            }
            XCTAssertGreaterThan(samples.count, 12)
            XCTAssertGreaterThan(try XCTUnwrap(samples.first?["x"]), 20)
            XCTAssertLessThan(try XCTUnwrap(samples.first?["opacity"]), 0.9)
            XCTAssertTrue(samples.contains { ($0["x"] ?? 0) > 2 && ($0["x"] ?? 40) < 30 })
            for sample in samples {
                let x = sample["x"]!, opacity = sample["opacity"]!
                XCTAssertGreaterThanOrEqual(x, -0.01); XCTAssertLessThanOrEqual(x, 40.01)
                XCTAssertEqual(opacity, 1 - x / 80, accuracy: 0.015)
            }
            XCTAssertEqual(try XCTUnwrap(samples.last?["x"]), 0, accuracy: 0.01)
            XCTAssertEqual(try XCTUnwrap(samples.last?["opacity"]), 1, accuracy: 0.01)
            XCTAssertNil(drawer.layer?.animation(forKey: "drawer-entrance"))
            XCTAssertEqual(drawer.layer?.opacity, 1)
            if let folder = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                let data: [String: Any] = ["scope": "isolated HostsPage/HostDrawer with disposable Vault host; actual CA presentation samples, no connection", "samples": samples,
                    "duration": group.duration, "viewport": NSStringFromRect(window.contentView!.bounds)]
                try JSONSerialization.data(withJSONObject: data, options: [.prettyPrinted, .sortedKeys]).write(
                    to: URL(fileURLWithPath: folder).appendingPathComponent("drawer-presentation.json"))
            }
            try snapshot(window, name: "drawer-wide-layout")
        }
    }
    func testEarlyCloseAndSameSelectionReopenDoNotResurrectOldViewsAndRestoreFieldSelection() throws {
        try withPage { window, page, id in
            let search = try XCTUnwrap(descendants(page).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "hosts-search" })
            search.stringValue = "selected field"; window.makeFirstResponder(search)
            let range = NSRange(location: 2, length: 5)
            (window.firstResponder as? NSTextView)?.setSelectedRange(range)
            for list in [false, true] {
                page.devMode(list: list)
                XCTAssertTrue(page.devSelect(id: id))
                let old = try drawer(in: window); old.startEntrance(reduceMotion: false)
                let close = try XCTUnwrap(descendants(old).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier() == "drawer-close" })
                close.performClick(nil)
                XCTAssertFalse(page.isDrawerOpen); XCTAssertNil(old.window)
                XCTAssertNil(old.layer?.animation(forKey: "drawer-entrance"))
                XCTAssertEqual((window.firstResponder as? NSTextView)?.selectedRange(), range)
                XCTAssertTrue(page.devSelect(id: id))
                let reopened = try drawer(in: window); XCTAssertFalse(reopened === old)
                let overlay = try XCTUnwrap(descendants(window.contentView!).compactMap { $0 as? HostDrawerOverlay }.first)
                let gesture = try XCTUnwrap(overlay.scrim.gestureRecognizers.first)
                let action = try XCTUnwrap(gesture.action)
                XCTAssertTrue(NSApp.sendAction(action, to: gesture.target, from: gesture))
                XCTAssertFalse(page.isDrawerOpen)
                XCTAssertNil(reopened.layer?.animation(forKey: "drawer-entrance"))
            }
            spin(0.35)
            XCTAssertTrue(descendants(window.contentView!).compactMap { $0 as? HostDrawerOverlay }.isEmpty)
        }
    }
    func testReducedMotionDetachAndWindowCloseImmediatelyClearEntrance() throws {
        try withPage { window, page, id in
            XCTAssertTrue(page.devSelect(id: id)); let first = try drawer(in: window)
            first.startEntrance(reduceMotion: true)
            XCTAssertNil(first.layer?.animation(forKey: "drawer-entrance")); XCTAssertEqual(first.layer?.opacity, 1)
            first.startEntrance(reduceMotion: false); XCTAssertNotNil(first.layer?.animation(forKey: "drawer-entrance"))
            page.removeFromSuperview()
            XCTAssertFalse(page.isDrawerOpen); XCTAssertNil(first.layer?.animation(forKey: "drawer-entrance"))
            window.contentView!.addSubview(page)
            XCTAssertTrue(page.devSelect(id: id)); let second = try drawer(in: window)
            second.startEntrance(reduceMotion: false)
            window.close()
            XCTAssertFalse(page.isDrawerOpen); XCTAssertNil(second.layer?.animation(forKey: "drawer-entrance"))
        }
    }
    func testOrdinaryCardSingleAndDoubleClickRetainDetailsAndConnectionRoutes() throws {
        try withPage { window, page, id in
            // Other suites may have left many disposable hosts in the shared
            // test Vault. Filter to this fixture before asking for a visible card.
            page.devSearch("Drawer motion isolated fixture")
            XCTAssertTrue(page.devSelect(id: id)); page.closeDrawer()
            window.contentView!.layoutSubtreeIfNeeded()
            let deadline = Date(timeIntervalSinceNow: 1)
            while !descendants(page).compactMap({ $0 as? HostCard }).contains(where: { $0.host?.id == id }), Date() < deadline {
                spin(0.02)
            }
            let card = try XCTUnwrap(descendants(page).compactMap { $0 as? HostCard }.first { $0.host?.id == id })
            var connections: [String] = []; page.onConnect = { connections.append($0.id) }
            func click(_ count: Int) throws {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
                    location: card.convert(NSPoint(x: 20, y: 20), to: nil), modifierFlags: [],
                    timestamp: CACurrentMediaTime(), windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: count, pressure: 1))
                card.mouseDown(with: event)
            }
            spin(0.15)
            try click(1); XCTAssertFalse(page.isDrawerOpen); spin(max(0.22,NSEvent.doubleClickInterval)+0.05); XCTAssertTrue(page.isDrawerOpen); XCTAssertTrue(connections.isEmpty)
            page.closeDrawer(); try click(2); XCTAssertEqual(connections, [id])
        }
    }
}

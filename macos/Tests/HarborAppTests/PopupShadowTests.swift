import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class PopupShadowTests: XCTestCase {
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    func testRetainedOverlaysResolveBothShadowsAcrossSixSkinsWithoutChangingTheirState() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let palette = Palette(frame: window.contentView!.bounds)
        window.contentView!.addSubview(palette)
        let field = try XCTUnwrap(descendants(palette).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "pal-field" })
        field.stringValue = "Keep this query"; window.makeFirstResponder(field)
        let focus = window.firstResponder
        let box = try XCTUnwrap(descendants(palette).first { $0.accessibilityIdentifier() == "palette-panel" })
        var actions = 0
        let menu = VMenuPanel(entries: [VMenuEntry("Fixture", fire: { actions += 1 })])
        let center = NotifyCenter(system: NoopSystemNotifier())
        let notice = center.post(kind: "info", title: "Fixture", body: "Retained notice", targetID: nil)
        let notifications = NotifyPanel(center: center), split = SSHFlowMenuSurface()
        let toast = SftpToast(text: "Retained feedback", action: "Undo", ttl: 9, onAction: { actions += 1 }, reduceMotion: { true })
        let surfaces: [(NSView, CGFloat)] = [(menu, 10), (box, 14), (notifications, 12), (split, 10), (toast, 14)]
        for (view, _) in surfaces where view !== box {
            view.frame = NSRect(x: 60, y: 80, width: 380, height: 140)
            window.contentView!.addSubview(view)
        }
        window.orderFrontRegardless(); window.contentView!.layoutSubtreeIfNeeded(); toast.start()
        let frames = surfaces.map { $0.0.frame }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for (view, radius) in surfaces {
                view.needsLayout = true; view.layoutSubtreeIfNeeded()
                let broad = try XCTUnwrap(view.shadow)
                XCTAssertEqual(broad.shadowColor, skin.color("shadow-pop-color").color)
                XCTAssertEqual(broad.shadowBlurRadius, skin.isDark ? 30 : 25)
                XCTAssertEqual(broad.shadowOffset.height, (view.isFlipped ? 1 : -1) * (skin.isDark ? 22 : 18))
                XCTAssertEqual(view.layer?.masksToBounds, false)
                let contacts = view.layer?.sublayers?.filter { $0.name == "harbor-pop-contact" } ?? []
                XCTAssertEqual(contacts.count, 1)
                let contact = try XCTUnwrap(contacts.first)
                XCTAssertEqual(contact.shadowColor, skin.color("shadow-pop-color").withAlpha(0.08).color.cgColor)
                XCTAssertEqual(contact.shadowOpacity, skin.isDark ? 0 : 1)
                XCTAssertEqual(contact.shadowRadius, 2)
                XCTAssertEqual(contact.shadowOffset.height, view.isFlipped ? 1 : -1)
                XCTAssertEqual(contact.backgroundColor, NSColor.black.cgColor) // Silhouette is excluded by the mask.
                XCTAssertEqual(contact.shadowPath?.boundingBox, view.bounds)
                let mask = try XCTUnwrap(contact.mask as? CAShapeLayer)
                XCTAssertEqual(mask.fillRule, .evenOdd)
                let path = try XCTUnwrap(mask.path)
                XCTAssertFalse(path.contains(NSPoint(x: 128 + view.bounds.midX, y: 128 + view.bounds.midY), using: .evenOdd))
                XCTAssertTrue(path.contains(NSPoint(x: 127, y: 128 + view.bounds.midY), using: .evenOdd))
                XCTAssertEqual(view.layer?.cornerRadius, radius)
            }
            XCTAssertEqual(surfaces.map { $0.0.frame }, frames)
            XCTAssertEqual(field.stringValue, "Keep this query"); XCTAssertTrue(window.firstResponder === focus)
            XCTAssertEqual(center.items.map(\.id), [notice]); XCTAssertTrue(center.items[0].unread)
            XCTAssertEqual(toast.phase, .visible); XCTAssertEqual(toast.ttl, 9); XCTAssertEqual(actions, 0)
        }
        split.setFrameSize(NSSize(width: 220, height: 75)); split.needsLayout = true; split.layoutSubtreeIfNeeded()
        let contact = try XCTUnwrap(split.layer?.sublayers?.first { $0.name == "harbor-pop-contact" })
        XCTAssertEqual(contact.shadowPath?.boundingBox, split.bounds)
        XCTAssertEqual(split.layer?.shadowPath?.boundingBox, split.bounds)
        toast.actionButton?.onTap?(); XCTAssertEqual(actions, 1); XCTAssertEqual(toast.phase, .removed)
    }

    func testContactShadowRendersOutsideButDoesNotTintTransparentInterior() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        Theme.appThemeID = "harbor-light"; Theme.mode = .light
        let view = SSHFlowMenuSurface(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.needsLayout = true; view.layoutSubtreeIfNeeded()
        let contact = try XCTUnwrap(view.layer?.sublayers?.first { $0.name == "harbor-pop-contact" })
        contact.removeFromSuperlayer(); contact.frame.origin = NSPoint(x: 80, y: 80)
        let canvas = CALayer(); canvas.frame = NSRect(x: 0, y: 0, width: 360, height: 260)
        canvas.backgroundColor = NSColor.white.cgColor; canvas.addSublayer(contact)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 360, pixelsHigh: 260, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        canvas.render(in: context.cgContext)
        func red(_ x: Int, _ y: Int) throws -> CGFloat {
            try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)).redComponent
        }
        XCTAssertEqual(try red(180, 130), 1, accuracy: 0.004)
        XCTAssertLessThan(min(try red(180, 79), try red(180, 181)), 0.99)
        XCTAssertEqual(try red(180, 40), 1, accuracy: 0.004)
    }

    func testShadowResolverDoesNotRetainRemovedOverlay() {
        weak var retained: NSView?
        autoreleasepool { let view = SSHFlowMenuSurface(); retained = view }
        XCTAssertNil(retained)
        Theme.reapply()
    }
}

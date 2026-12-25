import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class VMenuLayoutTests: XCTestCase {
    func testExistingOverlayBordersRefreshAcrossAllSkinsWithoutLosingQueryFocusOrNotifications() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let palette = Palette(frame: window.contentView!.bounds)
        window.contentView!.addSubview(palette)
        let field = try XCTUnwrap(descendants(palette).compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "pal-field" })
        field.stringValue = "Retained query"; window.makeFirstResponder(field)
        let focus = window.firstResponder
        let box = try XCTUnwrap(descendants(palette).first { $0.accessibilityIdentifier() == "palette-panel" })
        var actions = 0
        let menu = VMenuPanel(entries: [VMenuEntry("Fixture", fire: { actions += 1 })])
        let center = NotifyCenter(system: NoopSystemNotifier())
        let notice = center.post(kind: "info", title: "Fixture", body: "Retained notification", targetID: nil)
        let notifications = NotifyPanel(center: center), split = SSHFlowMenuSurface()
        let modal = HModal(title: "Fixture")
        for view in [menu as NSView, notifications, split, modal] { window.contentView!.addSubview(view) }
        window.contentView!.layoutSubtreeIfNeeded()
        let overlays = [(menu as NSView, CGFloat(10)), (box, CGFloat(14)), (notifications, CGFloat(12)), (split, CGFloat(10)), (modal, CGFloat(14))]
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for (view, radius) in overlays {
                XCTAssertEqual(view.layer?.borderWidth, 1)
                XCTAssertEqual(view.layer?.borderColor, skin.color("overlay-border").color.cgColor)
                XCTAssertEqual(view.layer?.cornerRadius, radius)
                XCTAssertEqual(view.layer?.masksToBounds, view === modal)
            }
            XCTAssertEqual(field.stringValue, "Retained query")
            XCTAssertTrue(window.firstResponder === focus)
            XCTAssertEqual(center.items.map(\.id), [notice]); XCTAssertTrue(center.items[0].unread)
            XCTAssertEqual(actions, 0)
        }
    }
    private final class FlippedRoot: NSView { override var isFlipped: Bool { true } }
    private func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
    private func settle(_ view: NSView) { for _ in 0..<5 { view.layoutSubtreeIfNeeded() } }
    private func fixture(flipped: Bool = false) -> (NSWindow, NSView, NSView) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = flipped ? FlippedRoot() : NSView()
        root.frame.size = NSSize(width: 640, height: 480); window.contentView = root
        let anchor = NSView(frame: NSRect(x: 30, y: flipped ? 50 : 400, width: 30, height: 32))
        root.addSubview(anchor)
        return (window,root,anchor)
    }
    private func rows(_ root: NSView) -> [NSView] {
        descendants(root).filter { String(describing: type(of: $0)) == "VMenuItem" }
    }
    func testPaddingSeparatorAndShadowSurviveAttachmentInBothCoordinateSystems() throws {
        for flipped in [false,true] {
            let (window,root,anchor) = fixture(flipped: flipped)
            defer { VMenu.close(); window.close() }
            VMenu.show(anchor: anchor, entries: [VMenuEntry("First"),.separator,VMenuEntry("Last")]); settle(root)
            let panel = try XCTUnwrap(root.subviews.last)
            XCTAssertEqual(panel.frame.width, 210)
            XCTAssertEqual(panel.frame.minX, anchor.frame.minX)
            if flipped { XCTAssertEqual(panel.frame.minY, anchor.frame.maxY+4) }
            else { XCTAssertEqual(panel.frame.maxY, anchor.frame.minY-4) }
            for row in rows(root) {
                let rect = panel.convert(row.bounds, from: row)
                XCTAssertEqual(rect.minX, 7)
                XCTAssertEqual(panel.bounds.maxX - rect.maxX, 7)
                let label = try XCTUnwrap(row.subviews.compactMap { $0 as? NSTextField }.first)
                let text = label.alignmentRect(forFrame: label.frame)
                XCTAssertEqual(text.minX, 12, accuracy: 0.5)
                XCTAssertEqual(row.bounds.maxX-text.maxX, 12, accuracy: 0.5)
                XCTAssertEqual(text.minY, 8, accuracy: 0.5)
                XCTAssertEqual(row.bounds.maxY-text.maxY, 8, accuracy: 0.5)
                XCTAssertEqual(label.font?.pointSize, 13)
                XCTAssertEqual(row.layer?.cornerRadius, 7)
            }
            let separator = try XCTUnwrap(descendants(panel).first {
                $0.bounds.height == 1 && $0.layer?.backgroundColor == Theme.line.color.cgColor })
            let wrap = try XCTUnwrap(separator.superview)
            XCTAssertEqual(wrap.bounds.height, 11)
            XCTAssertEqual(separator.frame, NSRect(x: 8, y: 5, width: wrap.bounds.width-16, height: 1))
            let shadow = try XCTUnwrap(panel.shadow)
            XCTAssertEqual(shadow.shadowOffset, NSSize(width: 0, height: Theme.isDark ? -22 : -18))
            XCTAssertEqual(shadow.shadowBlurRadius, Theme.isDark ? 30 : 25)
            XCTAssertEqual(panel.layer?.masksToBounds, false)
            XCTAssertEqual(panel.layer?.shadowOpacity, 1)
            XCTAssertEqual(panel.layer?.shadowPath?.boundingBox, panel.bounds)
        }
    }
    func testDangerOverridesDisabledColorButDisabledNeverHoversOrFires() throws {
        let (window,root,anchor) = fixture(); defer { VMenu.close(); window.close() }
        let previous = Theme.mode,oldID = Theme.appThemeID
        defer { Theme.appThemeID = oldID;Theme.mode = previous;Theme.reapply() }
        Theme.appThemeID = nil;Theme.mode = .light;Theme.reapply()
        var calls = 0
        VMenu.show(anchor: anchor, entries: [VMenuEntry("Enabled", fire: { calls += 1 }),
            VMenuEntry("Disabled", enabled: false, fire: { calls += 10 }),
            VMenuEntry("Danger disabled", red: true, enabled: false, fire: { calls += 100 }),
            VMenuEntry("Danger enabled",red:true,fire:{ calls += 1000 })]); settle(root)
        let items = rows(root); XCTAssertEqual(items.count, 4)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
            eventNumber: 0, clickCount: 1, pressure: 1))
        for row in items[1...2] {
            row.mouseEntered(with: event); row.mouseDown(with: event)
            XCTAssertNil(row.layer?.backgroundColor)
            XCTAssertTrue(VMenu.isOpen(in: window))
        }
        XCTAssertEqual(calls, 0)
        let danger = try XCTUnwrap(items[2].subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(danger.textColor, Theme.c("pillErrFg").color)
        items[0].mouseEntered(with: event)
        XCTAssertEqual(items[0].layer?.backgroundColor, Theme.RGBA(0xeef2f6).color.cgColor)
        XCTAssertTrue(items[0].layer?.animationKeys()?.isEmpty ?? true)
        items[3].mouseEntered(with:event)
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark:.light;Theme.reapply()
            XCTAssertEqual(items[0].layer?.backgroundColor,skin.color("hover-bg").color.cgColor)
            XCTAssertEqual(items[3].layer?.backgroundColor,skin.color("red-soft").color.cgColor)
            XCTAssertNil(items[1].layer?.backgroundColor);XCTAssertNil(items[2].layer?.backgroundColor)
            XCTAssertEqual(calls,0)
        }
        items[3].mouseExited(with:event);XCTAssertNil(items[3].layer?.backgroundColor)
        Theme.appThemeID=nil
        Theme.mode = .dark; Theme.reapply()
        XCTAssertEqual(items[0].layer?.backgroundColor, Theme.c("menuHover").color.cgColor)
        XCTAssertEqual(danger.textColor, Theme.c("pillErrFg").color)
        items[0].mouseExited(with: event); XCTAssertNil(items[0].layer?.backgroundColor)
        let enabled = try XCTUnwrap(items[0] as? VMenuItem)
        XCTAssertTrue(enabled.accessibilityPerformPress())
        XCTAssertFalse(enabled.accessibilityPerformPress())
        XCTAssertEqual(calls, 1); XCTAssertFalse(VMenu.isOpen(in: window))
    }
    func testMenuTypographyUsesReferenceLatinAndCJKLineBoxesAndWrapsWithoutExtraLeading() throws {
        let (window, root, anchor) = fixture()
        defer { VMenu.close(); window.close() }
        VMenu.show(anchor: anchor, entries: [VMenuEntry("Refresh"), VMenuEntry("打开"), VMenuEntry("连接 SSH…")])
        settle(root)
        let items = rows(root).compactMap { $0 as? VMenuItem }
        XCTAssertEqual(items.count, 3)
        for (item, height) in zip(items, [CGFloat(31), 34, 34]) {
            XCTAssertEqual(item.label.font?.fontName, "ArialMT")
            XCTAssertEqual(item.label.font?.pointSize, 13)
            XCTAssertEqual(item.frame.height, height)
            let rect = item.label.alignmentRect(forFrame: item.label.frame)
            XCTAssertEqual(rect.minY, 8, accuracy: 0.01)
            XCTAssertEqual(rect.height, height - 16, accuracy: 0.01)
        }
        let wrapped = VMenuItem("Long menu title Long menu title Long menu title", red: false, enabled: true)
        XCTAssertEqual(wrapped.height(for: 196), 46, "Two 15px lines plus 8px vertical padding, without adding font leading twice")
        let pair = VMenuItem("Select All", red: false, enabled: true)
        XCTAssertEqual(pair.label.attributedStringValue.size().width, 54.18994140625, accuracy: 0.000001,
                       "Match the reference's 13px auto-kerning behavior, including the t/A pair")
    }

    func testRenderedMenuGlyphsUseTheReferenceBaselineInBothCoordinateSystems() throws {
        let theme = Theme.appThemeID, mode = Theme.mode, reduce = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = theme; Theme.mode = mode; ViewEntrance.devReduceMotion = reduce; Theme.reapply() }
        Theme.appThemeID = "harbor-light"; Theme.mode = .light; ViewEntrance.devReduceMotion = true; Theme.reapply()
        for flipped in [false, true] {
            let (window, root, anchor) = fixture(flipped: flipped)
            defer { VMenu.close(); window.close() }
            root.wantsLayer = true; root.layer?.hbBg = "card"
            VMenu.show(anchor: anchor, entries: [VMenuEntry("Open"), VMenuEntry("打开")]); settle(root)
            root.displayIfNeeded(); CATransaction.flush()
            let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds)?.retagging(with: .sRGB))
            root.cacheDisplay(in: root.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsHigh)/root.bounds.height
            for (item, expectedTop) in zip(rows(root), [CGFloat(10), 11]) {
                let rect = root.convert(item.bounds, from: item)
                let top = root.isFlipped ? rect.minY : root.bounds.maxY-rect.maxY
                let left = Int((rect.minX+12)*scale), right = Int((rect.maxX-12)*scale)
                let first = Int((top+1)*scale), last = Int((top+rect.height-1)*scale)
                var inkTop: Int?
                for y in first..<last {
                    for x in left..<right {
                        let pixel = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                        if min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) < 0.97 {
                            inkTop = y; break
                        }
                    }
                    if inkTop != nil { break }
                }
                let actual = CGFloat(try XCTUnwrap(inkTop))/scale-top
                // Arial's raster ink top varies by half a point across macOS
                // releases; keep the CJK baseline exact.
                XCTAssertEqual(actual, expectedTop, accuracy: expectedTop == 10 ? 0.6 : 0.1)
            }
        }
    }

    func testWrappedMenuTextRendersEveryMeasuredLatinAndCJKLine() throws {
        let theme = Theme.appThemeID, mode = Theme.mode
        defer { Theme.appThemeID = theme; Theme.mode = mode; Theme.reapply() }
        Theme.appThemeID = "harbor-light"; Theme.mode = .light; Theme.reapply()
        let samples = [("Long menu title Long menu title Long menu title", 46, 2, CGFloat(15)),
                       (String(repeating: "打开", count: 30), 106, 5, CGFloat(18))]
        for (text, height, count, spacing) in samples {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 196, height: height),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false; defer { window.close() }
            let root = try XCTUnwrap(window.contentView)
            root.wantsLayer = true; root.layer?.hbBg = "card"
            let item = VMenuItem(text, red: false, enabled: true)
            XCTAssertEqual(item.height(for: 196), CGFloat(height))
            item.frame = root.bounds; root.addSubview(item); settle(root)
            root.displayIfNeeded(); CATransaction.flush()
            let bitmap = try XCTUnwrap(root.bitmapImageRepForCachingDisplay(in: root.bounds)?.retagging(with: .sRGB))
            root.cacheDisplay(in: root.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsHigh)/root.bounds.height
            var starts: [CGFloat] = [], previousInk = false
            for y in Int(8*scale)..<Int(CGFloat(height-8)*scale) {
                var ink = false
                for x in Int(12*scale)..<Int(184*scale) {
                    let pixel = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                    if min(pixel.redComponent, pixel.greenComponent, pixel.blueComponent) < 0.97 { ink = true; break }
                }
                if ink && !previousInk { starts.append(CGFloat(y)/scale) }
                previousInk = ink
            }
            XCTAssertEqual(starts.count, count)
            for (a, b) in zip(starts, starts.dropFirst()) { XCTAssertEqual(b-a, spacing, accuracy: 0.1) }
            XCTAssertEqual(item.label.stringValue, text)
        }
    }

    func testLongTallMenuRemainsInsideResizedWindowAndKeepsAllRowsReachable() throws {
        let (window,root,anchor) = fixture(); defer { VMenu.close(); window.close() }
        anchor.frame.origin = NSPoint(x: 600, y: 1)
        let title = String(repeating: "Long menu title ", count: 16)
        let entries = [VMenuEntry(title)] + (1..<35).map { VMenuEntry("Entry \($0)") }
        VMenu.show(anchor: anchor, entries: entries); settle(root)
        let panel = try XCTUnwrap(root.subviews.last)
        func checkEdges() {
            XCTAssertGreaterThanOrEqual(panel.frame.minX, 8)
            XCTAssertGreaterThanOrEqual(panel.frame.minY, 8)
            XCTAssertLessThanOrEqual(panel.frame.maxX, root.bounds.maxX-8)
            XCTAssertLessThanOrEqual(panel.frame.maxY, root.bounds.maxY-8)
        }
        checkEdges(); XCTAssertEqual(rows(root).count, entries.count)
        let scroll = try XCTUnwrap(descendants(panel).compactMap { $0 as? NSScrollView }.first)
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertGreaterThan(document.bounds.height, scroll.contentView.bounds.height)
        window.setContentSize(NSSize(width: 320, height: 180)); settle(root)
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02)); settle(root)
        checkEdges()
        scroll.contentView.scroll(to: NSPoint(x: 0,
            y: max(0,document.bounds.height-scroll.contentView.bounds.height))); settle(root)
        let last = try XCTUnwrap(rows(root).last)
        XCTAssertTrue(document.visibleRect.intersects(last.frame))
        XCTAssertEqual(rows(root).first?.subviews.compactMap { $0 as? NSTextField }.first?.stringValue, title)
    }
}

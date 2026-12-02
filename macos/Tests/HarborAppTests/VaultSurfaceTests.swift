import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class VaultSurfaceTests: XCTestCase {
    func testRetainedCardShadowsFollowSixSkinsHoverPressAndFinishWithoutMovingHitFrames() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; ViewEntrance.devReduceMotion = reduced; Theme.reapply() }
        ViewEntrance.devReduceMotion = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { TactileFeedback.finishAll(); window.close() }
        let host = HostCard(frame: NSRect(x: 10, y: 10, width: 300, height: 66))
        let snippet = SnippetCard(title: "Fixture", body: "printf fixture", scope: "Global")
        let known = KnownHostCard(id: "fixture", host: "example.invalid", onDelete: {})
        let panel = VPanel(), table = VTableCard()
        let segment = SSHFlowButton("Password", kind: .segment); segment.selected = true
        let target = SftpHostRow(.init(id: nil, name: "Local", subtitle: "Fixture", group: "", os: "local"))
        let page = NewTabPage(store: HostStore(vault: nil))
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let search = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier() == "new-tab-search-box" })
        let quick = try XCTUnwrap(all(page).first { String(describing: type(of: $0)) == "NewTabCard" })
        for (i, view) in [host, snippet, known, panel, table, segment, target, page].enumerated() {
            view.frame = NSRect(x: 10 + i * 10, y: 10 + i * 80, width: 300, height: 66)
            window.contentView!.addSubview(view)
        }
        window.orderFrontRegardless(); window.contentView!.layoutSubtreeIfNeeded()
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        let cards: [NSView] = [host, snippet, known]
        let frames = cards.map(\.frame)
        func check(_ view: NSView, skin: AppTheme, hot: Bool) throws {
            let shadow = try XCTUnwrap(view.shadow)
            XCTAssertEqual(shadow.shadowColor, skin.color(hot ? "shadow-hover-color" : "shadow-card-color").color)
            XCTAssertEqual(shadow.shadowBlurRadius, hot ? (skin.isDark ? 11 : 9) : (skin.isDark ? 1.5 : 1))
            XCTAssertEqual(shadow.shadowOffset.height, (view.isFlipped ? 1 : -1) * (hot ? (skin.isDark ? 8 : 6) : 1))
        }
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for view in cards + [panel, table, segment, search] { try check(view, skin: skin, hot: false) }
            for view in cards { TactileFeedback.forView(view)?.update(hovered: true, pressed: false) }
            target.mouseEntered(with: event); quick.mouseEntered(with: event)
            Theme.reapply()
            for view in cards + [quick] { try check(view, skin: skin, hot: true) }
            try check(target, skin: skin, hot: false)
            for next in AppTheme.all {
                Theme.appThemeID = next.id; Theme.mode = next.isDark ? .dark : .light; Theme.reapply()
                for view in cards + [quick] { try check(view, skin: next, hot: true) }
                try check(target, skin: next, hot: false)
            }
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for view in cards { TactileFeedback.forView(view)?.update(hovered: true, pressed: true); try check(view, skin: skin, hot: false) }
            for view in cards { TactileFeedback.forView(view)?.finish(); try check(view, skin: skin, hot: false) }
            target.mouseExited(with: event); quick.mouseExited(with: event)
            XCTAssertEqual(cards.map(\.frame), frames)
        }
    }
    func testShadowThemeBindingDoesNotKeepAViewAlive() {
        weak var retained: NSView?
        autoreleasepool {
            let view = NSView(); retained = view; vApplySurfaceShadow(view)
        }
        XCTAssertNil(retained)
        Theme.reapply()
    }
    func testExistingCardsKeepSemanticBordersThroughSkinHoverDragAndKeyboardFocus() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let host = HostCard(frame: NSRect(x: 20, y: 20, width: 300, height: 66))
        let snippet = SnippetCard(title: "Fixture", body: "printf fixture", scope: "Global")
        let known = KnownHostCard(id: "fixture", host: "example.invalid", onDelete: {})
        let panel = VPanel(), table = VTableCard()
        for (index, view) in [host, snippet, known, panel, table].enumerated() {
            view.frame = NSRect(x: 20 + (index % 2) * 400, y: 20 + (index / 2) * 180, width: 300, height: 120)
            window.contentView!.addSubview(view)
        }
        window.contentView!.layoutSubtreeIfNeeded()
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for layer in [host.layer, snippet.layer, panel.layer] {
                XCTAssertEqual(layer?.borderWidth, 1)
                XCTAssertEqual(layer?.borderColor, skin.color("card-border").color.cgColor)
            }
            XCTAssertEqual(table.contentSurface.layer?.borderWidth, 1)
            XCTAssertEqual(table.contentSurface.layer?.borderColor, skin.color("card").color.cgColor)
            XCTAssertEqual(known.layer?.borderColor, skin.color("line").color.cgColor)
            host.mouseEntered(with: event); snippet.mouseEntered(with: event); known.mouseEntered(with: event)
            for next in AppTheme.all {
                Theme.appThemeID = next.id; Theme.mode = next.isDark ? .dark : .light; Theme.reapply()
                for layer in [host.layer, snippet.layer, known.layer] {
                    XCTAssertEqual(layer?.borderColor, next.color("line-strong").color.cgColor)
                }
            }
            host.setHostDragging(true); XCTAssertEqual(host.layer?.borderColor?.alpha, 0)
            host.setHostDragging(false)
            host.mouseExited(with: event); snippet.mouseExited(with: event); known.mouseExited(with: event)
            XCTAssertTrue(window.makeFirstResponder(known))
            XCTAssertEqual(known.deleteButton.alphaValue, 1)
            XCTAssertEqual(known.layer?.borderColor, Theme.line.color.cgColor)
            window.makeFirstResponder(nil)
            XCTAssertEqual(known.deleteButton.alphaValue, 0)
            XCTAssertEqual(host.layer?.borderColor, Theme.c("cardBorder").color.cgColor)
            XCTAssertEqual(snippet.layer?.borderColor, Theme.c("cardBorder").color.cgColor)
        }
        XCTAssertEqual(table.contentSurface.layer?.masksToBounds, true)
        XCTAssertEqual(table.layer?.masksToBounds, false)
    }
    func testPanelHeadingHasItsOwnSizeAndFollowingGap() throws {
        let panel = VPanel()
        let heading = vPanelTitle("Fixture", icon: "palette")
        panel.append(heading); panel.append(vLabel("Content"))
        let label = try XCTUnwrap((heading as? NSStackView)?.arrangedSubviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(label.font?.pointSize, 13.5)
        XCTAssertEqual(panel.customSpacing(after: heading), 12)
        XCTAssertEqual(panel.edgeInsets.top, 18)
        XCTAssertEqual(panel.edgeInsets.left, 18)
        // Other section headings keep their separate existing style.
        XCTAssertEqual(vSectionTitle("Other").font?.pointSize, 13)
    }
    func testCardClipsContentWithoutClippingItsOuterShadow() throws {
        let card = VCard(), table = VTableCard()
        for (outer, inner) in [(card as NSView, card.box.superview), (table as NSView, table.scroll.superview)] {
            let inner = try XCTUnwrap(inner)
            XCTAssertFalse(inner === outer)
            XCTAssertEqual(outer.layer?.masksToBounds, false)
            XCTAssertEqual(inner.layer?.masksToBounds, true)
            XCTAssertEqual(inner.layer?.cornerRadius, 10)
            XCTAssertNotNil(outer.shadow)
            XCTAssertEqual(outer.shadow?.shadowOffset, NSSize(width: 0, height: -1))
        }
    }
    func testShadowSurvivesAttachmentAndTracksResizedPanelBounds() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        let root = try XCTUnwrap(window.contentView)
        let panel = VPanel(); panel.frame = NSRect(x: 20, y: 20, width: 320, height: 200)
        root.addSubview(panel)
        panel.needsLayout = true; root.layoutSubtreeIfNeeded()
        let shadow = try XCTUnwrap(panel.shadow)
        XCTAssertEqual(shadow.shadowBlurRadius, 1)
        XCTAssertEqual(shadow.shadowOffset, NSSize(width: 0, height: 1))
        let color = try XCTUnwrap((shadow.shadowColor as? NSColor)?.usingColorSpace(.sRGB))
        XCTAssertEqual(color.alphaComponent, 0.05, accuracy: 0.0001)
        XCTAssertEqual(color.redComponent, Theme.c("shadow-card-color").r, accuracy: 0.0001)
        XCTAssertEqual(panel.layer?.masksToBounds, false)
        panel.setFrameSize(NSSize(width: 240, height: 180))
        panel.needsLayout = true; panel.layoutSubtreeIfNeeded()
        XCTAssertEqual(panel.layer?.shadowPath?.boundingBox.width, 240)
        XCTAssertEqual(panel.layer?.shadowPath?.boundingBox.height, 180)
        withExtendedLifetime(window) {}
    }
}

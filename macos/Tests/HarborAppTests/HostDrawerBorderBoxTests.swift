import AppKit
import HarborKit
import XCTest
@testable import Harbor
final class HostDrawerBorderBoxTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testDrawerKeepsItsHeaderRowsAndLiveActionsInsideTheInheritedModalBorder() throws {
        var host = HostRec(id: "drawer-border-fixture")
        host.proto = "local"; host.os = "local"; host.name = "Local shell"; host.user = "local-user"; host.port = 0
        let drawer = HostDrawer(host: host, store: HostStore(), frame: NSRect(x: 0, y: 0, width: 400, height: 848))
        var actions: [String] = []
        drawer.onConnect = { actions.append("connect:"+$0.id) }; drawer.onEdit = { actions.append("edit:"+$0.id) }
        drawer.onDup = { actions.append("duplicate:"+$0.id) }; drawer.onDel = { actions.append("delete:"+$0.id) }
        drawer.onClose = { actions.append("close") }
        for size in [NSSize(width: 400, height: 848), NSSize(width: 320, height: 480), NSSize(width: 400, height: 848)] {
            drawer.setFrameSize(size)
            for _ in 0..<8 { drawer.needsLayout = true; drawer.layoutSubtreeIfNeeded() }
            let views = all(drawer), close = try XCTUnwrap(views.compactMap { $0 as? ModalCloseButton }.first)
            let scroll = try XCTUnwrap(views.compactMap { $0 as? NSScrollView }.first)
            let foot = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == "drawer-footer" })
            let row = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == "drawer-row-protocol" })
            let icon = try XCTUnwrap(drawer.subviews.first { $0.layer?.cornerRadius == 9 })
            XCTAssertEqual(drawer.layer?.borderWidth, 1)
            XCTAssertEqual(drawer.layer?.borderColor, Theme.c("overlayBorder").color.cgColor)
            XCTAssertEqual(drawer.layer?.cornerRadius, 12)
            XCTAssertEqual(drawer.layer?.maskedCorners, [.layerMinXMinYCorner])
            XCTAssertEqual(icon.frame.origin, NSPoint(x: 23, y: 19))
            XCTAssertEqual(close.frame.minY, 22, accuracy: 0.01)
            XCTAssertEqual(size.width-close.frame.maxX, 23, accuracy: 0.01)
            XCTAssertEqual(scroll.frame.minX, 1, accuracy: 0.01)
            XCTAssertEqual(scroll.frame.minY, 58, accuracy: 0.01)
            XCTAssertEqual(scroll.frame.width, size.width-2, accuracy: 0.01)
            XCTAssertEqual(foot.frame.maxY, size.height-1, accuracy: 0.01)
            XCTAssertEqual(foot.frame.minX, 1, accuracy: 0.01)
            XCTAssertEqual(drawer.convert(row.bounds, from: row).minX, 23, accuracy: 0.01)
            for id in ["drawer-connect", "drawer-edit", "drawer-dup", "drawer-del"] {
                let button = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == id } as? NSButton)
                let rect = drawer.convert(button.bounds, from: button)
                XCTAssertTrue(drawer.bounds.contains(rect))
                if id == "drawer-connect" { XCTAssertEqual(rect.minX, 23, accuracy: 0.01) }
                if id == "drawer-del" { XCTAssertEqual(size.width-rect.maxX, 23, accuracy: 0.01) }
            }
        }
        for id in ["drawer-connect", "drawer-edit", "drawer-dup", "drawer-del", "drawer-close"] {
            try XCTUnwrap(all(drawer).first { $0.accessibilityIdentifier() == id } as? NSButton).performClick(nil)
        }
        XCTAssertEqual(actions, ["connect:", "edit:", "duplicate:", "delete:"].map { $0+host.id } + ["close"])
    }
}

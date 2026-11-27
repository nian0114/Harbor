import AppKit
import XCTest
@testable import Harbor

final class AccountRouteLayoutTests: XCTestCase {
    private func settle(_ window: NSWindow) {
        for _ in 0..<8 {
            window.contentView?.needsLayout = true
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
        }
    }
    func testNormalAccountFooterRoutePreservesViewportAndSidebarBreakpoint() throws {
        let window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1400,height: 900),
            styleMask: [.borderless,.resizable],backing: .buffered,defer: false)
        window.isReleasedWhenClosed = false
        let vault = VaultTab()
        vault.view.frame = window.contentView!.bounds; vault.view.autoresizingMask = [.width,.height]
        window.contentView!.addSubview(vault.view)
        vault.sidebar.onSelect = { vault.showSection($0) }
        defer { vault.sidebar.onSelect = nil }
        for width: CGFloat in [1400,901,900,640,1400] {
            window.setContentSize(NSSize(width: width,height: 480)); settle(window)
            vault.showSection(0); settle(window)
            vault.sidebar.account.performClick(nil); settle(window)
            XCTAssertNotNil(vault.accountRef)
            XCTAssertEqual(window.contentView!.bounds.size,NSSize(width: width,height: 480))
            XCTAssertEqual(vault.sidebar.compact,width<=900)
            XCTAssertEqual(vault.sidebar.bounds.width,width<=900 ? 62 : 200,accuracy: 0.5)
            XCTAssertEqual(vault.sectionArea.bounds.width,width-(width<=900 ? 62 : 200),accuracy: 0.5)
            let page = try XCTUnwrap(vault.accountRef)
            let scroll = try XCTUnwrap(page.subviews.first as? NSScrollView)
            let document = try XCTUnwrap(scroll.documentView)
            let panel = try XCTUnwrap(document.subviews.compactMap { $0 as? VPanel }.first)
            let card = panel.convert(panel.bounds,to: document)
            XCTAssertEqual(card.width,min(460,document.bounds.width-36),accuracy: 0.5)
            XCTAssertEqual(card.midX,document.bounds.midX,accuracy: 0.5)
        }
        withExtendedLifetime(window) {}
    }
}

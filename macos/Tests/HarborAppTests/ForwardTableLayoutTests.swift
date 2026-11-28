import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ForwardTableLayoutTests: XCTestCase {
    private func descendants(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(descendants) }
    func testHeadersAndEndpointsKeepEqualColumnsThroughRealWindowResizing() throws {
        let vault = try XCTUnwrap(Vault.shared.vault)
        let rule = try XCTUnwrap(hb_obj_new("forward")); defer { hb_obj_free(rule) }
        hb_obj_set_str(rule, "kind", "local"); hb_obj_set_str(rule, "bind_addr", "127.0.0.1")
        hb_obj_set_int(rule, "bind_port", 23456); hb_obj_set_str(rule, "dest_addr", "legacy.internal")
        hb_obj_set_int(rule, "dest_port", 3306)
        XCTAssertEqual(hb_vault_put(vault, rule), HB_OK)
        defer { Vault.shared.delete(String(cString: hb_obj_id(rule))) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900), styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let page = ForwardPage(frame: window.contentView!.bounds)
        page.autoresizingMask = [.width, .height]; window.contentView!.addSubview(page)
        for width: CGFloat in [1400, 640, 900, 1400] {
            window.setContentSize(NSSize(width: width, height: 700))
            for _ in 0..<5 { window.contentView!.layoutSubtreeIfNeeded() }
            let fields = descendants(page).compactMap { $0 as? NSTextField }
            let titles = [L("类型"), L("监听"), L("目标"), L("经由 SSH 主机"), L("流量"), L("状态")]
            let headers = try titles.map { text in try XCTUnwrap(fields.first { $0.stringValue == text }) }
            let widths = headers.map { $0.alignmentRect(forFrame: $0.frame).width }
            for value in widths { XCTAssertEqual(value, widths[0], accuracy: 0.5) }
            let bind = try XCTUnwrap(fields.first { $0.stringValue == "127.0.0.1:23456" })
            XCTAssertEqual(bind.font?.pointSize, 13)
            XCTAssertEqual(bind.alignmentRect(forFrame: bind.frame).width, widths[1], accuracy: 0.5)
            let frame = bind.convert(bind.bounds, to: page)
            XCTAssertLessThanOrEqual(frame.maxX, width-18)
            XCTAssertEqual(window.contentView!.bounds.width, width, accuracy: 0.5)
        }
    }
}

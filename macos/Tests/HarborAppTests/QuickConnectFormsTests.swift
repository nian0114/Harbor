import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class QuickConnectFormsTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func submit(_ field: NSTextField) {
        XCTAssertTrue(NSApp.sendAction(field.action!,to:field.target,from:field))
    }
    func testHostsReturnAndConnectButtonAcceptBothForms() throws {
        let page = HostsPage(frame:NSRect(x:0,y:0,width:1200,height:800))
        let search = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="hosts-search" } as? NSTextField)
        let connect = try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="hosts-connect" } as? NSButton)
        var targets: [String] = []
        page.onQuick = { targets.append($0) }
        page.onConnect = { _ in XCTFail("A temporary target must not use an old saved selection") }
        page.devSearch("root@203.0.113.10:2222");submit(search)
        page.devSearch("ssh root@203.0.113.10:2222");connect.performClick(nil)
        XCTAssertEqual(targets,["root@203.0.113.10:2222","root@203.0.113.10:2222"])
        XCTAssertEqual(search.stringValue,"")
        for invalid in ["ssh ","ssh root@host command","ssh root@host:0"] {
            page.devSearch(invalid);submit(search)
            XCTAssertEqual(search.stringValue,invalid)
        }
        XCTAssertEqual(targets.count,2)
    }
    func testNewTabUsesTheSameResolverForBothFormsAndRejectsOptions() {
        let page = NewTabPage()
        var targets: [HostConnectIntent] = []
        page.onConnect = { targets.append($0) }
        for input in ["root@203.0.113.10","ssh root@203.0.113.10","ssh user@[::1]:2200"] {
            page.search.stringValue = input;page.reload();submit(page.search)
        }
        XCTAssertEqual(targets,[.quick("root@203.0.113.10"),.quick("root@203.0.113.10"),.quick("user@[::1]:2200")])
        page.search.stringValue = "ssh -p 2222 root@host";page.reload();submit(page.search)
        XCTAssertEqual(targets.count,3)
    }
    func testBothPagesAdvertiseBothAcceptedForms() throws {
        let hosts = HostsPage(frame:NSRect(x:0,y:0,width:1200,height:800)),new = NewTabPage()
        let search = try XCTUnwrap(all(hosts).first { $0.accessibilityIdentifier()=="hosts-search" } as? NSTextField)
        XCTAssertEqual(search.placeholderAttributedString?.string,new.search.placeholderAttributedString?.string)
        XCTAssertTrue(search.placeholderAttributedString?.string.contains("user@host[:port] / ssh user@host[:port]")==true)
    }
}

import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class QuickConnectFormsTests: XCTestCase {
    func testQuickProtocolsOnBothPages() throws {
        let hosts = HostsPage(frame:NSRect(x:0,y:0,width:1000,height:700))
        let search = try XCTUnwrap(all(hosts).first { $0.accessibilityIdentifier()=="hosts-search" } as? NSTextField)
        let page = NewTabPage()
        var results:[HostConnectIntent] = []
        hosts.onQuick = { results.append(.quick($0)) }
        hosts.onDesktopQuick = { results.append(.desktop($0)) }
        page.onConnect = { results.append($0) }
        func both(_ raw:String) {
            results.removeAll()
            hosts.devSearch(raw); submit(search)
            page.search.stringValue = raw; page.reload(); submit(page.search)
        }
        both("ssh root@10.10.10.10 -p 61234")
        XCTAssertEqual(results,Array(repeating:.quick("root@10.10.10.10:61234"),count:2))
        for (raw,scheme,user,port,password) in [
            ("rdp://aaa:vvv@1.1.1.1","rdp","aaa",3389,"vvv"),
            ("rdp://1.1.1.1","rdp","",3389,""),
            ("rdp://aaa@1.1.1.1:3389","rdp","aaa",3389,""),
            ("vnc://1.1.1.1","vnc","",5900,""),
            ("vnc://aaa:vv%40v@1.1.1.1:5901","vnc","aaa",5901,"vv@v")
        ] {
            both(raw)
            XCTAssertEqual(results.count,2)
            XCTAssertEqual(search.stringValue,"")
            XCTAssertEqual(page.search.stringValue,"")
            for result in results {
                guard case .desktop(let target) = result else { return XCTFail() }
                XCTAssertEqual(target.user,user)
                XCTAssertEqual(target.password ?? "",password)
                XCTAssertEqual(target.port,port)
                XCTAssertEqual(target.description,"\(scheme.uppercased()) 1.1.1.1:\(port)")
                let tab = DesktopTab(hostId:"",title:target.description,quick:target)
                defer { tab.kill() }
                XCTAssertEqual(tab.onboarding?.host.address,"1.1.1.1")
                XCTAssertEqual(tab.onboarding?.host.proto,scheme)
                XCTAssertNil(tab.layoutForRestoration())
            }
        }
        for invalid in ["ssh user@host -p 0","ssh host:22 -p 23","ssh host -p 2222 command",
                        "rdp://","vnc://host:65536","rdp://host:0","vnc://host/path","rdp://host:bad"] {
            XCTAssertNil(HostConnectIntent.resolve(invalid,hosts:[]))
        }
    }
    func testHostsSearchCommandEditing() throws {
        let window = MainWindow(startServices:false)
        defer { window.close() }
        window.alphaValue = 0
        window.makeKeyAndOrderFront(nil)
        let field = try XCTUnwrap(all(try XCTUnwrap(window.contentView)).first {
            $0.accessibilityIdentifier() == "hosts-search"
        } as? NSTextField)
        field.stringValue = "ssh example.org"
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        let board = NSPasteboard.general
        let saved = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType:type) { copy.setData(data,forType:type) }
            }
            return copy
        }
        defer {
            board.clearContents()
            if !saved.isEmpty { board.writeObjects(saved) }
        }
        func key(_ letter:String, _ code:UInt16, equivalent:Bool = false) throws {
            let event = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown, location:.zero, modifierFlags:.command,
                timestamp:0, windowNumber:window.windowNumber, context:nil, characters:letter,
                charactersIgnoringModifiers:letter, isARepeat:false, keyCode:code))
            if equivalent { XCTAssertTrue(window.performKeyEquivalent(with:event)) }
            else { window.sendEvent(event) }
            XCTAssertTrue(window.firstResponder === editor)
        }
        board.clearContents()
        editor.setSelectedRange(NSRange(location:4,length:11))
        try key("c",8)
        XCTAssertEqual(board.string(forType:.string),"example.org")
        editor.setSelectedRange(NSRange(location:0,length:4))
        try key("x",7)
        XCTAssertEqual(editor.string,"example.org")
        XCTAssertEqual(board.string(forType:.string),"ssh ")
        try key("v",9)
        XCTAssertEqual(editor.string,"ssh example.org")
        try key("a",0,equivalent:true)
        try key("x",7,equivalent:true)
        XCTAssertEqual(editor.string,"")
        try key("v",9,equivalent:true)
        XCTAssertEqual(editor.string,"ssh example.org")
    }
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
        for example in ["user@host[:port]", "ssh user@host -p", "rdp://", "vnc://"] {
            XCTAssertTrue(search.placeholderAttributedString?.string.contains(example)==true)
        }
    }
}

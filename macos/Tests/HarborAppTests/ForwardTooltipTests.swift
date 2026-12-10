import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class ForwardTooltipTests:XCTestCase {
    private final class PointerWindow:NSWindow {
        var pointer:NSPoint = .zero
        override var isVisible:Bool { true }
        override var mouseLocationOutsideOfEventStream:NSPoint { pointer }
    }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    func testActualForwardFailureHintBelongsToStatusAndCannotCoverEndpointsOrActions() throws {
        guard let data = ProcessInfo.processInfo.environment["HARBOR_DATA_DIR"],
              URL(fileURLWithPath:data).resolvingSymlinksInPath().path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path+"/") else {
            throw XCTSkip("Use the isolated controller test runner")
        }
        let vault = try XCTUnwrap(Vault.shared.vault),rule = try XCTUnwrap(hb_obj_new("forward"))
        defer { hb_obj_free(rule) }
        hb_obj_set_str(rule,"kind","local");hb_obj_set_str(rule,"bind_addr","127.0.0.1")
        hb_obj_set_int(rule,"bind_port",23456);hb_obj_set_str(rule,"dest_addr","example.test");hb_obj_set_int(rule,"dest_port",3306)
        XCTAssertEqual(hb_vault_put(vault,rule),HB_OK)
        let id = String(cString:hb_obj_id(rule)),manager = ForwardMgr.shared,previousWindow = manager.window
        let previousNotifier = NotifyCenter.shared.system
        NotifyCenter.shared.system = NoopSystemNotifier();manager.window = nil
        defer { manager.removeRun(id);Vault.shared.delete(id);manager.window = previousWindow;NotifyCenter.shared.system = previousNotifier }
        let window = PointerWindow(contentRect:NSRect(x:0,y:0,width:1400,height:900),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;defer { window.contentView = NSView();window.close() }
        let page = ForwardPage(frame:window.contentView!.bounds);window.contentView = page
        manager.start(id) // Missing window fails before opening any connection.
        for _ in 0..<5 { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01));page.layoutSubtreeIfNeeded() }
        XCTAssertEqual(manager.status(id).state,.failed)
        let row = try XCTUnwrap(all(page).compactMap { $0 as? ForwardTableRow }.first { $0.accessibilityIdentifier() == "fwd-row-"+id })
        let pill = try XCTUnwrap(row.contents[5] as? VPill)
        XCTAssertNil(row.toolTip)
        XCTAssertEqual(pill.toolTip,L("窗口未就绪"));XCTAssertEqual(pill.accessibilityHelp(),pill.toolTip)
        pill.updateTrackingAreas()
        let tag = try XCTUnwrap(pill.scopedToolTip.tag),local = NSPoint(x:pill.bounds.midX,y:pill.bounds.midY)
        window.pointer = pill.convert(local,to:nil)
        XCTAssertEqual(pill.scopedToolTip.view(pill,stringForToolTip:tag,point:local,userData:nil),pill.toolTip)
        for cell in [row.contents[1],row.contents[2],row.contents[6]] {
            window.pointer = cell.convert(NSPoint(x:cell.bounds.midX,y:cell.bounds.midY),to:nil)
            XCTAssertEqual(pill.scopedToolTip.view(pill,stringForToolTip:tag,point:local,userData:nil),"")
        }
        XCTAssertEqual(all(row.contents[6]).compactMap { $0 as? NSButton }.compactMap(\.toolTip).sorted(),[L("编辑"),L("删除规则")].sorted())
    }
}

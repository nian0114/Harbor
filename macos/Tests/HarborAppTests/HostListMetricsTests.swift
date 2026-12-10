import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class HostListMetricsTests: XCTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func settle(_ view:NSView) { for _ in 0..<5 { view.needsLayout=true;view.layoutSubtreeIfNeeded() } }
    func testHostListKeepsFullWidthAndReferenceLineBoxesAcrossResizeAndOverflow() throws {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:848),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let page=HostsPage(frame:window.contentView!.bounds);page.autoresizingMask=[.width,.height];window.contentView=page
        let prefix="List-metrics-"+UUID().uuidString
        var ids:[String]=[]
        defer { ids.forEach { Vault.shared.delete($0) };window.close() }
        for index in 0..<60 {
            var host=HostRec(id:"");host.name=prefix+String(index);host.proto="local";host.os="local"
            let object=try XCTUnwrap(page.store.apply(host));ids.append(String(cString:hb_obj_id(object)))
        }
        page.reload();page.devSearch(prefix);page.devMode(list:true)
        let table=try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
        let scroll=try XCTUnwrap(table.enclosingScrollView)
        let surface=try XCTUnwrap(all(page).compactMap { $0 as? HostListSurface }.first)
        for width:CGFloat in [1200,701,700,440,1200] {
            window.setContentSize(NSSize(width:width,height:848));settle(page)
            XCTAssertEqual(table.rowHeight,50);if width >= 700 { XCTAssertEqual(table.headerView?.frame.height,40) }
            else { XCTAssertGreaterThanOrEqual(table.headerView?.frame.height ?? 0,40) }
            XCTAssertEqual(scroll.scrollerStyle,.overlay);XCTAssertTrue(scroll.autohidesScrollers)
            XCTAssertEqual(scroll.contentView.bounds.width,surface.contentSurface.bounds.width,accuracy:0.1)
            XCTAssertEqual(table.tableColumns.reduce(0) { $0+$1.width },scroll.contentView.bounds.width,accuracy:0.1)
            XCTAssertEqual(table.frame.width,scroll.contentView.bounds.width,accuracy:0.1)
            XCTAssertEqual(table.rect(ofRow:0).width,scroll.contentView.bounds.width,accuracy:0.1)
            XCTAssertEqual(table.rect(ofRow:59).maxY,3000)
            XCTAssertGreaterThanOrEqual(table.frame.height,table.rect(ofRow:59).maxY)
            table.scrollRowToVisible(59);settle(page)
            XCTAssertTrue(table.visibleRect.contains(table.rect(ofRow:59)))
            table.scrollRowToVisible(0);settle(page)
            XCTAssertTrue(table.visibleRect.contains(table.rect(ofRow:0)))
        }
        for id in ids.dropFirst(2) { Vault.shared.delete(id) }
        page.reload();settle(page)
        XCTAssertEqual(table.numberOfRows,2)
        XCTAssertEqual(surface.frame.height,141) // collapsed outer border contributes one point
        XCTAssertEqual(scroll.contentView.bounds.width,surface.contentSurface.bounds.width,accuracy:0.1)
        withExtendedLifetime(window) {}
    }
    func testListConnectKeepsItsActionAndTwentySevenPointLineBoxInsideFiftyPointRows() throws {
        let page=HostsPage(frame:NSRect(x:0,y:0,width:1200,height:848))
        let prefix="List-connect-"+UUID().uuidString
        var host=HostRec(id:"");host.name=prefix;host.proto="local";host.os="local"
        let object=try XCTUnwrap(page.store.apply(host)),id=String(cString:hb_obj_id(object))
        defer { Vault.shared.delete(id) }
        page.reload();page.devSearch(prefix);page.devMode(list:true);settle(page)
        let table=try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
        let actionColumn=try XCTUnwrap(table.tableColumns.first { $0.identifier.rawValue=="go" })
        let cell=try XCTUnwrap(page.tableView(table,viewFor:actionColumn,row:0))
        let button=try XCTUnwrap(cell.subviews.compactMap { $0 as? HBtn }.first)
        XCTAssertEqual(button.paddedContentSize.height,27);XCTAssertEqual(button.frame.height,27)
        XCTAssertEqual(button.frame.midY,25)
        var connected:[String]=[];page.onConnect={ connected.append($0.id) }
        button.performClick(nil);XCTAssertEqual(connected,[id])
        XCTAssertEqual((page.tableView(table,viewFor:table.tableColumns[2],row:0) as? HostListCell)?.label.font?.pointSize,12.5)
    }
}

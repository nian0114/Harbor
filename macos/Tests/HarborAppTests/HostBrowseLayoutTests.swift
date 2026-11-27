import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class HostBrowseLayoutTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func settle(_ view: NSView) { for _ in 0..<5 { view.needsLayout=true; view.layoutSubtreeIfNeeded() } }
    func testGridFillsActualClipWidthWithoutMagicScrollbarOrOnePointLoss() throws {
        let page=HostsPage(frame: NSRect(x: 0,y: 0,width: 1000,height: 800)); settle(page)
        let grid=try XCTUnwrap(all(page).compactMap { $0 as? NSCollectionView }.first)
        let scroll=try XCTUnwrap(grid.enclosingScrollView);scroll.tile();settle(page)
        let layout=try XCTUnwrap(grid.collectionViewLayout as? NSCollectionViewFlowLayout)
        let available=scroll.contentView.bounds.width-36
        let columns=max(1,floor((available+12)/312))
        let actual=layout.itemSize.width*columns+12*(columns-1)
        XCTAssertLessThanOrEqual(actual,available+0.5)
        XCTAssertLessThanOrEqual(available-actual,columns/2+0.01)
        XCTAssertEqual(layout.itemSize.height,66)
    }
    func testNarrowListColumnsFitTheirRealClipWidth() throws {
        let page=HostsPage(frame: NSRect(x: 0,y: 0,width: 578,height: 600));page.devMode(list: true);settle(page)
        let table=try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
        let available=try XCTUnwrap(table.enclosingScrollView).contentView.bounds.width
        XCTAssertEqual(table.tableColumns.reduce(0) { $0+$1.width },available,accuracy: 0.5)
        XCTAssertEqual(table.tableColumns[0].width,available*0.34,accuracy: 0.5)
        XCTAssertEqual(table.tableColumns.last?.width,86)
    }
    func testSelectionDoesNotStickHoverAndLongNameKeepsLocalBadgeVisible() throws {
        let card=HostCard(frame: NSRect(x: 0,y: 0,width: 300,height: 66))
        var host=HostRec(id: "long-host");host.proto="local";host.os="local";host.name=String(repeating: "long-",count: 20)
        card.host=host;card.selected=true;settle(card)
        XCTAssertEqual(card.layer?.shadowOpacity ?? 0,0.05,accuracy: 0.001)
        let badge=try XCTUnwrap(all(card).compactMap { $0 as? NSTextField }.first { $0.stringValue==L("本地") })
        XCTAssertFalse(badge.isHidden)
        let name=try XCTUnwrap(all(card).compactMap { $0 as? NSTextField }.first { $0.stringValue==host.name })
        XCTAssertLessThanOrEqual(name.frame.maxX+7,badge.frame.minX+0.5)
    }
    func testQuickbarFocusTracksSearchAndBothButtonsWithoutBlur() throws {
        let window=NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1000,height: 800),styleMask: [.borderless,.resizable],backing: .buffered,defer: false)
        window.isReleasedWhenClosed=false
        let page=HostsPage(frame: window.contentView!.bounds);window.contentView!.addSubview(page);settle(page)
        let box=try XCTUnwrap(all(page).first { $0.accessibilityIdentifier()=="hosts-quickbar" } as? ModalFieldBox)
        for id in ["hosts-search","hosts-palette","hosts-connect"] {
            let control=try XCTUnwrap(all(box).first { $0.accessibilityIdentifier()==id })
            XCTAssertTrue(window.makeFirstResponder(control));box.needsLayout=true;settle(box)
            XCTAssertTrue(box.isInputFocused,id)
            let halo=try XCTUnwrap(box.layer?.sublayers?.first { $0.borderWidth==3 })
            XCTAssertFalse(halo.isHidden);XCTAssertEqual(halo.borderColor?.alpha ?? 0,0.15,accuracy: 0.001)
            XCTAssertEqual(halo.shadowOpacity,0)
        }
        window.makeFirstResponder(nil);box.needsLayout=true;settle(box);XCTAssertFalse(box.isInputFocused)
        withExtendedLifetime(window) {}
    }
    func testGroupRebuildPreservesTheFocusedFilterButton() throws {
        let window=NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1000,height: 800),styleMask: [.borderless],backing: .buffered,defer: false)
        window.isReleasedWhenClosed=false
        let page=HostsPage(frame: window.contentView!.bounds);window.contentView!.addSubview(page);settle(page)
        let chip=try XCTUnwrap(all(page).compactMap { $0 as? HostGroupChip }.first)
        let id=chip.accessibilityIdentifier()
        XCTAssertTrue(window.makeFirstResponder(chip));chip.performClick(nil);settle(page)
        XCTAssertEqual((window.firstResponder as? NSView)?.accessibilityIdentifier(),id)
        XCTAssertFalse(window.firstResponder===chip)
        withExtendedLifetime(window) {}
    }
    func testCardNormalMouseHandlersReopenAndDoubleClickConnectsOnce() throws {
        let card=HostCard(frame: NSRect(x: 0,y: 0,width: 300,height: 66))
        var host=HostRec(id: "repeat");host.name="Repeat";card.host=host
        var opens=0,connections=0;card.onOpen={ _ in opens+=1 };card.onGo={ _ in connections+=1 }
        func click(_ count: Int) throws {
            let event=try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,location: NSPoint(x: 80,y: 30),modifierFlags: [],timestamp: 0,windowNumber: 0,context: nil,eventNumber: 0,clickCount: count,pressure: 1))
            card.mouseDown(with: event)
        }
        try click(1);card.selected=true;try click(1);try click(2)
        XCTAssertEqual(opens,2);XCTAssertEqual(connections,1)
    }

}

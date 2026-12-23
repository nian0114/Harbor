import AppKit
import XCTest
import HarborKit
import CHarbor
@testable import Harbor

final class HostBrowseLayoutTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func settle(_ view: NSView) { for _ in 0..<5 { view.needsLayout=true; view.layoutSubtreeIfNeeded() } }
    func testCardPaddingIncludesItsBorderAndKeepsBadgesAwayFromConnect() throws {
        let card = HostCard(frame: NSRect(x: 0, y: 0, width: 300, height: 66))
        let tile = try XCTUnwrap(card.subviews.compactMap { $0 as? PassView }.first)
        let connect = try XCTUnwrap(card.subviews.compactMap { $0 as? NSButton }.first)
        for proto in ["ssh", "local"] {
            var host = HostRec(id: "padding-fixture"); host.proto = proto; host.os = proto == "local" ? "local" : "ubuntu"
            host.name = String(repeating: "Long 主机 ", count: 20); host.tunnel = "ssh"
            card.host = host
            let name = try XCTUnwrap(card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == host.name })
            let subtitle = try XCTUnwrap(card.subviews.first { $0.accessibilityIdentifier() == "host-subtitle-" + host.id })
            for width: CGFloat in [300, 380, 640, 300] {
                card.setFrameSize(NSSize(width: width, height: 66)); settle(card)
                XCTAssertEqual(tile.frame, NSRect(x: 16, y: 14, width: 38, height: 38))
                XCTAssertEqual(connect.frame, NSRect(x: width - 46, y: 18, width: 30, height: 30))
                XCTAssertEqual(name.frame.minX, tile.frame.maxX + 12)
                XCTAssertEqual(subtitle.frame.minX, name.frame.minX)
                XCTAssertEqual(subtitle.frame.maxX, connect.frame.minX - 12)
                XCTAssertEqual(name.frame.union(subtitle.frame).midY, card.bounds.midY)
                for tag in card.subviews.compactMap({ $0 as? HostTagLabel }) {
                    if tag.isHidden {
                        XCTAssertTrue(card.toolTip?.contains(tag.stringValue) == true)
                        continue
                    }
                    XCTAssertGreaterThanOrEqual(tag.frame.minX, name.frame.maxX + 7)
                    XCTAssertLessThanOrEqual(tag.frame.maxX, connect.frame.minX - 12)
                }
            }
        }
    }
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
    func testSparseGridUsesAdjacentLeadingColumnsOnFirstDisplayAndResize() throws {
        let store=HostStore(), prefix="Sparse-grid-"+UUID().uuidString
        var ids: [String]=[]
        defer { ids.forEach { Vault.shared.delete($0) } }
        for index in 0..<2 {
            var host=HostRec(id: "");host.name=prefix+String(index);host.proto="local";host.os="local"
            let object=try XCTUnwrap(store.apply(host));ids.append(String(cString:hb_obj_id(object)))
        }
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:818),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let page=HostsPage(frame:window.contentView!.bounds);page.autoresizingMask=[.width,.height]
        window.contentView=page;page.devSearch(prefix)
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }
        for width:CGFloat in [1200,900,640,1200] {
            window.setContentSize(NSSize(width:width,height:818));settle(page)
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.03));settle(page)
            let grid=try XCTUnwrap(all(page).compactMap { $0 as? NSCollectionView }.first)
            grid.layoutSubtreeIfNeeded()
            let layout=try XCTUnwrap(grid.collectionViewLayout)
            let first=try XCTUnwrap(layout.layoutAttributesForItem(at:IndexPath(item:0,section:0))).frame
            let second=try XCTUnwrap(layout.layoutAttributesForItem(at:IndexPath(item:1,section:0))).frame
            let available=try XCTUnwrap(grid.enclosingScrollView).contentView.bounds.width-36
            let columns=max(1,Int((available+12)/312))
            let expected=NSRect(x:columns>1 ? first.maxX+12 : 18,
                y:columns>1 ? first.minY : first.maxY+12,width:first.width,height:66)
            XCTAssertEqual(first.minX,18,accuracy:0.5)
            XCTAssertEqual(second.minX,expected.minX,accuracy:0.5,"Sparse row must not stretch its gap")
            XCTAssertEqual(second.minY,expected.minY,accuracy:0.5)
            let actualCard=try XCTUnwrap(grid.item(at:IndexPath(item:1,section:0))).view
            let actualFrame=actualCard.convert(actualCard.bounds,to:grid)
            XCTAssertEqual(actualFrame.minX,expected.minX,accuracy:0.5,"Rendered cards must agree with layout attributes")
            let visible=layout.layoutAttributesForElements(in:expected.insetBy(dx:1,dy:1))
            XCTAssertTrue(visible.contains { $0.indexPath==IndexPath(item:1,section:0) },"A partial redraw must find the card at its actual leading position")
        }
    }
    func testNarrowListColumnsFitTheirRealClipWidth() throws {
        let page=HostsPage(frame: NSRect(x: 0,y: 0,width: 578,height: 600));page.devMode(list: true);settle(page)
        let table=try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
        let available=try XCTUnwrap(table.enclosingScrollView).contentView.bounds.width
        XCTAssertEqual(table.tableColumns.reduce(0) { $0+$1.width },available,accuracy: 0.5)
        XCTAssertEqual(table.tableColumns[0].width,available*0.34,accuracy: 0.5)
        XCTAssertEqual(table.tableColumns.last?.width,160)
    }
    func testGridReflowsWhenTheScrollbarAppearsAndTheCollectionShrinks() throws {
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1200,height:480),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false
        let page=HostsPage(frame:window.contentView!.bounds);window.contentView=page
        let prefix="Scroll-grid-"+UUID().uuidString
        var ids: [String]=[]
        defer { ids.forEach { Vault.shared.delete($0) };window.close() }
        for index in 0..<60 {
            var host=HostRec(id: "");host.name=prefix+String(index);host.proto="local";host.os="local"
            let object=try XCTUnwrap(page.store.apply(host));ids.append(String(cString:hb_obj_id(object)))
        }
        page.reload();page.devSearch(prefix);window.makeKeyAndOrderFront(nil)
        for count in [60,2] {
            if count==2 { for id in ids.dropFirst(2) { Vault.shared.delete(id) };page.reload() }
            for _ in 0..<5 { settle(page);RunLoop.current.run(until:Date(timeIntervalSinceNow:0.01)) }
            let grid=try XCTUnwrap(all(page).compactMap { $0 as? NSCollectionView }.first)
            let scroll=try XCTUnwrap(grid.enclosingScrollView)
            XCTAssertEqual(grid.bounds.width,scroll.contentView.bounds.width,accuracy:0.01)
            XCTAssertTrue(scroll.autohidesScrollers)
            let layout=try XCTUnwrap(grid.collectionViewLayout as? NSCollectionViewFlowLayout)
            let columns=max(1,Int((scroll.contentView.bounds.width-36+12)/312))
            for index in 0..<count {
                let frame=try XCTUnwrap(layout.layoutAttributesForItem(at:IndexPath(item:index,section:0))).frame
                XCTAssertEqual(frame.minX,18+CGFloat(index%columns)*(layout.itemSize.width+12),accuracy:0.5)
                XCTAssertEqual(frame.minY,4+CGFloat(index/columns)*78,accuracy:0.5)
            }
        }
    }
    func testSelectionDoesNotStickHoverAndLongNameKeepsLocalBadgeVisible() throws {
        let card=HostCard(frame: NSRect(x: 0,y: 0,width: 300,height: 66))
        var host=HostRec(id: "long-host");host.proto="local";host.os="local";host.name=String(repeating: "long-",count: 20)
        card.host=host;card.selected=true;settle(card)
        XCTAssertEqual(card.shadow?.shadowBlurRadius,1)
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
            XCTAssertFalse(halo.isHidden);XCTAssertEqual(halo.borderColor?.alpha ?? 0,Theme.c("accent-ring").a,accuracy: 0.001)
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
    func testDraggedCardKeepsSemanticSkinSurfaceAndRestoresItsContentWithoutActions() {
        let oldID = Theme.appThemeID, oldMode = Theme.mode
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; Theme.reapply() }
        let card = HostCard(frame: NSRect(x: 0, y: 0, width: 300, height: 66))
        var actions = 0; card.onOpen = { _ in actions += 1 }; card.onGo = { _ in actions += 1 }
        let frame = card.frame
        card.setHostDragging(true)
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            XCTAssertTrue(card.hostDragging)
            XCTAssertEqual(card.layer?.backgroundColor, skin.color("accent-soft").color.cgColor)
            XCTAssertEqual((card.layer?.sublayers?.first { $0.name == "host-drag-outline" } as? CAShapeLayer)?.strokeColor, skin.color("accent-border").color.cgColor)
            XCTAssertEqual(card.alphaValue, 1)
            XCTAssertTrue(card.subviews.allSatisfy { $0.alphaValue == 0.28 })
            XCTAssertEqual(card.frame, frame); XCTAssertEqual(actions, 0)
        }
        card.setHostDragging(false)
        XCTAssertEqual(card.layer?.backgroundColor, Theme.card.color.cgColor)
        XCTAssertTrue(card.subviews.allSatisfy { $0.alphaValue == 1 })
        XCTAssertEqual(card.frame, frame); XCTAssertEqual(actions, 0)
    }

    func testAttachedListSurfaceKeepsItsScrollBoundsAcrossModesAndWindowSizes() throws {
        let window=NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1400,height: 900),styleMask: [.borderless,.resizable],backing: .buffered,defer: false)
        window.isReleasedWhenClosed=false
        let page=HostsPage(frame: window.contentView!.bounds);page.autoresizingMask=[.width,.height];window.contentView!.addSubview(page)
        var ids: [String]=[]
        for index in 0..<6 {
            var host=HostRec(id: "");host.name="Attached layout fixture "+String(index);host.proto="local";host.os="local"
            let object=try XCTUnwrap(page.store.apply(host));ids.append(String(cString: hb_obj_id(object)))
        }
        page.reload()
        defer {
            page.closeDrawer()
            ids.forEach { Vault.shared.delete($0) }
            window.close()
        }
        for width: CGFloat in [1400,901,900,640,1400] {
            window.setContentSize(NSSize(width: width,height: 900))
            for list in [true,false,true] {
                page.devMode(list: list)
                for _ in 0..<5 { settle(page);RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01)) }
                XCTAssertEqual(window.contentView!.bounds.size,NSSize(width: width,height: 900))
                let table=try XCTUnwrap(all(page).compactMap { $0 as? NSTableView }.first)
                let scroll=try XCTUnwrap(table.enclosingScrollView)
                let surface=try XCTUnwrap(scroll.superview)
                XCTAssertEqual(scroll.frame.size,surface.bounds.size)
                XCTAssertEqual(table.tableColumns.reduce(0) { $0+$1.width },scroll.contentView.bounds.width,accuracy: 0.5)
            }
        }
        withExtendedLifetime(window) {}
    }

    func testHtmlButtonTargetsFollowTheirActualContentAndPadding() {
        let button=HBtn("New host",icon: "plus")
        XCTAssertEqual(button.paddedContentSize.height,32)
        let plain=HBtn("New host")
        XCTAssertEqual(plain.paddedContentSize.height,31)
        let chinese = HBtn("新建主机", icon: "plus")
        XCTAssertEqual(chinese.paddedContentSize.height,34)
        XCTAssertEqual(HBtn("Clear", sm: true).paddedContentSize.height,24)
        XCTAssertEqual(HBtn("清除", sm: true).paddedContentSize.height,27)
    }

}

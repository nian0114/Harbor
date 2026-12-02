import AppKit
import XCTest
import HarborKit
@testable import Harbor

final class SidebarLayoutTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func settle(_ view: NSView) { for _ in 0..<5 { view.layoutSubtreeIfNeeded() } }
    func testAccountPressSelectsItsOwnStableRouteBeforeCallingItsOwner() throws {
        let sidebar = SidebarView(); sidebar.frame = NSRect(x: 0,y: 0,width: 200,height: 500); settle(sidebar)
        var calls: [Int] = []; sidebar.onSelect = { calls.append($0) }
        let footer = try XCTUnwrap(all(sidebar).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier()=="sidebar-account" })
        footer.performClick(nil)
        let account = try XCTUnwrap(all(sidebar).first { $0.accessibilityIdentifier()=="sidebar-section-8" })
        XCTAssertEqual(calls,[8]); XCTAssertTrue(account.isAccessibilitySelected())
        XCTAssertEqual(all(sidebar).filter { $0.accessibilityIdentifier().hasPrefix("sidebar-section-") && $0.isAccessibilitySelected() }.count,1)
    }
    func testShortSidebarKeepsFooterOutsideTheScrollableNavigation() throws {
        let sidebar = SidebarView(); sidebar.frame = NSRect(x: 0,y: 0,width: 200,height: 260); settle(sidebar)
        let footer = try XCTUnwrap(all(sidebar).first { $0.accessibilityIdentifier()=="sidebar-account" })
        let scroll = try XCTUnwrap(all(sidebar).compactMap { $0 as? NSScrollView }.first)
        XCTAssertNil(footer.enclosingScrollView)
        XCTAssertTrue(sidebar.bounds.contains(footer.frame))
        XCTAssertGreaterThan(scroll.frame.minY,footer.frame.maxY)
        XCTAssertEqual(footer.frame.minY,14,accuracy: 0.5)
        let document = try XCTUnwrap(scroll.documentView)
        scroll.contentView.scroll(to: NSPoint(x: 0,y: max(0,document.bounds.height-scroll.contentView.bounds.height))); settle(sidebar)
        let last = try XCTUnwrap(all(sidebar).first { $0.accessibilityIdentifier()=="sidebar-section-8" })
        XCTAssertTrue(document.visibleRect.intersects(last.frame))
    }
    func testSignedOutCopyIsAnInlineSecondaryStateAndRemainsInsideTheChip() throws {
        let sidebar = SidebarView(); sidebar.frame = NSRect(x: 0,y: 0,width: 200,height: 500); settle(sidebar)
        let footer = try XCTUnwrap(all(sidebar).first { $0.accessibilityIdentifier()=="sidebar-account" })
        let state = try XCTUnwrap(all(footer).compactMap { $0 as? NSTextField }.first { $0.stringValue==L("未登录 · 点击登录") })
        XCTAssertEqual(state.font?.pointSize,11)
        XCTAssertEqual(state.textColor,Theme.text3.color)
        XCTAssertTrue(footer.bounds.contains(state.frame))
    }
    func testLegacyScrollerReservesWidthWithoutClippingCompactIcons() throws {
        let sidebar = SidebarView(); sidebar.compact = true
        sidebar.frame = NSRect(x: 0,y: 0,width: 62,height: 260); settle(sidebar)
        let scroll = try XCTUnwrap(all(sidebar).compactMap { $0 as? NSScrollView }.first)
        scroll.scrollerStyle = .legacy; scroll.autohidesScrollers = false
        sidebar.needsLayout = true; settle(sidebar); scroll.tile()
        let row = try XCTUnwrap(all(sidebar).compactMap { $0 as? SideItem }.first { $0.iconName=="braces" })
        XCTAssertEqual(row.frame.width,scroll.contentView.bounds.width,accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(row.iconSlot.minX,0)
        XCTAssertLessThanOrEqual(row.iconSlot.maxX,scroll.contentView.bounds.width)
    }
    func testSnippetIconHasInkForBothBracesOnOneLine() throws {
        let old = Theme.mode; defer { Theme.mode=old; Theme.reapply() }
        Theme.mode = .light; Theme.reapply()
        let sidebar = SidebarView(); sidebar.frame = NSRect(x: 0,y: 0,width: 200,height: 500); settle(sidebar)
        let row = try XCTUnwrap(all(sidebar).first { $0.accessibilityIdentifier()=="sidebar-section-3" })
        let canvas = try XCTUnwrap(UICaptureBitmap(width: Int(row.bounds.width),height: Int(row.bounds.height)))
        canvas.paint(row,in: row.bounds)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(canvas.png)))
        func ink(_ range: Range<Int>) -> Int {
            range.reduce(0) { sum,x in sum+(0..<bitmap.pixelsHigh).filter { y in
                guard let color=bitmap.colorAt(x: x,y: y)?.usingColorSpace(.sRGB) else { return false }
                let expected = Theme.RGBA(0x6b7688)
                return color.alphaComponent>0.5 && abs(color.redComponent-expected.r)<0.08
                    && abs(color.greenComponent-expected.g)<0.08 && abs(color.blueComponent-expected.b)<0.08
            }.count }
        }
        XCTAssertGreaterThan(ink(10..<20),2)
        XCTAssertGreaterThan(ink(23..<34),2)
    }
    func testSidebarStatesUseTheSharedVectorSlotAndSelectedBlueWinsHover() throws {
        let old = Theme.mode; defer { Theme.mode=old; Theme.reapply() }
        Theme.mode = .light; Theme.reapply()
        let row = SideItem(index:3,icon:"braces",title:"Snippet")
        row.frame = NSRect(x:0,y:0,width:180,height:SideItem.rowHeight)
        XCTAssertEqual(row.iconSlot.size,NSSize(width:20,height:20))
        XCTAssertEqual(row.iconRect.size,NSSize(width:17,height:17))
        XCTAssertEqual(row.titleRect.minX-row.iconSlot.maxX,10)
        XCTAssertEqual(row.iconRect.midY,row.bounds.midY)
        XCTAssertEqual(row.iconColor,Theme.text2.color)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0))
        row.mouseEntered(with:event); XCTAssertEqual(row.iconColor,Theme.text.color)
        row.isOn = true; XCTAssertEqual(row.iconColor,Theme.blue.color)
        XCTAssertEqual(row.backgroundColor,Theme.sidebarAct.color)
        row.mouseExited(with:event); XCTAssertEqual(row.iconColor,Theme.blue.color)
        row.isOn = false; XCTAssertEqual(row.iconColor,Theme.text2.color)
        var routed:[Int] = []; row.onTap = { routed.append($0) }
        XCTAssertTrue(row.accessibilityPerformPress()); XCTAssertEqual(routed,[3])
    }
    func testExistingSidebarIconUpdatesAcrossAllSkinsWithoutChangingItsRouteOrState() throws {
        let oldID = Theme.appThemeID, oldMode = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.appThemeID = oldID; Theme.mode = oldMode; ViewEntrance.devReduceMotion = reduced; Theme.reapply() }
        ViewEntrance.devReduceMotion = true
        let row = SideItem(index: 3, icon: "braces", title: "Snippet")
        row.frame = NSRect(x: 0, y: 0, width: 180, height: SideItem.rowHeight)
        let frame = row.frame, rect = row.iconRect
        var routes: [Int] = []; row.onTap = { routes.append($0) }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            XCTAssertEqual(row.displayedColors.icon, skin.color("text-2").color)
            row.mouseEntered(with: event)
            for next in AppTheme.all {
                Theme.appThemeID = next.id; Theme.mode = next.isDark ? .dark : .light; Theme.reapply()
                XCTAssertEqual(row.displayedColors.icon, next.color("text").color)
            }
            row.isOn = true
            XCTAssertEqual(row.displayedColors.icon, Theme.blue.color)
            row.mouseExited(with: event)
            for next in AppTheme.all {
                Theme.appThemeID = next.id; Theme.mode = next.isDark ? .dark : .light; Theme.reapply()
                XCTAssertEqual(row.displayedColors.icon, next.color("blue").color)
                XCTAssertEqual(row.displayedColors.background, next.color("sidebar-active").color)
            }
            row.isOn = false
            XCTAssertEqual(row.displayedColors.icon, Theme.text2.color)
            XCTAssertEqual(row.frame, frame); XCTAssertEqual(row.iconRect, rect)
        }
        XCTAssertTrue(routes.isEmpty)
        XCTAssertTrue(row.accessibilityPerformPress()); XCTAssertEqual(routes, [3])
    }
    func testColorTransitionRetargetsContinuouslyAndReducedMotionUsesTheFinalColor() throws {
        let old = Theme.mode, reduced = ViewEntrance.devReduceMotion
        defer { Theme.mode=old; Theme.reapply(); ViewEntrance.devReduceMotion = reduced }
        Theme.mode = .light; Theme.reapply(); ViewEntrance.devReduceMotion = false
        let row = SideItem(index:2,icon:"fwd",title:"Forward")
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:180,height:38),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = row; window.orderFront(nil)
        defer { window.close() }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        row.mouseEntered(with:event)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.04))
        let background = try XCTUnwrap(row.displayedColors.background.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(background.redComponent,0.9)
        let before = try XCTUnwrap(row.displayedColors.icon.usingColorSpace(.sRGB))
        row.isOn = true
        let after = try XCTUnwrap(row.displayedColors.icon.usingColorSpace(.sRGB))
        XCTAssertEqual(before.redComponent,after.redComponent,accuracy:0.025)
        XCTAssertEqual(before.greenComponent,after.greenComponent,accuracy:0.025)
        ViewEntrance.devReduceMotion = true
        XCTAssertEqual(row.displayedColors.icon,Theme.blue.color)
        row.isHidden = true; XCTAssertEqual(row.displayedColors.background,Theme.sidebarAct.color)
    }
    func testIconFinishesBeforeTheBackgroundWithoutChangingSelectionOrHitGeometry() throws {
        let old = Theme.mode, reduced = ViewEntrance.devReduceMotion
        Theme.mode = .light; Theme.reapply(); ViewEntrance.devReduceMotion = false
        defer { Theme.mode=old; Theme.reapply(); ViewEntrance.devReduceMotion=reduced }
        let row = SideItem(index:3,icon:"braces",title:"Snippet")
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:180,height:SideItem.rowHeight),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false; window.contentView=row; window.orderFrontRegardless()
        defer { window.close() }
        let frame=row.frame, icon=row.iconRect
        var routes:[Int]=[]; row.onTap={ routes.append($0) }
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0))
        row.mouseEntered(with:event)
        let at140=row.transitionColors(at:0.14), at160=row.transitionColors(at:0.16)
        let finishedIcon=try XCTUnwrap(at140.icon.usingColorSpace(.sRGB))
        let expectedIcon=try XCTUnwrap(row.iconColor.usingColorSpace(.sRGB))
        XCTAssertEqual(finishedIcon.redComponent,expectedIcon.redComponent,accuracy:0.0001)
        XCTAssertEqual(finishedIcon.greenComponent,expectedIcon.greenComponent,accuracy:0.0001)
        XCTAssertEqual(finishedIcon.blueComponent,expectedIcon.blueComponent,accuracy:0.0001)
        XCTAssertLessThan(at140.background.alphaComponent,at160.background.alphaComponent)
        XCTAssertEqual(at160.background.alphaComponent,row.backgroundColor!.alphaComponent,accuracy:0.0001)
        XCTAssertEqual(row.frame,frame); XCTAssertEqual(row.iconRect,icon)
        XCTAssertFalse(row.isOn); XCTAssertTrue(routes.isEmpty)
        row.isOn=true
        let selected=try XCTUnwrap(row.transitionColors(at:0.14).icon.usingColorSpace(.sRGB))
        let blue=try XCTUnwrap(Theme.blue.color.usingColorSpace(.sRGB))
        XCTAssertEqual(selected.blueComponent,blue.blueComponent,accuracy:0.0001)
        XCTAssertEqual(selected.redComponent,blue.redComponent,accuracy:0.0001)
        row.mouseExited(with:event); ViewEntrance.devReduceMotion=true
        XCTAssertEqual(row.displayedColors.icon,Theme.blue.color)
        XCTAssertTrue(routes.isEmpty); XCTAssertEqual(row.frame,frame)
    }
}

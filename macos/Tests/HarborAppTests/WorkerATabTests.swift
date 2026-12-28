import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkerATabTests: XCTestCase {
    private final class TestWindow: NSWindow {
        override var isVisible: Bool { true }
    }
    private func descendants(_ view:NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }

    func testDoubleClickOnlyRenamesAnUndraggedTabBody() throws {
        let reduced = ViewEntrance.devReduceMotion
        ViewEntrance.devReduceMotion = true
        let window = TestWindow(contentRect:NSRect(x:0,y:0,width:900,height:100),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close(); ViewEntrance.devReduceMotion = reduced }
        let strip = TabStrip(frame:NSRect(x:0,y:0,width:900,height:52))
        window.contentView!.addSubview(strip)
        let pinned = TermTab(title:"Pinned",view:NSView()), tab = TermTab(title:"Shell",view:NSView())
        pinned.closable = false
        strip.tabs = [pinned,tab]; strip.displayMode = .never; strip.selected = 1
        strip.layoutSubtreeIfNeeded()
        func cell(_ target:TermTab) throws -> TabCell {
            try XCTUnwrap(descendants(strip).compactMap { $0 as? TabCell }.first { $0.accessibilityIdentifier() == "tab-"+target.id.uuidString })
        }
        func click(_ cell:TabCell, close:Bool = false, drag:Bool = false) throws {
            let rect = close ? try XCTUnwrap(TabItemLayout(rect:cell.bounds,hasDot:false,closable:true).close) : cell.bounds
            let point = cell.convert(NSPoint(x:rect.midX,y:rect.midY),to:nil)
            func event(_ type:NSEvent.EventType, dx:CGFloat = 0) throws -> NSEvent {
                try XCTUnwrap(NSEvent.mouseEvent(with:type,location:NSPoint(x:point.x+dx,y:point.y),modifierFlags:[],timestamp:1,
                    windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:2,pressure:1))
            }
            cell.mouseDown(with:try event(.leftMouseDown))
            if drag { cell.mouseDragged(with:try event(.leftMouseDragged,dx:14)) }
            cell.mouseUp(with:try event(.leftMouseUp))
        }
        try click(cell(pinned)); XCTAssertNil(strip.renamingID)
        var closed = [Int](); strip.onClose = { closed.append($0) }
        try click(cell(tab),close:true); XCTAssertEqual(closed,[1]); XCTAssertNil(strip.renamingID)
        try click(cell(tab),drag:true); XCTAssertNil(strip.renamingID)
        try click(cell(tab)); XCTAssertEqual(strip.renamingID,tab.id)
        XCTAssertTrue(strip.cancelRename()); XCTAssertFalse(strip.isTrackingTabDrag)
    }

    func testBackgroundMenuUsesLatestVisibleTitleAndCurrentCommands() throws {
        let strip = TabStrip(frame:.zero), stack = ClosedSessionStack()
        var created = 0, reopened = 0
        strip.onNew = { created += 1 }
        func entries() -> [VMenuEntry] { strip.backgroundContextEntries(stack:stack) { reopened += 1 } }
        let empty = entries()
        XCTAssertEqual(empty.count,3); XCTAssertFalse(empty[0].enabled); XCTAssertTrue(empty[1].sep)
        XCTAssertEqual(empty[2].icon,"plus"); XCTAssertEqual(empty[2].shortcut,"⌘T")
        empty[2].fire?(); XCTAssertEqual(created,1)
        func push(_ title:String, custom:String? = nil) throws {
            let tab = SessionLayout.Tab(kind:.rdp,title:title,customTitle:custom,hostID:"host")
            try stack.push(.init(windowID:UUID(),index:2,tab:tab))
        }
        try push("First"); try push("Automatic",custom:"Custom")
        let top = entries()[0]
        XCTAssertTrue(top.title.contains("Custom")); XCTAssertFalse(top.title.contains("Automatic"))
        XCTAssertTrue(top.validate?() == true); XCTAssertEqual(top.icon,"refresh")
        top.fire?(); XCTAssertEqual(reopened,1)
        stack.consumeLatest(); XCTAssertTrue(top.validate?() == false)
        XCTAssertTrue(entries()[0].title.contains("First"))
    }

    func testTabMenuRetainsRenameAndDestructiveClose() {
        let strip = TabStrip(frame:.zero), tab = TermTab(title:"Connecting",view:NSView())
        strip.tabs = [tab]
        let menu = strip.contextEntries(for:tab)
        XCTAssertEqual(menu.map(\.title),[L("重命名 Tab 名"),"",L("关闭")])
        XCTAssertEqual(menu.compactMap(\.icon),["edit","x"])
        XCTAssertTrue(menu.last?.red == true)
    }

    func testSingleSessionCommandsAndActionHitExclusion() throws {
        let session = Session(shell:"/bin/cat",rows:24,cols:80,scrollback:100)
        let leaf = TermTab(title:"Fixture",view:NSView()); leaf.session = session
        let tab = WsTab(leaf:leaf)
        defer { tab.kill(); session.close() }
        let window = TestWindow(contentRect:NSRect(x:0,y:0,width:900,height:52),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let strip = TabStrip(frame:window.contentView!.bounds)
        window.contentView!.addSubview(strip); strip.tabs = [tab]; strip.layoutSubtreeIfNeeded()
        let commands = strip.contextEntries(for:tab).filter { !$0.sep }
        XCTAssertEqual(commands.map(\.title),[L("复制窗口"),L("复制窗口到新窗口"),L("开始录制…"),L("重命名 Tab 名"),
            L("横排分屏"),L("竖排分屏"),L("会话监控配置"),L("关闭")])
        XCTAssertEqual(commands.compactMap(\.icon),["copy","extWin","terminal","edit","cols","rows","eye","x"])
        let cell = try XCTUnwrap(descendants(strip).compactMap { $0 as? TabCell }.first)
        cell.updatePointerHover(true,animated:false); strip.layoutSubtreeIfNeeded()
        let button = try XCTUnwrap(descendants(cell).first { $0.accessibilityIdentifier() == "tab-share-"+tab.id.uuidString })
        let point = button.convert(NSPoint(x:button.bounds.midX,y:button.bounds.midY),to:nil)
        XCTAssertTrue(WindowOverlay.hit(in:window,at:point) === button)
        for type:NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,
                windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:2,pressure:1))
            if type == .leftMouseDown { cell.mouseDown(with:event) } else { cell.mouseUp(with:event) }
        }
        XCTAssertNil(strip.renamingID)
    }

    func testOnlyRdpHasGridAction() throws {
        let strip = TabStrip(frame:.zero)
        for scheme in ["rdp","vnc"] {
            let target = try XCTUnwrap(DesktopQuickTarget(scheme+"://example.invalid"))
            let desktop = DesktopTab(hostId:"",title:scheme,quick:target)
            defer { desktop.kill() }
            strip.tabs = [desktop]
            let menu = strip.contextEntries(for:desktop)
            XCTAssertEqual(menu.compactMap(\.icon),scheme == "rdp" ? ["extWin","grid","edit","x"] : ["extWin","edit","x"])
        }
    }
}

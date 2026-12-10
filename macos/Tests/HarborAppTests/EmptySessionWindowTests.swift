import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class EmptySessionWindowTests:XCTestCase {
    private func pinned(_ title:String) -> TermTab {
        let tab = TermTab(title:title,view:NSView()); tab.closable = false; return tab
    }
    func testFixedPagesAndEmptyNewTabsDoNotKeepAnExtraWindowOpen() {
        let tabs:[TermTab] = [pinned("Vault"),pinned("SFTP"),NewTab()]
        XCTAssertTrue(MainWindow.shouldCloseEmptySessionWindow(tabs:tabs,openWindowCount:2))
        XCTAssertTrue(MainWindow.shouldCloseEmptySessionWindow(tabs:Array(tabs.prefix(2)),openWindowCount:3))
        XCTAssertFalse(MainWindow.shouldCloseEmptySessionWindow(tabs:tabs,openWindowCount:1))
        XCTAssertFalse(MainWindow.shouldCloseEmptySessionWindow(tabs:tabs,openWindowCount:0))
    }
    func testConnectingEndedAndWorkspaceTabsRemainSessionsUntilActuallyRemoved() {
        let connecting = TermTab(title:"Connecting",view:NSView())
        let ended = TermTab(title:"Ended",view:NSView())
        ended.recordExit(code:0)
        let workspace = WsTab(leaves:[TermTab(title:"First",view:NSView()),TermTab(title:"Second",view:NSView())])
        defer { workspace.kill() }
        for tab in [connecting,ended,workspace] {
            XCTAssertFalse(MainWindow.shouldCloseEmptySessionWindow(tabs:[pinned("Vault"),tab],openWindowCount:2))
        }
        XCTAssertTrue(MainWindow.shouldCloseEmptySessionWindow(tabs:[pinned("Vault")],openWindowCount:2))
    }
}

final class EmptySessionWindowControllerTests:AppControllerTestCase {
    private func fixture(_ body:(App,MainWindow,MainWindow)throws->Void) rethrows {
        let previous = NSApp.delegate, app = App(), primary = MainWindow(startServices:false)
        app.win = primary; NSApp.delegate = app
        NSApp.activate(ignoringOtherApps:true)
        primary.alphaValue = 1; primary.makeKeyAndOrderFront(nil)
        let other = app.newSessionWindow(); other.alphaValue = 1
        defer {
            for window in app.mainWindows { window.close() }
            NSApp.delegate = previous
        }
        try body(app,primary,other)
    }
    func testClosingTheLastSessionInEitherWindowLeavesOneWindowAndReopenUsesIt() throws {
        for closePrimary in [false,true] {
            try fixture { app,primary,other in
                let source = closePrimary ? primary : other, survivor = closePrimary ? other : primary
                source.newTabPage()
                let tab = try XCTUnwrap(source.tabs.last)
                source.closeTab(id:tab.id)
                XCTAssertFalse(source.isVisible); XCTAssertEqual(app.mainWindows.count,1)
                XCTAssertTrue(app.win === survivor); XCTAssertTrue(survivor.isVisible)
                app.showMainWindow(); XCTAssertFalse(source.isVisible)
                survivor.newTabPage(); survivor.closeTab(id:survivor.tabs.last!.id)
                XCTAssertTrue(survivor.isVisible); XCTAssertEqual(app.mainWindows.count,1)
            }
        }
    }
    func testMovingTheLastTabDisposesItsSourceOnlyAfterTheDestinationOwnsIt() throws {
        try fixture { app,primary,other in
            primary.newLocalTab()
            let tab = try XCTUnwrap(primary.tabs.last as? WsTab), session = try XCTUnwrap(tab.ws.focusedLeaf?.session)
            XCTAssertTrue(primary.moveTab(tab,to:other,at:2))
            XCTAssertFalse(primary.isVisible); XCTAssertEqual(app.mainWindows.count,1)
            XCTAssertTrue(app.win === other); XCTAssertTrue(other.tabs[other.selTab] === tab)
            XCTAssertTrue(tab.view.window === other); XCTAssertTrue(session.alive)
            XCTAssertTrue(tab.ws.focusedLeaf?.session === session)
        }
    }
    func testClosingAHostSessionWithAnEmptyNewTabAlsoClosesTheWindow() {
        fixture { app,primary,other in
            let host = TermTab(title:"Disconnected host",view:NSView()), tab = WsTab(leaf:host)
            primary.appendTransferredTab(tab); primary.newTabPage()
            primary.closeTab(id:tab.id)
            XCTAssertFalse(primary.isVisible); XCTAssertTrue(app.win === other)
        }
    }
    func testMovingIntoAThirdWindowKeepsTheReceivingWindowActive() throws {
        try fixture { app,primary,source in
            let target = app.newSessionWindow(); target.alphaValue = 1
            source.newTabPage()
            let tab = try XCTUnwrap(source.tabs.last)
            XCTAssertTrue(source.moveTab(tab,to:target,at:2))
            XCTAssertFalse(source.isVisible); XCTAssertEqual(app.mainWindows.count,2)
            // An inactive command-line host has no key window. Window ordering
            // still proves that disposing the source does not raise the primary.
            XCTAssertTrue(NSApp.orderedWindows.first === target)
            if NSApp.isActive { XCTAssertTrue(target.isKeyWindow) }
            XCTAssertTrue(target.tabs[target.selTab] === tab)
            XCTAssertTrue(primary.isVisible)
        }
    }
    func testLiveCloseCancellationKeepsBothWindowsAndConfirmationClosesOnlyTheEmptyOne() throws {
        try fixture { app,primary,other in
            primary.newLocalTab()
            let tab = try XCTUnwrap(primary.tabs.last)
            XCTAssertTrue(tab.running)
            primary.closeTab(id:tab.id)
            XCTAssertNotNil(primary.attachedSheet)
            XCTAssertTrue(DialogRegistry.shared.press(L("取消")))
            var deadline = Date(timeIntervalSinceNow:2)
            while primary.attachedSheet != nil && Date() < deadline {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
            }
            XCTAssertNil(primary.attachedSheet); XCTAssertTrue(primary.isVisible)
            XCTAssertTrue(primary.tabs.contains { $0 === tab }); XCTAssertEqual(app.mainWindows.count,2)
            primary.closeTab(id:tab.id)
            XCTAssertNotNil(primary.attachedSheet)
            XCTAssertTrue(DialogRegistry.shared.press(L("关闭")))
            deadline = Date(timeIntervalSinceNow:2)
            while primary.isVisible && Date() < deadline {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
            }
            XCTAssertFalse(primary.isVisible); XCTAssertTrue(app.win === other)
            XCTAssertEqual(app.mainWindows.count,1)
        }
    }
}

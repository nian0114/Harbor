import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class RemoteWindowImmersionTests: AppControllerTestCase {
    func testIndependentDesktopReusesItsViewAndRestoresChromeWhenAnotherTabArrives() throws {
        let previous = NSApp.delegate, app = App()
        let source = MainWindow(startServices:false)
        app.win = source; NSApp.delegate = app
        defer {
            app.mainWindows.forEach { $0.close() }
            NSApp.delegate = previous
        }
        let other = TermTab(title:"Keep source window",view:NSView())
        let tab = DesktopTab(hostId:UUID().uuidString,title:"Detached desktop")
        source.tabs += [other,tab]; source.strip.tabs = source.tabs
        source.select(source.tabs.count-1); source.orderFrontRegardless()
        let identity = tab.id, view = tab.view
        let originalIndex = source.selTab
        XCTAssertTrue(source.strip.contextEntries(for:tab).contains { $0.title == L("移至独立窗口") })
        tab.moveToIndependentWindow()
        let target = try XCTUnwrap(tab.view.window as? MainWindow)
        XCTAssertFalse(target === source)
        XCTAssertTrue(tab.independentWindow)
        XCTAssertTrue(target.isRemoteImmersed)
        XCTAssertTrue(target.strip.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(target.content.frame.height,target.contentView!.bounds.height,accuracy:0.01)
        XCTAssertEqual(target.tabs.filter(\.closable).count,1)
        XCTAssertTrue(target.strip.contextEntries(for:tab).contains { $0.title == L("收回原 Tab") })
        tab.moveToPopout(present:false)
        XCTAssertNotNil(tab.popoutWindow)
        tab.restoreFromPopout(activate:false)
        target.contentView?.layoutSubtreeIfNeeded()
        func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
        let host = try XCTUnwrap(all(tab.view).first { $0.accessibilityIdentifier() == "rd-fullscreen-host" })
        XCTAssertEqual(host.superview?.frame.minX ?? 0,86,accuracy:0.1,"Returning to the compact titlebar must leave room for traffic lights")

        let extra = TermTab(title:"Additional tab",view:NSView())
        target.tabs.append(extra); target.strip.tabs = target.tabs; target.select(target.tabs.count-1)
        XCTAssertFalse(target.isRemoteImmersed)
        XCTAssertFalse(target.strip.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(target.content.frame.height,target.contentView!.bounds.height-52,accuracy:0.01)
        target.closeTab(target.tabs.count-1)
        XCTAssertTrue(target.isRemoteImmersed)
        XCTAssertTrue(tab.view === view)
        XCTAssertEqual(tab.id,identity)
        XCTAssertEqual(tab.remoteMenuEntries(.view).first { $0.checked }?.title,L("独立窗口"))

        tab.returnToEmbeddedWindow()
        XCTAssertTrue(tab.view.window === source)
        XCTAssertTrue(source.tabs[originalIndex] === tab)
        XCTAssertTrue(tab.view === view)
        XCTAssertFalse(tab.independentWindow)
        XCTAssertFalse(source.isRemoteImmersed)
        XCTAssertEqual(tab.id,identity)
    }
}

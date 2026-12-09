import AppKit
import XCTest
@testable import Harbor

final class AuxiliarySessionLifecycleTests:AppControllerTestCase {
    private final class Tab:TermTab {
        var online = true, disconnects = 0, restarts = 0
        override var onlineCount:Int { online ? 1 : 0 }
        override var wakeReconnectable:Bool { true }
        override func disconnect() { disconnects += 1; online = false }
        override func restart() { restarts += 1; online = true }
    }
    func testAuxiliaryWindowParticipatesInOnlineCountSleepWakeAndNotificationRouting() {
        let previous = NSApp.delegate, app = App()
        app.win = MainWindow(startServices:false)
        NSApp.delegate = app
        let auxiliary = app.newSessionWindow()
        defer {
            auxiliary.close(); app.win.close(); NSApp.delegate = previous
        }
        let tab = Tab(title:"Auxiliary fixture",view:NSView())
        let workspace = WsTab(leaf:tab)
        auxiliary.appendTransferredTab(workspace)
        let before = MenuBar.onlineCount(windows:[app.win])
        XCTAssertEqual(MenuBar.onlineCount(windows:app.mainWindows),before+1)
        SleepPolicy.shared.devSleep(); XCTAssertEqual(tab.disconnects,1)
        SleepPolicy.shared.devWake(); XCTAssertEqual(tab.restarts,1)
        auxiliary.select(0); app.showNotificationTarget(tab.id)
        XCTAssertEqual(auxiliary.tabs[auxiliary.selTab].id,workspace.id)
    }
}

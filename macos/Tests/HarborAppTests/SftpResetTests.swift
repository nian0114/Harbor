import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class SftpResetTests: XCTestCase {
    private func all(_ view: NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func settle(_ view: NSView, until ready: () -> Bool = { true }) {
        let deadline = Date(timeIntervalSinceNow: 5)
        repeat {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            for _ in 0..<3 { view.layoutSubtreeIfNeeded() }
        } while !ready() && Date() < deadline
    }
    private func mount(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x:0,y:0,width:1400,height:900),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = view; settle(view); return window
    }
    private final class DeferredFs: Fs {
        var result: ((FsRes) -> Void)?
        override func list(_ dir: String, _ cb: @escaping (FsRes) -> Void) { result = cb }
    }
    func testResetInvalidatesDelayedListingConnectionCallbacksAndFilters() throws {
        let view = SftpView(notifications:NotifyCenter(system:NoopSystemNotifier())), window = mount(view); defer { view.teardown(); window.close() }
        let pane = view.panes[0], filesystem = DeferredFs()
        pane.fs = filesystem; pane.browseTo("/old-pending",nav:true)
        let oldListing = try XCTUnwrap(filesystem.result)
        let oldController = ConnCtl(mode:.sftp,window:window)
        pane.ctl = oldController; pane.setState(.conn)
        let picker = try XCTUnwrap(all(view).compactMap { $0 as? SftpHostPicker }.first)
        picker.search.stringValue = "old query"; picker.controlTextDidChange(Notification(name:NSControl.textDidChangeNotification))
        let generation = pane.transferGeneration
        view.reset(); settle(view)
        oldListing(FsRes(ok:true))
        pane.connDisconnected(oldController)
        pane.connFailed(oldController,code:1,title:"late failure",details:nil)
        settle(view)
        XCTAssertNotEqual(pane.transferGeneration,generation)
        for pane in view.panes {
            XCTAssertEqual(pane.state,.select); XCTAssertNil(pane.fs); XCTAssertNil(pane.ctl)
            XCTAssertNil(pane.sess); XCTAssertNil(pane.cwd); XCTAssertTrue(pane.shown.isEmpty)
        }
        XCTAssertEqual(picker.search.stringValue,"")
        XCTAssertNil(oldController.delegate)
        // A real new Local connection must still work after dropping old callbacks.
        pane.pick(nil); settle(view) { pane.state == .browse }
        XCTAssertEqual(pane.state,.browse)
        XCTAssertTrue(pane.isLocal)
    }

    func testResetDismissesConflictAndPreservesCompletedFilesAndHistory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let left = directory.appendingPathComponent("left"), right = directory.appendingPathComponent("right")
        for path in [left,right] { try FileManager.default.createDirectory(at:path,withIntermediateDirectories:true) }
        defer { try? FileManager.default.removeItem(at:directory) }
        let bytes = Data("already committed bytes".utf8)
        try bytes.write(to:left.appendingPathComponent("saved.txt"))
        let view = SftpView(notifications:NotifyCenter(system:NoopSystemNotifier())), window = mount(view); defer { view.teardown(); window.close() }
        for pane in view.panes { pane.pick(nil) }; settle(view) { view.panes.allSatisfy { $0.state == .browse } }
        view.panes[0].browseTo(left.path,nav:true); view.panes[1].browseTo(right.path,nav:true)
        settle(view) { view.panes[0].shown.count == 1 && view.panes[1].cwd == right.path }
        let entry = try XCTUnwrap(view.panes[0].shown.first)
        view.xferEnqueue(sp:view.panes[0],items:[entry],dp:view.panes[1])
        settle(view) { view.xers.first?.state == .done }
        XCTAssertEqual(view.xers.first?.state,.done)
        view.xferEnqueue(sp:view.panes[0],items:[entry],dp:view.panes[1])
        settle(view) { window.attachedSheet != nil }
        XCTAssertNotNil(window.attachedSheet)
        view.reset(); settle(view) { window.attachedSheet == nil }
        XCTAssertNil(window.attachedSheet); XCTAssertTrue(view.xers.isEmpty)
        XCTAssertTrue(view.panes.allSatisfy { $0.state == .select })
        XCTAssertTrue(all(view).filter { $0 is TransferQueueRow }.isEmpty)
        XCTAssertEqual(try Data(contentsOf:right.appendingPathComponent("saved.txt")),bytes)
        // Returning to Local and repeating the transfer must not inherit old claims.
        for pane in view.panes { pane.pick(nil) }; settle(view) { view.panes.allSatisfy { $0.state == .browse } }
        view.panes[0].browseTo(left.path,nav:true); view.panes[1].browseTo(right.path,nav:true)
        settle(view) { view.panes[0].shown.count == 1 && view.panes[1].cwd == right.path }
        try FileManager.default.removeItem(at:right.appendingPathComponent("saved.txt"))
        view.xferEnqueue(sp:view.panes[0],items:[entry],dp:view.panes[1])
        settle(view) { view.xers.first?.state == .done }
        XCTAssertEqual(view.xers.first?.state,.done)
        XCTAssertEqual(try Data(contentsOf:right.appendingPathComponent("saved.txt")),bytes)
    }

    func testOnlyTheActiveSftpTabExposesKeyboardReset() throws {
        let strip = TabStrip(), window = mount(strip); defer { window.close() }
        let sftp = SFTPTab(), other = TermTab(title:"Other",view:NSView())
        strip.tabs = [sftp,other]; strip.selected = 1; settle(strip)
        XCTAssertFalse(all(strip).contains { $0.accessibilityIdentifier().hasPrefix("tab-sftp-reset-") })
        strip.selected = 0; settle(strip)
        let button = try XCTUnwrap(all(strip).compactMap { $0 as? NSButton }.first { $0.accessibilityIdentifier().hasPrefix("tab-sftp-reset-") })
        XCTAssertEqual(button.accessibilityLabel(),L("重置 SFTP"))
        XCTAssertTrue(window.makeFirstResponder(button)); window.update(); settle(strip)
        XCTAssertEqual(button.alphaValue,1,accuracy:0.01)
        sftp.sftp.panes[0].pick(nil); settle(sftp.sftp) { sftp.sftp.panes[0].state == .browse }
        let oldReduce = ViewEntrance.devReduceMotion; ViewEntrance.devReduceMotion = true
        defer { ViewEntrance.devReduceMotion = oldReduce }
        let space = try XCTUnwrap(NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,characters:" ",charactersIgnoringModifiers:" ",isARepeat:false,keyCode:49))
        button.keyDown(with:space); settle(strip)
        XCTAssertTrue(sftp.sftp.panes.allSatisfy { $0.state == .select })
        XCTAssertEqual(strip.selected,0)
        XCTAssertFalse(button.layer?.sublayers?.contains { $0.animation(forKey:"sftp-reset-spin") != nil } ?? false)
    }
}

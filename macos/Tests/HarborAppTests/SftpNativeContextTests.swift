import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SftpNativeContextTests: AppControllerTestCase {
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func fixture(_ body:(SftpView,SftpPane,NSTableView,NSWindow)throws->Void) throws {
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:directory) }
        for name in ["a.txt","b.txt"] { try Data(name.utf8).write(to:directory.appendingPathComponent(name)) }
        let view=SftpView(frame:NSRect(x:0,y:0,width:1400,height:900))
        let window=NSWindow(contentRect:view.bounds,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=view
        defer { view.closeMenus();view.teardown();window.close() }
        func settle(_ ready:()->Bool) {
            let deadline=Date(timeIntervalSinceNow:4)
            repeat { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01));view.layoutSubtreeIfNeeded() } while !ready() && Date()<deadline
        }
        for pane in view.panes {
            pane.pick(nil);settle { pane.state == .browse }
            pane.browseTo(directory.path,nav:true);settle { pane.shown.count==2 }
            XCTAssertEqual(pane.shown.map(\.name),["a.txt","b.txt"])
        }
        let pane=view.panes[0]
        let table=try XCTUnwrap(all(view).first { $0.accessibilityIdentifier()=="sftp-table-0" } as? NSTableView)
        try body(view,pane,table,window)
        XCTAssertEqual(try String(contentsOf:directory.appendingPathComponent("a.txt")),"a.txt")
        XCTAssertEqual(try String(contentsOf:directory.appendingPathComponent("b.txt")),"b.txt")
    }
    private func event(y:CGFloat,in table:NSTableView,window:NSWindow)->NSEvent {
        NSEvent.mouseEvent(with:.rightMouseDown,location:table.convert(NSPoint(x:60,y:y),to:nil),modifierFlags:[],timestamp:1,
            windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1)!
    }
    func testClickedRowBecomesTargetWhileRightClickWithinASelectionPreservesAllTargets() throws {
        try fixture { _,pane,table,window in
            pane.devSelect([0])
            XCTAssertNotNil(table.menu(for:event(y:table.rect(ofRow:1).midY,in:table,window:window)))
            XCTAssertEqual(pane.selItems().map(\.name),["b.txt"])
            pane.devSelect([0,1])
            XCTAssertNotNil(table.menu(for:event(y:table.rect(ofRow:1).midY,in:table,window:window)))
            XCTAssertEqual(pane.selItems().map(\.name),["a.txt","b.txt"])
        }
    }
    func testBlankSpaceClearsFileTargetsAndNativeValidationTracksSelection() throws {
        try fixture { _,pane,table,window in
            let menu=table.menu!
            pane.devSelect([0,1])
            let blank=table.rect(ofRow:1).maxY+table.rowHeight/2
            XCTAssertEqual(table.row(at:NSPoint(x:60,y:blank)),-1)
            XCTAssertNotNil(table.menu(for:event(y:blank,in:table,window:window)))
            XCTAssertTrue(pane.selItems().isEmpty)
            menu.update()
            for index in [0,1,2,3,5] { XCTAssertFalse(menu.items[index].isEnabled,menu.items[index].title) }
            for index in [4,6,7,8] { XCTAssertTrue(menu.items[index].isEnabled,menu.items[index].title) }
            pane.devSelect([1]);menu.update()
            XCTAssertTrue(menu.items.allSatisfy(\.isEnabled))
        }
    }
    func testRealNativeTrackingSeesTheClickedFileBeforeAnyActionCanRun() throws {
        try fixture { _,pane,table,window in
            window.alphaValue=0;window.orderBack(nil)
            pane.devSelect([0])
            let menu=table.menu!
            var opened=0
            let observer=NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:menu,queue:nil) { _ in
                opened += 1
                XCTAssertEqual(table.clickedRow,1)
                XCTAssertEqual(pane.selItems().map(\.name),["b.txt"])
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            let stop=Timer(timeInterval:0.05,repeats:true) { _ in menu.cancelTrackingWithoutAnimation() }
            RunLoop.main.add(stop,forMode:.eventTracking);RunLoop.main.add(stop,forMode:.common)
            table.rightMouseDown(with:event(y:table.rect(ofRow:1).midY,in:table,window:window));stop.invalidate()
            XCTAssertEqual(opened,1)
            XCTAssertEqual(pane.selItems().map(\.name),["b.txt"])
        }
    }
    func testNativeContextReplacesGenericAndEitherPaneMenuWithoutRunningOldActions() throws {
        defer { VMenu.close() }
        try fixture { view,pane,table,window in
            pane.devFilter("txt")
            let field=try XCTUnwrap(all(view).first { $0.accessibilityIdentifier()=="sftp-filterfield-0" } as? NSTextField)
            let marker=NSView(frame:NSRect(x:0,y:0,width:10,height:10))
            WindowOverlay.attach(marker,to:window.contentView!,order:.notification)
            let directory=pane.cwd
            for kind in ["generic","left","right"] {
                pane.devSelect([0])
                let peerSelection=view.panes[1].selItems().map(\.name)
                let anchor=try XCTUnwrap(all(view).first { $0.accessibilityIdentifier()=="sftp-actions-0" } as? NSButton)
                let stale:NSButton
                var calls=0
                if kind=="generic" {
                    VMenu.show(anchor:anchor,entries:[VMenuEntry("Fixture",fire:{calls += 1})])
                    stale=try XCTUnwrap(all(window.contentView!).compactMap { $0 as? VMenuItem }.first)
                } else {
                    let side=kind=="left" ? 0:1
                    try XCTUnwrap(all(view).first { $0.accessibilityIdentifier()=="sftp-actions-\(side)" } as? NSButton).performClick(nil)
                    stale=try XCTUnwrap(all(window.contentView!).first { $0.accessibilityIdentifier()=="sftp-menuitem-\(side)-9" } as? NSButton)
                }
                XCTAssertNotNil(stale.window)
                XCTAssertNotNil(table.menu(for:event(y:table.rect(ofRow:1).midY,in:table,window:window)))
                XCTAssertFalse(VMenu.isOpen(in:window))
                XCTAssertFalse(view.panes.contains { $0.isMenuOpen })
                XCTAssertNil(stale.window)
                XCTAssertFalse(stale.accessibilityPerformPress())
                stale.performClick(nil)
                XCTAssertEqual(calls,0)
                XCTAssertEqual(pane.selItems().map(\.name),["b.txt"])
                XCTAssertEqual(view.panes[1].selItems().map(\.name),peerSelection)
                XCTAssertEqual(field.stringValue,"txt");XCTAssertEqual(pane.cwd,directory)
                XCTAssertTrue(marker.window === window)
            }
        }
    }
    func testNativeContextDoesNotCloseAMenuOwnedByAnotherWindow() throws {
        defer { VMenu.close() }
        try fixture { _,pane,table,window in
            let other=NSWindow(contentRect:NSRect(x:0,y:0,width:400,height:300),styleMask:.borderless,backing:.buffered,defer:false)
            other.isReleasedWhenClosed=false;defer { other.close() }
            let anchor=NSView(frame:NSRect(x:20,y:200,width:20,height:20));other.contentView!.addSubview(anchor)
            VMenu.show(anchor:anchor,entries:[VMenuEntry("Fixture")])
            XCTAssertTrue(VMenu.isOpen(in:other))
            pane.devSelect([0])
            XCTAssertNotNil(table.menu(for:event(y:table.rect(ofRow:1).midY,in:table,window:window)))
            XCTAssertTrue(VMenu.isOpen(in:other))
            XCTAssertEqual(pane.selItems().map(\.name),["b.txt"])
        }
    }
}

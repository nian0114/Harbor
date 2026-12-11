import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

/// Native surface/identity tests use explicit modeled transport receipts.
/// Production packet and Windows tests establish actual channel behavior.
final class RdpClipboardFilesTests:AppControllerTestCase {
    private var host:NSWindow!,surface:NSView!,controller:RdpClipboardFiles!,session:RdSession!,other:RdSession!,root:URL!
    private var nextID:UInt64=0,cancelled:[UInt64]=[]
    private var submitted:[[URL]]=[]
    override func setUpWithError() throws {
        try super.setUpWithError()
        XCTAssertEqual(hb_core_init(),0)
        root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        host=NSWindow(contentRect:.init(x:0,y:0,width:620,height:300),styleMask:[.titled],backing:.buffered,defer:false);host.isReleasedWhenClosed=false
        surface=NSView();surface.wantsLayer=true;surface.layer?.hbBg="content";host.contentView=surface;host.makeKeyAndOrderFront(nil)
        var options=hb_rd_opts();options.proto=HB_RD_RDP;options.port=1;options.noninteractive=true;options.connect_timeout_s=1
        "127.0.0.1".withCString { options.host=$0;session=RdSession(opts:&options);other=RdSession(opts:&options) }
        controller=RdpClipboardFiles(surface:{ [weak self] in self?.surface },submit:{ [weak self] urls,_ in self?.submitted.append(urls);self?.nextID += 1;return self?.nextID ?? 0 },cancel:{ [weak self] id,_ in self?.cancelled.append(id) })
    }
    override func tearDownWithError() throws {
        controller.invalidate();controller=nil;session.close();session.free_();other.close();other.free_();session=nil;other=nil
        host.close();host=nil;surface=nil;try? FileManager.default.removeItem(at:root);try super.tearDownWithError()
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05));surface.layoutSubtreeIfNeeded() }
    private func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
    private func file() throws -> URL { let url=root.appendingPathComponent("actual source with spaces.txt");try Data("fixture".utf8).write(to:url);return url }
    private func event(_ code:hb_rd_file_stage,id:UInt64? = nil,done:UInt64 = 0,total:UInt64 = 100,from source:RdSession? = nil) {
        var event=hb_rd_event();event.type=HB_RD_EV_FILE_CLIPBOARD;event.code=Int32(code.rawValue);event.id=id ?? controller.id ?? 0;event.done=done;event.total=total
        controller.receive(event,from:source ?? session)
    }
    func testReadyIsSeparateFromProvidedBytesAndUnchangedLocalTextCannotReplaceTheOffer() throws {
        let input=NSTextField(string:"Continue editing");input.frame = .init(x:12,y:180,width:300,height:26);surface.addSubview(input);input.selectText(nil);pump()
        let responder=host.firstResponder,pasteboardVersion=NSPasteboard.general.changeCount
        XCTAssertTrue(controller.drop([try file()],session:session));pump()
        XCTAssertEqual(controller.state,.preparing);XCTAssertEqual(NSPasteboard.general.changeCount,pasteboardVersion)
        XCTAssertFalse(controller.permitsTextForwarding(changeCount:pasteboardVersion))
        event(HB_RD_FILE_OFFERED);pump();XCTAssertEqual(controller.state,.waiting)
        let status=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier() == "rdp-files-status" } as? NSTextField)
        XCTAssertEqual(status.stringValue,L("文件已放入远端剪贴板 · 在远端文件夹按 Ctrl+V 粘贴"))
        let progress=try XCTUnwrap(all(surface).compactMap { $0 as? TransferProgressView }.first);XCTAssertEqual(progress.fraction,0)
        event(HB_RD_FILE_PROGRESS,done:50);pump();XCTAssertEqual(progress.fraction,0.5)
        event(HB_RD_FILE_SENT,done:100);pump();XCTAssertEqual(controller.state,.provided)
        XCTAssertEqual(status.stringValue,L("文件内容已发送，落盘结果请在远端确认"));XCTAssertEqual(progress.fraction,1)
        XCTAssertTrue(host.firstResponder === responder);XCTAssertTrue(input.currentEditor() === responder)
        let close=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier() == "rdp-files-cancel" } as? NSButton);close.performClick(nil)
        XCTAssertFalse(all(surface).contains { $0.accessibilityIdentifier() == "rdp-files-progress" });XCTAssertTrue(cancelled.isEmpty,"Closing a completed receipt must leave the remote clipboard reusable")
        XCTAssertTrue(controller.permitsTextForwarding(changeCount:pasteboardVersion+1))
    }
    func testCancelWaitsForReceiptAndOldSessionsOrOperationIDsCannotUpdateTheNewPill() throws {
        let source=try file();XCTAssertTrue(controller.drop([source],session:session));let first=try XCTUnwrap(controller.id)
        event(HB_RD_FILE_OFFERED);controller.cancel();XCTAssertEqual(controller.state,.cancelling);XCTAssertEqual(cancelled,[first])
        event(HB_RD_FILE_SENT,done:100);XCTAssertEqual(controller.state,.cancelling)
        event(HB_RD_FILE_CANCELLED);XCTAssertEqual(controller.state,.cancelled)
        controller.invalidate();XCTAssertNil(controller.id)
        XCTAssertTrue(controller.drop([source],session:other));let second=try XCTUnwrap(controller.id)
        event(HB_RD_FILE_OFFERED,id:first,from:other);event(HB_RD_FILE_OFFERED,id:second,from:session);XCTAssertEqual(controller.state,.preparing)
        event(HB_RD_FILE_OFFERED,id:second,from:other);XCTAssertEqual(controller.state,.waiting)
        controller.invalidate();XCTAssertNil(controller.id);XCTAssertTrue(controller.permitsTextForwarding(changeCount:NSPasteboard.general.changeCount))
        XCTAssertTrue(cancelled.contains(second))
    }
    func testSixThemesKeepMultilineReceiptAndCancelVisibleInNarrowSurface() throws {
        let old=Theme.appThemeID,mode=Theme.mode;defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        host.setContentSize(.init(width:300,height:260));XCTAssertTrue(controller.drop([try file()],session:session));event(HB_RD_FILE_OFFERED)
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark : .light;Theme.reapply();pump()
            let status=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier() == "rdp-files-status" } as? NSTextField)
            let button=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier() == "rdp-files-cancel" } as? NSButton)
            XCTAssertGreaterThan(status.frame.height,20);XCTAssertLessThanOrEqual(status.frame.maxX,button.frame.minX)
            XCTAssertLessThanOrEqual(button.convert(button.bounds,to:surface).maxX,surface.bounds.maxX-10)
            if let path=ProcessInfo.processInfo.environment["HARBOR_RDP_FILES_CAPTURE_DIR"] {
                let folder=URL(fileURLWithPath:path);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let bitmap=try XCTUnwrap(surface.bitmapImageRepForCachingDisplay(in:surface.bounds));surface.cacheDisplay(in:surface.bounds,to:bitmap)
                try XCTUnwrap(bitmap.representation(using:.png,properties:[:])).write(to:folder.appendingPathComponent(skin.id+".png"))
            }
        }
    }
    func testFolderDropStaysOneOperationAndUsesCoreByteTotalsUntilItsReceipt() throws {
        let folder=root.appendingPathComponent("Project",isDirectory:true)
        try FileManager.default.createDirectory(at:folder.appendingPathComponent("empty"),withIntermediateDirectories:true)
        try Data("inside".utf8).write(to:folder.appendingPathComponent("payload.txt"))
        XCTAssertTrue(controller.drop([folder],session:session));pump()
        XCTAssertEqual(submitted,[[folder]],"Only Core enumerates a directory; the main thread submits selected roots")
        XCTAssertEqual(controller.state,.preparing)
        let status=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier()=="rdp-files-status" } as? NSTextField)
        XCTAssertEqual(status.stringValue,String(format:L("正在准备 %d 个项目…"),1))
        event(HB_RD_FILE_OFFERED,total:6);pump();XCTAssertEqual(controller.total,6)
        event(HB_RD_FILE_PROGRESS,done:3,total:6);pump()
        let progress=try XCTUnwrap(all(surface).compactMap { $0 as? TransferProgressView }.first)
        XCTAssertEqual(progress.fraction,0.5)
        event(HB_RD_FILE_SENT,done:6,total:6);pump();XCTAssertEqual(controller.state,.provided)
        XCTAssertEqual(status.stringValue,L("文件内容已发送，落盘结果请在远端确认"))
        XCTAssertEqual(submitted.count,1);XCTAssertTrue(cancelled.isEmpty)
    }
    func testFolderValidationFailureExplainsBoundsAndStaysReadableInEveryTheme() throws {
        let old=Theme.appThemeID,mode=Theme.mode;defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        let folder=root.appendingPathComponent("Project",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        host.setContentSize(.init(width:300,height:300))
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark : .light;Theme.reapply()
            XCTAssertTrue(controller.drop([folder],session:session))
            var failure=hb_rd_event();failure.type=HB_RD_EV_FILE_CLIPBOARD;failure.id=controller.id ?? 0;failure.code=Int32(HB_RD_FILE_FAILED.rawValue)
            "invalid_files".withCString { failure.text=UnsafeMutablePointer(mutating:$0);controller.receive(failure,from:session) };pump()
            XCTAssertEqual(controller.state,.failed)
            let status=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier()=="rdp-files-status" } as? NSTextField)
            let button=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier()=="rdp-files-cancel" } as? NSButton)
            XCTAssertEqual(status.stringValue,L("请选择可读的文件或文件夹；总计最多 64 项、16 层，名称须适用于 Windows，且不能包含链接。"))
            XCTAssertLessThanOrEqual(status.frame.maxX,button.frame.minX)
            XCTAssertGreaterThanOrEqual(status.convert(status.bounds,to:surface).minY,0)
        }
    }
    func testReceiveCancelCanFinishAnAlreadyPublishedFileWithoutWaitingForAnotherReceipt() throws {
        controller.showReceive(id:90,name:"received.bin",total:4,session:session,cancel:{ [weak self] id,_ in self?.cancelled.append(id) })
        controller.cancel();XCTAssertEqual(controller.state,.cancelling);XCTAssertEqual(cancelled,[90])
        var event=hb_rd_event();event.type=HB_RD_EV_FILE_RECEIVE;event.id=90;event.code=Int32(HB_RD_RECEIVE_COMPLETE.rawValue);event.done=4;event.total=4
        controller.receive(event,from:other);XCTAssertEqual(controller.state,.cancelling)
        controller.receive(event,from:session);pump();XCTAssertEqual(controller.state,.provided)
        let status=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier()=="rdp-files-status" } as? NSTextField)
        XCTAssertEqual(status.stringValue,L("文件已接收到本地"))
        let old=Theme.appThemeID,mode=Theme.mode;defer { Theme.appThemeID=old;Theme.mode=mode;Theme.reapply() }
        host.setContentSize(.init(width:300,height:260))
        for skin in AppTheme.all {
            Theme.appThemeID=skin.id;Theme.mode=skin.isDark ? .dark : .light;Theme.reapply()
            controller.showReceive(id:91,name:"received.bin",total:4096,session:session,cancel:{ _,_ in })
            var failure=hb_rd_event();failure.type=HB_RD_EV_FILE_RECEIVE;failure.id=91;failure.code=Int32(HB_RD_RECEIVE_FAILED.rawValue)
            "storage".withCString { failure.text=UnsafeMutablePointer(mutating:$0);controller.receive(failure,from:session) };pump()
            let label=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier()=="rdp-files-status" } as? NSTextField)
            let button=try XCTUnwrap(all(surface).first { $0.accessibilityIdentifier()=="rdp-files-cancel" } as? NSButton)
            XCTAssertGreaterThan(label.frame.height,20);XCTAssertLessThanOrEqual(label.frame.maxX,button.frame.minX)
            XCTAssertLessThanOrEqual(button.convert(button.bounds,to:surface).maxX,surface.bounds.maxX-10)
        }
    }
}

import AppKit
import CHarbor
import HarborKit
import XCTest
import Darwin
@testable import Harbor

/// A separate AppKit process reads real lazy file URLs over pasteboard IPC.
/// Transport receipts are modeled; Core tests cover actual packet routing.
final class RdpRemoteFilesTests:AppControllerTestCase {
    private var controller:RdpRemoteFiles!,progress:RdpClipboardFiles!,session:RdSession!,other:RdSession!,pasteboard:NSPasteboard!,host:NSWindow!,surface:NSView!,root:URL!
    private var onSubmit:(((id:UInt64,selection:UInt64,index:UInt32,url:URL))->Void)?
    private static var helperRoot:URL?
    private var notices = [String]()
    private var submitted:[(id:UInt64,selection:UInt64,index:UInt32,url:URL)]=[],cancelled:[UInt64]=[]
    override func setUpWithError() throws {
        try super.setUpWithError();XCTAssertEqual(hb_core_init(),0)
        root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        host=NSWindow(contentRect:.init(x:0,y:0,width:360,height:220),styleMask:[.titled],backing:.buffered,defer:false);host.isReleasedWhenClosed=false
        surface=NSView();host.contentView=surface;host.makeKeyAndOrderFront(nil)
        var opts=hb_rd_opts();opts.proto=HB_RD_RDP;opts.port=1;opts.noninteractive=true;opts.connect_timeout_s=1
        "127.0.0.1".withCString { opts.host=$0;session=RdSession(opts:&opts);other=RdSession(opts:&opts) }
        pasteboard=NSPasteboard.withUniqueName();progress=RdpClipboardFiles(surface:{ [weak self] in self?.surface })
        controller=RdpRemoteFiles(progress:progress,pasteboard:pasteboard,submit:{ [weak self] _,selection,index,url in
            guard let self else { return 0 };let id=UInt64(self.submitted.count+1)
            let request=(id,selection,index,url);self.submitted.append(request);self.onSubmit?(request);return id
        },cancel:{ [weak self] _,id in self?.cancelled.append(id) },notice:{ [weak self] in self?.notices.append($0) })
    }
    override func tearDownWithError() throws {
        controller.invalidate();controller=nil;progress.invalidate();progress=nil;pasteboard.releaseGlobally();pasteboard=nil
        session.close();session.free_();other.close();other.free_();session=nil;other=nil;host.close();host=nil;surface=nil
        for directory in Set(submitted.map { $0.url.deletingLastPathComponent().deletingLastPathComponent() }) where directory.lastPathComponent.hasPrefix("harbor-rdp-clipboard-") { try? FileManager.default.removeItem(at:directory) }
        try? FileManager.default.removeItem(at:root);try super.tearDownWithError()
    }
    private func pump(until predicate:()->Bool = { false },timeout:TimeInterval=0.1) {
        let limit=Date(timeIntervalSinceNow:timeout)
        while !predicate() && Date()<limit { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01)) }
    }
    private func offer(_ id:UInt64=42,json:String="{\"files\":[{\"name\":\"payload file.bin\",\"size\":4},{\"name\":\"empty.txt\",\"size\":0}]}",publish:Bool=true) {
        var event=hb_rd_event();event.type=HB_RD_EV_REMOTE_FILES;event.id=id;event.code=Int32(HB_RD_REMOTE_FILES_AVAILABLE.rawValue)
        json.withCString { event.text=UnsafeMutablePointer(mutating:$0);controller.receive(event,from:session,publish:publish) }
    }
    private func reader() throws -> URL {
        if let root=Self.helperRoot { return root.appendingPathComponent("reader") }
        let directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let code = #"""
        import AppKit
        import Foundation
        let pasteboard=NSPasteboard(name:.init(CommandLine.arguments[1]))
        let urls=(pasteboard.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]) ?? []
        let result=urls.map { url -> [String:String] in
            var result=["path":url.path,"data":((try? Data(contentsOf:url)) ?? Data()).base64EncodedString()]
            var directory:ObjCBool=false
            if FileManager.default.fileExists(atPath:url.path,isDirectory:&directory),directory.boolValue {
                result["kind"]="directory"
                var children:[String:String]=[:]
                // Foundation's enumerator can canonicalize /var to /private/var.
                let base=url.resolvingSymlinksInPath().path
                if let iterator=FileManager.default.enumerator(at:url,includingPropertiesForKeys:[.isDirectoryKey,.isRegularFileKey]) {
                    for case let child as URL in iterator {
                        let relative=String(child.resolvingSymlinksInPath().path.dropFirst(base.count+1))
                        let values=try? child.resourceValues(forKeys:[.isDirectoryKey])
                        children[relative+(values?.isDirectory == true ? "/" : "")]=values?.isDirectory == true ? "" : ((try? Data(contentsOf:child)) ?? Data()).base64EncodedString()
                    }
                }
                result["tree"]=String(decoding:try! JSONSerialization.data(withJSONObject:children,options:.sortedKeys),as:UTF8.self)
            } else { result["kind"]="file" }
            return result
        }
        try JSONSerialization.data(withJSONObject:result).write(to:URL(fileURLWithPath:CommandLine.arguments[2]),options:.atomic)
        """#
        let source=directory.appendingPathComponent("reader.swift"),binary=directory.appendingPathComponent("reader")
        try code.write(to:source,atomically:true,encoding:.utf8)
        let compile=Process();compile.executableURL=URL(fileURLWithPath:"/usr/bin/xcrun");compile.arguments=["swiftc",source.path,"-o",binary.path]
        try compile.run();compile.waitUntilExit();XCTAssertEqual(compile.terminationStatus,0);Self.helperRoot=directory;return binary
    }
    override class func tearDown() { if let root=helperRoot { try? FileManager.default.removeItem(at:root) };helperRoot=nil;super.tearDown() }
    private func readInOtherProcess() throws -> [[String:String]] {
        let output=root.appendingPathComponent("result.json"),child=Process();child.executableURL=try reader();child.arguments=[pasteboard.name.rawValue,output.path]
        try child.run();pump(until:{ !child.isRunning },timeout:8)
        if child.isRunning { child.terminate();XCTFail("Pasteboard reader did not finish") }
        XCTAssertEqual(child.terminationStatus,0)
        return try XCTUnwrap(JSONSerialization.jsonObject(with:Data(contentsOf:output)) as? [[String:String]])
    }
    private func receipt(_ request:(id:UInt64,selection:UInt64,index:UInt32,url:URL),from source:RdSession?=nil) throws {
        let data=request.index==0 ? Data("good".utf8) : Data();try data.write(to:request.url)
        var event=hb_rd_event();event.type=HB_RD_EV_FILE_RECEIVE;event.id=request.id;event.code=Int32(HB_RD_RECEIVE_COMPLETE.rawValue);event.done=UInt64(data.count);event.total=event.done
        request.url.path.withCString { event.text2=UnsafeMutablePointer(mutating:$0);controller.receive(event,from:source ?? session,publish:true) }
    }
    private func treeOffer() {
        offer(json:"{\"files\":[{\"name\":\"Project\",\"size\":4,\"directory\":true,\"index\":7},{\"name\":\"loose.txt\",\"size\":1,\"directory\":false,\"index\":2}]}")
    }
    private func treeReceipt(_ request:(id:UInt64,selection:UInt64,index:UInt32,url:URL),from source:RdSession?=nil) throws {
        let size:UInt64
        if request.index==7 {
            try FileManager.default.createDirectory(at:request.url.appendingPathComponent("\u{5B50}\u{76EE}\u{5F55}"),withIntermediateDirectories:true)
            try FileManager.default.createDirectory(at:request.url.appendingPathComponent("\u{7A7A}\u{76EE}\u{5F55}"),withIntermediateDirectories:true)
            try Data("good".utf8).write(to:request.url.appendingPathComponent("\u{5B50}\u{76EE}\u{5F55}/\u{5185}\u{5BB9}.txt"))
            try Data().write(to:request.url.appendingPathComponent("zero.txt"));size=4
        } else { try Data("x".utf8).write(to:request.url);size=1 }
        var event=hb_rd_event();event.type=HB_RD_EV_FILE_RECEIVE;event.id=request.id;event.code=Int32(HB_RD_RECEIVE_COMPLETE.rawValue);event.done=size;event.total=size
        request.url.path.withCString { event.text2=UnsafeMutablePointer(mutating:$0);controller.receive(event,from:source ?? session,publish:true) }
    }
    func testOtherProcessMaterializesACompleteFolderWithOriginalWireIndexesAndEmptyDirectories() throws {
        treeOffer();XCTAssertTrue(controller.available);XCTAssertEqual(controller.entries.count,2);XCTAssertTrue(submitted.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path),[])
        onSubmit={ request in
            XCTAssertFalse(FileManager.default.fileExists(atPath:request.url.path));XCTAssertTrue([UInt32(7),2].contains(request.index))
            DispatchQueue.main.asyncAfter(deadline:.now()+0.05) { do { try self.treeReceipt(request) } catch { XCTFail("Folder fixture failed: \(error)") } }
        }
        let result=try readInOtherProcess();XCTAssertEqual(result.count,2);XCTAssertEqual(submitted.map(\.index),[7,2])
        let folder=try XCTUnwrap(result.first { $0["kind"]=="directory" })
        XCTAssertEqual(URL(fileURLWithPath:try XCTUnwrap(folder["path"])).lastPathComponent,"Project")
        let tree=try XCTUnwrap(JSONSerialization.jsonObject(with:Data(try XCTUnwrap(folder["tree"]).utf8)) as? [String:String])
        XCTAssertEqual(tree,["\u{5B50}\u{76EE}\u{5F55}/":"","\u{5B50}\u{76EE}\u{5F55}/\u{5185}\u{5BB9}.txt":Data("good".utf8).base64EncodedString(),"\u{7A7A}\u{76EE}\u{5F55}/":"","zero.txt":""])
        XCTAssertEqual(result.first { $0["kind"]=="file" }?["data"],Data("x".utf8).base64EncodedString())
        XCTAssertEqual(progress.state,.provided);XCTAssertTrue(cancelled.isEmpty)
    }
    func testExplicitFolderBatchKeepsWireIndexesAndCancelDropsRemainingRoots() throws {
        treeOffer();controller.receiveAll(to:root);XCTAssertEqual(submitted.count,1);XCTAssertEqual(submitted.first?.index,7)
        progress.cancel();XCTAssertEqual(cancelled,[1])
        var cancelledEvent=hb_rd_event();cancelledEvent.type=HB_RD_EV_FILE_RECEIVE;cancelledEvent.id=1;cancelledEvent.code=Int32(HB_RD_RECEIVE_CANCELLED.rawValue)
        controller.receive(cancelledEvent,from:session,publish:true)
        XCTAssertEqual(submitted.count,1);XCTAssertEqual(progress.state,.cancelled)
        controller.receiveAll(to:root);XCTAssertEqual(submitted.count,2);XCTAssertEqual(submitted.last?.index,7)
        try treeReceipt(try XCTUnwrap(submitted.last));XCTAssertEqual(submitted.count,3);XCTAssertEqual(submitted.last?.index,2)
        try treeReceipt(try XCTUnwrap(submitted.last));XCTAssertEqual(progress.state,.provided)
        XCTAssertEqual(try Data(contentsOf:root.appendingPathComponent("Project/\u{5B50}\u{76EE}\u{5F55}/\u{5185}\u{5BB9}.txt")),Data("good".utf8))
    }
    func testFailedPasteboardItemIsReportedEvenWhenNextItemSucceeds() throws {
        offer()
        onSubmit = { request in DispatchQueue.main.async {
            if request.index == 0 {
                var event = hb_rd_event()
                event.type = HB_RD_EV_FILE_RECEIVE
                event.id = request.id
                event.code = Int32(HB_RD_RECEIVE_FAILED.rawValue)
                self.controller.receive(event,from:self.session,publish:true)
            } else {
                do { try self.receipt(request) } catch { XCTFail("Fixture write failed") }
            }
        } }
        let files = try readInOtherProcess()
        XCTAssertEqual(files.compactMap { $0["path"].map { URL(fileURLWithPath:$0).lastPathComponent } },["empty.txt"])
        XCTAssertEqual(notices,[String(format:L("%d 个远端文件未能接收"),1)])
    }
    func testTruncatedFileDoesNotPublishURLOrReportSuccess() throws {
        offer(json:#"{"files":[{"name":"short.bin","size":4}]}"#)
        onSubmit={ request in DispatchQueue.main.async {
            do {
                try Data([1,2]).write(to:request.url)
                var event=hb_rd_event()
                event.type=HB_RD_EV_FILE_RECEIVE;event.id=request.id
                event.code=Int32(HB_RD_RECEIVE_COMPLETE.rawValue);event.done=4;event.total=4
                request.url.path.withCString {
                    event.text2=UnsafeMutablePointer(mutating:$0)
                    self.controller.receive(event,from:self.session,publish:true)
                }
            } catch { XCTFail("Truncated file fixture failed: \(error)") }
        } }
        XCTAssertEqual(try readInOtherProcess(),[])
        XCTAssertEqual(progress.state,.failed)
    }

    func testFolderURLIsNotPublishedWhenTheCompletionHasTheWrongFilesystemType() throws {
        offer(json:"{\"files\":[{\"name\":\"Project\",\"size\":4,\"directory\":true,\"index\":7}]}")
        onSubmit={ request in DispatchQueue.main.asyncAfter(deadline:.now()+0.05) {
            do {
                try Data("good".utf8).write(to:request.url) // A file cannot stand in for the promised folder.
                var event=hb_rd_event();event.type=HB_RD_EV_FILE_RECEIVE;event.id=request.id;event.code=Int32(HB_RD_RECEIVE_COMPLETE.rawValue);event.done=4;event.total=4
                request.url.path.withCString { event.text2=UnsafeMutablePointer(mutating:$0);self.controller.receive(event,from:self.session,publish:true) }
            } catch { XCTFail("Wrong-type fixture failed: \(error)") }
        } }
        XCTAssertEqual(try readInOtherProcess(),[]);XCTAssertEqual(submitted.count,1)
        XCTAssertEqual(progress.state,.failed)
    }
    func testOtherProcessMaterializesFileURLsOnlyOnReadWhileMainQueueAndInputStayResponsive() throws {
        let field=NSTextField(string:"keep editing");field.frame = .init(x:8,y:150,width:220,height:24);surface.addSubview(field);field.selectText(nil);pump();let responder=host.firstResponder
        offer();let version=pasteboard.changeCount
        XCTAssertTrue(controller.available);XCTAssertTrue(submitted.isEmpty);XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath:root.path)).isEmpty)
        XCTAssertNil(pasteboard.string(forType:.string));XCTAssertTrue(submitted.isEmpty)
        var inputEvents=0,mainQueueAdvanced=false
        let monitor=NSEvent.addLocalMonitorForEvents(matching:.keyDown) { _ in inputEvents += 1;return nil };defer { if let monitor { NSEvent.removeMonitor(monitor) } }
        onSubmit={ request in
            XCTAssertFalse(FileManager.default.fileExists(atPath:request.url.path));XCTAssertEqual(request.selection,42)
            DispatchQueue.main.asyncAfter(deadline:.now()+0.05) {
                mainQueueAdvanced=true
                if let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:self.host.windowNumber,context:nil,characters:"x",charactersIgnoringModifiers:"x",isARepeat:false,keyCode:7) { NSApp.postEvent(event,atStart:false) }
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+0.15) { do { try self.receipt(request) } catch { XCTFail("Fixture write failed: \(error)") } }
        }
        let result=try readInOtherProcess();XCTAssertEqual(result.count,2);XCTAssertEqual(submitted.count,2)
        XCTAssertEqual(Set(result.compactMap { $0["path"].map { URL(fileURLWithPath:$0).lastPathComponent } }),["payload file.bin","empty.txt"])
        XCTAssertEqual(Set(result.compactMap { $0["data"] }),[Data("good".utf8).base64EncodedString(),""])
        XCTAssertTrue(mainQueueAdvanced);XCTAssertGreaterThan(inputEvents,0);XCTAssertEqual(pasteboard.changeCount,version)
        XCTAssertTrue(cancelled.isEmpty);XCTAssertEqual(progress.state,.provided);XCTAssertTrue(host.firstResponder === responder)
    }
    func testInvalidationUnblocksThePasteboardReaderAndPreservesAnUnrelatedOwner() throws {
        offer()
        onSubmit={ _ in DispatchQueue.main.asyncAfter(deadline:.now()+0.1) {
            self.pasteboard.clearContents();self.pasteboard.setString("User clipboard",forType:.string);self.controller.invalidate()
        } }
        let result=try readInOtherProcess();XCTAssertTrue(result.isEmpty);XCTAssertEqual(cancelled,[1]);XCTAssertFalse(controller.available)
        XCTAssertEqual(pasteboard.string(forType:.string),"User clipboard")
        try receipt(try XCTUnwrap(submitted.first));pump();XCTAssertFalse(controller.available)
        XCTAssertTrue(notices.isEmpty)
    }
    func testExplicitBatchQueuesReceivesAndRejectsWrongSessionOrLateReceipts() throws {
        offer();controller.receiveAll(to:root);XCTAssertEqual(submitted.count,1)
        let first=try XCTUnwrap(submitted.first);try receipt(first,from:other);XCTAssertEqual(submitted.count,1)
        try receipt(first);XCTAssertEqual(submitted.count,2)
        try receipt(first);XCTAssertEqual(submitted.count,2)
        try receipt(try XCTUnwrap(submitted.last));XCTAssertEqual(progress.state,.provided);XCTAssertTrue(cancelled.isEmpty)
        XCTAssertEqual(try Data(contentsOf:root.appendingPathComponent("payload file.bin")),Data("good".utf8))
        XCTAssertEqual(try Data(contentsOf:root.appendingPathComponent("empty.txt")),Data())
    }
    func testSecondDestinationConflictKeepsBothFilesAndRejectsLateSuccess() throws {
        let existing = root.appendingPathComponent("empty.txt")
        try Data("original".utf8).write(to:existing)
        offer()
        controller.receiveAll(to:root)
        let first = try XCTUnwrap(submitted.first)
        try receipt(first)
        let second = try XCTUnwrap(submitted.last)
        XCTAssertNotEqual(first.id,second.id)
        XCTAssertEqual(second.url,existing)
        var event=hb_rd_event()
        event.type=HB_RD_EV_FILE_RECEIVE
        event.id=second.id
        event.code=Int32(HB_RD_RECEIVE_FAILED.rawValue)
        controller.receive(event,from:session,publish:true)
        event.code=Int32(HB_RD_RECEIVE_COMPLETE.rawValue)
        controller.receive(event,from:session,publish:true)
        XCTAssertEqual(progress.state,.failed)
        XCTAssertEqual(notices,[String(format:L("%d 个远端文件未能接收"),1)])
        XCTAssertEqual(try Data(contentsOf:first.url),Data("good".utf8))
        XCTAssertEqual(try Data(contentsOf:existing),Data("original".utf8))
    }
    func testCancelOfPreviousSelectionPreservesNewlyQueuedFiles() throws {
        offer(42)
        controller.receiveAll(to:root)
        offer(43)
        controller.receiveAll(to:root)
        XCTAssertEqual(submitted.map { $0.selection },[42])
        progress.cancel()
        XCTAssertEqual(cancelled,[1])
        var event=hb_rd_event()
        event.type=HB_RD_EV_FILE_RECEIVE;event.id=1;event.code=Int32(HB_RD_RECEIVE_CANCELLED.rawValue)
        controller.receive(event,from:session,publish:true)
        XCTAssertEqual(submitted.map { $0.selection },[42,43])
        try receipt(try XCTUnwrap(submitted.dropFirst().first))
        XCTAssertEqual(submitted.map { $0.selection },[42,43,43])
        try receipt(try XCTUnwrap(submitted.last))
        XCTAssertEqual(progress.state,.provided)
    }

    func testCancelPreservesOtherDestinationAndPasteboardForSameSelection() throws {
        let second = root.appendingPathComponent("second")
        try FileManager.default.createDirectory(at:second,withIntermediateDirectories:false)
        offer()
        controller.receiveAll(to:root)
        controller.receiveAll(to:second)
        progress.cancel()
        var event=hb_rd_event()
        event.type=HB_RD_EV_FILE_RECEIVE
        event.id=1
        event.code=Int32(HB_RD_RECEIVE_CANCELLED.rawValue)
        controller.receive(event,from:session,publish:true)
        XCTAssertEqual(cancelled,[1])
        let next = try XCTUnwrap(submitted.dropFirst().first)
        XCTAssertEqual(next.url.path,second.appendingPathComponent("payload file.bin").path)
        try receipt(next)
        try receipt(try XCTUnwrap(submitted.dropFirst(2).first))
        XCTAssertEqual(submitted.map(\.index),[0,0,1])
        XCTAssertEqual(try Data(contentsOf:next.url),Data("good".utf8))
        XCTAssertEqual(try Data(contentsOf:second.appendingPathComponent("empty.txt")),Data())
        onSubmit={ request in DispatchQueue.main.asyncAfter(deadline:.now()+0.05) { try? self.receipt(request) } }
        XCTAssertEqual(try readInOtherProcess().count,2)
        XCTAssertTrue(notices.isEmpty)
    }
    func testCancelPasteboardPreservesQueuedManualReceive() throws {
        offer()
        onSubmit = { request in DispatchQueue.main.async {
            if request.id == 1 {
                self.controller.receiveAll(to:self.root)
                self.progress.cancel()
                var event=hb_rd_event()
                event.type=HB_RD_EV_FILE_RECEIVE
                event.id=request.id
                event.code=Int32(HB_RD_RECEIVE_CANCELLED.rawValue)
                self.controller.receive(event,from:self.session,publish:true)
            } else {
                do { try self.receipt(request) } catch { XCTFail("Fixture write failed") }
            }
        } }
        XCTAssertEqual(try readInOtherProcess(),[])
        pump(until:{ self.progress.state == .provided },timeout:2)
        XCTAssertEqual(cancelled,[1])
        XCTAssertEqual(submitted.map(\.index),[0,0,1])
        XCTAssertEqual(try Data(contentsOf:root.appendingPathComponent("payload file.bin")),Data("good".utf8))
        XCTAssertEqual(try Data(contentsOf:root.appendingPathComponent("empty.txt")),Data())
        XCTAssertTrue(notices.isEmpty)
    }
    func testCancelStopsTheRemainingBatchAndAnExplicitRetryCanReceiveAgain() throws {
        offer();controller.receiveAll(to:root);XCTAssertEqual(submitted.count,1)
        progress.cancel();XCTAssertEqual(cancelled,[1]);XCTAssertEqual(progress.state,.cancelling)
        var event=hb_rd_event();event.type=HB_RD_EV_FILE_RECEIVE;event.id=1;event.code=Int32(HB_RD_RECEIVE_CANCELLED.rawValue)
        controller.receive(event,from:session,publish:true)
        XCTAssertEqual(submitted.count,1);XCTAssertEqual(progress.state,.cancelled)
        controller.receiveAll(to:root);XCTAssertEqual(submitted.count,2);try receipt(try XCTUnwrap(submitted.last))
        XCTAssertEqual(submitted.count,3);try receipt(try XCTUnwrap(submitted.last));XCTAssertEqual(progress.state,.provided)
    }
    func testExpiredCacheCollectionPreservesLeasedAndUnrelatedDirectories() throws {
        let temporary=FileManager.default.temporaryDirectory
        let expired=temporary.appendingPathComponent("harbor-rdp-clipboard-"+UUID().uuidString),locked=temporary.appendingPathComponent("harbor-rdp-clipboard-"+UUID().uuidString)
        for directory in [expired,locked] {
            try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            try Data().write(to:directory.appendingPathComponent(".lease"))
            try FileManager.default.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-90000)],ofItemAtPath:directory.path)
        }
        let held=locked.appendingPathComponent(".lease").path.withCString { Darwin.open($0,O_RDWR|O_CLOEXEC) };XCTAssertGreaterThanOrEqual(held,0);XCTAssertEqual(flock(held,LOCK_EX|LOCK_NB),0)
        defer { Darwin.close(held);try? FileManager.default.removeItem(at:expired);try? FileManager.default.removeItem(at:locked) }
        offer();onSubmit={ request in DispatchQueue.main.asyncAfter(deadline:.now()+0.05) { try? self.receipt(request) } }
        XCTAssertEqual(try readInOtherProcess().count,2)
        pump(until:{ !FileManager.default.fileExists(atPath:expired.path) },timeout:2)
        XCTAssertFalse(FileManager.default.fileExists(atPath:expired.path));XCTAssertTrue(FileManager.default.fileExists(atPath:locked.path));XCTAssertTrue(FileManager.default.fileExists(atPath:root.path))
    }
    func testPayloadNamedLikeThePrivateLeaseDoesNotCollideWithCacheMetadata() throws {
        offer(json:"{\"files\":[{\"name\":\".lease\",\"size\":4}]}")
        onSubmit={ request in
            XCTAssertFalse(FileManager.default.fileExists(atPath:request.url.path))
            DispatchQueue.main.asyncAfter(deadline:.now()+0.05) { try? self.receipt(request) }
        }
        let result=try readInOtherProcess();XCTAssertEqual(result.count,1);XCTAssertEqual(result.first?["data"],Data("good".utf8).base64EncodedString())
        let received=try XCTUnwrap(submitted.first?.url);XCTAssertEqual(received.lastPathComponent,".lease");XCTAssertEqual(received.deletingLastPathComponent().lastPathComponent,"files")
    }
    func testMalformedOrInactiveOffersDoNotPublishPromisesOrFetchFiles() throws {
        pasteboard.clearContents();pasteboard.setString("keep",forType:.string);let version=pasteboard.changeCount
        offer(publish:false);XCTAssertFalse(controller.available);XCTAssertEqual(pasteboard.changeCount,version)
        for json in ["{}","{\"files\":[]}","{\"files\":[{\"name\":\"../escape\",\"size\":0}]}","{\"files\":[{\"name\":\"file\",\"size\":-1}]}","{\"files\":[{\"name\":\"same\",\"size\":0},{\"name\":\"SAME\",\"size\":0}]}",
            "{\"files\":[{\"name\":\"Project\",\"size\":0,\"directory\":true,\"index\":64}]}",
            "{\"files\":[{\"name\":\"Project\",\"size\":0,\"directory\":true,\"index\":7},{\"name\":\"other\",\"size\":0,\"index\":7}]}",
            "{\"files\":[{\"name\":\"Project\\\\child\",\"size\":0,\"directory\":true,\"index\":7}]}",
            "{\"files\":[{\"name\":\"Project\",\"size\":70368744177665,\"directory\":true,\"index\":7}]}"
        ] {
            offer(json:json);XCTAssertFalse(controller.available);XCTAssertTrue(submitted.isEmpty);XCTAssertEqual(pasteboard.changeCount,version)
        }
    }
    func testFolderTotalsCanExceedOneFileLimitWithoutFetchingOnMetadata() {
        offer(json:"{\"files\":[{\"name\":\"Project\",\"size\":2199023255552,\"directory\":true,\"index\":7}]}")
        XCTAssertTrue(controller.available);XCTAssertEqual(controller.entries.first?.size,2<<40);XCTAssertTrue(submitted.isEmpty)
    }
}

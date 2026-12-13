import AppKit
import CHarbor
import HarborKit
import Darwin

/// Lazy file URLs materialize into private clipboard storage only when another
/// application requests them. All receives retain their session/selection IDs.
final class RdpRemoteFiles {
    struct Entry:Decodable,Equatable {
        let name:String,size:UInt64
        let index:UInt32?,directory:Bool?
    }
    private struct Metadata:Decodable { let files:[Entry] }
    private final class Request {
        weak var session:RdSession?
        let batch:UUID? // nil groups lazy pasteboard requests for the selection.
        let selection:UInt64,index:UInt32,url:URL,entry:Entry
        var completion:((Error?)->Void)?,operation:UInt64=0
        init(session:RdSession,selection:UInt64,index:UInt32,url:URL,entry:Entry,batch:UUID?,completion:@escaping (Error?)->Void) {
            self.batch=batch
            self.session=session;self.selection=selection;self.index=index;self.url=url;self.entry=entry;self.completion=completion
        }
        func finish(_ error:Error?) { let callback=completion;completion=nil;callback?(error) }
    }
    private let pasteboard:NSPasteboard,progress:RdpClipboardFiles
    private let submit:(RdSession,UInt64,UInt32,URL)->UInt64,cancel:(RdSession,UInt64)->Void
    private let notice:(String)->Void
    private weak var session:RdSession?
    private var providers:[Provider]=[],queue:[Request]=[],active:Request?,pasteboardVersion:Int?,lifetime=UUID()
    private var clipboardCancelled=false
    private(set) var selection:UInt64?,entries:[Entry]=[]
    var available:Bool { selection != nil && !entries.isEmpty && session != nil }
    init(progress:RdpClipboardFiles,pasteboard:NSPasteboard = .general,
         submit:@escaping (RdSession,UInt64,UInt32,URL)->UInt64 = { $0.receiveFile(selection:$1,index:$2,to:$3) },
         cancel:@escaping (RdSession,UInt64)->Void = { $0.cancelReceiveFile($1) },notice:@escaping (String)->Void = { _ in }) {
        self.progress=progress;self.pasteboard=pasteboard;self.submit=submit;self.cancel=cancel;self.notice=notice
    }
    deinit { invalidate() }
    func receive(_ event:hb_rd_event,from source:RdSession,publish:Bool) {
        if event.type==HB_RD_EV_FILE_RECEIVE {
            guard let request=active,request.session === source,request.operation==event.id else { return }
            var checked = event
            if event.code == Int32(HB_RD_RECEIVE_COMPLETE.rawValue) {
                let values = try? request.url.resourceValues(forKeys:[.isDirectoryKey,.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                let matches = request.entry.directory == true
                    ? values?.isDirectory == true
                    : values?.isRegularFile == true && values?.fileSize == Int(exactly:request.entry.size)
                if event.text2.str != request.url.path || event.done != request.entry.size ||
                    event.total != request.entry.size || values?.isSymbolicLink != false || !matches {
                    checked.code = Int32(HB_RD_RECEIVE_FAILED.rawValue)
                    checked.text = nil
                }
            }
            progress.receive(checked,from:source)
            switch event.code {
            case Int32(HB_RD_RECEIVE_COMPLETE.rawValue):
                active=nil;request.finish(checked.code == event.code ? nil : CocoaError(.fileReadCorruptFile));startNext()
            case Int32(HB_RD_RECEIVE_CANCELLED.rawValue),Int32(HB_RD_RECEIVE_FAILED.rawValue):
                active=nil;request.finish(CocoaError(event.code==Int32(HB_RD_RECEIVE_CANCELLED.rawValue) ? .userCancelled : .fileReadUnknown));startNext()
            default:break
            }
            return
        }
        guard event.type==HB_RD_EV_REMOTE_FILES else { return }
        if let session,session !== source { return }
        clearSelection()
        guard publish,event.code==Int32(HB_RD_REMOTE_FILES_AVAILABLE.rawValue),event.id>0,
              let text=event.text,let data=String(cString:text).data(using:.utf8),data.count<=128*1024,
              let metadata=try? JSONDecoder().decode(Metadata.self,from:data),!metadata.files.isEmpty,metadata.files.count<=64 else { return }
        var names=Set<String>(),indexes=Set<UInt32>()
        for (position,entry) in metadata.files.enumerated() {
            let index=entry.index ?? UInt32(position)
            guard index<64,indexes.insert(index).inserted,!entry.name.isEmpty,entry.name != ".",entry.name != "..",entry.size<=(entry.directory == true ? 64<<40 : 1<<40),
                  !entry.name.contains(where:{ $0=="/" || $0=="\\" || $0.unicodeScalars.contains(where:{ CharacterSet.controlCharacters.contains($0) }) }),
                  names.insert(entry.name.precomposedStringWithCanonicalMapping.lowercased()).inserted else { return }
        }
        session=source;selection=event.id;entries=metadata.files
        let cache=Cache()
        providers=entries.enumerated().map { Provider(owner:self,entry:$0.element,index:UInt32($0.offset),selection:event.id,lifetime:lifetime,session:source,cache:cache) }
        let items=providers.map { provider -> NSPasteboardItem in
            let item=NSPasteboardItem();item.setDataProvider(provider,forTypes:[.fileURL]);return item
        }
        pasteboard.clearContents()
        if pasteboard.writeObjects(items) { pasteboardVersion=pasteboard.changeCount }
    }
    private func clearSelection(error:CocoaError = CocoaError(.fileReadUnknown)) {
        selection=nil;entries=[];providers=[];session=nil;clipboardCancelled=false
        if let pasteboardVersion,pasteboardVersion==pasteboard.changeCount { pasteboard.clearContents() };pasteboardVersion=nil
        let pending=queue;queue=[];pending.forEach { $0.finish(error) }
    }
    @discardableResult private func enqueue(source:RdSession,selection:UInt64,index:UInt32,url:URL,token:UUID,batch:UUID?=nil,completion:@escaping (Error?)->Void) -> Request? {
        guard token==lifetime,session === source,self.selection==selection,Int(index)<entries.count,queue.count<256,url.isFileURL,url.path.hasPrefix("/") else {
            completion(CocoaError(.fileReadUnknown));return nil
        }
        let entry=entries[Int(index)]
        let request=Request(session:source,selection:selection,index:entry.index ?? index,url:url,entry:entry,batch:batch,completion:completion)
        queue.append(request);startNext();return request
    }
    private func startNext() {
        guard active==nil else { return }
        while !queue.isEmpty {
            let request=queue.removeFirst()
            guard let source=request.session else { request.finish(CocoaError(.fileReadUnknown));continue }
            let operation=submit(source,request.selection,request.index,request.url)
            guard operation != 0 else { request.finish(CocoaError(.fileReadUnknown));continue }
            request.operation=operation;active=request
            progress.showReceive(id:operation,name:request.entry.name,total:request.entry.size,session:source,cancel:{ [weak self] id,source in self?.cancelBatch(source:source,operation:id) });return
        }
    }
    func receiveAll(in window:NSWindow?) {
        guard available,let source=session,let selection else { return }
        let entries=self.entries,token=lifetime,panel=NSOpenPanel()
        panel.canChooseFiles=false;panel.canChooseDirectories=true;panel.allowsMultipleSelection=false;panel.canCreateDirectories=true
        panel.message=L("选择接收远端文件的本地文件夹");panel.prompt=L("接收文件")
        let selected:(NSApplication.ModalResponse)->Void={ [weak self,weak source] response in
            guard response == .OK,let self,let source,let directory=panel.url else { return }
            self.receive(entries:entries,source:source,selection:selection,token:token,to:directory)
        }
        if let window { panel.beginSheetModal(for:window,completionHandler:selected) } else { panel.begin(completionHandler:selected) }
    }
    func receiveAll(to directory:URL) {
        guard available,let source=session,let selection else { return }
        receive(entries:entries,source:source,selection:selection,token:lifetime,to:directory)
    }
    private func receive(entries:[Entry],source:RdSession,selection:UInt64,token:UUID,to directory:URL) {
        var remaining=entries.count,failed=0
        let batch=UUID()
        for (index,entry) in entries.enumerated() {
            enqueue(source:source,selection:selection,index:UInt32(index),url:directory.appendingPathComponent(entry.name),token:token,batch:batch) { [weak self] error in
                if let error,(error as? CocoaError)?.code != .userCancelled { failed += 1 };remaining -= 1
                if remaining==0,failed>0 { self?.notice(String(format:L("%d 个远端文件未能接收"),failed)) }
            }
        }
    }
    func invalidate() {
        lifetime=UUID();let request=active;active=nil
        if let request,let source=request.session { cancel(source,request.operation) }
        request?.finish(CocoaError(.userCancelled));clearSelection(error:CocoaError(.userCancelled))
    }

    private func cancelBatch(source:RdSession,operation:UInt64) {
        guard let active, active.operation == operation, active.session === source else { return }
        // A newer selection can already be queued behind the old transfer.
        if session === source, selection == active.selection {
            if active.batch == nil { clipboardCancelled = true }
            var pending = [Request]()
            queue.removeAll { request in
                guard request.batch == active.batch else { return false }
                pending.append(request)
                return true
            }
            pending.forEach { $0.finish(CocoaError(.userCancelled)) }
        }
        cancel(source,operation)
    }

    private func cancelRequest(_ request:Request) {
        if active === request { if let source=request.session { cancel(source,request.operation) } }
        else { queue.removeAll { $0 === request };request.finish(CocoaError(.userCancelled)) }
    }
    private final class Cache {
        var failed = Set<UInt32>()
        private var directory:URL?
        private var lease:Int32 = -1
        func target(_ name:String,isDirectory:Bool) throws -> URL {
            if directory==nil {
                let url=FileManager.default.temporaryDirectory.appendingPathComponent("harbor-rdp-clipboard-"+UUID().uuidString)
                try FileManager.default.createDirectory(at:url,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                lease=url.appendingPathComponent(".lease").path.withCString { Darwin.open($0,O_RDWR|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW,0o600) }
                guard lease>=0,flock(lease,LOCK_EX|LOCK_NB)==0 else {
                    if lease>=0 { Darwin.close(lease);lease = -1 };try? FileManager.default.removeItem(at:url);throw CocoaError(.fileWriteUnknown)
                }
                do { try FileManager.default.createDirectory(at:url.appendingPathComponent("files"),withIntermediateDirectories:false,attributes:[.posixPermissions:0o700]) }
                catch { Darwin.close(lease);lease = -1;try? FileManager.default.removeItem(at:url);throw error }
                directory=url
                // A previous process can have exited before its delayed cleanup.
                DispatchQueue.global(qos:.utility).async {
                    let root=FileManager.default.temporaryDirectory,cutoff=Date(timeIntervalSinceNow:-86400)
                    guard let urls=try? FileManager.default.contentsOfDirectory(at:root,includingPropertiesForKeys:[.contentModificationDateKey,.isDirectoryKey,.isSymbolicLinkKey],options:.skipsHiddenFiles) else { return }
                    for candidate in urls where candidate.lastPathComponent.hasPrefix("harbor-rdp-clipboard-") {
                        let suffix=String(candidate.lastPathComponent.dropFirst("harbor-rdp-clipboard-".count))
                        guard UUID(uuidString:suffix) != nil,let values=try? candidate.resourceValues(forKeys:[.contentModificationDateKey,.isDirectoryKey,.isSymbolicLinkKey]),
                              values.isDirectory==true,values.isSymbolicLink != true,let modified=values.contentModificationDate,modified<cutoff else { continue }
                        let held=candidate.appendingPathComponent(".lease").path.withCString { Darwin.open($0,O_RDWR|O_CLOEXEC|O_NOFOLLOW) }
                        guard held>=0 else { continue };defer { Darwin.close(held) }
                        if flock(held,LOCK_EX|LOCK_NB)==0 { try? FileManager.default.removeItem(at:candidate) }
                    }
                }
            }
            return directory!.appendingPathComponent("files").appendingPathComponent(name,isDirectory:isDirectory)
        }
        deinit {
            // Finder can still be copying a realized URL after clipboard ownership
            // changes. Keep completed files for a day; the next realization also
            // collects expired cache roots left by an interrupted process.
            if let directory {
                try? FileManager.default.setAttributes([.modificationDate:Date()],ofItemAtPath:directory.path)
                if lease>=0 { Darwin.close(lease) }
                DispatchQueue.global(qos:.utility).asyncAfter(deadline:.now()+86400) { try? FileManager.default.removeItem(at:directory) }
            }
        }
    }
    private final class Provider:NSObject,NSPasteboardItemDataProvider {
        weak var owner:RdpRemoteFiles?,session:RdSession?
        let entry:Entry,index:UInt32,selection:UInt64,lifetime:UUID,cache:Cache
        private var providing=false
        init(owner:RdpRemoteFiles,entry:Entry,index:UInt32,selection:UInt64,lifetime:UUID,session:RdSession,cache:Cache) {
            self.owner=owner;self.entry=entry;self.index=index;self.selection=selection;self.lifetime=lifetime;self.session=session;self.cache=cache
        }
        func pasteboard(_ pasteboard:NSPasteboard?,item:NSPasteboardItem,provideDataForType type:NSPasteboard.PasteboardType) {
            guard !providing,type == .fileURL,let pasteboard,let owner,let session,owner.lifetime==lifetime,!owner.clipboardCancelled else { return }
            providing=true;defer { providing=false }
            let version=pasteboard.changeCount
            func reportFailure() {
                guard owner.lifetime == lifetime, owner.session === session, owner.selection == selection,
                      !owner.clipboardCancelled, pasteboard.changeCount == version,
                      cache.failed.insert(index).inserted else { return }
                owner.notice(String(format:L("%d 个远端文件未能接收"),cache.failed.count))
            }
            guard let url=try? cache.target(entry.name,isDirectory:entry.directory == true) else {
                reportFailure()
                return
            }
            var finished=false,error:Error?
            guard let request=owner.enqueue(source:session,selection:selection,index:index,url:url,token:lifetime,completion:{ error=$0;finished=true }) else {
                reportFailure()
                return
            }
            var cancelling=false
            // A pasteboard data-provider callback is synchronous. Service normal
            // AppKit events and the main queue while the Core worker streams to
            // disk; no network reads or file content copies run on this thread.
            while !finished {
                if !cancelling && (owner.lifetime != lifetime || pasteboard.changeCount != version) {
                    cancelling=true;owner.cancelRequest(request)
                }
                // A data request can be reentrant inside a main-queue callback.
                // Drain the session directly as well, so its DispatchSource
                // need not reenter an already executing main-queue drain.
                session.drain()
                if finished { break }
                if let event=NSApp.nextEvent(matching:.any,until:Date(timeIntervalSinceNow:0.02),inMode:.default,dequeue:true) { NSApp.sendEvent(event) }
            }
            guard !cancelling,!owner.clipboardCancelled,owner.lifetime==lifetime,
                  owner.selection==selection,owner.session === session,pasteboard.changeCount==version else { return }
            if let error {
                if (error as? CocoaError)?.code != .userCancelled { reportFailure() }
            } else if item.setString(url.absoluteString,forType:.fileURL) {
                cache.failed.remove(index)
            } else { reportFailure() }
        }
    }
}

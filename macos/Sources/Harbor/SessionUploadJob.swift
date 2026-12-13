import AppKit
import CHarbor
import HarborKit

/// A file drop owns an authenticated SFTP session until every accepted request
/// has drained. It uses the shared destination claims and atomic Core uploads.
final class SessionUploadJob:ConnDelegate {
    struct Target {
        let hostID:String?,quickTarget:String?,endpoint:String
        var storageID:String { hostID ?? endpoint }
    }
    struct Item {
        let url:URL
        var request:UInt32 = 0,claim:UUID?
        var done:UInt64 = 0,total:UInt64 = 0,path:String?,error:String?
        var finished = false,skipped = false
    }
    enum State { case connecting, uploading, done, failed, cancelled }
    private let connection:ConnCtl
    let target:Target
    let directory:String
    let conflict:hb_sftp_conflict
    private let claims = SftpResumeRegistry.shared.claims
    private var realpathRequest:UInt32 = 0
    private var resolvingHome = false
    private var timer:Timer?
    private(set) var state = State.connecting
    private(set) var items:[Item]
    private(set) var resolvedDirectory:String?
    private(set) var error:String?
    private var stopping = false
    private var pendingByName:[String:[Int]] = [:]
    private var disposed = false
    var onChange:(() -> Void)?
    var finished:Bool { [.done,.failed,.cancelled].contains(state) }
    var paths:[String] { items.compactMap { $0.finished && !$0.skipped && $0.error == nil ? $0.path : nil } }
    private func sum(_ values:[UInt64]) -> UInt64 {
        values.reduce(0) { sum,value in let next = sum.addingReportingOverflow(value); return next.overflow ? .max : next.partialValue }
    }
    var done:UInt64 { sum(items.map(\.done)) }
    var total:UInt64 { sum(items.map(\.total)) }
    init(target:Target,urls:[URL],directory:String?,window:NSWindow?,conflict:hb_sftp_conflict = HB_SFTP_RENAME) {
        self.target = target; self.directory = directory ?? "."; self.conflict = conflict
        items = urls.map { .init(url:$0) }
        connection = ConnCtl(mode:.sftp,hostId:target.hostID,quickTarget:target.quickTarget,window:window)
        connection.delegate = self
    }
    func start() {
        guard !items.isEmpty,!target.endpoint.isEmpty else { fail(L("原连接已变化，未上传文件")); return }
        timer = Timer.scheduledTimer(withTimeInterval:60,repeats:false) { [weak self] _ in
            guard let self,self.state == .connecting else { return }
            self.fail(L("传输目标连接未成功，未创建传输任务"))
        }
        connection.start(rows:24,cols:80); onChange?()
    }
    func cancel() {
        guard !finished else { return }; stopping = true
        for group in pendingByName.values {
            for index in group { items[index].finished = true; items[index].skipped = true }
        }
        pendingByName.removeAll()
        if let session = connection.sess {
            for item in items where item.request != 0 && !item.finished { hb_sftp_cancel(session.sess,item.request) }
            if realpathRequest != 0 { hb_sftp_cancel(session.sess,realpathRequest) }
        }
        if state == .connecting { complete(.cancelled) }
        onChange?()
    }
    /// Called when the owner closes. join waits for the native cancellation
    /// cleanup before releasing claims; no later callback can paste a path.
    func dispose() {
        guard !disposed else { return }; disposed = true; onChange = nil
        timer?.invalidate(); timer = nil
        connection.delegate = nil; connection.cancel(); connection.join()
        for item in items { if let claim = item.claim { claims.release(claim) } }
    }
    deinit { dispose() }
    private func fail(_ error:String) { self.error = error; complete(stopping ? .cancelled : .failed) }
    private func complete(_ state:State) {
        guard !finished else { return }; self.state = state
        timer?.invalidate(); timer = nil; onChange?()
        DispatchQueue.main.async { [self] in dispose() }
    }
    func conn(_ c:ConnCtl,stage:Int,line:String,mark:Character) {}
    func connSession(_ c:ConnCtl,_ session:Session) {
        session.onEvent = { [weak self,weak session] event in
            guard let self,let session,!self.disposed else { return }
            var event = event
            if self.connection.handleEvent(&event) { return }
            if event.type == HB_SESS_EV_SFTP,let result = event.sftp { self.receive(result.pointee,session:session) }
        }
    }
    func connConnected(_ c:ConnCtl) {
        guard c.verifiedEndpointIdentity == target.endpoint,let session = c.sess else { fail(L("原连接已变化，未上传文件")); return }
        resolvingHome = directory == "~" || directory.hasPrefix("~/")
        realpathRequest = hb_sftp_realpath(session.sess,resolvingHome ? "." : directory)
        if realpathRequest == 0 { fail(L("传输目标连接未成功，未创建传输任务")) }
    }
    private func receive(_ result:hb_sftp_result,session:Session) {
        guard !finished else { return }
        if result.req == realpathRequest,result.kind == HB_SFTP_R_DONE {
            realpathRequest = 0
            guard !stopping,result.status == HB_SFTP_OK,let path = result.path,
                  String(cString:path).hasPrefix("/") else { fail(result.message.str.isEmpty ? L("传输目标连接未成功，未创建传输任务") : result.message.str); return }
            if resolvingHome {
                resolvingHome = false
                guard let resolved = SftpKit.remotePath(directory,home:String(cString:path)) else { fail(L("无法解析远端文件目录")); return }
                realpathRequest = hb_sftp_realpath(session.sess,resolved)
                if realpathRequest == 0 { fail(L("无法解析远端文件目录")) }
                return
            }
            let directory = String(cString:path); resolvedDirectory = directory; state = .uploading; timer?.invalidate(); timer = nil
            var names:[String] = [],seen = Set<String>()
            for index in items.indices {
                let url = items[index].url,name = url.lastPathComponent
                guard seen.insert(url.path).inserted else {
                    items[index].finished = true; items[index].skipped = true; continue
                }
                if pendingByName[name] == nil { names.append(name) }
                else if conflict != HB_SFTP_RENAME {
                    items[index].error = L("目标正在被另一任务写入"); items[index].finished = true; continue
                }
                pendingByName[name,default:[]].append(index)
            }
            for name in names {
                pendingByName[name]?.reverse()
                submitNext(name,session:session)
            }
            checkCompletion(); onChange?(); return
        }
        guard let index = items.firstIndex(where:{ $0.request != 0 && $0.request == result.req }) else { return }
        items[index].done = result.done; items[index].total = result.total
        if result.kind == HB_SFTP_R_DONE {
            items[index].finished = true; items[index].skipped = result.skipped
            items[index].path = result.path.map { String(cString:$0) }
            if result.status != HB_SFTP_OK { items[index].error = result.message.str.isEmpty ? L("文件传输失败") : result.message.str }
            if let claim = items[index].claim { claims.release(claim); items[index].claim = nil }
            submitNext(items[index].url.lastPathComponent,session:session)
        }
        checkCompletion(); onChange?()
    }
    // Wait for the previous file to be published before Core resolves the next rename.
    private func submitNext(_ name:String,session:Session) {
        guard !stopping,let directory = resolvedDirectory else { return }
        while let index = pendingByName[name]?.popLast() {
            let path = SftpKit.pathJoin(directory,items[index].url.lastPathComponent),owner = UUID()
            let key = TransferClaims.Key(source:.init(storage:.local,path:items[index].url.path),destination:.init(storage:.remote(target.storageID),path:path))
            if claims.reserve(key,owner:owner) != nil {
                items[index].error = L("目标正在被另一任务写入"); items[index].finished = true; continue
            }
            items[index].claim = owner
            items[index].request = hb_sftp_upload(session.sess,items[index].url.path,path,conflict)
            if items[index].request != 0 { return }
            claims.release(owner); items[index].claim = nil; items[index].finished = true
            items[index].error = L("无法启动文件传输")
        }
    }
    private func checkCompletion() {
        guard items.allSatisfy(\.finished) else { return }
        error = items.compactMap(\.error).first
        complete(stopping ? .cancelled : error == nil ? .done : .failed)
    }
    func connFailed(_ c:ConnCtl,code:Int,title:String,details:String?) { fail(title) }
    func connDisconnected(_ c:ConnCtl) { fail(L("连接已断开")) }
    func connExited(_ c:ConnCtl,code:Int,reason:String) { fail(reason) }
    func connOSInfo(_ c:ConnCtl,id:String,pretty:String) {}
}

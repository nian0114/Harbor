import AppKit
import CHarbor
import Darwin

final class SnapshotConnection: ConnDelegate {
    private let conn: ConnCtl
    private let endpoint: String
    private var wait: CheckedContinuation<Session,Error>?
    init(host: String, endpoint: String, window: NSWindow) {
        conn = ConnCtl(mode:.sftp,hostId:host,quickTarget:nil,window:window)
        self.endpoint = endpoint
        conn.delegate = self
    }
    @MainActor func open() async throws -> Session {
        try await withCheckedThrowingContinuation { continuation in
            wait = continuation
            conn.start(rows:24,cols:80)
        }
    }
    deinit { conn.delegate = nil; conn.cancel(); conn.join() }
    private func failed() { wait?.resume(throwing:SnapshotFailure.disconnected); wait = nil }
    func conn(_ c:ConnCtl,stage:Int,line:String,mark:Character) {}
    func connSession(_ c:ConnCtl,_ s:Session) {
        s.onEvent = { [weak self,weak s] event in
            guard let self, let s else { return }
            var ev = event
            if self.conn.handleEvent(&ev) { return }
            if ev.type == HB_SESS_EV_SFTP, let r = ev.sftp { _ = SnapshotEndpoint.dispatch(s,r.pointee) }
        }
    }
    func connConnected(_ c:ConnCtl) {
        guard !endpoint.isEmpty, endpoint == c.verifiedEndpointIdentity, let s = c.sess else { failed(); return }
        wait?.resume(returning:s)
        wait = nil
    }
    func connFailed(_ c:ConnCtl,code:Int,title:String,details:String?) { failed() }
    func connDisconnected(_ c:ConnCtl) { failed() }
    func connExited(_ c:ConnCtl,code:Int,reason:String) { failed() }
    func connOSInfo(_ c:ConnCtl,id:String,pretty:String) {}
}

final class SnapshotEndpoint {
    private let session: Session?
    private let local = LocalFs()
    private let active: () -> Bool
    let root, identity: String
    private(set) var canonical = ""
    private static var pending = [ObjectIdentifier:[UInt32:(FsRes,hb_sftp_result?)->Void]]()
    private(set) var resumedBytes: UInt64 = 0
    private(set) var downloadResumedBytes: UInt64 = 0
    var useDelta = false
    var known = SnapshotTree()
    private(set) var deltaReadBytes = 0
    private(set) var deltaReusedBytes = 0
    private(set) var deltaSentBytes = 0
    private(set) var deltaChannelBytes = 0
    private var replies = [String]()

    init(root: String, host: String = "", session: Session? = nil, active: @escaping () -> Bool = { true }) throws {
        guard root.hasPrefix("/"), root != "/", root.dropFirst().components(separatedBy:"/").allSatisfy(SnapshotFilter.valid),
              (session == nil) == host.isEmpty else { throw SnapshotFailure.unsafePath }
        self.root = root
        identity = host + "\0" + root
        self.session = session
        self.active = active
    }

    static func dispatch(_ session: Session, _ result: hb_sftp_result) -> Bool {
        let key = ObjectIdentifier(session)
        guard let cb = pending[key]?[result.req] else { return false }
        if result.kind == HB_SFTP_R_CONTROL { cb(FsRes(),result); return true }
        if result.kind == HB_SFTP_R_DONE {
            pending[key]?[result.req] = nil
            if pending[key]?.isEmpty == true { pending[key] = nil }
            var value = RemoteFs.res(result,cwd:nil)
            if result.skipped { value.ok = false }
            cb(value,result)
        }
        return true
    }

    @MainActor private func request(_ remote: (OpaquePointer)->UInt32,
                                    _ fallback: (@escaping (FsRes)->Void)->Void = { $0(FsRes()) },
                                    receive: @escaping (hb_sftp_result)->Void = { _ in }) async throws -> FsRes {
        guard active() else { throw SnapshotFailure.disconnected }
        guard let session else { return await withCheckedContinuation { c in fallback { c.resume(returning:$0) } } }
        guard session.alive, let pointer = session.sess else { throw SnapshotFailure.disconnected }
        let req = remote(pointer), key = ObjectIdentifier(session)
        guard req != 0 else { throw SnapshotFailure.unavailable }
        return await withCheckedContinuation { c in
            let timer = Timer.scheduledTimer(withTimeInterval:0.5,repeats:true) { timer in
                if !session.alive || session.sess != pointer {
                    timer.invalidate()
                    Self.pending[key]?.removeValue(forKey:req)?(FsRes(),nil)
                }
            }
            Self.pending[key,default:[:]][req] = { result,native in
                if let native, native.kind == HB_SFTP_R_CONTROL {
                    if let line = native.message, self.replies.count < 98 { self.replies.append(String(cString:line)) }
                    return
                }
                timer.invalidate()
                if let native {
                    self.resumedBytes += native.resumed
                    receive(native)
                }
                c.resume(returning:result)
            }
        }
    }

    @MainActor private func exchange(_ object: [String:Any]) async throws -> [String]? {
        let data = try JSONSerialization.data(withJSONObject:object)
        guard data.count < 65536 else { return nil }
        let input = String(decoding:data,as:UTF8.self)+"\n"
        replies.removeAll()
        defer { replies.removeAll() }
        let result = try await request { hb_sftp_control($0,SnapshotDelta.command,input,30000) }
        deltaChannelBytes += SnapshotDelta.command.utf8.count + input.utf8.count
        deltaChannelBytes += replies.reduce(0) { $0 + $1.utf8.count + 1 }
        guard result.ok else { useDelta = false; return nil }
        return replies
    }

    @MainActor func stat(_ path: String) async throws -> FsEntry? {
        let r = try await request({ hb_sftp_stat($0,path) },{ local.stat(path,$0) })
        if r.status == Int32(HB_SFTP_ERR_NOENT.rawValue) { return nil }
        guard r.ok, let e = r.entries.first else { throw SnapshotFailure.unavailable }
        return e
    }

    @MainActor func checkParents(_ path: String) async throws {
        guard let base = try await stat(root), base.isDir, !base.isLink else { throw SnapshotFailure.unsafePath }
        if path.dropFirst(root.count+1).contains("/") == false { return }
        var dir = root
        for name in path.dropFirst(root.count+1).components(separatedBy:"/").dropLast() {
            dir += "/" + name
            guard let e = try await stat(dir), e.isDir, !e.isLink else { throw SnapshotFailure.unsafePath }
        }
    }

    @MainActor func read(_ path: String, store: SnapshotStore, size: UInt64? = nil, basis: String? = nil) async throws -> Data {
        if session == nil {
            return try await Task.detached {
                let fd = open(path,O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
                guard fd >= 0 else { throw SnapshotFailure.changed }
                let file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
                var st = Darwin.stat()
                guard fstat(fd,&st) == 0, st.st_mode & S_IFMT == S_IFREG else { throw SnapshotFailure.unsafePath }
                return try file.readToEnd() ?? Data()
            }.value
        }
        if let size, size <= 256*1024 {
            var bytes = Data()
            let r = try await request({ hb_sftp_read($0,path,UInt32(max(1,size))) },receive:{ result in
                if let buffer = result.data { bytes = Data(bytes:buffer,count:result.data_len) }
            })
            guard r.ok, bytes.count == size else { throw SnapshotFailure.changed }
            return bytes
        }
        if useDelta, let basis, let size, size <= SnapshotDelta.maximum {
            let base = try await Task.detached { try store.read(basis) }.value
            if base.count == size {
                let query = await Task.detached { SnapshotDelta.query(path,base:base) }.value
                if let lines = try await exchange(query), lines != ["full"] {
                    let (bytes,count) = try await Task.detached { try SnapshotDelta.decode(lines,base:base) }.value
                    deltaReadBytes += count
                    deltaReusedBytes += bytes.count-count
                    return bytes
                }
            }
        }
        let token = store.transferID(identity,path,"download-\(size ?? 0)")
        let temp = store.root.appendingPathComponent("stage-"+token)
        let saved = store.root.appendingPathComponent("download-"+token)
        // Core derives its private partial path from the two exact transfer paths.
        let id = SnapshotStore.hash(Data([token,path,temp.path,"D"].joined(separator:"\0").utf8))
        let partial = store.root.appendingPathComponent(".harbor-resume-"+id)
        let files = FileManager.default
        defer {
            try? files.removeItem(at:temp)
            try? files.removeItem(at:partial)
        }
        if files.fileExists(atPath:saved.path) {
            try await Task.detached {
                let prefix = try store.openFile(saved)
                guard FileManager.default.createFile(atPath:partial.path,contents:prefix,attributes:[.posixPermissions:0o600])
                else { throw SnapshotFailure.unavailable }
            }.value
        }
        for attempt in 0...1 {
            let result = try await request({ hb_sftp_download_resumable($0,path,temp.path,HB_SFTP_SKIP,token) },
                receive:{ self.downloadResumedBytes += $0.resumed; store.recordDownloadResume($0.resumed) })
            if result.ok {
                let bytes = try await Task.detached { try Data(contentsOf:temp) }.value
                guard size == nil || UInt64(bytes.count) == size else { throw SnapshotFailure.changed }
                try? files.removeItem(at:saved)
                return bytes
            }
            if attempt == 0 && result.status == Int32(HB_SFTP_ERR_RESUME_MISMATCH.rawValue) {
                try? files.removeItem(at:saved)
                try files.removeItem(at:partial)
                continue
            }
            if files.fileExists(atPath:partial.path) {
                try await Task.detached {
                    let prefix = try Data(contentsOf:partial)
                    if !prefix.isEmpty { try store.seal(prefix,to:saved) }
                }.value
            }
            throw SnapshotFailure.unavailable
        }
        throw SnapshotFailure.changed
    }

    @MainActor func rules(store: SnapshotStore) async throws -> [String] {
        // Resolve user-supplied root aliases once, never traverse links inside the project.
        let info = try await request({ hb_sftp_realpath($0,root) },{ local.realpath(root,$0) })
        guard info.ok, let resolved = info.path, resolved != "/",
              session != nil || (!store.root.resolvingSymlinksInPath().path.hasPrefix(resolved+"/")
                                  && store.root.resolvingSymlinksInPath().path != resolved),
              let dir = try await stat(root), dir.isDir, !dir.isLink else { throw SnapshotFailure.unsafePath }
        guard canonical.isEmpty || canonical == resolved else { throw SnapshotFailure.changed }
        canonical = resolved
        let path = root+"/.harborignore"
        guard let e = try await stat(path) else { return [] }
        guard !e.isLink, !e.isDir, e.size < 65536,
              let text = String(data:try await read(path,store:store,size:e.size),encoding:.utf8) else { throw SnapshotFailure.unsafePath }
        return text.components(separatedBy:.newlines).map { $0.trimmingCharacters(in:CharacterSet.whitespaces.union(CharacterSet(charactersIn:"/"))) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    @MainActor func scan(store: SnapshotStore, filter: SnapshotFilter) async throws -> SnapshotTree {
        var tree = SnapshotTree(), queue = [""]
        while let rel = queue.popLast() {
            try Task.checkCancellation()
            let dir = root + (rel.isEmpty ? "" : "/"+rel)
            try await checkParents(dir+"/child")
            let listing = try await request({ hb_sftp_list($0,dir) },{ local.list(dir,strict:true,$0) })
            guard listing.ok else { throw SnapshotFailure.unavailable }
            var seen = Set<String>()
            for item in listing.entries {
                let name = item.name, path = rel.isEmpty ? name : rel+"/"+name
                guard SnapshotFilter.valid(name), seen.insert(name.lowercased()).inserted else { throw SnapshotFailure.unsafePath }
                if filter.excludes(path) { continue }
                guard !item.isLink else { throw SnapshotFailure.unsafePath }
                let mode = item.mode & 0o777
                if item.isDir {
                    tree[path] = .init(digest:nil,mode:mode)
                    queue.append(path)
                } else {
                    guard item.mode & 0o170000 == 0o100000 else { throw SnapshotFailure.unsafePath }
                    let bytes = try await read(root+"/"+path,store:store,size:item.size,basis:known[path]?.digest)
                    guard bytes.count == item.size else { throw SnapshotFailure.changed }
                    let key = try await Task.detached { try store.save(bytes) }.value
                    tree[path] = .init(digest:key,mode:mode)
                    known[path] = tree[path]
                }
            }
        }
        return tree
    }

    @MainActor func write(_ relative: String, old: SnapshotEntry?, new: SnapshotEntry?, store: SnapshotStore) async throws {
        guard relative.components(separatedBy:"/").allSatisfy(SnapshotFilter.valid) else { throw SnapshotFailure.unsafePath }
        let path = root+"/"+relative
        try await checkParents(path)
        func verify() async throws {
            let current = try await stat(path)
            guard current?.isLink != true, current?.isDir == old?.directory,
                  current.map({ $0.mode & 0o777 }) == old?.mode else { throw SnapshotFailure.changed }
            if let digest = old?.digest {
                let bytes = try await read(path,store:store,size:current?.size,basis:digest)
                guard SnapshotStore.hash(bytes) == digest else { throw SnapshotFailure.changed }
            }
        }
        try await verify()
        guard let new else {
            guard try await request({ hb_sftp_remove($0,path,false) },{ local.remove(path,recursive:false,$0) }).ok else { throw SnapshotFailure.changed }
            return
        }
        if let old, old.directory != new.directory { throw SnapshotFailure.conflict }
        if let key = new.digest {
            let token = store.transferID(identity,path,key)
            let temp = (path as NSString).deletingLastPathComponent+"/.harbor-"+(session == nil ? UUID().uuidString : token)
            let data = try await Task.detached { try store.read(key) }.value
            if session == nil { try await Task.detached { try data.write(to:URL(fileURLWithPath:temp),options:.withoutOverwriting) }.value }
            else {
                var staged = try await stat(temp)
                if staged == nil, useDelta, let digest = old?.digest, data.count <= SnapshotDelta.maximum,
                   data.count > 256*1024 {
                    let patch = try await Task.detached {
                        try SnapshotDelta.patch(path,temp:temp,base:store.read(digest),next:data)
                    }.value
                    if let patch {
                        if let lines = try await exchange(patch) {
                            guard lines == [key] else { throw SnapshotFailure.damaged }
                            deltaSentBytes += Data(base64Encoded:patch["patch"] as? String ?? "")?.count ?? 0
                        }
                        staged = try await stat(temp)
                    }
                }
                if let staged {
                    guard !staged.isLink, !staged.isDir, staged.size == data.count,
                          staged.mode & 0o170000 == 0o100000 else { throw SnapshotFailure.changed }
                } else {
                    let source = store.root.appendingPathComponent("stage-"+token)
                    defer { try? FileManager.default.removeItem(at:source) }
                    try await Task.detached { try data.write(to:source,options:.withoutOverwriting) }.value
                    let upload = try await request({ hb_sftp_upload_resumable($0,source.path,temp,HB_SFTP_SKIP,token) },
                        receive:{ store.recordUploadResume($0.resumed) })
                    if upload.status == Int32(HB_SFTP_ERR_RESUME_MISMATCH.rawValue) { throw SnapshotFailure.resumeMismatch }
                    guard upload.ok else { throw SnapshotFailure.unavailable }
                }
            }
            do {
                guard try await read(temp,store:store,size:UInt64(data.count),basis:key) == data,
                      try await request({ hb_sftp_chmod($0,temp,new.mode) },{ local.chmod(temp,mode:new.mode,$0) }).ok else { throw SnapshotFailure.damaged }
                try await verify()
                guard try await request({ hb_sftp_rename($0,temp,path,old != nil) },{ local.rename(temp,path,overwrite:old != nil,$0) }).ok else { throw SnapshotFailure.changed }
                known[relative] = new
            } catch {
                _ = try? await request({ hb_sftp_remove($0,temp,false) },{ local.remove(temp,recursive:false,$0) })
                throw error
            }
        } else {
            if old == nil {
                guard try await request({ hb_sftp_mkdir($0,path,0o700) },{ local.mkdir(path,mode:0o700,$0) }).ok else { throw SnapshotFailure.unavailable }
            }
            guard try await request({ hb_sftp_chmod($0,path,new.mode) },{ local.chmod(path,mode:new.mode,$0) }).ok else { throw SnapshotFailure.unavailable }
        }
    }
}

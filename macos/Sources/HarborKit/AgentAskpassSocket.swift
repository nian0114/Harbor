import Foundation
import Darwin

/// Private, bounded, same-user RPC between OpenSSH's askpass child and Harbor.
/// Carries one request/reply per connection; never logs prompts or responses.
public final class AgentAskpassSocket {
    public typealias Reply = (String?) -> Void
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label:"harbor.agent.askpass")
    private let slots = DispatchSemaphore(value:4)
    private let stateLock = NSLock()
    private var pending: [UUID:() -> Void] = [:]
    public init() {}
    private static func address(_ path: String) throws -> sockaddr_un {
        var result = sockaddr_un(); result.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue:result.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of:&result.sun_path) { $0.copyBytes(from:bytes) }
        return result
    }
    private static func connect(_ path: String) throws -> Int32 {
        var addr = try address(path)
        let fd = socket(AF_UNIX,SOCK_STREAM,0)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO) }
        fcntl(fd,F_SETFL,fcntl(fd,F_GETFL)|O_NONBLOCK)
        let result = withUnsafePointer(to:&addr) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
            Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size))
        } }
        if result != 0 {
            guard errno == EINPROGRESS else { let error = errno; close(fd); throw POSIXError(POSIXErrorCode(rawValue:error) ?? .EIO) }
            var poller = pollfd(fd:fd,events:Int16(POLLOUT),revents:0), error: Int32 = 0
            var size = socklen_t(MemoryLayout<Int32>.size)
            guard poll(&poller,1,2000) > 0,getsockopt(fd,SOL_SOCKET,SO_ERROR,&error,&size) == 0,error == 0 else {
                close(fd); throw POSIXError(.ECONNREFUSED)
            }
        }
        return fd
    }
    public static func reachable(_ path: String) -> Bool {
        guard let fd = try? connect(path) else { return false }; close(fd); return true
    }
    private static func transfer(_ fd: Int32, bytes: inout Data, writing: Bool, timeout: TimeInterval = 65) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        var count = 0, noSignal: Int32 = 1
        setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&noSignal,socklen_t(MemoryLayout<Int32>.size))
        return bytes.withUnsafeMutableBytes { buffer in
            while count < buffer.count {
                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0 else { return false }
                var poller = pollfd(fd:fd,events:Int16(writing ? POLLOUT : POLLIN),revents:0)
                let ready = poll(&poller,1,Int32(min(1000,remaining*1000)))
                if ready < 0 && errno == EINTR { continue }
                if ready == 0 { continue }
                guard ready > 0 else { return false }
                let n = writing ? Darwin.write(fd,buffer.baseAddress!.advanced(by:count),buffer.count-count)
                    : Darwin.read(fd,buffer.baseAddress!.advanced(by:count),buffer.count-count)
                if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard n > 0 else { return false }; count += n
            }
            return true
        }
    }
    private static func receive(_ fd: Int32) -> [String:String]? {
        var header = Data(count:4)
        guard transfer(fd,bytes:&header,writing:false) else { return nil }
        let length = header.reduce(0) { ($0 << 8) | Int($1) }
        guard length > 0,length <= 65536 else { return nil }
        var payload = Data(count:length)
        defer { payload.resetBytes(in:0..<payload.count) }
        guard transfer(fd,bytes:&payload,writing:false) else { return nil }
        return (try? JSONSerialization.jsonObject(with:payload)) as? [String:String]
    }
    private static func send(_ value: [String:String], to fd: Int32) -> Bool {
        guard var payload = try? JSONSerialization.data(withJSONObject:value),payload.count <= 65536 else { return false }
        defer { payload.resetBytes(in:0..<payload.count) }
        let size = UInt32(payload.count)
        var header = Data([UInt8(size >> 24),UInt8((size >> 16)&255),UInt8((size >> 8)&255),UInt8(size&255)])
        return transfer(fd,bytes:&header,writing:true) && transfer(fd,bytes:&payload,writing:true)
    }
    public static func request(path: String, token: String, prompt: String) -> String? {
        guard let fd = try? connect(path) else { return nil }; defer { close(fd) }
        guard send(["token":token,"prompt":String(prompt.prefix(8192))],to:fd) else { return nil }
        return receive(fd)?["value"]
    }
    public func start(path: String, verifyPeer: @escaping (pid_t,String) -> Bool = { _,_ in true },
                      handler: @escaping (String,String,@escaping Reply) -> Void) throws {
        stateLock.lock(); defer { stateLock.unlock() }
        guard source == nil else { throw POSIXError(.EALREADY) }
        var addr = try Self.address(path)
        let fd = socket(AF_UNIX,SOCK_STREAM,0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        let result = withUnsafePointer(to:&addr) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) {
            Darwin.bind(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size))
        } }
        guard result == 0,chmod(path,0o600) == 0,listen(fd,4) == 0 else {
            let error = errno; close(fd); throw POSIXError(POSIXErrorCode(rawValue:error) ?? .EIO)
        }
        fcntl(fd,F_SETFL,fcntl(fd,F_GETFL)|O_NONBLOCK); fcntl(fd,F_SETFD,FD_CLOEXEC)
        let source = DispatchSource.makeReadSource(fileDescriptor:fd,queue:queue)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            guard let self else { return }
            while true {
                let client = accept(fd,nil,nil)
                guard client >= 0 else { break }
                var uid: uid_t = 0, gid: gid_t = 0
                var pid: pid_t = 0, size = socklen_t(MemoryLayout<pid_t>.size)
                guard getpeereid(client,&uid,&gid) == 0,uid == geteuid(),
                      getsockopt(client,SOL_LOCAL,LOCAL_PEERPID,&pid,&size) == 0,pid > 0,
                      self.slots.wait(timeout:.now()) == .success else {
                    close(client); continue
                }
                fcntl(client,F_SETFL,fcntl(client,F_GETFL)|O_NONBLOCK); fcntl(client,F_SETFD,FD_CLOEXEC)
                DispatchQueue.global(qos:.userInitiated).async {
                    defer { close(client); self.slots.signal() }
                    guard let request = Self.receive(client),let token = request["token"],let prompt = request["prompt"] else { return }
                    guard verifyPeer(pid,token) else { _ = Self.send([:],to:client); return }
                    let ready = DispatchSemaphore(value:0)
                    let lock = NSLock(); var value: String?, completed = false
                    let complete: Reply = { reply in
                        lock.lock(); defer { lock.unlock() }
                        guard !completed else { return }; completed = true; value = reply; ready.signal()
                    }
                    let requestID = UUID()
                    self.stateLock.lock()
                    guard self.source != nil else { self.stateLock.unlock(); return }
                    self.pending[requestID] = { complete(nil) }; self.stateLock.unlock()
                    defer { self.stateLock.lock(); self.pending.removeValue(forKey:requestID); self.stateLock.unlock() }
                    handler(token,prompt,complete)
                    if ready.wait(timeout:.now()+60) != .success { return }
                    lock.lock(); let reply = value.map { ["value":$0] } ?? [:]; lock.unlock()
                    _ = Self.send(reply,to:client)
                }
            }
        }
        self.source = source; source.resume()
    }
    public func stop() {
        stateLock.lock(); let old = source, cancel = Array(pending.values)
        source = nil; pending = [:]; stateLock.unlock()
        cancel.forEach { $0() }
        old?.cancel()
    }
    deinit { stop() }
}

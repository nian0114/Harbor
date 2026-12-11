import Foundation
import Darwin

/// One bounded JSON frame per connection, private Unix socket, same UID.
/// Only the board protocol handler interprets the payload or its capability.
public final class BoardSocket {
    public static let maximumBytes = 2*1024*1024
    private let queue = DispatchQueue(label:"harbor.board.socket"),lock = NSLock(),slots = DispatchSemaphore(value:8)
    private var source:DispatchSourceRead?,generation:UUID?,path:String?,inode:ino_t?
    public init() {}
    private static func address(_ path:String) throws -> sockaddr_un {
        var address = sockaddr_un(); address.sun_family = sa_family_t(AF_UNIX); address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8)+[0]
        guard bytes.count <= MemoryLayout.size(ofValue:address.sun_path) else { throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of:&address.sun_path) { $0.copyBytes(from:bytes) }; return address
    }
    private static func configure(_ fd:Int32) throws {
        guard fcntl(fd,F_SETFL,fcntl(fd,F_GETFL)|O_NONBLOCK) == 0,fcntl(fd,F_SETFD,FD_CLOEXEC) == 0 else { throw POSIXError(.EIO) }
        var one:Int32 = 1
        guard setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&one,socklen_t(MemoryLayout<Int32>.size)) == 0 else { throw POSIXError(.EIO) }
    }
    private static func transfer(_ fd:Int32,_ bytes:inout Data,write:Bool) throws {
        let deadline = ProcessInfo.processInfo.systemUptime+5
        try bytes.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let remaining = deadline-ProcessInfo.processInfo.systemUptime
                guard remaining > 0 else { throw POSIXError(.ETIMEDOUT) }
                var poller = pollfd(fd:fd,events:Int16(write ? POLLOUT : POLLIN),revents:0)
                let ready = poll(&poller,1,Int32(max(1,min(1000,remaining*1000))))
                if ready < 0,errno == EINTR { continue }
                guard ready >= 0 else { throw POSIXError(.EIO) }; if ready == 0 { continue }
                let pointer = buffer.baseAddress!.advanced(by:offset),count = buffer.count-offset
                let n = write ? Darwin.write(fd,pointer,count) : Darwin.read(fd,pointer,count)
                if n < 0,errno == EINTR || errno == EAGAIN { continue }
                guard n > 0 else { throw POSIXError(.EPIPE) }; offset += n
            }
        }
    }
    private static func receive(_ fd:Int32) throws -> Data {
        var header = Data(count:4); try transfer(fd,&header,write:false)
        let length = header.reduce(0) { ($0 << 8)|Int($1) }
        guard length > 0,length <= maximumBytes else { throw CollaborationError.invalidMessage }
        var body = Data(count:length); try transfer(fd,&body,write:false); return body
    }
    private static func send(_ bytes:Data,to fd:Int32) throws {
        guard !bytes.isEmpty,bytes.count <= maximumBytes else { throw CollaborationError.invalidMessage }
        let length = UInt32(bytes.count)
        var header = Data([UInt8(length>>24),UInt8((length>>16)&255),UInt8((length>>8)&255),UInt8(length&255)]),body = bytes
        try transfer(fd,&header,write:true); try transfer(fd,&body,write:true)
    }
    public static func request(path:String,payload:Data) throws -> Data {
        var address = try address(path)
        let fd = socket(AF_UNIX,SOCK_STREAM,0); guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }; try configure(fd)
        let result = withUnsafePointer(to:&address) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        if result != 0 {
            guard errno == EINPROGRESS else { throw POSIXError(.ECONNREFUSED) }
            var poller = pollfd(fd:fd,events:Int16(POLLOUT),revents:0),error:Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            guard poll(&poller,1,2000) > 0,getsockopt(fd,SOL_SOCKET,SO_ERROR,&error,&length) == 0,error == 0 else { throw POSIXError(.ECONNREFUSED) }
        }
        try send(payload,to:fd); return try receive(fd)
    }
    public func start(path:String,handler:@escaping (pid_t,Data)->Data) throws {
        lock.lock(); defer { lock.unlock() }
        guard source == nil else { throw POSIXError(.EALREADY) }
        var parent = stat()
        guard lstat((path as NSString).deletingLastPathComponent,&parent) == 0,parent.st_mode & S_IFMT == S_IFDIR,parent.st_uid == geteuid(),parent.st_mode & 0o077 == 0 else { throw CollaborationError.storage }
        var address = try Self.address(path)
        let fd = socket(AF_UNIX,SOCK_STREAM,0); guard fd >= 0 else { throw POSIXError(.EIO) }
        let bound = withUnsafePointer(to:&address) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.bind(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size)) } } == 0
        guard bound else { close(fd); throw POSIXError(.EADDRINUSE) }
        guard chmod(path,0o600) == 0,listen(fd,8) == 0 else { close(fd); unlink(path); throw POSIXError(.EIO) }
        do { try Self.configure(fd) } catch { close(fd); unlink(path); throw error }
        var info = stat()
        guard lstat(path,&info) == 0 else { close(fd); unlink(path); throw POSIXError(.EIO) }
        let generation = UUID(),source = DispatchSource.makeReadSource(fileDescriptor:fd,queue:queue)
        source.setCancelHandler { close(fd) }
        source.setEventHandler { [weak self] in
            guard let self,self.active(generation) else { return }
            while true {
                let client = accept(fd,nil,nil); guard client >= 0 else { break }
                var uid:uid_t = 0,gid:gid_t = 0,pid:pid_t = 0,size = socklen_t(MemoryLayout<pid_t>.size)
                guard getpeereid(client,&uid,&gid) == 0,uid == geteuid(),getsockopt(client,SOL_LOCAL,LOCAL_PEERPID,&pid,&size) == 0,pid > 0,
                      self.slots.wait(timeout:.now()) == .success else { close(client); continue }
                do { try Self.configure(client) } catch { close(client); self.slots.signal(); continue }
                DispatchQueue.global(qos:.userInitiated).async {
                    defer { close(client); self.slots.signal() }
                    guard let payload = try? Self.receive(client),self.active(generation) else { return }
                    let reply = handler(pid,payload); try? Self.send(reply,to:client)
                }
            }
        }
        self.path=path; inode=info.st_ino; self.generation=generation; self.source=source; source.resume()
    }
    private func active(_ value:UUID) -> Bool { lock.lock(); defer { lock.unlock() }; return generation == value }
    public func stop() {
        lock.lock(); let old = source,oldPath = path,oldInode = inode
        source=nil; generation=nil; path=nil; inode=nil; lock.unlock()
        old?.cancel()
        if let oldPath,let oldInode {
            var info = stat()
            if lstat(oldPath,&info) == 0,info.st_mode & S_IFMT == S_IFSOCK,info.st_uid == geteuid(),info.st_ino == oldInode { unlink(oldPath) }
        }
    }
    deinit { stop() }
}

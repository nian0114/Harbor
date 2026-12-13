import Foundation
import Darwin

/// Bounded loopback-only HTTP fixture. It never forwards requests or obtains
/// production credentials; callers supply synthetic responses and assertions.
public final class LoopbackHTTPServer:@unchecked Sendable {
    public struct Request { public let method:String,path:String,headers:[String:String],body:Data }
    public struct Response {
        public var status:Int,headers:[String:String],body:Data,delay:TimeInterval,omitLength:Bool
        public init(status:Int=200,headers:[String:String]=[:],body:Data=Data(),delay:TimeInterval=0,omitLength:Bool=false) {
            self.status=status;self.headers=headers;self.body=body;self.delay=delay;self.omitLength=omitLength
        }
        public init(status:Int=200,json:String,headers:[String:String]=[:],delay:TimeInterval=0) {
            self.init(status:status,headers:headers.merging(["Content-Type":"application/json"]) { old,_ in old },body:Data(json.utf8),delay:delay)
        }
    }
    public let port:Int
    public var baseURL:String { "http://127.0.0.1:\(port)" }
    private let socket:Int32,lock=NSLock(),group=DispatchGroup()
    private var stopped=false,seen:[Request]=[]
    private let respond:(Request)->Response
    public var requests:[Request] { lock.lock();defer { lock.unlock() };return seen }
    public init(_ respond:@escaping (Request)->Response) throws {
        self.respond=respond;let descriptor=Darwin.socket(AF_INET,SOCK_STREAM,0);socket=descriptor
        guard descriptor>=0 else { throw POSIXError(.ENOSYS) }
        var address=sockaddr_in();address.sin_len=UInt8(MemoryLayout<sockaddr_in>.size);address.sin_family=sa_family_t(AF_INET)
        address.sin_addr.s_addr=inet_addr("127.0.0.1");address.sin_port=0
        let bound=withUnsafePointer(to:&address) { pointer in pointer.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.bind(descriptor,$0,socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard bound==0,listen(descriptor,8)==0 else { Darwin.close(descriptor);throw POSIXError(.EADDRNOTAVAIL) }
        var size=socklen_t(MemoryLayout<sockaddr_in>.size)
        let named=withUnsafeMutablePointer(to:&address) { pointer in pointer.withMemoryRebound(to:sockaddr.self,capacity:1) { getsockname(descriptor,$0,&size) } }
        guard named==0 else { Darwin.close(descriptor);throw POSIXError(.EIO) };port=Int(UInt16(bigEndian:address.sin_port))
        let fd=socket;group.enter()
        DispatchQueue.global(qos:.utility).async { [weak self,group] in
            defer { group.leave() }
            while true {
                let client=accept(fd,nil,nil);if client<0 { return }
                guard let self else { Darwin.close(client);return }
                self.lock.lock();let stop=self.stopped;self.lock.unlock();if stop { Darwin.close(client);return }
                self.handle(client);Darwin.close(client)
            }
        }
    }
    private func handle(_ client:Int32) {
        var yes:Int32=1,timeout=timeval(tv_sec:2,tv_usec:0)
        setsockopt(client,SOL_SOCKET,SO_NOSIGPIPE,&yes,socklen_t(MemoryLayout<Int32>.size))
        setsockopt(client,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size))
        var bytes=Data(),buffer=[UInt8](repeating:0,count:4096)
        while bytes.count<32768 && bytes.range(of:Data("\r\n\r\n".utf8))==nil {
            let count=recv(client,&buffer,buffer.count,0);guard count>0 else { return };bytes.append(contentsOf:buffer.prefix(count))
        }
        guard let boundary=bytes.range(of:Data("\r\n\r\n".utf8)),
              let text=String(data:bytes[..<boundary.lowerBound],encoding:.utf8),
              let line=text.components(separatedBy:"\r\n").first else { return }
        let first=line.split(separator:" ");guard first.count==3 else { return };var headers:[String:String]=[:]
        for line in text.components(separatedBy:"\r\n").dropFirst() {
            guard let colon=line.firstIndex(of:":") else { continue }
            headers[String(line[..<colon]).lowercased()]=line[line.index(after:colon)...].trimmingCharacters(in:.whitespaces)
        }
        // Do not close a socket with unread POST data. A reset can mask the
        // fixture's response status, especially for CLI requests with tools.
        var body=Data()
        if let length=headers["content-length"] {
            guard let total=Int(length), (0...4*1024*1024).contains(total) else { return }
            body.append(bytes[boundary.upperBound...].prefix(total))
            var remaining=total-body.count
            while remaining>0 {
                let n=recv(client,&buffer,min(remaining,buffer.count),0)
                guard n>0 else { return }
                body.append(contentsOf:buffer.prefix(n))
                remaining-=n
            }
        }
        let request=Request(method:String(first[0]),path:String(first[1]),headers:headers,body:body)
        lock.lock();seen.append(request);lock.unlock();let response=respond(request)
        if response.delay>0 { Thread.sleep(forTimeInterval:min(2,response.delay)) }
        var lines=["HTTP/1.1 \(response.status) Fixture","Connection: close"]
        if !response.omitLength && response.headers.keys.allSatisfy({ $0.lowercased() != "content-length" }) { lines.append("Content-Length: \(response.body.count)") }
        lines += response.headers.map { "\($0.key): \($0.value)" }
        let output=Data((lines.joined(separator:"\r\n")+"\r\n\r\n").utf8)+response.body
        output.withUnsafeBytes { raw in
            guard let base=raw.baseAddress else { return };var sent=0
            while sent<raw.count { let n=Darwin.send(client,base.advanced(by:sent),min(4096,raw.count-sent),0);if n<=0 { return };sent += n }
        }
    }
    public func stop() {
        lock.lock();let wasStopped=stopped;stopped=true;lock.unlock();guard !wasStopped else { return }
        shutdown(socket,SHUT_RDWR);Darwin.close(socket);_ = group.wait(timeout:.now()+3)
    }
    deinit { stop() }
}

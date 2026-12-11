import AppKit
import CHarbor
import HarborKit

/// Explicit, one-document SFTP read using the normal trust/authentication flow.
/// Bind the path to the terminal's verified host-key chain before issuing it.
final class MarkdownRemoteReader: ConnDelegate {
    private let connection: ConnCtl
    private let endpoint, path: String
    private var request: UInt32 = 0
    private var completion: ((Result<String,Error>) -> Void)?
    private var timeout: Timer?
    init(ssh:SSHTab,path:String,completion:@escaping (Result<String,Error>) -> Void) {
        endpoint = ssh.conn.verifiedEndpointIdentity; self.path = path; self.completion = completion
        connection = ConnCtl(mode:.sftp,hostId:ssh.conn.hostId,quickTarget:ssh.conn.quickTarget,window:ssh.view.window)
        connection.delegate = self
    }
    func start() {
        guard !endpoint.isEmpty else { finish(.failure(MarkdownReadError.target)); return }
        timeout = Timer.scheduledTimer(withTimeInterval:60,repeats:false) { [weak self] _ in self?.finish(.failure(MarkdownReadError.failed)) }
        connection.start(rows:24,cols:80)
    }
    func cancel() { completion = nil; cleanup() }
    private func cleanup() {
        timeout?.invalidate(); timeout = nil
        connection.delegate = nil; connection.cancel(); connection.join()
    }
    private func finish(_ result:Result<String,Error>) {
        guard let completion else { return }; self.completion = nil
        // Do not dispose the native event queue from inside its callback.
        DispatchQueue.main.async { [self] in cleanup(); completion(result) }
    }
    func conn(_ c:ConnCtl,stage:Int,line:String,mark:Character) {}
    func connSession(_ c:ConnCtl,_ session:Session) {
        session.onEvent = { [weak self,weak session] event in
            guard let self,let session else { return }
            var event = event
            if self.connection.handleEvent(&event) { return }
            guard event.type == HB_SESS_EV_SFTP,let result = event.sftp,result.pointee.req == self.request,result.pointee.kind == HB_SFTP_R_DONE else { return }
            let value = result.pointee
            guard value.status == HB_SFTP_OK,value.data_len <= MarkdownDocument.maximumBytes else { self.finish(.failure(MarkdownReadError.failed)); return }
            let data = value.data.map { Data(bytes:$0,count:value.data_len) } ?? Data()
            guard let text = String(data:data,encoding:.utf8),MarkdownDocument(text) != nil else { self.finish(.failure(MarkdownReadError.encoding)); return }
            self.finish(.success(text))
            _ = session
        }
    }
    func connConnected(_ c:ConnCtl) {
        guard c.verifiedEndpointIdentity == endpoint,let session = c.sess else { finish(.failure(MarkdownReadError.target)); return }
        request = hb_sftp_read(session.sess,path,UInt32(MarkdownDocument.maximumBytes))
        if request == 0 { finish(.failure(MarkdownReadError.failed)) }
    }
    func connFailed(_ c:ConnCtl,code:Int,title:String,details:String?) { finish(.failure(MarkdownReadError.failed)) }
    func connDisconnected(_ c:ConnCtl) { finish(.failure(MarkdownReadError.failed)) }
    func connExited(_ c:ConnCtl,code:Int,reason:String) { finish(.failure(MarkdownReadError.failed)) }
    func connOSInfo(_ c:ConnCtl,id:String,pretty:String) {}
}

enum MarkdownReadError: Error { case failed, encoding, target, directory }
enum MarkdownFileReader {
    static func local(_ path:String,completion:@escaping (Result<String,Error>) -> Void) {
        DispatchQueue.global(qos:.userInitiated).async {
            let result:Result<String,Error> = Result {
                let fd = open(path,O_RDONLY|O_CLOEXEC|O_NONBLOCK)
                guard fd >= 0 else { throw MarkdownReadError.failed }; defer { close(fd) }
                var info = stat()
                guard fstat(fd,&info) == 0,info.st_mode & S_IFMT == S_IFREG,info.st_size <= MarkdownDocument.maximumBytes else { throw MarkdownReadError.failed }
                let data = try FileHandle(fileDescriptor:fd,closeOnDealloc:false).read(upToCount:MarkdownDocument.maximumBytes+1) ?? Data()
                guard data.count <= MarkdownDocument.maximumBytes,let text = String(data:data,encoding:.utf8),MarkdownDocument(text) != nil else { throw MarkdownReadError.encoding }
                return text
            }
            DispatchQueue.main.async { completion(result) }
        }
    }
}

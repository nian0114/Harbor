import Foundation
import CHarbor
import HarborKit
import Security
import CoreFoundation

/// One transfer owns both authenticated control channels until they have drained.
/// Registry delivery precedes pane callbacks, so a reset cannot lose cleanup events.
final class SftpDirectTransfer {
    struct Endpoint {
        let session: Session
        let host: String
    }
    struct Receipt: Equatable {
        let path: String
        let bytes: UInt64
        let files: UInt64
        let skipped: Bool
    }
    enum Outcome { case success(Receipt), unavailable(String), failure(String), cancelled }
    enum Phase { case nativeConnecting, native, connecting, direct }
    typealias Submit = (Session, String, String) -> UInt32
    private struct Key: Hashable { let session: ObjectIdentifier; let request: UInt32 }
    private final class Control {
        let endpoint: Endpoint
        let sender: Bool
        let listener: Bool
        var request: UInt32 = 0
        var ended = false
        var verifying = false
        var receipt: Receipt?
        var safeToFallback = false
        init(_ endpoint: Endpoint, sender: Bool, listener: Bool) {
            self.endpoint=endpoint; self.sender=sender; self.listener=listener
        }
    }
    private static var live: [UUID:SftpDirectTransfer] = [:]
    private static var routes: [Key:UUID] = [:]
    let id = UUID()
    let source, target: Endpoint
    let sourcePath, destination: String
    let policy: Int32
    private let peer: SftpNative.Peer?
    private let directory: Bool
    private var native: Bool { attempt == -1 }
    var onPhase: ((Phase) -> Void)?
    var onProgress: ((UInt64, UInt64, UInt64) -> Void)?
    var onCompletion: ((Outcome) -> Void)?
    private let submit: Submit
    private let abort: (Session, UInt32) -> Void
    private let isAlive: (Session) -> Bool
    private var controls: [Control] = []
    private var timer: Timer?
    private var token = ""
    private var attempt = 0
    private var stopping = false
    private var cancelled = false
    private var terminal = false
    private var began = false
    private var committing = false
    private var fatal = false
    private var reason: String?
    private var attemptBegan = Date()
    private var stoppedAt: Date?
    private var nativeSentAt: Date?

    init(source: Endpoint, target: Endpoint, sourcePath: String, destination: String, policy: Int32,
         peer: SftpNative.Peer? = nil, directory: Bool = false,
         submit: @escaping Submit = { hb_sftp_control($0.sess,$1,$2,86_400_000) },
         abort: @escaping (Session,UInt32) -> Void = { hb_sftp_cancel($0.sess,$1) },
         isAlive: @escaping (Session) -> Bool = { $0.alive }) {
        self.source=source; self.target=target; self.sourcePath=sourcePath
        self.destination=destination; self.policy=policy
        self.peer=peer; self.directory=directory
        if peer != nil, (0...1).contains(policy), SftpNative.supported(sourcePath),
           SftpNative.supported(destination), !directory || !destination.hasPrefix(sourcePath + "/") {
            attempt = -1
        }
        self.submit=submit; self.abort=abort; self.isAlive=isAlive
    }
    func start() {
        guard Self.live[id] == nil, !terminal else { return }
        Self.live[id]=self
        timer=Timer.scheduledTimer(withTimeInterval:0.5,repeats:true) { [weak self] _ in self?.poll() }
        startAttempt()
    }
    private func startAttempt() {
        controls=[]; stopping=false; reason=nil; began=false; committing=false; fatal=false; stoppedAt=nil
        attemptBegan=Date()
        var bytes=[UInt8](repeating:0,count:32)
        guard SecRandomCopyBytes(kSecRandomDefault,bytes.count,&bytes)==errSecSuccess else {
            complete(.failure(L("无法生成直传凭据"))); return
        }
        token=bytes.map { String(format:"%02x",$0) }.joined()
        onPhase?(native ? .nativeConnecting : .connecting)
        launch(attempt == 1 ? source : target, sender:attempt == 1, listener:true)
    }
    private func launch(_ endpoint: Endpoint, sender: Bool, listener: Bool, peer: [String:Any] = [:]) {
        guard !stopping, !terminal else { return }
        guard isAlive(endpoint.session) else { stop(L("连接已断开"),fatal:true); return }
        if native, let identity = self.peer {
            var fields = [sender ? "send" : "receive", sender ? sourcePath : "", destination,
                          token, String(policy), directory ? "1" : "0"]
            if sender { fields += [identity.host, identity.user, String(identity.port), identity.key] }
            register(endpoint, sender: sender, listener: listener, command: SftpNative.command,
                     input: fields.joined(separator: "\n") + "\n")
            return
        }
        var config: [String:Any] = ["role":sender ? "send":"receive", "listen":listener,
            "policy":policy,"token":token,"expires":Date().timeIntervalSince1970+86_390]
        config[sender ? "source":"destination"] = sender ? sourcePath:destination
        config.merge(peer) { _,new in new }
        guard let data=try? JSONSerialization.data(withJSONObject:config,options:[.sortedKeys]),
              let line=String(data:data,encoding:.utf8),data.count < 65_535 else {
            stop(L("直传参数无效"),fatal:true); return
        }
        register(endpoint, sender: sender, listener: listener, command: SftpDirectHelper.command, input: line+"\n")
    }
    private func register(_ endpoint: Endpoint, sender: Bool, listener: Bool, command: String, input: String) {
        let control=Control(endpoint,sender:sender,listener:listener)
        let request=submit(endpoint.session,command,input)
        guard request != 0 else { stop(L("无法启动远端传输辅助程序"),fatal:false); return }
        control.request=request; controls.append(control)
        Self.routes[Key(session:ObjectIdentifier(endpoint.session),request:request)]=id
    }
    @discardableResult
    static func dispatch(_ session: Session, _ result: hb_sftp_result) -> Bool {
        let key=Key(session:ObjectIdentifier(session),request:result.req)
        guard let id=routes[key], let job=live[id] else { return false }
        job.receive(session,request:result.req,kind:result.kind,status:result.status,
                    message:result.message.map { String(cString:$0) },
                    processStarted:result.control_started,drained:result.control_drained)
        return true
    }
    /// Also used by deterministic state-machine tests; native strings never escape the event.
    func receive(_ session: Session, request: UInt32, kind: hb_sftp_rkind,
                 status: hb_sftp_status = HB_SFTP_OK, message: String? = nil,
                 processStarted: Bool = true, drained: Bool = true) {
        guard !terminal, let control=controls.first(where: {
            $0.endpoint.session === session && $0.request == request && !$0.ended
        }) else { return }
        if kind == HB_SFTP_R_DONE {
            control.ended=true
            if !processStarted || (drained && !began && !committing && !fatal && (!native || !control.sender)) { control.safeToFallback=true }
            if processStarted && !drained { fatal=true }
            Self.routes.removeValue(forKey:Key(session:ObjectIdentifier(session),request:request))
            if status == HB_SFTP_ERR_CONN { stop(L("连接已断开"),fatal:true) }
            else if !stopping && (status != HB_SFTP_OK || control.receipt == nil) {
                stop(message ?? L("直传辅助程序未返回完整结果"),fatal:status == HB_SFTP_OK || (processStarted && !control.safeToFallback) || began || committing)
            }
            settle()
            return
        }
        guard kind == HB_SFTP_R_CONTROL, let message,
              let data=message.data(using:.utf8),data.count <= 65_536,
              let object=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],
              let type=object["type"] as? String else { stop(L("直传协议错误"),fatal:true); return }
        switch type {
        case "native_ready":
            guard native,control.listener,controls.count == 1,!stopping else {
                if !stopping { stop(L("直传协议错误"),fatal:true) }; return
            }
            launch(source,sender:true,listener:false)
        case "native_done":
            began=true
            guard native, controls.count == 2, control.receipt == nil,
                  let done=integer(object["done"]), let files=integer(object["files"]),
                  let skipped=boolean(object["skipped"]), !skipped || (!control.sender && policy == 1) else {
                stop(L("直传协议错误"),fatal:true); return
            }
            control.receipt=Receipt(path:destination,bytes:done,files:files,skipped:skipped)
            if control.sender { nativeSentAt = Date() }
        case "verifying":
            guard native,!control.sender else { stop(L("直传协议错误"),fatal:true); return }
            began=true
            control.verifying=true
        case "ready":
            guard !native,control.listener,controls.count == 1,!stopping else {
                if !stopping { stop(L("直传协议错误"),fatal:true) }; return
            }
            guard integer(object["version"]) == 1, let port=integer(object["port"]),port > 0,port <= 65_535,
                  let pin=object["pin"] as? String,pin.hasPrefix("sha256/"),
                  Data(base64Encoded:String(pin.dropFirst(7)))?.count == 32,
                  let advertised=object["addresses"] as? [String],advertised.count <= 16 else {
                stop(L("直传协议错误"),fatal:true); return
            }
            let candidates=([control.endpoint.host]+advertised).filter {
                !$0.isEmpty && $0.utf8.count <= 253 && !$0.contains(where: { $0.isWhitespace || $0.isNewline })
                    && !["0.0.0.0","::","127.0.0.1","::1","localhost"].contains($0.lowercased())
                    && !$0.hasPrefix("127.")
            }
            var hosts:[String]=[]
            for host in candidates where !hosts.contains(host) && hosts.count < 16 { hosts.append(host) }
            guard !hosts.isEmpty else { stop(L("两端没有可用的直传地址"),fatal:false); return }
            launch(control.sender ? target:source,sender:!control.sender,listener:false,
                   peer:["hosts":hosts,"port":port,"pin":pin])
        case "started":
            began=true; onPhase?(native ? .native : .direct)
        case "committing":
            began=true; committing=true
        case "progress":
            began=true
            guard let done=integer(object["done"]),let total=integer(object["total"]),
                  let files=integer(object["files"]),total == 0 || done <= total else {
                stop(L("直传协议错误"),fatal:true); return
            }
            // Both helpers report progress. Only the receiver owns UI accounting.
            if !control.sender { onProgress?(done,total,files) }
        case "done":
            began=true
            guard !native,let path=object["path"] as? String,validReceiptPath(path),
                  let done=integer(object["done"]),integer(object["total"]) == done,
                  let files=integer(object["files"]),let skipped=boolean(object["skipped"]) else {
                stop(L("直传协议错误"),fatal:true); return
            }
            control.receipt=Receipt(path:path,bytes:done,files:files,skipped:skipped)
        case "error":
            began = began || (boolean(object["started"]) != false)
            committing = committing || (boolean(object["committing"]) != false)
            let code=object["code"] as? String ?? "protocol"
            let allowed = ["unsupported","unreachable"].contains(code) || (stopping && ["cancelled","peer_closed"].contains(code))
            control.safeToFallback = allowed && boolean(object["started"]) == false && boolean(object["committing"]) == false
            let detail=(object["detail"] as? String).map { String($0.prefix(512)) } ?? code
            let message:String
            switch code {
            case "unsupported": message=L("远端缺少直传所需的 Python、TLS 1.3 或 openssl")
            case "unreachable": message=L("两端无法通过临时端口互通")
            case "certificate_mismatch": message=L("直传证书校验失败")
            case "authentication_failed": message=L("直传身份校验失败")
            case "checksum_mismatch": message=L("文件内容校验失败")
            case "source_changed": message=L("源文件在传输期间发生变化")
            case "stalled": message=L("直传长时间没有进展")
            case "invalid_path": message=L("直传路径无效")
            default: message=L("直传失败")+": "+detail
            }
            stop(message,fatal:!allowed)
        default: stop(L("直传协议错误"),fatal:true)
        }
    }
    private func boolean(_ value: Any?) -> Bool? {
        guard let value=value as? NSNumber,CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return value.boolValue
    }
    private func integer(_ value: Any?) -> UInt64? {
        guard let value=value as? NSNumber,CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite,value.doubleValue >= 0,value.doubleValue < Double(Int64.max),
              value.doubleValue.rounded(.towardZero) == value.doubleValue else { return nil }
        return value.uint64Value
    }
    private func validReceiptPath(_ value: String) -> Bool {
        guard value.hasPrefix("/"),!value.contains("\0"),value.utf8.count <= 16_384 else { return false }
        let url=URL(fileURLWithPath:value).standardizedFileURL
        let wanted=URL(fileURLWithPath:destination).standardizedFileURL
        // A rename may only change the basename, never the destination directory.
        return url.deletingLastPathComponent() == wanted.deletingLastPathComponent()
    }
    func cancel() {
        guard !terminal else { return }
        cancelled=true;stop(nil,fatal:false)
    }
    func endpointLost(_ session: Session) {
        guard session === source.session || session === target.session else { return }
        stop(L("连接已断开"),fatal:true)
    }
    private func stop(_ message: String?, fatal: Bool) {
        guard !terminal else { return }
        if reason == nil || (fatal && !self.fatal) { reason=message }
        self.fatal = self.fatal || fatal
        if !stopping {
            stopping=true;stoppedAt=Date()
            for control in controls where !control.ended { abort(control.endpoint.session,control.request) }
        }
        settle()
    }
    private func settle() {
        guard !terminal,controls.allSatisfy(\.ended) else { return }
        if cancelled { complete(.cancelled); return }
        if stopping {
            // Re-evaluate only after BOTH streams drained: the peer's started /
            // committing message may have been queued behind the first error.
            if !fatal && !began && !committing && controls.allSatisfy(\.safeToFallback) {
                if attempt < 1 { attempt += 1; startAttempt() }
                else { complete(.unavailable(reason ?? L("两端无法建立直传连接"))) }
            } else { complete(.failure(reason ?? L("直传失败"))) }
        } else if controls.count == 2,let a=controls[0].receipt,let b=controls[1].receipt,
                  a == b || (native && a.skipped && a.bytes == b.bytes && a.files == b.files) {
            complete(.success(a))
        } else { complete(.failure(L("直传辅助程序未返回完整结果"))) }
    }
    private func poll() {
        guard !terminal else { return }
        // A freed session no longer has an event pump. Its remote stdin closes;
        // a lost endpoint is always fatal, never evidence for safe fallback.
        let lost=controls.filter { !$0.ended && !isAlive($0.endpoint.session) }
        if !lost.isEmpty {
            fatal=true;reason=L("连接已断开")
            for control in lost {
                control.ended=true
                Self.routes.removeValue(forKey:Key(session:ObjectIdentifier(control.endpoint.session),request:control.request))
            }
            stop(reason,fatal:true)
        }
        if !stopping && !began && Date().timeIntervalSince(attemptBegan)>75 {
            stop(L("建立直传连接超时"),fatal:true)
        }
        if native, !stopping, let sent = nativeSentAt, Date().timeIntervalSince(sent)>15,
           controls.contains(where: { !$0.sender && !$0.verifying && !$0.ended }) {
            stop(L("直传长时间没有进展"),fatal:true)
        }
        // Native channel cancellation is bounded. Keep claims while it drains;
        // stalled live sessions are not silently treated as successful cleanup.
        if let stoppedAt,Date().timeIntervalSince(stoppedAt)>15 {
            for control in controls where !control.ended { abort(control.endpoint.session,control.request) }
        }
        settle()
    }
    private func complete(_ outcome: Outcome) {
        guard !terminal else { return }
        terminal=true;timer?.invalidate();timer=nil;token=""
        for control in controls {
            Self.routes.removeValue(forKey:Key(session:ObjectIdentifier(control.endpoint.session),request:control.request))
        }
        Self.live.removeValue(forKey:id)
        let callback=onCompletion;onCompletion=nil;onPhase=nil;onProgress=nil
        callback?(outcome)
    }
}

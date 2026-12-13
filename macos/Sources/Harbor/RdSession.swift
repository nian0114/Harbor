import Foundation
import CHarbor
import HarborKit
import Dispatch
import Security

struct AgentSessionIdentity {
    let identity: SecIdentity
    let fingerprint: Data

    init?() {
        var bytes = [UInt8](repeating: 0, count: 32)
        guard let identity = hb_agent_create_identity(&bytes) else { return nil }
        self.identity = identity
        fingerprint = Data(bytes)
    }
}

struct DesktopConnectionTiming: Encodable {
    private let start: TimeInterval
    private(set) var elapsedMS: [String:Int] = [:]
    private(set) var errorCode: Int32?
    private enum CodingKeys: CodingKey { case elapsedMS, errorCode }

    init(start: TimeInterval = ProcessInfo.processInfo.systemUptime) { self.start = start }

    mutating func receive(_ event: hb_rd_event, at time: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let key: String
        switch event.type {
        case HB_RD_EV_STAGE:
            switch event.code {
            case Int32(HB_RD_STAGE_TRANSPORT.rawValue): key = "transport"
            case Int32(HB_RD_STAGE_HANDSHAKE.rawValue): key = "handshake"
            case Int32(HB_RD_STAGE_AUTHENTICATION.rawValue): key = "authentication"
            default: return
            }
        case HB_RD_EV_CONNECTED: key = "connected"
        case HB_RD_EV_FRAME: key = "desktopFrame"
        case HB_RD_EV_RAIL:
            switch event.code {
            case Int32(HB_RD_RAIL_READY.rawValue): key = "ready"
            case Int32(HB_RD_RAIL_APP_STARTED.rawValue): key = "started"
            case Int32(HB_RD_RAIL_WINDOW.rawValue): key = "window"
            case Int32(HB_RD_RAIL_WINDOW_FRAME.rawValue): key = "windowFrame"
            case Int32(HB_RD_RAIL_EXEC_FAILED.rawValue): key = "execFailed"
            case Int32(HB_RD_RAIL_UNAVAILABLE.rawValue): key = "unavailable"
            default: return
            }
        case HB_RD_EV_ERROR: key = "error"
        case HB_RD_EV_EXIT: key = "exit"
        default: return
        }
        guard time >= start, elapsedMS[key] == nil else { return }
        if event.type == HB_RD_EV_ERROR { errorCode = event.code }
        elapsedMS[key] = Int(((time-start)*1000).rounded())
    }
}

/// 一个远程桌面会话：event_fd → DispatchSourceRead 主队列消费
///（镜像 Session 之于 hb_session；hb_rd 的内部 worker 独占驱动
/// libvncclient/FreeRDP，主线程只取事件与取帧）。
final class RdSession {
    private(set) var rd: OpaquePointer!
    private var source: DispatchSourceRead?
    var onEvent: ((hb_rd_event) -> Void)?
    var exited = false
    private(set) var catalog = RemoteAppCatalogInbox()
    private(set) var catalogGrant: UInt64 = 0
    static let catalogChanged = Notification.Name("Harbor.RdSession.catalogChanged")
    func receiveCatalog(_ text: String, grant:UInt64) {
        guard !exited, catalog.waiting, grant == catalogGrant else { return }
        catalogGrant = 0
        catalog.receive(text)
        NotificationCenter.default.post(name:Self.catalogChanged,object:self)
    }
    var pairPanel: AgentPairPanel?
    var agentFallback: AgentFallback?
    private(set) var timing = DesktopConnectionTiming()

    func allowCatalog(_ allow: Bool) {
        guard let rd, !exited else { return }
        catalogGrant = hb_rd_allow_helper_catalog(rd,allow)
        catalog.waiting = catalogGrant != 0
    }

    func clearCatalog() {
        allowCatalog(false)
        catalog = .init()
        NotificationCenter.default.post(name:Self.catalogChanged,object:self)
    }

    func offerAgent(_ identity: AgentSessionIdentity, ipv4: [UInt8], port: UInt16) -> Bool {
        guard let rd, !exited, ipv4.count == 4, port != 0 else { return false }
        var endpoint = hb_agent_pair()
        endpoint.ip = (ipv4[0], ipv4[1], ipv4[2], ipv4[3])
        endpoint.port = (UInt8(port >> 8), UInt8(truncatingIfNeeded: port))
        _ = withUnsafeMutableBytes(of: &endpoint.mac) { identity.fingerprint.copyBytes(to: $0) }
        return hb_rd_agent_offer(rd, &endpoint)
    }

    var agentOffer: hb_agent_pair? {
        var snapshot = hb_agent_pair()
        guard let rd, !exited, hb_rd_agent_status(rd, &snapshot) else { return nil }
        return snapshot
    }

    func approveAgent(_ snapshot: hb_agent_pair) -> Bool {
        var seen = snapshot
        guard let rd, !exited else { return false }
        return hb_rd_agent_approve(rd, &seen)
    }

    func revokeAgent() {
        if let rd { hb_rd_agent_revoke(rd) }
    }
    private var pointerPosition = (x: Int32(0), y: Int32(0))
    private var pointerButtons: UInt32 = 0

    /// opts 字段为借用指针；core 在 hb_rd_new 里深拷贝。
    init(opts: UnsafeMutablePointer<hb_rd_opts>) {
        rd = hb_rd_new(opts)
        guard rd != nil else { return }
        let fd = hb_rd_event_fd(rd)
        let src = DispatchSource.makeReadSource(fileDescriptor: fd,
                                                queue: .main)
        src.setEventHandler { [weak self] in self?.drain() }
        src.resume()
        source = src
    }

    func drain() {
        guard rd != nil else { return }
        var ev = hb_rd_event()
        while rd != nil && hb_rd_next_event(rd, &ev) {
            timing.receive(ev)
            if ev.type == HB_RD_EV_EXIT {
                pairPanel?.close()
                exited = true
                catalogGrant = 0
                catalog = .init()
                NotificationCenter.default.post(name:Self.catalogChanged,object:self)
            }
            if ev.type == HB_RD_EV_HELPER_CATALOG {
                receiveCatalog(ev.text.str,grant:ev.id)
            }
            onEvent?(ev)
            hb_rd_event_clear(&ev)
        }
    }

    /// 锁帧缓冲；返回后尽快调用 unlock（锁内 worker 的像素拷贝会阻塞）。
    func lockFb() -> (px: UnsafePointer<UInt8>, w: Int, h: Int,
                      stride: Int)? {
        guard rd != nil else { return nil }
        var px: UnsafePointer<UInt8>?
        var w: Int32 = 0, h: Int32 = 0, stride: Int32 = 0
        guard hb_rd_fb_lock(rd, &px, &w, &h, &stride), let px
        else { return nil }
        return (px, Int(w), Int(h), Int(stride))
    }
    func unlockFb() { if rd != nil { hb_rd_fb_unlock(rd) } }

    func certReply(_ accept: Bool) {
        if rd != nil { hb_rd_cert_reply(rd, accept) }
    }
    func promptReply(user: String?, password: String?, domain: String?) {
        guard rd != nil else { return }
        /* core 在调用内深拷贝（xstrdup/secret_strdup）——strdup 后即释放 */
        let u = user.map { strdup($0)! }
        let p = password.map { strdup($0)! }
        let d = domain.map { strdup($0)! }
        hb_rd_prompt_reply(rd,
                           u.map { UnsafePointer($0) },
                           p.map { UnsafePointer($0) },
                           d.map { UnsafePointer($0) })
        if let p { memset(p, 0, strlen(p)); free(p) }
        free(u); free(d)
    }
    func pointer(_ x: Int, _ y: Int, _ buttons: UInt32) {
        guard let rd else { return }
        pointerPosition = (Int32(x),Int32(y)); pointerButtons = buttons & 7
        hb_rd_pointer(rd,pointerPosition.x,pointerPosition.y,buttons)
    }
    func releasePointer() {
        guard let rd, pointerButtons != 0 else { return }
        hb_rd_pointer(rd,pointerPosition.x,pointerPosition.y,0)
        pointerButtons = 0
    }
    func key(_ keysym: UInt32, _ kc: UInt32, _ down: Bool) {
        if rd != nil { hb_rd_key(rd, keysym, kc, down) }
    }
    func clipboard(_ utf8: String) {
        guard rd != nil else { return }
        utf8.withCString { hb_rd_clipboard(rd, $0) }
    }
    func clipboardFiles(_ urls:[URL]) -> UInt64 {
        guard let rd,!urls.isEmpty,urls.count<=64,urls.allSatisfy({ $0.isFileURL }) else { return 0 }
        let strings=urls.map { strdup($0.path)! };defer { strings.forEach { free($0) } }
        let pointers=strings.map { UnsafePointer($0) as UnsafePointer<CChar>? }
        return pointers.withUnsafeBufferPointer { hb_rd_clipboard_files(rd,$0.baseAddress,$0.count) }
    }
    func cancelClipboardFiles(_ id:UInt64) { if let rd { hb_rd_clipboard_files_cancel(rd,id) } }
    func receiveFile(selection:UInt64,index:UInt32,to url:URL) -> UInt64 {
        guard let rd,url.isFileURL else { return 0 }
        return url.path.withCString { hb_rd_receive_file(rd,selection,index,$0) }
    }
    func cancelReceiveFile(_ id:UInt64) { if let rd { hb_rd_receive_file_cancel(rd,id) } }
    func requestSize(_ w: Int, _ h: Int,desktopScale:Int = 100,deviceScale:Int = 100) {
        if rd != nil { hb_rd_request_scaled_size(rd,Int32(w),Int32(h),Int32(desktopScale),Int32(deviceScale)) }
    }
    func setQuality(_ q: Int) {
        guard rd != nil else { return }
        hb_rd_set_quality(rd, hb_rd_quality(UInt32(q)))
    }
    func setClipboard(_ policy: RemoteDesktopSettings.Clipboard) { if rd != nil { hb_rd_set_clipboard_policy(rd,policy.core) } }
    func setViewOnly(_ enabled: Bool) {
        if enabled {
            catalogGrant = 0
            catalog = .init()
            NotificationCenter.default.post(name:Self.catalogChanged,object:self)
        }
        if rd != nil { hb_rd_set_view_only(rd,enabled) }
    }
    func setAudio(_ enabled:Bool) { if rd != nil { hb_rd_set_audio(rd,enabled) } }
    func close() { if rd != nil { hb_rd_close(rd) } }
    var canLaunchRemoteApp: Bool { rd.map { hb_rd_rail_can_launch($0) } ?? false }
    func launchRemoteApp(_ request: RemoteAppLaunchRequest) -> UInt64 {
        guard let rd else { return 0 }
        return request.program.withCString { program in
            (request.arguments ?? "").withCString { arguments in
                (request.directory ?? "").withCString { directory in hb_rd_rail_launch(rd,program,arguments,directory) }
            }
        }
    }
    func remoteWindow(_ id: UInt32, generation: UInt64, control: RemoteAppWindows.Control) -> Bool {
        guard let rd else { return false }
        switch control {
        case .activate(let active): return hb_rd_rail_window(rd,id,generation,HB_RD_RAIL_ACTIVATE,0,0,0,0,active)
        case .close: return hb_rd_rail_window(rd,id,generation,HB_RD_RAIL_CLOSE,0,0,0,0,false)
        case .minimize: return hb_rd_rail_window(rd,id,generation,HB_RD_RAIL_MINIMIZE,0,0,0,0,false)
        case .maximize: return hb_rd_rail_window(rd,id,generation,HB_RD_RAIL_MAXIMIZE,0,0,0,0,false)
        case .restore: return hb_rd_rail_window(rd,id,generation,HB_RD_RAIL_RESTORE,0,0,0,0,false)
        case .move(let rect):
            guard !rect.isNull, !rect.isInfinite, [rect.minX,rect.minY,rect.maxX,rect.maxY].allSatisfy({ $0.isFinite && $0 >= -32768 && $0 <= 32767 }), rect.width > 0, rect.height > 0 else { return false }
            return hb_rd_rail_window(rd,id,generation,HB_RD_RAIL_MOVE,Int32(rect.minX),Int32(rect.minY),Int32(rect.width),Int32(rect.height),false)
        }
    }
    func finishRemoteMove(_ id: UInt32, generation: UInt64, interaction: UInt64, rect: CGRect, pointer: CGPoint, pointerDriven: Bool) -> Bool {
        guard let rd, RemoteAppLocalMove.bounded(rect), pointer.x.isFinite, pointer.y.isFinite else { return false }
        let x = Int32(min(65535,max(0,pointer.x.rounded()))), y = Int32(min(65535,max(0,pointer.y.rounded())))
        let accepted = hb_rd_rail_move_finish(rd,id,generation,interaction,Int32(rect.minX),Int32(rect.minY),Int32(rect.width),Int32(rect.height),x,y)
        // Tracking consumes mouse-up before it reaches the canvas. Keep its
        // final position, but retain pending buttons: queue acceptance is not
        // a receipt, and a later policy/window change can revoke completion.
        if accepted && pointerDriven { pointerPosition = (x,y) }
        return accepted
    }

    /// 主线程摘除事件源——cancel 后不再有 drain 入队，之后
    /// free_() 可在后台安全做 hb_rd_free（对齐 GTK g_source_remove
    /// 先于 worker join 的顺序）。
    func stopSource() {
        pairPanel?.close()
        source?.cancel()
        source = nil
    }
    /// 收尾（hb_rd_free 有界等待 worker 汇合——调用方在后台线程跑，
    /// 见 DesktopTab.kill）。
    func free_() {
        stopSource()
        rd.map { hb_rd_free($0) }
        rd = nil
    }

    deinit { free_() }
}

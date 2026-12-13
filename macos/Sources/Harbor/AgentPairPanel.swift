import AppKit
import CHarbor
import CryptoKit
import HarborKit
import Network

#if DEBUG
extension PairedFrameSample.Display {
    @MainActor mutating func observe(window: NSWindow?) {
        let screen = window?.screen
        let id = (screen?.deviceDescription[.init("NSScreenNumber")] as? NSNumber)?.uint32Value
        observe(id:id,builtin:id.map { CGDisplayIsBuiltin($0) != 0 } ?? false,
                maxHz:screen?.maximumFramesPerSecond ?? 0,
                contained:screen?.frame.contains(window?.frame ?? .zero) == true,
                visible:window?.occlusionState.contains(.visible) == true,
                powerSaving:ProcessInfo.processInfo.isLowPowerModeEnabled)
    }
}
#endif

struct AgentPresentationWatchdog {
    private var awaitingKeyframeSince: Double?
    private var submitted: UInt64 = 0
    private var shown: UInt64 = 0
    private var waitingSince: Double?

    mutating func requestKeyframe(at now: Double) {
        awaitingKeyframeSince = now
    }

    mutating func submit(_ serial: UInt64, at now: Double) {
        guard serial > submitted else { return }
        awaitingKeyframeSince = nil
        submitted = serial
        if waitingSince == nil { waitingSince = now }
    }

    mutating func present(_ serial: UInt64, at now: Double) {
        guard serial > shown, serial <= submitted else { return }
        shown = serial
        waitingSince = shown == submitted ? nil : now
    }

    mutating func expiredStart(at now: Double, visible: Bool) -> Double? {
        if let start = awaitingKeyframeSince, now-start >= 5 { return start }
        guard visible, submitted > shown else { waitingSince = nil; return nil }
        guard let waitingSince else { self.waitingSince = now; return nil }
        return now-waitingSince >= 1 ? waitingSince : nil
    }
}

struct AgentDecodeWatchdog {
    private var starts = [Double]()
    var started: Double? { starts.first }

    mutating func begin(at time: Double) -> Bool {
        guard starts.count < 2 else { return false }
        starts.append(time)
        return true
    }

    mutating func finish() { starts.removeFirst() }

    func expiredStart(at now: Double) -> Double? {
        guard let started, now - started >= 1 else { return nil }
        return started
    }
}

final class AgentFallback {
    let reason: String
    private(set) var milliseconds: Double?
    #if DEBUG
    private(set) var presentedAt: Double?
    #endif
    enum Cause: String {
        case ended, connection, stream, identity, decode, aspect, presentation, heartbeat, capability
    }
    init(_ reason: String, canvas: RemoteAppCanvasView?, cause: Cause = .ended, since: Double = CACurrentMediaTime()) {
        self.reason = reason
        #if DEBUG
        let trace = ProcessInfo.processInfo.environment["HARBOR_REMOTEAPP_MARKER_FPS"] == nil ? nil : UUID()
        if let trace { PairedFrameSample.logRecovery(trace, phase:"start", time:since, cause:cause) }
        #endif
        canvas?.restoreNative { [weak self] time in
            guard time >= since else { return }
            #if DEBUG
            if let trace { PairedFrameSample.logRecovery(trace, phase:"present", time:time) }
            self?.presentedAt = time
            #endif
            self?.milliseconds = (time-since)*1000
        }
    }
    var label: String {
        let duration = milliseconds.map { String(format:" · %.0f ms",$0) } ?? ""
        return L("原生 RDP") + " · " + reason + duration
    }
}

final class AgentPairPanel: NSObject, NSWindowDelegate {
    private weak var session: RdSession?
    private let window = NSWindow(contentRect: NSRect(x:0,y:0,width:640,height:262),
                                  styleMask:[.titled,.closable], backing:.buffered, defer:false)
    private let addresses = NSPopUpButton()
    private let status = NSTextField(labelWithString:"")
    private let measurements = NSTextField(labelWithString:"")
    private let encodingFallback = NSTextField(labelWithString:"")
    private var stats = AgentLinkStats()
    #if DEBUG
    private var sample = PairedFrameSample(target:ProcessInfo.processInfo.environment["HARBOR_REMOTEAPP_MARKER_FPS"].flatMap(Int.init))
    private var receivedVideoBytes: UInt64 = 0
    #endif
    private var pressure = AgentPressure()
    private var timings = [UInt64:FramePacingStats.Times]()
    private func presented(_ serial: UInt64,at time: Double, bound: Bool) {
        guard authenticated, let control, let timing = timings[serial],
              stats.presented(serial,at:time,bound:bound) else { return }
        timings.removeValue(forKey:serial)
        guard let signal = pressure.observe(timing,presented:time,offset:stats.pressureOffset(at:time)) else { return }
        control.send(content:Data([signal]),completion:.contentProcessed { [weak self] error in
            if error != nil { self?.fallback(.connection, L("Agent 连接中断")) }
        })
    }
    private let cache: AgentCapability.Cache?
    private var capability: AgentCapability?
    private var capabilityRevision: UInt64 = 0
    private var decodedSize: AgentCapability.Size?
    private var sizeRevision: UInt64 = 0
    private(set) var awaitingResizeTrial = false
    private(set) var qualified = false
    private var failure: (String,Double,AgentFallback.Cause)?
    private func fallback(_ cause: AgentFallback.Cause, _ reason: String, since: Double = CACurrentMediaTime()) {
        failure = (reason,since,cause)
        close()
    }
    private let fingerprints = NSTextField(labelWithString:"")
    private let approve = NSButton(title:L("确认指纹"),target:nil,action:nil)
    private let start = NSButton(title:L("发起配对"),target:nil,action:nil)
    private var listener: NWListener?
    private var control: NWConnection?
    private var authenticated = false
    private var viewer: AgentVideo?
    private(set) var source: AgentWindowIdentity?
    private weak var target: RemoteAppCanvasView?
    private var targetValid: (() -> Bool)?
    private var firstAgentSerial: UInt64?
    private var switched = false
    private var mode = RemoteDesktopSettings.VideoMode.native
    var bound: Bool { targetValid != nil }

    func confirmTarget(_ windows: RemoteAppWindows, id: UInt32, generation: UInt64,
                       mode: RemoteDesktopSettings.VideoMode) {
        guard !bound, mode != .native, mode != .automatic || qualified,
              let session, windows.source.session === session,
              let entry = windows.entries[id], entry.generation == generation, let source,
              grant != nil, authenticated else { return }
        let alert = NSAlert()
        alert.messageText = L("确认共享窗口与当前 RemoteApp 对应？")
        alert.informativeText = "RAIL \(id)   \(entry.state.title.prefix(100))\nHWND \(source.handle)   PID \(source.pid)"
        alert.addButton(withTitle:L("取消"))
        alert.addButton(withTitle:L("使用共享画面"))
        guard alert.runModal() == .alertSecondButtonReturn, !bound, grant != nil,
              mode != .automatic || qualified,
              self.source == source, let control else { return }
        let valid = { [weak windows,weak session,weak canvas = entry.canvas] in
            guard let session, let windows, let canvas, windows.source.session === session,
                  let current = windows.entries[id] else { return false }
            return current.generation == generation && current.canvas === canvas && !windows.viewOnly
        }
        guard valid() else { return }
        self.mode = mode
        target = entry.canvas
        targetValid = valid
        requestKeyframe(control)
    }

    private func requestKeyframe(_ control: NWConnection) {
        presentationWatchdog.requestKeyframe(at:CACurrentMediaTime())
        control.send(content:Data([1]),completion:.contentProcessed { [weak self] error in
            if error != nil { self?.fallback(.connection, L("Agent 连接中断")) }
        })
    }
    private var queue = [UInt64:(data:Data, received:Double)]()
    private var next: UInt64 = 1
    private var credit = 8
    private var decodeWatchdog = AgentDecodeWatchdog()
    private var presentationWatchdog = AgentPresentationWatchdog()
    private var stalledSince: Double?
    private let decoder = AgentPictureDecoder()
    private let latestDecoded = AgentDecodedSequence()
    private let decodeQueue = DispatchQueue(label:"harbor.agent.decode",qos:.userInteractive)
    private var pending: [ObjectIdentifier:(connection:NWConnection,pictureStart:Double?)] = [:]
    private var timer: Timer?
    private var deadline = ContinuousClock.now
    private var snapshot: hb_agent_pair?
    private var active = false

    static func localAddresses() -> [String] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first)==0, let first else { return [] }
        defer { freeifaddrs(first) }
        var result = Set<String>()
        for item in sequence(first:first,next:{ $0.pointee.ifa_next }) {
            let interface = item.pointee
            guard interface.ifa_flags & UInt32(IFF_UP|IFF_LOOPBACK) == UInt32(IFF_UP),
                  let addr = interface.ifa_addr, addr.pointee.sa_family == AF_INET else { continue }
            var buffer = [CChar](repeating:0,count:Int(INET_ADDRSTRLEN))
            if getnameinfo(addr,socklen_t(addr.pointee.sa_len),&buffer,socklen_t(buffer.count),nil,0,NI_NUMERICHOST)==0 {
                result.insert(String(cString:buffer))
            }
        }
        return result.sorted()
    }

    init(_ session: RdSession,host: String,rail: Bool) {
        cache = host.isEmpty ? nil : AgentCapability.Cache(root:Vault.shared.dataDir,host:host,rail:rail)
        self.session = session
        super.init()
        window.title = L("Harbor Agent 配对")
        window.contentView?.wantsLayer = true
        window.contentView?.layer?.hbBg = "content"
        status.hbText = "text"
        fingerprints.hbText = "text"
        measurements.hbText = "text2"
        encodingFallback.hbText = "text"
        window.isReleasedWhenClosed = false
        window.delegate = self
        addresses.addItems(withTitles:Self.localAddresses())
        status.stringValue = addresses.numberOfItems == 0 ? L("没有可用的本机 IPv4 地址") : L("选择 Mac 的局域网地址")
        start.isEnabled = addresses.numberOfItems > 0
        start.target = self
        start.action = #selector(begin)
        approve.target = self
        approve.action = #selector(confirm)
        approve.isEnabled = false
        let stop = NSButton(title:L("停止并关闭"),target:self,action:#selector(close))
        fingerprints.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        fingerprints.maximumNumberOfLines = 2
        fingerprints.isSelectable = true
        measurements.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
        let layout: [(NSView,NSRect)] = [
            (addresses,NSRect(x:18,y:206,width:270,height:30)),
            (start,NSRect(x:292,y:206,width:150,height:30)),
            (status,NSRect(x:20,y:168,width:600,height:24)),
            (fingerprints,NSRect(x:20,y:104,width:600,height:54)),
            (measurements,NSRect(x:20,y:78,width:600,height:22)),
            (encodingFallback,NSRect(x:20,y:54,width:600,height:22)),
            (approve,NSRect(x:292,y:18,width:165,height:32)),
            (stop,NSRect(x:460,y:18,width:162,height:32))]
        for (view,frame) in layout {
            view.frame = frame
            window.contentView?.addSubview(view)
        }
        window.center()
    }

    func show() { window.makeKeyAndOrderFront(nil) }
    @objc func close() { window.close() }
    func windowWillClose(_ notification: Notification) {
        capabilityRevision &+= 1
        #if DEBUG
        if bound { sample?.enqueueReport() }
        sample = nil
        #endif
        if bound {
            session?.agentFallback = AgentFallback(failure?.0 ?? L("共享已结束"),canvas:target,
                                                   cause:failure?.2 ?? .ended, since:failure?.1 ?? CACurrentMediaTime())
        }
        target = nil
        targetValid = nil
        timer?.invalidate()
        timer = nil
        control?.cancel()
        control = nil
        authenticated = false
        viewer?.dismiss()
        viewer = nil
        queue.removeAll()
        pending.values.forEach { $0.connection.cancel() }
        pending.removeAll()
        listener?.cancel()
        listener = nil
        if active { session?.revokeAgent() }
        active = false
        session?.pairPanel = nil
        session = nil
    }

    @objc private func begin() {
        guard start.isEnabled, let address = addresses.titleOfSelectedItem,
              let ip = IPv4Address(address) else { return }
        start.isEnabled = false
        addresses.isEnabled = false
        status.stringValue = L("正在创建配对身份…")
        DispatchQueue.global(qos:.userInitiated).async { [weak self] in
            let identity = AgentSessionIdentity()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.session != nil else { return }
                guard let identity else { self.failed(); return }
                self.listen(ip,identity)
            }
        }
    }

    private func failed() {
        listener?.cancel()
        listener = nil
        start.isEnabled = true
        addresses.isEnabled = true
        status.stringValue = L("无法发起配对，请检查地址和 RDP 连接")
    }

    private func listen(_ ip: IPv4Address,_ identity: AgentSessionIdentity) {
        let options = NWProtocolQUIC.Options(alpn:["harbor-agent-v1"])
        options.initialMaxStreamsUnidirectional = credit
        options.initialMaxStreamDataUnidirectional = 8*1024*1024 + AgentWindowIdentity.size
        options.initialMaxData = 16*1024*1024
        let tls = options.securityProtocolOptions
        guard let local = sec_identity_create(identity.identity) else { failed(); return }
        sec_protocol_options_set_local_identity(tls,local)
        sec_protocol_options_set_peer_authentication_required(tls,true)
        sec_protocol_options_set_verify_block(tls,{ [weak self] _,trust,complete in
            let peer = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(peer) as? [SecCertificate],
                  let leaf = chain.first, let current = self?.grant else { complete(false); return }
            let digest = Data(SHA256.hash(data:SecCertificateCopyData(leaf) as Data))
            complete(digest == withUnsafeBytes(of:current.agent) { Data($0) })
        },.main)
        let parameters = NWParameters(quic:options)
        parameters.requiredLocalEndpoint = .hostPort(host:.ipv4(ip),port:.any)
        guard let server = try? NWListener(using:parameters) else { failed(); return }
        listener = server
        server.newConnectionHandler = { [weak self] connection in
            guard let self, self.pending.count < 12, self.grant != nil else { connection.cancel(); return }
            let id = ObjectIdentifier(connection)
            self.pending[id] = (connection,nil)
            connection.stateUpdateHandler = { [weak self,weak connection] state in
                guard let self, let connection else { return }
                switch state {
                case .ready:
                    guard let stream = self.pending[id], stream.pictureStart == nil else { return }
                    guard self.grant != nil,
                          let meta = connection.metadata(definition:NWProtocolQUIC.definition) as? NWProtocolQUIC.Metadata else { connection.cancel(); return }
                    if meta.streamIdentifier % 4 == 2, self.authenticated, self.control?.endpoint == connection.endpoint {
                        self.receivePicture(connection,serial:meta.streamIdentifier/4+1)
                        return
                    }
                    self.pending[id] = nil
                    guard self.control == nil, meta.streamIdentifier == 0 else { connection.cancel(); return }
                    self.control = connection
                    self.receiveNonce(connection)
                case .failed, .cancelled:
                    self.streamEnded(connection)
                default: break
                }
            }
            connection.start(queue:.main)
            DispatchQueue.main.asyncAfter(deadline:.now()+5) { [weak self,weak connection] in
                guard let self, let connection, self.pending[id]?.connection === connection,
                      self.pending[id]?.pictureStart == nil else { return }
                self.pending[id] = nil
                connection.cancel()
            }
        }
        server.stateUpdateHandler = { [weak self,weak server] state in
            guard let self, let server, self.listener === server else { return }
            switch state {
            case .ready:
                guard !self.active else { return }
                guard let port = server.port, self.session?.offerAgent(identity,ipv4:Array(ip.rawValue),port:port.rawValue)==true else {
                    self.failed()
                    return
                }
                self.active = true
                self.deadline = .now + .seconds(120)
                self.startMonitoring()
                self.refresh()
            case .failed, .waiting:
                if self.active { self.fallback(.connection, L("Agent 连接中断")) } else { self.failed() }
            default: break
            }
        }
        server.start(queue:.main)
    }

    private func streamEnded(_ connection: NWConnection) {
        // The terminal state may arrive before the receive completion.
        if let started = pending.removeValue(forKey:ObjectIdentifier(connection))?.pictureStart {
            fallback(.stream, L("视频流中断"),since:started)
        } else if control === connection {
            fallback(.connection, L("Agent 连接中断"))
        }
    }

    private func receivePicture(_ connection: NWConnection, serial: UInt64) {
        guard serial >= next, serial-next < 8 else { fallback(.stream, L("视频流中断")); return }
        let id = ObjectIdentifier(connection)
        let limit = 8*1024*1024 + AgentWindowIdentity.size
        let started = CACurrentMediaTime()
        pending[id] = (connection,started)
        DispatchQueue.main.asyncAfter(deadline:.now()+1) { [weak self,weak connection] in
            guard let self, let connection, self.pending[id]?.connection === connection else { return }
            self.fallback(.stream, L("视频流中断"),since:started)
        }
        connection.receive(minimumIncompleteLength:limit+1,maximumLength:limit+1) { [weak self,weak connection] data,_,end,error in
            let received = CACurrentMediaTime()
            guard let self, let connection, self.pending.removeValue(forKey:id) != nil else { return }
            connection.cancel()
            guard self.grant != nil, end, error == nil, let data, data.count <= limit,
                  self.queue[serial] == nil else { self.fallback(.stream, L("视频流中断")); return }
            guard let identity = AgentWindowIdentity(data), self.source == nil || self.source == identity
            else { self.fallback(.identity, L("窗口身份变化")); return }
            self.source = identity
            self.queue[serial] = (data.dropFirst(AgentWindowIdentity.size),received)
            #if DEBUG
            self.receivedVideoBytes += UInt64(data.count)
            #endif
            self.decodeNext()
        }
    }

    private func decodeNext() {
        guard let (data,received) = queue[next], decodeWatchdog.begin(at:CACurrentMediaTime()) else { return }
        let serial = next
        queue[serial] = nil
        next += 1
        #if DEBUG
        let measure = sample != nil && bound
        #endif
        decodeQueue.async { [weak self,decoder,latestDecoded] in
            let frame = try? decoder.decode(data,serial:serial,received:received)
            if frame != nil { latestDecoded.publish(serial) }
            #if DEBUG
            let marker = measure ? frame.flatMap { AgentH264.marker($0.0) } : nil
            #endif
            DispatchQueue.main.async { [weak self] in
                guard let self, self.authenticated else { return }
                guard let frame else { self.fallback(.decode, L("视频解码失败")); return }
                guard self.grant != nil,
                      let meta = self.control?.metadata(definition:NWProtocolQUIC.definition) as? NWProtocolQUIC.Metadata else {
                    self.fallback(.connection, L("Agent 连接中断"))
                    return
                }
                let refresh = data[data.startIndex+6] & 4 != 0
                self.stats.decoded(serial:serial,capture:refresh ? nil : frame.1.capture,size:data.count)
                defer {
                    if self.authenticated {
                        self.stalledSince = nil
                        self.credit += 1
                        meta.localMaxStreamsUnidirectional = self.credit
                        self.decodeWatchdog.finish()
                        self.decodeNext()
                    }
                }
                self.observeSize(.init(width:CVPixelBufferGetWidth(frame.0),height:CVPixelBufferGetHeight(frame.0)))
                guard !self.awaitingResizeTrial, latestDecoded.shouldPresentPaired(serial,flags:data[data.startIndex+6]) else { return }
                if !refresh { self.timings[serial] = frame.1 }
                if self.timings.count > 32 { self.timings = self.timings.filter { serial-$0.key < 16 } }
                if let valid = self.targetValid {
                    guard valid(), let target = self.target else { self.fallback(.identity, L("窗口身份变化")); return }
                    let first = self.firstAgentSerial == nil
                    if !first || data[data.startIndex+6] & 1 != 0 {
                        if self.mode == .automatic {
                            let w = Double(CVPixelBufferGetWidth(frame.0)), h = Double(CVPixelBufferGetHeight(frame.0))
                            let ratio = w * Double(target.state.height) / (h * Double(target.state.width))
                            guard abs(ratio-1) <= 0.05 else { self.fallback(.aspect, L("画面比例不匹配")); return }
                        }
                        if first {
                            self.firstAgentSerial = serial
                            self.stats.bindPresentation(first:serial,at:CACurrentMediaTime())
                            self.pressure = AgentPressure()
                        }
                        #if DEBUG
                        if measure && !refresh {
                            var timing = frame.1
                            timing.submit = CACurrentMediaTime()
                            self.sample?.submit(serial,marker:marker,
                                hd:CVPixelBufferGetWidth(frame.0)==1920 && CVPixelBufferGetHeight(frame.0)==1080,
                                times:timing)
                        }
                        #endif
                        self.presentationWatchdog.submit(serial,at:CACurrentMediaTime())
                        guard target.displayAgent(frame.0,serial:serial,first:first,presented:{ [weak self] seq,time in
                            self?.presentationWatchdog.present(seq,at:CACurrentMediaTime())
                            #if DEBUG
                            if let self {
                                self.sample?.presented(seq,at:time,link:self.stats,
                                    rdpBytes:self.session?.rd.map { hb_rd_rdp_received($0) },
                                    agentBytes:self.receivedVideoBytes,session:self.session)
                            }
                            #endif
                            self?.presented(seq,at:time,bound:true)
                            guard let self, !self.switched, self.firstAgentSerial == seq,
                                  self.targetValid?() == true, self.grant != nil else { return }
                            self.switched = true
                            self.session?.agentFallback = nil
                            #if DEBUG
                            self.sample?.display.observe(window:self.target?.window)
                            #endif
                            self.viewer?.dismiss()
                            self.viewer = nil
                            self.status.stringValue = L("正在显示 Agent 画面")
                        }) else { self.fallback(.presentation, L("画面呈现失败")); return }
                    }
                }
                if !self.bound && self.viewer == nil {
                    self.viewer = AgentVideo.pairedWindow { [weak self] in self?.close() }
                    guard self.viewer != nil else { self.close(); return }
                    self.viewer?.onPairedPresentation = { [weak self] seq,time in
                        self?.presented(seq,at:time,bound:false)
                    }
                    self.status.stringValue = L("正在接收共享窗口画面")
                }
                if !self.switched, let viewer = self.viewer {
                    viewer.display(frame.0,serial:serial,timing:frame.1)
                }
            }
        }
        // One serial decoder, at most one extra picture ahead of the main queue.
        decodeNext()
    }

    private func receiveNonce(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength:16,maximumLength:16) { [weak self,weak connection] data,_,end,error in
            guard let self, let connection, self.control === connection else { return }
            guard !end, error == nil, let grant = self.grant,
                  data == withUnsafeBytes(of:grant.nonce, { Data($0) }) else { self.close(); return }
            self.authenticated = true
            connection.send(content:data,completion:.contentProcessed { [weak self] error in
                guard let self, self.grant != nil, error == nil else { self?.close(); return }
                if self.viewer == nil { self.status.stringValue = L("视频通道已连接，尚未共享画面") }
            })
            self.heartbeat()
        }
    }

    func observeSize(_ size: AgentCapability.Size) {
        guard decodedSize != size else { return }
        decodedSize = size
        sizeRevision &+= 1
        capabilityRevision &+= 1
        capability = nil
        qualified = false
        guard bound, mode == .automatic else { return }
        awaitingResizeTrial = true
        if firstAgentSerial != nil || switched {
            session?.agentFallback = AgentFallback(L("等待编码能力验证"),canvas:target,cause:.capability)
        }
        switched = false
        firstAgentSerial = nil
        presentationWatchdog = AgentPresentationWatchdog()
        viewer?.dismiss()
        viewer = nil
        status.stringValue = L("等待编码能力验证")
    }

    private func resumeAfterResize() {
        guard awaitingResizeTrial, qualified, let control else { return }
        guard targetValid?() == true else { fallback(.identity, L("窗口身份变化")); return }
        awaitingResizeTrial = false
        requestKeyframe(control)
    }

    func updateCapability(_ result: AgentCapability?, extensionReply: Data = Data()) {
        guard result == nil || result?.size == decodedSize else { return }
        let reason = result?.fallback(extensionReply)?.label
        encodingFallback.stringValue = reason ?? ""
        guard capability != result else { return }
        // A tier can change and return to the same value before cache I/O finishes.
        capabilityRevision &+= 1
        let revision = capabilityRevision
        // A static window can stop producing enough frames for a new trial.
        let sameTrial = result?.canReuse(capability) == true
        capability = result
        qualified = result?.sustained == true || (sameTrial && qualified)
        if let result, let cache {
            AgentCapability.Cache.queue.async { [weak self] in
                let passed = (try? cache.evaluate(result)) ?? result.sustained
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.capabilityRevision == revision, passed else { return }
                    self.qualified = true
                    self.resumeAfterResize()
                }
            }
        }
        if awaitingResizeTrial {
            resumeAfterResize()
        } else if bound && mode == .automatic && !qualified {
            fallback(.capability, reason ?? L("等待编码能力验证"))
        }
    }

    private func heartbeat() {
        guard authenticated, let control else { return }
        let now = CACurrentMediaTime()
        stats.sample(at:now)
        if stats.expired(at:now) { fallback(.heartbeat, L("Agent 心跳超时"),since:stats.probe ?? now); return }
        guard stats.beginProbe(at:now) else { return }
        let query = source != nil && decodedSize != nil
        let revision = sizeRevision
        #if DEBUG
        let sampling = switched && sample != nil
        #endif
        let length = query ? 64 : 16
        control.send(content:query ? Data([2,3,3,3]) : Data([2]),completion:.contentProcessed { [weak self] error in
            if error != nil { self?.fallback(.connection, L("Agent 连接中断"),since:now) }
        })
        control.receive(minimumIncompleteLength:length,maximumLength:length) { [weak self,weak control] bytes,_,end,error in
            guard let self, let control, self.control === control else { return }
            guard let bytes, bytes.count == length, !end, error == nil,
                  self.stats.accept(bytes.prefix(16),at:CACurrentMediaTime()) else {
                self.fallback(.connection, L("Agent 连接中断"))
                return
            }
            let stats = self.stats
            if query && revision == self.sizeRevision,
               self.decodedSize?.accepts(bytes.suffix(16),encoder:stats.encoder,tier:stats.tier) == true {
                let report = AgentCapability(bytes.dropFirst(16).prefix(16),size:self.decodedSize)
                let result = report?.encoder == stats.encoder && report?.tier == stats.tier ? report : nil
                #if DEBUG
                if sampling {
                    self.sample?.encoding.observe(encoder:stats.encoder,tier:stats.tier,capability:result)
                }
                #endif
                self.updateCapability(result,extensionReply:bytes.dropFirst(32).prefix(16))
            }
            let encoder = stats.encoder == 1 ? L("硬件编码") : stats.encoder == 2 ? L("软件编码") : "H.264"
            let latency = stats.p95.map { String(format:"%.1f ± %.1f ms",$0*1000,(stats.p95Error ?? 0)*1000) } ?? "…"
            self.measurements.stringValue = String(format:"QUIC   %@   %.1f / %d FPS   %.2f Mbps   P95 %@",
                                                    encoder,stats.fps,Int(stats.tier),stats.mbps,latency)
        }
    }

    private var grant: hb_agent_pair? {
        guard var seen = snapshot, var current = session?.agentOffer,
              current.action == HB_PAIR_GRANTED, hb_pair_matches(&seen,&current) else { return nil }
        return current
    }

    static func fingerprint(_ bytes: Data) -> String {
        stride(from:0,to:bytes.count,by:4).map { i in
            bytes.dropFirst(i).prefix(4).map { String(format:"%02X",$0) }.joined()
        }.joined(separator:" ")
    }

    private func startMonitoring() {
        let timer = Timer(timeInterval:0.2,repeats:true) { [weak self] _ in self?.refresh() }
        self.timer = timer
        RunLoop.main.add(timer,forMode:.common)
    }

    #if DEBUG
    func simulatePairingPanel() -> NSWindow {
        addresses.removeAllItems()
        addresses.addItem(withTitle:"192.0.2.1")
        addresses.isEnabled=false
        start.isEnabled=false
        status.stringValue=L("正在显示 Agent 画面")
        let fingerprint=Self.fingerprint(Data(0..<32))
        fingerprints.stringValue="Mac    "+fingerprint+"\nAgent  "+Self.fingerprint(Data((0..<32).reversed()))
        measurements.stringValue=String(format:"QUIC   %@   %.1f / %d FPS   %.2f Mbps   P95 %@",
            L("软件编码"),119.9,120,100.0,"100.0 ± 10.0 ms")
        encodingFallback.stringValue=AgentCapability.Fallback.throughput.label
        return window
    }

    func simulatePictureEnd(received: Bool) {
        let connection = NWConnection(host:"127.0.0.1",port:1,using:.quic(alpn:["harbor-agent-v1"]))
        let id = ObjectIdentifier(connection)
        pending[id] = (connection,CACurrentMediaTime())
        if received { pending[id] = nil }
        streamEnded(connection)
    }

    func simulateMissingHeartbeat() {
        control = NWConnection(host:"127.0.0.1",port:1,using:.quic(alpn:["harbor-agent-v1"]))
        authenticated = true
        _ = stats.beginProbe(at:CACurrentMediaTime())
        startMonitoring()
    }

    func simulateOutOfRangePicture() {
        let connection = NWConnection(host:"127.0.0.1",port:1,using:.quic(alpn:["harbor-agent-v1"]))
        receivePicture(connection,serial:next+8)
    }

    func simulateAutomaticBinding(on canvas: RemoteAppCanvasView) {
        control = NWConnection(host:"127.0.0.1",port:1,using:.quic(alpn:["harbor-agent-v1"]))
        switched = true
        mode = .automatic
        target = canvas
        targetValid = { true }
    }

    func simulateIdentityChange() {
        active = true
        targetValid = { false }
        startMonitoring()
    }

    func simulateStalledDecode(on canvas: RemoteAppCanvasView, presentation: Bool = false) {
        target = canvas
        targetValid = { true }
        switched = true
        if presentation { presentationWatchdog.submit(1,at:CACurrentMediaTime()) }
        else { _ = decodeWatchdog.begin(at:CACurrentMediaTime()) }
        startMonitoring()
    }
    #endif

    private func refresh() {
        #if DEBUG
        if switched {
            MainActor.assumeIsolated { self.sample?.display.observe(window:self.target?.window) }
            sample?.sampleResources(at:CACurrentMediaTime(),rdpBytes:session?.rd.map { hb_rd_rdp_received($0) },
                                    agentBytes:receivedVideoBytes,session:session)
        }
        #endif
        if let start = decodeWatchdog.expiredStart(at:CACurrentMediaTime()) {
            fallback(.decode, L("视频解码失败"),since:start)
            return
        }
        let visible = target?.window?.occlusionState.contains(.visible) == true
        if let start = presentationWatchdog.expiredStart(at:CACurrentMediaTime(),visible:visible) {
            fallback(.presentation, L("画面呈现失败"),since:start)
            return
        }
        heartbeat()
        guard active else { return }
        if let valid = targetValid {
            guard valid() else { fallback(.identity, L("窗口身份变化")); return }
        }
        if decodeWatchdog.started == nil && !queue.isEmpty && queue[next] == nil {
            if let stalledSince {
                if CACurrentMediaTime()-stalledSince >= 1 { fallback(.stream, L("视频流中断"),since:stalledSince); return }
            } else { stalledSince = CACurrentMediaTime() }
        }
        guard var pair = session?.agentOffer, pair.action == HB_PAIR_GRANTED || ContinuousClock.now < deadline else {
            close()
            return
        }
        if var shown = snapshot, shown.action == pair.action, hb_pair_matches(&shown,&pair) { return }
        let mac = Self.fingerprint(withUnsafeBytes(of:pair.mac) { Data($0) })
        let agent = withUnsafeBytes(of:pair.agent) { Data($0) }
        let peer = agent.contains(where:{ $0 != 0 }) ? Self.fingerprint(agent) : "…"
        fingerprints.stringValue = "Mac    " + mac + "\nAgent  " + peer
        snapshot = pair
        approve.isEnabled = pair.action == HB_PAIR_WAIT
        if pair.action == HB_PAIR_GRANTED { status.stringValue = L("已配对，尚未共享画面") }
        else if pair.action == HB_PAIR_WAIT { status.stringValue = L("请核对两端的证书指纹") }
        else { status.stringValue = L("正在等待 Windows Agent 确认…") }
    }

    @objc private func confirm() {
        guard let snapshot, ContinuousClock.now < deadline, session?.approveAgent(snapshot)==true else { close(); return }
        refresh()
    }
}

import AppKit
import CHarbor
import HarborKit

/// Explicit, isolated Release diagnostics. No developer socket, captures or
/// synthetic FPS; workload data and results are supplied by the CLI runner.
final class PerformanceRun {
    static let processEnteredAt = ProcessInfo.processInfo.systemUptime
    static var requested: Bool { ProcessInfo.processInfo.arguments.contains("--performance-report") }
    private let terminal: TerminalView
    private let session: Session
    private let destination: URL
    private var timer: Timer?
    private var phase = "startup"
    private var deadline = 0.0
    private var waitingForSubmission: UInt64?
    private var workloadStart = 0.0
    private var report: [String: Any] = [:]
    private let markerLock = NSLock()
    private var markers: [Data] = []
    private var tail = Data()
    private var sharing: ShareService?
    private var shareID: String?
    private var inputPeer: ShareService.PeerCtx?, outputPeer: ShareService.PeerCtx?
    private var shareObserver: NSObjectProtocol?
    private var shareSamples: [Double] = []
    private var peerSnapshotReady = false
    private var shareSentAt = 0.0
    private var shareToken = ""
    static func positionWindow(_ window:MainWindow) {
        guard let screen = NSScreen.screens.max(by: { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond }) else { return }
        let frame = screen.visibleFrame
        window.setFrameOrigin(NSPoint(x:frame.midX-window.frame.width/2,
                                      y:frame.midY-window.frame.height/2))
    }
    init?(window: MainWindow) {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of:"--performance-report"), args.indices.contains(i+1),
              let tab = window.tabs.compactMap({ $0 as? WsTab }).last?.ws.focusedLeaf,
              let terminal = tab.term, let session = tab.session else { return nil }
        self.terminal = terminal; self.session = session
        destination = URL(fileURLWithPath:args[i+1])
        report = ["schema":1,"os":ProcessInfo.processInfo.operatingSystemVersionString,
            "renderer":terminal.renderBackend,"gpu":terminal.renderDeviceName ?? "unavailable","screenMaximumHz":window.screen?.maximumFramesPerSecond ?? 0,
            "screenName":window.screen?.localizedName ?? "unavailable",
            "processEnteredUptime":Self.processEnteredAt,"scope":"isolated full app, local login shell, visible terminal"]
        session.sess.map { native in
            hb_session_set_tap(native,{ _,bytes,count,context in
                guard let bytes, let context else { return }
                Unmanaged<PerformanceRun>.fromOpaque(context).takeUnretainedValue().output(bytes,count:count)
            },Unmanaged.passUnretained(self).toOpaque())
        }
        deadline = Self.now+20
        let marker = "HB_READY_"+UUID().uuidString.replacingOccurrences(of:"-",with:"")
        watch([marker]); write("/usr/bin/printf '"+Self.octal(marker)+"\\n'\n")
        timer = Timer(timeInterval:0.01,repeats:true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer!,forMode:.common)
    }
    private static var now: Double { ProcessInfo.processInfo.systemUptime }
    private static func octal(_ value: String) -> String { value.utf8.map { String(format:"\\%03o",Int($0)) }.joined() }
    private func write(_ command: String) { command.withCString { hb_session_write(session.sess,$0,strlen($0)) } }
    private func watch(_ values: [String]) {
        markerLock.lock(); markers = values.map { Data($0.utf8) }; tail.removeAll(); markerLock.unlock()
    }
    /// Scan borrowed output without copying megabytes into Swift strings. The
    /// bounded tail handles a marker split across native PTY reads.
    private func output(_ bytes: UnsafePointer<CChar>, count: Int) {
        markerLock.lock(); defer { markerLock.unlock() }
        guard !markers.isEmpty else { return }
        let data = Data(bytesNoCopy:UnsafeMutableRawPointer(mutating:bytes),count:count,deallocator:.none)
        var boundary = tail; boundary.append(data.prefix(96))
        var events: [(String,Double)] = []
        for marker in markers where data.range(of:marker) != nil || boundary.range(of:marker) != nil {
            events.append((String(decoding:marker,as:UTF8.self),Self.now))
        }
        for event in events { markers.removeAll { $0 == Data(event.0.utf8) } }
        if count >= 96 { tail = Data(data.suffix(96)) }
        else { tail.append(data); tail = Data(tail.suffix(96)) }
        // The tap runs before feed. Queue the notification at the next native
        // read/feed boundary so the requested draw actually contains the marker.
        for (marker,time) in events {
            let arrival = MarkerArrival(run:self,marker:marker,time:time)
            hb_session_run_on_thread(session.sess,{ _,context in
                let arrival = Unmanaged<MarkerArrival>.fromOpaque(context!).takeRetainedValue()
                DispatchQueue.main.async { arrival.run?.seen(arrival.marker,at:arrival.time) }
            },Unmanaged.passRetained(arrival).toOpaque())
        }
    }
    private final class MarkerArrival {
        weak var run: PerformanceRun?
        let marker: String, time: Double
        init(run: PerformanceRun, marker: String, time: Double) { self.run = run; self.marker = marker; self.time = time }
    }
    private func seen(_ marker: String, at time: Double) {
        if marker.hasPrefix("HB_READY_") {
            let launched = Double(ProcessInfo.processInfo.environment["HARBOR_PERF_LAUNCH_UPTIME"] ?? "") ?? Self.processEnteredAt
            report["shellRoundTripMs"] = (time-launched)*1000
            report["launchUptime"] = launched
            waitingForSubmission = terminal.submittedFrames+1; phase = "ready-present"; deadline = Self.now+5; terminal.poke()
        } else if marker.hasPrefix("HB_START_") {
            workloadStart = time
        } else if marker.hasPrefix("HB_END_") {
            guard workloadStart > 0 else { finish(error:"Missing workload start marker"); return }
            report["catSeconds"] = time-workloadStart
            let bytes = (report["catBytes"] as? Int) ?? 0
            if workloadStart > 0 { report["catMiBPerSecond"] = Double(bytes)/(time-workloadStart)/1048576 }
            waitingForSubmission = terminal.submittedFrames+1; phase = "cat-present"; deadline = Self.now+5; terminal.poke()
        }
    }
    private func poll() {
        let now = Self.now
        if now > deadline, phase != "idle", phase != "share-gap" { finish(error:"Timed out in "+phase); return }
        if let serial = waitingForSubmission, let presented = terminal.frameStatistics?.firstPresentation(atOrAfter:serial) {
            waitingForSubmission = nil
            if phase == "ready-present" {
                report["screenMaximumHz"] = terminal.window?.screen?.maximumFramesPerSecond ?? 0
                report["screenName"] = terminal.window?.screen?.localizedName ?? "unavailable"
                let launch = report["launchUptime"] as? Double ?? Self.processEnteredAt
                report["launchToPresentedShellMs"] = (presented-launch)*1000
                phase = "idle"; deadline = now+3.0
            } else if phase == "cat-present" {
                let hz = Double(terminal.window?.screen?.maximumFramesPerSecond ?? 60)
                report["catPresentation"] = terminal.frameStatistics?.snapshot(targetHz:hz,since:workloadStart,until:presented)
                report["afterCatMemory"] = ProcessMemorySample.read()
                beginShare()
            } else if phase == "share-present" {
                shareSamples.append((presented-shareSentAt)*1000)
                if shareSamples.count >= 100 { finish() } else { phase = "share-gap"; deadline = now+0.02 }
            }
        }
        if phase == "idle", now >= deadline {
            report["idleMemory"] = ProcessMemorySample.read(); beginCat()
        } else if phase == "share-gap", now >= deadline { sendShareSample() }
        // A CPU-only/hidden session cannot establish actual display acceptance.
        if phase == "ready-present", terminal.frameStatistics == nil {
            waitingForSubmission = nil; report["presentationUnavailable"] = true
            phase = "idle"; deadline = now+3
        } else if phase == "cat-present", terminal.frameStatistics == nil {
            waitingForSubmission = nil; beginShare()
        }
    }
    private func beginCat() {
        guard let path = ProcessInfo.processInfo.environment["HARBOR_PERF_FIXTURE"],
              let attrs = try? FileManager.default.attributesOfItem(atPath:path), let bytes = attrs[.size] as? NSNumber else {
            finish(error:"Missing cat fixture"); return
        }
        let start = "HB_START_"+UUID().uuidString, end = "HB_END_"+UUID().uuidString
        watch([start,end]); phase = "cat"; deadline = Self.now+90
        report["catBytes"] = bytes.intValue*3
        let quoted = "'"+path.replacingOccurrences(of:"'",with:"'\\''")+"'"
        write("/usr/bin/printf '"+Self.octal(start)+"\\n'; /bin/cat "+quoted+" "+quoted+" "+quoted+"; /usr/bin/printf '"+Self.octal(end)+"\\n'\n")
    }
    private func beginShare() {
        // ShareService installs its own output tap. The probe's raw output
        // scanner has finished before attaching the genuine share engine.
        hb_session_set_tap(session.sess,nil,nil)
        let env = ProcessInfo.processInfo.environment
        guard let server = env["HARBOR_PERF_SHARE_SERVER"], let token = env["HARBOR_PERF_SHARE_TOKEN"],
              let key = env["HARBOR_PERF_SHARE_VK"].flatMap({ Data(base64Encoded:$0) }), key.count == 32,
              let device = env["HARBOR_PERF_SHARE_DEVICE"] else { report["shareStatus"] = "not configured"; finish(); return }
        let account = ShareService.Account(signedIn:{true},server:{server},token:{token},copyKey:{ output in output = Array(key); return true },deviceId:{device},deviceName:{"Performance probe"})
        let service = ShareService(account:account); sharing = service
        phase = "share-setup"; deadline = Self.now+30
        service.start(sess:session,title:"Performance probe",host:"local",mode:Int(HB_SHARE_COLLAB)) { [weak self] id,error in
            guard let self else { return }
            guard let id, error == nil else { self.finish(error:"Share setup failed"); return }
            self.shareID = id
            service.list { [weak self] items,error in
                guard let self else { return }
                guard let item = items?.first(where:{$0.shareId == id}), error == nil else { self.finish(error:"Share directory failed"); return }
                service.joinMember(id,item.metaB64) { [weak self] peer,error in
                    guard let self else { return }
                    guard let peer, error == nil else { self.finish(error:"Input peer failed"); return }; self.inputPeer = peer
                    service.joinMember(id,item.metaB64) { [weak self] peer,error in
                        guard let self else { return }
                        guard let peer, error == nil else { self.finish(error:"Output peer failed"); return }; self.outputPeer = peer
                        self.terminal.extVt = peer.vt
                        self.shareObserver = NotificationCenter.default.addObserver(forName:ShareService.nPeerEvent,object:nil,queue:.main) { [weak self] note in
                            guard let self, let source = note.object as? ShareService.PeerCtx,
                                  source === self.inputPeer || source === self.outputPeer else { return }
                            if source === self.outputPeer, let event = note.userInfo?["ev"] as? ShareService.ShareEv, event.type == HB_SH_EV_SNAPSHOT { self.peerSnapshotReady = true }
                            self.shareOutput()
                        }
                        self.phase = "share-join"; self.deadline = Self.now+15
                    }
                }
            }
        }
    }
    private func shareOutput() {
        guard let outputPeer else { return }
        terminal.poke()
        if phase == "share-join", peerSnapshotReady, outputPeer.joined, inputPeer?.joined == true, inputPeer?.perm == Int(HB_SHARE_COLLAB) {
            sendShareSample(); return
        }
        guard phase == "share-sample", let vt = outputPeer.vt else { return }
        var rows: Int32 = 0, cols: Int32 = 0
        hb_vt_lock(vt); hb_vt_size(vt,&rows,&cols)
        let text = hb_vt_get_text(vt,0,0,max(0,rows-1),cols,false)
        let found = text.map { String(cString:$0).contains(shareToken) } ?? false
        free(text); hb_vt_unlock(vt)
        if found {
            let now = Self.now
            guard terminal.frameStatistics != nil else { finish(error:"Share display measurement requires Metal presentation timestamps"); return }
            waitingForSubmission = terminal.submittedFrames+1; phase = "share-present"; deadline = now+5
        }
    }
    private func sendShareSample() {
        shareToken = "HB_LAT_"+UUID().uuidString
        phase = "share-sample"; shareSentAt = Self.now; deadline = Self.now+10
        if inputPeer?.input("/usr/bin/printf '"+Self.octal(shareToken)+"\\n'\n") != HB_OK { finish(error:"Shared input rejected") }
    }
    private func finish(error: String? = nil) {
        guard phase != "finished" else { return }; phase = "finished"; timer?.invalidate(); timer = nil
        hb_session_set_tap(session.sess,nil,nil)
        if let shareObserver { NotificationCenter.default.removeObserver(shareObserver) }
        terminal.extVt = nil
        if !shareSamples.isEmpty {
            let sorted = shareSamples.sorted()
            report["shareInputToOtherPeerPresentedMs"] = ["samples":sorted.count,"p50":sorted[sorted.count/2],"p95":sorted[min(sorted.count-1,Int(Double(sorted.count)*0.95))],"max":sorted.last!]
            report["shareScope"] = "two real WebSocket peers on this Mac through configured relay; encoded input API to other peer drawable presentation; not a cross-device same-city acceptance"
        }
        report["terminalDisplay"] = terminal.presentationDiagnostics
        if let waitingForSubmission { report["waitingForSubmission"] = waitingForSubmission }
        if let error { report["error"] = error }
        func saveAndExit() {
            do { let data = try JSONSerialization.data(withJSONObject:self.report,options:[.prettyPrinted,.sortedKeys]); try data.write(to:self.destination,options:.atomic) }
            catch { fputs("Could not write performance report\n",stderr); exit(2) }
            self.session.close(); exit(error == nil ? 0 : 1)
        }
        if let id = shareID, let sharing { sharing.stop(id) { result in
            self.report["shareCleanup"] = String(describing:result); saveAndExit()
        } } else { saveAndExit() }
    }
}

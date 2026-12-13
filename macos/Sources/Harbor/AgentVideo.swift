import AppKit
import HarborKit
import Metal
import QuartzCore

struct AgentPressure {
    private var baseline = Double.infinity
    private var lastOffset: Double?
    private var lastSourceTime: Double?
    private var start = 0.0
    private var samples = 0, delayed = 0, busy = 0

    mutating func observe(_ times: FramePacingStats.Times, presented: Double, offset: Double? = nil) -> UInt8? {
        guard let encode = times.encode, let receive = times.receive, presented >= receive else { return nil }
        // Discard a partial sample across source idle time, but keep transport stalls observable.
        let sourceTime = times.capture ?? encode
        if let lastSourceTime, sourceTime-lastSourceTime >= 0.5 {
            samples = 0; delayed = 0; busy = 0
        }
        lastSourceTime = sourceTime
        // Move the minimum transit time with the clocks, preserving any queue buildup.
        if let offset {
            if let previous = lastOffset { baseline += offset-previous }
            lastOffset = offset
        }
        let transit = receive-encode
        baseline = min(baseline,transit)
        if samples == 0 { start = presented }
        samples += 1
        if transit-baseline > 0.015 { delayed += 1 }
        if presented-receive > 0.060 { busy += 1 }
        guard presented-start >= 0.5 else { return nil }
        defer { samples = 0; delayed = 0; busy = 0 }
        return 0x10 | (delayed*10 >= samples ? 1 : 0) | (busy*10 >= samples ? 2 : 0)
    }
}

struct AgentVideoHeader {
    static let width = 1280, height = 720
    let serial: UInt64
    let x, y, w, h: Int
    var count: Int { w*h*4 }

    init?(_ data: Data, expected: UInt64) {
        guard data.count == 20, data.starts(with: "HAV1".utf8) else { return nil }
        func field(_ offset: Int) -> Int {
            data.withUnsafeBytes { Int(UInt16(littleEndian:$0.loadUnaligned(fromByteOffset:offset,as:UInt16.self))) }
        }
        serial = data.withUnsafeBytes { UInt64(littleEndian:$0.loadUnaligned(fromByteOffset:4,as:UInt64.self)) }
        x = field(12); y = field(14); w = field(16); h = field(18)
        guard serial == expected, serial > 0, w > 0, h > 0,
              x+w <= Self.width, y+h <= Self.height,
              serial != 1 || (w == Self.width && h == Self.height) else { return nil }
    }
}

final class AgentDecodedSequence {
    private let lock = NSLock()
    private var latest: UInt64 = 0

    func publish(_ serial: UInt64) {
        lock.lock(); defer { lock.unlock() }
        latest = serial
    }

    func superseded(_ serial: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return latest > serial
    }

    func shouldPresentPaired(_ serial: UInt64, flags: UInt8) -> Bool {
        // Binding and static refresh both require the keyframe even if decoding has advanced.
        flags & 1 != 0 || !superseded(serial)
    }
}

/// Explicit stdin viewer. No host connection or discovery runs in the normal app.
final class AgentVideo: NSObject, NSWindowDelegate {
    private let renderer: TerminalMetalRenderer
    private var texture: MTLTexture
    private let layer = CAMetalLayer()
    private let window: NSWindow
    private let screenID: CGDirectDisplayID
    private let screenKey = NSDeviceDescriptionKey("NSScreenNumber")
    private var pixels = Data()
    private var planes: AgentPlanes?
    private var received: UInt64 = 0
    private var decodedPictures = 0
    private var supersededPictures = 0
    private var skippedPictures = 0
    private var submitted = 0, completed = 0
    private var pacing: FramePacingStats
    private var times = FramePacingStats.Times()
    private var inFlight = [UInt64:FramePacingStats.Times]()
    private var validScreen = true
    private let verifyPattern = CommandLine.arguments.contains("--verify-pattern")
    private var ended = false
    private var dirty = CGRect.null
    private var retryScheduled = false
    private var presentationRetries = 0
    private var pendingRecoveries = [(UInt64,Double)]()
    private var recoveryMS = [Double]()
    private var recoveryPresentations = [Double]()
    private var liveTrace = [[Double]]()
    private var recoveryRequests = 0, rejectedPictures = 0
    private var refreshes = 0
    private var lastPresentedSource: UInt64 = 0
    private var pressure = AgentPressure()
    private let adaptive = ProcessInfo.processInfo.environment["HARBOR_VIDEO_ADAPT"] == "1" &&
        ProcessInfo.processInfo.environment["HARBOR_VIDEO_FEEDBACK"] == "1"
    private var status: Int32 = 1
    private var onClose: (() -> Void)?
    private var standalone = true
    var onPairedPresentation: ((UInt64,Double) -> Void)?

    static func pairedWindow(onClose: @escaping () -> Void) -> AgentVideo? {
        guard let screen = NSScreen.main, let viewer = AgentVideo(screen:screen) else { return nil }
        viewer.standalone = false
        viewer.layer.maximumDrawableCount = 2
        viewer.onClose = onClose
        return viewer
    }

    func display(_ image: CVPixelBuffer, serial: UInt64, timing: FramePacingStats.Times) {
        guard !standalone, onClose != nil, let planes = renderer.planes(image) else { stop(); return }
        self.planes = planes
        let w = CVPixelBufferGetWidth(image), h = CVPixelBufferGetHeight(image)
        if received == 0 { window.makeKeyAndOrderFront(nil) }
        show(Data(),width:w,height:h,serial:serial,timing:timing,damage:CGRect(x:0,y:0,width:w,height:h))
    }

    func dismiss() {
        guard !standalone else { return }
        onClose = nil
        dirty = .null
        window.delegate = nil
        window.close()
    }

    static func run() -> Int32 {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.finishLaunching()
        guard let screen = NSScreen.screens.first(where:{
            let id = $0.deviceDescription[.init("NSScreenNumber")] as? NSNumber
            return id.map { CGDisplayIsBuiltin($0.uint32Value) != 0 } ?? false
        }) ?? NSScreen.main, let viewer = AgentVideo(screen:screen) else { return 2 }
        viewer.window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps:true)
        DispatchQueue.global(qos:.userInteractive).async { viewer.consume() }
        app.run()
        return viewer.status
    }

    private init?(screen: NSScreen) {
        guard let number = screen.deviceDescription[.init("NSScreenNumber")] as? NSNumber,
        let renderer = TerminalMetalRenderer(),
        let texture = renderer.makeFramebufferTexture(width:1280,height:720) else { return nil }
        self.renderer = renderer
        let target = Int(ProcessInfo.processInfo.environment["HARBOR_VIDEO_TARGET_FPS"] ?? "") ?? 120
        pacing = FramePacingStats(targetFPS:max(1,min(target,240)),
                                 sourceVerified:CommandLine.arguments.contains("--verify-pattern"))
        self.texture = texture
        screenID = number.uint32Value
        let scale = screen.backingScaleFactor
        let rect = CGRect(x:screen.visibleFrame.midX-640/scale,y:screen.visibleFrame.midY-360/scale,
                          width:1280/scale,height:720/scale)
        window = NSWindow(contentRect:rect,styleMask:[.titled,.closable],backing:.buffered,defer:false)
        super.init()
        window.title = "Harbor Agent"
        window.delegate = self
        window.isReleasedWhenClosed = false
        renderer.configure(layer)
        if adaptive { layer.maximumDrawableCount = 2 }
        window.contentView?.layer = layer
        window.contentView?.wantsLayer = true
        renderer.onFramePresented = { [weak self] serial,time in self?.presented(serial,time) }
        print("Agent display=\(screenID) builtin=\(CGDisplayIsBuiltin(screenID)) maxHz=\(screen.maximumFramesPerSecond) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled)")
    }
    func windowWillClose(_ notification: Notification) { stop() }
    private func stop() {
        if !standalone {
            let callback = onClose
            onClose = nil
            callback?()
            return
        }
        NSApp.stop(nil)
        if let event = NSEvent.otherEvent(with:.applicationDefined,location:.zero,modifierFlags:[],
            timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:0,context:nil,subtype:0,data1:0,data2:0) {
            NSApp.postEvent(event,atStart:false)
        }
    }

    private func consume() {
        let input = FileHandle.standardInput
        func read(_ count: Int) throws -> Data {
            var data = Data()
            while data.count < count, let more = try input.read(upToCount:count-data.count), !more.isEmpty {
                data.append(more)
            }
            return data
        }
        do {
            var decoder = try AgentRawDecoder(read:read)
            decoder.adaptive = adaptive
            decoder.allowDisposableSkip = ProcessInfo.processInfo.environment["HARBOR_TEST_QUIC_EXPIRY"] == "1"
            if ProcessInfo.processInfo.environment["HARBOR_VIDEO_FEEDBACK"] == "1" {
                let socket = input.fileDescriptor
                var enabled: Int32 = 1
                guard setsockopt(socket,SOL_SOCKET,SO_NOSIGPIPE,&enabled,socklen_t(MemoryLayout.size(ofValue:enabled))) == 0
                    else { throw CocoaError(.fileWriteUnknown) }
                decoder.requestIDR = {
                    var byte: UInt8 = 1
                    guard send(socket,&byte,1,MSG_DONTWAIT) == 1 else { throw CocoaError(.fileWriteUnknown) }
                }
            }
            let slots = DispatchSemaphore(value:2)
            let latest = AgentDecodedSequence()
            // This worker lives for the entire stream. Drain temporary Foundation
            // objects per picture while retaining the decoder's output for Metal.
            while let damage = try autoreleasepool(invoking: { try decoder.next(verify:verifyPattern) }) {
                let (width,height,seq) = (decoder.width,decoder.height,decoder.serial)
                let (pixels,timing,fps,image) = (decoder.pixels,decoder.times,decoder.fps,decoder.image)
                if adaptive && image != nil { latest.publish(seq) }
                slots.wait()
                let (start,requests,rejected) = (decoder.recoveryStart,decoder.requests,decoder.rejectedPictures)
                let refreshed = decoder.refreshes
                let skipped = decoder.skippedPictures
                DispatchQueue.main.async {
                    defer { slots.signal() }
                    self.skippedPictures = skipped
                    self.refreshes = refreshed
                    if image != nil { self.decodedPictures += 1 }
                    if let start { self.pendingRecoveries.append((seq,start)) }
                    self.recoveryRequests = requests
                    self.rejectedPictures = rejected
                    if self.received == 0, let fps {
                        self.pacing = FramePacingStats(targetFPS:fps,sourceVerified:self.verifyPattern)
                    }
                    if let image {
                        if self.adaptive && latest.superseded(seq) {
                            self.supersededPictures += 1
                            return
                        }
                        guard let planes = self.renderer.planes(image) else { self.stop(); return }
                        self.planes = planes
                    }
                    self.show(pixels,width:width,height:height,serial:seq,timing:timing,damage:damage)
                }
            }
            DispatchQueue.main.async {
                self.ended = true
                self.finishIfReady()
                DispatchQueue.main.asyncAfter(deadline:.now()+2) {
                    print("Agent timeout received=\(self.received) submitted=\(self.submitted) completed=\(self.completed)")
                    self.stop()
                }
            }
        } catch {
            let cause = error as NSError
            DispatchQueue.main.async {
                print("Invalid Agent video stream after \(self.received) (\(cause.domain) \(cause.code))")
                self.stop()
            }
        }
    }

    private func show(_ pixels: Data, width: Int, height: Int, serial: UInt64,
                      timing: FramePacingStats.Times, damage: CGRect) {
        if width != texture.width || height != texture.height {
            guard let next = renderer.makeFramebufferTexture(width:width,height:height) else {
                stop()
                return
            }
            texture = next
            dirty = .null
            let scale = window.backingScaleFactor
            let size = CGSize(width:CGFloat(width)/scale,height:CGFloat(height)/scale)
            let center = CGPoint(x:window.frame.midX,y:window.frame.midY)
            var frame = window.frameRect(forContentRect:CGRect(origin:.zero,size:size))
            frame.origin = CGPoint(x:center.x-frame.width/2,y:center.y-frame.height/2)
            window.setFrame(frame,display:true)
        }
        self.pixels = pixels
        received = serial
        presentationRetries = 0
        times = timing
        dirty = dirty.union(damage)
        draw()
    }

    static func matchesPattern(_ pixels: Data, serial: UInt64) -> Bool {
        guard serial > 0, serial <= 65535, pixels.count == 1280*720*4 else { return false }
        let phase = (Int(serial)-1)%512
        let left = 64 + min(phase,512-phase)*4
        return pixels.withUnsafeBytes { data in
            var decoded = 0
            for bit in 0..<16 {
                let offset = (360*1280+left+8*bit+4)*4
                let color = UInt32(littleEndian:data.loadUnaligned(fromByteOffset:offset,as:UInt32.self))
                if color == 0xfff6dd96 { decoded |= 1 << bit }
                else if color != 0xff38bda4 { return false }
            }
            return decoded == Int(serial)
        }
    }

    private func draw() {
        guard !dirty.isNull else { return }
        let size = window.contentView!.bounds.size
        let rect = CGRect(origin:.zero,size:size)
        let paint = planes.map { TerminalPaint.nv12($0,rect) } ?? .image(texture,rect)
        if pixels.isEmpty || pixels.withUnsafeBytes({ renderer.uploadFramebuffer($0.baseAddress!,stride:texture.width*4,to:texture,region:dirty) }),
           renderer.draw([paint],background:Theme.RGBA(0),
                         size:size,scale:window.backingScaleFactor,layer:layer,serial:received) {
            submitted += 1
            times.submit = CACurrentMediaTime()
            inFlight[received] = times
            dirty = .null
            pixels = Data()
        } else if !retryScheduled {
            retryScheduled = true
            DispatchQueue.main.asyncAfter(deadline:.now()+0.002) { [weak self] in
                self?.retryScheduled = false
                self?.draw()
            }
        }
    }

    private func presented(_ serial: UInt64, _ time: Double) {
        guard standalone || onClose != nil else { return }
        onPairedPresentation?(serial,time)
        completed += 1
        defer { finishIfReady() }
        let timing = inFlight.removeValue(forKey:serial) ?? .init()
        // A drawable can be skipped during window creation. A static source
        // will never send another update to replace it.
        if time <= 0, received == serial, presentationRetries < 3 {
            presentationRetries += 1
            dirty = CGRect(x:0,y:0,width:texture.width,height:texture.height)
            draw()
            return
        }
        // Recovery includes presentations during the FPS warm-up period.
        if time.isFinite && time > 0 {
            guard serial > lastPresentedSource else { return }
            lastPresentedSource = serial
            if standalone, adaptive, var signal = pressure.observe(timing,presented:time) {
                _ = send(STDIN_FILENO,&signal,1,MSG_DONTWAIT)
            }
            while let (seq,start) = pendingRecoveries.first, seq <= serial {
                recoveryMS.append((time-start)*1000)
                recoveryPresentations.append(time)
                pendingRecoveries.removeFirst()
            }
        }
        if pacing.record(serial:serial,at:time,times:timing) {
            if standalone, adaptive, verifyPattern, let captured = timing.capture,
               let encoded = timing.encode, let received = timing.receive, let decoded = timing.decode,
               liveTrace.count < 7200 {
                liveTrace.append([captured,encoded,received,decoded,time])
            }
            validScreen = validScreen && (window.screen?.deviceDescription[screenKey] as? NSNumber)?.uint32Value == screenID &&
                window.screen?.frame.contains(window.frame) == true && window.occlusionState.contains(.visible)
        }
    }

    private func finishIfReady() {
        guard ended, dirty.isNull, completed == submitted else { return }
        let report = pacing.report(through:received)
        print("Agent received=\(received) submitted=\(submitted) shown=\(report.shown) measured=\(report.measured) seconds=\(report.seconds) fps=\(report.fps) visible=\(validScreen)")
        if let json = try? report.json() { print(json) }
        if ProcessInfo.processInfo.environment["HARBOR_VIDEO_JSON"] == "1" {
            let metadata: [String:Any] = [
                "received":received,"submitted":submitted,"builtin":CGDisplayIsBuiltin(screenID) != 0,
                "refreshes":refreshes,"decodedPictures":decodedPictures,
                "skippedPictures":skippedPictures,
                "supersededPictures":supersededPictures,
                "idrRequests":recoveryRequests,"rejectedPictures":rejectedPictures,
                "recoveryMS":recoveryMS,"recoveryPresentations":recoveryPresentations,
                "liveTrace":liveTrace,
                "pendingRecoveries":pendingRecoveries.count,
                "displayID":screenID,"visible":validScreen,
                "lowPower":ProcessInfo.processInfo.isLowPowerModeEnabled,
                "maxHz":window.screen?.maximumFramesPerSecond ?? 0,
                "width":texture.width,"height":texture.height
            ]
            if let bytes = try? JSONSerialization.data(withJSONObject:metadata) {
                print(String(decoding:bytes,as:UTF8.self))
            }
        }
        status = report.shown > 0 && validScreen ? 0 : 1
        stop()
    }
}

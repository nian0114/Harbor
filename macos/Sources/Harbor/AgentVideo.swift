import AppKit
import HarborKit
import Metal
import QuartzCore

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

/// Explicit stdin viewer. No host connection or discovery runs in the normal app.
final class AgentVideo: NSObject, NSWindowDelegate {
    private let renderer: TerminalMetalRenderer
    private let texture: MTLTexture
    private let layer = CAMetalLayer()
    private let window: NSWindow
    private let screenID: CGDirectDisplayID
    private let screenKey = NSDeviceDescriptionKey("NSScreenNumber")
    private var pixels = Data(count:1280*720*4)
    private var received: UInt64 = 0
    private var submitted = 0, completed = 0
    private var pacing: FramePacingStats
    private var times = FramePacingStats.Times()
    private var inFlight = [UInt64:FramePacingStats.Times]()
    private var validScreen = true
    private let verifyPattern = CommandLine.arguments.contains("--verify-pattern")
    private var ended = false
    private var dirty = CGRect.null
    private var retryScheduled = false
    private var status: Int32 = 1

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
        window.contentView?.layer = layer
        window.contentView?.wantsLayer = true
        renderer.onFramePresented = { [weak self] serial,time in self?.presented(serial,time) }
        print("Agent display=\(screenID) builtin=\(CGDisplayIsBuiltin(screenID)) maxHz=\(screen.maximumFramesPerSecond) lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled)")
    }
    func windowWillClose(_ notification: Notification) { stop() }
    private func stop() {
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
        var serial: UInt64 = 1
        do {
            while true {
                let data = try read(20)
                if data.isEmpty && serial > 1 { break }
                guard let header = AgentVideoHeader(data,expected:serial) else { throw CocoaError(.fileReadCorruptFile) }
                let body = try read(header.count)
                guard body.count == header.count else { throw CocoaError(.fileReadCorruptFile) }
                // Bound queued data to one delta; never discard a dependency.
                let arrival = CACurrentMediaTime()
                try DispatchQueue.main.sync { try self.show(header,body,arrival:arrival) }
                serial += 1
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
            DispatchQueue.main.async { print("Invalid Agent video stream"); self.stop() }
        }
    }

    private func show(_ header: AgentVideoHeader, _ body: Data, arrival: Double) throws {
        pixels.withUnsafeMutableBytes { dst in
            body.withUnsafeBytes { src in
                for row in 0..<header.h {
                    let offset = ((header.y+row)*1280+header.x)*4
                    memcpy(dst.baseAddress!+offset,src.baseAddress!+row*header.w*4,header.w*4)
                }
            }
        }
        if verifyPattern && !Self.matchesPattern(pixels,serial:header.serial) {
            throw CocoaError(.fileReadCorruptFile)
        }
        received = header.serial
        times = FramePacingStats.Times(receive:arrival,decode:CACurrentMediaTime())
        dirty = dirty.union(CGRect(x:header.x,y:header.y,width:header.w,height:header.h))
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
        if pixels.withUnsafeBytes({ renderer.uploadFramebuffer($0.baseAddress!,stride:5120,to:texture,region:dirty) }),
           renderer.draw([.image(texture,CGRect(origin:.zero,size:size))],background:Theme.RGBA(0),
                         size:size,scale:window.backingScaleFactor,layer:layer,serial:received) {
            submitted += 1
            times.submit = CACurrentMediaTime()
            inFlight[received] = times
            dirty = .null
        } else if !retryScheduled {
            retryScheduled = true
            DispatchQueue.main.asyncAfter(deadline:.now()+0.002) { [weak self] in
                self?.retryScheduled = false
                self?.draw()
            }
        }
    }

    private func presented(_ serial: UInt64, _ time: Double) {
        completed += 1
        defer { finishIfReady() }
        let timing = inFlight.removeValue(forKey:serial) ?? .init()
        if pacing.record(serial:serial,at:time,times:timing) {
            validScreen = validScreen && (window.screen?.deviceDescription[screenKey] as? NSNumber)?.uint32Value == screenID &&
                window.screen?.frame.contains(window.frame) == true && window.occlusionState.contains(.visible)
        }
    }

    private func finishIfReady() {
        guard ended, dirty.isNull, completed == submitted else { return }
        let report = pacing.report(through:received)
        print("Agent received=\(received) submitted=\(submitted) shown=\(report.shown) measured=\(report.measured) seconds=\(report.seconds) fps=\(report.fps) visible=\(validScreen)")
        if let json = try? report.json() { print(json) }
        status = report.shown > 0 && validScreen ? 0 : 1
        stop()
    }
}

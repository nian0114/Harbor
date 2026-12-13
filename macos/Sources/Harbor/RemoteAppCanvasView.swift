import AppKit
import Metal
import HarborKit
import QuartzCore
#if DEBUG
import CHarbor

final class NativeRailSample {
    struct Report: Encodable {
        let macResources: [MarkerResources.Sample]
        let pacing: FramePacingStats.Report
        let firstMarker, lastMarker: UInt32?
        let unreadable, duplicates: Int
    }
    private var pacing: FramePacingStats
    private var resources = MarkerResources()
    private var resourceTimer: Timer?
    weak var session: RdSession?
    private var firstMarker, lastMarker, previous: UInt32?
    private var unreadable = 0, duplicates = 0
    private var armed = false
    init?(target: Int?) {
        guard let target, [60,120].contains(target) else { return nil }
        pacing = FramePacingStats(targetFPS:target,sourceVerified:true)
    }
    func inspect(_ texture: MTLTexture, x: Int, y: Int, command: MTLCommandBuffer) -> (Double) -> Void {
        let stride = 128*4, length = stride*32
        guard x >= 0, y >= 0, x+128 <= texture.width, y+32 <= texture.height,
              let buffer = texture.device.makeBuffer(length:length,options:.storageModeShared),
              let blit = command.makeBlitCommandEncoder() else { return { self.presented(nil,at:$0) } }
        blit.copy(from:texture,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:x,y:y,z:0),
                  sourceSize:MTLSize(width:128,height:32,depth:1),to:buffer,destinationOffset:0,
                  destinationBytesPerRow:stride,destinationBytesPerImage:length)
        blit.endEncoding()
        return { time in
            var value: UInt32 = 0
            let valid = hb_marker_read(buffer.contents().assumingMemoryBound(to:UInt8.self),length,stride,&value)
            self.presented(valid ? value : nil,at:time)
        }
    }
    func presented(_ marker: UInt32?, at time: Double) {
        guard time > 0 else { return }
        if !armed {
            armed = marker == UInt32.max
            return
        }
        if previous == nil && marker == UInt32.max { return }
        guard let marker else { unreadable += 1; return }
        if marker == previous { duplicates += 1; return }
        if let previous, marker < previous {
            pacing.record(serial:UInt64(marker),at:time)
            return
        }
        previous = marker
        if pacing.record(serial:UInt64(marker),at:time) {
            resources.observe(at:time,rdpBytes:session?.rd.map { hb_rd_rdp_received($0) },session:session)
            if firstMarker == nil {
                firstMarker = marker
                let timer = Timer(timeInterval:0.5,repeats:true) { [weak self] _ in
                    guard let self else { return }
                    self.resources.observe(at:CACurrentMediaTime(),rdpBytes:self.session?.rd.map { hb_rd_rdp_received($0) },session:self.session)
                }
                resourceTimer = timer
                RunLoop.main.add(timer,forMode:.common)
            }
            lastMarker = marker
        }
    }
    var report: Report {
        Report(macResources:resources.samples,pacing:pacing.report,firstMarker:firstMarker,lastMarker:lastMarker,
               unreadable:unreadable,duplicates:duplicates)
    }
    deinit {
        resourceTimer?.invalidate()
        if armed, let data = try? JSONEncoder().encode(report) {
            print("Native RAIL marker " + String(decoding:data,as:UTF8.self))
        }
    }
}
#endif

/// Reuses the desktop input adapter, but owns no desktop-sized CPU bitmap.
/// The server draws its own non-client area into the borderless native window.
final class RemoteAppCanvasView: RdCanvasView {
    let source: RemoteAppFramebuffer
    var state: RemoteAppWindowState { didSet { regionSize = nil; needsDisplay = true } }
    private var regionSize: CGSize?
    private var regions: [CGRect] = []
    var onShapeChange: (() -> Void)?
    private var partialShape = false
    private var routingPending = true
    var needsMouseTracking: Bool { partialShape || routingPending }
    private(set) var surface: MTLTexture?
    #if DEBUG
    var nativeSample = NativeRailSample(target:ProcessInfo.processInfo.environment["HARBOR_RAIL_MARKER_FPS"].flatMap(Int.init))
    #endif
    private var pending: (bytes:Data,width:Int,height:Int)?
    private var awaitingDraw = false
    private var coalescedUpdates = 0
    private var deferredUploads = 0
    private var repeatedDraws = 0
    private var lastSubmission: CFTimeInterval = 0

    private(set) var lastUploadRegion: CGRect?
    func receiveSurface(_ bytes: UnsafeRawPointer, width: Int, height: Int, damage: CGRect? = nil) {
        guard (1...8192).contains(width), (1...8192).contains(height), width*height <= 16777216 else { return }
        missedPresentations = 0
        if awaitingDraw { coalescedUpdates += 1 }
        awaitingDraw = true
        // A deferred snapshot may include changes absent from the new damage.
        let region = pending == nil ? damage : nil
        pending = nil
        if !upload(bytes,width:width,height:height,damage:region) {
            deferredUploads += 1
            pending = (Data(bytes:bytes,count:width*height*4),width,height)
        }
        // Sparse interactive updates need not wait another AppKit display pass.
        // Keep bursts inside one refresh interval coalesced.
        if pending == nil, !needsDisplay, let window, window.isKeyWindow,
           window.occlusionState.contains(.visible), let screen = window.screen,
           CACurrentMediaTime()-lastSubmission >= 1.0/Double(max(1,screen.maximumFramesPerSecond)) {
            updateLayer()
        } else {
            needsDisplay = true
        }
    }
    private func upload(_ bytes: UnsafeRawPointer, width: Int, height: Int, damage: CGRect? = nil) -> Bool {
        let reuse = surface?.width == width && surface?.height == height
        let region = (reuse ? damage : nil) ?? CGRect(x:0,y:0,width:width,height:height)
        guard let texture = reuse ? surface : renderer.makeFramebufferTexture(width:width,height:height),
              renderer.uploadFramebuffer(bytes,stride:width*4,to:texture,region:region) else { return false }
        lastUploadRegion = region
        surface = texture
        if !reuse {
            regionSize = nil
            updateMouseRouting(screen:NSEvent.mouseLocation,buttons:NSEvent.pressedMouseButtons)
        }
        return true
    }

    private func refreshRegions() {
        let size = (surface ?? source.texture).map { CGSize(width:$0.width,height:$0.height) } ?? .zero
        guard regionSize != size else { return }
        regionSize = size
        regions = state.paintRegions(framebuffer:size,independent:surface != nil)
        let full = CGRect(x:0,y:0,width:state.width,height:state.height)
        partialShape = !regions.isEmpty && !regions.contains(full)
        routingPending = true
        onShapeChange?()
    }

    func updateMouseRouting(screen: CGPoint, buttons: Int) {
        guard let window else { return }
        refreshRegions()
        // Keep the current recipient until AppKit has delivered mouse-up.
        guard buttons == 0, !hasPressedPointerButtons else { return }
        routingPending = false
        let local = convert(window.convertPoint(fromScreen:screen),from:nil)
        let ignore = regions.isEmpty || (partialShape && fbPoint(local) == nil)
        if window.ignoresMouseEvents != ignore { window.ignoresMouseEvents = ignore }
    }
    private let renderer: TerminalMetalRenderer
    #if DEBUG
    var inspectDrawable: ((MTLCommandBuffer, MTLTexture) -> (CFTimeInterval) -> Void)?
    #endif
    private var enhanced: (planes:AgentPlanes,serial:UInt64)?
    private var pendingAgent: (planes:AgentPlanes,serial:UInt64)?
    private var agentGeneration: UInt64 = 0
    private var waitingForPresentation = false
    private var nativeDrawableCount: Int?
    func displayAgent(_ image: CVPixelBuffer, serial: UInt64, first: Bool,
                      presented: @escaping (UInt64,Double) -> Void) -> Bool {
        guard serial > 0, surface != nil || source.texture != nil else { return false }
        guard let planes = renderer.planes(image) else { return false }
        if waitingForPresentation {
            // The source may go idle before the first drawable is presented.
            pendingAgent = (planes,serial)
            return true
        }
        enhanced = (planes,serial)
        if first {
            if let layer = imageLayer as? CAMetalLayer, nativeDrawableCount == nil {
                nativeDrawableCount = layer.maximumDrawableCount
                layer.maximumDrawableCount = 2
            }
            waitingForPresentation = true
            missedPresentations = 0
            renderer.onFramePresented = { [weak self, generation = agentGeneration] seq,time in
                guard let self, self.agentGeneration == generation, self.enhanced != nil, seq > 0, time > 0 else { return }
                self.waitingForPresentation = false
                presented(seq,time)
                if self.agentGeneration == generation, let latest = self.pendingAgent {
                    self.pendingAgent = nil
                    self.enhanced = latest
                    self.updateLayer()
                }
            }
        }
        updateLayer()
        return true
    }
    func restoreNative(onPresented: ((Double) -> Void)? = nil) {
        guard enhanced != nil else { return }
        agentGeneration &+= 1
        if let nativeDrawableCount {
            (imageLayer as? CAMetalLayer)?.maximumDrawableCount = nativeDrawableCount
            self.nativeDrawableCount = nil
        }
        pendingAgent = nil
        enhanced = nil
        waitingForPresentation = false
        renderer.onFramePresented = nil
        if let onPresented {
            var reported = false
            renderer.onFramePresented = { [weak self, generation = agentGeneration] serial,time in
                guard let self, self.agentGeneration == generation, self.enhanced == nil, serial == 0, time > 0, !reported else { return }
                reported = true
                self.renderer.onFramePresented = nil
                onPresented(time)
            }
        }
        needsDisplay = true
        if window != nil { updateLayer() }
    }
    private var sample: FramePacingStats?
    func beginPacingSample(targetFPS: Int) {
        sample = FramePacingStats(targetFPS:targetFPS,sourceVerified:false)
        let start = CACurrentMediaTime()
        renderer.onFramePresented = { [weak self] _, time in
            if time >= start { self?.sample?.record(serial:nil,at:time) }
        }
    }
    func endPacingSample() -> FramePacingStats.Report? {
        renderer.onFramePresented = nil
        defer { sample = nil }
        return sample?.report
    }
    var presentedFrames: Int { renderer.presentationDiagnostics["presented"] as? Int ?? 0 }
    var presentationDiagnostics: [String:Any] {
        var result = renderer.presentationDiagnostics
        result["coalescedUpdates"] = coalescedUpdates
        result["deferredUploads"] = deferredUploads
        result["repeatedDraws"] = repeatedDraws
        result["awaitingDraw"] = awaitingDraw ? 1 : 0
        return result
    }
    private var retryScheduled = false
    private var missedPresentations = 0
    func redisplayAfterVisibilityChange() {
        missedPresentations = 0
        needsDisplay = true
    }

    init?(source: RemoteAppFramebuffer, state: RemoteAppWindowState) {
        guard let renderer = TerminalMetalRenderer() else { return nil }
        self.source = source; self.state = state; self.renderer = renderer
        super.init(frame:CGRect(x:0,y:0,width:state.width,height:state.height),composited:true)
        renderer.onPresentation = { [weak self] shown in
            guard let self else { return }
            if shown { self.missedPresentations = 0; return }
            guard self.waitingForPresentation || self.window?.occlusionState.contains(.visible) == true,
                  self.source.session != nil, self.missedPresentations < 8 else { return }
            self.missedPresentations += 1
            self.retryDisplay()
        }
        guard let gpu = imageLayer as? CAMetalLayer else { return nil }
        renderer.configure(gpu); gpu.isOpaque = false; gpu.backgroundColor = NSColor.clear.cgColor
        layer?.backgroundColor = NSColor.clear.cgColor
        frameCornerRadius = 0
        setAccessibilityLabel(state.title)
        setAccessibilityIdentifier("remote-app-input")
    }
    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // NOACTIVATE menus/tooltips remain non-key while their owner is key.
        trackingAreas.forEach { removeTrackingArea($0) }
        addTrackingArea(NSTrackingArea(rect:bounds,options:[.mouseMoved,.mouseEnteredAndExited,.activeInActiveApp,.inVisibleRect],owner:self,userInfo:nil))
    }

    override func drawRect() -> (x: Double, y: Double, w: Double, h: Double) {
        (0,0,Double(bounds.width),Double(bounds.height))
    }
    override func fbPoint(_ p: NSPoint) -> (Int, Int)? {
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        refreshRegions()
        let point = CGPoint(x:p.x/bounds.width*CGFloat(state.width),y:p.y/bounds.height*CGFloat(state.height))
        guard regions.contains(where:{ $0.contains(point) }) else { return nil }
        return (state.x+Int(point.x),state.y+Int(point.y))
    }
    override func updateLayer() {
        guard let gpu = imageLayer as? CAMetalLayer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        gpu.frame = bounds; gpu.cornerRadius = 0
        CATransaction.commit()
        guard bounds.width > 0, bounds.height > 0, state.width > 0, state.height > 0 else { return }
        if let frame = pending {
            if frame.bytes.withUnsafeBytes({ upload($0.baseAddress!,width:frame.width,height:frame.height) }) {
                pending = nil
            } else { retryDisplay(); return }
        }
        guard let texture = surface ?? source.prepare() else {
            if source.needsRetry { retryDisplay() }
            return // Wait for FRAME/RESIZE; no drawable loop before any pixels.
        }
        let sx = bounds.width/CGFloat(state.width), sy = bounds.height/CGFloat(state.height)
        if regionSize != CGSize(width:texture.width,height:texture.height) {
            updateMouseRouting(screen:NSEvent.mouseLocation,buttons:NSEvent.pressedMouseButtons)
        }
        let scale = CGAffineTransform(scaleX:CGFloat(texture.width)/CGFloat(state.width),y:CGFloat(texture.height)/CGFloat(state.height))
        let paints: [TerminalPaint] = regions.map { r in
            if let enhanced {
                let uv = r.applying(CGAffineTransform(scaleX:1/CGFloat(state.width),y:1/CGFloat(state.height)))
                return .nv12Region(enhanced.planes,CGRect(x:r.minX*sx,y:r.minY*sy,width:r.width*sx,height:r.height*sy),uv:uv)
            }
            let crop = surface == nil ? r.offsetBy(dx:CGFloat(state.x),dy:CGFloat(state.y)) : r.applying(scale)
            return .imageRegion(texture,CGRect(x:r.minX*sx,y:r.minY*sy,width:r.width*sx,height:r.height*sy),source:crop)
        }
        // Failed drawable acquisition or upload backpressure retains damage.
        #if DEBUG
        renderer.inspectFrame = inspectDrawable
        if enhanced == nil, let nativeSample {
            nativeSample.session = source.session
            let x = surface == nil ? Int(state.x) : 0
            let y = surface == nil ? Int(state.y) : 0
            let hd = surface == nil ? state.width == 1920 && state.height == 1080 :
                texture.width == 1920 && texture.height == 1080
            let marker = CGRect(x:64,y:64,width:128,height:32)
            let visible = regions.contains { $0.contains(surface == nil ? marker : marker.applying(scale.inverted())) }
            renderer.inspectFrame = { command,_ in
                guard hd && visible else { return { nativeSample.presented(nil,at:$0) } }
                return nativeSample.inspect(texture,x:x+64,y:y+64,command:command)
            }
        }
        #endif
        let submitted = renderer.draw(paints,background:Theme.RGBA(0,0),size:bounds.size,scale:window?.backingScaleFactor ?? 1,layer:gpu,serial:enhanced?.serial ?? 0)
        #if DEBUG
        renderer.inspectFrame = nil
        #endif
        if submitted && surface != nil {
            lastSubmission = CACurrentMediaTime()
            if !awaitingDraw { repeatedDraws += 1 }
            awaitingDraw = false
        }
        if !submitted || (surface == nil && source.hasPendingDamage) {
            retryDisplay()
        }
    }
    private func retryDisplay() {
        guard !retryScheduled, window != nil, source.session != nil else { return }
        retryScheduled = true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.016) { [weak self] in
            guard let self else { return }; self.retryScheduled = false
            if self.window != nil, self.source.session != nil {
                if self.waitingForPresentation { self.updateLayer() }
                else { self.needsDisplay = true }
            }
        }
    }
    override func draw(_ dirty: NSRect) { updateLayer() }
}

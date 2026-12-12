import AppKit
import HarborKit
import QuartzCore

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

    private func refreshRegions() {
        let size = source.texture.map { CGSize(width:$0.width,height:$0.height) } ?? .zero
        guard regionSize != size else { return }
        regionSize = size
        regions = state.paintRegions(framebuffer:size)
        let full = CGRect(x:0,y:0,width:state.width,height:state.height)
        partialShape = !regions.isEmpty && !regions.contains(full)
        routingPending = true
        onShapeChange?()
    }

    func updateMouseRouting(screen: CGPoint, buttons: Int) {
        guard let window else { return }
        refreshRegions()
        // Keep the current recipient until AppKit has delivered mouse-up.
        guard buttons == 0 else { return }
        routingPending = false
        let local = convert(window.convertPoint(fromScreen:screen),from:nil)
        let ignore = regions.isEmpty || (partialShape && fbPoint(local) == nil)
        if window.ignoresMouseEvents != ignore { window.ignoresMouseEvents = ignore }
    }
    private let renderer: TerminalMetalRenderer
    private var retryScheduled = false

    init?(source: RemoteAppFramebuffer, state: RemoteAppWindowState) {
        guard let renderer = TerminalMetalRenderer() else { return nil }
        self.source = source; self.state = state; self.renderer = renderer
        super.init(frame:CGRect(x:0,y:0,width:state.width,height:state.height),composited:true)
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
        guard let texture = source.prepare() else {
            if source.needsRetry { retryDisplay() }
            return // Wait for FRAME/RESIZE; no drawable loop before any pixels.
        }
        let sx = bounds.width/CGFloat(state.width), sy = bounds.height/CGFloat(state.height)
        if regionSize != CGSize(width:texture.width,height:texture.height) {
            updateMouseRouting(screen:NSEvent.mouseLocation,buttons:NSEvent.pressedMouseButtons)
        }
        let paints: [TerminalPaint] = regions.map { r in
                .imageRegion(texture,CGRect(x:r.minX*sx,y:r.minY*sy,width:r.width*sx,height:r.height*sy),
                             source:r.offsetBy(dx:CGFloat(state.x),dy:CGFloat(state.y)))
        }
        // Failed drawable acquisition or upload backpressure retains damage.
        if !renderer.draw(paints,background:Theme.RGBA(0,0),size:bounds.size,scale:window?.backingScaleFactor ?? 1,layer:gpu) || source.hasPendingDamage {
            retryDisplay()
        }
    }
    private func retryDisplay() {
        guard !retryScheduled, window != nil, source.session != nil else { return }
        retryScheduled = true
        DispatchQueue.main.asyncAfter(deadline:.now()+0.016) { [weak self] in
            guard let self else { return }; self.retryScheduled = false
            if self.window != nil, self.source.session != nil { self.needsDisplay = true }
        }
    }
    override func draw(_ dirty: NSRect) { updateLayer() }
}

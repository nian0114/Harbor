import AppKit
import QuartzCore
import CoreVideo

/// Coalesces VT notifications at the display's cadence. Stopped after the first
/// clean tick, and whenever the terminal leaves its window or becomes hidden.
final class TerminalDisplayClock: NSObject {
    private weak var view: NSView?
    private let tick: () -> Void
    private var modern: AnyObject?
    private var legacy: CVDisplayLink?
    private var fallback: Timer?
    private let lock = NSLock()
    private var queued = false
    init(view: NSView, tick: @escaping () -> Void) {
        self.view = view; self.tick = tick
        super.init()
        if #available(macOS 14.0, *) {
            let link = view.displayLink(target: self, selector: #selector(displayTick(_:)))
            let hz = Float(view.window?.screen?.maximumFramesPerSecond ?? 60)
            link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60,hz), maximum: hz, preferred: hz)
            link.add(to: .main, forMode: .common); modern = link
        } else {
            var link: CVDisplayLink?
            let display = (view.window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
            guard CVDisplayLinkCreateWithCGDisplay(display, &link) == kCVReturnSuccess, let link else { startFallback(); return }
            legacy = link
            CVDisplayLinkSetOutputCallback(link, { _,_,_,_,_,context in
                let clock = Unmanaged<TerminalDisplayClock>.fromOpaque(context!).takeUnretainedValue()
                clock.lock.lock()
                if clock.queued { clock.lock.unlock(); return kCVReturnSuccess }
                clock.queued = true; clock.lock.unlock()
                DispatchQueue.main.async { [weak clock] in
                    guard let clock else { return }
                    clock.lock.lock(); clock.queued = false; clock.lock.unlock()
                    if clock.legacy != nil { clock.fire() }
                }
                return kCVReturnSuccess
            }, Unmanaged.passUnretained(self).toOpaque())
            if CVDisplayLinkStart(link) != kCVReturnSuccess { legacy = nil; startFallback() }
        }
    }
    private func startFallback() {
        let hz = max(1,view?.window?.screen?.maximumFramesPerSecond ?? 60)
        let timer = Timer(timeInterval:1/Double(hz),repeats:true) { [weak self] _ in self?.fire() }
        fallback = timer; RunLoop.main.add(timer,forMode:.common)
    }
    @available(macOS 14.0, *)
    @objc private func displayTick(_ link: CADisplayLink) { fire() }
    private func fire() { tick() }
    func stop() {
        if #available(macOS 14.0, *) { (modern as? CADisplayLink)?.invalidate() }
        modern = nil; fallback?.invalidate(); fallback = nil
        if let legacy { CVDisplayLinkStop(legacy) }; legacy = nil
    }
    deinit { stop() }
}

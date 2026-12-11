import AppKit
import HarborKit

/// Captures only an active remote window's local input. No event tap or global
/// keyboard monitor is installed. Completion is bound to the exact tracker.
final class RemoteAppMoveTracker {
    let id: UInt32, generation: UInt64, interaction: UInt64
    private(set) var model: RemoteAppLocalMove
    private(set) var ended = false
    private weak var window: NSWindow?
    private let remotePoint: (CGPoint) -> CGPoint
    private var pointer: CGPoint
    private var monitor: Any?
    private var activationObserver: NSObjectProtocol?
    var onPreview: ((RemoteAppMoveTracker, CGRect) -> Void)?
    var onFinish: ((RemoteAppMoveTracker, CGRect, CGPoint) -> Void)?

    init?(id: UInt32, generation: UInt64, interaction: UInt64, window: NSWindow,
          state: RemoteAppWindowState, order: RemoteAppMoveOrder, remotePoint: @escaping (CGPoint) -> CGPoint) {
        guard interaction > 0, let model = RemoteAppLocalMove(state:state,order:order) else { return nil }
        self.id = id; self.generation = generation; self.interaction = interaction; self.window = window
        self.model = model; self.remotePoint = remotePoint; pointer = remotePoint(NSEvent.mouseLocation)
    }
    func start(observe: Bool) {
        guard observe, !ended else { return }
        guard window?.isKeyWindow == true, model.order.keyboard || NSEvent.pressedMouseButtons & 1 != 0 else {
            finish(cancel:true); return
        }
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDragged,.leftMouseUp,.keyDown,.keyUp]) { [weak self] event in
            self?.handle(event) == true ? nil : event
        }
        guard monitor != nil else { finish(cancel:true); return }
        activationObserver = NotificationCenter.default.addObserver(forName:NSApplication.didResignActiveNotification,object:nil,queue:.main) { [weak self] _ in self?.finish(cancel:true) }
    }
    @discardableResult func handle(_ event: NSEvent) -> Bool {
        guard !ended, let window, event.windowNumber == window.windowNumber else { return false }
        if !model.order.keyboard && (event.type == .leftMouseDragged || event.type == .leftMouseUp) {
            let screen = window.convertPoint(toScreen:event.locationInWindow)
            pointer = remotePoint(screen)
            if model.pointer(pointer) { onPreview?(self,model.frame) }
            if event.type == .leftMouseUp { finish(cancel:false) }
            return true
        }
        guard event.type == .keyDown || event.type == .keyUp else { return false }
        if event.type == .keyDown, event.modifierFlags.contains(.command) { finish(cancel:true); return false }
        let navigation: Set<UInt16> = [53,36,76,123,124,125,126]
        guard navigation.contains(event.keyCode) else {
            if event.type == .keyDown { finish(cancel:true) }
            return false
        }
        if event.type == .keyUp { return true }
        if event.keyCode == 53 { finish(cancel:true); return true }
        if event.keyCode == 36 || event.keyCode == 76 { finish(cancel:false); return true }
        guard model.order.keyboard else { return true }
        let dx = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : 0
        let dy = event.keyCode == 126 ? -1 : event.keyCode == 125 ? 1 : 0
        if model.arrow(dx:dx,dy:dy,step:event.modifierFlags.contains(.shift) ? 10 : 1) { onPreview?(self,model.frame) }
        return true
    }
    func updateLimits(_ limits: RemoteAppSizeLimits?) {
        guard !ended else { return }
        if model.refreshLimits(limits) { onPreview?(self,model.frame) }
        else { finish(cancel:true) }
    }
    func finish(cancel: Bool) {
        guard !ended else { return }; ended = true; stopObserving()
        onFinish?(self,cancel ? model.original : model.frame,pointer)
        onPreview = nil; onFinish = nil
    }
    func discard() { ended = true; stopObserving(); onPreview = nil; onFinish = nil }
    private func stopObserving() {
        if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil
        if let activationObserver { NotificationCenter.default.removeObserver(activationObserver) }; activationObserver = nil
    }
    deinit { stopObserving() }
}

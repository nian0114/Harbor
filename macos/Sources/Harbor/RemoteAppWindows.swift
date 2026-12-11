import AppKit
import CHarbor
import HarborKit

final class RemoteAppWindow: NSWindow, NSWindowDelegate {
    var onActivate: ((Bool) -> Void)?
    var onGeometry: (() -> Void)?
    var onCloseRequest: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    init(frame: CGRect) {
        super.init(contentRect:frame,styleMask:.borderless,backing:.buffered,defer:false)
        isReleasedWhenClosed = false; delegate = self
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.fullScreenAuxiliary]
    }
    override func performClose(_ sender: Any?) { onCloseRequest?() }
    func windowShouldClose(_ sender: NSWindow) -> Bool { onCloseRequest?(); return false }
    func windowDidBecomeKey(_ notification: Notification) { onActivate?(true) }
    func windowDidResignKey(_ notification: Notification) {
        (contentView as? RdCanvasView)?.releasePressedInput(); onActivate?(false)
    }
    func windowDidMove(_ notification: Notification) { onGeometry?() }
    func windowDidResize(_ notification: Notification) { onGeometry?() }
}

/// One manager belongs to exactly one RdSession. Its closures recheck both
/// native-window identity and server generation before forwarding any input.
final class RemoteAppWindows {
    enum Control: Equatable { case activate(Bool), move(CGRect), close }
    struct Entry {
        let generation: UInt64
        var state: RemoteAppWindowState
        let window: RemoteAppWindow
        let canvas: RemoteAppCanvasView
    }
    let source: RemoteAppFramebuffer
    private(set) var entries: [UInt32: Entry] = [:]
    private var highestGeneration: UInt64 = 0
    private(set) var active: UInt32 = 0
    private(set) var order: [UInt32] = []
    private let origin: CGPoint
    private let pixelsPerPoint: CGFloat
    private let present: Bool
    private var applyingPeer = false
    private(set) var invalidated = false
    var viewOnly = false {
        willSet { if newValue && !viewOnly { entries.values.forEach { $0.canvas.releasePressedInput() } } }
    }
    var onControl: ((UInt32, UInt64, Control) -> Bool)?
    var onInput: ((RdCanvasView.RdInput) -> Void)?
    var onMove: (() -> Void)?
    var onFilesHover: (() -> Bool)?
    var onFilesDrop: (([URL]) -> Bool)?
    var onChange: (() -> Void)?
    var passthrough = false { didSet { entries.values.forEach { $0.canvas.passthrough = passthrough } } }
    var keyWindow: NSWindow? { entries.values.first { $0.window.isKeyWindow }?.window }

    init?(session: RdSession, origin: CGPoint, pixelsPerPoint: CGFloat, present: Bool = true) {
        guard let source = RemoteAppFramebuffer(session:session), pixelsPerPoint.isFinite, pixelsPerPoint >= 1, pixelsPerPoint <= 5 else { return nil }
        self.source = source; self.origin = origin; self.pixelsPerPoint = pixelsPerPoint; self.present = present
    }
    func nativeFrame(_ remote: CGRect) -> CGRect {
        CGRect(x:origin.x+remote.minX/pixelsPerPoint,y:origin.y-remote.maxY/pixelsPerPoint,
               width:remote.width/pixelsPerPoint,height:remote.height/pixelsPerPoint)
    }
    func remoteFrame(_ native: CGRect) -> CGRect {
        CGRect(x:((native.minX-origin.x)*pixelsPerPoint).rounded(),y:((origin.y-native.maxY)*pixelsPerPoint).rounded(),
               width:(native.width*pixelsPerPoint).rounded(),height:(native.height*pixelsPerPoint).rounded())
    }
    func receive(_ event: hb_rd_event) {
        guard !invalidated else { return }
        switch event.type {
        case HB_RD_EV_FRAME, HB_RD_EV_RESIZE:
            let damage = event.type == HB_RD_EV_FRAME && event.w > 0 && event.h > 0
                ? CGRect(x:Int(event.x),y:Int(event.y),width:Int(event.w),height:Int(event.h)) : nil
            source.damage(damage)
            for entry in entries.values where damage == nil || entry.state.frame.intersects(damage!) { entry.canvas.needsDisplay = true }
        case HB_RD_EV_RAIL:
            switch event.code {
            case Int32(HB_RD_RAIL_WINDOW.rawValue):
                guard event.id <= UInt64(UInt32.max), let text = event.text,
                      let state = RemoteAppWindowState.decode(Data(String(cString:text).utf8),id:UInt32(event.id)) else { return }
                update(state,generation:event.done)
            case Int32(HB_RD_RAIL_WINDOW_DELETED.rawValue):
                guard event.id <= UInt64(UInt32.max) else { return }
                let id = UInt32(event.id)
                if entries[id]?.generation == event.done { remove(id); onChange?() }
            case Int32(HB_RD_RAIL_DESKTOP.rawValue):
                struct Desktop: Decodable { let active: UInt32; let order: [UInt32] }
                guard let text = event.text, let desktop = try? JSONDecoder().decode(Desktop.self,from:Data(String(cString:text).utf8)),
                      desktop.order.count <= 256, Set(desktop.order).count == desktop.order.count else { return }
                active = desktop.active; order = desktop.order; synchronizeOrder(); onChange?()
            case Int32(HB_RD_RAIL_CLEARED.rawValue): clear()
            case Int32(HB_RD_RAIL_UNAVAILABLE.rawValue): invalidate()
            default: break
            }
        case HB_RD_EV_EXIT, HB_RD_EV_ERROR: invalidate()
        default: break
        }
    }
    private func update(_ state: RemoteAppWindowState, generation: UInt64) {
        guard generation > 0 else { return }
        if let entry = entries[state.id], generation < entry.generation { return }
        if let entry = entries[state.id], entry.generation != generation {
            guard generation > highestGeneration else { return }
            remove(state.id)
        }
        // A deleted instance cannot be recreated by a delayed snapshot.
        if entries[state.id] == nil, generation <= highestGeneration { return }
        guard entries[state.id] != nil || entries.count < 256 else { return }
        highestGeneration = max(highestGeneration,generation)
        applyingPeer = true; defer { applyingPeer = false }
        if var entry = entries[state.id] {
            entry.state = state; entry.canvas.state = state; entries[state.id] = entry
        } else {
            guard let canvas = RemoteAppCanvasView(source:source,state:state) else { return }
            let window = RemoteAppWindow(frame:nativeFrame(state.frame))
            canvas.passthrough = passthrough
            canvas.autoresizingMask = [.width,.height]; window.contentView = canvas
            entries[state.id] = Entry(generation:generation,state:state,window:window,canvas:canvas)
            let id = state.id
            func current(_ owner: RemoteAppWindows?) -> RemoteAppWindows? {
                guard let owner, !owner.invalidated, let entry = owner.entries[id], entry.generation == generation, entry.window === window else { return nil }
                return owner
            }
            window.onActivate = { [weak self] active in
                guard let owner = current(self), !owner.applyingPeer, !owner.viewOnly else { return }
                _ = owner.onControl?(id,generation,.activate(active))
            }
            window.onCloseRequest = { [weak self] in
                guard let owner = current(self), !owner.viewOnly else { return }
                _ = owner.onControl?(id,generation,.close)
            }
            window.onGeometry = { [weak self] in
                guard let owner = current(self), !owner.applyingPeer, !owner.viewOnly, let entry = owner.entries[id] else { return }
                let frame = owner.remoteFrame(window.frame)
                guard frame != entry.state.frame else { return }
                if owner.onControl?(id,generation,.move(frame)) != true {
                    owner.applyingPeer = true; window.setFrame(owner.nativeFrame(entry.state.frame),display:false); owner.applyingPeer = false
                }
            }
            canvas.onInput = { [weak self] input in
                guard let owner = current(self), !owner.viewOnly else { return }; owner.onInput?(input)
            }
            canvas.onMove = { [weak self] _ in if let owner = current(self) { owner.onMove?() } }
            canvas.onFilesHover = { [weak self] in guard let owner = current(self), !owner.viewOnly else { return false }; return owner.onFilesHover?() ?? false }
            canvas.onFilesDrop = { [weak self] urls in guard let owner = current(self), !owner.viewOnly else { return false }; return owner.onFilesDrop?(urls) ?? false }
        }
        guard let entry = entries[state.id] else { return }
        entry.window.title = state.title
        entry.canvas.setAccessibilityLabel(state.title)
        entry.window.setFrame(nativeFrame(state.frame),display:false)
        if state.isShown {
            if present, !entry.window.isVisible { entry.window.orderFront(nil) }
        } else { entry.canvas.releasePressedInput(); entry.window.orderOut(nil) }
        synchronizeOrder(); onChange?()
    }
    private func synchronizeOrder() {
        guard present else { return }
        let hadFocus = keyWindow != nil
        let previous = applyingPeer; applyingPeer = true; defer { applyingPeer = previous }
        // Only relate sibling remote windows; never change unrelated app levels.
        var below: NSWindow?
        for id in order.reversed() {
            guard let entry = entries[id], entry.state.isShown, entry.window.isVisible else { continue }
            if let below { entry.window.order(.above,relativeTo:below.windowNumber) }
            below = entry.window
        }
        if hadFocus, let entry = entries[active], entry.state.isShown { entry.window.makeKey() }
    }
    func focus(_ id: UInt32, generation: UInt64) {
        guard !invalidated, let entry = entries[id], entry.generation == generation, entry.state.isShown else { return }
        if present { entry.window.makeKeyAndOrderFront(nil); entry.window.makeFirstResponder(entry.canvas) }
    }
    private func remove(_ id: UInt32) {
        guard let entry = entries[id] else { return }
        entry.canvas.releasePressedInput()
        entries.removeValue(forKey:id)
        entry.window.onActivate = nil; entry.window.onGeometry = nil; entry.window.onCloseRequest = nil
        entry.canvas.onInput = nil; entry.canvas.onMove = nil; entry.canvas.onFilesHover = nil; entry.canvas.onFilesDrop = nil
        entry.window.delegate = nil; entry.window.close()
    }
    private func clear() {
        for id in Array(entries.keys) { remove(id) }
        active = 0; order = []; onChange?()
    }
    func invalidate() {
        guard !invalidated else { return }
        clear(); invalidated = true; source.detach()
        onControl = nil; onInput = nil; onMove = nil; onFilesHover = nil; onFilesDrop = nil; onChange = nil
    }
    deinit { invalidate() }
}

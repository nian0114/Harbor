import AppKit
import CHarbor
import HarborKit

final class RemoteAppWindow: NSWindow, NSWindowDelegate {
    var onActivate: ((Bool) -> Void)?
    var onGeometry: (() -> Void)?
    var onCloseRequest: (() -> Void)?
    var onSystemRequest: ((RemoteAppWindows.Control) -> Void)?
    var remoteMaximized = false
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
    override func miniaturize(_ sender: Any?) { onSystemRequest?(.minimize) }
    override func deminiaturize(_ sender: Any?) { onSystemRequest?(.restore) }
    override func zoom(_ sender: Any?) { onSystemRequest?(remoteMaximized ? .restore : .maximize) }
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
    enum Control: Equatable { case activate(Bool), move(CGRect), close, minimize, maximize, restore }
    struct Entry {
        let generation: UInt64
        var state: RemoteAppWindowState
        let window: RemoteAppWindow
        let canvas: RemoteAppCanvasView
        var lastInteraction: UInt64 = 0
        var localPreview: CGRect?
        var expectedNativeFrame: CGRect?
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
    private(set) var localMove: RemoteAppMoveTracker?
    private(set) var invalidated = false
    var viewOnly = false {
        willSet { if newValue && !viewOnly { cancelLocalMove(); entries.values.forEach { $0.canvas.releasePressedInput() } } }
    }
    var onControl: ((UInt32, UInt64, Control) -> Bool)?
    var onInput: ((RdCanvasView.RdInput) -> Void)?
    var onMove: (() -> Void)?
    var onMoveFinish: ((UInt32, UInt64, UInt64, CGRect, CGPoint) -> Bool)?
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
                active = desktop.active; order = desktop.order
                if let localMove, active != 0, active != localMove.id { cancelLocalMove() }
                synchronizeOrder(); onChange?()
            case Int32(HB_RD_RAIL_LOCAL_MOVE.rawValue): receiveLocalMove(event)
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
            entry.state = state; entry.localPreview = nil; entry.canvas.state = state; entries[state.id] = entry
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
                if !active, owner.localMove?.id == id { owner.localMove?.finish(cancel:true) }
                _ = owner.onControl?(id,generation,.activate(active))
            }
            window.onCloseRequest = { [weak self] in
                guard let owner = current(self), !owner.viewOnly else { return }
                if owner.localMove?.id == id { owner.localMove?.finish(cancel:true) }
                _ = owner.onControl?(id,generation,.close)
            }
            window.onSystemRequest = { [weak self] control in
                guard let owner = current(self), !owner.applyingPeer else { return }
                owner.requestMode(id,generation:generation,control:control)
            }
            window.onGeometry = { [weak self] in
                guard let owner = current(self), !owner.applyingPeer, !owner.viewOnly, owner.localMove?.id != id,
                      let entry = owner.entries[id], entry.state.isShown else { return }
                guard window.frame != entry.expectedNativeFrame else { return }
                let frame = owner.remoteFrame(window.frame)
                guard frame != entry.localPreview else { return }
                guard frame != entry.state.frame else { return }
                if entry.state.minmax?.permitsResize(from:entry.state.frame.size,to:frame.size) == false || owner.onControl?(id,generation,.move(frame)) != true {
                    owner.applyingPeer = true; window.setFrame(owner.nativeFrame(entry.state.frame),display:false)
                    owner.entries[id]?.expectedNativeFrame = window.frame; owner.applyingPeer = false
                }
            }
            canvas.onInput = { [weak self] input in
                guard let owner = current(self), !owner.viewOnly else { return }
                if owner.localMove?.id == id {
                    if case .key(_,_,false) = input { owner.onInput?(input) }
                    return
                }
                owner.onInput?(input)
            }
            canvas.onMove = { [weak self] _ in if let owner = current(self) { owner.onMove?() } }
            canvas.onFilesHover = { [weak self] in guard let owner = current(self), !owner.viewOnly else { return false }; return owner.onFilesHover?() ?? false }
            canvas.onFilesDrop = { [weak self] urls in guard let owner = current(self), !owner.viewOnly else { return false }; return owner.onFilesDrop?(urls) ?? false }
        }
        guard let entry = entries[state.id] else { return }
        entry.window.title = state.title
        entry.window.remoteMaximized = state.show == 3
        let minimum = state.minmax?.minimum ?? CGSize(width:1,height:1)
        let maximum = state.minmax?.maximum ?? CGSize(width:65535,height:65535)
        // Reset old limits before applying replacements (which may be wider).
        entry.window.minSize = CGSize(width:1/pixelsPerPoint,height:1/pixelsPerPoint)
        entry.window.maxSize = CGSize(width:65535/pixelsPerPoint,height:65535/pixelsPerPoint)
        entry.window.maxSize = CGSize(width:maximum.width/pixelsPerPoint,height:maximum.height/pixelsPerPoint)
        entry.window.minSize = CGSize(width:minimum.width/pixelsPerPoint,height:minimum.height/pixelsPerPoint)
        entry.canvas.setAccessibilityLabel(state.title)
        if let tracker = localMove, tracker.id == state.id {
            if state.isShown { tracker.updateLimits(state.minmax) } else { cancelLocalMove() }
        }
        if state.isShown {
            if localMove?.id != state.id {
                entry.window.setFrame(nativeFrame(state.frame),display:false); entries[state.id]?.expectedNativeFrame = entry.window.frame
            }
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
        guard !invalidated, let entry = entries[id], entry.generation == generation else { return }
        if [2,6,7,11].contains(entry.state.show) {
            requestMode(id,generation:generation,control:.restore)
            return
        }
        guard entry.state.isShown else { return }
        if present { entry.window.makeKeyAndOrderFront(nil); entry.window.makeFirstResponder(entry.canvas) }
    }
    func requestMode(_ id: UInt32, generation: UInt64, control: Control) {
        guard !invalidated, !viewOnly, let entry = entries[id], entry.generation == generation else { return }
        switch control {
        case .minimize: guard entry.state.isShown, entry.state.style & 0x00020000 != 0 else { return }
        case .maximize: guard entry.state.isShown, entry.state.show != 3, entry.state.style & 0x00010000 != 0 else { return }
        case .restore: guard [2,3,6,7,11].contains(entry.state.show) else { return }
        default: return
        }
        if localMove?.id == id { localMove?.finish(cancel:true) }
        _ = onControl?(id,generation,control)
    }
    func modeMenuEntries(_ id: UInt32, generation: UInt64) -> [VMenuEntry] {
        guard !invalidated, let entry = entries[id], entry.generation == generation else { return [] }
        return [VMenuEntry(L("最小化"),enabled:!viewOnly && entry.state.isShown && entry.state.style & 0x00020000 != 0) { [weak self] in self?.requestMode(id,generation:generation,control:.minimize) },
                VMenuEntry(L("最大化"),enabled:!viewOnly && entry.state.isShown && entry.state.style & 0x00010000 != 0 && entry.state.show != 3) { [weak self] in self?.requestMode(id,generation:generation,control:.maximize) },
                VMenuEntry(L("还原"),enabled:!viewOnly && [2,3,6,7,11].contains(entry.state.show)) { [weak self] in self?.requestMode(id,generation:generation,control:.restore) }]
    }
    private func remove(_ id: UInt32) {
        guard let entry = entries[id] else { return }
        if localMove?.id == id { cancelLocalMove() }
        entry.canvas.releasePressedInput()
        entries.removeValue(forKey:id)
        entry.window.onActivate = nil; entry.window.onGeometry = nil; entry.window.onCloseRequest = nil
        entry.window.onSystemRequest = nil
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
        onControl = nil; onInput = nil; onMove = nil; onMoveFinish = nil; onFilesHover = nil; onFilesDrop = nil; onChange = nil
    }
    private func receiveLocalMove(_ event: hb_rd_event) {
        guard event.id <= UInt64(UInt32.max), event.total > 0, let text = event.text,
              let command = RemoteAppMoveOrder.decode(Data(String(cString:text).utf8)) else { return }
        let id = UInt32(event.id)
        guard var entry = entries[id], entry.generation == event.done else { return }
        if !command.start {
            if localMove?.id == id, localMove?.interaction == event.total { cancelLocalMove() }
            else if entry.lastInteraction == event.total, entry.localPreview != nil {
                entry.localPreview = nil; entries[id] = entry
                let previous = applyingPeer; applyingPeer = true
                entry.window.setFrame(nativeFrame(entry.state.frame),display:false); entries[id]?.expectedNativeFrame = entry.window.frame; applyingPeer = previous
            }
            return
        }
        guard event.total > entry.lastInteraction else { return }
        entry.lastInteraction = event.total; entry.localPreview = nil; entries[id] = entry
        guard !viewOnly else { return }
        cancelLocalMove()
        guard let tracker = RemoteAppMoveTracker(id:id,generation:entry.generation,interaction:event.total,window:entry.window,
            state:entry.state,order:command,remotePoint:{ [origin,pixelsPerPoint] point in
                CGPoint(x:(point.x-origin.x)*pixelsPerPoint,y:(origin.y-point.y)*pixelsPerPoint)
            }) else { return }
        tracker.onPreview = { [weak self] tracker,frame in
            guard let self, self.localMove === tracker, let entry = self.entries[tracker.id], entry.generation == tracker.generation else { return }
            let previous = self.applyingPeer; self.applyingPeer = true
            entry.window.setFrame(self.nativeFrame(frame),display:false); self.entries[tracker.id]?.expectedNativeFrame = entry.window.frame; self.applyingPeer = previous
        }
        tracker.onFinish = { [weak self] tracker,frame,pointer in
            guard let self, self.localMove === tracker, let entry = self.entries[tracker.id], entry.generation == tracker.generation else { return }
            self.localMove = nil
            let previous = self.applyingPeer; self.applyingPeer = true
            entry.window.setFrame(self.nativeFrame(frame),display:false); self.entries[tracker.id]?.expectedNativeFrame = entry.window.frame; self.applyingPeer = previous
            entry.canvas.releasePressedInput(releasePointer:false)
            if !self.viewOnly, self.onMoveFinish?(tracker.id,tracker.generation,tracker.interaction,frame,pointer) == true {
                self.entries[tracker.id]?.localPreview = frame; return
            }
            self.applyingPeer = true
            entry.window.setFrame(self.nativeFrame(entry.state.frame),display:false); self.entries[tracker.id]?.expectedNativeFrame = entry.window.frame; self.applyingPeer = previous
        }
        localMove = tracker; tracker.start(observe:present)
    }
    /// Peer cancellation, replacement and read-only revocation stop local
    /// capture immediately, without sending a stale completion to the server.
    func cancelLocalMove() {
        guard let tracker = localMove else { return }; localMove = nil; tracker.discard()
        guard let entry = entries[tracker.id], entry.generation == tracker.generation else { return }
        entry.canvas.releasePressedInput(releasePointer:false)
        let previous = applyingPeer; applyingPeer = true
        entry.window.setFrame(nativeFrame(entry.state.frame),display:false); entries[tracker.id]?.expectedNativeFrame = entry.window.frame; applyingPeer = previous
    }
    deinit { invalidate() }
}

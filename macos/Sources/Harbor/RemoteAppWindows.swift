import AppKit
import CHarbor
import HarborKit

final class RemoteAppWindow: NSWindow, NSWindowDelegate {
    var onActivate: ((Bool) -> Void)?
    var onGeometry: (() -> Void)?
    var onCloseRequest: (() -> Void)?
    var onSystemRequest: ((RemoteAppWindows.Control) -> Void)?
    var remoteMaximized = false
    var remoteFocusable = true
    override var canBecomeKey: Bool { remoteFocusable }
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
    func windowDidBecomeKey(_ notification: Notification) {
        (contentView as? RemoteAppCanvasView)?.redisplayAfterVisibilityChange()
        onActivate?(true)
    }
    func windowDidChangeOcclusionState(_ notification: Notification) {
        if occlusionState.contains(.visible) { (contentView as? RemoteAppCanvasView)?.redisplayAfterVisibilityChange() }
    }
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
        var expectedRemoteFrame: CGRect?
        var smallIcon: RemoteAppIcon?
        var largeIcon: RemoteAppIcon?
        var icon: RemoteAppIcon? { largeIcon ?? smallIcon }
    }
    let source: RemoteAppFramebuffer
    private(set) var entries: [UInt32: Entry] = [:]
    private var highestGeneration: UInt64 = 0
    private(set) var active: UInt32 = 0
    private(set) var order: [UInt32] = []
    private(set) var relations = RemoteAppWindowRelations()
    private var pendingFocus: (id: UInt32, generation: UInt64, retryAt: TimeInterval)?
    private let origin: CGPoint
    private let pixelsPerPoint: CGFloat
    private let present: Bool
    private var shapeTimer: Timer?
    private func startShapeTracking() {
        guard present, shapeTimer == nil, !invalidated else { return }
        let timer = Timer(timeInterval:1.0/120,repeats:true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            self.routeMouse(screen:NSEvent.mouseLocation,buttons:NSEvent.pressedMouseButtons)
        }
        shapeTimer = timer
        RunLoop.main.add(timer,forMode:.common)
    }
    func routeMouse(screen: CGPoint, buttons: Int) {
        var tracking = false
        for id in relations.visible {
            guard let canvas = entries[id]?.canvas, canvas.needsMouseTracking else { continue }
            canvas.updateMouseRouting(screen:screen,buttons:buttons)
            tracking = tracking || canvas.needsMouseTracking
        }
        if !tracking { shapeTimer?.invalidate(); shapeTimer = nil }
    }
    private var applyingPeer = false
    private weak var pointerOwner: RemoteAppCanvasView?
    private(set) var localMove: RemoteAppMoveTracker?
    private(set) var invalidated = false
    var viewOnly = false {
        willSet { if newValue && !viewOnly { cancelLocalMove(); entries.values.forEach { $0.canvas.releasePressedInput() } } }
    }
    var onControl: ((UInt32, UInt64, Control) -> Bool)?
    var onInput: ((RdCanvasView.RdInput) -> Void)?
    var onMove: (() -> Void)?
    var onMoveFinish: ((UInt32, UInt64, UInt64, CGRect, CGPoint, Bool) -> Bool)?
    var onFilesHover: (() -> Bool)?
    var onFilesDrop: (([URL]) -> Bool)?
    var onChange: (() -> Void)?
    var onLastWindowClosed: (() -> Bool)?
    private var pendingClose: DispatchWorkItem?
    var passthrough = false { didSet { entries.values.forEach { $0.canvas.passthrough = passthrough } } }
    var keyWindow: NSWindow? { entries.first { relations.focusable.contains($0.key) && $0.value.window.isKeyWindow }?.value.window }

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
                if entries[id]?.generation == event.done {
                    remove(id)
                    if entries.isEmpty { scheduleClose() }
                    onChange?()
                }
            case Int32(HB_RD_RAIL_DESKTOP.rawValue):
                struct Desktop: Decodable { let active: UInt32; let order: [UInt32] }
                guard let text = event.text, let desktop = try? JSONDecoder().decode(Desktop.self,from:Data(String(cString:text).utf8)),
                      desktop.order.count <= 256, Set(desktop.order).count == desktop.order.count else { return }
                active = desktop.active; order = desktop.order
                if let localMove, active != 0, active != localMove.id { cancelLocalMove() }
                reconcileFamilies(); onChange?()
            case Int32(HB_RD_RAIL_LOCAL_MOVE.rawValue): receiveLocalMove(event)
            case Int32(HB_RD_RAIL_WINDOW_FRAME.rawValue):
                guard let id = UInt32(exactly:event.id), let entry = entries[id],
                      entry.generation == event.done else { return }
                if let px = event.px {
                    let damage = event.x >= 0 && event.y >= 0 && event.hx > event.x && event.hy > event.y &&
                        event.hx <= event.w && event.hy <= event.h
                        ? CGRect(x:Int(event.x),y:Int(event.y),width:Int(event.hx-event.x),height:Int(event.hy-event.y)) : nil
                    entry.canvas.receiveSurface(px,width:Int(event.w),height:Int(event.h),damage:damage)
                }
                // Unmapping ends transport ownership, not the validity of the
                // last copied image. Keep it until replacement or window removal.
                else if event.w == 0 && event.h == 0 { entry.canvas.needsDisplay = true }
            case Int32(HB_RD_RAIL_WINDOW_ICON.rawValue):
                guard event.id <= UInt64(UInt32.max), (0...1).contains(event.x),
                      var entry = entries[UInt32(event.id)], entry.generation == event.done,
                      let icon = RemoteAppIcon(event) else { return }
                if event.x == 1 { entry.largeIcon = icon } else { entry.smallIcon = icon }
                entries[UInt32(event.id)] = entry
                entry.window.miniwindowImage = entry.icon?.image; onChange?()
            case Int32(HB_RD_RAIL_CLEARED.rawValue): clear()
            case Int32(HB_RD_RAIL_UNAVAILABLE.rawValue): invalidate()
            default: break
            }
        case HB_RD_EV_EXIT, HB_RD_EV_ERROR: invalidate()
        default: break
        }
    }
    private func scheduleClose(after delay:TimeInterval = 1) {
        guard onLastWindowClosed != nil else { return }
        pendingClose?.cancel()
        // A peer may replace a splash window with its main window.
        let close = DispatchWorkItem { [weak self] in
            guard let self, !self.invalidated, self.entries.isEmpty else { return }
            if self.onLastWindowClosed?() != false { self.pendingClose = nil }
        }
        pendingClose = close
        DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:close)
    }
    func launchAccepted() {
        // RAIL accepts some launches that exit before creating a window.
        if entries.isEmpty { scheduleClose(after:30) }
    }
    func additionalLaunchFinished(accepted:Bool) {
        if accepted { launchAccepted(); return }
        guard pendingClose != nil else { return }
        pendingClose?.cancel(); pendingClose = nil
        if entries.isEmpty { scheduleClose() }
    }
    private func update(_ state: RemoteAppWindowState, generation: UInt64) {
        guard generation > 0 else { return }
        if let entry = entries[state.id], generation < entry.generation { return }
        if let entry = entries[state.id], entry.generation != generation {
            guard generation > highestGeneration else { return }
            remove(state.id,refresh:false)
        }
        // A deleted instance cannot be recreated by a delayed snapshot.
        if entries[state.id] == nil, generation <= highestGeneration { return }
        guard entries[state.id] != nil || entries.count < 256 else { return }
        highestGeneration = max(highestGeneration,generation)
        pendingClose?.cancel(); pendingClose = nil
        applyingPeer = true; defer { applyingPeer = false }
        if var entry = entries[state.id] {
            entry.state = state; entry.localPreview = nil; entry.canvas.state = state; entries[state.id] = entry
        } else {
            guard let canvas = RemoteAppCanvasView(source:source,state:state) else { return }
            let window = RemoteAppWindow(frame:nativeFrame(state.frame))
            window.ignoresMouseEvents = true
            canvas.onShapeChange = { [weak self] in self?.startShapeTracking() }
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
                guard !active || owner.relations.focusable.contains(id) else { owner.focus(id,generation:generation); return }
                if active { owner.pendingFocus = nil }
                if !active, owner.localMove?.id == id { owner.localMove?.finish(cancel:true) }
                _ = owner.onControl?(id,generation,.activate(active))
            }
            window.onCloseRequest = { [weak self] in
                guard let owner = current(self), !owner.viewOnly else { return }
                guard owner.relations.enabled.contains(id) else { owner.focus(id,generation:generation); return }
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
                guard owner.relations.enabled.contains(id) else { owner.setRemoteFrame(entry.state.frame,for:id); return }
                let frame = owner.remoteFrame(window.frame)
                guard frame != (entry.expectedRemoteFrame ?? entry.state.frame) else { return }
                if entry.state.minmax?.permitsResize(from:entry.state.frame.size,to:frame.size) == false || owner.onControl?(id,generation,.move(frame)) != true {
                    owner.setRemoteFrame(entry.state.frame,for:id)
                } else {
                    // AppKit can report the same move through both delegate callbacks.
                    // Track the submitted frame separately from the peer snapshot.
                    guard current(self) != nil else { return }
                    owner.entries[id]?.expectedNativeFrame = window.frame
                    owner.entries[id]?.expectedRemoteFrame = frame
                    owner.restoreOwnedGeometry(of:id)
                }
            }
            canvas.onInput = { [weak self] input in
                guard let owner = current(self), !owner.viewOnly else { return }
                // RDP has one pointer for the entire session, even across RAIL windows.
                if case .releaseAll = input {
                    guard owner.pointerOwner === window.contentView else { return }
                    owner.pointerOwner = nil
                }
                if !owner.relations.enabled.contains(id) {
                    switch input {
                    case .key(_,_,false), .releaseAll: owner.onInput?(input)
                    case .pointer(_,_,let mask) where mask != 0: owner.focus(id,generation:generation)
                    case .key(_,_,true): owner.focus(id,generation:generation)
                    default: break
                    }
                    return
                }
                if case .key(_,_,true) = input, !owner.relations.focusable.contains(id) { return }
                if owner.localMove?.id == id {
                    if case .key(_,_,false) = input { owner.onInput?(input) }
                    return
                }
                switch input {
                case .pointer, .wheel:
                    if let drag = owner.pointerOwner, drag !== window.contentView, drag.hasPressedPointerButtons { return }
                    if case .pointer(_,_,let mask) = input {
                        owner.pointerOwner = mask == 0 ? nil : owner.entries[id]?.canvas
                    }
                default: break
                }
                owner.onInput?(input)
            }
            canvas.onMove = { [weak self] _ in if let owner = current(self), owner.relations.enabled.contains(id) { owner.onMove?() } }
            canvas.onFilesHover = { [weak self] in guard let owner = current(self), !owner.viewOnly, owner.relations.enabled.contains(id) else { return false }; return owner.onFilesHover?() ?? false }
            canvas.onFilesDrop = { [weak self] urls in guard let owner = current(self), !owner.viewOnly, owner.relations.enabled.contains(id) else { return false }; return owner.onFilesDrop?(urls) ?? false }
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
        reconcileFamilies()
        if let tracker = localMove, tracker.id == state.id { tracker.updateLimits(state.minmax) }
        if state.isShown, localMove?.id != state.id { setRemoteFrame(state.frame,for:state.id) }
        entry.canvas.updateMouseRouting(screen:NSEvent.mouseLocation,buttons:NSEvent.pressedMouseButtons)
        onChange?()
    }
    private func canActivateFromDock(_ id: UInt32, _ state: RemoteAppWindowState) -> Bool {
        guard state.extendedStyle & 0x08000080 == 0 else { return false } // NOACTIVATE or TOOLWINDOW
        if [2,6,7,11].contains(state.show) {
            return !viewOnly && state.isEnabled && relations.ownerAvailable.contains(id)
        }
        return relations.focusTarget(for:id) != nil
    }
    @discardableResult func activateFromProxy() -> UInt32? {
        guard !invalidated else { return nil }
        // Prefer a visible window over restoring a minimized one. A stale
        // active ID is common when the foreground dialog just closed.
        let candidates = [active] + relations.frontToBack
        for id in candidates {
            guard let entry = entries[id], relations.visible.contains(id),
                  canActivateFromDock(id,entry.state) else { continue }
            pendingFocus = nil
            return focus(id,generation:entry.generation)
        }
        for id in [active] + relations.ownerFirst.reversed() {
            guard let entry = entries[id], canActivateFromDock(id,entry.state) else { continue }
            return focus(id,generation:entry.generation)
        }
        return nil
    }
    // Stable order keeps the pointer over the same pill when the server changes Z order.
    func switcherItems() -> [RailSwitcherBar.Item] {
        guard !invalidated else { return [] }
        return entries.sorted { $0.key < $1.key }.compactMap { id,entry in
            let state = entry.state
            guard canActivateFromDock(id,state) else { return nil }
            return RailSwitcherBar.Item(id:id,generation:entry.generation,
                title:state.title.isEmpty ? L("未命名窗口") : String(state.title.prefix(100)),
                icon:entry.icon?.image,minimized:!state.isShown,active:active == id && state.isShown)
        }
    }
    @discardableResult func selectFromSwitcher(_ item:RailSwitcherBar.Item) -> UInt32? {
        guard !invalidated,let entry = entries[item.id],entry.generation == item.generation,
              canActivateFromDock(item.id,entry.state) else { return nil }
        // Only minimize a foreground window. A stale active ID after returning to
        // the workbench must still bring the existing native window forward.
        if active == item.id,entry.state.isShown,(!present || entry.window.isKeyWindow),
           requestMode(item.id,generation:item.generation,control:.minimize) { return nil }
        return focus(item.id,generation:item.generation)
    }
    func dockEntries(host: String) -> [DockMenuController.Entry] {
        guard !invalidated else { return [] }
        return entries.sorted { $0.key < $1.key }.compactMap { id,entry in
            let state = entry.state, generation = entry.generation
            let minimized = [2,6,7,11].contains(state.show)
            guard canActivateFromDock(id,state) else { return nil }
            let name = state.title.isEmpty ? L("未命名窗口") : String(state.title.prefix(100))
            return DockMenuController.Entry(window:entry.window,title:host.isEmpty ? name : "\(name) · \(host)",
                image:entry.icon?.image,remoteMinimized:minimized,focusRemote:{ [weak self] in
                    self?.focus(id,generation:generation)
                })
        }
    }
    func windowMenuEntries() -> [VMenuEntry] {
        entries.sorted { $0.key < $1.key }.map { id,entry in
            var item = VMenuEntry(entry.state.title.isEmpty ? L("未命名窗口") : String(entry.state.title.prefix(100)),
                enabled:relations.visible.contains(id) || (entry.state.isEnabled && relations.ownerAvailable.contains(id) && [2,6,7,11].contains(entry.state.show)),
                checked:active == id) { [weak self] in self?.focus(id,generation:entry.generation) }
            item.image = entry.icon?.image
            return item
        }
    }
    private func reconcileFamilies() {
        let old = relations, focused = entries.first { $0.value.window.isKeyWindow }?.key
        let previous = applyingPeer; applyingPeer = true; defer { applyingPeer = previous }
        relations = .init(nodes:entries.mapValues { .init(state:$0.state,generation:$0.generation) },order:order,active:active)
        if let localMove, !relations.enabled.contains(localMove.id) { cancelLocalMove() }
        for (id,entry) in entries {
            if old.enabled.contains(id), !relations.enabled.contains(id) { entry.canvas.releasePressedInput() }
            entry.window.remoteFocusable = relations.focusable.contains(id)
            let parent = relations.parents[id].flatMap { entries[$0]?.window }
            if entry.window.parent !== parent { entry.window.parent?.removeChildWindow(entry.window) }
        }
        for id in relations.ownerFirst {
            guard let parentID = relations.parents[id], let parent = entries[parentID], let child = entries[id] else { continue }
            if child.window.parent !== parent.window { parent.window.addChildWindow(child.window,ordered:.above) }
            let rect = localMove?.id == id ? localMove!.model.frame : child.localPreview ?? child.state.frame
            setFrameOnly(rect,for:id)
        }
        for id in relations.ownerFirst {
            guard let entry = entries[id] else { continue }
            if relations.visible.contains(id) {
                if present, !entry.window.isVisible {
                    entry.canvas.updateMouseRouting(screen:NSEvent.mouseLocation,buttons:NSEvent.pressedMouseButtons)
                    if entry.canvas.needsMouseTracking { startShapeTracking() }
                    entry.window.orderFront(nil)
                }
            } else { entry.window.orderOut(nil) }
            if entry.window.isKeyWindow, !relations.focusable.contains(id) { entry.window.resignKey() }
        }
        synchronizeOrder(hadFocus:focused != nil,fallback:focused)
        if let request = pendingFocus {
            if entries[request.id]?.generation != request.generation { pendingFocus = nil }
            else if relations.focusTarget(for:request.id) != nil {
                pendingFocus = nil; applyingPeer = false
                focus(request.id,generation:request.generation); applyingPeer = true
            }
        }
    }
    private func setFrameOnly(_ rect: CGRect, for id: UInt32) {
        guard let entry = entries[id] else { return }
        let target = entry.state.isShown ? rect : entry.expectedRemoteFrame ?? rect
        if entry.expectedRemoteFrame == target, entry.expectedNativeFrame == entry.window.frame { return }
        entry.window.setFrame(nativeFrame(target),display:false)
        entries[id]?.expectedNativeFrame = entry.window.frame; entries[id]?.expectedRemoteFrame = target
    }
    private func setRemoteFrame(_ rect: CGRect, for id: UInt32) {
        let previous = applyingPeer; applyingPeer = true; defer { applyingPeer = previous }
        setFrameOnly(rect,for:id); restoreOwnedGeometry(of:id)
    }
    private func restoreOwnedGeometry(of id: UInt32) {
        let previous = applyingPeer; applyingPeer = true; defer { applyingPeer = previous }
        for childID in relations.descendants(of:id) {
            guard let entry = entries[childID] else { continue }
            let rect = localMove?.id == childID ? localMove!.model.frame : entry.localPreview ?? entry.state.frame
            setFrameOnly(rect,for:childID)
        }
    }
    private func synchronizeOrder(hadFocus: Bool, fallback: UInt32?) {
        guard present else { return }
        let previous = applyingPeer; applyingPeer = true; defer { applyingPeer = previous }
        // Only relate sibling remote windows; never change unrelated app levels.
        var below: NSWindow?
        for id in relations.frontToBack.reversed() {
            guard let entry = entries[id], entry.window.isVisible else { continue }
            if let below { entry.window.order(.above,relativeTo:below.windowNumber) }
            below = entry.window
        }
        if hadFocus, let target = relations.focusTarget(for:active) ?? fallback.flatMap({ relations.focusTarget(for:$0) }), let entry = entries[target] {
            entry.window.makeKeyAndOrderFront(nil); entry.window.makeFirstResponder(entry.canvas)
        }
    }
    @discardableResult func focus(_ id: UInt32, generation: UInt64) -> UInt32? {
        guard !invalidated, let entry = entries[id], entry.generation == generation else { return nil }
        if [2,6,7,11].contains(entry.state.show) {
            let now = ProcessInfo.processInfo.systemUptime
            if let pendingFocus, pendingFocus.id == id, pendingFocus.generation == generation,
               now < pendingFocus.retryAt { return nil }
            if requestMode(id,generation:generation,control:.restore) { pendingFocus = (id,generation,now + 1) }
            return nil
        }
        guard let target = relations.focusTarget(for:id), let focused = entries[target] else { return nil }
        pendingFocus = nil
        if present { focused.window.makeKeyAndOrderFront(nil); focused.window.makeFirstResponder(focused.canvas) }
        return target
    }
    @discardableResult func requestMode(_ id: UInt32, generation: UInt64, control: Control) -> Bool {
        guard !invalidated, !viewOnly, let entry = entries[id], entry.generation == generation, entry.state.isEnabled else { return false }
        switch control {
        case .minimize: guard relations.enabled.contains(id), entry.state.style & 0x00020000 != 0 else { return false }
        case .maximize: guard relations.enabled.contains(id), entry.state.show != 3, entry.state.style & 0x00010000 != 0 else { return false }
        case .restore: guard relations.ownerAvailable.contains(id), [2,3,6,7,11].contains(entry.state.show) else { return false }
        default: return false
        }
        if localMove?.id == id { localMove?.finish(cancel:true) }
        return onControl?(id,generation,control) ?? false
    }
    func modeMenuEntries(_ id: UInt32, generation: UInt64) -> [VMenuEntry] {
        guard !invalidated, let entry = entries[id], entry.generation == generation else { return [] }
        return [VMenuEntry(L("最小化"),enabled:!viewOnly && relations.enabled.contains(id) && entry.state.style & 0x00020000 != 0) { [weak self] in self?.requestMode(id,generation:generation,control:.minimize) },
                VMenuEntry(L("最大化"),enabled:!viewOnly && relations.enabled.contains(id) && entry.state.style & 0x00010000 != 0 && entry.state.show != 3) { [weak self] in self?.requestMode(id,generation:generation,control:.maximize) },
                VMenuEntry(L("还原"),enabled:!viewOnly && entry.state.isEnabled && relations.ownerAvailable.contains(id) && [2,3,6,7,11].contains(entry.state.show)) { [weak self] in self?.requestMode(id,generation:generation,control:.restore) }]
    }
    private func remove(_ id: UInt32, refresh: Bool = true) {
        guard let entry = entries[id] else { return }
        let previous = applyingPeer; applyingPeer = true; defer { applyingPeer = previous }
        if localMove?.id == id { cancelLocalMove() }
        entry.canvas.releasePressedInput()
        entry.window.parent?.removeChildWindow(entry.window)
        for child in entry.window.childWindows ?? [] where entries.values.contains(where:{ $0.window === child }) { entry.window.removeChildWindow(child) }
        entries.removeValue(forKey:id)
        if active == id { active = 0 }
        order.removeAll { $0 == id }
        entry.canvas.onShapeChange = nil
        entry.window.onActivate = nil; entry.window.onGeometry = nil; entry.window.onCloseRequest = nil
        entry.window.onSystemRequest = nil
        entry.canvas.onInput = nil; entry.canvas.onMove = nil; entry.canvas.onFilesHover = nil; entry.canvas.onFilesDrop = nil
        entry.window.delegate = nil; entry.window.close()
        if pendingFocus?.id == id { pendingFocus = nil }
        if refresh { reconcileFamilies() }
    }
    private func clear() {
        pendingClose?.cancel(); pendingClose = nil
        shapeTimer?.invalidate(); shapeTimer = nil
        for id in Array(entries.keys) { remove(id,refresh:false) }
        active = 0; order = []; pendingFocus = nil; relations = .init(); onChange?()
    }
    func invalidate() {
        guard !invalidated else { return }
        clear(); invalidated = true; source.detach()
        onLastWindowClosed = nil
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
                setRemoteFrame(entry.state.frame,for:id)
            }
            return
        }
        guard event.total > entry.lastInteraction else { return }
        entry.lastInteraction = event.total; entry.localPreview = nil; entries[id] = entry
        guard !viewOnly, relations.enabled.contains(id) else { return }
        cancelLocalMove()
        guard let tracker = RemoteAppMoveTracker(id:id,generation:entry.generation,interaction:event.total,window:entry.window,
            state:entry.state,order:command,remotePoint:{ [origin,pixelsPerPoint] point in
                CGPoint(x:(point.x-origin.x)*pixelsPerPoint,y:(origin.y-point.y)*pixelsPerPoint)
            }) else { return }
        tracker.onPreview = { [weak self] tracker,frame in
            guard let self, self.localMove === tracker, let entry = self.entries[tracker.id], entry.generation == tracker.generation else { return }
            self.setRemoteFrame(frame,for:tracker.id)
        }
        tracker.onFinish = { [weak self] tracker,frame,pointer in
            guard let self, self.localMove === tracker, let entry = self.entries[tracker.id], entry.generation == tracker.generation else { return }
            self.localMove = nil
            self.setRemoteFrame(frame,for:tracker.id)
            if !self.viewOnly, self.relations.enabled.contains(tracker.id), self.onMoveFinish?(tracker.id,tracker.generation,tracker.interaction,frame,pointer,!tracker.model.order.keyboard) == true {
                entry.canvas.releasePressedInput(releasePointer:false)
                self.entries[tracker.id]?.localPreview = frame; return
            }
            // No completion reached Core to release the tracked mouse button.
            entry.canvas.releasePressedInput()
            self.setRemoteFrame(entry.state.frame,for:tracker.id)
        }
        localMove = tracker; tracker.start(observe:present)
    }
    /// Peer cancellation, replacement and read-only revocation stop local
    /// capture immediately, without sending a stale completion to the server.
    func cancelLocalMove() {
        guard let tracker = localMove else { return }; localMove = nil; tracker.discard()
        guard let entry = entries[tracker.id], entry.generation == tracker.generation else { return }
        entry.canvas.releasePressedInput()
        setRemoteFrame(entry.state.frame,for:tracker.id)
    }
    deinit { invalidate() }
}

import AppKit
import QuartzCore

/// Presentation-only scene motion. Model geometry and input remain final.
enum ViewEntrance {
    enum ReducedMotionPolicy { case suppress, preserve }
    #if DEBUG
    // Opt in only for isolated automation on a desktop using Reduce Motion.
    private static let testStandardMotion: Bool = {
        let env = ProcessInfo.processInfo.environment
        return env["HARBOR_TEST_STANDARD_MOTION"] == "1" && env["HARBOR_DEK_FILE"] == "1"
            && env["HARBOR_DATA_DIR"]?.isEmpty == false && env["HARBOR_DEMO"] == "1"
    }()
    static var devReduceMotion = false { didSet { if reduceMotion { finishAll(preservingReducedMotion:true); TactileFeedback.snapAll(preservingReducedMotion:true) } } }
    #endif
    static var reduceMotion: Bool {
        #if DEBUG
        if devReduceMotion { return true }
        if testStandardMotion { return false }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    private static var managed: [String:NSHashTable<CALayer>] = [:]
    private static var preserved: [String:NSHashTable<CALayer>] = [:]
    private static let hosts = NSMapTable<NSView,NSWindow>.weakToWeakObjects()
    private static let observers: [NSObjectProtocol] = [
        NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil,queue:.main) { _ in
            if reduceMotion { finishAll(preservingReducedMotion:true) }
        },
        NotificationCenter.default.addObserver(forName:NSWindow.willCloseNotification,object:nil,queue:.main) { note in
            for view in hosts.keyEnumerator().allObjects as? [NSView] ?? [] where hosts.object(forKey:view) === (note.object as? NSWindow) { cancel(in:view) }
        },
        NotificationCenter.default.addObserver(forName:NSWindow.didUpdateNotification,object:nil,queue:.main) { _ in
            for view in hosts.keyEnumerator().allObjects as? [NSView] ?? [] where view.window == nil || view.isHiddenOrHasHiddenAncestor || view.window?.isVisible != true { cancel(in:view) }
        }
    ]
    static func finishAll(preservingReducedMotion:Bool = false) {
        for (key,layers) in managed {
            for layer in layers.allObjects where !preservingReducedMotion || preserved[key]?.contains(layer) != true {
                layer.removeAnimation(forKey:key)
            }
        }
        for view in hosts.keyEnumerator().allObjects as? [NSView] ?? [] where view is TransitionSnapshot { view.removeFromSuperview() }
    }
    static func cancel(in view:NSView) {
        let span = PageSwitchTrace.begin("AnimationCleanup"); defer { span.end() }
        var visited = Set<ObjectIdentifier>()
        let keys = Array(managed.keys)
        func clear(_ layer:CALayer) {
            // A child view's backing layer is also reachable from its parent's
            // sublayers. Visit masks and detached backing roots exactly once.
            guard visited.insert(ObjectIdentifier(layer)).inserted else { return }
            for key in keys { layer.removeAnimation(forKey:key) }
            layer.sublayers?.forEach(clear)
            if let mask = layer.mask { clear(mask) }
        }
        func clearView(_ current:NSView) {
            if let layer = current.layer { clear(layer) }
            for child in current.subviews { clearView(child) }
            if current is TransitionSnapshot { current.removeFromSuperview() }
            hosts.removeObject(forKey:current)
        }
        clearView(view)
    }
    static func add(_ animation:CAAnimation,to layer:CALayer,key:String,owner:NSView? = nil,
                    reducedMotion:ReducedMotionPolicy = .suppress) {
        _ = observers
        if let owner, let window = owner.window { hosts.setObject(window,forKey:owner) }
        // CSS keeps a few functional feedback transitions outside its reduced
        // motion selector. Track the opt-in per layer/key, never by key alone.
        if reducedMotion == .preserve {
            let layers=preserved[key] ?? NSHashTable<CALayer>.weakObjects()
            layers.add(layer);preserved[key]=layers
        } else { preserved[key]?.remove(layer) }
        guard !reduceMotion || reducedMotion == .preserve else { layer.removeAnimation(forKey:key); return }
        let layers = managed[key] ?? NSHashTable<CALayer>.weakObjects()
        layers.add(layer); managed[key] = layers
        layer.add(animation,forKey:key)
    }
    /// Scale about a visual origin without changing a backing layer's anchor or
    /// NSView frame (AppKit uses different anchors for different view classes).
    static func transform(for layer:CALayer,scale:CGFloat,offset:CGPoint = .zero,origin:CGPoint = CGPoint(x:0.5,y:0.5)) -> CATransform3D {
        let x = (origin.x-layer.anchorPoint.x)*layer.bounds.width*(1-scale)+offset.x
        let y = (origin.y-layer.anchorPoint.y)*layer.bounds.height*(1-scale)+offset.y
        return CATransform3DScale(CATransform3DMakeTranslation(x,y,0),scale,scale,1)
    }
    static func show(_ view:NSView,duration:TimeInterval,offset:CGFloat = 0,scale:CGFloat = 1,delay:TimeInterval = 0,
                     fromOpacity:Float = 0,origin:CGPoint = CGPoint(x:0.5,y:0.5),key:String = "harbor-entrance",
                     timingFunction:CAMediaTimingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)) {
        view.layer?.removeAnimation(forKey:key)
        guard let window = view.window,window.isVisible,!view.isHiddenOrHasHiddenAncestor,!reduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        hosts.setObject(window,forKey:view)
        let opacity = CABasicAnimation(keyPath:"opacity"); opacity.fromValue = fromOpacity; opacity.toValue = 1
        let movement = CABasicAnimation(keyPath:"transform")
        movement.fromValue = transform(for:layer,scale:scale,offset:CGPoint(x:0,y:view.isFlipped ? offset : -offset),origin:origin)
        movement.toValue = CATransform3DIdentity
        let group = CAAnimationGroup(); group.animations = [opacity,movement]
        group.duration = duration; group.fillMode = .backwards
        group.timingFunction = timingFunction
        if delay > 0 {
            // Relative group time starts at transaction commit. First layout
            // must not spend the entrance budget before a frame is rendered.
            group.beginTime = delay
            let delayed = CAAnimationGroup(); delayed.animations = [group]
            delayed.duration = duration+delay; delayed.fillMode = .backwards
            add(delayed,to:layer,key:key)
        } else { add(group,to:layer,key:key) }
    }
    static func snapshot(of view:NSView,in host:NSView) -> NSView? {
        guard !reduceMotion,host.window?.isVisible == true,view.bounds.width>0,view.bounds.height>0,
              let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return nil }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let image = NSImage(size:view.bounds.size); image.addRepresentation(bitmap)
        let snapshot = TransitionSnapshot(frame:view.convert(view.bounds,to:host))
        snapshot.image = image; snapshot.imageScaling = .scaleAxesIndependently
        snapshot.autoresizingMask = [.width,.height]
        snapshot.wantsLayer = true; snapshot.layer?.hbBg = "content"
        snapshot.setAccessibilityElement(false)
        return snapshot
    }
    static func removePrevious(in host:NSView) {
        for snapshot in host.subviews where snapshot is TransitionSnapshot { cancel(in:snapshot) }
    }
    static func fadePrevious(_ snapshot:NSView?,in host:NSView,duration:TimeInterval = 0.20) {
        guard let snapshot,!reduceMotion,let window = host.window,window.isVisible else { return }
        // At most one outgoing layer: rapid scene changes cannot accumulate
        // full-window bitmaps or cover the live terminal's click regions.
        removePrevious(in:host)
        host.addSubview(snapshot,positioned:.above,relativeTo:nil); hosts.setObject(window,forKey:snapshot)
        guard let layer = snapshot.layer else { snapshot.removeFromSuperview(); return }
        layer.opacity = 0
        let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = 1; fade.toValue = 0
        let scale = CABasicAnimation(keyPath:"transform"); scale.fromValue = CATransform3DIdentity
        scale.toValue = transform(for:layer,scale:1.012)
        let group = CAAnimationGroup(); group.animations = [fade,scale]; group.duration = duration
        group.timingFunction = CAMediaTimingFunction(controlPoints:0.4,0,1,1)
        add(group,to:layer,key:"harbor-transition")
        DispatchQueue.main.asyncAfter(deadline:.now()+duration+0.02) { [weak snapshot] in snapshot?.removeFromSuperview() }
    }
}
private final class TransitionSnapshot: NSImageView {
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}

import AppKit
import QuartzCore

enum ViewEntrance {
    #if DEBUG
    static var devReduceMotion = false
    #endif
    static var reduceMotion: Bool {
        #if DEBUG
        if devReduceMotion { return true }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
    private static var managed: [String:NSHashTable<CALayer>] = [:]
    private static let observer = NSWorkspace.shared.notificationCenter.addObserver(
        forName:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil,queue:.main) { _ in
            if reduceMotion { for (key,layers) in managed { layers.allObjects.forEach { $0.removeAnimation(forKey:key) } } }
        }
    static func add(_ animation:CAAnimation,to layer:CALayer,key:String) {
        _ = observer
        guard !reduceMotion else { return }
        let layers = managed[key] ?? NSHashTable<CALayer>.weakObjects()
        layers.add(layer); managed[key] = layers
        layer.add(animation,forKey:key)
    }
    static func show(_ view:NSView,duration:TimeInterval,offset:CGFloat=0,scale:CGFloat=1,delay:TimeInterval=0) {
        guard view.window?.isVisible == true,!reduceMotion else { return }
        view.wantsLayer = true
        guard let layer = view.layer else { return }
        let opacity = CABasicAnimation(keyPath:"opacity"); opacity.fromValue = 0; opacity.toValue = 1
        let transform = CABasicAnimation(keyPath:"transform")
        transform.fromValue = CATransform3DScale(CATransform3DMakeTranslation(0,-offset,0),scale,scale,1)
        transform.toValue = CATransform3DIdentity
        let group = CAAnimationGroup(); group.animations = [opacity,transform]
        group.duration = duration; group.beginTime = CACurrentMediaTime()+delay; group.fillMode = .backwards
        group.timingFunction = CAMediaTimingFunction(controlPoints:0.22,1,0.36,1)
        add(group,to:layer,key:"harbor-entrance")
    }
    static func snapshot(of view:NSView,in host:NSView) -> NSView? {
        guard !reduceMotion,host.window?.isVisible == true,view.bounds.width>0,view.bounds.height>0,
              let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { return nil }
        view.cacheDisplay(in:view.bounds,to:bitmap)
        let image = NSImage(size:view.bounds.size); image.addRepresentation(bitmap)
        let snapshot = TransitionSnapshot(frame:view.convert(view.bounds,to:host))
        snapshot.image = image; snapshot.imageScaling = .scaleAxesIndependently
        snapshot.wantsLayer = true; snapshot.setAccessibilityElement(false)
        return snapshot
    }
    static func fadePrevious(_ snapshot:NSView?,in host:NSView,duration:TimeInterval=0.42) {
        guard let snapshot,!reduceMotion else { return }
        host.addSubview(snapshot,positioned:.above,relativeTo:nil)
        snapshot.layer?.opacity = 0
        let fade = CABasicAnimation(keyPath:"opacity"); fade.fromValue = 1; fade.toValue = 0; fade.duration = duration
        fade.timingFunction = CAMediaTimingFunction(controlPoints:0.4,0,0.2,1)
        if let layer = snapshot.layer { add(fade,to:layer,key:"harbor-transition") }
        DispatchQueue.main.asyncAfter(deadline:.now()+duration) { [weak snapshot] in snapshot?.removeFromSuperview() }
    }
}
private final class TransitionSnapshot: NSImageView {
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}

import AppKit
import HarborKit
import CoreImage

/// Explicit opt-in keeps terminal text, fields, native checkboxes and file
/// selection out of press effects. Feedback observes events; it never sends an action.
protocol TactileTarget: NSView { var tactileStyle: TactileStyle { get } }
extension TactileTarget { var tactileStyle:TactileStyle { .button } }
/// Keep drawn hover colors in sync with the global pointer owner when AppKit
/// misses mouseExited during a page or window transition.
protocol PointerHoverAppearance: NSView {
    func updatePointerHover(_ hovered: Bool, animated: Bool)
}
enum TactileStyle {
    case button, primary, navigation, icon, tabAction, paneAction, hostCard, snippetCard, card, target, row
    var scale:CGFloat {
        switch self { case .button:return 0.962; case .primary:return 0.968; case .navigation:return 0.976
        case .paneAction:return 0.88; case .icon,.tabAction:return 0.9; case .hostCard,.card,.target:return 0.986; case .snippetCard:return 0.988; case .row:return 0.984 }
    }
    var pressDuration:Double { self == .paneAction ? 0.14 : self == .tabAction ? 0.12 : self == .icon || self == .row ? 0.06 : isCard ? 0.07 : 0.065 }
    var releaseDuration:Double { self == .paneAction ? 0.14 : self == .tabAction ? 0.12 : isCard || self == .row ? 0.24 : 0.22 }
    var isCard:Bool { self == .card || self == .hostCard || self == .snippetCard || self == .target }
    var lift:CGFloat { self == .hostCard ? -1.5 : self == .snippetCard || self == .card ? -1 : 0 }
    var down:CGFloat { self == .button || self == .primary || isCard ? 0.5 : 0 }
}

final class TactileFeedback {
    private weak var owner:NSView?
    private let style:TactileStyle
    private(set) var hovered = false, pressed = false
    private var needsFinish = false
    private var revision = 0
    private static var association:UInt8 = 0
    private static let live = NSHashTable<TactileFeedback>.weakObjects()
    private static weak var armed:NSView?, hoveredView:NSView?, keyView:NSView?
    private static weak var hoveredSurface:NSView?
    private static var monitor:Any?, trackingTimer:Timer?, observers:[NSObjectProtocol] = []
    private init(_ view:NSView,style:TactileStyle) { owner = view; self.style = style; view.wantsLayer = true; Self.live.add(self) }
    static func forView(_ view:NSView) -> TactileFeedback? {
        guard let target = view as? TactileTarget else { return nil }
        if let value = objc_getAssociatedObject(view,&association) as? TactileFeedback { return value }
        let value = TactileFeedback(view,style:target.tactileStyle)
        objc_setAssociatedObject(view,&association,value,.OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return value
    }
    static func target(from hit:NSView?) -> NSView? {
        var view = hit
        while let current = view {
            if let field = current as? NSTextField,field.isEditable || field.isSelectable { return nil }
            if current is NSTextView || current is VSwitch || current is NSTableView || current is NSPopUpButton { return nil }
            if current is TactileTarget { return current }
            view = current.superview
        }
        return nil
    }
    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseUp,.leftMouseDragged,.mouseMoved,.mouseEntered,.mouseExited,.keyDown,.keyUp]) { event in
            observe(event); return event
        }
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil,queue:.main) { _ in if ViewEntrance.reduceMotion { snapAll(preservingReducedMotion:true) } })
        observers.append(NotificationCenter.default.addObserver(forName:NSApplication.didResignActiveNotification,object:nil,queue:.main) { _ in finishAll() })
        for name in [NSWindow.willCloseNotification,NSWindow.didResignKeyNotification,NSWindow.didMiniaturizeNotification,NSWindow.didUpdateNotification] {
            observers.append(NotificationCenter.default.addObserver(forName:name,object:nil,queue:.main) { note in
                for feedback in live.allObjects {
                    guard let view = feedback.owner else { continue }
                    if view.window == nil || view.isHiddenOrHasHiddenAncestor || view.window?.isVisible != true || ((name == NSWindow.willCloseNotification || name == NSWindow.didResignKeyNotification || name == NSWindow.didMiniaturizeNotification) && view.window === (note.object as? NSWindow)) || (view as? NSControl)?.isEnabled == false { feedback.finish() }
                }
            })
        }
    }
    private static func hit(_ event:NSEvent) -> NSView? {
        guard let window = event.window else { return nil }
        return target(from: WindowOverlay.hit(in: window, at: event.locationInWindow))
    }
    private static func hover(_ view:NSView?) {
        guard hoveredView !== view else { return }
        let previous = hoveredView, previousSurface = hoveredSurface
        var surface = view
        while let current = surface, !(current is PointerHoverAppearance) { surface = current.superview }
        hoveredView = view; hoveredSurface = surface
        if let previous { forView(previous)?.update(hovered:false,pressed:armed === previous) }
        if let view { forView(view)?.update(hovered:true,pressed:armed === view) }
        // Tab action buttons are nested pointer targets. Moving into a child
        // keeps its tab hot. Retain that weak association through child removal.
        if previousSurface !== surface { (previousSurface as? PointerHoverAppearance)?.updatePointerHover(false,animated:true) }
        (surface as? PointerHoverAppearance)?.updatePointerHover(true,animated:true)
    }
    static func pointerEntered(_ view:NSView) {
        if view.window?.isVisible == true { hover(view) }
    }
    static func pointerExited(_ view:NSView) {
        if hoveredView === view { hover(nil) }
    }
    private static func observe(_ event:NSEvent) {
        switch event.type {
        case .mouseMoved:
            if armed != nil,NSEvent.pressedMouseButtons & 1 == 0 { release() }
            hover(hit(event))
        case .mouseEntered,.mouseExited:
            if let view = event.trackingArea?.owner as? NSView,view is TactileTarget {
                guard view.window != nil, event.window === view.window else { return }
                // Capture old layer colors before the target's existing hover
                // handler runs, then animate its new real state after delivery.
                let feedback = forView(view); feedback?.animateAppearanceAfterEvent()
                if event.type == .mouseEntered { hover(view) }
                else if hoveredView === view { hover(nil) }
            }
        case .leftMouseDown:
            let view = hit(event); hover(view); armed = view
            if let view { forView(view)?.update(hovered:true,pressed:true) }
            // NSButton can consume the release inside its native tracking loop.
            // This short-lived common-mode timer observes physical release and
            // drag-out without intercepting native hit testing or dispatch.
            trackingTimer?.invalidate()
            if view != nil {
                let timer = Timer(timeInterval:1.0/60,repeats:true) { _ in
                    guard let view = armed,let window = view.window,window.isVisible else { release(); return }
                    guard NSEvent.pressedMouseButtons & 1 != 0 else { release(); return }
                    let point = view.convert(window.convertPoint(fromScreen:NSEvent.mouseLocation),from:nil)
                    let inside = view.bounds.contains(point); hoveredView = inside ? view : nil
                    forView(view)?.update(hovered:inside,pressed:inside)
                }
                trackingTimer = timer; RunLoop.main.add(timer,forMode:.common)
            }
        case .leftMouseDragged:
            if let view = armed { let inside = view.bounds.contains(view.convert(event.locationInWindow,from:nil));forView(view)?.update(hovered:inside,pressed:inside) }
        case .leftMouseUp: release(); hover(hit(event))
        case .keyDown:
            guard [36,76,49].contains(event.keyCode),event.modifierFlags.intersection([.command,.control,.option]).isEmpty,!event.isARepeat,
                  let view = target(from:event.window?.firstResponder as? NSView) else { return }
            keyView = view; forView(view)?.update(hovered:hoveredView === view,pressed:true)
        case .keyUp:
            if [36,76,49].contains(event.keyCode),let view = keyView { forView(view)?.update(hovered:hoveredView === view,pressed:false); keyView = nil }
        default: break
        }
    }
    private static func release() {
        trackingTimer?.invalidate(); trackingTimer = nil
        if let view = armed { forView(view)?.update(hovered:hoveredView === view,pressed:false) }
        armed = nil
    }
    static func snapAll(preservingReducedMotion:Bool = false) {
        for feedback in live.allObjects where !preservingReducedMotion || feedback.style != .paneAction {
            if let layer = feedback.owner?.layer { for key in layer.animationKeys() ?? [] where key.hasPrefix("harbor-tactile") { layer.removeAnimation(forKey:key) } }
        }
    }
    static func finishAll() {
        release(); keyView = nil
        live.allObjects.forEach { $0.finish() }
        hoveredView = nil; hoveredSurface = nil
    }
    func finish() {
        let ownsHover = owner.map { Self.hoveredView === $0 || Self.hoveredSurface === $0 } ?? false
        // Hidden pages are checked on every window update. Once their feedback
        // is clean, writing the same layer state again schedules another update.
        guard needsFinish || ownsHover else { return }
        needsFinish = false
        revision += 1; hovered = false; pressed = false
        if Self.hoveredView === owner || Self.hoveredSurface === owner {
            let surface = Self.hoveredSurface
            Self.hoveredView = nil; Self.hoveredSurface = nil
            if surface !== owner { (surface as? PointerHoverAppearance)?.updatePointerHover(false,animated:false) }
        }
        (owner as? PointerHoverAppearance)?.updatePointerHover(false, animated:false)
        guard let layer = owner?.layer else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for key in layer.animationKeys() ?? [] where key.hasPrefix("harbor-tactile") { layer.removeAnimation(forKey:key) }
        // A host-drop target keeps its semantic scale when settings clear
        // transient press feedback; it is not a stale mouse-down transform.
        layer.transform = ViewEntrance.transform(for: layer, scale: (owner as? HostGroupChip)?.hostDropScale ?? 1)
        layer.filters = nil
        if style == .hostCard || style == .snippetCard, let owner { vApplySurfaceShadow(owner) }
        CATransaction.commit()
    }
    func update(hovered:Bool,pressed:Bool) {
        guard self.hovered != hovered || self.pressed != pressed else { return }
        needsFinish = true
        self.hovered = hovered; self.pressed = pressed
        guard let owner,let layer = owner.layer else { return }
        guard (owner as? NSControl)?.isEnabled != false,owner.window?.isVisible == true,!owner.isHiddenOrHasHiddenAncestor else { finish(); return }
        let childHovered = Self.hoveredSurface === owner && Self.hoveredView !== owner
        (owner as? PointerHoverAppearance)?.updatePointerHover(hovered || childHovered, animated:true)
        let current = layer.presentation()?.transform ?? layer.transform
        updateShadow()
        let scale:CGFloat = pressed ? style.scale : (owner as? HostGroupChip)?.hostDropScale ?? 1
        let y:CGFloat = pressed ? style.down : hovered ? style.lift : 0
        let final = ViewEntrance.transform(for:layer,scale:scale,offset:CGPoint(x:0,y:owner.isFlipped ? y : -y))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.transform = final
        if style == .primary,pressed {
            let vector = CIVector(x:0.94,y:0,z:0,w:0),green = CIVector(x:0,y:0.94,z:0,w:0),blue = CIVector(x:0,y:0,z:0.94,w:0)
            layer.filters = CIFilter(name:"CIColorMatrix",parameters:["inputRVector":vector,"inputGVector":green,"inputBVector":blue]).map { [$0] }
        } else { layer.filters = nil }
        let motion = CABasicAnimation(keyPath:"transform"); motion.fromValue = current; motion.toValue = final
        motion.duration = pressed ? style.pressDuration : style.releaseDuration
        motion.timingFunction = style == .tabAction || style == .paneAction ? CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
            : pressed ? CAMediaTimingFunction(controlPoints:0.2,0,0.4,1) : CAMediaTimingFunction(controlPoints:0.34,style.isCard || style == .row ? 1.36 : 1.42,0.64,1)
        if ViewEntrance.reduceMotion && style != .paneAction { layer.removeAnimation(forKey:"harbor-tactile-transform") }
        else { ViewEntrance.add(motion,to:layer,key:"harbor-tactile-transform",owner:owner,reducedMotion:style == .paneAction ? .preserve:.suppress) }
        CATransaction.commit()
    }
    func animateAppearanceAfterEvent() {
        guard let owner,let layer = owner.layer,!ViewEntrance.reduceMotion else { return }
        // These controls already animate painted foreground and surfaces on
        // one color clock. A second layer animation would mask those frames.
        if owner is TBtn { return }
        if let button = owner as? HBtn,button.style == .danger { return }
        needsFinish = true
        let old = layer.presentation() ?? layer
        let background = old.backgroundColor,border = old.borderColor
        revision += 1; let token = revision
        DispatchQueue.main.async { [weak self,weak owner] in
            guard let self,self.revision == token,let owner,owner.window?.isVisible == true,!owner.isHiddenOrHasHiddenAncestor else { return }
            self.updateShadow()
            for (path,from,to) in [("backgroundColor",background,layer.backgroundColor),("borderColor",border,layer.borderColor)] {
                guard from != to else { continue }
                let animation = CABasicAnimation(keyPath:path)
                animation.fromValue = from ?? to.flatMap { NSColor(cgColor:$0)?.withAlphaComponent(0).cgColor } ?? NSColor.clear.cgColor
                animation.toValue = to ?? from.flatMap { NSColor(cgColor:$0)?.withAlphaComponent(0).cgColor } ?? NSColor.clear.cgColor
                animation.duration = 0.16; animation.timingFunction = CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                ViewEntrance.add(animation,to:layer,key:"harbor-tactile-"+path)
            }
        }
    }
    private func updateShadow() {
        guard style == .hostCard || style == .snippetCard,let owner,let layer = owner.layer else { return }
        let old = layer.presentation() ?? layer
        let fromRadius = old.shadowRadius,fromOffset = old.shadowOffset,fromColor = old.shadowColor
        let hot = hovered && !pressed
        let shadow = vSurfaceShadow(hovered: hot, flipped: owner.isFlipped)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        vApplySurfaceShadow(owner, hovered: hot)
        layer.shadowColor = (shadow.shadowColor as? NSColor)?.cgColor; layer.shadowOpacity = 1
        layer.shadowRadius = shadow.shadowBlurRadius; layer.shadowOffset = shadow.shadowOffset
        if !ViewEntrance.reduceMotion {
            let changes:[(String,Any?,Any?)] = [("shadowRadius",fromRadius,layer.shadowRadius),("shadowOffset",NSValue(size:fromOffset),NSValue(size:layer.shadowOffset)),("shadowColor",fromColor,layer.shadowColor)]
            for (path,from,to) in changes {
                let animation = CABasicAnimation(keyPath:path); animation.fromValue = from; animation.toValue = to
                animation.duration = pressed ? style.pressDuration : 0.2
                animation.timingFunction = pressed ? CAMediaTimingFunction(controlPoints:0.2,0,0.4,1) : CAMediaTimingFunction(controlPoints:0.25,0.1,0.25,1)
                ViewEntrance.add(animation,to:layer,key:"harbor-tactile-"+path)
            }
        }
        CATransaction.commit()
    }
}

extension HBtn:TactileTarget { var tactileStyle:TactileStyle { style == .primary || superview is VSplit ? .primary : .button } }
extension TBtn:TactileTarget {}
extension VIconBtn:TactileTarget { var tactileStyle:TactileStyle { .icon } }
extension SideItem:TactileTarget { var tactileStyle:TactileStyle { .navigation } }
extension SidebarAccountChip:TactileTarget { var tactileStyle:TactileStyle { .navigation } }
extension KnownHostCard:TactileTarget { var tactileStyle:TactileStyle { .hostCard } }
extension HostCard:TactileTarget { var tactileStyle:TactileStyle { .hostCard } }
extension SnippetCard:TactileTarget { var tactileStyle:TactileStyle { .snippetCard } }
extension HostGroupChip:TactileTarget {}
extension HostModeButton:TactileTarget {}
extension AppearanceAppThemeButton:TactileTarget { var tactileStyle:TactileStyle { .card } }
extension AppearanceThemeButton:TactileTarget { var tactileStyle:TactileStyle { .card } }
extension ModalCloseButton:TactileTarget { var tactileStyle:TactileStyle { .icon } }
extension VMenuItem:TactileTarget { var tactileStyle:TactileStyle { .row } }
extension PalRow:TactileTarget { var tactileStyle:TactileStyle { .row } }
extension NotifRow:TactileTarget { var tactileStyle:TactileStyle { .row } }
extension SftpHostRow:TactileTarget { var tactileStyle:TactileStyle { .target } }
extension SSHFlowButton:TactileTarget {
    var tactileStyle:TactileStyle {
        if kind == .menu { return .row }
        return kind == .primary ? .primary : glyph != nil && text.isEmpty ? .icon : .button
    }
}
// .navbtn and .crumb have immediate hover colors and no active transform.
// Keeping them out also prevents the generic layer-color hover observer.
extension TitlebarIconButton:TactileTarget { var tactileStyle:TactileStyle { .icon } }

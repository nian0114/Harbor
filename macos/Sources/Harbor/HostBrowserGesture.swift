import AppKit
import HarborKit

/// Non-blocking native event handling: no tracking loop swallows timers, Escape,
/// window changes or the second click while waiting for a long press.
final class HostBrowserGesture {
    var hit: ((NSEvent) -> String?)?
    var onSingle: ((String) -> Void)?
    var onDouble: ((String) -> Void)?
    var onBegin: ((String,NSPoint) -> Void)?
    var onMove: ((NSPoint) -> Void)?
    var onEnd: ((Bool) -> Void)?
    private var monitor: Any?, observers:[NSObjectProtocol] = []
    private var hold: DispatchWorkItem?, single: DispatchWorkItem?
    private var pressed: String?, origin = NSPoint.zero, latest = NSPoint.zero
    private var clicks = 0, moved = false
    private(set) var dragging = false
    weak var window: NSWindow?

    func attach(to window:NSWindow?) {
        cancel(); detach(); self.window = window
        guard let window else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.leftMouseDragged,.leftMouseUp,.keyDown]) { [weak self] event in
            guard let self,event.window === self.window else { return event }
            return self.handle(event)
        }
        for name in [NSWindow.didResignKeyNotification,NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName:name,object:window,queue:.main) { [weak self] _ in self?.cancel() })
        }
    }
    private func detach() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        observers.forEach(NotificationCenter.default.removeObserver); observers.removeAll()
    }
    deinit { hold?.cancel(); single?.cancel(); detach() }
    func click(_ id:String,count:Int) {
        single?.cancel(); single = nil
        if count > 1 { onDouble?(id); return }
        let task = DispatchWorkItem { [weak self] in self?.single = nil; self?.onSingle?(id) }
        single = task
        DispatchQueue.main.asyncAfter(deadline:.now()+max(0.22,NSEvent.doubleClickInterval),execute:task)
    }
    func cancel() {
        hold?.cancel(); hold = nil; single?.cancel(); single = nil
        let active = dragging
        pressed = nil; dragging = false; moved = false
        if active { onEnd?(false) }
    }
    @discardableResult func handle(_ event:NSEvent) -> NSEvent? {
        if event.type == .keyDown {
            if event.keyCode == 53,pressed != nil { cancel(); return nil }
            return event
        }
        if event.type == .leftMouseDown {
            guard let id = hit?(event) else { cancel(); return event }
            cancel(); pressed = id; clicks = event.clickCount
            origin = event.locationInWindow; latest = origin; moved = false
            if clicks == 1 {
                let task = DispatchWorkItem { [weak self] in
                    guard let self,let id = self.pressed,!self.moved else { return }
                    self.dragging = true; self.onBegin?(id,self.latest)
                }
                hold = task; DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:task)
            }
            return nil
        }
        guard let id = pressed else { return event }
        latest = event.locationInWindow
        if event.type == .leftMouseDragged {
            if dragging { onMove?(latest) }
            else if hypot(latest.x-origin.x,latest.y-origin.y) > 8 { moved = true; hold?.cancel() }
            return nil
        }
        if event.type == .leftMouseUp {
            hold?.cancel(); hold = nil; pressed = nil
            if dragging { onMove?(latest); dragging = false; onEnd?(true) }
            else if !moved { click(id,count:clicks) }
            return nil
        }
        return event
    }
}

final class HostDragSlot:NSView {
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override init(frame:NSRect) { super.init(frame:frame); wantsLayer = true; setAccessibilityIdentifier("host-drag-slot") }
    required init?(coder:NSCoder) { nil }
    override func draw(_ dirtyRect:NSRect) {
        let path = NSBezierPath(roundedRect:bounds.insetBy(dx:1,dy:1),xRadius:10,yRadius:10)
        NSColor(calibratedRed:47/255,green:124/255,blue:246/255,alpha:0.06).setFill(); path.fill()
        NSColor(calibratedRed:122/255,green:174/255,blue:252/255,alpha:1).setStroke()
        path.lineWidth = 1.5; path.setLineDash([5,3],count:2,phase:0); path.stroke()
    }
}

final class HostDragGhost:NSView {
    let hint = NSTextField(labelWithString:"")
    private let title = NSTextField(labelWithString:"")
    private let tile = PassView(), surface = PassView()
    private let backdrop = NSVisualEffectView()
    init(host:HostRec) {
        super.init(frame:.zero)
        setAccessibilityIdentifier("host-drag-ghost"); wantsLayer = true
        layer?.masksToBounds = false
        if #available(macOS 14, *) { clipsToBounds = false }
        backdrop.blendingMode = .withinWindow; backdrop.material = .popover; backdrop.state = .active
        backdrop.wantsLayer = true; backdrop.layer?.cornerRadius = 11; backdrop.layer?.masksToBounds = true
        addSubview(backdrop)
        surface.wantsLayer = true; surface.layer?.cornerRadius = 11
        surface.layer?.hbBgResolver = { Theme.dyn("card").withAlphaComponent(0.96).cgColor }
        surface.layer?.hbBorder = "blue"; surface.layer?.borderWidth = 1.5; addSubview(surface)
        let shadow = NSShadow(); shadow.shadowColor = Theme.RGBA(0x0f1c3a,0.24).color
        shadow.shadowBlurRadius = 17; shadow.shadowOffset = NSSize(width:0,height:-14); self.shadow = shadow
        let style=osTile(host.os)
        tile.wantsLayer=true;tile.layer?.cornerRadius=7;tile.layer?.backgroundColor=style.bg.color.cgColor
        let icon=NSImageView(image:hbIcon(style.icon,size:20,tint:.white));icon.frame=NSRect(x:3,y:3,width:20,height:20)
        tile.addSubview(icon);addSubview(tile)
        title.stringValue = host.label;title.font = .systemFont(ofSize:13,weight:.bold);title.hbText="text"
        title.lineBreakMode = .byTruncatingTail; addSubview(title)
        hint.font = .systemFont(ofSize:11,weight:.medium);hint.hbText="blue";hint.lineBreakMode = .byTruncatingTail
        addSubview(hint); fit()
    }
    func setHint(_ text:String) { guard hint.stringValue != text else { return }; hint.stringValue = text; fit() }
    private func fit() {
        let titleSize = title.intrinsicContentSize, hintSize = hint.intrinsicContentSize
        let textWidth = max(titleSize.width,hintSize.width)
        let textHeight = ceil(titleSize.height)+1+ceil(hintSize.height)
        let width = max(170,29+26+9+ceil(textWidth)), height = 19+max(26,textHeight)
        let top = frame.maxY
        frame = NSRect(x:frame.minX,y:top-height,width:width,height:height)
        backdrop.frame = bounds; surface.frame = bounds
        tile.frame = NSRect(x:14.5,y:(height-26)/2,width:26,height:26)
        let textY = (height-textHeight)/2, x:CGFloat = 49.5
        hint.frame = hint.frame(forAlignmentRect:NSRect(x:x,y:textY,width:width-x-14.5,height:ceil(hintSize.height)))
        title.frame = title.frame(forAlignmentRect:NSRect(x:x,y:textY+ceil(hintSize.height)+1,width:width-x-14.5,height:ceil(titleSize.height)))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if let layer { layer.transform = ViewEntrance.transform(for:layer,scale:1.02) }
        CATransaction.commit()
    }
    required init?(coder:NSCoder) { nil }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}

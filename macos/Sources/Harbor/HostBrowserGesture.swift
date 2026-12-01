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
    init(host:HostRec) {
        super.init(frame:NSRect(x:0,y:0,width:290,height:58))
        setAccessibilityIdentifier("host-drag-ghost"); wantsLayer = true
        layer?.cornerRadius = 11; layer?.hbBg = "card"; layer?.hbBorder = "blue"; layer?.borderWidth = 1.5
        let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.24)
        shadow.shadowBlurRadius = 34; shadow.shadowOffset = NSSize(width:0,height:-14); self.shadow = shadow
        let style=osTile(host.os),tile=NSView(frame:NSRect(x:12,y:16,width:26,height:26))
        tile.wantsLayer=true;tile.layer?.cornerRadius=7;tile.layer?.backgroundColor=style.bg.color.cgColor
        let icon=NSImageView(image:hbIcon(style.icon,size:16,tint:.white));icon.frame=NSRect(x:5,y:5,width:16,height:16)
        tile.addSubview(icon);addSubview(tile)
        let title=NSTextField(labelWithString:host.label);title.font = .systemFont(ofSize:13,weight:.bold);title.hbText="text"
        title.lineBreakMode = .byTruncatingTail; title.frame=NSRect(x:42,y:31,width:236,height:17);addSubview(title)
        hint.font = .systemFont(ofSize:11,weight:.medium);hint.hbText="blue";hint.lineBreakMode = .byTruncatingTail
        hint.frame=NSRect(x:42,y:11,width:236,height:16);addSubview(hint)
    }
    required init?(coder:NSCoder) { nil }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
}

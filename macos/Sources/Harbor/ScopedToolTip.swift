import AppKit

/// Native tooltip registrations are geometric snapshots. Revalidate their
/// geometry, content and live hit before answering a delayed AppKit callback.
/// No polling, event monitors or window-update observers are needed.
final class ScopedToolTip:NSObject,NSViewToolTipOwner {
    private weak var host:NSView?
    private weak var observedWindow:NSWindow?
    private var observers:[NSObjectProtocol] = []
    private var suspended = false
    private(set) var tag:NSView.ToolTipTag?
    private var registeredRect:NSRect = .zero,registeredWindowRect:NSRect = .zero
    var text:String? { didSet { if text != oldValue { remove();update() } } }
    var textAt:((NSPoint)->String?)?
    var region:(()->NSRect)?
    var enabled:(()->Bool)?

    init(in view:NSView) { host = view;super.init() }
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }
    private var rect:NSRect {
        guard let host else { return .zero }
        return (region?() ?? host.bounds).intersection(host.visibleRect).intersection(host.bounds)
    }
    func remove() {
        if let tag { host?.removeToolTip(tag);self.tag = nil }
        registeredRect = .zero;registeredWindowRect = .zero
    }
    func update() {
        guard enabled?() != false,text?.isEmpty == false || textAt != nil else {
            remove();observers.forEach { NotificationCenter.default.removeObserver($0) };observers = []
            observedWindow = nil;return
        }
        let window = host?.window
        if observedWindow !== window {
            remove()
            observers.forEach { NotificationCenter.default.removeObserver($0) };observers = []
            observedWindow = window
            suspended = false
            if let window {
                for name in [NSWindow.didResignKeyNotification,NSWindow.willCloseNotification,
                             NSWindow.didMiniaturizeNotification,NSWindow.willBeginSheetNotification] {
                    observers.append(NotificationCenter.default.addObserver(forName:name,object:window,queue:.main) { [weak self] _ in
                        self?.suspended = true;self?.remove()
                    })
                }
                for name in [NSWindow.didBecomeKeyNotification,NSWindow.didDeminiaturizeNotification,NSWindow.didEndSheetNotification] {
                    observers.append(NotificationCenter.default.addObserver(forName:name,object:window,queue:.main) { [weak self] _ in
                        self?.suspended = false;self?.update()
                    })
                }
            }
        }
        let current = rect
        guard let host,window != nil,!suspended,window?.attachedSheet == nil,!host.isHiddenOrHasHiddenAncestor,enabled?() != false,
              text?.isEmpty == false || textAt != nil,!current.isNull,!current.isEmpty else { remove();return }
        let inWindow = host.convert(current,to:nil)
        guard tag == nil || current != registeredRect || inWindow != registeredWindowRect else { return }
        remove();registeredRect = current;registeredWindowRect = inWindow
        tag = host.addToolTip(current,owner:self,userData:nil)
    }
    private func content(at point:NSPoint) -> String? {
        if let textAt { return textAt(point) }
        return text
    }
    private func ownsHit(_ point:NSPoint,in window:NSWindow,host:NSView) -> Bool {
        guard let root = window.contentView,let hit = root.hitTest(root.convert(point,from:nil)),
              hit === host || hit.isDescendant(of:host) else { return false }
        // An ancestor hint must not claim buttons, editable/selectable fields
        // or a child which has a more specific tooltip of its own.
        var candidate:NSView? = hit
        while let view = candidate,view !== host {
            if view.toolTip?.isEmpty == false { return false }
            if let field = view as? NSTextField {
                if field.isEditable || field.isSelectable { return false }
            } else if let image = view as? NSImageView,!image.isEditable {
                // Decorative glyphs belong to their enclosing target.
            } else if view is NSControl || view is NSTextView { return false }
            candidate = view.superview
        }
        candidate = host
        while let view = candidate {
            if view.isHidden || view.alphaValue <= 0.01 { return false }
            candidate = view.superview
        }
        return true
    }
    func view(_ view:NSView,stringForToolTip tag:NSView.ToolTipTag,point:NSPoint,userData:UnsafeMutableRawPointer?) -> String {
        guard let host,view === host,tag == self.tag,!suspended,enabled?() != false,
              let window = host.window,window === observedWindow,window.isVisible,!window.isMiniaturized,
              window.attachedSheet == nil,!host.isHiddenOrHasHiddenAncestor,NSEvent.pressedMouseButtons == 0,
              rect == registeredRect,host.convert(rect,to:nil) == registeredWindowRect,
              registeredRect.contains(point) else { return "" }
        let mouse = window.mouseLocationOutsideOfEventStream,localMouse = host.convert(mouse,from:nil)
        guard registeredRect.contains(localMouse),ownsHit(mouse,in:window,host:host),
              ownsHit(host.convert(point,to:nil),in:window,host:host),
              let value = content(at:point),!value.isEmpty,content(at:localMouse) == value else { return "" }
        return value
    }
}

/// Store the public tooltip value without installing NSView's ancestor-wide
/// registration. These bases share one validation and lifecycle policy.
class ScopedToolTipView:NSView {
    private var hintText:String?
    private(set) lazy var scopedToolTip:ScopedToolTip = {
        let hint = ScopedToolTip(in:self)
        hint.textAt = { [weak self] point in self?.scopedToolTipText(at:point) }
        hint.enabled = { [weak self] in self?.toolTip?.isEmpty == false }
        return hint
    }()
    override var toolTip:String? { get { hintText } set { hintText = newValue;scopedToolTip.text = newValue } }
    override func accessibilityHelp() -> String? { super.accessibilityHelp() ?? toolTip }
    func scopedToolTipText(at point:NSPoint) -> String? { toolTip }
    override func updateTrackingAreas() { super.updateTrackingAreas();scopedToolTip.update() }
    override func layout() { super.layout();scopedToolTip.update() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();scopedToolTip.update() }
    override func viewDidHide() { super.viewDidHide();scopedToolTip.remove() }
    override func viewDidUnhide() { super.viewDidUnhide();scopedToolTip.update() }
}

class ScopedToolTipButton:NSButton {
    private var hintText:String?
    private(set) lazy var scopedToolTip = ScopedToolTip(in:self)
    override var toolTip:String? { get { hintText } set { hintText = newValue;scopedToolTip.text = newValue } }
    override func accessibilityHelp() -> String? { super.accessibilityHelp() ?? toolTip }
    override func updateTrackingAreas() { super.updateTrackingAreas();scopedToolTip.update() }
    override func layout() { super.layout();scopedToolTip.update() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();scopedToolTip.update() }
    override func viewDidHide() { super.viewDidHide();scopedToolTip.remove() }
    override func viewDidUnhide() { super.viewDidUnhide();scopedToolTip.update() }
}

class ScopedToolTipControl:NSControl {
    private var hintText:String?
    private(set) lazy var scopedToolTip = ScopedToolTip(in:self)
    override var toolTip:String? { get { hintText } set { hintText = newValue;scopedToolTip.text = newValue } }
    override func accessibilityHelp() -> String? { super.accessibilityHelp() ?? toolTip }
    override func updateTrackingAreas() { super.updateTrackingAreas();scopedToolTip.update() }
    override func layout() { super.layout();scopedToolTip.update() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow();scopedToolTip.update() }
    override func viewDidHide() { super.viewDidHide();scopedToolTip.remove() }
    override func viewDidUnhide() { super.viewDidUnhide();scopedToolTip.update() }
}

import AppKit

/// Logical focus remains available for typing and accessibility. Decorative
/// control rings follow keyboard navigation, rather than AppKit's automatic
/// choice of the first responder when a window opens.
enum KeyboardFocusVisibility {
    private static var association: UInt8 = 0
    private static var monitor: Any?
    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { routeEvent($0) }
    }
    static func routeEvent(_ event: NSEvent, in owner: NSWindow? = nil) -> NSEvent? {
        observe(event,in:owner)
        // Native alerts and titled accessory sheets do not use our window
        // subclasses. Handle their form fields through the same dispatcher.
        if let window = owner ?? event.window ?? NSApp?.keyWindow,
           FormKeyboardNavigation.handle(event,in:window) { return nil }
        return event
    }
    static func isVisible(in window: NSWindow?) -> Bool {
        guard let window else { return false }
        return (objc_getAssociatedObject(window, &association) as? NSNumber)?.boolValue ?? false
    }
    static func observe(_ event: NSEvent, in owner: NSWindow? = nil) {
        guard let window = owner ?? event.window ?? NSApp?.keyWindow else { return }
        let visible: Bool
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: visible = false
        case .keyDown:
            guard event.modifierFlags.intersection([.command, .control, .option]).isEmpty,
                  [48, 123, 124, 125, 126, 115, 119, 116, 121, 36, 76, 49].contains(event.keyCode) else { return }
            visible = true
        default: return
        }
        guard visible != isVisible(in: window) else { return }
        objc_setAssociatedObject(window, &association, NSNumber(value: visible), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        if let content = window.contentView { refreshVisible(in: content) }
    }
    static func refreshVisible(in view: NSView) {
        guard !view.isHidden else { return }
        view.noteFocusRingMaskChanged()
        (view as? KeyboardFocusAppearance)?.refreshKeyboardFocusAppearance()
        view.needsDisplay = true
        view.subviews.forEach(refreshVisible)
    }
}

protocol KeyboardFocusAppearance: AnyObject {
    func refreshKeyboardFocusAppearance()
}

/// Retain each control's intentional .none/.exterior preference and all native
/// key handling. Only its automatic focus decoration is conditional.
class FocusVisibleButton: ScopedToolTipButton {
    override func viewDidUnhide() {
        super.viewDidUnhide()
        noteFocusRingMaskChanged()
        (self as? KeyboardFocusAppearance)?.refreshKeyboardFocusAppearance()
    }
    private var requestedRing: NSFocusRingType = .default
    override var focusRingType: NSFocusRingType {
        get { KeyboardFocusVisibility.isVisible(in: window) ? requestedRing : .none }
        set { requestedRing = newValue }
    }
}

class FocusVisibleView: ScopedToolTipView {
    override func viewDidUnhide() {
        super.viewDidUnhide()
        noteFocusRingMaskChanged()
        (self as? KeyboardFocusAppearance)?.refreshKeyboardFocusAppearance()
    }
    private var requestedRing: NSFocusRingType = .default
    override var focusRingType: NSFocusRingType {
        get { KeyboardFocusVisibility.isVisible(in: window) ? requestedRing : .none }
        set { requestedRing = newValue }
    }
}

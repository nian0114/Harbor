import AppKit
import ObjectiveC

/// Keep root overlays in the same display and hit-test order regardless of
/// which one opened last. A compositor zPosition alone does not route clicks.
enum WindowOverlay {
    enum Order: Int { case menu = 60, notification = 70, modal = 80, toast = 90, hostGhost = 200 }
    private static var orderKey: UInt8 = 0

    static func attach(_ view: NSView, to root: NSView, order: Order) {
        objc_setAssociatedObject(view, &orderKey, NSNumber(value: order.rawValue), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        let higher = root.subviews.first { candidate in
            let assigned = (objc_getAssociatedObject(candidate, &orderKey) as? NSNumber)?.intValue ?? 0
            // Existing drag guides/ghosts already declare their higher z levels.
            return max(CGFloat(assigned), candidate.layer?.zPosition ?? 0) > CGFloat(order.rawValue)
        }
        root.addSubview(view, positioned: higher == nil ? .above : .below, relativeTo: higher)
    }

    static func hit(in window: NSWindow, at locationInWindow: NSPoint) -> NSView? {
        guard let root = window.contentView else { return nil }
        // NSView.hitTest takes a point in its superview's coordinate system,
        // which can differ from a flipped content view's local coordinates.
        let point = root.superview?.convert(locationInWindow, from: nil) ?? locationInWindow
        return root.hitTest(point)
    }
}

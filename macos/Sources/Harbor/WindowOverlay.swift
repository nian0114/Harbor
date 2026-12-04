import AppKit
import ObjectiveC

/// Keep root overlays in the same display and hit-test order regardless of
/// which one opened last. A compositor zPosition alone does not route clicks.
enum WindowOverlay {
    enum Order: Int { case menu = 60, notification = 70, palette = 80, toast = 90 }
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

    static func containsHit(in overlay: NSView, at locationInWindow: NSPoint) -> Bool {
        guard let root = overlay.window?.contentView else { return false }
        // NSView.hitTest takes a point in its superview's coordinate system,
        // which can differ from a flipped content view's local coordinates.
        let point = root.superview?.convert(locationInWindow, from: nil) ?? locationInWindow
        guard let hit = root.hitTest(point) else { return false }
        return hit === overlay || hit.isDescendant(of: overlay)
    }
}

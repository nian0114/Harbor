#if canImport(AppKit)
import AppKit

extension Theme {
    private static var inheritedPresentation: (color: RGBA, target: RGBA)?
    private static let inheritedFields = NSHashTable<NSTextField>.weakObjects()
    private static let inheritedDrawingViews = NSHashTable<NSView>.weakObjects()

    /// CSS's inherited body foreground is distinct from explicit var(--text).
    /// An explicit scope (for example .modal) ends inheritance from body.
    public static func inheritedTextColor(in view: NSView) -> NSColor {
        var ancestor: NSView? = view
        while let current = ancestor {
            if let token = current.hbForegroundScope { return c(token).color }
            ancestor = current.superview
        }
        let target = text
        // Direct Theme changes outside the application's transition must still
        // resolve correctly, including tests and non-application clients.
        return (inheritedPresentation?.target == target ? inheritedPresentation?.color : nil)?.color ?? target.color
    }

    public static func presentInheritedText(_ color: RGBA, toward target: RGBA) {
        inheritedPresentation = (color, target)
        refreshInheritedText()
    }

    public static func clearInheritedTextPresentation() {
        inheritedPresentation = nil
        refreshInheritedText()
    }

    /// A frame of this animation must not rerun all layer resolvers: those own
    /// independent hover, focus, shadow and terminal palette transitions.
    public static func refreshInheritedText() {
        for field in inheritedFields.allObjects {
            let color = inheritedTextColor(in: field)
            if field.textColor != color { field.textColor = color }
        }
        for view in inheritedDrawingViews.allObjects { view.needsDisplay = true }
    }

    static func trackInheritedText(_ field: NSTextField, inherited: Bool) {
        if inherited { inheritedFields.add(field) } else { inheritedFields.remove(field) }
    }

    public static func observeInheritedTextDrawing(in view: NSView) {
        inheritedDrawingViews.add(view)
    }
}

extension NSView {
    /// Native counterpart of an ancestor's explicit CSS color declaration.
    public var hbForegroundScope: String? {
        get { Theme.reg.object(forKey: self)?["foregroundScope"] as? String }
        set {
            precondition(newValue != "inherit")
            Theme.bindLayer(self, "foregroundScope", newValue)
            Theme.refreshInheritedText()
        }
    }
}
#endif

import AppKit

/// Terminal/canvas responders consume ordinary Return before AppKit can invoke
/// an overlay button. Route only the selected session's visible state action.
enum SessionStateAction {
    static func handle(_ event: NSEvent, in window: NSWindow, tab: TermTab,
                       overlaysOpen: Bool) -> Bool {
        guard event.type == .keyDown, [36, 76].contains(event.keyCode),
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              window.attachedSheet == nil, !overlaysOpen,
              let button = tab.stateDefaultAction, button.isEnabled,
              button.window === window, !button.isHiddenOrHasHiddenAncestor,
              let focus = window.firstResponder as? NSView,
              focus.isDescendant(of: tab.view),
              !(focus is NSTextView), !(focus is NSTextField) else { return false }
        if let input = focus as? NSTextInputClient, input.hasMarkedText() { return false }
        button.performClick(nil)
        return true
    }
}

import AppKit

/// Store the control behind a shared field editor, rather than the editor itself.
/// A removed overlay must never receive focus, nor may a bookmark cross windows.
final class FocusBookmark {
    private weak var target: NSView?
    private weak var owner: NSWindow?
    private let selection: NSRange?

    init(window: NSWindow) {
        owner = window
        selection = (window.firstResponder as? NSTextView)?.selectedRange()
        if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor {
            target = editor.delegate as? NSView
        } else {
            target = window.firstResponder as? NSView
        }
    }

    func belongs(to view: NSView) -> Bool {
        target.map { $0 === view || $0.isDescendant(of: view) } ?? false
    }

    @discardableResult
    func restore(in window: NSWindow, within scope: NSView? = nil) -> Bool {
        guard window === owner, window.attachedSheet == nil, let target,
              target.window === window, !target.isHiddenOrHasHiddenAncestor,
              scope.map({ belongs(to: $0) }) ?? true
        else { return false }
        guard window.makeFirstResponder(target) else { return false }
        if let selection, let editor = window.firstResponder as? NSTextView,
           editor === target || (editor.isFieldEditor && editor.delegate as? NSView === target) {
            let count = editor.string.utf16.count
            let start = min(selection.location, count)
            editor.setSelectedRange(NSRange(location: start, length: min(selection.length, count - start)))
        }
        return true
    }
}

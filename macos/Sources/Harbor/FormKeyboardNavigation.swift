import AppKit

/// Custom input widgets can join the form loop without inheriting NSControl.
protocol FormKeyboardControl: AnyObject {}

/// Views that own an explicit keyboard region (for example the SSH onboarding
/// actions, which remain tabbable after the editable fields hide on failure).
protocol FormKeyboardRegion: AnyObject {}

/// Rebuild form traversal from the mounted controls, rather than relying on a
/// key-view loop computed before a page, authentication mode or sheet changed.
enum FormKeyboardNavigation {
    static func editText(_ event:NSEvent, in window:NSWindow, fieldsOnly:Bool) -> Bool {
        guard event.type == .keyDown, window.attachedSheet == nil,
              event.modifierFlags.intersection([.command,.shift,.option,.control]) == .command,
              let editor = window.firstResponder as? NSTextView,
              !fieldsOnly || editor.isFieldEditor else { return false }
        let action: Selector
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": action = #selector(NSText.selectAll(_:))
        case "c": action = #selector(NSText.copy(_:))
        case "x": action = #selector(NSText.cut(_:))
        case "v": action = #selector(NSText.paste(_:))
        default: return false
        }
        return editor.tryToPerform(action, with:window)
    }

    private struct PositionedControl {
        let view: NSView
        let rect: NSRect
        let order: Int
    }
    @discardableResult
    static func handle(_ event: NSEvent, in window: NSWindow) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command,.shift,.option,.control])
        guard event.type == .keyDown, event.keyCode == 48,
              modifiers.isEmpty || modifiers == .shift, window.attachedSheet == nil,
              let content = window.contentView, !VMenu.isOpen(in:window) else { return false }
        let editor = window.firstResponder as? NSTextView
        guard editor?.hasMarkedText() != true else { return false }
        let owner = editor?.isFieldEditor == true ? editor?.delegate as? NSView : window.firstResponder as? NSView
        let modal = window is ModalWindow
        let inRegion = owner.map { start in
            sequence(first: start, next: { $0.superview }).contains { $0 is FormKeyboardRegion }
        } ?? false
        if !modal {
            // PTY/remote desktop Tab and native table navigation belong to the
            // focused widget. Standalone text editors retain native indentation.
            guard let owner, owner is NSControl || owner is FormKeyboardControl || inRegion,
                  !(owner is NSTableView), (owner as? NSControl)?.isEnabled != false,
                  owner.acceptsFirstResponder else { return false }
        }
        var scope = content
        if window is MainWindow, var branch = owner, branch !== content {
            while let parent = branch.superview, parent !== content { branch = parent }
            guard branch.superview === content else { return false }
            // Root overlays and the main body have separate focus loops.
            scope = branch
        }
        scope.layoutSubtreeIfNeeded()
        let ordered = controls(in:scope)
        guard !ordered.isEmpty,
              modal || inRegion
                || ordered.contains(where: { ($0 as? NSTextField)?.isEditable == true }) else { return false }
        let current = ordered.firstIndex { $0 === owner }
        // Do not hijack an unrelated custom responder elsewhere in this branch.
        guard modal || current != nil else { return false }
        if ordered.count == 1, current != nil { return true }
        let backwards = modifiers == .shift, step = backwards ? -1 : 1
        let start = current ?? (backwards ? 0 : ordered.count-1)
        for offset in 1...ordered.count {
            let index = (start + step*offset + ordered.count) % ordered.count
            let next = ordered[index]
            guard next !== owner, next.window === window, !next.isHiddenOrHasHiddenAncestor,
                  window.makeFirstResponder(next) else { continue }
            next.scrollToVisible(next.bounds)
            ModalFieldBox.refreshFocus(in:window)
            return true
        }
        return false
    }

    private static func controls(in root: NSView) -> [NSView] {
        func collect(_ view: NSView) -> [NSView] {
            guard !view.isHiddenOrHasHiddenAncestor, view.alphaValue > 0 else { return [] }
            if let control = view as? NSControl {
                guard control.isEnabled else { return [] }
                if let field = control as? NSTextField {
                    return field.acceptsFirstResponder && (field.isEditable || field.isSelectable) ? [field] : []
                }
                if control.acceptsFirstResponder { return [control] }
            }
            if let text = view as? NSTextView {
                return !text.isFieldEditor && (text.isEditable || text.isSelectable) ? [text] : []
            }
            if view is FormKeyboardControl, view.acceptsFirstResponder { return [view] }
            return view.subviews.flatMap(collect)
        }
        var positioned: [PositionedControl] = []
        for (index,view) in collect(root).enumerated() {
            positioned.append(PositionedControl(view:view,rect:view.convert(view.bounds,to:nil),order:index))
        }
        positioned.sort { $0.rect.midY == $1.rect.midY ? $0.order < $1.order : $0.rect.midY > $1.rect.midY }
        // Group rows against a fixed anchor: a pairwise "within eight points"
        // comparator is not transitive and can reorder mixed-height controls.
        var rows: [[PositionedControl]] = []
        for item in positioned {
            if let last = rows.last, let anchor = last.first, anchor.rect.midY-item.rect.midY <= 8 {
                rows[rows.count-1].append(item)
            } else { rows.append([item]) }
        }
        return rows.flatMap { row in
            row.sorted { $0.rect.minX == $1.rect.minX ? $0.order < $1.order : $0.rect.minX < $1.rect.minX }.map(\.view)
        }
    }
}

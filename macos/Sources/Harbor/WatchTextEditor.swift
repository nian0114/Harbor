import AppKit

/// A real text document must have a width before NSScrollView can show glyphs.
/// Keep it tracking the clip horizontally and growing with multiline rules.
enum WatchTextEditor {
    static func scroll(editor: NSTextView, width: CGFloat, height: CGFloat) -> NSScrollView {
        editor.frame = NSRect(x: 0, y: 0, width: width, height: height)
        editor.minSize = NSSize(width: 0, height: height)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .lineBorder
        scroll.documentView = editor
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        return scroll
    }
}

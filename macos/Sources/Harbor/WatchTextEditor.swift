import AppKit

/// A real text document must have a width before NSScrollView can show glyphs.
/// Keep it tracking the clip horizontally and growing with multiline rules.
enum WatchTextEditor {
    static func scroll(editor: NSTextView, width: CGFloat, height: CGFloat) -> NSScrollView {
        // Give the clip its real initial width before attaching an autoresizing
        // document. Starting the scroll at zero doubles the document width when
        // NSAlert later lays out the accessory and can scroll its text offscreen.
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scroll.hasVerticalScroller = true
        scroll.borderType = .lineBorder
        editor.frame = NSRect(origin: .zero, size: scroll.contentSize)
        editor.minSize = NSSize(width: 0, height: scroll.contentSize.height)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        scroll.documentView = editor
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.heightAnchor.constraint(equalToConstant: height).isActive = true
        return scroll
    }
}

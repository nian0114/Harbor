import AppKit
import HarborKit

/// A real text document must have a width before NSScrollView can show glyphs.
/// Keep it tracking the clip horizontally and growing with multiline rules.
enum WatchTextEditor {
    /// Match the monitor's two-row rules textarea, not the larger test sample.
    static func rulesSurface(editor: NSTextView) -> ModalFieldBox {
        surface(editor: editor, height: 52)
    }

    static func scroll(editor: NSTextView, width: CGFloat, height: CGFloat) -> NSScrollView {
        // Give the clip its real initial width before attaching an autoresizing
        // document. Starting the scroll at zero doubles the document width when
        // NSAlert later lays out the accessory and can scroll its text offscreen.
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        editor.isRichText = false
        editor.drawsBackground = false
        editor.textColor = Theme.dyn("text")
        FormEditorTypography.apply(to: editor)
        editor.textContainerInset = NSSize(width: 12, height: 9)
        editor.textContainer?.lineFragmentPadding = 0
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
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

    static func surface(editor: NSTextView, height: CGFloat) -> ModalFieldBox {
        let box = ModalFieldBox(frame: .zero)
        box.setAccessibilityIdentifier(editor.accessibilityIdentifier() + "-box")
        let scroll = scroll(editor: editor, width: 474, height: height-2)
        box.addSubview(scroll)
        NSLayoutConstraint.activate([
            box.heightAnchor.constraint(equalToConstant: height),
            scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 1),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -1),
            scroll.topAnchor.constraint(equalTo: box.topAnchor, constant: 1),
            scroll.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -1),
        ])
        return box
    }
}

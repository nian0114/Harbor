import AppKit
import HarborKit

/// A plain command editor must have a real document width even when NSAlert
/// initially measures its accessory from a zero-sized scroll view.
final class SnippetBodyEditor: NSScrollView {
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 120))
    override init(frame: NSRect) {
        super.init(frame: frame)
        hasVerticalScroller = true
        borderType = .bezelBorder
        editor.isRichText = false
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.font = NSFont(name: "Menlo", size: 12) ?? .monospacedSystemFont(ofSize: 12, weight: .regular)
        editor.textColor = Theme.dyn("text")
        editor.backgroundColor = Theme.dyn("card")
        editor.textContainerInset = NSSize(width: 8, height: 8)
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 380, height: CGFloat.greatestFiniteMagnitude)
        editor.setAccessibilityIdentifier("snip-body")
        documentView = editor
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        guard let container = editor.textContainer, let manager = editor.layoutManager else { return }
        editor.setFrameSize(NSSize(width: contentSize.width, height: max(120, contentSize.height)))
        manager.ensureLayout(for: container)
        editor.setFrameSize(NSSize(width: contentSize.width,
            height: max(contentSize.height, ceil(manager.usedRect(for: container).height)+16)))
    }
}

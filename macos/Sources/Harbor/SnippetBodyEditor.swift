import AppKit
import HarborKit

/// Plain command text tracks the clip width and grows vertically for scrolling.
final class SnippetBodyEditor: NSScrollView {
    let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 380, height: 120))
    override init(frame: NSRect) {
        super.init(frame: frame)
        hasVerticalScroller = true
        borderType = .noBorder
        drawsBackground = false
        autohidesScrollers = true
        scrollerStyle = .overlay
        editor.isRichText = false
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.autoresizingMask = [.width]
        editor.font = NSFont(name: "Menlo", size: 13) ?? .monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.textColor = Theme.dyn("text")
        editor.drawsBackground = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.textContainerInset = NSSize(width: 12, height: 9)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 380, height: CGFloat.greatestFiniteMagnitude)
        editor.setAccessibilityIdentifier("snip-body")
        documentView = editor
    }
    required init?(coder: NSCoder) { nil }
    override func layout() {
        super.layout()
        guard let container = editor.textContainer, let manager = editor.layoutManager else { return }
        editor.setFrameSize(NSSize(width: contentSize.width, height: max(1, contentSize.height)))
        manager.ensureLayout(for: container)
        editor.setFrameSize(NSSize(width: contentSize.width,
            height: max(contentSize.height, ceil(manager.usedRect(for: container).height)+18)))
    }
}

import AppKit
import HarborKit

/// One native text selection spans all real events. Icons live outside the
/// text container, so wrapping aligns with text and copying never adds glyphs.
final class SSHLogView: NSView {
    let textView = NSTextView()
    private var events: [(text:String,error:Bool,icon:String)] = []
    private var ranges: [NSRange] = []
    private(set) var iconFrames: [NSRect] = []
    var iconNames: [String] { events.map(\.icon) }
    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    var stringValue: String { textView.string }
    var attributedStringValue: NSAttributedString { textView.attributedString() }
    override init(frame:NSRect) {
        super.init(frame:frame)
        textView.isEditable = false; textView.isSelectable = true
        textView.isRichText = false; textView.drawsBackground = false
        textView.textContainerInset = .zero; textView.textContainer?.lineFragmentPadding = 0
        textView.isHorizontallyResizable = false; textView.isVerticallyResizable = false
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.containerSize = NSSize(width:1,height:CGFloat.greatestFiniteMagnitude)
        textView.setAccessibilityIdentifier("ssh-log-text")
        addSubview(textView); wantsLayer = true
        layer?.hbBgResolver = { [weak self] in self?.rebuild(); return NSColor.clear.cgColor }
    }
    required init?(coder:NSCoder) { nil }
    func append(_ line:String,error:Bool,stage:Int? = nil,glyph:String? = nil) {
        let icon: String
        if error { icon = "x" }
        else if let glyph { icon = glyph }
        else {
            // Core's stage codes survive localization and jump-host prefixes.
            switch stage {
            case 0: icon = "globe"
            case 1: icon = "plug"
            case 2: icon = "key"
            case 4: icon = "terminal"
            default: icon = "user"
            }
        }
        events.append((line,error,icon)); rebuild()
    }
    func clear() { events.removeAll(); rebuild() }
    private func rebuild() {
        let selection = textView.selectedRanges
        let text = NSMutableAttributedString(); ranges = []
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = 22.8; paragraph.maximumLineHeight = 22.8
        for (index,event) in events.enumerated() {
            if index > 0 { text.append(NSAttributedString(string:"\n",attributes:[.font:NSFont.systemFont(ofSize:12),.paragraphStyle:paragraph])) }
            ranges.append(NSRange(location:text.length,length:(event.text as NSString).length))
            text.append(NSAttributedString(string:event.text,attributes:[
                .font:NSFont.systemFont(ofSize:12),.paragraphStyle:paragraph,
                .foregroundColor:Theme.dyn(event.error ? "red" : "text")
            ]))
        }
        textView.textStorage?.setAttributedString(text)
        let valid = selection.filter { NSMaxRange($0.rangeValue) <= text.length }
        textView.selectedRanges = valid.isEmpty ? [NSValue(range:NSRange(location:0,length:0))] : valid
        needsLayout = true; needsDisplay = true
    }
    /// Called by both pages before sizing the scrolling document.
    func contentHeight(for width:CGFloat) -> CGFloat {
        guard let container = textView.textContainer, let manager = textView.layoutManager else { return 0 }
        let textWidth = max(1,width-20) // 13px icon + 7px gap.
        textView.setFrameSize(NSSize(width:textWidth,height:max(1,bounds.height)))
        container.containerSize = NSSize(width:textWidth,height:CGFloat.greatestFiniteMagnitude)
        manager.ensureLayout(for:container)
        return events.isEmpty ? 0 : ceil(max(22.8,manager.usedRect(for:container).maxY))
    }
    override func layout() {
        super.layout()
        let height = contentHeight(for:bounds.width)
        textView.frame = NSRect(x:20,y:0,width:max(1,bounds.width-20),height:height)
        iconFrames = []
        guard let manager = textView.layoutManager else { return }
        for range in ranges {
            let glyphs = manager.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
            var row = NSRect(x:0,y:0,width:0,height:22.8)
            if glyphs.length > 0 {
                let first = manager.lineFragmentRect(forGlyphAt:glyphs.location,effectiveRange:nil)
                let last = manager.lineFragmentRect(forGlyphAt:NSMaxRange(glyphs)-1,effectiveRange:nil)
                row = first.union(last)
            } else if glyphs.location < manager.numberOfGlyphs {
                row = manager.lineFragmentRect(forGlyphAt:glyphs.location,effectiveRange:nil)
            } else if !iconFrames.isEmpty {
                row.origin.y = manager.extraLineFragmentRect.minY
            }
            iconFrames.append(NSRect(x:0,y:row.midY-6.5,width:13,height:13))
        }
        needsDisplay = true
    }
    override func draw(_ dirtyRect:NSRect) {
        for (event,rect) in zip(events,iconFrames) where rect.intersects(dirtyRect) {
            hbIcon(event.icon,size:13,tint:Theme.dyn("text3")).draw(in:rect)
        }
    }
}

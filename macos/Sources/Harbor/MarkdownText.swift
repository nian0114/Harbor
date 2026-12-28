import AppKit
import HarborKit

/// Leave selection and copying to the native field editor. Decoration belongs
/// to the glyph fragments, so wrapping never inserts text or attachments.
final class MarkdownText: NSTextField {
    private static let code = NSAttributedString.Key("HarborMarkdownInlineCode")
    private var hasCode = false

    init(_ value:String, size:CGFloat = 13, weight:NSFont.Weight = .regular,
         mono:Bool = false, token:String = "text", lineHeight:CGFloat = 1.68,
         raw:Bool = false, wrap:Bool = true) {
        super.init(frame:.zero)
        if raw { cell = MarkdownRawCell(textCell:"") }
        isBordered = false; drawsBackground = false
        isEditable = false; isSelectable = true
        maximumNumberOfLines = 0
        cell?.wraps = wrap
        cell?.isScrollable = false
        lineBreakMode = wrap ? .byWordWrapping : .byClipping
        setContentCompressionResistancePriority(.defaultLow,for:.horizontal)
        let base = mono ? NSFont.monospacedSystemFont(ofSize:size,weight:weight) : .systemFont(ofSize:size,weight:weight)
        font = base
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = size*lineHeight
        paragraph.maximumLineHeight = size*lineHeight
        paragraph.lineBreakMode = lineBreakMode
        let attributes: [NSAttributedString.Key:Any] = [.font:base,.foregroundColor:Theme.dyn(token),
            .paragraphStyle:paragraph,.baselineOffset:(size*lineHeight-base.ascender+base.descender)/2]
        guard !mono, let parsed = try? AttributedString(markdown:value,
                options:.init(interpretedSyntax:.inlineOnlyPreservingWhitespace)) else {
            attributedStringValue = NSAttributedString(string:value,attributes:attributes)
            return
        }
        let text = NSMutableAttributedString(attributedString:NSAttributedString(parsed))
        let all = NSRange(location:0,length:text.length)
        text.addAttributes(attributes,range:all)
        if size == 19 { text.addAttribute(.kern,value:-0.19,range:all) }
        var offset = 0
        for run in parsed.runs {
            let length = String(parsed[run.range].characters).utf16.count
            let range = NSRange(location:offset,length:length); offset += length
            guard let intent = run.inlinePresentationIntent else { continue }
            if intent.contains(.code) {
                hasCode = true
                text.addAttributes([Self.code:true,.font:NSFont.monospacedSystemFont(ofSize:11.8,weight:.regular),
                                    .foregroundColor:Theme.dyn("accent-text")],range:range)
            } else {
                var font = intent.contains(.stronglyEmphasized) && weight == .regular
                    ? NSFont.systemFont(ofSize:size,weight:.bold) : base
                if intent.contains(.emphasized) { font = NSFontManager.shared.convert(font,toHaveTrait:.italicFontMask) }
                text.addAttribute(.font,value:font,range:range)
            }
        }
        // URLs in untrusted text are inert unless explicitly web links.
        text.enumerateAttribute(.link,in:all) { link,range,_ in
            let url = (link as? URL) ?? (link as? String).flatMap(URL.init(string:))
            if !["http","https"].contains(url?.scheme?.lowercased() ?? "") { text.removeAttribute(.link,range:range) }
        }
        attributedStringValue = text
    }
    required init?(coder:NSCoder) { nil }
    override var alignmentRectInsets: NSEdgeInsets { .init() }

    override func draw(_ dirtyRect:NSRect) {
        guard hasCode, currentEditor() == nil, let rect = cell?.drawingRect(forBounds:bounds), rect.width > 0 else {
            super.draw(dirtyRect); return
        }
        let storage = NSTextStorage(attributedString:attributedStringValue)
        let layout = NSLayoutManager()
        let container = NSTextContainer(size:rect.size)
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout); layout.addTextContainer(container)
        let glyphs = layout.glyphRange(for:container)
        storage.enumerateAttribute(Self.code,in:NSRange(location:0,length:storage.length)) { flag,range,_ in
            guard flag != nil else { return }
            let run = layout.glyphRange(forCharacterRange:range,actualCharacterRange:nil)
            layout.enumerateEnclosingRects(forGlyphRange:run,withinSelectedGlyphRange:NSRange(location:NSNotFound,length:0),
                                           in:container) { fragment,_ in
                let box = NSRect(x:rect.minX+fragment.minX-2,y:rect.minY+fragment.midY-9,
                                 width:fragment.width+4,height:18)
                let path = NSBezierPath(roundedRect:box,xRadius:5,yRadius:5)
                Theme.color("surface-2").setFill(); path.fill()
                Theme.color("line-soft").setStroke(); path.lineWidth = 1; path.stroke()
            }
        }
        layout.drawGlyphs(forGlyphRange:glyphs,at:rect.origin)
    }
}

/// Include padding in the field's own size so the Raw surface starts at the
/// same scroll origin as the first rendered block, including on long files.
private final class MarkdownRawCell: NSTextFieldCell {
    override func drawingRect(forBounds rect:NSRect) -> NSRect {
        super.drawingRect(forBounds:rect.insetBy(dx:14,dy:13))
    }
    override func cellSize(forBounds bounds:NSRect) -> NSSize {
        var available = bounds
        available.size.width = max(1,bounds.width-28)
        var size = super.cellSize(forBounds:available)
        size.width += 28; size.height += 26
        return size
    }
}

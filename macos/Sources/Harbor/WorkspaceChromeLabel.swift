import AppKit
import CoreText

/// Read-only native text retains accessibility while using the shaped line box
/// for both positioning and drawing, including CJK fallback metrics.
final class WorkspaceChromeLabel: NSTextField {
    var usesGrayscaleAntialiasing = false
    var explicitFallbackFont:NSFont?
    var wrappingWidth:CGFloat?
    var fontMetricScale:CGFloat = 1
    private var attributedText: NSAttributedString {
        let primary = font ?? NSFont.systemFont(ofSize:12.5)
        let text = NSMutableAttributedString(string:stringValue,attributes:[.font:primary,.foregroundColor:textColor ?? NSColor.labelColor])
        if let fallback = explicitFallbackFont {
            // Keep the declared fallback's CJK advances and line metrics;
            // leave other runs and whole composed characters to CoreText.
            (stringValue as NSString).enumerateSubstrings(in:NSRange(location:0,length:(stringValue as NSString).length),options:.byComposedCharacterSequences) { part,range,_,_ in
                guard let part,part.utf16.count == 1,let code = part.utf16.first,code>0x02ff else { return }
                var character = code,primaryGlyph:CGGlyph = 0,fallbackGlyph:CGGlyph = 0
                let present = CTFontGetGlyphsForCharacters(primary,&character,&primaryGlyph,1)
                if !present,CTFontGetGlyphsForCharacters(fallback,&character,&fallbackGlyph,1) { text.addAttribute(.font,value:fallback,range:range) }
            }
        }
        return text
    }
    private var line:CTLine { CTLineCreateWithAttributedString(attributedText) }
    private func metrics(_ value:CTLine) -> (ascent:CGFloat,descent:CGFloat) {
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(value,&ascent,&descent,nil)
        let scale = max(1,fontMetricScale)
        func snap(_ value:CGFloat) -> CGFloat { (value*scale).rounded()/scale }
        ascent = snap(ascent); descent = snap(descent)
        for run in CTLineGetGlyphRuns(value) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let font = attributes[kCTFontAttributeName] else { continue }
            let shaped = font as! CTFont, units = CGFloat(CTFontGetUnitsPerEm(shaped))
            guard units > 0, let table = CTFontCopyTable(shaped,CTFontTableTag(kCTFontTableOS2),[]) else { continue }
            let bytes = table as Data
            guard bytes.count >= 78 else { continue }
            func metric(_ offset:Int) -> CGFloat {
                snap(CGFloat(Int(bytes[offset]) << 8 | Int(bytes[offset+1])) * CTFontGetSize(shaped) / units)
            }
            ascent = max(ascent,metric(74)); descent = max(descent,metric(76))
        }
        return (ascent,descent)
    }
    private func wrappedLines(_ width:CGFloat) -> [CTLine] {
        let text = attributedText,typesetter = CTTypesetterCreateWithAttributedString(text)
        var offset = 0,result:[CTLine] = []
        while offset<text.length {
            let count = max(1,CTTypesetterSuggestLineBreak(typesetter,offset,Double(max(1,width))))
            result.append(CTTypesetterCreateLine(typesetter,CFRange(location:offset,length:count)));offset+=count
        }
        return result
    }
    /// CSS shrink-to-fit cannot narrow a flex text column below its longest
    /// legal line-break unit (for example Workspace or a numeric host address).
    var minimumContentWidth:CGFloat {
        let text = attributedText
        let tokenizer = CFStringTokenizerCreate(nil,text.string as CFString,CFRange(location:0,length:text.length),kCFStringTokenizerUnitLineBreak,nil)
        var width:CGFloat = 0
        while !CFStringTokenizerAdvanceToNextToken(tokenizer).isEmpty {
            let range = CFStringTokenizerGetCurrentTokenRange(tokenizer)
            let value = CTLineCreateWithAttributedString(text.attributedSubstring(from:NSRange(location:range.location,length:range.length)))
            width = max(width,CGFloat(CTLineGetTypographicBounds(value,nil,nil,nil))-CGFloat(CTLineGetTrailingWhitespaceWidth(value)))
        }
        return width
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    var naturalWidth: CGFloat { CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil)) }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override var intrinsicContentSize: NSSize {
        let lines = wrappingWidth.map(wrappedLines) ?? [line]
        let height = lines.reduce(CGFloat(0)) { sum,value in let box = metrics(value);return sum+box.ascent+box.descent }
        return NSSize(width:ceil(naturalWidth),height:height)
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, bounds.width > 0 else { return }
        var lines = wrappingWidth.map(wrappedLines) ?? [line]
        if wrappingWidth == nil,let value = lines.first,CTLineGetTypographicBounds(value,nil,nil,nil) > bounds.width {
            let token = CTLineCreateWithAttributedString(NSAttributedString(string:"…",attributes:[
                .font:font ?? NSFont.systemFont(ofSize:12.5), .foregroundColor:textColor ?? NSColor.labelColor]))
            lines = [CTLineCreateTruncatedLine(value,bounds.width,.end,token) ?? token]
        }
        let boxes = wrappingWidth == nil ? [metrics(line)] : lines.map(metrics)
        let height = boxes.reduce(CGFloat(0)) { $0+$1.ascent+$1.descent }
        context.saveGState()
        if usesGrayscaleAntialiasing { context.setShouldSmoothFonts(false) }
        if isFlipped { context.translateBy(x:0,y:bounds.height); context.scaleBy(x:1,y:-1) }
        context.textMatrix = .identity
        var top = (bounds.height+height)/2
        for (value,box) in zip(lines,boxes) {
            let width = CGFloat(CTLineGetTypographicBounds(value,nil,nil,nil))
            top-=box.ascent+box.descent
            context.textPosition = CGPoint(x:alignment == .center ? max(0,(bounds.width-width)/2) : 0,y:top+box.descent)
            CTLineDraw(value,context)
        }
        context.restoreGState()
    }
}

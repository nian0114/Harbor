import AppKit
import CoreText

/// Read-only native text retains accessibility while using the shaped line box
/// for both positioning and drawing, including CJK fallback metrics.
final class WorkspaceChromeLabel: NSTextField {
    var usesGrayscaleAntialiasing = false
    private var line: CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string:stringValue,attributes:[
            .font:font ?? NSFont.systemFont(ofSize:12.5), .foregroundColor:textColor ?? NSColor.labelColor]))
    }
    private var metrics: (ascent:CGFloat,descent:CGFloat) {
        let value = line
        var ascent: CGFloat = 0, descent: CGFloat = 0
        CTLineGetTypographicBounds(value,&ascent,&descent,nil)
        ascent = ascent.rounded(); descent = descent.rounded()
        for run in CTLineGetGlyphRuns(value) as! [CTRun] {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let font = attributes[kCTFontAttributeName] else { continue }
            let shaped = font as! CTFont, units = CGFloat(CTFontGetUnitsPerEm(shaped))
            guard units > 0, let table = CTFontCopyTable(shaped,CTFontTableTag(kCTFontTableOS2),[]) else { continue }
            let bytes = table as Data
            guard bytes.count >= 78 else { continue }
            func metric(_ offset:Int) -> CGFloat {
                (CGFloat(Int(bytes[offset]) << 8 | Int(bytes[offset+1])) * CTFontGetSize(shaped) / units).rounded()
            }
            ascent = max(ascent,metric(74)); descent = max(descent,metric(76))
        }
        return (ascent,descent)
    }
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }
    var naturalWidth: CGFloat { CGFloat(CTLineGetTypographicBounds(line,nil,nil,nil)) }
    override func hitTest(_ point:NSPoint) -> NSView? { nil }
    override var intrinsicContentSize: NSSize {
        let box = metrics
        return NSSize(width:ceil(naturalWidth),height:box.ascent+box.descent)
    }
    override func draw(_ dirtyRect:NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext, bounds.width > 0 else { return }
        var value = line
        if CTLineGetTypographicBounds(value,nil,nil,nil) > bounds.width {
            let token = CTLineCreateWithAttributedString(NSAttributedString(string:"…",attributes:[
                .font:font ?? NSFont.systemFont(ofSize:12.5), .foregroundColor:textColor ?? NSColor.labelColor]))
            value = CTLineCreateTruncatedLine(value,bounds.width,.end,token) ?? token
        }
        let box = metrics, width = CGFloat(CTLineGetTypographicBounds(value,nil,nil,nil))
        context.saveGState()
        if usesGrayscaleAntialiasing { context.setShouldSmoothFonts(false) }
        if isFlipped { context.translateBy(x:0,y:bounds.height); context.scaleBy(x:1,y:-1) }
        context.textMatrix = .identity
        context.textPosition = CGPoint(x:alignment == .center ? max(0,(bounds.width-width)/2) : 0,
            y:(bounds.height-box.ascent-box.descent)/2+box.descent)
        CTLineDraw(value,context); context.restoreGState()
    }
}

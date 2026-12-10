import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class TerminalVisualStyleTests: XCTestCase {
    private func faint(_ fg:Theme.RGBA, over bg:Theme.RGBA) -> Theme.RGBA {
        Theme.RGBA(r:bg.r+(fg.r-bg.r)*0.55,g:bg.g+(fg.g-bg.g)*0.55,b:bg.b+(fg.b-bg.b)*0.55)
    }
    private func feed(_ text:String, _ vt:OpaquePointer) {
        text.withCString { hb_vt_feed(vt,$0,text.utf8.count) }
    }
    private func image(_ term:TerminalView, name:String, scale:Int = 1) throws -> NSBitmapImageRep {
        // A detached view cache follows whichever monitor is currently primary.
        // Draw the actual renderer into an explicit sRGB backing scale so a 1pt
        // outline is not silently resampled from a Retina cache into one pixel.
        let width = Int(term.bounds.width)*scale, height = Int(term.bounds.height)*scale
        let space = try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x:0,y:CGFloat(height)); context.scaleBy(x:CGFloat(scale),y:-CGFloat(scale))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:true)
        term.draw(term.bounds)
        NSGraphicsContext.restoreGraphicsState()
        let bitmap = NSBitmapImageRep(cgImage:try XCTUnwrap(context.makeImage()))
        let data = try XCTUnwrap(bitmap.representation(using:.png,properties:[:]))
        if let dir = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
            try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
            try data.write(to:URL(fileURLWithPath:dir).appendingPathComponent(name+".png"))
        }
        return try XCTUnwrap(NSBitmapImageRep(data:data))
    }
    private func pixel(_ image:NSBitmapImageRep, _ point:NSPoint, equals foreground:Theme.RGBA, over background:Theme.RGBA? = nil, file:StaticString = #filePath, line:UInt = #line) throws {
        // Read encoded sRGB samples directly. colorAt(...).usingColorSpace
        // reinterprets PNG values through calibrated RGB on this macOS version.
        var bytes = [Int](repeating:0,count:4)
        image.getPixel(&bytes,atX:Int(point.x),y:Int(point.y))
        let bg = background ?? foreground
        for (actual,fg,bg) in [(Double(bytes[0])/255,foreground.r,bg.r),(Double(bytes[1])/255,foreground.g,bg.g),(Double(bytes[2])/255,foreground.b,bg.b)] {
            XCTAssertEqual(actual,fg*foreground.a+bg*(1-foreground.a),accuracy:2.0/255,file:file,line:line)
        }
    }
    func testFindCountsRealRowsAndPreservesAnsiUnicodeAndOutput() throws {
        let vt = try XCTUnwrap(hb_vt_new(4,80,20)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:700,height:300)
        feed("\u{1b}[?25l\u{1b}[31mHarbor\u{1b}[0m Harbor \u{4e2d}e\u{301}🙂\r\n\u{1b}[38;2;12;34;56mHarbor other\u{1b}[0m\r\nplain",vt)
        let before = (0..<4).compactMap { term.renderedRow($0) }
        let contents = term.accessibilityValue() as? String
        let generation = hb_vt_generation(vt)
        XCTAssertEqual(term.findSet("Harbor"),2,"Repeated words on the same VT row count once")
        let after = (0..<4).compactMap { term.renderedRow($0) }
        for (a,b) in zip(before,after) {
            XCTAssertEqual(a.runs.map(\.text.string),b.runs.map(\.text.string))
            XCTAssertEqual(a.runs.map(\.color),b.runs.map(\.color))
            XCTAssertEqual(a.runs.map(\.bgColor),b.runs.map(\.bgColor))
        }
        XCTAssertEqual(before[0].runs.first?.color,term.theme.ansi[1])
        XCTAssertEqual(before[1].runs.first?.color,Theme.RGBA(r:12.0/255,g:34.0/255,b:56.0/255))
        XCTAssertEqual(term.accessibilityValue() as? String,contents)
        XCTAssertEqual(hb_vt_generation(vt),generation)
        XCTAssertEqual(term.findStep(1),2); XCTAssertEqual(term.findStep(1),1); XCTAssertEqual(term.findStep(-1),2)
        term.findClear()
        XCTAssertEqual((term.visualInfo["matchingRows"] as? [[String:Any]])?.count,0)
    }
    func testFullRowAmberFillOutlineAndNavigationPixelsAcrossAllThemes() throws {
        let vt = try XCTUnwrap(hb_vt_new(4,80,0)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:640,height:300)
        feed("\u{1b}[?25lHarbor\r\n\u{1b}[44msecond Harbor       \u{1b}[0m\r\nplain",vt)
        for theme in TermTheme.all {
            term.theme = theme; XCTAssertEqual(term.findSet("Harbor"),2)
            let height = term.cellSizePx().height
            let currentY = term.padY+height/2, otherY = currentY+height
            let bitmap = try image(term,name:"component-terminal-find-"+theme.id)
            try pixel(bitmap,NSPoint(x:600,y:currentY),equals:TerminalFindStyle.current,over:theme.bg)
            try pixel(bitmap,NSPoint(x:600,y:otherY),equals:TerminalFindStyle.all,over:theme.bg)
            try pixel(bitmap,NSPoint(x:145,y:otherY),equals:TerminalFindStyle.all,over:theme.ansi[4])
            try pixel(bitmap,NSPoint(x:term.padX-1,y:currentY),equals:TerminalFindStyle.outline,over:theme.bg)
            try pixel(bitmap,NSPoint(x:term.padX-1,y:otherY),equals:theme.bg)
            try pixel(bitmap,NSPoint(x:600,y:otherY+height),equals:theme.bg)
            let retina = try image(term,name:"component-terminal-find-retina-"+theme.id,scale:2)
            try pixel(retina,NSPoint(x:1200,y:currentY*2),equals:TerminalFindStyle.current,over:theme.bg)
            try pixel(retina,NSPoint(x:1200,y:otherY*2),equals:TerminalFindStyle.all,over:theme.bg)
            try pixel(retina,NSPoint(x:(term.padX-0.5)*2,y:currentY*2),equals:TerminalFindStyle.outline,over:theme.bg)
            XCTAssertEqual(term.findStep(1),2)
            let next = try image(term,name:"component-terminal-find-next-"+theme.id)
            try pixel(next,NSPoint(x:600,y:currentY),equals:TerminalFindStyle.all,over:theme.bg)
            try pixel(next,NSPoint(x:600,y:otherY),equals:TerminalFindStyle.current,over:theme.bg)
            try pixel(next,NSPoint(x:145,y:otherY),equals:TerminalFindStyle.current,over:theme.ansi[4])
            term.findClear()
            let cleared = try image(term,name:"component-terminal-find-clear-"+theme.id)
            try pixel(cleared,NSPoint(x:600,y:currentY),equals:theme.bg)
        }
    }
    func testFirstSearchCanReachHistoryBeforeTheFirstDrawAndRetainsItsAbsoluteRow() throws {
        let vt = try XCTUnwrap(hb_vt_new(6,50,100)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:500,height:28+term.cellSizePx().height*6)
        feed((0..<60).map { $0 == 0 ? "Needle oldest" : "row \($0)" }.joined(separator:"\r\n"),vt)
        XCTAssertEqual(term.findSet("Needle"),1)
        XCTAssertEqual(term.scrollOff,Int(hb_vt_scrollback_count(vt)))
        XCTAssertTrue((term.accessibilityValue() as? String)?.contains("Needle oldest") ?? false)
        feed("\r\nnew output",vt)
        let deadline = Date(timeIntervalSinceNow:2)
        while ((term.visualInfo["matchingRows"] as? [[String:Any]])?.first?["state"] as? Int) != 2,
              Date() < deadline {
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
        }
        let info = term.visualInfo
        XCTAssertEqual(info["findCurrent"] as? Int,1)
        XCTAssertEqual((info["matchingRows"] as? [[String:Any]])?.first?["state"] as? Int,2,String(describing:info))
        XCTAssertTrue((term.accessibilityValue() as? String)?.contains("Needle oldest") ?? false)
    }
    func testThumbUsesThemeBorderInsideNinePointSlotAndTwoPointTransparentInsets() throws {
        let vt = try XCTUnwrap(hb_vt_new(8,70,100)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:640,height:28+term.cellSizePx().height*8)
        feed("\u{1b}[?25l"+(0..<80).map { "history \($0)" }.joined(separator:"\r\n"),vt)
        for theme in TermTheme.all {
            term.theme = theme
            let info = term.visualInfo
            let slot = NSRectFromString(try XCTUnwrap(info["thumbSlot"] as? String))
            let paint = NSRectFromString(try XCTUnwrap(info["thumbPaint"] as? String))
            XCTAssertEqual(slot.width,9); XCTAssertEqual(paint.width,5)
            XCTAssertEqual(paint.minX-slot.minX,2); XCTAssertEqual(slot.maxX-paint.maxX,2)
            let bitmap = try image(term,name:"component-terminal-thumb-"+theme.id)
            try pixel(bitmap,NSPoint(x:paint.midX,y:paint.midY),equals:theme.border)
            try pixel(bitmap,NSPoint(x:slot.minX,y:slot.midY),equals:theme.bg)
            try pixel(bitmap,NSPoint(x:slot.maxX-1,y:slot.midY),equals:theme.bg)
        }
    }
    func testDefaultAndExplicitForegroundFollowActualCoreAttributes() throws {
        let vt = try XCTUnwrap(hb_vt_new(2,80,0)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:700,height:200)
        feed("plain\u{1b}[2m dim\u{1b}[0m\u{1b}[31m red\u{1b}[0m",vt)
        for theme in TermTheme.all {
            term.theme = theme
            let row = try XCTUnwrap(term.renderedRow(0))
            XCTAssertEqual(row.runs.first?.color,theme.fg)
            var actual = hb_cell()
            XCTAssertTrue(hb_vt_get_cell(vt,0,6,&actual))
            XCTAssertNotEqual(actual.attrs & UInt16(HB_ATTR_DIM),0,"Real SGR2 must reach the renderer")
            let expected = faint(theme.fg,over:theme.bg)
            XCTAssertEqual(row.runs.first { $0.text.string.contains("dim") }?.color,expected)
            XCTAssertEqual(row.runs.first { $0.text.string.contains("red") }?.color,theme.ansi[1])
        }
    }
    func testFaintPixelsAndExplicitColorsComeFromCoreAcrossThemes() throws {
        let vt = try XCTUnwrap(hb_vt_new(5,60,0)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:640,height:200)
        feed("\u{1b}[?25lMMMMMMMM\r\n\u{1b}[2mMMMMMMMM\r\n\u{1b}[31mindexed\r\n\u{1b}[38;2;12;34;56mrgb\u{1b}[22m normal",vt)
        for theme in TermTheme.all {
            term.theme = theme
            let faint = faint(theme.fg,over:theme.bg)
            XCTAssertEqual(term.renderedRow(0)?.runs.first?.color,theme.fg)
            XCTAssertEqual(term.renderedRow(1)?.runs.first?.color,faint)
            let actual = try XCTUnwrap(term.renderedRow(1)?.runs.first?.color)
            for (a,b,c) in [(actual.r,theme.fg.r,theme.bg.r),(actual.g,theme.fg.g,theme.bg.g),(actual.b,theme.fg.b,theme.bg.b)] {
                XCTAssertLessThanOrEqual(abs(a-c),abs(b-c)*0.55+0.000001)
            }
            let red = theme.ansi[1]
            XCTAssertEqual(term.renderedRow(2)?.runs.first?.color,self.faint(red,over:theme.bg))
            XCTAssertEqual(term.renderedRow(3)?.runs.first?.color,self.faint(Theme.RGBA(r:12.0/255,g:34.0/255,b:56.0/255),over:theme.bg))
            XCTAssertEqual(term.renderedRow(3)?.runs.first { $0.text.string.contains("normal") }?.color,Theme.RGBA(r:12.0/255,g:34.0/255,b:56.0/255))
            let bitmap = try image(term,name:"component-terminal-sgr2-"+theme.id,scale:2)
            let h = term.cellSizePx().height
            var closest = Double.infinity, bytes = [Int](repeating:0,count:4)
            for y in Int((term.padY+h)*2)..<Int((term.padY+2*h)*2) {
                for x in Int(term.padX*2)..<Int((term.padX+8*term.cellSizePx().width)*2) {
                    bitmap.getPixel(&bytes,atX:x,y:y)
                    closest = min(closest,max(abs(Double(bytes[0])/255-faint.r),abs(Double(bytes[1])/255-faint.g),abs(Double(bytes[2])/255-faint.b)))
                }
            }
            XCTAssertLessThanOrEqual(closest,2.0/255,"Actual faint glyph pixels: \(theme.id)")
        }
    }
    func testFaintReducesContrastAgainstExplicitAndReversedBackgrounds() throws {
        let vt = try XCTUnwrap(hb_vt_new(3,60,0)); defer { hb_vt_free(vt) }
        let term = TerminalView(); term.extVt = vt; defer { term.extVt = nil }
        term.frame = NSRect(x:0,y:0,width:640,height:200)
        feed("\u{1b}[2;38;2;210;120;40;48;2;10;40;90mnormal\u{1b}[7mreverse",vt)
        let fg = Theme.RGBA(r:210.0/255,g:120.0/255,b:40.0/255)
        let bg = Theme.RGBA(r:10.0/255,g:40.0/255,b:90.0/255)
        let row = try XCTUnwrap(term.renderedRow(0))
        let normal = try XCTUnwrap(row.runs.first { $0.text.string.contains("normal") })
        let reversed = try XCTUnwrap(row.runs.first { $0.text.string.contains("reverse") })
        XCTAssertEqual(normal.color,faint(fg,over:bg)); XCTAssertEqual(normal.bgColor,bg)
        XCTAssertEqual(reversed.color,faint(bg,over:fg)); XCTAssertEqual(reversed.bgColor,fg)
    }
}

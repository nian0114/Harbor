import AppKit
import CHarbor
import XCTest
@testable import Harbor

final class TerminalSelectionTests: XCTestCase {
    private func fixture(columns: Int = 80, rows: Int = 3,
                         _ body: (TerminalView, NSWindow, OpaquePointer) throws -> Void) throws {
        _ = NSApplication.shared
        let vt = try XCTUnwrap(hb_vt_new(Int32(rows),Int32(columns),10))
        let term = TerminalView(),cell = term.cellSizePx()
        let size = NSSize(width:term.padX*2+CGFloat(columns)*cell.width+0.5,
                          height:term.padY*2+CGFloat(rows)*cell.height+0.5)
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;window.contentView = term;term.extVt = vt
        defer { term.extVt = nil;window.close();hb_vt_free(vt) }
        feed("\u{1b}[?25l",to:vt)
        try body(term,window,vt)
    }
    private func feed(_ text: String, to vt: OpaquePointer) {
        text.withCString { hb_vt_feed(vt,$0,text.utf8.count) }
    }
    private func click(_ count: Int, column: Int, row: Int = 0, in term: TerminalView, window: NSWindow) throws {
        let cell = term.cellSizePx()
        let point = term.convert(NSPoint(x:term.padX+(CGFloat(column)+0.5)*cell.width,
                                         y:term.padY+(CGFloat(row)+0.5)*cell.height),to:nil)
        for type: NSEvent.EventType in [.leftMouseDown,.leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,
                windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:count,pressure:1))
            if type == .leftMouseDown { term.mouseDown(with:event) } else { term.mouseUp(with:event) }
        }
    }
    private func copied(_ term: TerminalView) -> String? {
        // Exercise the real VT extraction and the payload handed to the
        // clipboard writer without requiring or changing a system pasteboard.
        var result: String?
        term.copySelection { result = $0 }
        return result
    }
    private func render(_ term: TerminalView) throws -> NSBitmapImageRep {
        let scale: CGFloat = 2
        let context = try XCTUnwrap(CGContext(data:nil,width:Int(ceil(term.bounds.width*scale)),height:Int(ceil(term.bounds.height*scale)),
            bitsPerComponent:8,bytesPerRow:0,space:try XCTUnwrap(CGColorSpace(name:CGColorSpace.sRGB)),
            bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue))
        context.translateBy(x:0,y:term.bounds.height*scale);context.scaleBy(x:scale,y:-scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext:context,flipped:true)
        term.draw(term.bounds)
        NSGraphicsContext.restoreGraphicsState()
        return NSBitmapImageRep(cgImage:try XCTUnwrap(context.makeImage()))
    }
    private func pixel(_ image: NSBitmapImageRep, row: Int, column: Int, term: TerminalView) -> [Int] {
        let cell = term.cellSizePx()
        let x = Int((term.padX+(CGFloat(column)+0.5)*cell.width)*2)
        // Sample above the glyph contour, so foreground pixels cannot mask a
        // missing selection background on the final cell.
        let y = Int((term.padY+CGFloat(row)*cell.height+0.5)*2)
        var result = [Int](repeating:0,count:4);image.getPixel(&result,atX:x,y:y)
        return Array(result.prefix(3))
    }

    func testDoubleClickSelectsCopiesAndPaintsTheEntireZipFilename() throws {
        try fixture { term,window,vt in
            let name = "8.5.3-202207181710-user-drw-afb56dfbfc.zip"
            feed("\u{1b}[31m"+name+"\u{1b}[0m  Downloads",to:vt)
            try click(2,column:10,in:term,window:window)
            XCTAssertEqual(term.selAnchor?.col,0);XCTAssertEqual(term.selCaret?.col,name.count)
            XCTAssertEqual(term.accessibilitySelectedText(),name)
            XCTAssertEqual(copied(term),name)
            let image = try render(term)
            XCTAssertNotEqual(pixel(image,row:0,column:name.count-1,term:term),pixel(image,row:0,column:name.count,term:term))
        }
    }
    func testSingleCharacterAndWordAtTheLastColumnKeepTheirFinalCell() throws {
        try fixture(columns:16) { term,window,vt in
            feed("x next",to:vt);try click(2,column:0,in:term,window:window)
            XCTAssertEqual(copied(term),"x");XCTAssertEqual(term.accessibilitySelectedText(),"x")
            let name = "123456789012.zip"
            feed("\u{1b}[2J\u{1b}[H"+name,to:vt)
            try click(2,column:15,in:term,window:window)
            XCTAssertEqual(term.selCaret?.col,16)
            XCTAssertEqual(copied(term),name);XCTAssertEqual(term.accessibilitySelectedText(),name)
        }
    }
    func testWideGlyphContinuationCellsRemainPartOfTheSameFilename() throws {
        try fixture { term,window,vt in
            let name = "\u{5305}🙂.zip"
            feed(name+"  next",to:vt)
            for column in [0,3,7] {
                try click(2,column:column,in:term,window:window)
                XCTAssertEqual(term.selAnchor?.col,0);XCTAssertEqual(term.selCaret?.col,8)
                XCTAssertEqual(copied(term),name);XCTAssertEqual(term.accessibilitySelectedText(),name)
            }
        }
    }
    func testTripleClickAndSelectAllIncludeTheLastColumn() throws {
        try fixture(columns:16,rows:2) { term,window,vt in
            let first = "123456789012.zip",second = "abcdefghijklmnop"
            feed(first+"\r\n"+second,to:vt)
            try click(3,column:5,in:term,window:window)
            XCTAssertEqual(copied(term),first);XCTAssertEqual(term.accessibilitySelectedText(),first)
            term.selectAll(nil)
            XCTAssertEqual(copied(term),first+"\n"+second)
            XCTAssertEqual(term.accessibilitySelectedText(),first+"\n"+second)
        }
    }
    func testMultilineAndBlockHighlightsStopWhereCopiedTextStops() throws {
        try fixture(columns:16,rows:2) { term,_,vt in
            feed("abcdef\r\n012345",to:vt)
            term.selAnchor = .init(row:0,col:1);term.selCaret = .init(row:1,col:3)
            for block in [false,true] {
                term.blockSel = block;term.bumpSelHash()
                XCTAssertEqual(copied(term),block ? "bc\n12" : "bcdef\n012")
                let image = try render(term)
                XCTAssertNotEqual(pixel(image,row:1,column:2,term:term),pixel(image,row:1,column:3,term:term))
                XCTAssertEqual(pixel(image,row:1,column:3,term:term),pixel(image,row:1,column:4,term:term))
            }
        }
    }
    func testAccessibilityCanPlaceTheEndBoundaryAfterTheLastCell() throws {
        try fixture(columns:16,rows:1) { term,_,vt in
            let name = "last-column.zip!";XCTAssertEqual(name.count,16)
            feed(name,to:vt)
            term.setAccessibilitySelectedTextRange(NSRange(location:0,length:name.utf16.count))
            XCTAssertEqual(term.selCaret?.col,16)
            XCTAssertEqual(term.accessibilitySelectedText(),name);XCTAssertEqual(copied(term),name)
        }
    }
}

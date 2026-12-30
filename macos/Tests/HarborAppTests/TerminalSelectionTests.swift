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
        term.mouseDown(with:try mouse(.leftMouseDown,count:count,column:column,row:row,in:term,window:window))
        term.mouseUp(with:try mouse(.leftMouseUp,count:count,column:column,row:row,in:term,window:window))
    }
    private func mouse(_ type: NSEvent.EventType, count: Int, column: Int, row: Int = 0,
                       in term: TerminalView, window: NSWindow) throws -> NSEvent {
        let cell = term.cellSizePx()
        let point = term.convert(NSPoint(x:term.padX+(CGFloat(column)+0.5)*cell.width,
                                         y:term.padY+(CGFloat(row)+0.5)*cell.height),to:nil)
        return try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:0,
            windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:count,pressure:1))
    }
    func testScrollbarDragAndPagePreserveSelection() throws {
        try fixture { term,window,vt in
            feed((0...12).map { "line\($0)" }.joined(separator:"\r\n"),to:vt)
            term.selAnchor = .init(row:0,col:0)
            term.selCaret = .init(row:0,col:4)
            let thumb = try XCTUnwrap(TerminalView.scrollThumbRect(in:term.bounds,padding:term.padY,
                visibleRows:3,scrollback:10,offset:0))
            func event(_ type:NSEvent.EventType,_ y:CGFloat) throws -> NSEvent {
                let p = term.convert(NSPoint(x:thumb.midX,y:y),to:nil)
                return try XCTUnwrap(NSEvent.mouseEvent(with:type,location:p,modifierFlags:[],timestamp:0,
                    windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1))
            }
            term.mouseDown(with:try event(.leftMouseDown,thumb.midY))
            term.mouseDragged(with:try event(.leftMouseDragged,0))
            XCTAssertEqual(term.scrollOff,10)
            term.mouseDragged(with:try event(.leftMouseDragged,term.bounds.height))
            term.mouseUp(with:try event(.leftMouseUp,term.bounds.height))
            XCTAssertEqual(term.scrollOff,0)
            term.mouseDown(with:try event(.leftMouseDown,term.padY+1))
            term.mouseUp(with:try event(.leftMouseUp,term.padY+1))
            XCTAssertEqual(term.scrollOff,3)
            XCTAssertEqual(copied(term),"line")
        }
    }
    func testSelectionScrollsAtBothEdgesAndStopsOnRelease() throws {
        try fixture { term,window,vt in
            feed((0...12).map { "line\($0)" }.joined(separator:"\r\n"),to:vt)
            term.mouseDown(with:try mouse(.leftMouseDown,count:1,column:0,row:1,in:term,window:window))
            term.mouseDragged(with:try mouse(.leftMouseDragged,count:1,column:0,row:-1,in:term,window:window))
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.16))
            XCTAssertGreaterThan(term.scrollOff,1)
            term.mouseUp(with:try mouse(.leftMouseUp,count:1,column:0,row:-1,in:term,window:window))
            let offset = term.scrollOff
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.12))
            XCTAssertEqual(term.scrollOff,offset)
            term.mouseDown(with:try mouse(.leftMouseDown,count:1,column:0,row:0,in:term,window:window))
            term.mouseDragged(with:try mouse(.leftMouseDragged,count:1,column:8,row:3,in:term,window:window))
            RunLoop.main.run(until:Date(timeIntervalSinceNow:0.15))
            term.mouseUp(with:try mouse(.leftMouseUp,count:1,column:8,row:3,in:term,window:window))
            XCTAssertLessThan(term.scrollOff,offset-1)
            let text = try XCTUnwrap(copied(term))
            XCTAssertTrue(text.hasPrefix("line\(10-offset)\n"))
            XCTAssertTrue(text.contains("line\(12-term.scrollOff)"))
        }
    }
    private func copied(_ term: TerminalView) -> String? {
        // Exercise the real VT extraction and the payload handed to the
        // clipboard writer without requiring or changing a system pasteboard.
        var result: String?
        term.copySelection { result = $0 }
        return result
    }
    private func render(_ term: TerminalView, scale: CGFloat = 2) throws -> NSBitmapImageRep {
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
                term.blockSel = block;term.selectionDidChange()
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

    func testChineseDoubleClickUsesWordsAndKeepsTechnicalTokensIntact() throws {
        try fixture { term,window,vt in
            let text = "\u{8bf7}\u{914d}\u{7f6e}\u{670d}\u{52a1}\u{5668}\u{5e76}\u{4fdd}\u{5b58}\u{8bbe}\u{7f6e}"
            feed(text,to:vt)
            try click(2,column:8,in:term,window:window)
            XCTAssertEqual(copied(term),"\u{670d}\u{52a1}\u{5668}")
            try click(2,column:3,in:term,window:window)
            XCTAssertEqual(copied(term),"\u{914d}\u{7f6e}")
            feed("\u{1b}[2J\u{1b}[H"+"/tmp/\u{6587}\u{4ef6}.zip https://example.invalid/a?q=1",to:vt)
            try click(2,column:6,in:term,window:window)
            XCTAssertEqual(copied(term),"/tmp/\u{6587}\u{4ef6}.zip")
            try click(2,column:24,in:term,window:window)
            XCTAssertEqual(copied(term),"https://example.invalid/a?q=1")
        }
    }

    func testDoubleClickDragExtendsByWholeWordsAndCanReverseAcrossTheAnchor() throws {
        try fixture { term,window,vt in
            feed("alpha beta gamma",to:vt)
            term.mouseDown(with:try mouse(.leftMouseDown,count:2,column:8,in:term,window:window))
            term.mouseDragged(with:try mouse(.leftMouseDragged,count:2,column:2,in:term,window:window))
            XCTAssertEqual(copied(term),"alpha beta")
            term.mouseDragged(with:try mouse(.leftMouseDragged,count:2,column:13,in:term,window:window))
            XCTAssertEqual(copied(term),"beta gamma")
            term.mouseDragged(with:try mouse(.leftMouseDragged,count:2,column:7,in:term,window:window))
            XCTAssertEqual(copied(term),"beta")
            term.mouseUp(with:try mouse(.leftMouseUp,count:2,column:7,in:term,window:window))
        }
    }

    func testTripleClickDragExtendsByFullLinesInBothDirections() throws {
        try fixture { term,window,vt in
            feed("first line\r\nsecond line\r\nthird line",to:vt)
            term.mouseDown(with:try mouse(.leftMouseDown,count:3,column:3,row:1,in:term,window:window))
            term.mouseDragged(with:try mouse(.leftMouseDragged,count:3,column:2,row:0,in:term,window:window))
            XCTAssertEqual(copied(term),"first line\nsecond line")
            term.mouseDragged(with:try mouse(.leftMouseDragged,count:3,column:2,row:2,in:term,window:window))
            XCTAssertEqual(copied(term),"second line\nthird line")
            term.mouseUp(with:try mouse(.leftMouseUp,count:3,column:2,row:2,in:term,window:window))
        }
    }

    func testSwitchingPanesClearsThePreviousSelection() throws {
        let left = TermTab.local(rows:24,cols:80), right = TermTab.local(rows:24,cols:80)
        let workspace = Workspace(seed:left)
        defer { workspace.killAll() }
        XCTAssertTrue(workspace.insertPane(right,beside:left.wsLeafId,zone:.right))
        let term = try XCTUnwrap(right.term)
        term.selAnchor = .init(row:0,col:0)
        term.selCaret = .init(row:0,col:5)
        term.onFocusRequest?()
        XCTAssertNotNil(term.selAnchor)
        left.term?.onFocusRequest?()
        XCTAssertNil(term.selAnchor)
        XCTAssertNil(term.selCaret)
    }

    func testLinearHighlightHidesLeadingTrailingAndAllBlankRows() throws {
        try fixture(rows:5) { term,_,vt in
            feed("abc\r\n\r\ntext\r\n\r\n",to:vt)
            term.selAnchor = .init(row:4,col:10)
            term.selCaret = .init(row:0,col:8)
            XCTAssertEqual(term.selectionRegions().count,1)
            term.selCaret = .init(row:3,col:2)
            XCTAssertTrue(term.selectionRegions().isEmpty)
        }
    }

    func testLinearHighlightTrimsBlankTailsAndShowsOnlyASmallBlankLineMarker() throws {
        try fixture(rows:4) { term,_,vt in
            feed("   line one\r\n shorter\r\n\r\nline last",to:vt)
            term.selAnchor = .init(row:0,col:3);term.selCaret = .init(row:3,col:30)
            term.selectionDidChange()
            let regions = term.selectionRegions(),cell = term.cellSizePx()
            XCTAssertEqual(regions.count,4)
            XCTAssertEqual(regions[0].rect.minX,term.padX+3*cell.width,accuracy:0.001)
            XCTAssertEqual(regions[0].rect.maxX,term.padX+11*cell.width,accuracy:0.001)
            XCTAssertEqual(regions[1].rect.maxX,term.padX+8*cell.width,accuracy:0.001)
            XCTAssertEqual(regions[2].rect.width,3,accuracy:0.001)
            XCTAssertEqual(regions[3].rect.maxX,term.padX+9*cell.width,accuracy:0.001)
            XCTAssertEqual(copied(term),"line one\n shorter\n\nline last")
            XCTAssertEqual(term.selCaret?.col,30,"Visual trimming must preserve the real range")
            let image = try render(term)
            if let directory = ProcessInfo.processInfo.environment["HARBOR_COMPONENT_SHOTS"] {
                let folder = URL(fileURLWithPath:directory);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                try image.representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent("selection-refined.png"))
            }
        }
    }

    func testBlockSelectionKeepsItsWidthAndJoinedRowsHaveNoCornerGapsOrAlphaSeams() throws {
        try fixture(rows:3) { term,_,vt in
            feed("one\r\ntwo\r\nthree",to:vt)
            term.lineHeight = 1.15
            term.blockSel = true;term.selAnchor = .init(row:0,col:0);term.selCaret = .init(row:2,col:12)
            term.selectionDidChange()
            let regions = term.selectionRegions(),cell = term.cellSizePx()
            XCTAssertEqual(regions.count,3)
            for region in regions { XCTAssertEqual(region.rect.width,12*cell.width,accuracy:0.001) }
            XCTAssertEqual(regions[0].corners,SIMD4<Float>(2,2,0,0))
            XCTAssertEqual(regions[1].corners,.zero)
            XCTAssertEqual(regions[2].corners,SIMD4<Float>(0,0,2,2))
            for scale: CGFloat in [1,2] {
                let image = try render(term,scale:scale),x = Int((term.padX+10.5*cell.width)*scale)
                let boundary = Int((term.padY+cell.height)*scale)
                var reference = [Int](repeating:0,count:4);image.getPixel(&reference,atX:x,y:boundary-2)
                for y in (boundary-1)...(boundary+2) {
                    var value = [Int](repeating:0,count:4);image.getPixel(&value,atX:x,y:y)
                    for (a,b) in zip(value,reference) { XCTAssertEqual(a,b,accuracy:1,"No shared-row alpha seam at \(scale)x") }
                }
            }
            XCTAssertEqual(MemoryLayout<TerminalMetalRenderer.Vertex>.stride,80,"Selection must preserve the GPU vertex ABI")
        }
    }

    func testChangingSelectionReusesExistingGlyphLayouts() throws {
        try fixture { term,_,vt in
            feed("alpha beta gamma\r\nmore text",to:vt)
            _ = try render(term)
            let layouts = term.rowLayoutBuilds,generation = hb_vt_generation(vt)
            for end in [5,10,16,4,12] {
                term.selAnchor = .init(row:0,col:0);term.selCaret = .init(row:0,col:end)
                term.selectionDidChange();_ = try render(term)
                XCTAssertEqual(term.rowLayoutBuilds,layouts,"Dragging must not reshape unchanged terminal text")
            }
            XCTAssertEqual(hb_vt_generation(vt),generation)
        }
    }
}

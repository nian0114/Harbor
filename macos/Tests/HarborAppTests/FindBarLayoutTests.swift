import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class FindBarLayoutTests:XCTestCase {
    private final class ColorLayer: CALayer {
        var colorWrites = 0
        override var backgroundColor: CGColor? { didSet { colorWrites += 1 } }
        override var borderColor: CGColor? { didSet { colorWrites += 1 } }
    }
    func testUnchangedFocusAndHiddenWindowUpdatesDoNotRewriteColors() throws {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:200),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let box = FindFieldBox(frame:NSRect(x:0,y:0,width:200,height:30)), colors = ColorLayer()
        box.layer = colors; window.contentView!.addSubview(box)
        box.refreshFocus()
        for hidden in [false, true] {
            box.isHidden = hidden
            let writes = colors.colorWrites
            for _ in 0..<12 {
                NotificationCenter.default.post(name:NSWindow.didUpdateNotification,object:window)
                box.layout(); box.viewWillDraw()
            }
            XCTAssertEqual(colors.colorWrites,writes,"An unchanged find box must not schedule another display cycle")
        }
        box.applyTheme(TermTheme.for("harbor-light"))
        XCTAssertEqual(colors.backgroundColor,TermTheme.for("harbor-light").line.color.cgColor)
    }
    private func settle(_ view:NSView) { for _ in 0..<5 { view.needsLayout = true; view.layoutSubtreeIfNeeded() } }
    private func feed(_ value:String, _ vt:OpaquePointer) { value.withCString { hb_vt_feed(vt,$0,value.utf8.count) } }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    func testGeometryUsesExternalSearchIconAdjacentControlsAndBottomRuleOnly() throws {
        let bar = FindBar()
        for width:CGFloat in [1400,640,320] {
            bar.frame = NSRect(x:0,y:0,width:width,height:FindBar.height);settle(bar)
            let field = bar.fieldWrap.frame
            let count = bar.count.alignmentRect(forFrame:bar.count.frame)
            XCTAssertEqual(bar.bounds.height,42); XCTAssertEqual(bar.layer?.borderWidth,0)
            XCTAssertEqual(bar.searchIco.frame,NSRect(x:12,y:15,width:13,height:13))
            XCTAssertTrue(bar.searchIco.superview === bar)
            XCTAssertEqual(field.minX-bar.searchIco.frame.maxX,7)
            XCTAssertEqual(field.height,27);XCTAssertEqual(field.width,min(340,width-186))
            let text = bar.field.alignmentRect(forFrame:bar.field.frame)
            XCTAssertEqual(text.minX,11);XCTAssertEqual(text.minY,6)
            XCTAssertEqual(field.width-text.maxX,11)
            XCTAssertEqual(count.minX-field.maxX,7,accuracy:0.5);XCTAssertEqual(count.width,38)
            XCTAssertEqual(bar.iconBtns[0].frame.minX-count.maxX,7,accuracy:0.5)
            XCTAssertEqual(bar.iconBtns[1].frame.minX-bar.iconBtns[0].frame.maxX,7)
            XCTAssertEqual(bar.iconBtns[2].frame.minX-bar.iconBtns[1].frame.maxX,7)
            XCTAssertEqual(bar.iconBtns[0].frame.size,NSSize(width:23.5,height:29))
            XCTAssertEqual(bar.iconBtns[2].frame.size,NSSize(width:29,height:29))
            XCTAssertLessThanOrEqual(bar.iconBtns[2].frame.maxX,width-12)
            XCTAssertEqual(bar.field.font?.pointSize,12.5);XCTAssertEqual(bar.count.font?.pointSize,11.5)
            XCTAssertTrue(bar.count.font?.fontDescriptor.symbolicTraits.contains(.monoSpace) ?? false)
        }
    }
    func testFocusBorderFollowsRealFieldEditorAcrossThemesAndDisappearsWithoutAHalo() throws {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:200),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;defer { window.close() }
        let bar = FindBar(frame:NSRect(x:0,y:100,width:640,height:42)), other = NSTextField(frame:NSRect(x:10,y:10,width:200,height:24))
        let term = TerminalView();window.contentView!.addSubview(bar);window.contentView!.addSubview(other);bar.bind(term)
        for theme in TermTheme.all {
            term.theme = theme;bar.open();settle(bar)
            XCTAssertTrue(window.firstResponder === bar.field.currentEditor())
            XCTAssertTrue(bar.fieldWrap.isInputFocused)
            XCTAssertEqual(bar.fieldWrap.layer?.borderColor,Theme.blue.color.cgColor)
            XCTAssertEqual(bar.fieldWrap.layer?.backgroundColor,theme.line.color.cgColor)
            XCTAssertEqual(bar.fieldWrap.layer?.shadowOpacity,0)
            XCTAssertTrue(bar.fieldWrap.layer?.sublayers?.isEmpty ?? true)
            XCTAssertTrue(bar.fieldWrap.layer?.animationKeys()?.isEmpty ?? true)
            window.makeFirstResponder(other);settle(bar)
            XCTAssertFalse(bar.fieldWrap.isInputFocused)
            XCTAssertEqual(bar.fieldWrap.layer?.borderColor,theme.border.color.cgColor)
        }
    }
    func testIconHoverIsImmediateThemeLineAndExitClearsIt() throws {
        let bar = FindBar(), term = TerminalView();bar.bind(term)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:0,context:nil,eventNumber:0,clickCount:0,pressure:0))
        for theme in TermTheme.all {
            term.theme = theme
            for button in bar.iconBtns {
                button.mouseEntered(with:event)
                XCTAssertEqual(button.layer?.backgroundColor,theme.line.color.cgColor)
                XCTAssertEqual(button.layer?.cornerRadius,7)
                XCTAssertTrue(button.layer?.animationKeys()?.isEmpty ?? true)
                button.mouseExited(with:event);XCTAssertNil(button.layer?.backgroundColor)
            }
        }
    }
    func testInputCountsRealRowsTrimsWhitespaceAndRetainsNativeSelectionWhenPaintingFocus() throws {
        let vt = try XCTUnwrap(hb_vt_new(6,80,20));defer { hb_vt_free(vt) }
        let term = TerminalView();term.extVt = vt;defer { term.extVt = nil }
        feed("Harbor Alpha Harbor\r\nplain line\r\nHarbor Bravo\r\nHarbor Charlie",vt)
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:640,height:200),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false;defer { window.close() }
        let bar = FindBar(frame:NSRect(x:0,y:0,width:640,height:42));window.contentView!.addSubview(bar);bar.bind(term);bar.open()
        bar.devSet("  harbor  ");XCTAssertEqual(bar.countText,"1/3")
        let editor = try XCTUnwrap(bar.field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location:2,length:3));bar.fieldWrap.refreshFocus()
        XCTAssertEqual(editor.selectedRange(),NSRange(location:2,length:3))
        XCTAssertTrue(bar.control(bar.field,textView:editor,doCommandBy:#selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(bar.countText,"2/3")
        XCTAssertTrue(bar.control(bar.field,textView:editor,doCommandBy:#selector(NSResponder.insertLineBreak(_:))))
        XCTAssertEqual(bar.countText,"1/3")
        bar.devSet("no-match-fixture");XCTAssertEqual(bar.countText,"0/0")
        bar.devSet("   ");XCTAssertEqual(bar.countText,"0/0")
        bar.devSet(String(repeating:"a",count:257));XCTAssertEqual(bar.countText,L("查询过长"))
        bar.devSet("harbor");XCTAssertEqual(bar.countText,"1/3")
        var closes = 0;bar.onClose = { closes += 1 }
        XCTAssertTrue(bar.control(bar.field,textView:editor,doCommandBy:#selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(closes,1)
    }
}

import AppKit
import HarborKit
import XCTest
@testable import Harbor

/// Exercise AppKit layout without ordering a window, taking snapshots or
/// touching the general pasteboard.
final class WorkerBMarkdownReaderTests: XCTestCase {
    private var window: NSWindow!
    override func setUp() {
        super.setUp()
        _ = NSApplication.shared
        window = NSWindow(contentRect:NSRect(x:0,y:0,width:432,height:600),styleMask:.borderless,
                          backing:.buffered,defer:true)
        window.isReleasedWhenClosed = false
    }
    override func tearDown() {
        window.close(); window = nil
        super.tearDown()
    }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func item<T:NSView>(_ id:String,as type:T.Type) throws -> T {
        try XCTUnwrap(descendants(window.contentView!).first { $0.accessibilityIdentifier() == id } as? T,id)
    }
    private func mount(_ source:String) throws -> MarkdownDrawer {
        let drawer = MarkdownDrawer(document:try XCTUnwrap(MarkdownDocument(source)),title:"A very long document title.md")
        window.contentView = drawer
        drawer.layoutSubtreeIfNeeded()
        XCTAssertFalse(window.isVisible)
        return drawer
    }

    func testReaderLayoutAndReadOnlyBlocks() throws {
        let source = "# Heading\n## Second\n### Third\nBody with `code`\n- [x] done\n* [ ] pending\n> one\n> two\n\n| A | B |\n| --- | --- |\n| first | last |\n"
        let drawer = try mount(source)
        let views = descendants(drawer)
        XCTAssertEqual(drawer.layer?.hbBg,"card")
        XCTAssertEqual(drawer.shadow?.shadowOffset.width,-16)
        var right: CGFloat = 0
        for id in ["markdown-title","markdown-read-only","markdown-mode","markdown-pin","markdown-close"] {
            let view = try item(id,as:NSView.self)
            let rect = view.convert(view.bounds,to:drawer)
            XCTAssertGreaterThan(rect.width,0,id)
            XCTAssertGreaterThanOrEqual(rect.minX,right,id)
            XCTAssertLessThanOrEqual(rect.maxX,drawer.bounds.width,id)
            right = rect.maxX
        }
        let labels = views.compactMap { $0 as? MarkdownText }
        for (label,size) in [("Heading",CGFloat(19)),("Second",15),("Third",13.5),("Body with code",13)] {
            let field = try XCTUnwrap(labels.first { $0.stringValue == label },label)
            let attrs = field.attributedStringValue.attributes(at:0,effectiveRange:nil)
            XCTAssertEqual((attrs[.font] as? NSFont)?.pointSize,size)
            let style = try XCTUnwrap(attrs[.paragraphStyle] as? NSParagraphStyle)
            XCTAssertEqual(style.minimumLineHeight,size*1.68,accuracy:0.01)
            XCTAssertGreaterThanOrEqual(field.bounds.height,size*1.68-1)
            if size == 13 {
                let font = field.attributedStringValue.attribute(.font,at:10,effectiveRange:nil) as? NSFont
                XCTAssertEqual(try XCTUnwrap(font).pointSize,11.8,accuracy:0.01)
            }
        }
        let boxes = views.filter { $0.accessibilityIdentifier() == "markdown-task" }
        XCTAssertEqual(boxes.count,2)
        XCTAssertEqual(boxes.map { $0.layer?.hbBorder },["green","line-strong"])
        for box in boxes {
            XCTAssertEqual(box.bounds.size,NSSize(width:14,height:14))
            XCTAssertFalse(box is NSControl && (box as? NSControl)?.action != nil)
        }
        let quote = try item("markdown-quote",as:NSView.self)
        XCTAssertEqual(quote.layer?.hbBg,"accent-soft")
        XCTAssertEqual(quote.subviews.first?.bounds.width,3)
        XCTAssertEqual((quote.subviews.last as? NSTextField)?.stringValue,"one\ntwo")
        let grid = try item("markdown-table",as:NSGridView.self)
        XCTAssertEqual(grid.layer?.cornerRadius,8)
        XCTAssertEqual(grid.layer?.hbBorder,"line")
        XCTAssertEqual(grid.layer?.hbBg,"line-soft")
        let cell = try XCTUnwrap(grid.cell(atColumnIndex:1,rowIndex:0).contentView)
        XCTAssertEqual(cell.frame.width,grid.bounds.width/2,accuracy:1)
        XCTAssertGreaterThanOrEqual(cell.frame.height,28)
        XCTAssertEqual(cell.subviews.first?.frame.minX,10)
    }

    func testHorizontalCodeScrollAndExactRawSwitch() throws {
        let code = "let value = 42\n  " + String(repeating:"abc",count:120)
        let source = "```swift\n" + code + "\n```\n\n" + String(repeating:"long paragraph\n\n",count:50)
        let drawer = try mount(source)
        let scroll = try item("markdown-code-scroll",as:NSScrollView.self)
        let pre = try XCTUnwrap(scroll.documentView)
        let field = try item("markdown-code",as:NSTextView.self)
        XCTAssertTrue(scroll.hasHorizontalScroller)
        XCTAssertGreaterThan(pre.frame.width,scroll.bounds.width)
        XCTAssertEqual(field.string,code)
        XCTAssertFalse(field.isEditable)
        let styled = field.attributedString().copy() as! NSAttributedString
        XCTAssertTrue(window.makeFirstResponder(field))
        field.setSelectedRange(NSRange(location:0,length:3))
        XCTAssertTrue(window.makeFirstResponder(nil))
        XCTAssertEqual(field.attributedString(),styled)
        let wheel = try XCTUnwrap(CGEvent(scrollWheelEvent2Source:nil,units:.pixel,wheelCount:2,
                                          wheel1:-60,wheel2:0,wheel3:0).flatMap(NSEvent.init(cgEvent:)))
        field.scrollWheel(with:wheel)
        XCTAssertGreaterThan(drawer.scroll.contentView.bounds.minY,0)
        XCTAssertEqual(field.frame.minX,13)
        XCTAssertEqual(field.frame.minY,11)
        XCTAssertGreaterThan(field.frame.height,36)
        XCTAssertLessThan(field.frame.height,40)
        let mode = try item("markdown-mode",as:MarkdownModeControl.self)
        XCTAssertEqual(mode.layer?.cornerRadius,7)
        let segments = mode.arrangedSubviews.compactMap { $0 as? NSButton }
        XCTAssertEqual(segments.map(\.state),[.on,.off])
        drawer.scroll.contentView.scroll(to:NSPoint(x:0,y:80))
        try XCTUnwrap(segments.last).performClick(nil)
        drawer.layoutSubtreeIfNeeded()
        XCTAssertEqual(segments.map(\.state),[.off,.on])
        let raw = try item("markdown-raw",as:NSTextField.self)
        XCTAssertEqual(raw.stringValue,source)
        XCTAssertEqual(raw.layer?.cornerRadius,9)
        XCTAssertEqual(raw.convert(raw.bounds,to:drawer.scroll.contentView).minY,18,accuracy:1)
        XCTAssertGreaterThan(raw.bounds.height,drawer.scroll.bounds.height)
        XCTAssertLessThanOrEqual(raw.bounds.width,drawer.scroll.bounds.width-39)
        let drawing = try XCTUnwrap(raw.cell?.drawingRect(forBounds:raw.bounds))
        XCTAssertGreaterThanOrEqual(drawing.minX,14)
        XCTAssertGreaterThanOrEqual(drawing.minY,13)
        XCTAssertEqual(drawer.scroll.contentView.bounds.minY,0,accuracy:1)
        try XCTUnwrap(segments.first).performClick(nil)
        XCTAssertFalse(mode.showsRaw)
    }

    func testWideAndTallTablesAreBoundedAndRawIncludesTheRemainder() throws {
        let wide = Array(repeating:"col",count:13).joined(separator:"|")
        let tall = String(repeating:"a|b\n",count:130)
        let source = wide+"\n"+Array(repeating:"---",count:13).joined(separator:"|")+"\n\nA|B\n---|---\n"+tall+"\nLast"
        let drawer = try mount(source)
        let grids = descendants(drawer).compactMap { $0 as? NSGridView }
        XCTAssertEqual(grids.map(\.numberOfColumns),[12,2])
        XCTAssertEqual(grids.map(\.numberOfRows),[1,128])
        drawer.selectRaw(true)
        drawer.layoutSubtreeIfNeeded()
        let raw = try item("markdown-raw",as:NSTextField.self)
        XCTAssertEqual(raw.stringValue,source)
        XCTAssertGreaterThan(raw.bounds.height,130*19.2)
    }

    func testLongRawTokenWrapsAndHeaderStaysFixed() throws {
        let source = String(repeating:"m",count:1500)
        let drawer = try mount(source)
        let mode = try item("markdown-mode",as:MarkdownModeControl.self)
        let status = try item("markdown-status",as:NSTextField.self)
        let header = mode.convert(mode.bounds,to:drawer)
        let footer = status.convert(status.bounds,to:drawer)
        drawer.selectRaw(true)
        drawer.layoutSubtreeIfNeeded()
        let raw = try item("markdown-raw",as:NSTextField.self)
        XCTAssertGreaterThan(raw.bounds.height,550)
        XCTAssertLessThanOrEqual(raw.bounds.width,drawer.scroll.bounds.width-39)
        XCTAssertEqual(mode.convert(mode.bounds,to:drawer),header)
        XCTAssertEqual(status.convert(status.bounds,to:drawer),footer)
    }

    func testShortRawAndPinEndpoints() throws {
        let drawer = try mount("one")
        drawer.selectRaw(true)
        drawer.layoutSubtreeIfNeeded()
        let raw = try item("markdown-raw",as:MarkdownText.self)
        XCTAssertGreaterThanOrEqual(raw.bounds.height,45)
        let style = try XCTUnwrap(raw.attributedStringValue.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)
        XCTAssertEqual(style.minimumLineHeight,19.2,accuracy:0.01)
        let pin = try item("markdown-pin",as:MarkdownPinButton.self)
        let glyph = try XCTUnwrap(pin.layer?.sublayers?.first { $0.bounds.width == 14 })
        XCTAssertNotNil(glyph.contents)
        let angle = try XCTUnwrap(glyph.value(forKeyPath:"transform.rotation.z") as? NSNumber)
        XCTAssertEqual(abs(angle.doubleValue),32 * .pi / 180,accuracy:0.001)
        drawer.togglePin()
        XCTAssertTrue(CATransform3DIsIdentity(glyph.transform))
        if !ViewEntrance.reduceMotion {
            let motion = try XCTUnwrap(glyph.animation(forKey:"markdown-pin-rotation"))
            XCTAssertEqual(motion.duration,0.18,accuracy:0.001)
        }
        drawer.togglePin()
        XCTAssertNil(pin.layer?.hbBorder)
    }

    func testPaneInset() throws {
        let leaf = TermTab.local(rows:24,cols:80)
        let workspace = Workspace(seed:leaf,restoreWorkspaceMode:true)
        window.contentView = workspace.view
        workspace.layoutNow()
        leaf.markdown.offer("# Header\n- item")
        defer { leaf.markdown.hidePill() }
        let pill = try XCTUnwrap(leaf.markdown.pill)
        XCTAssertEqual(leaf.view.bounds.maxX-pill.frame.maxX,10,accuracy:0.5)
        XCTAssertEqual(pill.frame.minY,10,accuracy:0.5)
    }

    func testPinAndCopyFeedbackAcrossModes() throws {
        ClipboardCopy.beginDevCapture(); defer { ClipboardCopy.endDevCapture() }
        let board = try XCTUnwrap(ClipboardCopy.devCapturePasteboard)
        let source = "```sh\n  echo ok\n```\n\n  final\r\n"
        let drawer = try mount(source)
        let pin = try item("markdown-pin",as:MarkdownPinButton.self)
        XCTAssertEqual(pin.bounds.size,NSSize(width:28,height:28))
        let saved = ViewEntrance.devReduceMotion
        defer { ViewEntrance.devReduceMotion = saved }
        ViewEntrance.devReduceMotion = true
        pin.performClick(nil)
        XCTAssertTrue(drawer.pinned)
        XCTAssertEqual(pin.layer?.hbBorder,"accent-border")
        XCTAssertFalse(pin.layer?.sublayers?.contains { $0.animation(forKey:"markdown-pin-rotation") != nil } == true)
        let label = try item("markdown-status",as:NSTextField.self)
        XCTAssertEqual(label.stringValue,L("已置顶")+" · "+String(format:L("行数 %d"),6))
        let code = try item("markdown-copy-code",as:HBtn.self)
        let copy = try item("markdown-copy-source",as:HBtn.self)
        code.onTap?()
        XCTAssertEqual(board.string(forType:.string),"  echo ok")
        XCTAssertEqual(code.titleText,L("已复制 ✓"))
        let width = copy.frame.width
        copy.onTap?()
        XCTAssertEqual(board.string(forType:.string),source)
        drawer.selectRaw(true)
        drawer.layoutSubtreeIfNeeded()
        XCTAssertEqual(copy.frame.width,width)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.65))
        copy.onTap?()
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.95))
        XCTAssertEqual(code.titleText,L("复制代码"))
        XCTAssertEqual(copy.titleText,L("已复制 ✓"))
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.7))
        XCTAssertEqual(copy.titleText,L("复制原文"))
        XCTAssertEqual(board.string(forType:.string),source)
    }

    func testPillFollowsLiveTerminalThemeAndStatusInset() throws {
        let leaf = TermTab.local(rows:24,cols:80)
        window.contentView = leaf.view
        leaf.markdown.offer("# Hello\n- [ ] task")
        let pill = try XCTUnwrap(leaf.markdown.pill)
        let term = try XCTUnwrap(leaf.term)
        defer { leaf.markdown.hidePill() }
        XCTAssertEqual(leaf.view.bounds.maxX-pill.frame.maxX,16,accuracy:0.5)
        XCTAssertEqual(pill.frame.minY+Workspace.statusBarHeight,38,accuracy:0.5)
        XCTAssertEqual(pill.layer?.cornerRadius,pill.bounds.height/2)
        XCTAssertTrue(pill.subviews.contains { $0 is NSVisualEffectView })
        let row = try XCTUnwrap(pill.subviews.last?.layer)
        for theme in TermTheme.all + [TermTheme.for("ubuntu")] {
            term.theme = theme
            XCTAssertEqual(row.backgroundColor,theme.bar.withAlpha(0.9).color.cgColor)
            let border = ControlColorMotion.interpolate(theme.border.color,Theme.blue.color,fraction:0.42,space:.sRGB)
            XCTAssertEqual(row.borderColor,border.cgColor)
        }
    }
}

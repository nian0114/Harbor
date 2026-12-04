import AppKit
import CoreText
import HarborKit
import XCTest
@testable import Harbor

final class SftpCrumbTypographyTests:AppControllerTestCase {
    // Filesystem fixtures are stable names, independent of the UI language.
    private let cjkWord="\u{4e2d}\u{6587}"
    private var cjkFolder:String { cjkWord+"\u{76ee}\u{5f55}" }
    private func all(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(all) }
    func testLegacyStyleRequestCannotConsumeTheBreadcrumbTextViewport() throws {
        let stack=NSStackView();stack.orientation = .horizontal;stack.spacing=6
        for _ in 0..<6 {
            let chip=CrumbChip(cjkFolder);chip.translatesAutoresizingMaskIntoConstraints=false
            NSLayoutConstraint.activate([chip.widthAnchor.constraint(equalToConstant:chip.intrinsicContentSize.width),
                chip.heightAnchor.constraint(equalToConstant:chip.intrinsicContentSize.height)])
            stack.addArrangedSubview(chip)
        }
        let scroll=SftpCrumbScroll(stack:stack)
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:200,height:25),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=scroll;defer { window.close() }
        scroll.scrollerStyle = .legacy
        for _ in 0..<5 { scroll.tile();scroll.needsLayout=true;scroll.layoutSubtreeIfNeeded() }
        XCTAssertEqual(scroll.scrollerStyle,.overlay)
        XCTAssertEqual(scroll.contentSize.height,25,accuracy:0.01)
        XCTAssertEqual(try XCTUnwrap(scroll.documentView).bounds.height,25,accuracy:0.01)
        scroll.contentView.scroll(to:.zero);scroll.reflectScrolledClipView(scroll.contentView)
        scroll.needsLayout=true;scroll.layoutSubtreeIfNeeded()
        XCTAssertEqual(scroll.contentView.bounds.minX,0,accuracy:0.01)
    }
    func testNaturalCrumbsUseActualLatinAndCJKLineBoxesAndFinalIconSize() {
        for (label,width,height):(String,CGFloat,CGFloat) in [("/",40.265625,23),("projects",84.09375,23),(cjkFolder,86.484375,25),("Project "+cjkWord,106.5,25)] {
            let chip=CrumbChip(label)
            XCTAssertEqual(chip.intrinsicContentSize.width,width,accuracy:0.02,label)
            XCTAssertEqual(chip.intrinsicContentSize.height,height,accuracy:0.01,label)
            XCTAssertEqual(chip.layer?.cornerRadius,6)
            let attachment=chip.attributedTitle.attribute(.attachment,at:0,effectiveRange:nil) as? NSTextAttachment
            XCTAssertEqual(attachment?.image?.size,NSSize(width:13,height:13))
            if label.contains(cjkWord) {
                let names=(CTLineGetGlyphRuns(CTLineCreateWithAttributedString(chip.attributedTitle)) as! [CTRun]).map {
                    let attrs=CTRunGetAttributes($0) as NSDictionary
                    return CTFontCopyPostScriptName(attrs[kCTFontAttributeName] as! CTFont) as String
                }
                XCTAssertTrue(names.contains("PingFangSC-Regular"))
            }
        }
    }
    func testRealChinesePathGrowsTheRowAndRestoresLatinHeightWithoutLosingNavigation() throws {
        let parent=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let child=parent.appendingPathComponent(cjkFolder+"/Project "+cjkWord)
        try FileManager.default.createDirectory(at:child,withIntermediateDirectories:true)
        try Data("fixture".utf8).write(to:child.appendingPathComponent("notes.md"))
        defer { try? FileManager.default.removeItem(at:parent) }
        let view=SftpView(frame:NSRect(x:0,y:0,width:1400,height:900))
        let window=NSWindow(contentRect:view.bounds,styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=view
        defer { view.teardown();window.close() }
        func settle(_ condition:()->Bool = { true }) {
            let deadline=Date(timeIntervalSinceNow:4)
            repeat {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
                for _ in 0..<5 { view.needsLayout=true;view.layoutSubtreeIfNeeded() }
            } while !condition() && Date()<deadline
            XCTAssertTrue(condition())
        }
        let pane=view.panes[0];pane.pick(nil);settle { pane.state == .browse }
        let fs=pane.fs
        for path in [child.path,parent.path,child.path] {
            pane.browseTo(path,nav:true);settle()
            let scroll=try XCTUnwrap(all(view).first { $0.accessibilityIdentifier()=="sftp-crumb-scroll-0" } as? SftpCrumbScroll)
            let buttons=all(scroll).compactMap { $0 as? CrumbChip }
            let expected:CGFloat=path==parent.path ? 23:25
            for width:CGFloat in [1400,640,1400] {
                window.setContentSize(NSSize(width:width,height:900));settle()
                XCTAssertEqual(scroll.bounds.height,expected,accuracy:0.01)
                let doc=try XCTUnwrap(scroll.documentView)
                XCTAssertEqual(doc.frame.height,expected,accuracy:0.01)
                for chip in buttons {
                    XCTAssertEqual(chip.bounds.height,chip.intrinsicContentSize.height,accuracy:0.01)
                    XCTAssertEqual(doc.convert(chip.bounds,from:chip).midY,doc.bounds.midY,accuracy:0.5)
                }
                let table=try XCTUnwrap(all(view).first { $0.accessibilityIdentifier()=="sftp-files-scroll-0" })
                let a=view.convert(scroll.bounds,from:scroll),b=view.convert(table.bounds,from:table)
                XCTAssertEqual(a.minY-b.maxY,10,accuracy:0.01)
            }
            XCTAssertTrue(pane.fs === fs)
        }
        let up=try XCTUnwrap(all(view).first { $0.accessibilityIdentifier()=="sftp-up-0" } as? NSButton)
        up.performClick(nil);settle { pane.cwd==child.deletingLastPathComponent().path }
        let back=try XCTUnwrap(all(view).first { $0.accessibilityIdentifier()=="sftp-back-0" } as? NSButton)
        back.performClick(nil);settle { pane.cwd==child.path }
        let crumb=try XCTUnwrap(all(view).compactMap { $0 as? CrumbChip }.first { $0.identifier?.rawValue==parent.path })
        crumb.performClick(nil);settle { pane.cwd==parent.path }
        XCTAssertTrue(pane.fs === fs)
    }
}

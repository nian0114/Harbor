import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class WorkerAConnectionTests: XCTestCase {
    func testUnresolvedHostProgressFollowsAllSkinsAcrossFailureAndCompletion() throws {
        let mode = Theme.mode, theme = Theme.appThemeID
        defer { Theme.mode = mode; Theme.appThemeID = theme; Theme.reapply() }
        let tab = SSHTab(hostId:"missing-worker-a-host",quickTarget:nil,window:nil,title:"Unknown")
        defer { tab.kill() }
        func descendants(_ view:NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let progress = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? SSHConnectionProgress }.first)
        for skin in AppTheme.all {
            progress.advance(to:1)
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            XCTAssertEqual(progress.bars[0].layer?.backgroundColor,skin.color("trackBg").color.cgColor,skin.id)
            XCTAssertEqual(progress.nodes[1].layer?.backgroundColor,skin.color("trackBg").color.cgColor,skin.id)
            progress.advance(to:4)
            XCTAssertEqual(progress.nodes[1].layer?.backgroundColor,Theme.blue.color.cgColor)
            progress.stop()
            XCTAssertEqual(progress.nodes[0].layer?.backgroundColor,Theme.red.color.cgColor)
            XCTAssertEqual(progress.nodes[1].layer?.backgroundColor,skin.color("trackBg").color.cgColor)
        }
    }

    func testSftpLogReservesBorderAndFractionalLineBoxes() throws {
        let page = SftpConnectionPage(frame:NSRect(x:0,y:0,width:700,height:200))
        page.append("resolve",error:false); page.append("TCP",error:false); page.append("failure",error:true)
        page.layoutSubtreeIfNeeded()
        let card = page.logCard
        XCTAssertEqual(card.layer?.borderWidth,1); XCTAssertEqual(card.layer?.hbBorder,"line")
        XCTAssertEqual(card.frame.height,98.4,accuracy:0.01)
        let labels = card.subviews.compactMap { $0 as? NSTextField }
        let icons = card.subviews.compactMap { $0 as? NSImageView }
        XCTAssertEqual(labels.count,3); XCTAssertEqual(icons.count,3)
        for (index,label) in labels.enumerated() {
            XCTAssertEqual(label.font?.pointSize,12)
            XCTAssertEqual(label.hbText,index == 2 ? "red" : "text")
            let style = try XCTUnwrap(label.attributedStringValue.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)
            XCTAssertEqual(style.minimumLineHeight,22.8); XCTAssertEqual(style.maximumLineHeight,22.8)
            let rect = label.alignmentRect(forFrame:label.frame)
            XCTAssertEqual(card.bounds.width - rect.maxX,17,accuracy:0.01)
            XCTAssertEqual(icons[index].frame.minX,17)
            XCTAssertEqual(icons[index].frame.midY,card.bounds.height - 15 - (CGFloat(index)+0.5)*22.8,accuracy:0.01)
        }
        page.append(String(repeating:"diagnostic ",count:120),error:true); page.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(card.frame.height,200)
        page.setLogsHidden(true); page.layoutSubtreeIfNeeded(); XCTAssertEqual(page.actions.frame.minY,60)
        page.reset(); XCTAssertTrue(page.lines.isEmpty)
    }
}

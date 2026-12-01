import AppKit
import HarborKit
import XCTest
@testable import Harbor

final class SSHConnectionProgressTests: XCTestCase {
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func mount(_ view:NSView,width:CGFloat=700,height:CGFloat=500) -> NSWindow {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:width,height:height),styleMask:[.borderless,.resizable],backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentView = view; view.layoutSubtreeIfNeeded(); return window
    }
    func testTwoEndpointsPreserveFiveRealStagesAndNeverFinishFromTimeAlone() {
        let progress = SSHConnectionProgress(frame:NSRect(x:0,y:0,width:430,height:34))
        progress.layoutSubtreeIfNeeded()
        XCTAssertEqual(progress.nodes.count,2); XCTAssertEqual(progress.bars.count,1)
        XCTAssertEqual(progress.nodes.first?.frame.size,NSSize(width:34,height:34))
        XCTAssertEqual(progress.nodes.last?.frame.maxX,430)
        XCTAssertEqual(progress.bars.first?.frame,NSRect(x:17,y:15.5,width:396,height:3))
        for stage in 0..<5 { progress.advance(to:stage); XCTAssertEqual(progress.current,stage) }
        progress.stop(); XCTAssertTrue(progress.failed)
        progress.advance(to:0); XCTAssertFalse(progress.failed); XCTAssertEqual(progress.current,0)
        progress.advance(to:99); XCTAssertEqual(progress.current,0)
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03)); XCTAssertEqual(progress.current,0)
    }
    func testHeaderProgressActionsAndOptionalLogFollowTheUpdatedColumn() throws {
        let tab = SSHTab(hostId:"saved-layout-fixture",quickTarget:nil,window:nil,title:"fixture")
        let window = mount(tab.view); defer { tab.kill(); window.close() }
        let page = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? SSHConnectionPage }.first)
        XCTAssertTrue(page.logCard.isHidden)
        XCTAssertEqual(page.header.frame.minY,128); XCTAssertEqual(page.header.frame.height,42)
        XCTAssertEqual(page.progress.frame.minY,204); XCTAssertEqual(page.progress.frame.height,34)
        XCTAssertEqual(page.actions.frame.minY,256)
        let ids = Set(descendants(tab.view).map { $0.accessibilityIdentifier() })
        XCTAssertTrue(ids.contains("conn-stage-close")); XCTAssertTrue(ids.contains("conn-hidelog"))
        XCTAssertFalse(ids.contains("conn-restart")); XCTAssertFalse(ids.contains("conn-stage-edit-host"))
        let toggle = try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == "conn-hidelog" } as? HBtn)
        XCTAssertEqual(toggle.titleText,L("显示日志"))
        tab.conn(tab.conn,stage:2,line:"handshake event",mark:" ")
        toggle.performClick(nil); page.layoutSubtreeIfNeeded()
        XCTAssertFalse(page.logCard.isHidden); XCTAssertEqual(toggle.titleText,L("隐藏日志"))
        XCTAssertTrue(page.logLabel.stringValue.contains("handshake event"))
        XCTAssertEqual(page.logCard.frame.minY-page.actions.frame.maxY,26)
        let text = page.logLabel.attributedStringValue
        XCTAssertEqual((text.attribute(.font,at:0,effectiveRange:nil) as? NSFont)?.pointSize,12)
        XCTAssertEqual((text.attribute(.paragraphStyle,at:0,effectiveRange:nil) as? NSParagraphStyle)?.minimumLineHeight,22.8)
        toggle.performClick(nil); page.layoutSubtreeIfNeeded()
        XCTAssertTrue(page.logCard.isHidden); XCTAssertEqual(page.actions.frame.minY,256)
    }
    func testLongLogsAndFailureRemainScrollableWithoutRetiredRecoveryButtons() throws {
        let tab = SSHTab(hostId:"saved-layout-fixture",quickTarget:nil,window:nil,title:"fixture")
        let window = mount(tab.view,width:360,height:220); defer { tab.kill(); window.close() }
        let page = try XCTUnwrap(descendants(tab.view).compactMap { $0 as? SSHConnectionPage }.first)
        page.setLogsHidden(false)
        for stage in 0..<12 { page.append(String(repeating:"long endpoint ",count:8)+String(stage),error:false) }
        tab.connFailed(tab.conn,code:1,title:"Fixture connection failure",details:String(repeating:"technical detail ",count:30))
        page.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(page.content.bounds.height,page.contentSize.height)
        let close = try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == "conn-stage-close" })
        page.content.scrollToVisible(close.convert(close.bounds,to:page.content))
        XCTAssertTrue(page.contentView.bounds.contains(close.convert(close.bounds,to:page.content)))
        let ids = Set(descendants(tab.view).map { $0.accessibilityIdentifier() })
        XCTAssertFalse(ids.contains("conn-retry")); XCTAssertFalse(ids.contains("conn-edit-host"))
        XCTAssertTrue(page.progress.failed)
    }
}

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
    func testRestoredSSHShowsProgressOnlyAfterActivation() throws {
        let tab = SSHTab(hostId:nil,quickTarget:"user@example.org",window:nil,title:"fixture")
        let window = mount(tab.view); defer { tab.kill(); window.close() }
        let page = try XCTUnwrap(tab.onboarding)
        page.onConnect = { _,_ in }
        tab.deferSessionStart(source:.init(id:tab.wsLeafId,kind:.ssh,title:"fixture"))
        tab.view.layoutSubtreeIfNeeded()
        let connect = try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == "session-restore-connect" } as? HBtn)
        XCTAssertEqual(connect.bounds.height,connect.paddedContentSize.height,accuracy:0.5)
        XCTAssertGreaterThanOrEqual(connect.bounds.width,connect.measuredTextSize.width + 27.5)
        XCTAssertEqual(connect.layer?.cornerRadius,8)
        XCTAssertTrue(page.isHidden)
        XCTAssertTrue(tab.activateRestoredSession())
        XCTAssertFalse(page.isHidden)
        let status = try XCTUnwrap(descendants(page).first { $0.accessibilityIdentifier() == "ssh-connection-status" } as? NSTextField)
        XCTAssertFalse(status.isHidden)
        XCTAssertEqual(status.stringValue,L("正在重新连接 SSH…"))
        for (stage,text) in [L("正在解析主机地址…"),L("正在重新连接 SSH…"),L("SSH 握手…"),L("正在验证身份…"),L("正在启动终端…")].enumerated() {
            page.append("event",stage:stage,error:false)
            XCTAssertEqual(status.stringValue,text)
        }
        page.failed("failure",details:nil)
        XCTAssertTrue(status.isHidden)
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
    func testReconnectFailureReservesSpaceAndCanBeDismissed() throws {
        let tab = SSHTab(hostId:"saved-layout-fixture",quickTarget:nil,window:nil,title:"fixture")
        let window = mount(tab.view,width:360,height:220)
        let original = Theme.appThemeID
        defer { Theme.appThemeID = original; Theme.reapply(); tab.kill(); window.close() }
        let term = try XCTUnwrap(tab.term)
        term.isHidden = false
        tab.view.layoutSubtreeIfNeeded()
        let height = term.frame.height
        for theme in ["harbor-light","midnight-slate"] {
            Theme.appThemeID = theme
            tab.showReconnectFailure(title:"Timeout",hint:"Check network",details:"diagnostic")
            Theme.reapply()
            tab.view.layoutSubtreeIfNeeded()
            let bars = tab.view.subviews.filter { $0.accessibilityIdentifier() == "ssh-reconnect-failure" }
            XCTAssertEqual(bars.count,1)
            let bar = try XCTUnwrap(bars.first)
            XCTAssertEqual(bar.layer?.backgroundColor,Theme.pillErrBg.color.cgColor)
            let label = try XCTUnwrap(descendants(bar).first { $0.accessibilityIdentifier() == "conn-error-title" } as? NSTextField)
            XCTAssertEqual(label.textColor,Theme.pillErrFg.color)
            XCTAssertEqual(term.frame.height+bar.frame.height,height,accuracy:1)
        }
        let close = try XCTUnwrap(descendants(tab.view).first { $0.accessibilityIdentifier() == "ssh-reconnect-close" } as? NSButton)
        close.performClick(nil)
        tab.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(term.frame.height,height,accuracy:1)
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
    func testLogRowsWrapWithoutMovingTextColumnsAndCopyPlainEventsAcrossRows() throws {
        let page = SSHConnectionPage()
        let window = mount(page,width:700,height:500); defer { window.close() }
        let long = String(repeating:"long real handshake event ",count:12)
        page.append(long,error:false); page.append("authentication rejected",error:true)
        page.layoutSubtreeIfNeeded()
        let log = page.logLabel; log.layoutSubtreeIfNeeded()
        XCTAssertEqual(log.iconFrames.count,2)
        XCTAssertGreaterThan(log.iconFrames[1].minY,log.iconFrames[0].maxY)
        XCTAssertEqual(log.textView.frame.minX-log.iconFrames[0].maxX,7)
        let editor = log.textView
        window.makeFirstResponder(editor)
        let selection = NSRange(location:4,length:long.count)
        editor.setSelectedRange(selection)
        let copied = (log.stringValue as NSString).substring(with:selection)
        let pasteboard = NSPasteboard.withUniqueName(); defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(editor.writeSelection(to:pasteboard,types:editor.writablePasteboardTypes),
                      "selection=\(editor.selectedRange()), types=\(editor.writablePasteboardTypes)")
        XCTAssertEqual(pasteboard.string(forType:.string),copied)
        let oldHeight = log.frame.height
        window.setContentSize(NSSize(width:360,height:220))
        page.needsLayout = true; page.layoutSubtreeIfNeeded(); log.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(log.frame.height,oldHeight)
        XCTAssertEqual(editor.selectedRange(),selection)
        XCTAssertTrue(log.textView === editor)
        page.append("next event",error:false); page.layoutSubtreeIfNeeded(); log.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.selectedRange(),selection)
        XCTAssertEqual(log.stringValue,long+"\nauthentication rejected\nnext event")
        XCTAssertEqual(log.iconFrames.count,3)
        XCTAssertGreaterThan(page.content.bounds.height,page.contentSize.height)
        log.clear(); log.layoutSubtreeIfNeeded()
        XCTAssertEqual(log.stringValue,""); XCTAssertTrue(log.iconFrames.isEmpty)
        XCTAssertEqual(editor.selectedRange(),NSRange(location:0,length:0))
    }
}

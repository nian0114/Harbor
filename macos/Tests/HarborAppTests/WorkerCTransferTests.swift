import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class WorkerCTransferTests: XCTestCase {
    func testTransferActionsStayDarkWhenAppSkinChanges() {
        let mode = Theme.mode, theme = Theme.appThemeID
        defer { Theme.mode = mode; Theme.appThemeID = theme; Theme.reapply() }
        let host = NSView(frame:NSRect(x:0,y:0,width:480,height:300))
        let insert = TBtn(L("插入远端路径"),sm:true)
        let pill = DropTransferPill(in:host,extraAction:insert)
        let palette = TermTheme.for("harbor")
        for skin in AppTheme.all {
            Theme.appThemeID = skin.id; Theme.mode = skin.isDark ? .dark : .light; Theme.reapply()
            for action in [pill.button,insert] {
                XCTAssertEqual(action.layer?.backgroundColor,palette.line.color.cgColor,skin.id)
                XCTAssertEqual(action.displayedColors.last,palette.title.color,skin.id)
            }
        }
    }
    func testPillTracksContentWidthAndKeepsActionsReachable() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:400),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let host = window.contentView!
        let insert = TBtn(L("插入远端路径"),sm:true)
        let pill = DropTransferPill(in:host,extraAction:insert)
        pill.label.stringValue = String(repeating:"long remote directory / ",count:10)
        XCTAssertEqual(pill.layer?.cornerRadius,11)
        for width:CGFloat in [900,300,560] {
            window.setContentSize(NSSize(width:width,height:400)); host.layoutSubtreeIfNeeded()
            XCTAssertEqual(pill.frame.width,min(350,width-28),accuracy:0.5)
            XCTAssertEqual(pill.frame.maxX,width-14,accuracy:0.5)
            XCTAssertEqual(pill.frame.minY,14,accuracy:0.5)
            XCTAssertLessThanOrEqual(pill.label.frame.maxX,insert.frame.minX)
            XCTAssertLessThanOrEqual(insert.frame.maxX,pill.button.frame.minX)
            XCTAssertGreaterThan(pill.button.frame.width,20)
        }
    }
    func testClipboardReceiptAndThemeProgressInNarrowPane() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:300,height:400),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; defer { window.close() }
        let host = window.contentView!
        var opts = hb_rd_opts(); opts.proto = HB_RD_RDP; opts.port = 1; opts.noninteractive = true
        let session = "127.0.0.1".withCString { opts.host = $0; return RdSession(opts:&opts) }
        session.stopSource()
        var cancelled = [UInt64]()
        let transfer = RdpClipboardFiles(surface:{ host },submit:{ _,_ in 1 },cancel:{ id,_ in cancelled.append(id) })
        defer { transfer.invalidate(); session.close(); session.free_() }
        XCTAssertTrue(transfer.drop([URL(fileURLWithPath:"/tmp/file")],session:session))
        let pill = try XCTUnwrap(host.subviews.compactMap { $0 as? DropTransferPill }.first)
        let bar = try XCTUnwrap(pill.subviews.compactMap { $0 as? TransferProgressView }.first)
        var event = hb_rd_event(); event.type = HB_RD_EV_FILE_CLIPBOARD; event.id = 1; event.total = 100
        event.code = Int32(HB_RD_FILE_OFFERED.rawValue); transfer.receive(event,from:session)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(pill.label.stringValue.contains("Ctrl+V")); XCTAssertGreaterThan(pill.label.frame.height,20)
        let initial = pill.layer?.borderColor
        event.code = Int32(HB_RD_FILE_PROGRESS.rawValue); event.done = 60; transfer.receive(event,from:session)
        XCTAssertEqual(bar.fraction,0.6); XCTAssertTrue(bar.gradientVisible)
        event.code = Int32(HB_RD_FILE_SENT.rawValue); event.done = 100; transfer.receive(event,from:session)
        XCTAssertEqual(pill.button.titleText,L("关闭"))
        XCTAssertEqual(bar.fraction,1); XCTAssertFalse(bar.gradientVisible); XCTAssertNotEqual(pill.layer?.borderColor,initial)
        XCTAssertEqual(pill.label.stringValue,L("文件内容已发送，落盘结果请在远端确认"))
        pill.button.onTap?(); XCTAssertNil(pill.superview); XCTAssertTrue(cancelled.isEmpty)
    }
}

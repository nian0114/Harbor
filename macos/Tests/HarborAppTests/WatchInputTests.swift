import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class WatchInputTests:XCTestCase {
    private let approval = "Would you like to run the following command?\n$ make\n› 1. Yes, proceed (y)\nPress enter to confirm or esc to cancel\n"
    private let question = "Question 1/1 (1 unanswered)\nWhich path should I use?\n› 1. Recommended\nenter to submit answer • tab to add notes • esc to interrupt\n"
    override func setUpWithError() throws {
        guard let data = ProcessInfo.processInfo.environment["HARBOR_DATA_DIR"],
              URL(fileURLWithPath:data).resolvingSymlinksInPath().path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path+"/") else {
            throw XCTSkip("Use the isolated application-host controller runner")
        }
        _ = NSApplication.shared
    }
    private func withHit(_ sample:String,_ body:(hb_watch_hit)throws->Void) throws {
        var cfg = hb_watch_cfg();hb_watch_cfg_defaults(&cfg)
        let watch = try XCTUnwrap(hb_watch_new(&cfg));defer { hb_watch_free(watch) }
        hb_watch_input(watch,0);hb_watch_feed(watch,sample,sample.utf8.count,100)
        var hit = hb_watch_hit();defer { hb_watch_hit_clear(&hit) }
        XCTAssertTrue(hb_watch_poll(watch,500,&hit,nil));XCTAssertEqual(hit.signal,HB_WATCH_SIG_INPUT)
        try body(hit)
    }
    func testActualApprovalAndQuestionHitsArePendingAndNeverTaskResults() throws {
        for (sample,reason) in [(approval,L("Codex 正在等待你确认或授权操作")),(question,L("Codex 正在等待你回答问题"))] {
            try withHit(sample) { hit in
                XCTAssertFalse(hit.ok);XCTAssertEqual(hit.exit_code,-1)
                let notice = WatchNotice(hit:hit,host:"fixture",hostOnly:false)
                XCTAssertEqual(notice.kind,"pending");XCTAssertEqual(notice.badge,"pending");XCTAssertFalse(notice.priorityHigh)
                XCTAssertEqual(notice.title,L("等待人工处理")+" · fixture")
                XCTAssertTrue(notice.body.contains(reason));XCTAssertFalse(notice.body.contains("exit"))
                XCTAssertFalse(notice.title.contains(L("会话任务完成")));XCTAssertFalse(notice.title.contains(L("任务失败")))
                let privateNotice = WatchNotice(hit:hit,host:"fixture",hostOnly:true)
                XCTAssertFalse(privateNotice.body.contains("Codex"));XCTAssertFalse(privateNotice.body.contains("Question"))
                XCTAssertTrue(privateNotice.body.contains(L("正在等待人工处理")))
            }
        }
    }
    func testRequestsRouteToCenterAndAmberBadgeWhileSystemDeliveryRespectsFocusPolicy() throws {
        let oldFocus = WatchSettings.bool_("watch_focus_dnd",true),oldQuiet = WatchSettings.str("watch_dnd") ?? ""
        let oldSound = WatchSettings.bool_("watch_sound",false),oldBody = WatchSettings.str("notify_body") ?? "full"
        defer {
            WatchSettings.save("watch_focus_dnd",bool:oldFocus);WatchSettings.save("watch_dnd",str:oldQuiet)
            WatchSettings.save("watch_sound",bool:oldSound);WatchSettings.save("notify_body",str:oldBody)
            WatchRoute.devForceFocused = nil
        }
        WatchSettings.save("watch_focus_dnd",bool:true);WatchSettings.save("watch_dnd",str:"")
        WatchSettings.save("watch_sound",bool:false);WatchSettings.save("notify_body",str:"full")
        let recorder = RecordingSystemNotifier(),center = NotifyCenter(system:recorder),leaf = TermTab(title:"fixture",view:NSView())
        for focused in [true,false] {
            try withHit(question) { hit in
                WatchRoute.devForceFocused = focused;WatchRoute.route(leaf:leaf,hit:hit,center:center)
                XCTAssertEqual(leaf.watchBadge,"pending");XCTAssertEqual(center.items.first?.kind,"pending")
                XCTAssertEqual(center.items.first?.targetID,leaf.id)
                XCTAssertEqual(recorder.calls.count,focused ? 0 : 1)
            }
        }
        XCTAssertEqual(center.items.count,2);XCTAssertTrue(recorder.calls.first?.hasPrefix("norm|") == true)
    }
    func testNewDefaultAndExplicitSignalSelectionPreserveTheLocalMonitorPolicy() throws {
        XCTAssertNotEqual(WatchCtl.defaultSignals & WatchCtl.SIG_INPUT,0)
        let cfg = try XCTUnwrap(WatchCtl.buildCfg(hostId:nil,signals:WatchCtl.SIG_INPUT));defer { WatchCtl.freeCfg(cfg) }
        XCTAssertEqual(cfg.pointee.signals,HB_WATCH_SIG_INPUT.rawValue)
        var hit = hb_watch_hit();defer { hb_watch_hit_clear(&hit) }
        XCTAssertTrue(hb_watch_test_text(cfg,question,&hit));XCTAssertEqual(hit.signal,HB_WATCH_SIG_INPUT)
        XCTAssertEqual(WatchCtl.signalDescription(on:true,signals:WatchCtl.SIG_INPUT),L("等待人工处理"))
    }
    func testRuleTesterPresentsInputRequestsAsAmberRatherThanFailure() throws {
        let window = NSWindow(contentRect:NSRect(x:0,y:0,width:900,height:700),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        let leaf = TermTab(title:"fixture",view:NSView(frame:window.contentView!.bounds));window.contentView = leaf.view
        WatchTester.present(leaf:leaf,signals:WatchCtl.SIG_INPUT)
        let modal = try XCTUnwrap(window.attachedSheet?.contentView as? HModal)
        defer { modal.dismiss(false);window.close() }
        func all(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(all) }
        let views = all(modal),editor = try XCTUnwrap(views.compactMap { $0 as? NSTextView }.first { $0.accessibilityIdentifier() == "watch-rule-test-text" })
        let run = try XCTUnwrap(views.compactMap { $0 as? HBtn }.first { $0.accessibilityIdentifier() == "watch-rule-test-run" })
        editor.string = question;run.performClick(nil)
        let result = try XCTUnwrap(views.compactMap { $0 as? NSTextField }.first { $0.accessibilityIdentifier() == "watch-rule-test-result" })
        XCTAssertFalse(result.isHidden);XCTAssertEqual(result.hbText,"amber")
        XCTAssertTrue(result.stringValue.contains(L("等待人工处理")));XCTAssertFalse(result.stringValue.contains("(err)"))
    }
}

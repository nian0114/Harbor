import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class WatchNoticeTests: XCTestCase {
    private func hit(_ signal: hb_watch_sig, ok: Bool = true, code: Int32 = -1,
                     command: String? = nil, rule: String? = nil) -> hb_watch_hit {
        var h = hb_watch_hit(); h.signal = signal; h.ok = ok; h.exit_code = code
        h.command = command.flatMap { strdup($0) }; h.rule = rule.flatMap { strdup($0) }
        h.duration_ms = 5300; return h
    }
    func testCommandSignalSuccessExitAndDurationAreAllRetained() {
        var h = hit(HB_WATCH_SIG_OSC133, code: 0, command: "make release", rule: "OSC 133")
        defer { hb_watch_hit_clear(&h) }
        let notice = WatchNotice(hit: h, host: "fixture", hostOnly: false)
        for part in ["make release", "OSC 133", "exit 0", "5.3s"] { XCTAssertTrue(notice.body.contains(part), notice.body) }
        XCTAssertEqual(notice.kind, "ok"); XCTAssertEqual(notice.badge, "ok"); XCTAssertFalse(notice.priorityHigh)
    }
    func testFailureKeepsRuleAndCodeWithoutInventingACommand() {
        var h = hit(HB_WATCH_SIG_RULES, ok: false, code: 7, rule: "custom-build")
        defer { hb_watch_hit_clear(&h) }
        let notice = WatchNotice(hit: h, host: "fixture", hostOnly: false)
        XCTAssertTrue(notice.body.contains("custom-build")); XCTAssertTrue(notice.body.contains("exit 7"))
        XCTAssertEqual(notice.kind, "err"); XCTAssertTrue(notice.priorityHigh)
        XCTAssertFalse(notice.body.contains("ai-task"))
    }
    func testIdleAndUnknownEOFDoNotPromiseSuccess() {
        for signal in [HB_WATCH_SIG_IDLE, HB_WATCH_SIG_EOF] {
            var h = hit(signal); defer { hb_watch_hit_clear(&h) }; h.duration_ms = -1
            let notice = WatchNotice(hit: h, host: "fixture", hostOnly: false)
            XCTAssertEqual(notice.badge, "pending"); XCTAssertFalse(notice.priorityHigh)
            XCTAssertNotEqual(notice.kind, "ok"); XCTAssertFalse(notice.body.contains(L(" — 可以进行下一步了")))
            XCTAssertFalse(notice.body.contains("exit")); XCTAssertFalse(notice.body.contains("5.3s"))
        }
    }
    func testHostOnlyRedactsCommandRuleTitleAndOutputForEverySignal() {
        for signal in [HB_WATCH_SIG_EOF, HB_WATCH_SIG_OSC133, HB_WATCH_SIG_RULES, HB_WATCH_SIG_IDLE, HB_WATCH_SIG_TERMNOTIFY, HB_WATCH_SIG_INPUT] {
            var h = hit(signal, code: 1, command: "PRIVATE_COMMAND", rule: "PRIVATE_RULE")
            h.title = strdup("PRIVATE_TITLE"); h.line = strdup("PRIVATE_OUTPUT")
            defer { hb_watch_hit_clear(&h) }
            let notice = WatchNotice(hit: h, host: "fixture", hostOnly: true)
            XCTAssertFalse((notice.title + notice.body).contains("PRIVATE_")); XCTAssertTrue(notice.title.contains("fixture"))
        }
    }
    func testAllFiveSignalsComeFromTheActualCoreEngine() throws {
        for signal in [HB_WATCH_SIG_EOF, HB_WATCH_SIG_OSC133, HB_WATCH_SIG_RULES, HB_WATCH_SIG_IDLE, HB_WATCH_SIG_TERMNOTIFY] {
            var cfg = hb_watch_cfg(); hb_watch_cfg_defaults(&cfg); cfg.signals = signal.rawValue
            cfg.min_duration_ms = 0; cfg.confirm_quiet_ms = 50; cfg.idle_active_ms = 100; cfg.idle_quiet_ms = 50
            let w = try XCTUnwrap(hb_watch_new(&cfg)); defer { hb_watch_free(w) }
            hb_watch_input(w, 0)
            switch signal {
            case HB_WATCH_SIG_EOF: hb_watch_eof(w, 3, 100)
            case HB_WATCH_SIG_OSC133:
                hb_watch_osc133(w, 66, 0, 0)
                let cmd = "make release"; hb_watch_feed(w, cmd, cmd.utf8.count, 0)
                hb_watch_osc133(w, 67, 0, 0); hb_watch_osc133(w, 68, 0, 100)
            case HB_WATCH_SIG_RULES:
                let output = "=== 12 passed in 0.3s ===\n"; hb_watch_feed(w, output, output.utf8.count, 100)
            case HB_WATCH_SIG_IDLE:
                hb_watch_feed(w, "working\n", 8, 10); hb_watch_feed(w, "still working\n$ ", 16, 120)
            default: hb_watch_notify(w, "fixture notice", "actual engine output", 100)
            }
            var h = hb_watch_hit(); XCTAssertTrue(hb_watch_poll(w, 200, &h, nil), "signal \(signal.rawValue)")
            defer { hb_watch_hit_clear(&h) }
            XCTAssertEqual(h.signal, signal)
            let notice = WatchNotice(hit: h, host: "fixture", hostOnly: false)
            XCTAssertFalse(notice.body.isEmpty)
            if signal == HB_WATCH_SIG_OSC133 { XCTAssertTrue(notice.body.contains("make release")); XCTAssertTrue(notice.body.contains("OSC 133")) }
            if signal == HB_WATCH_SIG_IDLE { XCTAssertEqual(notice.kind, "pending") }
        }
    }
    func testCodexTUICompletionRoutesToCenterBadgeAndBackgroundNotifier() throws {
        _ = NSApplication.shared
        let oldFocus = WatchSettings.bool_("watch_focus_dnd", true)
        let oldQuiet = WatchSettings.str("watch_dnd") ?? ""
        let oldSound = WatchSettings.bool_("watch_sound", false)
        defer {
            WatchSettings.save("watch_focus_dnd", bool:oldFocus)
            WatchSettings.save("watch_dnd", str:oldQuiet)
            WatchSettings.save("watch_sound", bool:oldSound)
            WatchRoute.devForceFocused = nil
        }
        WatchSettings.save("watch_focus_dnd", bool:true)
        WatchSettings.save("watch_dnd", str:"")
        WatchSettings.save("watch_sound", bool:false)
        let recorder = RecordingSystemNotifier(), center = NotifyCenter(system:recorder)
        let leaf = TermTab(title:"SSH fixture",view:NSView())
        for focused in [true,false] {
            var cfg = hb_watch_cfg(); hb_watch_cfg_defaults(&cfg)
            let watch = try XCTUnwrap(hb_watch_new(&cfg)); defer { hb_watch_free(watch) }
            hb_watch_input(watch,0)
            let output = "\u{1b}[?1049h\u{1b}[4;1H─ Worked for 2m 12s ──────────" +
                "\u{1b}[5;1HFirst paragraph\u{1b}[6;1HSecond paragraph\u{1b}[7;1HThird paragraph" +
                "\u{1b}[8;1HFourth paragraph\u{1b}[9;1HFifth paragraph\u{1b}[20;1H› "
            hb_watch_feed(watch,output,output.utf8.count,6000)
            var h = hb_watch_hit(); defer { hb_watch_hit_clear(&h) }
            XCTAssertTrue(hb_watch_poll(watch,8000,&h,nil))
            XCTAssertEqual(h.rule.map { String(cString:$0) },"Codex")
            WatchRoute.devForceFocused = focused
            WatchRoute.route(leaf:leaf,hit:h,center:center)
            XCTAssertEqual(leaf.watchBadge,"ok")
            XCTAssertEqual(recorder.calls.count,focused ? 0 : 1)
        }
        XCTAssertEqual(center.items.count,2)
        XCTAssertEqual(center.items.first?.targetID,leaf.id)
    }
    func testFocusedDNDQuietHoursAndHostPrivacyUseTheSameRealNotice() throws {
        _ = NSApplication.shared
        let oldBody = WatchSettings.str("notify_body") ?? "full"
        let oldFocus = WatchSettings.bool_("watch_focus_dnd", true)
        let oldQuiet = WatchSettings.str("watch_dnd") ?? ""
        let oldSound = WatchSettings.bool_("watch_sound", false)
        defer {
            WatchSettings.save("notify_body", str: oldBody); WatchSettings.save("watch_focus_dnd", bool: oldFocus)
            WatchSettings.save("watch_dnd", str: oldQuiet); WatchSettings.save("watch_sound", bool: oldSound)
            WatchRoute.devForceFocused = nil
        }
        WatchSettings.save("watch_sound", bool: false); WatchSettings.save("watch_dnd", str: "")
        WatchSettings.save("watch_focus_dnd", bool: true); WatchSettings.save("notify_body", str: "full")
        let recorder = RecordingSystemNotifier(); let center = NotifyCenter(system: recorder)
        let leaf = TermTab(title: "fixture", view: NSView())
        var h = hit(HB_WATCH_SIG_OSC133, code: 0, command: "PRIVATE_COMMAND", rule: "OSC 133")
        defer { hb_watch_hit_clear(&h) }
        WatchRoute.devForceFocused = true; WatchRoute.route(leaf: leaf, hit: h, center: center)
        XCTAssertEqual(center.items.count, 1); XCTAssertTrue(recorder.calls.isEmpty)
        WatchRoute.devForceFocused = false; WatchRoute.route(leaf: leaf, hit: h, center: center)
        XCTAssertEqual(recorder.calls.count, 1); XCTAssertTrue(recorder.calls[0].contains("PRIVATE_COMMAND"))
        WatchSettings.save("watch_dnd", str: "00:00-23:59")
        // Pick a cross-midnight window that always includes the current minute.
        let hour = Calendar.current.component(.hour, from: Date())
        WatchSettings.save("watch_dnd", str: String(format: "%02d:00-%02d:00", (hour+23)%24, (hour+1)%24))
        WatchRoute.route(leaf: leaf, hit: h, center: center)
        XCTAssertEqual(recorder.calls.count, 1); XCTAssertEqual(center.items.count, 3)
        WatchSettings.save("watch_dnd", str: ""); WatchSettings.save("notify_body", str: "host")
        WatchRoute.route(leaf: leaf, hit: h, center: center)
        XCTAssertEqual(recorder.calls.count, 2); XCTAssertFalse(recorder.calls.last!.contains("PRIVATE_COMMAND"))
        XCTAssertFalse(center.items.first!.body.contains("OSC 133"))
    }
    func testRoutedNoticesUseStableHostIdentityAndLocalLabel() throws {
        _ = NSApplication.shared
        let oldBody = WatchSettings.str("notify_body") ?? "full"
        let oldFocus = WatchSettings.bool_("watch_focus_dnd", true)
        let oldQuiet = WatchSettings.str("watch_dnd") ?? ""
        let oldSound = WatchSettings.bool_("watch_sound", false)
        defer {
            WatchSettings.save("notify_body", str: oldBody); WatchSettings.save("watch_focus_dnd", bool: oldFocus)
            WatchSettings.save("watch_dnd", str: oldQuiet); WatchSettings.save("watch_sound", bool: oldSound)
            WatchRoute.devForceFocused = nil
        }
        WatchSettings.save("watch_sound", bool: false); WatchSettings.save("watch_dnd", str: "")
        WatchSettings.save("watch_focus_dnd", bool: false); WatchSettings.save("notify_body", str: "full")
        let recorder = RecordingSystemNotifier(); let center = NotifyCenter(system: recorder)
        var h = hit(HB_WATCH_SIG_RULES, rule: "fixture")
        defer { hb_watch_hit_clear(&h) }
        WatchRoute.devForceFocused = false
        let ssh = SSHTab(hostId: nil, quickTarget: nil, window: nil, title: "Display host")
        defer { ssh.kill() }
        ssh.title = "vim /secret/path"
        WatchRoute.route(leaf: ssh, hit: h, center: center)
        XCTAssertTrue(center.items.first?.title.contains("Display host") == true, center.items.first?.title ?? "")
        XCTAssertFalse(center.items.first?.title.contains("vim /secret/path") == true)
        XCTAssertTrue(recorder.calls.last?.contains("Display host") == true)
        XCTAssertFalse(recorder.calls.last?.contains("vim /secret/path") == true)
        let local = TermTab(title: "osc shell title", view: NSView())
        WatchRoute.route(leaf: local, hit: h, center: center)
        XCTAssertTrue(center.items.first?.title.contains(L("本地")) == true, center.items.first?.title ?? "")
        XCTAssertFalse(center.items.first?.title.contains("osc shell title") == true)
    }
}

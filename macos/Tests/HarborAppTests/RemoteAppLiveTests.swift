import AppKit
import CHarbor
import HarborKit
import XCTest
@testable import Harbor

final class RemoteAppLiveTests: XCTestCase {
    func testPublishedWindowsPresent() throws {
        let env = ProcessInfo.processInfo.environment
        guard env["HARBOR_RAIL_LIVE"] == "1" else { throw XCTSkip("Requires the live Windows Helper fixture") }
        let host = try XCTUnwrap(env["HARBOR_RDP_TEST_HOST"])
        let user = try XCTUnwrap(env["HARBOR_RDP_TEST_USER"])
        let pin = try XCTUnwrap(env["HARBOR_RDP_TEST_PIN"])
        guard pin.hasPrefix("SHA256:") else { return XCTFail("Missing pinned certificate") }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.screens.max { $0.maximumFramesPerSecond < $1.maximumFramesPerSecond })
        let aliases = ["||Harbor.Paint","||Harbor.Calculator","||Harbor.Notepad"]
        let session = try host.withCString { address in try user.withCString { account in try pin.withCString { fingerprint in
            try aliases[0].withCString { program in
                var opts = hb_rd_opts()
                opts.proto = HB_RD_RDP; opts.host = address; opts.user = account; opts.port = 3389
                opts.cert_fp = fingerprint; opts.noninteractive = true; opts.connect_timeout_s = 12
                opts.width = 1600; opts.height = 1000; opts.color_depth = 32; opts.quality = HB_RD_Q_HIGH
                opts.clipboard = HB_RD_CLIP_NONE; opts.remote_app_local_move = true; opts.remote_app = program
                let secret = try XCTUnwrap(getpass("Test password: "))
                defer { memset(secret,0,strlen(secret)) }
                opts.password = UnsafePointer(secret)
                return RdSession(opts:&opts)
            }
        } } }
        defer { session.onEvent = nil; session.stopSource(); session.close(); session.free_() }
        let windows = try XCTUnwrap(RemoteAppWindows(session:session,
            origin:CGPoint(x:screen.visibleFrame.minX,y:screen.visibleFrame.maxY),pixelsPerPoint:2))
        defer { windows.invalidate() }
        var accepted = Set<UInt64>(), failures = 0
        session.onEvent = { event in
            windows.receive(event)
            if event.type == HB_RD_EV_ERROR { failures += 1 }
            if event.type == HB_RD_EV_RAIL {
                if event.code == Int32(HB_RD_RAIL_APP_STARTED.rawValue) { accepted.insert(event.id) }
                if event.code == Int32(HB_RD_RAIL_EXEC_FAILED.rawValue) { failures += 1 }
            }
        }
        windows.onControl = { session.remoteWindow($0,generation:$1,control:$2) }
        func waitFor(_ seconds: Double, _ condition: () -> Bool) -> Bool {
            let end = ProcessInfo.processInfo.systemUptime + seconds
            while !condition() && failures == 0 && !session.exited && ProcessInfo.processInfo.systemUptime < end {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.03))
            }
            return condition() && failures == 0 && !session.exited
        }
        var request: UInt64 = 0
        for (index,alias) in aliases.enumerated() {
            if index > 0 {
                request = session.launchRemoteApp(try XCTUnwrap(RemoteAppLaunchRequest(program:alias)))
                XCTAssertNotEqual(request,0)
            }
            guard waitFor(20,{ accepted.contains(request) && session.canLaunchRemoteApp }) else {
                return XCTFail("Launch failed for \(alias)")
            }
        }
        func presented() -> [RemoteAppWindows.Entry] {
            windows.entries.values.filter { $0.window.isVisible && $0.canvas.surface != nil &&
                $0.canvas.presentedFrames > 0 && $0.window.screen === screen && $0.state.permitsActivation }
        }
        let titles = [["Paint","\u{753b}\u{56fe}"],["Calculator","\u{8ba1}\u{7b97}\u{5668}"],["Notepad","\u{8bb0}\u{4e8b}\u{672c}"]]
        func match(_ names: [String]) -> RemoteAppWindows.Entry? {
            presented().first { entry in names.contains { entry.state.title.localizedCaseInsensitiveContains($0) } }
        }
        let ok = waitFor(10,{ titles.allSatisfy { match($0) != nil } })
        print("RAIL receipts=\(accepted.count) visible=\(windows.relations.visible.count) presented=\(presented().count) screenHz=\(screen.maximumFramesPerSecond)")
        guard ok else { return XCTFail("Missing application indices \(titles.indices.filter { match(titles[$0]) == nil })") }
        let target = try XCTUnwrap(match(titles[0]))
        let id = target.state.id
        XCTAssertTrue(windows.requestMode(id,generation:target.generation,control:.minimize))
        guard waitFor(5,{ windows.entries[id].map { [2,6,7,11].contains($0.state.show) } == true }) else {
            return XCTFail("Missing minimize acknowledgement")
        }
        let count = target.canvas.presentedFrames
        XCTAssertTrue(windows.requestMode(id,generation:target.generation,control:.restore))
        guard waitFor(5,{ target.window.isVisible && target.canvas.presentedFrames > count }) else {
            return XCTFail("Missing restored window presentation")
        }
        let duration = min(3600,max(0,Int(env["HARBOR_RAIL_HOLD_SECONDS"] ?? "") ?? 0))
        let start = ProcessInfo.processInfo.systemUptime
        for second in 0..<duration {
            guard waitFor(2,{ ProcessInfo.processInfo.systemUptime-start >= Double(second+1) }),
                  titles.allSatisfy({ match($0) != nil }) else {
                return XCTFail("Connection or application lost at second \(second+1)")
            }
        }
        print("RAIL restore confirmed, observation seconds=\(duration)")
    }
}

import AppKit
import CHarbor
import HarborKit
import HarborFrameTestSupport
import XCTest
@testable import Harbor

/// Real libssh2 sessions -> SSH exec -> embedded helpers -> pinned TLS -> destination.
final class SftpDirectIntegrationTests: XCTestCase {
    func testDirectoryRetryRequiresOriginalHostAndReusesOriginalPath() throws {
        var status: Int32 = 0
        guard let fixture = hb_test_sshd_start(&status) else {
            if status == 77 { throw XCTSkip("Isolated sshd unavailable") }
            return XCTFail("Could not start isolated sshd: \(status)")
        }
        defer { hb_test_sshd_stop(fixture) }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let source = root.appendingPathComponent("input")
        let output = root.appendingPathComponent("output")
        let destination = output.appendingPathComponent("input")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let browser = SftpView(notifications: NotifyCenter(system: NoopSystemNotifier()))
        let pane = browser.panes[1]
        var sessions: [Session] = []
        defer {
            browser.teardown(recordResults: false)
            sessions.forEach { $0.free_() }
        }
        func settle(_ ready: () -> Bool) {
            let deadline = Date(timeIntervalSinceNow: 8)
            while !ready() && Date() < deadline { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
            XCTAssertTrue(ready())
        }
        func connect(_ host: String) throws {
            var options = hb_ssh_opts()
            hb_test_sshd_options(fixture, &options)
            let session = Session(sshOpts: &options, rows: 24, cols: 80, scrollback: 0)
            sessions.append(session)
            let connected = expectation(description: host)
            session.onEvent = { event in
                if event.type == HB_SESS_EV_CONNECTED { connected.fulfill() }
                if event.type == HB_SESS_EV_HOSTKEY { hb_session_hostkey_reply(session.sess, false) }
            }
            session.drain()
            wait(for: [connected], timeout: 12)
            pane.pick(host)
            let controller = try XCTUnwrap(pane.ctl)
            pane.connSession(controller, session)
            pane.connConnected(controller)
            settle { pane.state == .browse && pane.cwd != nil }
        }
        try connect("fixture-original")
        pane.browseTo(output.path, nav: true)
        settle { pane.cwd == output.path }
        // A missing source produces a deterministic ordinary queue failure.
        let entry = FsEntry(name: "input", path: source.path, size: 0, mtime: 0, mode: 0o40700, isDir: true, isLink: false)
        browser.xferEnqueue(sp: nil, items: [entry], dp: pane)
        settle { browser.xers.first?.state == .fail }
        let failed = try XCTUnwrap(browser.xers.first)
        pane.connDisconnected(try XCTUnwrap(pane.ctl))
        browser.devXfer(failed.id)
        XCTAssertTrue(browser.xers.first === failed)
        try connect("fixture-other")
        browser.devXfer(failed.id)
        XCTAssertTrue(browser.xers.first === failed)
        XCTAssertEqual(browser.xers.count, 1)

        try fm.createDirectory(at: source, withIntermediateDirectories: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        let payload = Data("retry".utf8)
        try payload.write(to: source.appendingPathComponent("file"))
        try connect("fixture-original")
        XCTAssertNotEqual(pane.cwd, output.path)
        browser.devXfer(failed.id)
        settle { browser.xers.first !== failed && browser.xers.first?.state != .run }
        let retry = try XCTUnwrap(browser.xers.first)
        XCTAssertEqual(retry.dstDir, output.path)
        XCTAssertEqual(retry.state, .done, retry.err ?? "")
        XCTAssertEqual(browser.xers.count, 1)
        XCTAssertNotEqual(browser.xers.first?.id, failed.id)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: destination.path), ["file"])
        XCTAssertEqual(try Data(contentsOf: destination.appendingPathComponent("file")), payload)
    }

    func testRemoteToRemoteDirectoryUsesBothAuthenticatedControlsWithoutLocalRelay() throws {
        var status:Int32=0
        guard let fixture=hb_test_sshd_start(&status) else {
            if status == 77 { throw XCTSkip("Isolated sshd unavailable") }
            return XCTFail("Could not start isolated sshd: \(status)")
        }
        defer { hb_test_sshd_stop(fixture) }
        var options=hb_ssh_opts();hb_test_sshd_options(fixture,&options)
        let source=Session(sshOpts:&options,rows:24,cols:80,scrollback:0)
        let target=Session(sshOpts:&options,rows:24,cols:80,scrollback:0)
        defer { source.free_();target.free_() }
        let connected=expectation(description:"Both SFTP sessions authenticated");connected.expectedFulfillmentCount=2
        var failures:[String]=[]
        for session in [source,target] {
            session.onEvent={ event in
                if event.type == HB_SESS_EV_CONNECTED { connected.fulfill() }
                if event.type == HB_SESS_EV_HOSTKEY { hb_session_hostkey_reply(session.sess,false) }
                if event.type == HB_SESS_EV_EXIT { failures.append(event.text.str) }
            }
            session.drain()
        }
        wait(for:[connected],timeout:12);XCTAssertTrue(failures.isEmpty,"\(failures)")
        guard source.alive,target.alive else { return XCTFail("Fixture authentication failed") }
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let input=root.appendingPathComponent("input"),output=root.appendingPathComponent("output")
        try FileManager.default.createDirectory(at:input,withIntermediateDirectories:true)
        let payload=Data((0..<1_048_576).map { UInt8(truncatingIfNeeded:$0*17) })
        try payload.write(to:input.appendingPathComponent("中文\nfile"))
        try Data().write(to:input.appendingPathComponent("zero"))
        let completed=expectation(description:"Pinned TLS direct transfer completed")
        var outcome:SftpDirectTransfer.Outcome?,controlBytes=0,requests=0
        // Wrap submit to count control traffic; production API and event routing remain real.
        let realJob=SftpDirectTransfer(source:.init(session:source,host:""),target:.init(session:target,host:""),sourcePath:input.path,destination:output.path,policy:0,
            submit:{ session,command,line in
                requests += 1;controlBytes += command.utf8.count+line.utf8.count
                return hb_sftp_control(session.sess,command,line,30_000)
            })
        realJob.onCompletion={ outcome=$0;completed.fulfill() }
        realJob.start();wait(for:[completed],timeout:30)
        guard case .success(let receipt)?=outcome else { realJob.cancel();return XCTFail("Expected actual direct TLS success") }
        XCTAssertEqual(requests,2);XCTAssertLessThan(controlBytes,100_000)
        XCTAssertEqual(receipt.bytes,UInt64(payload.count));XCTAssertEqual(receipt.files,2)
        XCTAssertEqual(try Data(contentsOf:output.appendingPathComponent("中文\nfile")),payload)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:root.path).sorted(),["input","output"])
        XCTAssertTrue(source.alive);XCTAssertTrue(target.alive)

        // Exercise the real browser enqueue/row/claim/refresh path on the same
        // authenticated sessions. Only host selection is a test placeholder.
        let browser=SftpView(notifications:NotifyCenter(system:NoopSystemNotifier()))
        let window=NSWindow(contentRect:NSRect(x:0,y:0,width:1400,height:800),styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=browser
        defer { browser.teardown(recordResults:false);window.close() }
        for (index,session) in [source,target].enumerated() {
            let pane=browser.panes[index]
            pane.pick("fixture-direct-\(index)")
            let controller=try XCTUnwrap(pane.ctl)
            pane.connSession(controller,session)
            pane.connConnected(controller)
        }
        func settle(_ condition:()->Bool) {
            let deadline=Date(timeIntervalSinceNow:8)
            repeat {
                RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01))
                browser.layoutSubtreeIfNeeded()
            } while !condition() && Date()<deadline
            XCTAssertTrue(condition(),"Timed out waiting for integration state")
        }
        settle { browser.panes.allSatisfy { $0.state == .browse } }
        XCTAssertTrue(browser.panes.allSatisfy { $0.state == .browse })
        browser.panes[0].browseTo(input.path,nav:true)
        browser.panes[1].browseTo(output.path,nav:true)
        // Native SFTP listings intentionally exclude control characters in names;
        // the direct directory receipt above separately verifies that filename.
        settle { browser.panes[0].shown.contains { $0.name == "zero" } && browser.panes[1].cwd == output.path }
        // Add a fresh name so ordinary conflict prompting is unnecessary.
        let fresh=input.appendingPathComponent("fresh")
        try payload.write(to:fresh)
        let entry=FsEntry(name:"fresh",path:fresh.path,size:UInt64(payload.count),mtime:0,mode:0o100600,isDir:false,isLink:false)
        browser.xferEnqueue(sp:browser.panes[0],items:[entry],dp:browser.panes[1])
        settle { !browser.xers.isEmpty }
        let row=try XCTUnwrap(browser.xers.last);row.notifyResult=false;row.recordResult=false
        XCTAssertEqual(row.kind,.direct)
        settle { row.state != .run }
        XCTAssertEqual(row.state,.done,row.err ?? "")
        XCTAssertNil(row.tmpDir);XCTAssertNil(row.tmpPath)
        XCTAssertEqual(row.acc,UInt64(payload.count))
        XCTAssertEqual(row.routeStatus,L("直传"))
        XCTAssertTrue(row.directionLabel?.stringValue.contains(L("直传")) == true)
        XCTAssertEqual(try Data(contentsOf:output.appendingPathComponent("fresh")),payload)
        XCTAssertNil(row.claimOwner,"Cleanup must release the accepted destination claim")

        // Reset while the second job owns remote controls. The registry must
        // drain independently of pane callbacks and must not restore the row.
        let large=input.appendingPathComponent("cancelled")
        FileManager.default.createFile(atPath:large.path,contents:nil)
        let handle=try FileHandle(forWritingTo:large);try handle.truncate(atOffset:64*1024*1024);try handle.close()
        let cancelledEntry=FsEntry(name:"cancelled",path:large.path,size:64*1024*1024,mtime:0,mode:0o100600,isDir:false,isLink:false)
        browser.xferEnqueue(sp:browser.panes[0],items:[cancelledEntry],dp:browser.panes[1])
        settle { browser.xers.contains { $0.name == "cancelled" } }
        let cancelled=try XCTUnwrap(browser.xers.first { $0.name == "cancelled" })
        XCTAssertNotNil(cancelled.directJob);XCTAssertNotNil(cancelled.claimOwner)
        browser.reset()
        XCTAssertNil(source.onEvent);XCTAssertNil(target.onEvent)
        XCTAssertEqual(cancelled.state,.cancel);XCTAssertTrue(browser.xers.isEmpty)
        settle { cancelled.claimOwner == nil }
        XCTAssertNil(cancelled.claimOwner);XCTAssertNil(cancelled.directJob)
        XCTAssertTrue(source.alive);XCTAssertTrue(target.alive)
        XCTAssertTrue(browser.xers.isEmpty)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath:output.path).contains { $0.hasPrefix(".harbor-direct-") })
    }
}

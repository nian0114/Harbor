import AppKit
import CHarbor
import HarborKit
import HarborFrameTestSupport
import XCTest
@testable import Harbor

final class SSHFileDropTests:AppControllerTestCase {
    private var fixture:UnsafeMutableRawPointer?
    private var window:MainWindow!
    private var ssh:SSHTab!
    private var root:URL!,destination:URL!
    private var objectIDs:[String] = []
    private var settings:OpaquePointer?
    override func setUpWithError() throws {
        try super.setUpWithError()
        var status:Int32 = 0
        fixture = hb_test_sshd_start(&status)
        guard let fixture else { throw XCTSkip("Isolated sshd unavailable: \(status)") }
        var options = hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        XCTAssertEqual(hb_vault_settings(Vault.shared.vault,&settings),HB_OK)
        Vault.shared.setSetting("ssh_drop_mode","zones"); Vault.shared.setSetting("ssh_drop_insert_paths","0")
        let key = try XCTUnwrap(hb_obj_new("key")),host = try XCTUnwrap(hb_obj_new("host")),known = try XCTUnwrap(hb_obj_new("known"))
        defer { hb_obj_free(key); hb_obj_free(host); hb_obj_free(known) }
        hb_obj_set_str(key,"name","Drop fixture"); hb_obj_set_str(key,"kind","ed25519")
        XCTAssertEqual(hb_vault_create_key(Vault.shared.vault,key,options.target.privkey,nil),HB_OK)
        hb_obj_set_str(host,"name","Drop fixture"); hb_obj_set_str(host,"proto","ssh")
        hb_obj_set_str(host,"address",options.target.host); hb_obj_set_str(host,"user",options.target.user)
        hb_obj_set_int(host,"port",Int64(options.target.port)); hb_obj_set_str(host,"auth","key"); hb_obj_set_str(host,"key_id",hb_obj_id(key))
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        hb_obj_set_str(known,"line",options.known_lines?[0]); XCTAssertEqual(hb_vault_put(Vault.shared.vault,known),HB_OK)
        objectIDs = [hb_obj_id(host).str,hb_obj_id(key).str,hb_obj_id(known).str]
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
        destination = root.appendingPathComponent("remote")
        try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
        window = MainWindow(startServices:false); window.makeKeyAndOrderFront(nil)
        ssh = SSHTab(hostId:objectIDs[0],quickTarget:nil,window:window,title:"Drop fixture")
        window.appendTransferredTab(WsTab(leaf:ssh)); (window.tabs.last as? WsTab)?.ws.layoutNow(); ssh.startSession()
        settle { !self.ssh.conn.verifiedEndpointIdentity.isEmpty && self.ssh.onboarding == nil }
        // This is a real shell CWD plus its OSC7 report, not a mocked UI target.
        let cwd = try XCTUnwrap(TerminalFileDrop.text(paths:[destination.path]))
        // Keep the editable line away from the wrap boundary even with a long
        // fixture directory and a host prompt that normally displays the cwd.
        let script = "cd "+cwd+"; PS1='$ '; RPS1=''; printf '\\033]7;file://localhost"+destination.path+"\\007'\n"
        hb_session_write(ssh.session?.sess,script,script.utf8.count)
        settle { self.ssh.session?.currentDirectory == self.destination.path }
    }
    override func tearDownWithError() throws {
        window?.close(); window = nil; ssh = nil
        for id in objectIDs { Vault.shared.delete(id) }
        if let settings { _ = hb_vault_put(Vault.shared.vault,settings); hb_obj_free(settings) }
        if let fixture { hb_test_sshd_stop(fixture) }; fixture = nil
        if let root { try? FileManager.default.removeItem(at:root) }
        try super.tearDownWithError()
    }
    private func settle(_ condition:()->Bool,file:StaticString = #filePath,line:UInt = #line) {
        let deadline = Date(timeIntervalSinceNow:15)
        while !condition(),Date()<deadline { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.01)) }
        XCTAssertTrue(condition(),file:file,line:line)
    }
    private func descendants(_ v:NSView) -> [NSView] { [v]+v.subviews.flatMap(descendants) }
    func testDropZoneBoundaryAcrossThemes() throws {
        let file = root.appendingPathComponent("release notes.txt")
        try Data("fixture".utf8).write(to:file)
        let term = try XCTUnwrap(ssh.term)
        try ThemeCapture.run(in:window,widths:[900,1440]) { name in
            let boundary = term.bounds.width * FileDropConfiguration.uploadFraction
            for (offset,option,action) in [(-1.0,false,"upload"),(1.0,false,"filename"),(1.0,true,"path")] {
                XCTAssertTrue(ssh.fileDrop.hover([file],point:NSPoint(x:boundary+offset,y:100),option:option))
                window.contentView?.layoutSubtreeIfNeeded()
                let overlay = try XCTUnwrap(descendants(term).first { $0.accessibilityIdentifier()=="ssh-file-drop-overlay" })
                let panels = overlay.subviews.sorted { $0.frame.minX < $1.frame.minX }
                guard panels.count == 2 else { return XCTFail("Expected two drop zones") }
                XCTAssertEqual((panels[0].frame.maxX+panels[1].frame.minX)/2,boundary,accuracy:0.5)
                let right = try XCTUnwrap(descendants(panels[1]).compactMap { $0 as? NSTextField }.first)
                XCTAssertEqual(right.stringValue,option ? L("插入本地完整路径") : L("仅插入文件名"))
                XCTAssertNil(ssh.fileDrop.job)
                try ThemeCapture.snapshot(overlay,name:"ssh-"+action+"-"+name)
            }
            ssh.fileDrop.exit()
        }
    }
    func testOptionInRightZoneInsertsLocalPathWithoutUploadOrSubmit() throws {
        let file = root.appendingPathComponent("a ' file.txt")
        try Data("source".utf8).write(to:file)
        let term = try XCTUnwrap(ssh.term)
        let point = NSPoint(x:term.bounds.width * FileDropConfiguration.uploadFraction + 1,y:100)
        XCTAssertTrue(ssh.fileDrop.drop([file],point:point,option:true))
        let expected = try XCTUnwrap(TerminalFileDrop.text(paths:[file.path])).trimmingCharacters(in:.whitespaces)
        settle {
            guard let raw = hb_session_input_prefix(self.ssh.session?.sess) else { return false }
            defer { free(raw) }
            return String(cString:raw) == expected
        }
        XCTAssertNil(ssh.fileDrop.job)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath:destination.path).isEmpty)
    }
    func testHoverIsNetworkFreeAndRightZoneOnlyInsertsEscapedFilename() throws {
        let file = root.appendingPathComponent("a ' file.txt"); try Data("source".utf8).write(to:file)
        let term = try XCTUnwrap(ssh.term),right = NSPoint(x:term.bounds.width*0.9,y:100)
        XCTAssertTrue(ssh.fileDrop.hover([file],point:right,option:false))
        XCTAssertNil(ssh.fileDrop.job)
        XCTAssertNotNil(descendants(ssh.view).first { $0.accessibilityIdentifier() == "ssh-file-drop-overlay" })
        XCTAssertTrue(ssh.fileDrop.drop([file],point:right,option:false))
        XCTAssertNil(ssh.fileDrop.job); XCTAssertFalse(FileManager.default.fileExists(atPath:destination.appendingPathComponent(file.lastPathComponent).path))
        settle {
            guard let raw = hb_session_input_prefix(self.ssh.session?.sess) else { return false }; defer { free(raw) }
            return String(cString:raw).contains("file.txt")
        }
        let prefix = try XCTUnwrap(hb_session_input_prefix(ssh.session?.sess)); defer { free(prefix) }
        XCTAssertEqual(String(cString:prefix),try XCTUnwrap(TerminalFileDrop.text(paths:[file.lastPathComponent])).trimmingCharacters(in:.whitespaces))
    }
    func testLeftZoneUploadsMultipleFilesAtomicallyAndReturnsActualRenamePaths() throws {
        let first = root.appendingPathComponent("a ' file.txt"),second = root.appendingPathComponent("second.bin")
        let bytes = Data((0..<65536).map { UInt8(truncatingIfNeeded:$0*7) })
        try bytes.write(to:first); try Data("second".utf8).write(to:second)
        let point = NSPoint(x:30,y:100)
        XCTAssertTrue(ssh.fileDrop.drop([first,second],point:point,option:false))
        let job = try XCTUnwrap(ssh.fileDrop.job)
        settle { job.finished }
        XCTAssertEqual(job.state,.done,job.error ?? "")
        XCTAssertEqual(try Data(contentsOf:destination.appendingPathComponent(first.lastPathComponent)),bytes)
        XCTAssertEqual(try Data(contentsOf:destination.appendingPathComponent(second.lastPathComponent)),Data("second".utf8))
        let canonical = try XCTUnwrap(realpath(destination.path,nil)); defer { free(canonical) }
        let directory = String(cString:canonical)
        XCTAssertEqual(Set(job.paths),Set([SftpKit.pathJoin(directory,first.lastPathComponent),SftpKit.pathJoin(directory,second.lastPathComponent)]))
        XCTAssertNotNil(ssh.fileDrop.progressPill)
        XCTAssertFalse(descendants(ssh.fileDrop.progressPill!).first { $0.accessibilityIdentifier() == "ssh-upload-insert-paths" }!.isHidden)
        XCTAssertNil(window.attachedSheet)
        XCTAssertTrue(ssh.fileDrop.drop([first],point:point,option:false))
        let renamed = try XCTUnwrap(ssh.fileDrop.job); settle { renamed.finished }
        XCTAssertEqual(renamed.state,.done,renamed.error ?? "")
        XCTAssertEqual(renamed.paths.count,1); XCTAssertNotEqual(renamed.paths.first,job.paths.first)
        XCTAssertEqual(try Data(contentsOf:URL(fileURLWithPath:try XCTUnwrap(renamed.paths.first))),bytes)
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath:destination.path).contains { $0.hasPrefix(".harbor-part-") })
        ssh.fileDrop.insertPaths(automatic:false)
        settle {
            guard let raw = hb_session_input_prefix(self.ssh.session?.sess) else { return false }; defer { free(raw) }
            return String(cString:raw).contains("file")
        }
        let prefix = try XCTUnwrap(hb_session_input_prefix(ssh.session?.sess)); defer { free(prefix) }
        XCTAssertEqual(String(cString:prefix),try XCTUnwrap(TerminalFileDrop.text(paths:renamed.paths)).trimmingCharacters(in:.whitespaces))
    }
    func testSameNameDropKeepsBothSourcesInOrder() throws {
        let other = root.appendingPathComponent("other")
        try FileManager.default.createDirectory(at:other,withIntermediateDirectories:true)
        let first = root.appendingPathComponent("\u{62A5}\u{544A} ①.txt"),second = other.appendingPathComponent(first.lastPathComponent)
        try Data("first".utf8).write(to:first)
        try Data("second".utf8).write(to:second)
        XCTAssertTrue(ssh.fileDrop.drop([first,second,first],point:NSPoint(x:30,y:100),option:false))
        let job = try XCTUnwrap(ssh.fileDrop.job)
        settle { job.finished }
        XCTAssertEqual(job.state,.done,job.error ?? "")
        XCTAssertEqual(Set(job.paths).count,2)
        XCTAssertEqual(try job.paths.map { try Data(contentsOf:URL(fileURLWithPath:$0)) },[Data("first".utf8),Data("second".utf8)])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:destination.path).count,2)
    }
    func testCancellationDrainsNativeRequestsAndRemovesPartialDestination() throws {
        let file = root.appendingPathComponent("cancel.bin")
        FileManager.default.createFile(atPath:file.path,contents:nil)
        let handle = try FileHandle(forWritingTo:file); try handle.truncate(atOffset:64*1024*1024); try handle.close()
        let other = root.appendingPathComponent("other")
        try FileManager.default.createDirectory(at:other,withIntermediateDirectories:true)
        let queued = other.appendingPathComponent(file.lastPathComponent)
        try Data("queued".utf8).write(to:queued)
        let job = SessionUploadJob(target:.init(hostID:ssh.conn.hostId,quickTarget:ssh.conn.quickTarget,endpoint:ssh.conn.verifiedEndpointIdentity),urls:[file,queued],directory:destination.path,window:window)
        defer { job.dispose() }
        var requested = false
        job.onChange = { if job.state == .uploading,!requested { requested = true; job.cancel() } }
        job.start(); settle { job.finished }
        XCTAssertTrue(requested); XCTAssertEqual(job.state,.cancelled)
        XCTAssertEqual(job.items[1].request,0)
        XCTAssertTrue(job.items[1].skipped)
        XCTAssertTrue(job.paths.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:destination.path),[])
        XCTAssertTrue(ssh.session?.alive == true)
    }
    func testLaterHoverCannotEnablePathInsertionForAnExistingUpload() throws {
        let file = root.appendingPathComponent("original.txt")
        try Data("original".utf8).write(to:file)
        let point = NSPoint(x:10,y:100)
        let session = try XCTUnwrap(ssh.session)
        let generation = hb_session_input_generation(session.sess)
        XCTAssertTrue(ssh.fileDrop.drop([file],point:point,option:false))
        let job = try XCTUnwrap(ssh.fileDrop.job)
        XCTAssertFalse(job.finished)
        Vault.shared.setSetting("ssh_drop_insert_paths","1")
        XCTAssertTrue(ssh.fileDrop.hover([file],point:point,option:false))
        ssh.fileDrop.exit()
        settle { job.finished }
        XCTAssertEqual(job.state,.done)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        XCTAssertTrue(hb_session_input_empty(session.sess))
    }

    func testDisablingAutomaticPathsDuringUploadLeavesPromptEmpty() throws {
        Vault.shared.setSetting("ssh_drop_insert_paths","1")
        let file = root.appendingPathComponent("disabled.txt")
        try Data("disabled".utf8).write(to:file)
        let session = try XCTUnwrap(ssh.session)
        let generation = hb_session_input_generation(session.sess)
        XCTAssertTrue(ssh.fileDrop.drop([file],point:NSPoint(x:10,y:100),option:false))
        let job = try XCTUnwrap(ssh.fileDrop.job)
        XCTAssertFalse(job.finished)
        Vault.shared.setSetting("ssh_drop_insert_paths","0")
        settle { job.finished }
        XCTAssertEqual(job.state,.done)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        XCTAssertTrue(hb_session_input_empty(session.sess))
    }

    func testAutomaticUploadInsertsOnlyIntoTheOriginalEmptyPrompt() throws {
        Vault.shared.setSetting("ssh_drop_mode","upload"); Vault.shared.setSetting("ssh_drop_insert_paths","1")
        let file = root.appendingPathComponent("automatic.txt"); try Data("auto".utf8).write(to:file)
        XCTAssertTrue(ssh.fileDrop.drop([file],point:NSPoint(x:10,y:100),option:false))
        let job = try XCTUnwrap(ssh.fileDrop.job); settle { job.finished }
        settle {
            guard let raw = hb_session_input_prefix(self.ssh.session?.sess) else { return false }; defer { free(raw) }
            return String(cString:raw).contains("automatic.txt")
        }
        XCTAssertEqual(job.state,.done)
        XCTAssertEqual(try Data(contentsOf:destination.appendingPathComponent(file.lastPathComponent)),Data("auto".utf8))
    }
    func testEditingAndClearingDuringUploadRequiresManualInsertion() throws {
        Vault.shared.setSetting("ssh_drop_mode","upload")
        Vault.shared.setSetting("ssh_drop_insert_paths","1")
        let file = root.appendingPathComponent("manual.txt")
        try Data("manual".utf8).write(to:file)
        XCTAssertTrue(ssh.fileDrop.drop([file],point:NSPoint(x:10,y:100),option:false))
        let job = try XCTUnwrap(ssh.fileDrop.job)
        XCTAssertFalse(job.finished)
        let session = try XCTUnwrap(ssh.session)
        hb_session_write(session.sess,"x\u{7f}",2)
        settle { job.finished }
        XCTAssertEqual(job.state,.done)
        func prefix() -> String? {
            guard let raw = hb_session_input_prefix(session.sess) else { return nil }
            defer { free(raw) }
            return String(cString:raw)
        }
        let generation = hb_session_input_generation(session.sess)
        ssh.fileDrop.insertPaths(automatic:true)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        XCTAssertEqual(prefix(),"")
        ssh.fileDrop.insertPaths(automatic:false)
        settle { prefix()?.contains("manual.txt") == true }
    }
    func testAutomaticUploadKeepsAnInputLineTheUserEditedDuringTransfer() throws {
        Vault.shared.setSetting("ssh_drop_mode","upload"); Vault.shared.setSetting("ssh_drop_insert_paths","1")
        let file = root.appendingPathComponent("do-not-insert.txt"); try Data("auto".utf8).write(to:file)
        XCTAssertTrue(ssh.fileDrop.drop([file],point:NSPoint(x:10,y:100),option:false))
        let job = try XCTUnwrap(ssh.fileDrop.job)
        XCTAssertFalse(job.finished)
        let typed = "echo keep-this-input"
        hb_session_write(ssh.session?.sess,typed,typed.utf8.count)
        settle {
            guard let prefix = hb_session_input_prefix(self.ssh.session?.sess) else { return false }; defer { free(prefix) }
            return String(cString:prefix) == typed
        }
        settle { job.finished }
        XCTAssertEqual(job.state,.done)
        let prefix = try XCTUnwrap(hb_session_input_prefix(ssh.session?.sess)); defer { free(prefix) }
        let vt = hb_session_vt(ssh.session?.sess)
        var row:Int32 = 0, col:Int32 = 0, cols:Int32 = 0
        hb_vt_cursor(vt,&row,&col,nil,nil,nil)
        hb_vt_size(vt,nil,&cols)
        let line = try XCTUnwrap(hb_vt_get_text(vt,row,0,row,cols,false))
        defer { free(line) }
        XCTAssertEqual(String(cString:prefix),typed,"col \(col)/\(cols) full line contains typed \(String(cString:line).contains(typed)) length \(String(cString:line).count)")
    }

}

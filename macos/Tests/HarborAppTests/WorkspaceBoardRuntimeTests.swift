import AppKit
import Darwin
import HarborNetworkTestSupport
import HarborFrameTestSupport
@testable import HarborKit
import CHarbor
import XCTest
@testable import Harbor

final class WorkspaceBoardRuntimeTests:AppControllerTestCase {
    private var previous:NSApplicationDelegate?,app:App!,directory:URL!
    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate; app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app
        directory=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        app.win.makeKeyAndOrderFront(nil)
    }
    override func tearDownWithError() throws {
        app.mainWindows.forEach { $0.tabs.forEach { $0.kill() }; $0.close() }; app=nil; NSApp.delegate=previous
        try? FileManager.default.removeItem(at:directory); try super.tearDownWithError()
    }
    private func pump() { RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)); app.win.contentView?.layoutSubtreeIfNeeded() }
    private func wait(_ condition:()->Bool) { let deadline=Date(timeIntervalSinceNow:4); while !condition(),Date()<deadline { pump() }; XCTAssertTrue(condition()) }
    private func descendants(_ view:NSView) -> [NSView] { [view]+view.subviews.flatMap(descendants) }
    private func design() throws -> (WsTab,CollaborationWorkspace,UUID) {
        let tab=WsTab(leaf:WorkspacePickerTab()); app.win.appendTransferredTab(tab)
        let design=try tab.enableCollaboration(directory:directory)
        let id=try XCTUnwrap(design.editor.graph.members.first?.id)
        design.change { graph in graph.members[0].tool = .custom; graph.members[0].launch.customArguments=["/bin/cat"]; graph.members[0].launch.directory=self.directory.path }
        return (tab,design,id)
    }
    func testPreviewShowsExactManualTaskIncludingWorkName() throws {
        let (_,design,_)=try design()
        let work=try XCTUnwrap(design.editor.graph.works.first)
        let member=try XCTUnwrap(work.assignments.first?.memberID)
        let expected=try XCTUnwrap(design.editor.graph.manualPrompt(workID:work.id,memberID:member))
        XCTAssertTrue(expected.contains(work.name))
        design.canvas.select(work.id)
        pump()
        let preview=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-task-preview" } as? NSButton)
        preview.performClick(nil)
        wait { NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(self.descendants)
            .contains { ($0 as? NSTextField)?.stringValue == expected } }
        NSApp.keyWindow?.cancelOperation(nil)
    }

    func testPauseSkipsScreenHintsUntilExplicitResume() throws {
        let (_,design,id)=try design()
        let source=try design.launchLocalMember(id)
        let session=try XCTUnwrap(source.ws.focusedLeaf?.session)
        design.canvas.onSelectMember?(id)
        func toggle() throws {
            let control=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-monitor-toggle" } as? NSButton)
            control.performClick(nil)
            pump()
        }
        try toggle()
        XCTAssertEqual(design.screenStates[id],.paused)
        let line="429 Too Many Requests\n"
        hb_session_write(session.sess,line,line.utf8.count)
        let generation=hb_session_input_generation(session.sess)
        pump()
        design.synchronizeLocalRuntime()
        XCTAssertEqual(design.screenStates[id],.paused)
        try toggle()
        wait { design.screenStates[id] == .limited }
        XCTAssertEqual(generation,hb_session_input_generation(session.sess))
        XCTAssertTrue(design.board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
    }

    func testScreenHintsAndManualCopyNeverWriteToPTY() throws {
        let (_,design,id)=try design()
        let work=try XCTUnwrap(design.editor.graph.works.first { $0.assignments.contains { $0.memberID == id } })
        let source=try design.launchLocalMember(id)
        let session=try XCTUnwrap(source.ws.focusedLeaf?.session)
        let line="429 Too Many Requests\n"
        hb_session_write(session.sess,line,line.utf8.count)
        let generation=hb_session_input_generation(session.sess)
        wait { design.screenStates[id] == .limited }
        let pasteboard=NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        design.commandPasteboard=pasteboard
        design.canvas.onSelectMember?(id)
        let views=descendants(design.view)
        let button=try XCTUnwrap(views.first { $0.accessibilityIdentifier()=="collaboration-copy-"+work.id.uuidString } as? NSButton)
        button.performClick(nil)
        pump()
        let copied=try XCTUnwrap(pasteboard.string(forType:.string))
        XCTAssertTrue(copied.contains(work.name))
        XCTAssertFalse(copied.contains("429 Too Many Requests"))
        XCTAssertEqual(generation,hb_session_input_generation(session.sess))
        XCTAssertFalse(design.board.snapshot.automatic)
        XCTAssertTrue(design.board.snapshot.engine.runs.values.allSatisfy { $0.tickets.isEmpty })
        for key in ["collaboration-delivery-mode","collaboration-ssh-board","collaboration-copy-batch","collaboration-deliver-next"] {
            XCTAssertFalse(views.contains { $0.accessibilityIdentifier() == key })
        }
        source.kill()
        wait { design.screenStates[id] == .disconnected }
    }

    @MainActor func testSharedDirectoryTransferNeedsConfirmationAndSkipsSnapshot() throws {
        let clipboard=NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        clipboard.setString("original",forType:.string)
        var events=[String]()
        let source=SnapshotPanel.Member(name:"A",directory:directory.path,host:nil,endpoint:"",valid:{ true },focus:{ XCTFail() })
        let target=SnapshotPanel.Member(name:"B",directory:directory.path,host:nil,endpoint:"",valid:{ true },focus:{ events.append("focus") })
        for accept in [false,true] {
            let panel=SnapshotPanel(source:source,targets:[target],window:app.win,tasks:[("Task","inspect")],
                                    pasteboard:clipboard,status:{ _ in XCTFail() })
            panel.makeStore={ XCTFail(); throw SnapshotFailure.unavailable }
            panel.reassign={ index in XCTAssertEqual(index,0); events.append("assign") }
            panel.present()
            pump()
            panel.mode.selectItem(at:1)
            _=panel.mode.sendAction(panel.mode.action,to:panel.mode.target)
            XCTAssertFalse(panel.to.isEnabled)
            XCTAssertFalse(panel.delta.isEnabled)
            let key=accept ? "\r" : "\u{1b}"
            let button=try XCTUnwrap(panel.mode.window?.contentView.flatMap { descendants($0).compactMap { $0 as? NSButton }.first { $0.keyEquivalent==key } })
            button.performClick(nil)
            wait { panel.mode.window?.isVisible != true }
            XCTAssertEqual(events,accept ? ["assign","focus"] : [])
            XCTAssertEqual(clipboard.string(forType:.string),accept ? "inspect" : "original")
        }
    }

    @MainActor func testTaskOnlyHandoffCopiesSelectedTaskAndFocusesTarget() throws {
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        var focused = false
        let source = SnapshotPanel.Member(name:"A",directory:"",host:nil,endpoint:"",valid:{ true },focus:{ XCTFail() })
        let target = SnapshotPanel.Member(name:"B",directory:"",host:nil,endpoint:"",valid:{ true },focus:{ focused = true })
        let panel = SnapshotPanel(source:source,targets:[target],window:app.win,tasks:[("One","inspect")],
                                  pasteboard:clipboard,status:{ _ in XCTFail() })
        panel.present()
        pump()
        panel.mode.selectItem(at:2)
        _ = panel.mode.sendAction(panel.mode.action,to:panel.mode.target)
        XCTAssertFalse(panel.to.isEnabled)
        let button = try XCTUnwrap(NSApp.windows.compactMap(\.contentView).flatMap(descendants)
            .first { $0.accessibilityIdentifier() == "snapshot-continue" } as? NSButton)
        button.performClick(nil)
        wait { focused }
        XCTAssertEqual(clipboard.string(forType:.string),"inspect")
    }

    @MainActor func testWorkspaceDiffSheetAppliesSelectedBlockAndRollsBack() async throws {
        let a = directory.appendingPathComponent("a"), b = directory.appendingPathComponent("b")
        for dir in [a,b] { try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:false) }
        let left = a.appendingPathComponent("file"), right = b.appendingPathComponent("file")
        let job = try SnapshotHandoff(source:SnapshotEndpoint(root:a.path),target:SnapshotEndpoint(root:b.path),
            store:SnapshotStore(directory.appendingPathComponent("store"),secrets:snapshotTestSecrets()))
        try Data("a\nb\nc\n".utf8).write(to:left)
        try await job.apply(job.preview())
        try Data("L\nb\nX\n".utf8).write(to:left)
        try Data("R\nb\nY\n".utf8).write(to:right)
        let clipboard = NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        let finished = expectation(description:"handoff")
        let source = SnapshotPanel.Member(name:"A",directory:a.path,host:nil,endpoint:"",valid:{ true },focus:{ XCTFail() })
        let target = SnapshotPanel.Member(name:"B",directory:b.path,host:nil,endpoint:"",valid:{ true },focus:{ finished.fulfill() })
        let panel = SnapshotPanel(source:source,targets:[target],window:app.win,tasks:[],pasteboard:clipboard,status:{ _ in })
        panel.preview(job,try await job.preview(),target,false)
        try await Task.sleep(nanoseconds:300_000_000)
        let views = NSApp.windows.compactMap(\.contentView).flatMap(descendants)
        let diff = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == "snapshot-diff" } as? NSTextView)
        XCTAssertGreaterThan(diff.visibleRect.width,200)
        XCTAssertTrue(diff.string.contains("L"))
        for id in ["snapshot-combine","snapshot-source","snapshot-apply"] {
            let button = try XCTUnwrap(views.first { $0.accessibilityIdentifier() == id } as? NSButton)
            XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
            XCTAssertGreaterThan(button.visibleRect.width,10)
            button.performClick(nil)
        }
        await fulfillment(of:[finished],timeout:4)
        XCTAssertEqual(try String(contentsOf:right),"L\nb\nY\n")
        try await job.apply(job.preview(undo:true))
        XCTAssertEqual(try String(contentsOf:right),"R\nb\nY\n")
    }

    func testLimitedMemberTransfersOnlySelectedWorkAfterConfirmation() throws {
        let (owner,design,id)=try design()
        let standby=CollaborationGraph.Member(name:"Standby",tool:.custom)
        design.change { graph in
            var next=standby
            next.launch.customArguments=["/bin/cat"]
            next.launch.directory=self.directory.path
            graph.members.append(next)
        }
        let source=try design.launchLocalMember(id)
        let target=try design.launchLocalMember(standby.id)
        let a=try XCTUnwrap(source.ws.focusedLeaf?.session)
        let b=try XCTUnwrap(target.ws.focusedLeaf?.session)
        let original=design.editor.graph
        let work=try XCTUnwrap(original.works.first { $0.assignments.contains { $0.memberID == id } })
        let clipboard=NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        design.commandPasteboard=clipboard
        app.win.selectTab(owner)
        design.showDesign()
        design.canvas.onSelectMember?(id)
        let line="429 Too Many Requests\n"
        hb_session_write(a.sess,line,line.utf8.count)
        let before=hb_session_input_generation(a.sess), other=hb_session_input_generation(b.sess)
        wait { design.screenStates[id] == .limited }
        let transfer=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-transfer-"+work.id.uuidString } as? NSButton)
        XCTAssertFalse(transfer.isHidden)
        transfer.performClick(nil)
        func confirm() -> NSButton? {
            NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants)
                .first { $0.accessibilityIdentifier()=="snapshot-continue" } as? NSButton
        }
        wait { confirm() != nil }
        XCTAssertEqual(design.editor.graph.work(work.id),work)
        XCTAssertNil(clipboard.string(forType:.string))
        design.change { graph in
            guard let index=graph.works.firstIndex(where:{ $0.id==work.id }) else { return }
            graph.works[index].goal="updated during transfer"
        }
        try XCTUnwrap(confirm()).performClick(nil)
        wait { confirm() == nil }
        XCTAssertEqual(design.editor.graph.work(work.id)?.assignments,work.assignments)
        XCTAssertNil(clipboard.string(forType:.string))
        design.change { graph in
            guard let index=graph.works.firstIndex(where:{ $0.id==work.id }) else { return }
            graph.works[index].goal=work.goal
        }
        let retry=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-transfer-"+work.id.uuidString } as? NSButton)
        retry.performClick(nil)
        wait { confirm() != nil }
        try XCTUnwrap(confirm()).performClick(nil)
        var expected=work
        let i=try XCTUnwrap(work.assignments.firstIndex { $0.memberID==id })
        expected.assignments[i].memberID=standby.id
        if work.leaderID==id { expected.leaderID=standby.id }
        wait { design.editor.graph.work(work.id)==expected }
        XCTAssertEqual(design.board.snapshot.engine.graph.work(work.id),expected)
        XCTAssertEqual(clipboard.string(forType:.string),original.manualPrompt(workID:work.id,memberID:id))
        XCTAssertEqual(design.editor.graph.works.filter { $0.id != work.id },original.works.filter { $0.id != work.id })
        XCTAssertEqual(hb_session_input_generation(a.sess),before)
        XCTAssertEqual(hb_session_input_generation(b.sess),other)
        XCTAssertTrue(a.alive && b.alive)
    }

    func testLimitedSSHMemberTransfersWorkspaceToSeparateSSHHost() throws {
        try runSSHScenario(dispatch:false)
    }

    func testAuthorizedSSHDispatchPastesAndSubmitsOnce() throws {
        try runSSHScenario(dispatch:true)
    }

    func testOptionalSSHReceiptAdvancesOneRound() throws {
        try runSSHScenario(dispatch:true,receipt:true)
    }

    func testReviewFailureResendsOnceToOriginalSSHMember() throws {
        try runSSHScenario(dispatch:true,receipt:true,retry:true)
    }

    func testLimitedTaskTransfersOnceToApprovedSSHMember() throws {
        try runSSHScenario(dispatch:true,receipt:true,limited:true)
    }

    func testStandbyInputCancelsAuthorizedSSHTransfer() throws {
        try runSSHScenario(dispatch:true,receipt:true,limited:true,interruptStandby:true)
    }

    private func runSSHScenario(dispatch:Bool,receipt:Bool=false,retry:Bool=false,limited:Bool=false,interruptStandby:Bool=false) throws {
        var fixtures=[UnsafeMutableRawPointer](), objects=[String](), homes=[URL]()
        var relays=[Process]()
        defer {
            for relay in relays where relay.isRunning { relay.terminate(); relay.waitUntilExit() }
            fixtures.forEach { hb_test_sshd_stop($0) }
            homes.forEach { try? FileManager.default.removeItem(at:$0) }
            objects.forEach { Vault.shared.delete($0) }
        }
        func host(_ name:String) throws -> HostRec {
            let home=URL(fileURLWithPath:"/tmp/hb-board-"+UUID().uuidString)
            try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
            homes.append(home)
            var code:Int32=0
            guard let fixture=hb_test_sshd_start_home(&code,home.path) else {
                if code==77 { throw XCTSkip("Isolated sshd unavailable") }
                throw NSError(domain:"sshd",code:Int(code))
            }
            fixtures.append(fixture)
            var options=hb_ssh_opts()
            hb_test_sshd_options(fixture,&options)
            var port=Int64(options.target.port)
            do {
                let relay=Process(), ready=Pipe()
                relays.append(relay)
                relay.executableURL=URL(fileURLWithPath:"/usr/bin/python3")
                relay.standardOutput=ready
                relay.arguments=["-I","-c","""
                import os, select, socket, sys, threading, time
                interrupted=threading.Event()
                def forward(client, transfer):
                    with client, socket.create_connection(("127.0.0.1",int(sys.argv[1]))) as server:
                        received=0
                        while True:
                            for src in select.select([client,server],[],[])[0]:
                                data=src.recv(16384)
                                if not data: return
                                (server if src is client else client).sendall(data)
                                if transfer and src is (server if sys.argv[2]=="Sender" else client):
                                    received+=len(data)
                                    if received>=524288 and not interrupted.is_set():
                                        # Buffered TCP traffic can precede the first SFTP write.
                                        deadline=time.monotonic()+3
                                        while time.monotonic()<deadline:
                                            with os.scandir(sys.argv[3]) as entries:
                                                if any(e.name.startswith(".harbor-resume-") and e.stat().st_size>0 for e in entries):
                                                    break
                                            time.sleep(0.01)
                                        interrupted.set()
                                        return
                with socket.socket() as listener:
                    listener.bind(("127.0.0.1",0))
                    listener.listen()
                    print(listener.getsockname()[1],flush=True)
                    count=0
                    while True:
                        client,_=listener.accept()
                        count+=1
                        threading.Thread(target=forward,args=(client,count>1),daemon=True).start()
                """,String(port),name,name=="Sender" ? directory.appendingPathComponent("cache").path : home.appendingPathComponent("project B").path]
                try relay.run()
                port=try XCTUnwrap(Int64(String(decoding:ready.fileHandleForReading.availableData,as:UTF8.self)
                    .trimmingCharacters(in:.whitespacesAndNewlines)))
            }
            let key=try XCTUnwrap(hb_obj_new("key")), record=try XCTUnwrap(hb_obj_new("host")), known=try XCTUnwrap(hb_obj_new("known"))
            defer { hb_obj_free(key); hb_obj_free(record); hb_obj_free(known) }
            hb_obj_set_str(key,"name",name)
            hb_obj_set_str(key,"kind","ed25519")
            XCTAssertEqual(hb_vault_create_key(Vault.shared.vault,key,options.target.privkey,nil),HB_OK)
            objects.append(hb_obj_id(key).str)
            hb_obj_set_str(record,"name",name)
            hb_obj_set_str(record,"proto","ssh")
            hb_obj_set_str(record,"address",options.target.host)
            hb_obj_set_str(record,"user",options.target.user)
            hb_obj_set_int(record,"port",port)
            hb_obj_set_str(record,"auth","key")
            hb_obj_set_str(record,"key_id",hb_obj_id(key))
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,record),HB_OK)
            let id=hb_obj_id(record).str
            objects.append(id)
            let knownLine=String(cString:try XCTUnwrap(options.known_lines?[0]))
                .replacingOccurrences(of:"]:\(options.target.port) ",with:"]:\(port) ")
            hb_obj_set_str(known,"line",knownLine)
            XCTAssertEqual(hb_vault_put(Vault.shared.vault,known),HB_OK)
            objects.append(hb_obj_id(known).str)
            let store=HostStore()
            store.reload()
            return try XCTUnwrap(store.hosts.first { $0.id==id })
        }
        let left=try host("Sender"),right=try host("Receiver")
        XCTAssertNotEqual(left.port,right.port)
        let (owner,design,id)=try design()
        let standby=CollaborationGraph.Member(name:"Standby",tool:.custom)
        design.change { $0.members.append(standby) }
        func connect(_ id:UUID,_ host:HostRec) throws -> Session {
            app.win.selectTab(owner)
            design.showDesign()
            let tab=try design.launchSSHMember(id,host:host)
            let leaf=try XCTUnwrap(tab.ws.focusedLeaf as? SSHTab)
            let deadline=Date(timeIntervalSinceNow:12)
            while (leaf.onboarding != nil || leaf.conn.verifiedEndpointIdentity.isEmpty),Date()<deadline { pump() }
            XCTAssertFalse(leaf.conn.verifiedEndpointIdentity.isEmpty)
            return try XCTUnwrap(leaf.session)
        }
        let a=try connect(id,left),b=try connect(standby.id,right)
        if dispatch {
            let file=homes[0].appendingPathComponent("delivery")
            let script=homes[0].appendingPathComponent("receiver.py")
            try Data(#"""
            import os, tty, sys
            tty.setraw(0)
            os.write(1,b'\033[2J\033[H\033[?2004h'+ '› '.encode())
            data=b''
            while not data.endswith(b'\033[201~'):
                data+=os.read(0,1)
            os.write(1,data[6:-6].replace(b'\n',b'\r\n'))
            received=data+os.read(0,1)
            with open(sys.argv[1]+'.part','wb') as f:
                f.write(received)
            os.replace(sys.argv[1]+'.part',sys.argv[1])
            token=data[6:-6].split(b'\n')[-1]
            if len(sys.argv)>2:
                os.write(1,b'\r\n429 Too Many Requests\r\n'+'› '.encode())
                os.read(0,1)
                sys.exit()
            if token.startswith(b'HB-'):
                os.write(1,b'\r\n'+token+b' pass\r\n'+'› '.encode())
                data=b''
                while not data.endswith(b'\033[201~'):
                    data+=os.read(0,1)
                os.write(1,data[6:-6].replace(b'\n',b'\r\n'))
                assert os.read(0,1)==b'\r'
                os.write(1,b'\r\n'+data[6:-6].split(b'\n')[-1]+b' pass\r\n'+'› '.encode())
                os.read(0,1)
            """#.utf8).write(to:script)
            let backupFile=homes[1].appendingPathComponent("backup")
            if limited {
                let target="/usr/bin/python3 "+script.path+" "+backupFile.path+"\n"
                hb_session_write(b.sess,target,target.utf8.count)
            }
            let backupGeneration=hb_session_input_generation(b.sess)
            let line="/usr/bin/python3 "+script.path+" "+file.path+(limited ? " limited" : "")+"\n"
            hb_session_write(a.sess,line,line.utf8.count)
            let gen=hb_session_input_generation(a.sess)
            app.win.selectTab(owner)
            design.showDesign()
            let prerequisite=CollaborationGraph.Work(name:"Prerequisite",kind:.execution)
            var review=CollaborationGraph.Work(name:"Review",kind:.review)
            review.assignments=[.init(memberID:standby.id)]
            review.reworkTarget=design.editor.graph.works[0].id
            design.change { graph in
                if retry || limited {
                    graph.works[0].kind = .execution
                    graph.works[0].assignments=[.init(memberID:id)]
                    graph.works[0].leaderID=id
                }
                if retry {
                    graph.works.append(review)
                    try graph.connect(.init(from:graph.works[0].id,to:review.id))
                }
                graph.goal=""
                graph.works.append(prerequisite)
                try graph.connect(.init(from:prerequisite.id,to:graph.works[0].id))
                graph.works[0].name="inspect"
                graph.works[0].goal="test"
                graph.works[0].acceptance=""
                graph.works[0].deliverable=""
                for i in graph.works[0].assignments.indices { graph.works[0].assignments[i].prompt="" }
            }
            if limited {
                design.canvas.onSelectMember?(standby.id)
                wait { design.screenStates[standby.id] == .prompt }
                let targetMode=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-dispatch-mode" } as? NSSegmentedControl)
                targetMode.selectedSegment=1
                _=targetMode.sendAction(targetMode.action,to:targetMode.target)
            }
            design.canvas.onSelectMember?(id)
            wait { design.screenStates[id] == .prompt }
            let mode=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-dispatch-mode" } as? NSSegmentedControl)
            XCTAssertEqual(mode.selectedSegment,0)
            mode.selectedSegment=1
            _=mode.sendAction(mode.action,to:mode.target)
            let check=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-receipt" } as? NSButton)
            XCTAssertEqual(check.state,.off)
            if receipt { check.performClick(nil) }
            let work=design.editor.graph.works[0]
            let button=try XCTUnwrap(descendants(design.view).first { $0.accessibilityIdentifier()=="collaboration-send-"+work.id.uuidString } as? NSButton)
            button.performClick(nil)
            pump()
            if limited {
                let menu=try XCTUnwrap(NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants)
                    .first { $0.accessibilityIdentifier()=="collaboration-standby" } as? NSPopUpButton)
                XCTAssertEqual(menu.indexOfSelectedItem,0)
                XCTAssertEqual(menu.numberOfItems,2)
                menu.selectItem(at:1)
            }
            if retry {
                let option=try XCTUnwrap(NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants)
                    .first { $0.accessibilityIdentifier()=="collaboration-retry-once" } as? NSButton)
                XCTAssertEqual(option.state,.off)
                option.performClick(nil)
            }
            XCTAssertEqual(hb_session_input_generation(a.sess),gen)
            let confirm=try XCTUnwrap(NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants)
                .first { $0.accessibilityIdentifier()=="collaboration-confirm-send" } as? NSButton)
            confirm.performClick(nil)
            pump()
            design.synchronizeLocalRuntime()
            XCTAssertEqual(hb_session_input_generation(a.sess),gen)
            let run=try XCTUnwrap(design.board.snapshot.engine.runs[prerequisite.id])
            if interruptStandby { hb_session_write(b.sess,"x",1) }
            try design.board.workAction(kind:.approve,work:prerequisite,run:run,reason:"Accepted",at:Date())
            wait { FileManager.default.fileExists(atPath:file.path) }
            if interruptStandby {
                wait { descendants(design.view).contains {
                    $0.accessibilityIdentifier()=="collaboration-send-"+work.id.uuidString && ($0 as? NSButton)?.isEnabled==true
                } }
                XCTAssertEqual(hb_session_input_generation(b.sess),backupGeneration+1)
                XCTAssertFalse(FileManager.default.fileExists(atPath:backupFile.path))
                XCTAssertEqual(design.editor.graph.work(work.id),work)
                return
            }
            if limited {
                wait { design.board.snapshot.engine.runs[work.id]?.phase == .passed }
                XCTAssertEqual(design.board.snapshot.engine.runs[work.id]?.results.first?.memberID,standby.id)
                XCTAssertEqual(design.editor.graph.work(work.id)?.leaderID,standby.id)
                XCTAssertEqual(hb_session_input_generation(a.sess),gen+2)
                XCTAssertEqual(hb_session_input_generation(b.sess),backupGeneration+2)
                XCTAssertTrue(a.alive && b.alive)
                XCTAssertTrue(try String(contentsOf:backupFile,encoding:.utf8).contains("inspect\n\ntest"))
                return
            }
            if receipt {
                let bytes=try String(contentsOf:file,encoding:.utf8)
                let suffix=try XCTUnwrap(bytes.components(separatedBy:"\nHB-").last)
                let token=try XCTUnwrap(UUID(uuidString:String(suffix.prefix(36))))
                wait { design.board.snapshot.engine.runs[work.id]?.results.count == 1 }
                let result=try XCTUnwrap(design.board.snapshot.engine.runs[work.id]?.results.first)
                XCTAssertEqual(result.messageID,token)
                XCTAssertEqual(result.verdict,.pass)
                XCTAssertEqual(result.memberID,id)
            } else {
                XCTAssertEqual(try Data(contentsOf:file),Data("\u{1b}[200~inspect\n\ntest\u{1b}[201~\r".utf8))
            }
            design.synchronizeLocalRuntime()
            XCTAssertEqual(hb_session_input_generation(a.sess),gen+2)
            if retry {
                let initial=try XCTUnwrap(design.board.snapshot.engine.runs[work.id]?.results.first)
                for attempt in 0...1 {
                    let round=try XCTUnwrap(design.board.snapshot.engine.runs[review.id]?.round)
                    try design.board.recordTerminalResult(graph:design.editor.graph,workID:review.id,round:round,
                        member:standby.id,receipt:UUID(),verdict:.fail)
                    design.synchronizeLocalRuntime()
                    if attempt==0 {
                        wait { design.board.snapshot.engine.runs[work.id]?.phase == .passed }
                        let next=try XCTUnwrap(design.board.snapshot.engine.runs[work.id]?.results.first)
                        XCTAssertNotEqual(next.messageID,initial.messageID)
                    }
                    XCTAssertEqual(hb_session_input_generation(a.sess),gen+4)
                }
            }
            return
        }
        let src=homes[0].appendingPathComponent("project A"),dst=homes[1].appendingPathComponent("project B")
        for folder in [src,dst] { try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:false) }
        var payload=Data(count:2*1024*1024)
        payload.withUnsafeMutableBytes { buffer in arc4random_buf(buffer.baseAddress,buffer.count) }
        let file="work in progress.bin"
        let first="first.txt"
        try Data("first".utf8).write(to:src.appendingPathComponent(first))
        try payload.write(to:src.appendingPathComponent(file))
        try Data("private".utf8).write(to:src.appendingPathComponent(".env"))
        try Data("keep".utf8).write(to:dst.appendingPathComponent("existing"))
        let clipboard=NSPasteboard.withUniqueName()
        defer { clipboard.releaseGlobally() }
        design.commandPasteboard=clipboard
        let cache=directory.appendingPathComponent("cache"), secrets=snapshotTestSecrets()
        weak var currentStore:SnapshotStore?
        design.snapshotStoreFactory={
            let store=try SnapshotStore(cache,secrets:secrets)
            currentStore=store
            return store
        }
        app.win.selectTab(owner)
        design.showDesign()
        design.change { graph in
            for i in graph.members.indices {
                if graph.members[i].id==id { graph.members[i].launch.directory=src.path }
                if graph.members[i].id==standby.id { graph.members[i].launch.directory=dst.path }
            }
        }
        design.canvas.onSelectMember?(id)
        let work=try XCTUnwrap(design.editor.graph.works.first { $0.assignments.contains { $0.memberID==id } })
        let text=design.editor.graph.manualPrompt(workID:work.id,memberID:id)
        let line="printf '429 Too Many Requests\\n'\n"
        hb_session_write(a.sess,line,line.utf8.count)
        let before=hb_session_input_generation(a.sess),other=hb_session_input_generation(b.sess)
        wait { design.screenStates[id] == .limited }
        func control<T:NSControl>(_ name:String) throws -> T {
            let deadline=Date(timeIntervalSinceNow:12)
            repeat {
                pump()
                if let view=NSApp.windows.filter(\.isVisible).compactMap(\.contentView).flatMap(descendants)
                    .first(where:{ $0.accessibilityIdentifier()==name }) as? T { return view }
            } while Date()<deadline
            throw NSError(domain:name,code:1)
        }
        let transfer:NSButton=try control("collaboration-transfer-"+work.id.uuidString)
        transfer.performClick(nil)
        let mode:NSPopUpButton=try control("snapshot-mode")
        mode.selectItem(at:0)
        _=mode.sendAction(mode.action,to:mode.target)
        let next:NSButton=try control("snapshot-continue")
        next.performClick(nil)
        let state:NSTextField=try control("collaboration-member-availability")
        let deadline=Date(timeIntervalSinceNow:12)
        while Date()<deadline && ![L("交接未完成，请检查权限、快照和连接"),L("连接已断开")].contains(state.stringValue) { pump() }
        XCTAssertNil(currentStore)
        XCTAssertEqual(design.editor.graph.work(work.id),work)
        XCTAssertNil(clipboard.string(forType:.string))
        XCTAssertTrue(a.alive && b.alive)
        XCTAssertFalse(FileManager.default.fileExists(atPath:dst.appendingPathComponent(file).path))
        let files=try FileManager.default.contentsOfDirectory(atPath:cache.path)
        XCTAssertFalse(files.contains { $0.hasPrefix(".harbor-resume-") || $0.hasPrefix("stage-") })
        let checkpoint=cache.appendingPathComponent(try XCTUnwrap(files.first { $0.hasPrefix("download-") }, "Cache entries: \(files.count), state: \(state.stringValue)"))
        let encrypted=try Data(contentsOf:checkpoint)
        XCTAssertNil(encrypted.range(of:payload.prefix(128)))
        let prefix:Data
        do {
            let store=try SnapshotStore(cache,secrets:secrets)
            prefix=try store.openFile(checkpoint)
        }
        XCTAssertGreaterThan(prefix.count,0)
        XCTAssertLessThan(prefix.count,payload.count)
        XCTAssertEqual(prefix,payload.prefix(prefix.count))
        transfer.performClick(nil)
        let resumedMode:NSPopUpButton=try control("snapshot-mode")
        resumedMode.selectItem(at:0)
        _=resumedMode.sendAction(resumedMode.action,to:resumedMode.target)
        let resume:NSButton=try control("snapshot-continue")
        resume.performClick(nil)
        let apply:NSButton=try control("snapshot-apply")
        XCTAssertEqual(currentStore?.resumedDownloadBytes,UInt64(prefix.count))
        print("SSH download resumed bytes \(prefix.count) of \(payload.count)")
        XCTAssertFalse(FileManager.default.fileExists(atPath:checkpoint.path))
        XCTAssertEqual(design.editor.graph.work(work.id),work)
        XCTAssertFalse(FileManager.default.fileExists(atPath:dst.appendingPathComponent(file).path))
        XCTAssertNil(clipboard.string(forType:.string))
        let edit=dst.appendingPathComponent("existing")
        try Data("changed after preview".utf8).write(to:edit)
        apply.performClick(nil)
        wait { state.stringValue==L("文件已变化，请重新预览") }
        XCTAssertEqual(design.editor.graph.work(work.id),work)
        XCTAssertNil(clipboard.string(forType:.string))
        XCTAssertFalse(FileManager.default.fileExists(atPath:dst.appendingPathComponent(file).path))
        XCTAssertEqual(try String(contentsOf:edit),"changed after preview")
        transfer.performClick(nil)
        let retryMode:NSPopUpButton=try control("snapshot-mode")
        retryMode.selectItem(at:0)
        _=retryMode.sendAction(retryMode.action,to:retryMode.target)
        let retryNext:NSButton=try control("snapshot-continue")
        retryNext.performClick(nil)
        let retryApply:NSButton=try control("snapshot-apply")
        retryApply.performClick(nil)
        wait { [L("交接未完成，请检查权限、快照和连接"),L("连接已断开")].contains(state.stringValue) }
        XCTAssertEqual(design.editor.graph.work(work.id),work)
        XCTAssertNil(clipboard.string(forType:.string))
        XCTAssertFalse(FileManager.default.fileExists(atPath:dst.appendingPathComponent(file).path))
        let staged=try FileManager.default.contentsOfDirectory(atPath:dst.path)
        XCTAssertEqual(try String(contentsOf:dst.appendingPathComponent(first)),"first")
        let partial=dst.appendingPathComponent(try XCTUnwrap(staged.first { $0.hasPrefix(".harbor-resume-") }))
        let sent=try Data(contentsOf:partial)
        XCTAssertGreaterThan(sent.count,0)
        XCTAssertLessThan(sent.count,payload.count)
        XCTAssertEqual(sent,payload.prefix(sent.count))
        transfer.performClick(nil)
        let finalMode:NSPopUpButton=try control("snapshot-mode")
        finalMode.selectItem(at:0)
        _=finalMode.sendAction(finalMode.action,to:finalMode.target)
        let finalNext:NSButton=try control("snapshot-continue")
        finalNext.performClick(nil)
        let finalApply:NSButton=try control("snapshot-apply")
        do {
            let finalStore=try XCTUnwrap(currentStore)
            finalApply.performClick(nil)
            wait { design.editor.graph.work(work.id)?.assignments.contains { $0.memberID==standby.id } == true }
            XCTAssertEqual(finalStore.resumedUploadBytes,UInt64(sent.count))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath:partial.path))
        print("SSH upload resumed bytes \(sent.count) of \(payload.count)")
        XCTAssertEqual(try Data(contentsOf:dst.appendingPathComponent(file)),payload)
        XCTAssertEqual(try Data(contentsOf:src.appendingPathComponent(file)),payload)
        XCTAssertFalse(FileManager.default.fileExists(atPath:dst.appendingPathComponent(".env").path))
        XCTAssertEqual(try String(contentsOf:edit),"changed after preview")
        XCTAssertEqual(clipboard.string(forType:.string),text)
        app.win.selectTab(owner)
        design.showDesign()
        XCTAssertEqual(before,hb_session_input_generation(a.sess))
        XCTAssertTrue(a.alive && b.alive)
        relays[0].terminate()
        relays[0].waitUntilExit()
        wait { a.sess == nil }
        design.canvas.onSelectMember?(standby.id)
        let handoff:NSButton=try control("collaboration-recover")
        handoff.performClick(nil)
        let rollback:NSPopUpButton=try control("snapshot-history")
        XCTAssertEqual(rollback.numberOfItems,1)
        XCTAssertTrue(rollback.title.contains(dst.path))
        let rollbackNext:NSButton=try control("snapshot-continue")
        rollbackNext.performClick(nil)
        let rollbackApply:NSButton=try control("snapshot-apply")
        rollbackApply.performClick(nil)
        wait { currentStore == nil }
        XCTAssertFalse(FileManager.default.fileExists(atPath:dst.appendingPathComponent(first).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath:dst.appendingPathComponent(file).path))
        XCTAssertEqual(try String(contentsOf:edit),"changed after preview")
        XCTAssertEqual(try Data(contentsOf:src.appendingPathComponent(file)),payload)
        XCTAssertTrue(design.editor.graph.work(work.id)?.assignments.contains { $0.memberID == standby.id } == true)
        XCTAssertNil(a.sess)
        XCTAssertEqual(other,hb_session_input_generation(b.sess))
        XCTAssertFalse(a.alive)
        XCTAssertTrue(b.alive)
    }

    func testReceiptRejectsOtherIDsConflictsPermissionAndManualInput() throws {
        let (_,design,id)=try design()
        let tab=try design.launchLocalMember(id)
        let session=try XCTUnwrap(tab.ws.focusedLeaf?.session)
        let token=UUID(),line="HB-"+token.uuidString+" pass"
        func screen(_ text:String) {
            let bytes="\u{1b}[2J\u{1b}[H\u{1b}[?2004h"+text
            hb_vt_feed(session.vt,bytes,bytes.utf8.count)
        }
        func submitted() throws -> TerminalTaskDelivery {
            pump()
            let item=try XCTUnwrap(TerminalTaskDelivery(session:session,tool:.custom,remote:true,text:"inspect",receipt:token))
            screen("› ")
            XCTAssertEqual(item.advance(session),.pasted)
            pump()
            screen("› inspect")
            XCTAssertEqual(item.advance(session),.submitted)
            pump()
            return item
        }
        let item=try submitted()
        screen("HB-"+UUID().uuidString+" pass\r\n› ")
        XCTAssertEqual(item.advance(session),.waiting)
        screen(line+"\r\n"+line+"\r\n› ")
        XCTAssertEqual(item.advance(session),.stopped)
        let permission=try submitted()
        screen("Allow this action?\r\n"+line+"\r\n› ")
        XCTAssertEqual(permission.advance(session),.stopped)
        let manual=try submitted()
        screen(line+"\r\n› ")
        hb_session_write(session.sess,"x",1)
        XCTAssertEqual(manual.advance(session),.stopped)
    }

    func testQueuedAndPastedTasksExpireWithoutFurtherInput() throws {
        let (_,design,id)=try design()
        let tab=try design.launchLocalMember(id)
        let session=try XCTUnwrap(tab.ws.focusedLeaf?.session)
        let start=ContinuousClock.now
        var instant=start
        func task() throws -> TerminalTaskDelivery {
            try XCTUnwrap(TerminalTaskDelivery(session:session,tool:.custom,remote:true,text:"inspect",now:{ instant }))
        }
        let prompt="\u{1b}[2J\u{1b}[H\u{1b}[?2004h› "
        pump()
        hb_vt_feed(session.vt,prompt,prompt.utf8.count)
        let generation=hb_session_input_generation(session.sess)
        let queued=try task(),pasted=try task()
        XCTAssertEqual(queued.advance(session,ready:false),.waiting)
        instant=start.advanced(by:.seconds(3600))
        XCTAssertFalse(queued.stillBound(to:session))
        XCTAssertEqual(queued.advance(session),.stopped)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation)
        instant=start.advanced(by:.seconds(3599))
        XCTAssertEqual(pasted.advance(session),.pasted)
        pump()
        let echo=prompt+"inspect"
        hb_vt_feed(session.vt,echo,echo.utf8.count)
        instant=start.advanced(by:.seconds(3600))
        XCTAssertEqual(pasted.advance(session),.stopped)
        XCTAssertEqual(hb_session_input_generation(session.sess),generation+1)
    }

    func testDispatchChecksPromptEchoAndInputGeneration() throws {
        let (_,design,id)=try design()
        let tab=try design.launchLocalMember(id)
        let session=try XCTUnwrap(tab.ws.focusedLeaf?.session)
        let prompt="\u{1b}[2J\u{1b}[H\u{1b}[?2004h› "
        func display(_ text:String) { hb_vt_feed(session.vt,text,text.utf8.count) }
        func delivery() throws -> TerminalTaskDelivery {
            try XCTUnwrap(TerminalTaskDelivery(session:session,tool:.custom,remote:true,text:"inspect"))
        }
        pump()
        XCTAssertNil(TerminalTaskDelivery(session:session,tool:.custom,remote:false,text:"inspect"))
        XCTAssertNil(TerminalTaskDelivery(session:session,tool:.custom,remote:true,text:"bad\rinput"))
        for invalid in ["draft","\r\nAllow this action?\r\n› ","\r\nHTTP 429\r\n› "] {
            display(prompt+invalid)
            XCTAssertEqual(try delivery().advance(session),.stopped)
        }
        display(prompt)
        let first=try delivery()
        XCTAssertEqual(first.advance(session),.pasted)
        pump()
        display(prompt+"inspect")
        XCTAssertEqual(first.advance(session),.submitted)
        XCTAssertEqual(first.advance(session),.stopped)
        pump()
        display(prompt)
        let second=try delivery()
        XCTAssertEqual(second.advance(session),.pasted)
        pump()
        display(prompt+"inspect")
        hb_session_write(session.sess,"x",1)
        XCTAssertEqual(second.advance(session),.stopped)
        pump()
        display(prompt)
        let third=try delivery()
        XCTAssertEqual(third.advance(session),.pasted)
        pump()
        display(prompt+"wrong")
        XCTAssertEqual(third.advance(session),.stopped)
    }

    func testReadOnlyScreenRecognition() {
        for (text,state) in [("Allow this action?",AgentScreenState.permission),("Esc to interrupt",.working),
                            ("›",.prompt),("请求过于频繁",.limited),("上下文已满",.contextFull),
                            ("任务已完成",.completed),("echo 429",.unknown),
                            ("Allow this action?\n›",.prompt),("HTTP 429\nEsc to cancel",.working)] {
            XCTAssertEqual(AgentScreenState.detect(text),state)
        }
    }
}

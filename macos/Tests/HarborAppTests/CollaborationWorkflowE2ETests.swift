import AppKit
import Darwin
import HarborFrameTestSupport
import HarborNetworkTestSupport
@testable import HarborKit
import CHarbor
import XCTest
@testable import Harbor

#if DEBUG
/// One uninterrupted four-member delivery over a single workspace, one Board and one isolated
/// Python project.
///
/// A (developer), B (standby) and D (adjudicator) are real Claude Code CLI processes inside Harbor
/// PTYs. C runs a fresh CLI for each owner-confirmed SSH review. The fixture supplies loopback
/// model responses, owner actions and local idle events. CLI tools write the files and post
/// results. The harness independently checks the files, tests and Board state.
///
/// Required environment: HARBOR_TEST_CLAUDE, HARBOR_TEST_SSH_CLAUDE, HARBOR_TEST_EXECUTABLE.
final class CollaborationWorkflowE2ETests:AppControllerTestCase {
    // MARK: Project fixtures

    private enum Fixture {
        static let sourceV1="""
        \"""Path normalization helpers.\"""


        def normalize_path(path):
            parts = [part for part in path.split("/") if part not in ("", ".")]
            if not parts:
                return ""
            normalized = "/".join(parts)
            return normalized
        """
        static let sourceV2="""
        \"""Path normalization helpers.\"""


        def normalize_path(path):
            parts = [part for part in path.split("/") if part not in ("", ".")]
            if not parts:
                return ""
            normalized = "/".join(parts)
            if path.endswith("/"):
                normalized += "/"
            return normalized
        """
        static let sourceV3="""
        \"""Path normalization helpers.\"""


        def normalize_path(path):
            if not isinstance(path, str):
                raise TypeError("normalize_path expects a str")
            parts = [part for part in path.split("/") if part not in ("", ".")]
            if not parts:
                return ""
            normalized = "/".join(parts)
            if path.endswith("/"):
                normalized += "/"
            return normalized
        """
        static let testsV1="""
        \"""Acceptance tests for normalize_path.\"""
        import unittest

        from normalize_path import normalize_path


        class NormalizePathTest(unittest.TestCase):
            def test_collapses_repeated_separators(self):
                self.assertEqual(normalize_path("a//b"), "a/b")

            def test_drops_dot_segments(self):
                self.assertEqual(normalize_path("a/./b"), "a/b")

            def test_keeps_trailing_separator(self):
                self.assertEqual(normalize_path("a/b/"), "a/b/")


        if __name__ == "__main__":
            unittest.main()
        """
        static let testsV2="""
        \"""Acceptance tests for normalize_path.\"""
        import unittest

        from normalize_path import normalize_path


        class NormalizePathTest(unittest.TestCase):
            def test_collapses_repeated_separators(self):
                self.assertEqual(normalize_path("a//b"), "a/b")

            def test_drops_dot_segments(self):
                self.assertEqual(normalize_path("a/./b"), "a/b")

            def test_keeps_trailing_separator(self):
                self.assertEqual(normalize_path("a/b/"), "a/b/")


        class NormalizePathTypeTest(unittest.TestCase):
            def test_rejects_non_string(self):
                with self.assertRaises(TypeError):
                    normalize_path(None)


        if __name__ == "__main__":
            unittest.main()
        """
        static let acceptance="normalize_path keeps a trailing separator and raises TypeError for non-string input."
        static let goal="Ship normalize_path in a small Python project with unittest coverage."
        static let humanReason="Owner ruling: deliver the documented TypeError contract and cover it in the unittest."
    }

    // MARK: Mock provider plumbing

    struct ToolOutcome {
        let identifier:String?,content:String,isError:Bool
    }
    struct TurnContext {
        let lane:String,prompt:String,step:Int,results:[ToolOutcome]
    }
    enum LaneReply {
        case text(String),bash(id:String,command:String),tool(id:String,name:String,input:[String:Any])
        case rateLimited,abort(String)
    }

    /// One scripted member conversation. Every scripted stage is keyed by the `tool_use_id` the
    /// fixture issued, so a request that arrives twice, in a different order, or carrying extra
    /// messages can never make a stage read the wrong tool result. Several Board turns share one
    /// live CLI conversation: the anchor is the latest Harbor notice, so earlier work is excluded.
    final class MockLane {
        let tag:String
        var onTurn:((TurnContext)->LaneReply)?
        /// First unrecoverable fixture diagnosis. The test stops as soon as one appears instead of
        /// burning another timeout on a conversation that can no longer make progress.
        private(set) var aborts:[String]=[]
        private var storedTurns=0
        private let gate=NSLock(),log:(String)->Void
        private var server:LoopbackHTTPServer!
        init(tag:String,log:@escaping (String)->Void) { self.tag=tag; self.log=log }
        var turns:Int { gate.lock(); defer { gate.unlock() }; return storedTurns }
        var firstAbort:String? { gate.lock(); defer { gate.unlock() }; return aborts.first }
        func note(_ reason:String) {
            gate.lock(); defer { gate.unlock() }
            if aborts.count < 3 { aborts.append(reason) }
        }
        var baseURL:String { server.baseURL }
        func start() throws {
            server=try LoopbackHTTPServer { [weak self] request in self?.respond(request) ?? LoopbackHTTPServer.Response(status:503) }
        }
        func stop() { server?.stop() }
        static func context(_ messages:[[String:Any]],lane:String)->TurnContext {
            func spoken(_ message:[String:Any])->[String] {
                guard message["role"] as? String == "user" else { return [] }
                if let text=message["content"] as? String { return [text] }
                return ((message["content"] as? [[String:Any]]) ?? []).compactMap {
                    $0["type"] as? String == "text" ? $0["text"] as? String : nil
                }
            }
            var prompt="",results:[ToolOutcome]=[]
            for message in messages {
                let words=spoken(message)
                if let notice=words.last(where:{
                    $0.contains("Current Harbor assignment") || $0.hasPrefix("Harbor assignment ") || $0.hasPrefix("Harbor message ")
                }) {
                    prompt=notice
                    results.removeAll()
                }
                if prompt.isEmpty { prompt=words.last ?? "" }
                for block in (message["content"] as? [[String:Any]]) ?? [] where block["type"] as? String == "tool_result" {
                    let nested=(block["content"] as? [[String:Any]])?.compactMap { $0["text"] as? String }.joined(separator:"\n")
                    results.append(.init(identifier:block["tool_use_id"] as? String,
                                         content:(block["content"] as? String) ?? nested ?? "",
                                         isError:(block["is_error"] as? Bool) == true))
                }
            }
            return TurnContext(lane:lane,prompt:prompt,step:results.count,results:results)
        }
        private func respond(_ request:LoopbackHTTPServer.Request)->LoopbackHTTPServer.Response {
            guard request.path.hasPrefix("/v1/messages") else { return .init(status:404) }
            guard let object=try? JSONSerialization.jsonObject(with:request.body),let json=object as? [String:Any],
                  let messages=json["messages"] as? [[String:Any]] else { return .init(status:400) }
            gate.lock(); let index=storedTurns; storedTurns += 1; gate.unlock()
            if index > 50 {
                note("Exceeded expected tool calls for lane "+tag)
                return .init(status:400)
            }
            let context=Self.context(messages,lane:tag)
            let results=context.results
            guard let reply=onTurn?(context) else { return .init(status:501) }
            let described:String
            switch reply {
            case .text(let value): described="text "+String(value.prefix(60))
            case .bash(let id,let command): described="bash "+id+" "+String(command.prefix(80))
            case .tool(let id,let name,_): described="tool "+id+" "+name
            case .rateLimited: described="structured 429"
            case .abort(let reason): described="abort "+String(reason.prefix(160))
            }
            let failing=results.filter { $0.isError }.count
            log(tag+" turn="+String(index)+" step="+String(context.step)+" errors="+String(failing)+" -> "+described)
            switch reply {
            case .abort(let reason):
                note(reason)
                return .init(status:400,json:"{\"type\":\"error\",\"error\":{\"type\":\"invalid_request_error\",\"message\":\"Harbor fixture aborted this turn\"}}")
            case .rateLimited:
                return .init(status:429,json:"{\"type\":\"error\",\"error\":{\"type\":\"rate_limit_error\",\"message\":\"Rate limit exceeded\"}}",
                             headers:["x-should-retry":"false"])
            case .text(let value):
                guard let body=WorkflowSSE.stream(WorkflowSSE.text(value)) else { return .init(status:500) }
                return .init(headers:["Content-Type":"text/event-stream"],body:body)
            case .bash(let id,let command):
                guard let blocks=WorkflowSSE.tool(id:id,name:"Bash",input:["command":command]),
                      let body=WorkflowSSE.stream(blocks) else { return .init(status:500) }
                return .init(headers:["Content-Type":"text/event-stream"],body:body)
            case .tool(let id,let name,let input):
                guard let blocks=WorkflowSSE.tool(id:id,name:name,input:input),
                      let body=WorkflowSSE.stream(blocks) else { return .init(status:500) }
                return .init(headers:["Content-Type":"text/event-stream"],body:body)
            }
        }
    }

    // MARK: State

    private var previous:NSApplicationDelegate?,app:App!
    private var root:URL!,project:URL!,tools:URL!,evidence:URL!
    private var sshHome:URL?,workspace:CollaborationWorkspace!
    private var sshSource:WsTab?,sshTab:SSHTab?
    private var sshFixture:UnsafeMutableRawPointer?,vaultIDs:[String]=[]
    private var remoteHelperURL:URL?
    private let developer=UUID(),standby=UUID(),adjudicator=UUID(),deliveryWork=UUID(),reviewWork=UUID()
    private var reviewer=UUID()
    private var lanes:[String:MockLane]=[:]
    private var leaves:[String:AgentTermTab]=[:],attachments:[UUID:BoardLocalRuntime.Attachment]=[:]
    private var pasteboard:NSPasteboard!
    private var trustTimer:Timer?,trusted:[String]=[]
    private var report:[String]=[],reportLock=NSLock()
    /// Facts the fixture observed inside a CLI tool result (digests, verdicts). Written from the
    /// loopback handler thread and read from the main thread, so every access takes the lock.
    private var facts:[String:String]=[:]
    private var canonicalProject=""
        private var remoteClient="",lastTrace="",lastTicketTrace="",lastIdlePulse=0.0

    override func setUpWithError() throws {
        try super.setUpWithError(); previous=NSApp.delegate
        app=App(); app.win=MainWindow(startServices:false); NSApp.delegate=app
        root=URL(fileURLWithPath:"/private/tmp/hb-workflow-"+UUID().uuidString)
        let manager=FileManager.default
        try manager.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        project=root.appendingPathComponent("project")
        tools=root.appendingPathComponent("tools")
        evidence=root.appendingPathComponent("evidence")
        for directory in [project!,tools!,evidence!] {
            try manager.createDirectory(at:directory,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        }
        canonicalProject=try XCTUnwrap(realpath(project.path,nil).map { pointer in defer { free(pointer) }; return String(cString:pointer) })
        app.win.setContentSize(.init(width:1400,height:900)); app.win.makeKeyAndOrderFront(nil)
    }
    override func tearDownWithError() throws {
        trustTimer?.invalidate(); trustTimer=nil
        lanes.values.forEach { $0.stop() }; lanes.removeAll()
        app.mainWindows.forEach { window in window.tabs.forEach { $0.kill() }; window.close() }
        pasteboard?.releaseGlobally()
        if let fixture=sshFixture { hb_test_sshd_stop(fixture); sshFixture=nil }
        vaultIDs.forEach { Vault.shared.delete($0) }; vaultIDs=[]
        if let home=sshHome { try? FileManager.default.removeItem(at:home) }
        NSApp.delegate=previous; app=nil
        try? FileManager.default.removeItem(at:root)
        try super.tearDownWithError()
    }

    // MARK: Small helpers

    private func pump() {
        RunLoop.main.run(until:Date(timeIntervalSinceNow:0.05)); app.win.contentView?.layoutSubtreeIfNeeded()
        traceState()
    }
    /// Records every input-state transition the Board sees, so a stalled dispatch is diagnosable
    /// from the run log alone.
    private func traceState() {
        guard let snapshot=workspace?.board.snapshot,workspace != nil else { return }
        var pieces:[String]=[]
        for (tag,id) in [("A",developer),("B",standby),("D",adjudicator),("C",reviewer)] {
            let state=snapshot.availability[id]
            pieces.append(tag+":"+(state?.input.rawValue ?? "-")+(state?.agentVerified == true ? "" : "!ver") +
                ((state?.cooldown.active(at:Date()) ?? false) ? "+cool":""))
        }
        pieces.append("tickets="+snapshot.engine.runs.values.flatMap(\.tickets).map { prefix($0.memberID) }.description)
        let line=pieces.joined(separator:" ")
        if line != lastTrace { lastTrace=line; record("state "+line) }
        // One member holding two live tickets across rounds is a different failure than nobody being
        // eligible, so the exact ticket set is traced whenever it moves.
        var held:[String]=[]
        for run in snapshot.engine.runs.values {
            for ticket in run.tickets {
                let work=String((snapshot.engine.graph.work(ticket.workID)?.name ?? "?").prefix(8))
                held.append(String(ticket.memberID.uuidString.prefix(4))+"/r"+String(ticket.round)+" in "+work)
            }
        }
        let signature=held.sorted().joined(separator:",")
        if signature != lastTicketTrace {
            lastTicketTrace=signature
            record("tickets now ["+signature+"]")
        }
    }
    private func descendants(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(descendants) }
    private func find<T:NSView>(_ id:String,in view:NSView,as type:T.Type=T.self) throws -> T {
        try XCTUnwrap(descendants(view).first { $0.accessibilityIdentifier() == id } as? T,id)
    }
    private func press(_ id:String) throws {
        let button:NSButton=try find(id,in:workspace.view); button.performClick(nil); pump()
    }
    private func record(_ line:String) {
        reportLock.lock(); defer { reportLock.unlock() }
        report.append(line); print("E2E| "+line); fflush(stdout)
    }
    private func remember(_ key:String,_ value:String) {
        reportLock.lock(); defer { reportLock.unlock() }
        facts[key]=value
    }
    private func recall(_ key:String)throws->String {
        reportLock.lock(); defer { reportLock.unlock() }
        guard let value=facts[key] else { throw fail("the fixture never recorded "+key+" :: "+diagnostics()) }
        return value
    }
    /// A check message read back out of the Board itself, never from fixture memory.
    private func checkMessage(work:UUID,_ sender:UUID,round:Int)throws->BoardMessage {
        guard let message=board.snapshot.messages.first(where:{
            $0.workID == work && $0.sender == sender && $0.round == round && ($0.kind == .check || $0.kind == .deliver)
        }) else { throw fail("member "+prefix(sender)+" posted no round "+String(round)+" result on "+prefix(work)+" :: "+diagnostics()) }
        return message
    }
    private func run(_ path:String,_ arguments:[String],at directory:URL? = nil) throws -> (status:Int32,output:String) {
        let task=Process(),pipe=Pipe()
        task.executableURL=URL(fileURLWithPath:path); task.arguments=arguments
        task.standardOutput=pipe; task.standardError=pipe; task.currentDirectoryURL=directory
        try task.run(); task.waitUntilExit()
        return (task.terminationStatus,String(decoding:pipe.fileHandleForReading.readDataToEndOfFile(),as:UTF8.self))
    }
    private func digest(_ name:String)throws->String {
        let result=try run("/usr/bin/shasum",["-a","256",project.appendingPathComponent(name).path])
        try require(result.status == 0,"digest of "+name+" to succeed: "+result.output)
        return String(result.output.split(separator:" ").first ?? "")
    }
    // MARK: Fail-fast evidence checks
    //
    // Every step of this workflow is a hard requirement: a step that did not happen stops the test
    // immediately (tearDown still runs) instead of letting later phases pile up timeouts and
    // meaningless follow-up assertions on top of a state that can no longer succeed.

    private func fail(_ message:String)->Error {
        let screens=screenshots()
        if !screens.isEmpty { record(screens) }
        record(dispatchProbe())
        let line=String(message.replacingOccurrences(of:"\n",with:" ").prefix(2000))
        record("FAIL "+line)
        return E2EFailure(line)
    }
    /// Re-evaluates, per local member, every precondition the workspace checks before it types an
    /// assignment into a terminal. A notice that never arrives fails exactly one of these, and without
    /// the breakdown the only symptom is a ticket nobody ever worked.
    private func dispatchProbe()->String {
        var pieces:[String]=[]
        let tags=[developer:"A",standby:"B",adjudicator:"D"]
        for (tag,leaf) in leaves.sorted(by:{ $0.key < $1.key }) {
            guard let id=tags.first(where:{ $1 == tag })?.key else { continue }
            let attachment=workspace.localRuntime.attachments[id]
            let observation=leaf.session?.foregroundAgentProcess
            let state=board.snapshot.availability[id]
            let generation=leaf.session.map { hb_session_input_generation($0.sess) } ?? 0
            var sampled="no-process"
            if let observation,let hook=leaf.claudeHook {
                sampled=hook.sample(observation,inputGeneration:generation)?.input.rawValue ?? "unbound"
            }
            var item=tag+": alive="+String(leaf.session?.alive ?? false)
            item += " attached="+(attachment == nil ? "no" : "yes")
            item += " foreground="+(observation == nil ? "none" : prefix(observation!.identity))
            item += " board="+(state?.processIdentity.map { prefix($0) } ?? "nil")
            item += " hook="+sampled
            item += " paused="+(state?.paused ?? false).description
            item += " cooling="+(state?.cooldown.active(at:Date()) ?? false).description
            // An owner-confirmed ticket is deliberately never announced over the terminal, so a ticket
            // that carries that flag explains a member that was never told to work.
            let live=board.snapshot.engine.runs.values.flatMap(\.tickets).filter { $0.memberID == id }
            let held=live.map { ticket in
                var label="r"+String(ticket.round)+"#"+prefix(ticket.id)
                label += " oc="+(ticket.ownerConfirmed ?? false).description
                // A ticket is taken back the moment the member's process identity stops matching it, so
                // the two identities have to be comparable in the same line.
                label += " on="+String(ticket.processIdentity.uuidString.prefix(4))
                return label
            }
            item += " tickets="+held.joined(separator:",")
            // Ask the Board directly what it would offer this member with no history at all. That tells
            // "the Board has nothing to say" apart from "it already said this and will not say it again".
            if let process=state?.processIdentity {
                let offered=(try? board.notice(member:id,process:process,manual:true,alreadySent:[],at:Date())) ?? nil
                var shape="nil"
                if case .task(let work,let issued)?=offered {
                    shape="task#"+prefix(issued)+"/"+prefix(work)
                } else if case .message(let message)?=offered { shape="message#"+prefix(message) }
                else if offered != nil { shape="introduction" }
                item += " wouldOffer="+shape
            }
            pieces.append(item)
        }
        return "probe "+pieces.joined(separator:" | ")
    }
    /// What each member's terminal actually shows. An assignment can fail to reach the CLI in three
    /// different places — never pasted, pasted but never submitted, submitted and ignored — and only the
    /// screen tells them apart.
    private func screenshots()->String {
        var pieces:[String]=[]
        for (tag,leaf) in leaves.sorted(by:{ $0.key < $1.key }) {
            guard leaf.session?.alive == true,let vt=leaf.session?.vt else { continue }
            var rows:Int32=0,cols:Int32=0,text=""
            hb_vt_lock(vt); hb_vt_size(vt,&rows,&cols)
            for row in 0..<rows {
                if let line=hb_vt_get_text(vt,row,0,row,max(cols-1,0),false) { text += String(cString:line); free(line) }
                text += "\n"
            }
            hb_vt_unlock(vt)
            let visible=text.split(separator:"\n").filter { !$0.trimmingCharacters(in:.whitespaces).isEmpty }
            pieces.append(tag+"["+String(visible.suffix(4).joined(separator:" | ").suffix(240))+"]")
        }
        return pieces.isEmpty ? "" : "screens "+pieces.joined(separator:" ")
    }
    private func require(_ condition:Bool,_ what:String)throws {
        if !condition { throw fail("missing "+what+" :: "+diagnostics()) }
    }
    private func requireEqual<T:Equatable>(_ actual:T,_ expected:T,_ what:String)throws {
        if actual != expected {
            throw fail("unexpected "+String(describing:actual)+" (want "+String(describing:expected)+"): "+what+" :: "+diagnostics())
        }
    }
    private func need<T>(_ value:T?,_ what:String)throws->T {
        guard let value else { throw fail("missing "+what+" :: "+diagnostics()) }
        return value
    }
    /// The first fixture diagnosis anywhere stops every wait loop.
    private func laneAbort()->String? {
        for tag in lanes.keys.sorted() {
            if let reason=lanes[tag]?.firstAbort { return tag+": "+reason }
        }
        return nil
    }

    /// Finds the tool result of one scripted stage. The `tool_use_id` the fixture issued is
    /// authoritative, so duplicated, reordered or additional tool_result blocks cannot point a
    /// stage at the wrong output; the ordinal is consulted only when a client strips ids.
    private func answered(_ context:TurnContext,_ stage:String,ordinal:Int)->ToolOutcome? {
        if let found=context.results.first(where:{ $0.identifier == stage }) { return found }
        if context.results.contains(where:{ $0.identifier != nil }) { return nil }
        guard ordinal < context.results.count else { return nil }
        return context.results[ordinal]
    }
    private func tail(_ text:String,_ limit:Int=240)->String {
        String(text.split(separator:"\n",omittingEmptySubsequences:true).suffix(4).joined(separator:" / ").prefix(limit))
    }
    /// Ends the conversation with a redacted diagnosis: stage, step, the tool ids the fixture saw,
    /// and a short tool tail — never a prompt body, credential or full file contents.
    private func abort(_ context:TurnContext,_ stage:String,_ why:String)->LaneReply {
        let seen=context.results.compactMap { $0.identifier }
        let ids=context.results.allSatisfy { $0.identifier == nil } ? "stripped" :"present"
        var pieces=["lane "+context.lane,"stage "+stage,"step "+String(context.step),
                    "failures "+String(context.results.filter { $0.isError }.count),
                    "seen ["+seen.joined(separator:",")+"]","ids "+ids,why]
        let digest=boardDigest
        if !digest.isEmpty { pieces.append("board "+digest) }
        return .abort(String(pieces.joined(separator:" ").replacingOccurrences(of:"\n",with:" ").prefix(1400)))
    }
    /// Board-side state only (no AppKit), so the fixture thread can describe what it observed.
    private var boardDigest:String {
        guard let snapshot=workspace?.board.snapshot else { return "" }
        return snapshot.engine.runs.sorted { $0.key.uuidString < $1.key.uuidString }.map { work,run in
            prefix(work)+"="+run.phase.rawValue+"r"+String(run.round)+" tickets="+String(run.tickets.count)
        }.joined(separator:" ")
    }
    /// The scripted stages are only addressable while the client echoes the fixture's `tool_use_id`
    /// back on every result. If it ever rewrites them, each stage would look permanently unanswered,
    /// so the lane reports that instead of looping on the first stage.
    private func idsAreUsable(_ context:TurnContext)->LaneReply? {
        let foreign=context.results.compactMap { $0.identifier }.filter { !isStageID($0) }
        guard !context.results.isEmpty,!foreign.isEmpty else { return nil }
        return abort(context,"ids","the client replaced the fixture's tool_use ids with "+Set(foreign).sorted().joined(separator:","))
    }
    private func isStageID(_ id:String)->Bool {
        ["a1-","a2-","b2-","b3-","c1-","c2-","c3-","d1-","d2-","d3-"].contains { id.hasPrefix($0) }
    }
    /// A stage result the fixture may build on: not empty, and (unless the stage is expected to be
    /// able to fail) not reported as a failed tool call by the CLI. A reviewer's `unittest` run on
    /// a rejected version really does exit non-zero — that is the evidence, not an error.
    private func usable(_ context:TurnContext,_ stage:String,_ outcome:ToolOutcome,succeeds:Bool = true)->LaneReply? {
        if outcome.content.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {
            return abort(context,stage,"the tool returned no output")
        }
        if succeeds,outcome.isError {
            return abort(context,stage,"the CLI reported this tool call as failed: "+tail(outcome.content))
        }
        return nil
    }

    /// Writes a script the member's own CLI will execute and returns the exact Bash command the
    /// provider may ask for (relative inside the checkout, absolute over SSH).
    private func writeScript(_ name:String,_ body:String,absolute:Bool = false)->String {
        let url=tools.appendingPathComponent(name)
        try? ("#!/bin/sh\n"+body+"\n").write(to:url,atomically:true,encoding:.utf8)
        try? FileManager.default.setAttributes([.posixPermissions:0o755],ofItemAtPath:url.path)
        return absolute ? "sh "+url.path : "sh ../tools/"+name
    }
    /// Feeds the documented idle edge into the product's own hook intake, then syncs.
    ///
    /// Automatic dispatch may only be triggered by an idle edge (an idle member is the entry ticket and
    /// the state lives three seconds), while a headless Claude Code does not reliably emit its
    /// `idle_prompt` notification: every CLI did so once after starting and then stopped after a turn
    /// with tool calls. This uses the same intake the real hook posts to, exactly as the repository's
    /// existing interactive tests do, so the scheduling contract stays the product's own — task content,
    /// the member's real run, the Board/engine decision and the posted result are untouched.
    private func pulseLocalIdle() {
        guard ProcessInfo.processInfo.systemUptime - lastIdlePulse >= 3 else { return }
        lastIdlePulse = ProcessInfo.processInfo.systemUptime
        for terminal in leaves.values.sorted(by:{ $0.memberID.uuidString < $1.memberID.uuidString }) {
            // Hook intake accepts one identity and revokes itself on a foreign session, so the replay
            // has to carry the fingerprint that member's real SessionStart established. A member whose
            // notice paste is still awaiting its Return is left alone: an event in that window cancels
            // the Return and strands the notice in the input box.
            guard let hook = terminal.claudeHook, !hook.pasteInFlight, let bound = hook.boundIdentity,
                  let session = terminal.session, let process = session.foregroundAgentProcess else { continue }
            // A real idle notification arrives long after a turn ended. Injecting the edge while the CLI
            // is still settling hands it a paste it will drop, and the Board has already written the
            // notice off as delivered — so wait out the settling window before claiming the member waits
            // for input.
            if let completed = hook.sample(process,inputGeneration:hb_session_input_generation(session.sess))?.completedAt,
               Date().timeIntervalSince(completed) < 3 { continue }
            hook.receive(.init(session:bound.session,kind:.idle),pid:bound.pid,birth:bound.birth)
        }
        workspace.synchronizeLocalRuntime()
    }
    /// Waits for a real state transition. A lane that gave up, or a `bail` condition (a remote CLI that
    /// already exited), stops the wait immediately because the outcome is already known.
    private func settle(_ seconds:TimeInterval,_ what:String,_ bail:()->String? = { nil },_ condition:()->Bool)throws {
        let deadline=Date(timeIntervalSinceNow:seconds)
        while !condition(),Date()<deadline {
            pump()
            // The transition may have landed while pumping, so never give up on a step that passed.
            if condition() { break }
            pulseLocalIdle()
            if let reason=laneAbort() { throw fail("the fixture gave up while waiting for "+what+" — "+reason) }
            if let reason=bail() { throw fail("no progress possible while waiting for "+what+" — "+reason) }
        }
        try require(condition(),what)
    }
    private func waitUntil(_ seconds:TimeInterval,_ what:String,_ condition:()->Bool)throws {
        try settle(seconds,what,{ nil },condition)
    }
    private func waitUntil(_ seconds:TimeInterval,_ what:String,_ bail:@escaping ()->String?,_ condition:()->Bool)throws {
        try settle(seconds,what,bail,condition)
    }
    /// True once that member really posted a result for the round.
    private func hasResult(_ work:UUID,_ member:UUID,round:Int)->Bool {
        board.snapshot.messages.contains { $0.workID == work && $0.sender == member && $0.round == round }
    }
    /// A remote review CLI that already exited without posting its result will never post one, so
    /// its own exit note is reported instead of waiting out another timeout.
    private func remoteStall(_ round:Int)->String? {
        guard let home=sshHome else { return nil }
        // One reviewer process serves every round, so there is one log; the per-round notes are what
        // say whether this round's turn ever came back.
        let log=(try? String(contentsOf:home.appendingPathComponent("runner-"+String(round)+".log"),encoding:.utf8)) ?? ""
        let crash=(try? String(contentsOf:home.appendingPathComponent("ccrash.done"),encoding:.utf8))?
            .trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let note=(try? String(contentsOf:home.appendingPathComponent("c"+String(round)+".done"),encoding:.utf8))?
            .trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        // A runner that never even started its CLI leaves only a traceback behind.
        let started:Bool = !note.isEmpty || !crash.isEmpty || log.contains("Traceback")
        guard started else { return nil }
        if hasResult(reviewWork,reviewer,round:round) { return nil }
        noteReviewState("when the round "+String(round)+" remote CLI came back without a check")
        let tools=(try? String(contentsOf:home.appendingPathComponent("c"+String(round)+".tools"),encoding:.utf8))?
            .trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let said=(try? String(contentsOf:home.appendingPathComponent("c"+String(round)+".result"),encoding:.utf8))?
            .trimmingCharacters(in:.whitespacesAndNewlines) ?? ""
        let how=[note,crash].filter{ !$0.isEmpty }.joined(separator:" / ")
        let ran=tools.split(separator:"\n").joined(separator:" | ")
        var reason="the round "+String(round)+" remote CLI finished ("+(how.isEmpty ? "runner traceback" :how)+")"
        reason += " without posting a check"
        reason += " :: ran=["+String(ran.suffix(400))+"]"
        reason += " :: said="+tail(said,200)
        reason += " :: "+tail(log,200)
        let hook=(try? String(contentsOf:home.appendingPathComponent("hook.log"),encoding:.utf8)) ?? ""
        return reason + " :: hook="+tail(hook,400)
    }
    private func diagnostics()->String {
        guard let snapshot=workspace?.board.snapshot else { return "no board" }
        var parts:[String]=[]
        for id in snapshot.engine.graph.works.map(\.id) {
            guard let run=snapshot.engine.runs[id] else { continue }
            let tickets=run.tickets.map { ticketLabel($0) }.joined(separator:",")
            let reason=run.humanReason.map { String(describing:$0) } ?? "-"
            let name=snapshot.engine.graph.work(id)?.name ?? "?"
            var workState=name+"="+run.phase.rawValue+" r"+String(run.round)
            workState += " reason="+reason
            workState += " tickets="+tickets
            parts.append(workState)
        }
        for member in snapshot.engine.graph.members {
            let state=snapshot.availability[member.id]
            let input=state?.input.rawValue ?? "nil"
            let cooling=state?.cooldown.active(at:Date()) ?? false
            parts.append(member.name+" conn="+String(state?.connected ?? false)+" ver="+String(state?.agentVerified ?? false) +
                " hello="+String(state?.contractAcknowledged ?? false)+" in="+input+" cool="+String(cooling))
        }
        parts.append("turns="+lanes.keys.sorted().map { $0+":"+String(lanes[$0]?.turns ?? 0) }.joined(separator:","))
        parts.append("ssh alive="+String(sshTab?.session?.alive ?? false))
        if let home=sshHome,let logs=(try? FileManager.default.contentsOfDirectory(atPath:home.path)) {
            parts.append("ssh files="+logs.filter { $0.hasPrefix("c") || $0.hasPrefix("runner") }.sorted().joined(separator:","))
        }
        return parts.joined(separator:" | ")
    }
    private func prefix(_ id:UUID)->String { String(id.uuidString.prefix(4)) }
    private var board:CollaborationBoard { workspace.board }
    private func runFor(_ work:UUID)->CollaborationEngine.Run? { board.snapshot.engine.runs[work] }
    /// Snapshots the review work. "The ticket was never issued" and "the ticket disappeared under us"
    /// need different fixes, so the log has to say which of the two the Board actually did.
    private func noteReviewState(_ when:String) {
        guard let run=runFor(reviewWork) else { record("review state "+when+": no run on the engine") ; return }
        let tickets=run.tickets.map { ticketLabel($0) }.joined(separator:",")
        let voted=run.verdicts.map { lower($0.memberID)+":"+String(describing:$0.verdict) }.joined(separator:",")
        record("review state "+when+": phase="+String(describing:run.phase)+" round="+String(run.round) +
               " tickets=["+tickets+"] verdicts=["+voted+"]")
    }
    private func member(_ id:UUID)->CollaborationGraph.Member {
        try! XCTUnwrap(board.snapshot.engine.graph.members.first { $0.id == id })
    }
    private func lower(_ id:UUID)->String { id.uuidString.lowercased() }
    /// A ticket that only shows a truncated UUID is useless in a log: say who holds it and for which
    /// round, because "the reviewer never checked" and "the adjudicator never checked" are different bugs.
    private func ticketLabel(_ ticket:CollaborationEngine.Ticket)->String {
        let name=board.snapshot.engine.graph.members.first { $0.id == ticket.memberID }?.name ?? "?"
        return "["+name+"#"+prefix(ticket.id)+" r"+String(ticket.round)+"]"
    }

    // MARK: Board/CLI parsing

    private func ticket(in prompt:String)->UUID? {
        guard !prompt.hasPrefix("<session>"),let found=prompt.range(of:"Harbor assignment ", options:.backwards) else { return nil }
        return UUID(uuidString:String(prompt[found.upperBound...].prefix(36)))
    }
    private struct TicketPlace { let work:UUID,round:Int,member:UUID }
    private func locate(_ id:UUID)->TicketPlace? {
        for (work,run) in board.snapshot.engine.runs {
            if let found=run.tickets.first(where:{ $0.id == id }) ?? run.dispatched?.first(where:{ $0.id == id }) {
                return .init(work:work,round:found.round,member:found.memberID)
            }
            for record in run.history where record.dispatched?.contains(where:{ $0.id == id }) == true {
                let found=record.dispatched!.first { $0.id == id }!
                return .init(work:work,round:found.round,member:found.memberID)
            }
        }
        return nil
    }
    private func decodeReply(_ content:String)->BoardRPCReply? {
        let decoder=JSONDecoder(); decoder.dateDecodingStrategy = .secondsSince1970
        for line in content.components(separatedBy:"\n").reversed() {
            let trimmed=line.trimmingCharacters(in:.whitespaces)
            guard trimmed.hasPrefix("{"),let reply=try? decoder.decode(BoardRPCReply.self,from:Data(trimmed.utf8)) else { continue }
            return reply
        }
        return nil
    }
    private func deliverableDigests(_ output:String)->(source:String,tests:String)? {
        var found:[String:String]=[:]
        for line in output.split(separator:"\n") {
            let parts=line.split(separator:" ")
            guard parts.count >= 2,parts[0].count == 64 else { continue }
            let name=String(parts[1]).split(separator:"/").last.map(String.init) ?? String(parts[1])
            found[name]=String(parts[0])
        }
        guard let source=found["normalize_path.py"],let tests=found["test_normalize_path.py"] else { return nil }
        return (source,tests)
    }
    /// The CLI Read tool prefixes every line with a padded line number and a tab. Anything without
    /// that prefix is not file content (a trailing notice, for instance), and the numbering has to
    /// increase or the listing was not a real read of the file.
    private func readListing(_ output:String)->[String]? {
        var lines:[String]=[],previous=0
        for line in output.components(separatedBy:"\n") {
            guard let tab=line.firstIndex(of:"\t"),
                  let number=Int(line[line.startIndex..<tab].trimmingCharacters(in:.whitespaces)),number > previous else { continue }
            previous=number
            lines.append(String(line[line.index(after:tab)...]))
        }
        guard !lines.isEmpty else { return nil }
        return lines.filter { !$0.trimmingCharacters(in:.whitespaces).isEmpty }
    }
    /// Compares what the CLI really read with a fixture, ignoring blank-line formatting.
    private func readMatches(_ output:String,_ fixture:String)->Bool {
        let want=fixture.components(separatedBy:"\n").filter { !$0.trimmingCharacters(in:.whitespaces).isEmpty }
        return readListing(output) == want
    }
    private func firstMatch(_ text:String,_ pattern:String)->String? {
        guard let expression=try? NSRegularExpression(pattern:pattern) else { return nil }
        let range=NSRange(location:0,length:text.count)
        guard let found=expression.firstMatch(in:text,range:range),found.numberOfRanges > 1 else { return nil }
        return Range(found.range(at:1),in:text).map { String(text[$0]) }
    }
    /// The remote CLI receives its assignment through the `claude-prompt` hook, which appends the
    /// full task JSON (including the ready-made Board post draft) to the user prompt.
    private func remoteTask(in prompt:String)->[String:Any]? {
        let marker="Current Harbor assignment (JSON): "
        guard let found=prompt.range(of:marker) else { return nil }
        let line=String(prompt[found.upperBound...]).components(separatedBy:"\n").first ?? ""
        return (try? JSONSerialization.jsonObject(with:Data(line.utf8))) as? [String:Any]
    }
    private func remoteTicket(in prompt:String)->(ticket:UUID,round:Int,work:UUID)? {
        guard let task=remoteTask(in:prompt),let ticket=task["ticket"] as? [String:Any],
              let id=UUID(uuidString:(ticket["id"] as? String ?? "").uppercased()),
              let work=UUID(uuidString:(ticket["workID"] as? String ?? "").uppercased()),
              let round=ticket["round"] as? Int else { return nil }
        return (id,round,work)
    }
    private func remotePending(_ task:[String:Any])->[UUID] {
        ((task["pendingInputIDs"] as? [String]) ?? []).compactMap { UUID(uuidString:$0.uppercased()) }
    }
    /// Builds the Board post the remote CLI will submit on stdin: the Board's own draft restricted
    /// to the ticket it issued, with the summary, verdict and evidence taken from real output.
    private func remotePostJSON(task:[String:Any],summary:String,verdict:String,evidence:[String],extra:[UUID])->String? {
        guard let delivery=task["delivery"] as? [String:Any],
              var post=delivery["stdin"] as? [String:Any],
              let ticket=task["ticket"] as? [String:Any],
              (post["ticketID"] as? String)?.uppercased() == (ticket["id"] as? String ?? "").uppercased() else { return nil }
        var recipients=((post["recipients"] as? [String]) ?? []).compactMap { $0.uppercased() }
        for id in extra where !recipients.contains(lower(id).uppercased()) { recipients.append(lower(id).uppercased()) }
        post["summary"]=String(summary.prefix(190))
        post["result"]=verdict
        post["recipients"]=recipients
        post["audience"]="members"
        post["evidence"]=evidence.map { item -> [String:String] in
            let split=item.firstIndex(of:":").map { (String(item[item.startIndex..<$0]),String(item[item.index(after:$0)...])) } ?? ("document",item)
            return ["kind":split.0,"location":split.1]
        }
        guard JSONSerialization.isValidJSONObject(post),
              let data=try? JSONSerialization.data(withJSONObject:post,options:.sortedKeys) else { return nil }
        let json=String(decoding:data,as:UTF8.self)
        guard !json.contains("HB_POST_EOF") else { return nil }
        return json
    }

    // MARK: Lane replies
    //
    // Every scripted stage is issued under a unique `tool_use_id` and is looked up by that id, so a
    // request that arrives twice, arrives in a different order, or carries extra tool results can
    // neither skip a stage nor make it read somebody else's output. A stage whose tool result is
    // missing, empty or reported as failed ends the lane with a diagnosis (`abort`) instead of a
    // bare refusal, and the test stops on the first diagnosis anywhere.

    /// Deterministic Board message ids. A replayed CLI request then re-posts the byte-identical
    /// message, which the Board deduplicates, instead of inventing a second delivery.
    private func postID(_ seed:String)->UUID {
        var hash=UInt64(0xcbf29ce484222325)
        for byte in seed.utf8 { hash=(hash ^ UInt64(byte)) &* 0x100000001b3 }
        return UUID(uuidString:"00000000-0000-4000-8000-"+String(format:"%012llx",hash & 0xFFFFFFFFFFFF).lowercased()) ?? UUID()
    }

    private func developerTurn(_ context:TurnContext)->LaneReply {
        guard let id=ticket(in:context.prompt),let place=locate(id),place.work == deliveryWork else {
            return .text(context.results.isEmpty ? "Ready for Harbor assignments." : "Nothing further for me.")
        }
        guard place.member == developer else {
            // The round already moved to the standby member, so A must not touch the checkout again.
            return .text("Noted; the standby member holds this round.")
        }
        if let unusable=idsAreUsable(context) { return unusable }
        // Only rounds 1 and 2 can ever reach A: the structured 429 in round 2 keeps it behind a
        // cooldown that outlives the run, which is what hands round 3 to the standby member.
        switch place.round {
        case 1: return developFirstVersion(context,ticket:id)
        case 2: return loseRoundTwoToARateLimit(context,ticket:id)
        default: return abort(context,"a-task","A was handed round "+String(place.round)+" while it should still be cooling down")
        }
    }

    /// Round 1: read the ticket over the member's own Board channel, write both deliverables with
    /// the real Write tool, digest them with the real shell and deliver the digests.
    private func developFirstVersion(_ context:TurnContext,ticket:UUID)->LaneReply {
        guard let task=answered(context,"a1-task",ordinal:0) else {
            return .bash(id:"a1-task",command:"./board-A task "+lower(deliveryWork))
        }
        if let broken=usable(context,"a1-task",task) { return broken }
        guard let reply=decodeReply(task.content),reply.ok,reply.task?.ticket?.id == ticket,
              reply.task?.assignment.memberID == developer else {
            return abort(context,"a1-task","the Board task reply does not describe this ticket for A: "+tail(task.content))
        }
        record("A read the round 1 ticket over its own Board channel (goal: "+String(reply.task?.workspaceGoal.prefix(48) ?? "?")+")")
        guard let source=answered(context,"a1-source",ordinal:1) else {
            return .tool(id:"a1-source",name:"Write",
                         input:["file_path":canonicalProject+"/normalize_path.py","content":Fixture.sourceV1])
        }
        if let broken=usable(context,"a1-source",source) { return broken }
        guard source.content.contains("normalize_path.py") else {
            return abort(context,"a1-source","the Write tool did not confirm the source path: "+tail(source.content))
        }
        guard let tests=answered(context,"a1-tests",ordinal:2) else {
            return .tool(id:"a1-tests",name:"Write",
                         input:["file_path":canonicalProject+"/test_normalize_path.py","content":Fixture.testsV1])
        }
        if let broken=usable(context,"a1-tests",tests) { return broken }
        guard tests.content.contains("test_normalize_path.py") else {
            return abort(context,"a1-tests","the Write tool did not confirm the unittest path: "+tail(tests.content))
        }
        guard let digest=answered(context,"a1-digest",ordinal:3) else {
            return .bash(id:"a1-digest",command:"shasum -a 256 normalize_path.py test_normalize_path.py")
        }
        if let broken=usable(context,"a1-digest",digest) { return broken }
        guard let digests=deliverableDigests(digest.content) else {
            return abort(context,"a1-digest","the digest output names neither deliverable: "+tail(digest.content))
        }
        remember("digest-v1",digests.source); remember("tests-v1",digests.tests)
        record("A wrote the first version with the CLI Write tool; normalize_path.py sha256="+digests.source)
        guard let delivered=answered(context,"a1-deliver",ordinal:4) else {
            return .bash(id:"a1-deliver",command:postScript("hb-A1-deliver.sh",client:helper(developer).path,work:deliveryWork,
                round:1,ticket:ticket,kind:"deliver",summary:"v1 sha256="+String(digests.source.prefix(16)) +
                " tests sha256="+String(digests.tests.prefix(16)),to:[reviewer,adjudicator],seed:"a1"))
        }
        guard decodeReply(delivered.content)?.message?.id != nil else {
            return abort(context,"a1-deliver","the Board refused the round 1 delivery: "+tail(delivered.content))
        }
        return .text("First version delivered and recorded on the Board.")
    }

    /// Round 2: A really reads the repair ticket, including the reviewer evidence, and only then
    /// hits the structured 429 that releases the ticket for the standby member.
    private func loseRoundTwoToARateLimit(_ context:TurnContext,ticket:UUID)->LaneReply {
        guard let task=answered(context,"a2-task",ordinal:0) else {
            return .bash(id:"a2-task",command:"./board-A task "+lower(deliveryWork))
        }
        if let broken=usable(context,"a2-task",task) { return broken }
        guard let reply=decodeReply(task.content),reply.ok,reply.task?.ticket?.id == ticket,
              reply.task?.repairMessageIDs?.isEmpty == false else {
            return abort(context,"a2-task","the round 2 repair ticket carries no reviewer evidence: "+tail(task.content))
        }
        record("A opened the round 2 repair ticket containing the reviewer failure evidence, then hit a real structured 429")
        return .rateLimited
    }

    private func standbyTurn(_ context:TurnContext)->LaneReply {
        guard let id=ticket(in:context.prompt),let place=locate(id),place.work == deliveryWork else {
            return .text("Noted; no project change requested from me.")
        }
        guard place.member == standby else { return .text("Noted; the implementer still holds this round.") }
        if let unusable=idsAreUsable(context) { return unusable }
        switch place.round {
        case 2: return repairSecondRound(context,ticket:id)
        case 3: return deliverAdjudicated(context,ticket:id)
        default: return abort(context,"b-task","the standby member was handed an unexpected round "+String(place.round))
        }
    }

    /// Round 2: take the released ticket, read + ack the real failure evidence, read A's bytes,
    /// fix the trailing separator and deliver.
    private func repairSecondRound(_ context:TurnContext,ticket:UUID)->LaneReply {
        guard let task=answered(context,"b2-task",ordinal:0) else {
            return .bash(id:"b2-task",command:"./board-B task "+lower(deliveryWork))
        }
        if let broken=usable(context,"b2-task",task) { return broken }
        guard let reply=decodeReply(task.content),reply.ok,reply.task?.ticket?.id == ticket,
              let feedback=reply.task?.repairMessageIDs?.first,let pending=reply.task?.pendingInputIDs,
              !pending.isEmpty,pending.allSatisfy({ reply.task?.repairMessageIDs?.contains($0) == true }) else {
            return abort(context,"b2-task","the round 2 ticket does not expose the reviewer evidence: "+tail(task.content))
        }
        remember("b2-evidence",lower(feedback))
        record("B took over round 2 and must read reviewer evidence "+lower(feedback))
        guard let read=answered(context,"b2-read",ordinal:1) else {
            return .bash(id:"b2-read",command:readScript("hb-B2-read.sh",standby,pending,deliveryWork))
        }
        if let broken=usable(context,"b2-read",read) { return broken }
        guard let after=decodeReply(read.content),after.ok,after.task?.pendingInputIDs == [],
              after.task?.ticket?.id == ticket else {
            return abort(context,"b2-read","the evidence did not drain after read/ack: "+tail(read.content))
        }
        guard let source=answered(context,"b2-read-source",ordinal:2) else {
            return .tool(id:"b2-read-source",name:"Read",input:["file_path":canonicalProject+"/normalize_path.py"])
        }
        if let broken=usable(context,"b2-read-source",source) { return broken }
        guard readMatches(source.content,Fixture.sourceV1) else {
            return abort(context,"b2-read-source","the checkout does not hold A's first version any more: "+tail(source.content))
        }
        record("B read A's real first-version bytes through the CLI Read tool before repairing")
        guard let fixed=answered(context,"b2-fix",ordinal:3) else {
            return .tool(id:"b2-fix",name:"Write",
                         input:["file_path":canonicalProject+"/normalize_path.py","content":Fixture.sourceV2])
        }
        if let broken=usable(context,"b2-fix",fixed) { return broken }
        guard fixed.content.contains("normalize_path.py") else {
            return abort(context,"b2-fix","the Write tool did not confirm the repair: "+tail(fixed.content))
        }
        guard let digest=answered(context,"b2-digest",ordinal:4) else {
            return .bash(id:"b2-digest",command:"shasum -a 256 normalize_path.py test_normalize_path.py")
        }
        if let broken=usable(context,"b2-digest",digest) { return broken }
        guard let digests=deliverableDigests(digest.content) else {
            return abort(context,"b2-digest","the digest output names neither deliverable: "+tail(digest.content))
        }
        remember("digest-v2",digests.source)
        record("B fixed the trailing separator with the CLI Write tool; normalize_path.py sha256="+digests.source)
        guard let delivered=answered(context,"b2-deliver",ordinal:5) else {
            return .bash(id:"b2-deliver",command:postScript("hb-B2-deliver.sh",client:helper(standby).path,work:deliveryWork,
                round:2,ticket:ticket,kind:"deliver",summary:"v2 trailing separator fixed sha256="+String(digests.source.prefix(16)),
                to:[reviewer,adjudicator],seed:"b2"))
        }
        guard decodeReply(delivered.content)?.message?.id != nil else {
            return abort(context,"b2-deliver","the Board refused the round 2 delivery: "+tail(delivered.content))
        }
        return .text("Round 2 delivered for re-check.")
    }

    /// Round 3: the adjudicated contract, carried to B together with the owner's shared reason.
    private func deliverAdjudicated(_ context:TurnContext,ticket:UUID)->LaneReply {
        guard let task=answered(context,"b3-task",ordinal:0) else {
            return .bash(id:"b3-task",command:"./board-B task "+lower(deliveryWork))
        }
        if let broken=usable(context,"b3-task",task) { return broken }
        guard let reply=decodeReply(task.content),reply.ok,reply.task?.ticket?.id == ticket,
              reply.task?.ownerRepairReason == Fixture.humanReason,let feedback=reply.task?.repairMessageIDs?.first,
              let pending=reply.task?.pendingInputIDs,!pending.isEmpty else {
            return abort(context,"b3-task","the round 3 ticket lacks the owner's shared adjudication: "+tail(task.content))
        }
        record("B round 3 carries the owner's shared adjudication reason plus evidence "+lower(feedback))
        guard let read=answered(context,"b3-read",ordinal:1) else {
            return .bash(id:"b3-read",command:readScript("hb-B3-read.sh",standby,pending,deliveryWork))
        }
        if let broken=usable(context,"b3-read",read) { return broken }
        guard let after=decodeReply(read.content),after.ok,after.task?.pendingInputIDs == [] else {
            return abort(context,"b3-read","the adjudication evidence did not drain after read/ack: "+tail(read.content))
        }
        guard let source=answered(context,"b3-read-source",ordinal:2) else {
            return .tool(id:"b3-read-source",name:"Read",input:["file_path":canonicalProject+"/normalize_path.py"])
        }
        if let broken=usable(context,"b3-read-source",source) { return broken }
        guard readMatches(source.content,Fixture.sourceV2) else {
            return abort(context,"b3-read-source","the checkout does not hold the round 2 bytes any more: "+tail(source.content))
        }
        guard let fixed=answered(context,"b3-fix",ordinal:3) else {
            return .tool(id:"b3-fix",name:"Write",
                         input:["file_path":canonicalProject+"/normalize_path.py","content":Fixture.sourceV3])
        }
        if let broken=usable(context,"b3-fix",fixed) { return broken }
        guard fixed.content.contains("normalize_path.py") else {
            return abort(context,"b3-fix","the Write tool did not confirm the contract change: "+tail(fixed.content))
        }
        guard let tests=answered(context,"b3-read-tests",ordinal:4) else {
            return .tool(id:"b3-read-tests",name:"Read",input:["file_path":canonicalProject+"/test_normalize_path.py"])
        }
        if let broken=usable(context,"b3-read-tests",tests) { return broken }
        guard readMatches(tests.content,Fixture.testsV1) else {
            return abort(context,"b3-read-tests","the unittest file is not the round 1 version any more: "+tail(tests.content))
        }
        guard let extended=answered(context,"b3-fix-tests",ordinal:5) else {
            return .tool(id:"b3-fix-tests",name:"Write",
                         input:["file_path":canonicalProject+"/test_normalize_path.py","content":Fixture.testsV2])
        }
        if let broken=usable(context,"b3-fix-tests",extended) { return broken }
        guard extended.content.contains("test_normalize_path.py") else {
            return abort(context,"b3-fix-tests","the Write tool did not confirm the new test: "+tail(extended.content))
        }
        guard let digest=answered(context,"b3-digest",ordinal:6) else {
            return .bash(id:"b3-digest",command:"shasum -a 256 normalize_path.py test_normalize_path.py")
        }
        if let broken=usable(context,"b3-digest",digest) { return broken }
        guard let digests=deliverableDigests(digest.content) else {
            return abort(context,"b3-digest","the digest output names neither deliverable: "+tail(digest.content))
        }
        remember("digest-v3",digests.source); remember("tests-v3",digests.tests)
        record("B delivered the adjudicated final change; normalize_path.py sha256="+digests.source +
               " tests sha256="+digests.tests)
        guard let delivered=answered(context,"b3-deliver",ordinal:7) else {
            return .bash(id:"b3-deliver",command:postScript("hb-B3-deliver.sh",client:helper(standby).path,work:deliveryWork,
                round:3,ticket:ticket,kind:"deliver",summary:"v3 TypeError contract sha256="+String(digests.source.prefix(16)) +
                " tests sha256="+String(digests.tests.prefix(16)),to:[reviewer,adjudicator],seed:"b3"))
        }
        guard decodeReply(delivered.content)?.message?.id != nil else {
            return abort(context,"b3-deliver","the Board refused the round 3 delivery: "+tail(delivered.content))
        }
        return .text("Final delivery posted; nothing else pending.")
    }

    /// The reviewer runs over SSH. Every verdict is computed from the real `python3 -m unittest`
    /// output its own Bash tool returned inside the shared checkout.
    private func reviewerTurn(_ context:TurnContext)->LaneReply {
        guard let place=remoteTicket(in:context.prompt),place.work == reviewWork,
              let task=remoteTask(in:context.prompt) else {
            return .text("No Harbor assignment is available on this channel.")
        }
        if let unusable=idsAreUsable(context) { return unusable }
        let round=place.round,pending=remotePending(task)
        var ordinal=0
        if !pending.isEmpty {
            let stage="c\(round)-read"
            guard let read=answered(context,stage,ordinal:ordinal) else {
                record("C"+String(round)+" reads and acknowledges "+String(pending.count)+" pending Board message(s) over SSH")
                return .bash(id:stage,command:writeScript("hb-C"+String(round)+"-read.sh",
                    remoteReadBody(pending:pending,work:reviewWork),absolute:true))
            }
            if let broken=usable(context,stage,read) { return broken }
            ordinal += 1
        }
        let tested="c\(round)-test"
        guard let test=answered(context,tested,ordinal:ordinal) else {
            return .bash(id:tested,command:unittestScript(round))
        }
        if let broken=usable(context,tested,test) { return broken }
        guard test.content.contains("Ran "),let exit=firstMatch(test.content,#"unittest_exit=([0-9]+)"#).flatMap(Int.init) else {
            return abort(context,tested,"the unittest run produced no usable report: "+tail(test.content))
        }
        let ran=firstMatch(test.content,#"Ran ([0-9]+) test"#) ?? "?"
        let failed=test.content.contains("FAILED") || exit != 0
        var summary="C"+String(round)+" unittest exit="+String(exit)+" ran="+String(ran)
        var evidence=["document:C"+String(round)+"-unittest.log#output"]
        var verdict="pass"
        if failed {
            verdict="fail"
            summary += " failing="+(firstMatch(test.content,#"FAIL: ([^ ]+)"#) ?? "unknown")
            evidence.append("code:"+(firstMatch(test.content,#"(test_[^(]+\.py):([0-9]+)"#) ?? "test_normalize_path.py:1"))
        }
        summary += " verdict="+verdict
        let stage="c\(round)-check"
        guard let json=remotePostJSON(task:task,summary:summary,verdict:verdict,evidence:evidence,
                                     extra:[developer,standby,adjudicator]) else {
            return abort(context,stage,"the Board's own post draft is unusable for this ticket")
        }
        guard let posted=answered(context,stage,ordinal:ordinal+1) else {
            remember("c"+String(round)+"-verdict",verdict)
            record("C"+String(round)+" real unittest "+(failed ? "failed with exit "+String(exit)+"; posted the raw log" :
                   "passed with exit "+String(exit)+" in "+canonicalProject))
            return .bash(id:stage,command:checkScript(round,json:json))
        }
        if let broken=usable(context,stage,posted) { return broken }
        guard decodeReply(posted.content)?.message?.id != nil else {
            return abort(context,stage,"the Board refused the check over SSH: "+tail(posted.content))
        }
        record("C"+String(round)+" posted its check over the owner-confirmed SSH Board channel")
        return .text("Check recorded on the Board.")
    }

    /// The adjudicator is local: it re-runs the project tests *and* probes the documented
    /// acceptance contract, so it can legitimately disagree with a purely green test run.
    private func adjudicatorTurn(_ context:TurnContext)->LaneReply {
        guard let id=ticket(in:context.prompt),let place=locate(id),place.work == reviewWork else {
            return .text("Noted; the review verdict stands.")
        }
        guard place.member == adjudicator else { return .text("Noted; the reviewer owns this pass.") }
        if let unusable=idsAreUsable(context) { return unusable }
        let round=place.round
        var ordinal=0
        let taskStage="d\(round)-task"
        guard let task=answered(context,taskStage,ordinal:ordinal) else {
            return .bash(id:taskStage,command:"./board-D task "+lower(reviewWork))
        }
        if let broken=usable(context,taskStage,task) { return broken }
        guard let reply=decodeReply(task.content),reply.ok,reply.task?.ticket?.id == id else {
            return abort(context,taskStage,"the Board task reply does not describe this review ticket: "+tail(task.content))
        }
        ordinal += 1
        let pending=reply.task?.pendingInputIDs ?? []
        if !pending.isEmpty {
            let stage="d\(round)-read"
            guard let read=answered(context,stage,ordinal:ordinal) else {
                return .bash(id:stage,command:readScript("hb-D"+String(round)+"-read.sh",adjudicator,pending,reviewWork))
            }
            if let broken=usable(context,stage,read) { return broken }
            ordinal += 1
        }
        let tested="d\(round)-unittest"
        guard let tests=answered(context,tested,ordinal:ordinal) else {
            return .bash(id:tested,command:"python3 -m unittest -v")
        }
        if let broken=usable(context,tested,tests,succeeds:false) { return broken }
        guard tests.content.contains("Ran ") else {
            return abort(context,tested,"the project unittest produced no report: "+tail(tests.content))
        }
        ordinal += 1
        let probeStage="d\(round)-guard"
        guard let probe=answered(context,probeStage,ordinal:ordinal) else {
            return .bash(id:probeStage,command:guardScript(round))
        }
        if let broken=usable(context,probeStage,probe) { return broken }
        guard probe.content.contains("GUARD=") else {
            return abort(context,probeStage,"the acceptance probe printed no verdict: "+tail(probe.content))
        }
        ordinal += 1
        let green=tests.content.contains("OK") && !tests.content.contains("FAILED")
        let accepted=green && probe.content.contains("GUARD=ok")
        let ran=firstMatch(tests.content,#"Ran ([0-9]+) test"#) ?? "?"
        var evidence=["document:D"+String(round)+"-guard.log#output"]
        if !accepted { evidence.append("code:normalize_path.py:4") }
        let stage="d\(round)-check"
        guard let check=answered(context,stage,ordinal:ordinal) else {
            record("D"+String(round)+" independent probe: unittest green="+String(green) +
                   " guard="+(accepted ? "ok":"missing"))
            return .bash(id:stage,command:postScript("hb-D"+String(round)+"-check.sh",client:helper(adjudicator).path,
                work:reviewWork,round:round,ticket:id,kind:"check",
                summary:"D"+String(round)+" ran="+String(ran)+" unittest="+String(green)+" guard="+String(accepted),
                result:accepted ? "pass":"fail",evidence:evidence,to:[developer,standby,reviewer],seed:"d"+String(round)))
        }
        if let broken=usable(context,stage,check) { return broken }
        guard decodeReply(check.content)?.message?.id != nil else {
            return abort(context,stage,"the Board refused the adjudication verdict: "+tail(check.content))
        }
        remember("d"+String(round)+"-verdict",accepted ? "pass":"fail")
        return .text("Adjudication verdict posted.")
    }

    private func helper(_ id:UUID)->URL { try! XCTUnwrap(attachments[id]?.helper) }

    /// `read` then `ack` then a fresh `task`, so the CLI can see the pending list really drain. The
    /// body lives in a script file because the member's allow-list only permits the exact
    /// `sh ../tools/<name>` command; a multi-line inline command would raise a permission prompt.
    private func readScript(_ name:String,_ memberID:UUID,_ messages:[UUID],_ work:UUID)->String {
        let path=helper(memberID).path
        var body="set -e\n"
        for message in messages {
            body+="'"+path+"' read "+lower(message)+"\n'"+path+"' ack "+lower(message)+"\n"
        }
        return writeScript(name,body+"'"+path+"' task "+lower(work)+"\n")
    }
    private func remoteReadBody(pending:[UUID],work:UUID)->String {
        let client="\"$HARBOR_SSH_BOARD_PYTHON\" -I \"$HARBOR_SSH_BOARD_CLIENT\" --socket \"$HARBOR_SSH_BOARD_SOCKET\""
        var body="set -e\n"
        for id in pending {
            body += client+" read "+lower(id)+"\n"+client+" ack "+lower(id)+"\n"
        }
        return body+client+" task "+lower(work)+"\n"
    }
    /// Runs the real project unittest inside the shared checkout and keeps the raw log as evidence.
    private func unittestScript(_ round:Int)->String {
        let log=evidence.appendingPathComponent("C"+String(round)+"-unittest.log").path
        let body="cd '"+canonicalProject+"' || exit 2\n" +
            "python3 -m unittest -v > '"+log+"' 2>&1\n" +
            "code=$?\nprintf 'unittest_exit=%s\\n' \"$code\" >> '"+log+"'\ncat '"+log+"'"
        return writeScript("hb-C"+String(round)+"-test.sh",body,absolute:true)
    }
    private func checkScript(_ round:Int,json:String)->String {
        let client="\"$HARBOR_SSH_BOARD_PYTHON\" -I \"$HARBOR_SSH_BOARD_CLIENT\" --socket \"$HARBOR_SSH_BOARD_SOCKET\" post"
        return writeScript("hb-C"+String(round)+"-check.sh",
                           "cat <<'HB_POST_EOF' | "+client+"\n"+json+"\nHB_POST_EOF",absolute:true)
    }
    /// The probe is the acceptance contract, not the tests: only a `TypeError` counts as covered, so
    /// any other exception type (an `AttributeError` on `None.split`, for instance) is a missing
    /// contract rather than a satisfied one, and the probe itself must still exit cleanly.
    private func guardScript(_ round:Int)->String {
        let log=evidence.appendingPathComponent("D"+String(round)+"-guard.log").path
        let probe="import normalize_path\n" +
            "try:\n    normalize_path.normalize_path(None)\nexcept TypeError:\n    print('GUARD=ok')\n" +
            "except Exception as error:\n    print('GUARD=missing '+type(error).__name__)\n" +
            "else:\n    print('GUARD=missing')\n"
        let body="cd '"+canonicalProject+"' || exit 2\n" +
            "python3 -c "+probe.singleQuoteEscaped()+" > '"+log+"' 2>&1\ncat '"+log+"'"
        return writeScript("hb-D"+String(round)+"-guard.sh",body)
    }
    /// Writes the exact Board post the member's own CLI will execute. The message id is derived
    /// from `seed`, so a replayed request re-posts the identical message instead of adding one.
    private func postScript(_ name:String,client:String,work:UUID,round:Int,ticket:UUID,kind:String,summary:String,
                            result:String?=nil,evidence:[String]=[],to:[UUID],seed:String)->String {
        var command="exec '"+client+"' post --id "+lower(postID(seed))+" --work "+lower(work)+" --round "+String(round) +
            " --kind "+kind+" --ticket "+lower(ticket)+" --summary '"+summary+"'"
        if let result { command += " --result "+result }
        for item in evidence { command += " --evidence "+item }
        if !to.isEmpty { command += " --to "+to.map { lower($0) }.joined(separator:",") }
        return writeScript(name,command)
    }

    // MARK: Workspace setup

    private func openWorkspace(_ harbor:URL)throws {
        let tab=WsTab(leaf:WorkspacePickerTab()); app.win.appendTransferredTab(tab)
        workspace=try tab.enableCollaboration(directory:root,helperExecutable:harbor)
        pump()
        pasteboard=NSPasteboard.withUniqueName()
        workspace.commandPasteboard=pasteboard
        record("workspace channel "+lower(board.snapshot.engine.graph.id)+" root "+root.path)
    }
    private func addLocalMembers() throws {
        workspace.change { graph in
            graph.goal=Fixture.goal
            // The preset scenario already assigns its own members, so the works have to go in the
            // same edit or the graph would validate against members that no longer exist.
            graph.works=[]; graph.edges=[]
            graph.members=[.init(id:self.developer,name:"A developer",tool:.claude),
                           .init(id:self.standby,name:"B standby",tool:.claude),
                           .init(id:self.adjudicator,name:"D adjudicator",tool:.claude)]
        }
        pump()
        try requireEqual(board.snapshot.engine.graph.members.map(\.id),[developer,standby,adjudicator],
                         "the local members to be accepted into the graph")
        try require(board.snapshot.engine.graph.works.isEmpty,"the preset works to make room for this scenario")
    }
    private func addWorks() throws {
        workspace.change { graph in
            var delivery=CollaborationGraph.Work(id:self.deliveryWork,name:"normalize_path delivery",kind:.execution)
            delivery.goal=Fixture.goal; delivery.deliverable="normalize_path.py plus unittest coverage"
            delivery.acceptance=Fixture.acceptance; delivery.concurrency=1
            delivery.assignments=[.init(memberID:self.developer,role:.backend,prompt:"Implement normalize_path with the CLI and deliver a file digest."),
                                  .init(memberID:self.standby,role:.backend,prompt:"Standby implementer; repair what the reviewers reject and deliver the digest.")]
            var review=CollaborationGraph.Work(id:self.reviewWork,name:"Independent acceptance review",kind:.review)
            review.goal=Fixture.goal; review.acceptance=Fixture.acceptance
            // Both judges must be able to hold a ticket in the same round, or the second one could
            // never start until the first submitted and the two verdicts would not be independent.
            review.concurrency=2
            review.assignments=[.init(memberID:self.reviewer,role:.testing,prompt:"Run the project unittest in the checkout and report the real result."),
                                .init(memberID:self.adjudicator,role:.adjudication,prompt:"Verify the documented acceptance contract, not only the tests.")]
            review.policy = .unanimous; review.reworkTarget=self.deliveryWork
            graph.works=[delivery,review]
            graph.edges=[.init(from:self.deliveryWork,to:self.reviewWork)]
        }
        pump()
        try requireEqual(board.snapshot.engine.graph.works.count,2,"the two works to be accepted")
        try requireEqual(Set(board.snapshot.engine.graph.members.map(\.id)),
                         Set([developer,standby,adjudicator,reviewer]),"the graph members to include C")
    }
    private func prepareLaunch(_ id:UUID,_ tag:String,_ allowed:[String]) throws {
        let home=root.appendingPathComponent("home-"+tag)
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        try JSONSerialization.data(withJSONObject:["hasCompletedOnboarding":true,"theme":"dark"])
            .write(to:home.appendingPathComponent(".claude.json"))
        let cli=try XCTUnwrap(ProcessInfo.processInfo.environment["HARBOR_TEST_CLAUDE"])
        let script="""
        #!/bin/sh
        exec /usr/bin/env -i HOME='\(home.path)' CLAUDE_CONFIG_DIR='\(home.path)' TERM=xterm-256color SHELL=/bin/bash \
          PATH=/usr/bin:/bin CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1 \
          ANTHROPIC_BASE_URL='\(lanes[tag]!.baseURL)' ANTHROPIC_AUTH_TOKEN=local-fixture \
          '\(cli.replacingOccurrences(of:"'",with:"'\\''"))' "$@"
        """
        try script.write(to:home.appendingPathComponent("claude"),atomically:true,encoding:.utf8)
        try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:home.appendingPathComponent("claude").path)
        workspace.change { graph in
            guard let index=graph.members.firstIndex(where:{ $0.id == id }) else { throw CollaborationError.invalidGraph }
            graph.members[index].tool = .claude
            graph.members[index].launch.directory=self.canonicalProject
            graph.members[index].launch.modelID="claude-sonnet-4-6"
            // Long enough that the round 2 rate limit keeps A out of the rest of the run, which is
            // the point of the standby takeover, and short enough to stay a plausible provider reply.
            graph.members[index].launch.estimatedCooldownSeconds=1800
            graph.members[index].launch.customArguments=["--setting-sources","","--tools","Bash,Read,Write","--allowedTools"] +
                allowed+["--","Say ready "+tag]
            graph.members[index].launch.variables=[.init(key:"PATH",value:home.path)]
        }
    }
    private func launch(_ id:UUID,_ tag:String) throws {
        let tab=try workspace.launchLocalMember(id)
        let leaf=try need(tab.ws.focusedLeaf as? AgentTermTab,"the "+tag+" agent terminal")
        leaves[tag]=leaf
        try waitUntil(30,"a Board attachment for "+tag) { self.workspace.localRuntime.attachments[id] != nil }
        let attachment=try need(workspace.localRuntime.attachments[id],"the "+tag+" Board attachment")
        attachments[id]=attachment
        let link=project.appendingPathComponent("board-"+tag)
        try? FileManager.default.removeItem(at:link)
        try FileManager.default.createSymbolicLink(at:link,withDestinationURL:attachment.helper)
        let hello=try run(attachment.helper.path,["hello"])
        try requireEqual(hello.status,Int32(0),"member "+tag+" to confirm its Board contract: "+hello.output)
        try waitUntil(200,"the "+tag+" CLI to report idle") { [weak self] in
            guard let self else { return false }
            return self.board.snapshot.availability[id]?.agentVerified == true && self.board.snapshot.availability[id]?.input == .idle
        }
        let identity=try need(board.snapshot.availability[id]?.processIdentity,"the "+tag+" process identity")
        record("member "+tag+" pid="+String(leaf.session?.foregroundAgentProcess?.pid ?? -1) +
               " process identity="+identity.uuidString.lowercased())
    }
    /// The owner confirms each CLI's workspace trust prompt exactly once per member, the way a
    /// person watching the tab would; nothing is typed into the prompt automatically.
    private func startTrustConfirmation() {
        let timer=Timer(timeInterval:0.2,repeats:true) { [weak self] _ in self?.confirmTrustPrompts() }
        trustTimer=timer; RunLoop.main.add(timer,forMode:.common)
    }
    private func confirmTrustPrompts() {
        for (tag,leaf) in leaves.sorted(by:{ $0.key < $1.key }) where !trusted.contains(tag) {
            guard let session=leaf.session,session.alive,let value=leaf.term?.accessibilityValue() as? String else { continue }
            let prompt=value.filter { !$0.isWhitespace }
            guard prompt.contains("Accessingworkspace:"+canonicalProject),
                  prompt.contains("Yes,Itrustthisfolder"),prompt.contains("Entertoconfirm") else { continue }
            trusted.append(tag)
            hb_session_write(session.sess,"\r",1)
            record("owner confirmed the workspace trust prompt in member "+tag+"'s PTY")
        }
    }

    // MARK: SSH member harness (real SSH session, human-confirmed Board channel)

    private func connectSSH() throws {
        let home=URL(fileURLWithPath:"/tmp/hb-board-"+UUID().uuidString)
        try FileManager.default.createDirectory(at:home,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
        sshHome=home
        let library=home.appendingPathComponent(".local/lib/harbor")
        try FileManager.default.createDirectory(at:library,withIntermediateDirectories:true)
        let repo=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let shared=repo.appendingPathComponent("remote/harbor_board.py")
        try FileManager.default.copyItem(at:shared,to:library.appendingPathComponent("board_impl.py"))
        // The copy this member runs records what its prompt hook decided. The Board can see that a
        // ticket exists but not what the CLI was told, so "no ticket" and "the hook said no" would
        // otherwise be indistinguishable from the Mac side.
        let board=try String(contentsOf:shared,encoding:.utf8)
        let spying="""
        _real_stdout = sys.stdout
        if "claude-prompt" in sys.argv:
            class _Tee:
                def __init__(self, a, b): self.a, self.b = a, b
                def write(self, x):
                    self.a.write(x); self.b.write(x); self.b.flush(); return len(x)
                def flush(self): self.a.flush(); self.b.flush()
            try:
                sys.stdout = _Tee(_real_stdout, open(os.path.expanduser("~/hook.log"), "a"))
            except OSError:
                pass

        if __name__ == "__main__":
        """
        try board.replacingOccurrences(of:"if __name__ == \"__main__\":",with:spying)
            .write(to:library.appendingPathComponent("board_impl.py"),atomically:true,encoding:.utf8)
        // The wrapper only dies when the test raises the marker, which is how the Board channel
        // is interrupted while the SSH session and the CLI inside it stay alive.
        let wrapper="""
        import os, runpy, sys, threading, time
        def watch():
            while not os.path.exists(os.path.expanduser("~/exit-helper")):
                time.sleep(0.05)
            os._exit(1)
        if sys.argv[1:] == ["--stdio"]:
            threading.Thread(target=watch,daemon=True).start()
        runpy.run_path(os.path.join(os.path.dirname(__file__), "board_impl.py"),run_name="__main__")
        """
        try wrapper.write(to:library.appendingPathComponent("harbor_board.py"),atomically:true,encoding:.utf8)
        remoteHelperURL=library.appendingPathComponent("harbor_board.py")
        var status:Int32=0
        guard let fixture=hb_test_sshd_start_home(&status,home.path) else {
            throw XCTSkip("Isolated sshd unavailable: "+String(status))
        }
        sshFixture=fixture
        var options=hb_ssh_opts(); hb_test_sshd_options(fixture,&options)
        let key=try XCTUnwrap(hb_obj_new("key")),host=try XCTUnwrap(hb_obj_new("host")),known=try XCTUnwrap(hb_obj_new("known"))
        defer { hb_obj_free(key); hb_obj_free(host); hb_obj_free(known) }
        hb_obj_set_str(key,"name","Workflow SSH fixture"); hb_obj_set_str(key,"kind","ed25519")
        XCTAssertEqual(hb_vault_create_key(Vault.shared.vault,key,options.target.privkey,nil),HB_OK)
        hb_obj_set_str(host,"name","C reviewer SSH"); hb_obj_set_str(host,"proto","ssh")
        hb_obj_set_str(host,"address",options.target.host); hb_obj_set_str(host,"user",options.target.user)
        hb_obj_set_int(host,"port",Int64(options.target.port)); hb_obj_set_str(host,"auth","key")
        hb_obj_set_str(host,"key_id",hb_obj_id(key))
        XCTAssertEqual(hb_vault_put(Vault.shared.vault,host),HB_OK)
        let knownLine=String(cString:try XCTUnwrap(options.known_lines?[0]))
        hb_obj_set_str(known,"line",knownLine); XCTAssertEqual(hb_vault_put(Vault.shared.vault,known),HB_OK)
        vaultIDs=[hb_obj_id(host).str,hb_obj_id(key).str,hb_obj_id(known).str]
        app.win.openSSH(hostId:vaultIDs[0],quickTarget:nil,title:"C reviewer SSH")
        let source=try XCTUnwrap(app.win.tabs.last as? WsTab),ssh=try XCTUnwrap(source.ws.focusedLeaf as? SSHTab)
        sshSource=source; sshTab=ssh
        try waitUntil(30,"the isolated SSH session to be verified") {
            ssh.onboarding == nil && !ssh.conn.verifiedEndpointIdentity.isEmpty
        }
        let cli=try XCTUnwrap(ProcessInfo.processInfo.environment["HARBOR_TEST_SSH_CLAUDE"])
        try cli.write(to:home.appendingPathComponent("cli-path"),atomically:true,encoding:.utf8)
        try remoteRunner().write(to:home.appendingPathComponent("runner.py"),atomically:true,encoding:.utf8)
        record("SSH session verified into a fresh remote home "+home.path)
    }
    /// One real `claude` process per review round, driven exactly like the existing SSH Claude
    /// harness: stream-json stdin, hooks from `claude-settings`, real Bash tool execution. The runner
    /// always leaves an exit note behind, even when it fails to start, so the test never waits on a
    /// remote process that is already gone.
    /// The remote reviewer's CLI, kept open for the whole engagement the way a reviewer would leave
    /// their own session running.
    ///
    /// One process serves every round: `~/c.feed` carries one label per line and each label means
    /// "the owner just handed me work, ask the Board for it". Staying alive matters for more than
    /// realism — a CLI that exits reports `ended`, and neither the engine nor an owner confirmation can
    /// hand work to a member whose CLI is gone, so a one-shot reviewer could only ever review once.
    private func remoteRunner()->String {
        let paths=["C1","C2","C3"].flatMap { ["hb-\($0)-read.sh","hb-\($0)-test.sh","hb-\($0)-check.sh"] }
            .map { tools.appendingPathComponent($0).path }
        let allowed=paths.map { "\"Bash(sh \($0))\"" }.joined(separator:",")
        let base=lanes["C"]!.baseURL
        return #"""
        import json, os, pathlib, signal, subprocess, sys
        root=pathlib.Path.home()
        label=sys.argv[1]
        class Late(Exception): pass
        def ring(*_): raise Late()
        def note(name,text):
            (root/name).write_text(" ".join(str(text).split())+"\n")
        try:
            exe=(root/"cli-path").read_text().strip()
            env=dict(HOME=str(root),CLAUDE_CONFIG_DIR=str(root),PATH=os.path.dirname(exe)+":/usr/bin:/bin",
                     CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC="1",ANTHROPIC_API_KEY="local-fixture",
                     ANTHROPIC_BASE_URL="\#(base)")
            args=[exe,"-p",*sys.argv[2:],"--model","claude-sonnet-4-6","--tools","Bash",
                  "--allowedTools",*[\#(allowed)],"--verbose",
                  "--input-format","stream-json","--output-format","stream-json"]
            print("harbor runner args "+json.dumps(args),file=sys.stderr,flush=True)
            status="no-result-event"
            tools=[]
            with subprocess.Popen(args,env=env,cwd="\#(projectPath)",stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,text=True) as child:
                try:
                    signal.signal(signal.SIGALRM,ring)
                    signal.alarm(150)
                    print(json.dumps(dict(type="user",message=dict(role="user",content="Harbor task"))),
                          file=child.stdin,flush=True)
                    child.stdin.close()
                    for line in child.stdout:
                        event=json.loads(line)
                        # Recording which commands the member actually ran is what makes a silent turn
                        # diagnosable; the final text alone cannot say what the CLI was told to do.
                        for block in (event.get("message") or {}).get("content") or []:
                            if isinstance(block,dict) and block.get("type")=="tool_use":
                                tools.append(str((block.get("input") or {}).get("command")
                                                 or block.get("name"))[:200])
                        if event["type"]=="result":
                            status=("error" if event.get("is_error") else "ok")+" subtype="+str(event.get("subtype",""))
                            status += " turns="+str(event.get("num_turns"))+" sess="+str(event.get("session_id"))[-6:]
                            (root/"result.tmp").write_text(str(event.get("result","")))
                            os.replace(root/"result.tmp",root/("c"+label+".result"))
                            break
                finally:
                    signal.alarm(0)
                    (root/("c"+label+".tools")).write_text("\n".join(tools)+"\n")
                    child.terminate()
                    note("c"+label+".done",status+" exit="+str(child.wait(timeout=5)))
        except BaseException as error:
            note("ccrash.done",type(error).__name__+": "+str(error))
            raise
        """#
    }
    private var projectPath:String { canonicalProject }
    private func adoptRemoteMember() throws {
        let source=try XCTUnwrap(sshSource),ssh=try XCTUnwrap(sshTab)
        try press("collaboration-new-member")
        let popup:NSPopUpButton=try find("collaboration-member-binding",in:workspace.view)
        let index=try XCTUnwrap(popup.itemTitles.firstIndex { $0.hasPrefix(source.title+" · ") },
                                "the SSH tab is not offered as a member binding")
        popup.selectItem(at:index); _=popup.sendAction(popup.action,to:popup.target); pump()
        let adopted=try XCTUnwrap(workspace.editor.graph.members.first { $0.binding?.paneID == ssh.wsLeafId },
                                  "popup index "+String(index)+" titles "+popup.itemTitles.description +
                                  " members "+workspace.editor.graph.members.map { $0.name+"="+($0.binding.map { $0.paneID.uuidString } ?? "nil") }.description +
                                  " want "+ssh.wsLeafId.uuidString+" tab "+source.id.uuidString)
        reviewer=adopted.id
        let tool:NSPopUpButton=try find("collaboration-member-tool",in:workspace.view)
        tool.selectItem(withTitle:CollaborationGraph.Tool.claude.rawValue)
        _=tool.sendAction(tool.action,to:tool.target); pump()
        record("adopted the live SSH tab as member C ("+lower(reviewer)+") without touching its shell")
    }
    private func selectMember(_ id:UUID)throws {
        let chip:CollaborationMemberChip=try find("collaboration-member-"+id.uuidString,in:workspace.view)
        chip.onTap?(); pump()
    }
    private func writeRemote(_ text:String) {
        guard let session=sshTab?.session else { return }
        hb_session_write(session.sess,text,text.utf8.count)
    }
    private func connectRemoteBoard() throws {
        try selectMember(reviewer)
        try press("collaboration-ssh-board")
        try waitUntil(25,"the remote Board channel to connect") { self.board.snapshot.availability[self.reviewer]?.connected == true }
        try pasteFreshHello()
        record("owner opened and confirmed the remote Board channel for C")
    }
    /// Re-opens the remote Board channel after its helper died. The owner uses the same toggle, and
    /// if the workspace still believed the old link was alive, the first press only retires it.
    private func reconnectRemoteBoard()throws {
        try selectMember(reviewer)
        var presses=0
        while board.snapshot.availability[reviewer]?.connected != true {
            presses += 1
            try require(presses <= 3,"the remote Board channel to come back after "+String(presses)+" presses")
            try press("collaboration-ssh-board")
            let until=Date(timeIntervalSinceNow:12)
            while board.snapshot.availability[reviewer]?.connected != true,Date()<until {
                if let reason=laneAbort() { throw fail("the fixture gave up while reconnecting the remote channel — "+reason) }
                pump()
            }
        }
    }
    /// Prepares the reviewer's Board channel to receive another owner-confirmed assignment.
    ///
    /// A remote member whose CLI exited reports `ended`, and nothing hands work to a CLI that is gone:
    /// neither the scheduler nor an owner confirmation. Readiness only resets when the attachment itself
    /// is replaced, which is what the owner gets by reconnecting the channel after the remote helper
    /// retires, then proving hello again.
    private func rearmRemoteReviewer(_ round:Int)throws {
        let stop=try need(sshHome,"the remote home").appendingPathComponent("exit-helper")
        try Data().write(to:stop)
        try waitUntil(30,"the round "+String(round)+" remote Board helper to retire") {
            self.board.snapshot.availability[self.reviewer]?.connected != true
        }
        try FileManager.default.removeItem(at:stop)
        try reconnectRemoteBoard()
        try requireEqual(board.snapshot.availability[reviewer]?.contractAcknowledged,false,
                         "the round "+String(round)+" reconnected channel to demand a fresh hello")
        try pasteFreshHello()
        try waitUntil(60,"the remote reviewer's CLI readiness to be claimable again for round "+String(round)) {
            self.board.snapshot.availability[self.reviewer]?.input != .ended
        }
        var readiness="round "+String(round)+": remote Board channel re-attached and hello'd"
        readiness += ", CLI readiness is "+String(describing:board.snapshot.availability[reviewer]?.input)
        record(readiness)
    }
    private func pasteFreshHello() throws {
        let copy:HBtn=try find("collaboration-ssh-copy",in:workspace.view)
        try waitUntil(15,"the remote hello command to become copyable") { copy.isEnabled }
        pasteboard.clearContents(); copy.onTap?()
        let hello=try XCTUnwrap(pasteboard.string(forType:.string))
        remoteClient=String(hello.dropLast(" hello".count))
        writeRemote(hello+"\n")
        try waitUntil(25,"the remote member to re-confirm its Board contract") {
            self.board.snapshot.availability[self.reviewer]?.contractAcknowledged == true
        }
    }
    /// The owner confirms the round ticket, copies the launch command and runs the remote CLI; the
    /// test never types into the remote prompt by itself. The other judge is working in parallel, so
    /// a confirmation can be rejected as stale ("the assignment changed, confirm again") — the owner
    /// simply re-issues it, and nothing proceeds until the ticket really exists in the engine.
    private func assignRemoteCheck(_ round:Int)throws {
        try selectMember(reviewer)
        // A missing owner-confirmation affordance is a real failure, not something to poll away.
        _=try find("collaboration-manual-task",in:workspace.view,as:NSButton.self)
        let deadline=Date(timeIntervalSinceNow:150)
        var issued:CollaborationEngine.Ticket?
        while issued == nil,Date()<deadline {
            pump()
            if let reason=laneAbort() { throw fail("the fixture gave up while confirming round "+String(round)+" — "+reason) }
            guard let sheet=app.win.attachedSheet?.contentView,
                  let confirm=descendants(sheet).first(where:{ $0.accessibilityIdentifier() == "collaboration-confirm-task" }) as? NSButton else {
                try? press("collaboration-manual-task")
                (0..<6).forEach { _ in pump() }
                continue
            }
            pasteboard.clearContents()
            confirm.performClick(nil); pump()
            issued=runFor(reviewWork)?.tickets.first { $0.memberID == reviewer }
        }
        let ticket=try need(issued,"the owner-confirmed round "+String(round)+" review ticket on the engine")
        try requireEqual(ticket.round,round,"the confirmed review ticket round")
        let task=try need(pasteboard.string(forType:.string),"the manual task command on the pasteboard")
        try require(task.hasSuffix(" task "+reviewWork.uuidString),"manual task command "+task)
        noteReviewState("right after the round "+String(round)+" owner confirmation")
        try selectMember(reviewer)
        try press("collaboration-ssh-claude")
        let launch=try need(pasteboard.string(forType:.string),"the remote CLI launch command on the pasteboard")
        try require(launch.contains(" claude-settings "+reviewWork.uuidString),"launch command "+launch)
        // One CLI per owner-confirmed assignment: the documented remote contract starts a fresh session,
        // and its first `Harbor task` prompt is the one the prompt hook answers with the ticket.
        let start="(claude() { python3 -I \"$HOME/runner.py\" "+String(round)+" \"$@\"; }; "+launch +
            ") > \"$HOME/runner-"+String(round)+".log\" 2>&1 &\n"
        writeRemote(start)
        record("round "+String(round)+" review ticket "+lower(ticket.id)+" confirmed by the owner; " +
               "a fresh remote CLI launched over SSH")
    }
    /// The result a member posted for one specific round. A concluded round is archived into the
    /// run history, so both the live round and the archive have to be consulted; guessing from
    /// "whatever results are in the run right now" would read a later round's verdict instead.
    private func roundResult(_ work:UUID,_ member:UUID,round:Int)->CollaborationEngine.Result? {
        guard let run=runFor(work) else { return nil }
        if let archived=run.history.first(where:{ $0.round == round }) {
            return (archived.results+archived.verdicts).first { $0.memberID == member }
        }
        guard run.round == round else { return nil }
        return (run.results+run.verdicts).first { $0.memberID == member }
    }
    private func verdict(_ work:UUID,_ member:UUID,round:Int)->CollaborationEngine.Verdict? {
        roundResult(work,member,round:round)?.verdict
    }
    /// Re-runs hello, drains the queued message, acknowledges it twice and proves the Board
    /// deduplicates, all inside the still-live remote shell.
    private func replayMissedMessages(expected:UUID)throws {
        let home=try need(sshHome,"the remote home directory")
        let client=remoteClient
        // The member was offline while work moved, so more than the final delivery can be waiting.
        // Catch-up therefore acknowledges everything, proves the same ack twice is idempotent, and only
        // then requires the queue to be empty.
        let script="""
        board() { \(client) "$@"; }
        list() { board pending | python3 -Ic 'import json,sys; print(" ".join(m["id"] for m in json.load(sys.stdin)["messages"]))'; }
        board pending | python3 -Ic 'import json,sys; assert "\(expected.uuidString)" in [m["id"] for m in json.load(sys.stdin)["messages"]]' || { echo "out of order"; exit 2; }
        board ack \(expected.uuidString)
        board ack \(expected.uuidString)
        step=0
        while [ "$step" -lt 12 ]; do
            ids=$(list)
            [ -z "$ids" ] && break
            for id in $ids; do board ack "$id" > /dev/null || { echo "ack failed $id"; exit 3; }; done
            step=$((step+1))
        done
        [ -z "$(list)" ] || { echo "still pending: $(list)"; exit 4; }
        touch "$HOME/replay-done"
        """
        writeRemote("cat > \"$HOME/replay.sh\" <<'REPLAY_EOF'\n"+script+"\nREPLAY_EOF\n")
        writeRemote("sh \"$HOME/replay.sh\" > \"$HOME/replay.log\" 2>&1\n")
        let done=home.appendingPathComponent("replay-done")
        let deadline=Date(timeIntervalSinceNow:60)
        while !FileManager.default.fileExists(atPath:done.path),Date()<deadline { pump() }
        try require(FileManager.default.fileExists(atPath:done.path),
                    "the remote catch-up script to finish: "+((try? String(contentsOf:home.appendingPathComponent("replay.log"))) ?? "no log"))
        try waitUntil(15,"the re-acked message to stay acknowledged") {
            self.board.snapshot.messages.first { $0.id == expected }?.deliveries[self.reviewer] == .acknowledged
        }
    }

    // MARK: The workflow under test

    func testLatestNoticeSeparatesReviewRounds() {
        let old=UUID(),new=UUID()
        let messages:[[String:Any]]=[
            ["role":"user","content":"Harbor assignment \(old)"],
            ["role":"user","content":[["type":"tool_result","tool_use_id":"d2-task","content":"old"]]],
            ["role":"user","content":[["type":"text","text":"Harbor assignment \(new)"]]],
            ["role":"user","content":[["type":"text","text":"reminder"],["type":"tool_result","tool_use_id":"d3-task","content":"new"]]]
        ]
        let turn=MockLane.context(messages,lane:"D")
        XCTAssertEqual(ticket(in:turn.prompt),new)
        XCTAssertEqual(turn.results.map(\.identifier),["d3-task"])
        let message=MockLane.context(messages+[["role":"user","content":"Harbor message \(UUID())"]],lane:"D")
        XCTAssertNil(ticket(in:message.prompt))
        XCTAssertTrue(message.results.isEmpty)
    }

    func testFourMemberDeliveryWorkflowAcrossPTYAndSSH() throws {
        let environment=ProcessInfo.processInfo.environment
        guard environment["HARBOR_TEST_CLAUDE"] != nil,environment["HARBOR_TEST_SSH_CLAUDE"] != nil,
              let harbor=environment["HARBOR_TEST_EXECUTABLE"] else {
            throw XCTSkip("Set HARBOR_TEST_CLAUDE, HARBOR_TEST_SSH_CLAUDE and HARBOR_TEST_EXECUTABLE to run the four-member workflow")
        }
        let started=ProcessInfo.processInfo.systemUptime
        for tag in ["A","B","C","D"] {
            let lane=MockLane(tag:tag) { [weak self] line in self?.record(line) }
            lanes[tag]=lane
            try lane.start()
        }
        lanes["A"]?.onTurn=developerTurn
        lanes["B"]?.onTurn=standbyTurn
        lanes["C"]?.onTurn=reviewerTurn
        lanes["D"]?.onTurn=adjudicatorTurn
        try openWorkspace(URL(fileURLWithPath:harbor))
        try addLocalMembers()
        startTrustConfirmation()
        try prepareLaunch(developer,"A",["Bash(./board-A task "+lower(deliveryWork)+")",
            "Bash(shasum -a 256 normalize_path.py test_normalize_path.py)","Bash(sh ../tools/hb-A1-deliver.sh)","Write","Read"])
        try prepareLaunch(standby,"B",["Bash(./board-B task "+lower(deliveryWork)+")",
            "Bash(sh ../tools/hb-B2-read.sh)","Bash(sh ../tools/hb-B2-deliver.sh)","Bash(sh ../tools/hb-B3-read.sh)",
            "Bash(sh ../tools/hb-B3-deliver.sh)","Bash(shasum -a 256 normalize_path.py test_normalize_path.py)","Write","Read"])
        try prepareLaunch(adjudicator,"D",["Bash(./board-D task "+lower(reviewWork)+")","Bash(python3 -m unittest -v)"] +
            ["1","2","3"].flatMap { ["Bash(sh ../tools/hb-D\($0)-read.sh)","Bash(sh ../tools/hb-D\($0)-guard.sh)",
                                     "Bash(sh ../tools/hb-D\($0)-check.sh)"] })
        try connectSSH()
        try adoptRemoteMember()
        try connectRemoteBoard()
        try addWorks()
        try board.setAutomatic(true)
        try launch(developer,"A"); try launch(standby,"B"); try launch(adjudicator,"D")
        record("graph: delivery "+lower(deliveryWork)+" owned by A/B, review "+lower(reviewWork) +
               " owned by C (SSH) and D (local adjudicator)")
        try board.setAutomatic(true)

        // 1-2: A writes the deliberately incomplete first version through real CLI tool calls.
        try waitUntil(240,"A to deliver the first version") {
            self.runFor(self.deliveryWork)?.phase == .passed && self.runFor(self.deliveryWork)?.round == 1
        }
        let first=try need(runFor(deliveryWork)?.dispatched?.first,"the round 1 dispatch record")
        try requireEqual(first.memberID,developer,"the first version must be A's ticket")
        let onDisk=try digest("normalize_path.py")
        let v1=try recall("digest-v1")
        try requireEqual(onDisk,v1,"the delivered digest must match the real first version")
        let delivered=try checkMessage(work:deliveryWork,developer,round:1)
        try require(delivered.summary.contains(String(v1.prefix(16))),
                    "the round 1 delivery summary must carry the digest the CLI computed: "+delivered.summary)
        let boundary=try run("/usr/bin/python3",["-m","unittest"],at:project)
        try requireEqual(boundary.status,Int32(1),"the first version to fail its own boundary test:\n"+boundary.output)
        record("round 1: ticket "+lower(first.id)+" member A; real unittest on the first version exits " +
               String(boundary.status)+" (source "+String(v1.prefix(12))+")")

        // 3-4: both checkers run the real project; C does it over SSH and posts the real failure.
        try assignRemoteCheck(1)
        try waitUntil(300,"the reviewers to return the first version for rework",{ self.remoteStall(1) }) {
            self.runFor(self.deliveryWork)?.round == 2
        }
        let remote=try checkMessage(work:reviewWork,reviewer,round:1)
        let repair=runFor(deliveryWork)?.repairMessageIDs ?? []
        try require(repair.contains(remote.id),"C's real failure to drive the repair")
        try requireEqual(repair.count,2,"both reviewers to reject v1")
        try requireEqual(verdict(reviewWork,reviewer,round:1),.fail,"C must fail the first version: "+diagnostics())
        try requireEqual(verdict(reviewWork,adjudicator,round:1),.fail,"D must fail the first version: "+diagnostics())
        record("round 1 review: C and D both posted real failures; C posted "+lower(remote.id))

        // 5-7: A gets the repair ticket, hits a structured 429, and B takes over the same round.
        try waitUntil(300,"B to take the released round 2 ticket") {
            self.runFor(self.deliveryWork)?.tickets.map(\.memberID) == [self.standby]
        }
        let handed=try need(runFor(deliveryWork)?.tickets.first,"the round 2 ticket")
        try requireEqual(handed.round,2,"the released ticket must stay in round 2")
        try require(handed.id != first.id,"the replacement ticket to be a new ticket")
        let cooled=board.snapshot.availability[developer]?.cooldown
        try require(cooled?.active(at:Date()) == true,"A's cooldown after the structured 429")
        try requireEqual(cooled?.source,.structured,"the 429 to be recorded as a structured cooldown")
        try requireEqual(runFor(deliveryWork)?.failures[standby] ?? 0,0,"a released ticket must not count as a failure")
        record("round 2: a structured 429 released A's ticket; B holds ticket "+lower(handed.id)+" in the same round")
        try waitUntil(240,"B to deliver the repaired version") {
            self.runFor(self.deliveryWork)?.phase == .passed && self.runFor(self.deliveryWork)?.round == 2
        }
        let v2=try recall("digest-v2")
        try requireEqual(try digest("normalize_path.py"),v2,"the round 2 bytes on disk to match what B digested")
        record("round 2: B delivered the trailing-separator fix ("+String(v2.prefix(12))+")")

        // 8-10: C re-runs the real tests and D adjudicates the documented contract, disagreeing.
        try rearmRemoteReviewer(2)
        try assignRemoteCheck(2)
        try waitUntil(300,"the review to reach the human gate",{ self.remoteStall(2) }) {
            self.runFor(self.reviewWork)?.phase == .human
        }
        let conflicted=try need(runFor(reviewWork),"the review run at the human gate")
        try requireEqual(conflicted.humanReason,.missingJudges,"the human gate reason")
        try requireEqual(Set(conflicted.results.map(\.verdict)),Set([CollaborationEngine.Verdict.pass,.fail]),
                         "exactly one pass and one fail")
        try requireEqual(verdict(reviewWork,reviewer,round:2),.pass,"C to pass the green re-run: "+diagnostics())
        try requireEqual(verdict(reviewWork,adjudicator,round:2),.fail,
                         "D to reject the missing TypeError contract: "+diagnostics())
        let conflict=try need(conflicted.results.first { $0.verdict == .fail }?.messageID,"the failing verdict message")
        record("review conflict: C=pass D=fail over "+lower(conflict) +
               "; engine gate human("+String(conflicted.humanReason?.rawValue ?? "?")+")")

        // 11: the owner adjudicates the conflict and shares the reason with the repair team.
        let action=try board.workAction(kind:.repair,work:try need(board.snapshot.engine.graph.work(reviewWork),"the review work"),
            run:conflicted,target:deliveryWork,reason:Fixture.humanReason,
            shareWith:try need(board.snapshot.engine.graph.work(deliveryWork),"the delivery work"),at:Date())
        try requireEqual(action.sharedWithRepairTeam,true,"the adjudication to reach the repair team")
        try requireEqual(action.phaseBefore,.human,"the adjudication to resolve the human gate")
        record("owner adjudication "+lower(action.id)+": "+action.reason)

        // The remote Board channel dies while the repair is in flight, and must catch up after.
        let stop=try need(sshHome,"the remote home").appendingPathComponent("exit-helper")
        try Data().write(to:stop)
        try waitUntil(25,"the remote Board helper to die") { self.board.snapshot.availability[self.reviewer]?.connected != true }
        try require(sshTab?.session?.alive == true,"only the Board helper may die, never the SSH session")
        record("SSH Board disconnect observed while round 3 was in flight")

        // 12: B lands the adjudicated change while C is unreachable.
        try waitUntil(300,"the standby member to take the adjudicated round") {
            self.runFor(self.deliveryWork)?.tickets.map(\.memberID) == [self.standby]
        }
        try requireEqual(runFor(deliveryWork)?.tickets.map(\.memberID),[standby],
                         "only the standby member may be eligible once A is rate limited")
        try waitUntil(240,"B to deliver the adjudicated version") {
            self.runFor(self.deliveryWork)?.phase == .passed && self.runFor(self.deliveryWork)?.round == 3
        }
        let v3=try recall("digest-v3")
        try requireEqual(try digest("normalize_path.py"),v3,"the round 3 bytes on disk to match what B digested")
        let queued=try need(board.snapshot.messages.filter { $0.kind == .deliver }.last,"the final delivery message")
        try requireEqual(queued.deliveries[reviewer],.queued,"the final delivery to queue for the offline member")
        let finalDelivery=queued.id
        try FileManager.default.removeItem(at:stop)
        record("round 3: B delivered the adjudicated change; normalize_path.py "+String(v3.prefix(12)) +
               " stayed queued for the disconnected member "+lower(finalDelivery))

        // 13: reconnect, fresh hello, pending catch-up and duplicate acknowledgement dedupe.
        try reconnectRemoteBoard()
        try requireEqual(board.snapshot.availability[reviewer]?.contractAcknowledged,false,
                         "a reconnected channel must re-run hello")
        try pasteFreshHello()
        try replayMissedMessages(expected:finalDelivery)
        record("SSH recovery: hello re-confirmed, pending "+lower(finalDelivery)+" re-acked twice and deduplicated")

        // 14: both checkers re-verify the delivered project for round 3. The channel was already
        // re-attached and hello'd above, so nothing has to be torn down a second time.
        try require(board.snapshot.availability[reviewer]?.input != .ended,
                    "the recovered reviewer to be claimable for round 3 :: "+diagnostics())
        try assignRemoteCheck(3)
        try waitUntil(300,"the independent review to pass",{ self.remoteStall(3) }) {
            self.runFor(self.reviewWork)?.phase == .passed
        }
        try requireEqual(verdict(reviewWork,reviewer,round:3),.pass,"C to pass the delivered project: "+diagnostics())
        try requireEqual(verdict(reviewWork,adjudicator,round:3),.pass,
                         "D to accept the documented contract: "+diagnostics())
        record("round 3 review: C and D both pass; delivery accepted")

        // 15: independent verification outside the CLI conversation.
        let final=try run("/usr/bin/python3",["-m","unittest"],at:project)
        let report=final.output.components(separatedBy:"\n").filter { $0.hasPrefix("Ran ") || $0 == "OK" }.joined(separator:" / ")
        let ran=Int(firstMatch(final.output, #"Ran ([0-9]+) test"#) ?? "0") ?? 0
        try requireEqual(final.status,Int32(0),"the delivered project to pass its own unittest:\n"+final.output)
        try requireEqual(ran,4,"four unittest cases")
        try requireEqual(try digest("normalize_path.py"),v3,"the accepted source digest")
        try requireEqual(try digest("test_normalize_path.py"),try recall("tests-v3"),"the accepted unittest digest")
        record("independent unittest: exit="+String(final.status)+" "+report)

        // 16: final Board state, history and delivered files.
        let snapshot=board.snapshot
        try requireEqual(snapshot.engine.runs[deliveryWork]?.phase,.passed,"the delivery to be accepted")
        try requireEqual(snapshot.engine.runs[deliveryWork]?.round,3,"three delivery rounds")
        try requireEqual(snapshot.engine.runs[reviewWork]?.phase,.passed,"the review to be accepted")
        try requireEqual(snapshot.engine.runs[reviewWork]?.round,3,"three review rounds")
        try requireEqual(snapshot.engine.runs[deliveryWork]?.failures[standby] ?? -1,0,
                         "acceptance must reset the repair streak of the accepted implementer")
        try requireEqual(snapshot.ownerActions?.count,1,"exactly one owner adjudication")
        try requireEqual(snapshot.messages.filter { $0.kind == .deliver }.count,3,"three deliveries")
        try requireEqual(snapshot.messages.filter { $0.kind == .check }.count,6,"six checks")
        try requireEqual(snapshot.engine.runs[deliveryWork]?.history.count,2,"two archived delivery rounds")
        try requireEqual(snapshot.engine.runs[reviewWork]?.history.count,2,"two archived review rounds")
        let files=(try FileManager.default.contentsOfDirectory(atPath:project.path)).sorted()
        try requireEqual(files.filter { $0.hasSuffix(".py") }.sorted(),["normalize_path.py","test_normalize_path.py"],
                         "exactly the two delivered files")
        record("final board: delivery passed round 3, review passed round 3, one owner action")
        record("delivered files: "+files.filter { $0.hasSuffix(".py") }.sorted().joined(separator:","))
        record("members A/B/D stay live: "+String(leaves.values.filter { $0.session?.alive == true }.count) +
               "/3 PTYs alive; remote CLI ran over the same verified SSH session")
        record("lane turns: "+lanes.keys.sorted().map { $0+"="+(String(lanes[$0]?.turns ?? 0)) }.joined(separator:","))
        record("completed in "+String(format:"%.1f",ProcessInfo.processInfo.systemUptime-started)+"s")
    }
}

/// A workflow step that did not happen. Thrown so the test stops at the first missing piece of
/// evidence; XCTest still runs `tearDownWithError`, so every PTY, socket and fixture is cleaned up.
struct E2EFailure:Error,CustomStringConvertible {
    let description:String
    init(_ description:String) { self.description=description }
    var localizedDescription:String { description }
}

/// Server-sent-events builder for the scripted provider replies.
enum WorkflowSSE {
    static func stream(_ blocks:[String])->Data? {
        let start="{\"type\":\"message_start\",\"message\":{\"id\":\"msg_e2e\",\"type\":\"message\",\"role\":\"assistant\",\"model\":\"claude-sonnet-4-6\",\"content\":[],\"stop_reason\":null,\"stop_sequence\":null,\"usage\":{\"input_tokens\":12,\"output_tokens\":0}}}"
        var output=""
        for json in [start]+blocks+["{\"type\":\"message_stop\"}"] {
            guard let object=try? JSONSerialization.jsonObject(with:Data(json.utf8)),
                  let event=object as? [String:Any],let type=event["type"] as? String else { return nil }
            output += "event: "+type+"\ndata: "+json+"\n\n"
        }
        return Data(output.utf8)
    }
    static func text(_ value:String)->[String] {
        let safe=String(value.utf8.map { byte -> Character in
            switch byte { case 0x22: return "#"; case 0x5c: return "\\"; default: return Character(UnicodeScalar(byte)) }
        })
        return ["{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"text\",\"text\":\"\"}}",
                "{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"text_delta\",\"text\":\"\(safe)\"}}",
                "{\"type\":\"content_block_stop\",\"index\":0}",
                "{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\",\"stop_sequence\":null},\"usage\":{\"output_tokens\":4}}"]
    }
    static func tool(id:String,name:String,input:[String:Any])->[String]? {
        guard JSONSerialization.isValidJSONObject(input),let data=try? JSONSerialization.data(withJSONObject:input),
              let encoded=try? JSONEncoder().encode(String(decoding:data,as:UTF8.self)) else { return nil }
        return ["{\"type\":\"content_block_start\",\"index\":0,\"content_block\":{\"type\":\"tool_use\",\"id\":\"\(id)\",\"name\":\"\(name)\",\"input\":{}}}",
                "{\"type\":\"content_block_delta\",\"index\":0,\"delta\":{\"type\":\"input_json_delta\",\"partial_json\":\(String(decoding:encoded,as:UTF8.self))}}",
                "{\"type\":\"content_block_stop\",\"index\":0}",
                "{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"tool_use\",\"stop_sequence\":null},\"usage\":{\"output_tokens\":4}}"]
    }
}

extension String {
    fileprivate func singleQuoteEscaped()->String { "'"+replacingOccurrences(of:"'",with:"'\\''")+"'" }
}
#endif

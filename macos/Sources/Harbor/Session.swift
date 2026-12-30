import Foundation
import CHarbor
import Dispatch
import HarborKit

/// 一个本地终端会话：event_fd → DispatchSourceRead 主队列消费。
final class Session {
    let toolHistory = TerminalToolHistory()
    func allowToolHistory() {
        guard alive, let sess else { return }
        let id = toolHistory.begin()
        if isLocal {
            toolHistory.readLocal(request:id)
        } else if !hb_session_request_shell_history(sess,id) {
            toolHistory.complete(id,nil,nil)
        }
    }
    static let recordingChanged=Notification.Name("hb.session.recording")
    static let directoryChanged = Notification.Name("hb.session.directory")
    private(set) var currentDirectory: String?
    let inputIdentity = UUID()
    private(set) var sess: OpaquePointer!
    var vt: OpaquePointer? {
        guard let sess else { return nil }
        return hb_session_vt(sess)
    }
    private var source: DispatchSourceRead?
    private var draining = false
    private var continuation: DispatchWorkItem?
    private var sourceRevision: UInt64 = 0
    var onEvent: ((hb_sess_event) -> Void)?
    /// True transfers ownership. Decode/free large directories off AppKit.
    var consumeSftpResult: ((UnsafeMutablePointer<hb_sftp_result>) -> Bool)?
    var exited = false
    private var remote=false
    var isLocal: Bool { !remote }
    // A local shell can change directories without emitting OSC 7.
    var shellDirectory: String? {
        guard isLocal, let process = foregroundProcess, process.isShell,
              let pid = pid_t(exactly: process.pid) else { return currentDirectory }
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout.size(ofValue: info))
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return currentDirectory }
        return withUnsafeBytes(of: &info.pvi_cdir.vip_path) { bytes in
            guard bytes.first == 47, let end = bytes.firstIndex(of: 0) else { return currentDirectory }
            return String(bytes: bytes[..<end], encoding: .utf8)
        }
    }
    var foregroundProcess:AgentProcessObservation? {
        guard isLocal,let sess else { return nil }
        var info=hb_session_process_info()
        guard hb_session_foreground_process(sess,&info) else { return nil }
        let name=withUnsafeBytes(of:&info.name) { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
        return .init(sessionID:inputIdentity,pid:info.pid,birth:info.birth,name:name,isShell:info.is_shell)
    }
    var foregroundProcesses:[AgentProcessObservation] {
        guard isLocal,let sess else { return [] }
        var infos=[hb_session_process_info](repeating:.init(),count:64),count=0
        guard hb_session_foreground_processes(sess,&infos,infos.count,&count) else { return [] }
        return infos.prefix(count).compactMap { info in
            var nameBytes=info.name
            let name=withUnsafeBytes(of:&nameBytes) { String(decoding:$0.prefix { $0 != 0 },as:UTF8.self) }
            return .init(sessionID:inputIdentity,pid:info.pid,birth:info.birth,name:name,isShell:info.is_shell)
        }
    }
    private var launchedTool:CollaborationGraph.Tool?
    var foregroundAgentProcess:AgentProcessObservation? {
        AgentProcessObservation.foregroundAgent(in:foregroundProcesses,launched:launchedTool) { value in
            guard let pid=pid_t(exactly:value) else { return false }
            return getsid(pid)==pid
        }
    }
    private var requestedLocalHints=false
    private(set) var commandHints:[String]=[]

    init(shell: String? = nil, rows: Int32, cols: Int32,
         scrollback: Int32, reuse: OpaquePointer? = nil, directory: String? = nil) {
        var o = hb_pty_opts()
        let shellC = (shell ?? ProcessInfo.processInfo.environment["SHELL"]
                      ?? NSUserName()).withCString { strdup($0) }
        o.shell = UnsafePointer(shellC)
        o.command = nil
        var directoryFlag: ObjCBool = false
        let requestedDirectory = directory ?? NSHomeDirectory()
        let initialDirectory = FileManager.default.fileExists(atPath:requestedDirectory,isDirectory:&directoryFlag) && directoryFlag.boolValue ? requestedDirectory : NSHomeDirectory()
        currentDirectory = initialDirectory
        let cwd = initialDirectory.withCString { strdup($0) }
        o.cwd = UnsafePointer(cwd)
        o.rows = rows; o.cols = cols
        let variables = SSHAgentService.shared.terminalSocketPath.map { [strdup("SSH_AUTH_SOCK="+$0)] } ?? []
        defer { variables.forEach { free($0) } }
        let environment = variables.map { UnsafePointer($0) } + [nil]
        environment.withUnsafeBufferPointer {
            o.env_extra = $0.baseAddress
            if let r = reuse { sess = hb_session_new_local_vt(&o,r,scrollback) }
            else { sess = hb_session_new_local(&o,scrollback) }
        }
        free(shellC); free(cwd)
        attachFd()
    }

    init(program:AgentLaunchPlan,rows:Int32,cols:Int32,scrollback:Int32,reuse:OpaquePointer? = nil) {
        launchedTool=program.tool
        var options=hb_pty_opts(); options.rows=rows; options.cols=cols
        let arguments=program.arguments.map { strdup($0)! },variables=program.environment.sorted { $0.key < $1.key }.map { strdup($0.key+"="+$0.value)! }
        let cwd=strdup(program.directory)!
        defer {
            arguments.forEach { free($0) }; free(cwd)
            variables.forEach { pointer in _=memset_s(pointer,strlen(pointer),0,strlen(pointer)); free(pointer) }
        }
        let argv=arguments.map { Optional(UnsafePointer($0)) }+[nil],environment=variables.map { Optional(UnsafePointer($0)) }+[nil]
        argv.withUnsafeBufferPointer { args in environment.withUnsafeBufferPointer { env in
            options.argv=args.baseAddress; options.environment=env.baseAddress; options.cwd=UnsafePointer(cwd)
            if let reuse { sess=hb_session_new_local_vt(&options,reuse,scrollback) }
            else { sess=hb_session_new_local(&options,scrollback) }
        } }
        if sess == nil,let reuse { hb_vt_free(reuse) }
        currentDirectory=program.directory; attachFd()
    }

    /// SSH 会话（shell/sftp/forward）：opts 由 ConnCtl 组装；
    /// core 在返回前深拷贝，opts 内的借用指针随后即可擦除。
    init(sshOpts o: UnsafeMutablePointer<hb_ssh_opts>,
         rows: Int32, cols: Int32, scrollback: Int32) {
        remote=true
        if o.pointee.mode == HB_SSH_MODE_SFTP {
            sess = hb_session_new_sftp(o)
        } else {
            sess = hb_session_new_ssh(o, rows, cols, scrollback)
        }
        attachFd()
    }

    private(set) var serialError: String?
    init(serial configuration: SerialConfiguration, rows: Int32, cols: Int32,
         scrollback: Int32, reuse: OpaquePointer? = nil) {
        // Serial input must not receive local-shell completion candidates.
        remote = true
        guard configuration.isValid else {
            serialError = L("串口配置无效")
            if let reuse { hb_vt_free(reuse) }; return
        }
        sess = configuration.withOptions { hb_session_new_serial(&$0,rows,cols,scrollback,reuse) }
        if sess == nil {
            serialError = String(cString:strerror(errno))
            if let reuse { hb_vt_free(reuse) }
        }
        attachFd()
    }

    /// FORWARD 会话：规则随会话创建（local/dynamic 的监听器在
    /// 调用线程同步绑定；失败 sess==nil，forwardErr = 中文消息）。
    private(set) var forwardErr: String?
    init(forwardOpts o: UnsafeMutablePointer<hb_ssh_opts>,
         rule: UnsafeMutablePointer<hb_pf_rule>) {
        remote=true
        var err: UnsafeMutablePointer<CChar>?
        sess = hb_session_new_forward(o, rule, nil, &err)
        forwardErr = err.map { String(cString: $0) }
        if let err { free(err) }
        attachFd()
    }

    private func attachFd() {
        guard sess != nil else { return }
        applyTerminalPreferences()
        let fd = hb_session_event_fd(sess)
        let src = DispatchSource.makeReadSource(fileDescriptor: fd,
                                                queue: .main)
        src.setEventHandler { [weak self] in self?.drain() }
        src.setCancelHandler { }
        src.resume()
        source = src
    }

    func applyTerminalPreferences() {
        if let vt { hb_vt_set_osc52_allowed(vt,Vault.shared.settingsBool("osc52",false)) }
        if !remote,!requestedLocalHints,Vault.shared.settingsBool("autocomplete",false) {
            requestedLocalHints=true
            let path=ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
            DispatchQueue.global(qos:.utility).async { [weak self] in
                var names:[String]=[]
                for directory in path.split(separator:":").prefix(32) {
                    if names.count >= 8192 { break }
                    if let items=try? FileManager.default.contentsOfDirectory(atPath:String(directory)) {
                        names += items.filter {
                            let path=String(directory)+"/"+$0
                            var directory:ObjCBool=false
                            return FileManager.default.fileExists(atPath:path,isDirectory:&directory) && !directory.boolValue && FileManager.default.isExecutableFile(atPath:path)
                        }.prefix(min(2048,8192-names.count))
                    }
                }
                let result=TerminalCompletionInput.commandNames(names.joined(separator:"\n"))
                DispatchQueue.main.async { [weak self] in
                    guard let self,!self.exited else { return };self.commandHints=result
                    NotificationCenter.default.post(name:.hbCompletionCandidates,object:self)
                }
            }
        }
    }

    func drain() {
        guard let native = sess, !draining, continuation == nil else { return }
        draining = true
        let span = PageSwitchTrace.begin("SessionDrain")
        defer { draining = false; span.end() }
        let deadline = ProcessInfo.processInfo.systemUptime + 0.002
        var count = 0
        var ev = hb_sess_event()
        while sess == native, hb_session_next_event(native, &ev) {
            if ev.type == HB_SESS_EV_CWD,let text = ev.text,
               let url = URL(string:String(cString:text)),url.scheme == "file",
               url.path.hasPrefix("/"),url.path.utf8.count <= 4096,
               url.path.rangeOfCharacter(from:.controlCharacters) == nil,currentDirectory != url.path {
                currentDirectory = url.path
                NotificationCenter.default.post(name:Self.directoryChanged,object:self)
            }
            if ev.type == HB_SESS_EV_EXIT { exited = true; toolHistory.reset() }
            if ev.type == HB_SESS_EV_COMMAND { toolHistory.record(ev.text.str) }
            if ev.type == HB_SESS_EV_RECORDING {
                NotificationCenter.default.post(name:Self.recordingChanged,object:self,
                    userInfo:["code":Int(ev.code),"path":ev.text.str,"error":ev.text2.str])
            }
            if ev.type == HB_SESS_EV_COMMAND_HINTS {
                commandHints=TerminalCompletionInput.commandNames(ev.text.str)
                NotificationCenter.default.post(name:.hbCompletionCandidates,object:self)
            }
            if !exited, ev.type == HB_SESS_EV_CLIPBOARD {
                // Consult current permission only for an actual clipboard
                // request; OUTPUT and metadata need no database access.
                TerminalClipboard.receive(ev,allowed:Vault.shared.settingsBool("osc52",false))
            }
            if ev.type == HB_SESS_EV_SHELL_HISTORY {
                toolHistory.complete(ev.code,ev.text.map { $0.str },ev.text2.map { $0.str })
            } else if ev.type == HB_SESS_EV_SFTP,let result=ev.sftp,SftpDirectTransfer.dispatch(self,result.pointee) {
                // The coordinator copied control data; native ownership remains here.
            } else if ev.type == HB_SESS_EV_SFTP,let result=ev.sftp,consumeSftpResult?(result) == true {
                ev.sftp=nil
            } else { onEvent?(ev) }
            hb_sess_event_clear(&ev)
            count += 1
            if count >= 64 || ProcessInfo.processInfo.systemUptime >= deadline {
                guard sess == native else { return }
                let revision = sourceRevision
                let work = DispatchWorkItem { [weak self] in
                    guard let self, self.sourceRevision == revision else { return }
                    self.continuation = nil
                    self.drain()
                }
                continuation = work
                // Yield to AppKit input and display work even when a producer
                // continuously replenishes the native event queue.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.001, execute: work)
                return
            }
        }
    }

    func stealVt() -> OpaquePointer? {
        // Core deliberately returns NULL until EXIT. Optional.map infers its
        // nonoptional result from the outer optional and traps on that C IUO.
        guard let sess else { return nil }
        return hb_session_steal_vt(sess)
    }
    func close() { sess.map { hb_session_close($0) } }
    /// 主线程摘除事件源（先于后台 free_，保证无在途 drain 碰 sess）。
    func stopSource() {
        toolHistory.reset()
        sourceRevision &+= 1
        continuation?.cancel(); continuation = nil
        source?.cancel()
        source = nil
    }
    func free_() {
        stopSource()
        // FR-12：session 先于引擎死 → 摘 tap 前停止其共享
        ShareService.shared.stopSession(self)
        sess.map { hb_session_free($0) }
        sess = nil
    }
    var alive: Bool { sess != nil && hb_session_alive(sess) }
    func inputContext(pane: UUID) -> TerminalInputContext {
        let snapshot = hb_session_input_state(sess)
        let state: TerminalInputContext.State
        switch snapshot.state {
        case HB_INPUT_ENDED: state = .ended
        case HB_INPUT_CONNECTING: state = .connecting
        case HB_INPUT_IDLE: state = .idle
        case HB_INPUT_BUSY: state = .busy
        case HB_INPUT_SENSITIVE: state = .sensitive
        default: state = .unknown
        }
        return TerminalInputContext(pane: pane, session: inputIdentity,
                                    state: state, revision: snapshot.revision)
    }
    deinit { free_() }
}

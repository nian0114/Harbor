import Foundation
import Darwin

/// Only these fields cross the local socket. Hook stdin may include prompts,
/// tool arguments, answers and transcript paths.
struct ClaudeHookEvent: Codable {
    enum Kind: String, Codable { case start, working, toolActivity, permission, idle, notification, unknown, completed, rateLimit, ended }
    let session: String
    let kind: Kind

    static func parse(_ data: Data) throws -> Self {
        struct Input: Decodable {
            let session_id: String
            let hook_event_name: String
            let notification_type: String?
            let error: String?
            let agent_id: String?
        }
        guard data.count <= 1024 * 1024 else { throw CollaborationError.invalidMessage }
        let input = try JSONDecoder().decode(Input.self, from: data)
        guard !input.session_id.isEmpty, input.session_id.utf8.count <= 256,
              input.agent_id == nil else { throw CollaborationError.invalidMessage }
        let kind: Kind
        switch input.hook_event_name {
        case "SessionStart": kind = .start
        case "UserPromptSubmit": kind = .working
        case "PreToolUse", "PostToolUse": kind = .toolActivity
        case "PermissionRequest": kind = .permission
        case "Notification":
            switch input.notification_type {
            case "idle_prompt": kind = .idle
            case "permission_prompt", "elicitation_dialog", "elicitation_url_dialog": kind = .permission
            default: kind = .notification
            }
        case "StopFailure": kind = input.error == "rate_limit" ? .rateLimit : .unknown
        case "Stop": kind = .completed
        case "Interrupt": kind = .unknown
        case "SessionEnd": kind = .ended
        default: throw CollaborationError.invalidMessage
        }
        return Self(session: PersistentSessionReference.fingerprint(input.session_id), kind: kind)
    }
}

public final class ClaudeHook {
    private let socket = BoardSocket()
    private let directory: String
    private let lock = NSLock()
    private var parent: (pid_t, UInt64)?
    private var session: String?
    private var input = AgentAvailability.Input.unknown
    private var limit: AgentRateLimitEvent?
    private var completedAt: Date?
    private var limitedThisTurn = false
    private var idleUntil: TimeInterval = 0
    private var generation: UInt64?
    private var failed = false
    private var pasteID:UUID?
    private var ambiguous = false

    public func beginPaste(generation:UInt64, queue:()->Bool) -> UUID? {
        lock.lock(); defer { lock.unlock() }
        guard !failed, input == .idle, self.generation == generation,
              ProcessInfo.processInfo.systemUptime < idleUntil, queue() else { return nil }
        input = .unknown
        let id=UUID()
        pasteID=id
        return id
    }

    public func submitPaste(_ id:UUID, queue:()->Bool) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard pasteID == id else { return false }
        pasteID=nil
        return !failed && ProcessInfo.processInfo.systemUptime < idleUntil && queue()
    }

    /// Atomically record foreground-candidate ambiguity for this hook.
    /// Entering ambiguity cancels a pending Return without retracting the
    /// visible paste and clears cached idle. While ambiguous, idle events are
    /// ignored; recovery requires a fresh official idle received after the
    /// workspace observes a unique candidate. Repeated unambiguous polls are
    /// no-ops so a legitimate post-recovery idle is not cleared.
    public func setAmbiguity(_ active: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard active != ambiguous else { return }
        ambiguous = active
        if active {
            pasteID = nil
            if input == .idle {
                input = .unknown
                idleUntil = 0
            }
        } else if input == .idle {
            // Never carry idle across recovery; only a post-recovery event counts.
            input = .unknown
            idleUntil = 0
        }
    }

    public static func forward(path: String) {
        do {
            var data = Data()
            while let bytes = try FileHandle.standardInput.read(upToCount:65536), !bytes.isEmpty {
                data.append(bytes)
                guard data.count <= 1024 * 1024 else { return }
            }
            let event = try ClaudeHookEvent.parse(data)
            _ = try BoardSocket.request(path:path,payload:JSONEncoder().encode(event))
        } catch {
            // An unavailable observer must not affect Claude's approval decisions.
        }
    }

    public init() throws {
        directory = "/tmp/harbor-hook-" + UUID().uuidString
        guard mkdir(directory,0o700) == 0 else { throw CollaborationError.storage }
        do {
            try socket.start(path:directory+"/events") { [weak self] peer, bytes in
                if bytes.count <= 512, let event = try? JSONDecoder().decode(ClaudeHookEvent.self,from:bytes),
                   let process = Self.process(peer), let parent = Self.process(process.kp_eproc.e_ppid) {
                    let start = parent.kp_proc.p_starttime
                    let birth = UInt64(start.tv_sec) * 1_000_000 + UInt64(start.tv_usec)
                    self?.receive(event,pid:process.kp_eproc.e_ppid,birth:birth)
                }
                return Data([1])
            }
        } catch { rmdir(directory); throw error }
    }

    private static func process(_ pid: pid_t) -> kinfo_proc? {
        var mib: [Int32] = [CTL_KERN,KERN_PROC,KERN_PROC_PID,pid]
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.size
        guard pid > 0, sysctl(&mib,4,&info,&size,nil,0) == 0, size > 0 else { return nil }
        return info
    }

    deinit { socket.stop(); rmdir(directory) }

    public func sample(_ observation: AgentProcessObservation, inputGeneration: UInt64)
        -> (input: AgentAvailability.Input, limit: AgentRateLimitEvent?, completedAt: Date?)? {
        lock.lock(); defer { lock.unlock() }
        guard !failed, let parent, observation.suggestedTool == .claude,
              observation.pid == Int64(parent.0), observation.birth == parent.1 else { return nil }
        if input == .idle && (generation != inputGeneration || ProcessInfo.processInfo.systemUptime >= idleUntil) {
            input = .unknown
        }
        generation = inputGeneration
        return (input,limit,completedAt)
    }

    public func configure(_ plan: AgentLaunchPlan, executable: String) throws -> AgentLaunchPlan {
        guard executable.hasPrefix("/"), plan.arguments.count <= 254,
              !plan.arguments.contains(where:{ $0 == "--settings" || $0.hasPrefix("--settings=") || $0 == "--bare" })
        else { throw AgentLaunchError.invalidArguments }
        let command = "exec '" + executable.replacingOccurrences(of:"'",with:"'\\''") + "' claude-hook " + directory + "/events"
        let handler: [String:Any] = ["type":"command","command":command,"timeout":3]
        let events = ["SessionStart","UserPromptSubmit","PreToolUse","PostToolUse","PermissionRequest",
                      "Notification","Stop","StopFailure","SessionEnd"]
        let hooks = Dictionary(uniqueKeysWithValues:events.map { ($0,[["hooks":[handler]]]) })
        let data = try JSONSerialization.data(withJSONObject:["hooks":hooks])
        var args = plan.arguments
        args.insert(contentsOf:["--settings",String(decoding:data,as:UTF8.self)],at:1)
        return AgentLaunchPlan(arguments:args,environment:plan.environment,directory:plan.directory)
    }

    #if DEBUG
    /// The identity the hook locked onto at its first SessionStart: the CLI parent process and the
    /// session fingerprint. Hook intake accepts exactly one identity and a foreign session revokes the
    /// hook, so anything replaying a documented event has to address this one.
    var boundIdentity: (pid: pid_t, birth: UInt64, session: String)? {
        lock.lock(); defer { lock.unlock() }
        guard let parent, let session else { return nil }
        return (parent.0, parent.1, session)
    }

    /// True between a notice paste and the Return that confirms it. Any accepted hook event in this
    /// window revokes that Return, so an observer replaying events has to stand down while it is set.
    var pasteInFlight: Bool {
        lock.lock(); defer { lock.unlock() }
        return pasteID != nil
    }

    #endif

    func receive(_ event: ClaudeHookEvent, pid: pid_t, birth: UInt64) {
        lock.lock(); defer { lock.unlock() }
        if parent == nil, event.kind == .start {
            parent = (pid,birth)
            session = event.session
        }
        guard let parent, parent == (pid,birth), !failed else { return }
        pasteID=nil
        guard session == event.session else { failed = true; return }
        // SessionEnd can win the race with StopFailure. Keep the cooldown
        // evidence without reviving the ended process or counting it twice.
        if event.kind == .rateLimit {
            if !limitedThisTurn {
                limit = AgentRateLimitEvent(id:UUID().uuidString,at:Date(),source:.structured)
                limitedThisTurn = true
            }
        }
        guard input != .ended else { return }
        switch event.kind {
        case .start, .notification:
            // A repeated SessionStart (e.g. compaction) cannot resolve a pending prompt.
            if input == .idle { input = .unknown }
        case .unknown: input = .unknown
        case .completed:
            guard input != .permission else { return }
            if input == .working { completedAt = Date() }
            input = .unknown
        case .working:
            limitedThisTurn = false
            input = .working
        case .toolActivity:
            if !limitedThisTurn { input = .working }
        case .permission: input = .permission
        case .ended: input = .ended
        case .idle:
            // An idle notification is useful only briefly, never while
            // a permission dialog is pending, and never while multiple
            // foreground candidates make the input target ambiguous.
            guard !ambiguous, input == .unknown else { return }
            input = .idle
            idleUntil = ProcessInfo.processInfo.systemUptime + 3
        case .rateLimit:
            input = .unknown
        }
    }
}

import Foundation
import Darwin

/// Harbor owns lifetime/keys/UI; system OpenSSH implements agent signing/wire.
public final class SSHAgentBackend {
    public let directory: URL
    public var socketPath: String { directory.appendingPathComponent("agent.sock").path }
    private var brokerPath: String { directory.appendingPathComponent("askpass.sock").path }
    private let broker = AgentAskpassSocket()
    private let helperExecutable: URL
    private let lock = NSLock()
    private var daemon: Process?, command: Process?
    private var lockFD: Int32 = -1
    private var stopped = false
    private var commandToken = ""
    public init(directory: URL, helperExecutable: URL) { self.directory = directory; self.helperExecutable = helperExecutable }
    private func environment(token: String) -> [String:String] {
        var env = ProcessInfo.processInfo.environment
        env["SSH_AUTH_SOCK"] = socketPath; env["SSH_ASKPASS"] = helperExecutable.path
        env["SSH_ASKPASS_REQUIRE"] = "force"; env["DISPLAY"] = "harbor"
        env["HARBOR_AGENT_ASKPASS"] = "1"
        env["HARBOR_AGENT_BROKER"] = brokerPath; env["HARBOR_AGENT_TOKEN"] = token
        return env
    }
    private func verifyHelper(_ pid: pid_t, token: String, confirmation: String) -> Bool {
        lock.lock()
        let process = token == confirmation ? daemon : (token == commandToken ? command : nil)
        let expected = process?.isRunning == true ? process?.processIdentifier : nil
        lock.unlock()
        guard let expected else { return false }
        var mib: [Int32] = [CTL_KERN,KERN_PROC,KERN_PROC_PID,pid]
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.size
        return sysctl(&mib,UInt32(mib.count),&info,&size,nil,0) == 0 && size > 0 && info.kp_eproc.e_ppid == expected
    }
    public func start(token: String, handler: @escaping (String,String,@escaping AgentAskpassSocket.Reply) -> Void) throws {
        let path = directory.path
        if mkdir(path,0o700) != 0 && errno != EEXIST { throw POSIXError(.EACCES) }
        var info = stat()
        guard lstat(path,&info) == 0,(info.st_mode & S_IFMT) == S_IFDIR,info.st_uid == geteuid(),info.st_mode & 0o077 == 0 else {
            throw POSIXError(.EACCES)
        }
        let descriptor = open(directory.appendingPathComponent("lock").path,O_CREAT|O_RDWR|O_CLOEXEC|O_NOFOLLOW,0o600)
        guard descriptor >= 0 else { throw POSIXError(.EACCES) }
        guard flock(descriptor,LOCK_EX|LOCK_NB) == 0 else { close(descriptor); throw POSIXError(.EBUSY) }
        lockFD = descriptor
        do {
            unlink(socketPath); unlink(brokerPath)
            try broker.start(path:brokerPath,verifyPeer:{ [weak self] pid,request in
                self?.verifyHelper(pid,token:request,confirmation:token) == true
            },handler:handler)
            let process = Process(); process.executableURL = URL(fileURLWithPath:"/usr/bin/ssh-agent")
            process.arguments = ["-D","-a",socketPath]; process.environment = environment(token:token)
            process.standardInput = FileHandle.nullDevice; process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
            lock.lock()
            if stopped { lock.unlock(); throw POSIXError(.ECANCELED) }
            do { try process.run(); daemon = process; lock.unlock() }
            catch { lock.unlock(); throw error }
            let deadline = Date().addingTimeInterval(3)
            while process.isRunning && Date() < deadline {
                if AgentAskpassSocket.reachable(socketPath) { return }
                Thread.sleep(forTimeInterval:0.01)
            }
            throw POSIXError(.ECONNREFUSED)
        } catch { stop(); throw error }
    }
    public func add(privateKey: Data, confirmation: Bool, token: String) throws {
        guard !privateKey.isEmpty,privateKey.count <= 1024*1024 else { throw POSIXError(.EINVAL) }
        var arguments = confirmation ? ["-c"] : []
        arguments.append("-")
        try run(arguments, input:privateKey, token:token)
    }
    public func removeAll() throws { try run(["-D"],input:nil,token:"") }
    private func run(_ arguments: [String], input: Data?, token: String) throws {
        lock.lock(); let running = daemon?.isRunning == true; lock.unlock()
        guard running else { throw POSIXError(.ENOTCONN) }
        let process = Process(); process.executableURL = URL(fileURLWithPath:"/usr/bin/ssh-add")
        process.arguments = arguments; process.environment = environment(token:token)
        process.standardOutput = FileHandle.nullDevice; process.standardError = FileHandle.nullDevice
        let pipe = Pipe(); process.standardInput = pipe
        guard fcntl(pipe.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1) == 0 else { throw POSIXError(.EIO) }
        let done = DispatchSemaphore(value:0); process.terminationHandler = { _ in done.signal() }
        lock.lock(); command = process; commandToken = token; lock.unlock()
        defer { lock.lock(); command = nil; commandToken = ""; lock.unlock() }
        lock.lock()
        if stopped { lock.unlock(); throw POSIXError(.ECANCELED) }
        do { try process.run(); lock.unlock() } catch { lock.unlock(); throw error }
        if let input { try pipe.fileHandleForWriting.write(contentsOf:input) }
        try pipe.fileHandleForWriting.close()
        guard done.wait(timeout:.now()+90) == .success else { process.terminate(); throw POSIXError(.ETIMEDOUT) }
        guard process.terminationStatus == 0 else { throw POSIXError(.EACCES) }
    }
    public func stop() {
        lock.lock(); let child = command, process = daemon, descriptor = lockFD
        command = nil; daemon = nil; lockFD = -1; stopped = true; lock.unlock()
        broker.stop()
        for child in [child,process].compactMap({ $0 }) where child.isRunning {
            child.terminate()
            let deadline = Date().addingTimeInterval(0.5)
            while child.isRunning && Date() < deadline { Thread.sleep(forTimeInterval:0.005) }
            if child.isRunning { kill(child.processIdentifier,SIGKILL) }
            child.waitUntilExit()
        }
        if descriptor >= 0 {
            unlink(socketPath); unlink(brokerPath)
            close(descriptor)
        }
    }
    deinit { stop() }
}

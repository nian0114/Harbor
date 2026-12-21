import AppKit
import CoreText
import CHarbor
import HarborKit

/// SFTP 双栏浏览器（FR-05/FR-19，对齐 linux hb-sftp-view.c）。
/// SftpTab.view == SftpView；每栏 select → conn → browse 三态。

enum XKind { case up, down, relay, direct, local }
enum XState { case run, done, fail, cancel, paused }

/// An accepted transfer owns its original endpoints, not the panes' later state.
struct TransferRoute {
    let sp: SftpPane?, dp: SftpPane
    let sourceFS: Fs?, targetFS: Fs
    let sourceSession: Session?, targetSession: Session?
    let sourceLocal: Bool, targetLocal: Bool
    let sourceStorage, targetStorage: TransferLocation.Storage
    let sourceEndpoint, targetEndpoint: String?
    let sourceLabel, targetLabel: String
    let logUser: String, logHostID: String?
    let destinationDirectory: String
    init?(sp: SftpPane?, dp: SftpPane, destinationDirectory: String? = nil) {
        guard dp.state == .browse, let fs = dp.fs, let cwd = dp.cwd,
              dp.isLocal || (dp.sess != nil && dp.hostId != nil),
              sp == nil || (sp!.state == .browse && sp!.fs != nil &&
                (sp!.isLocal || (sp!.sess != nil && sp!.hostId != nil))) else { return nil }
        self.sp = sp; self.dp = dp
        sourceFS = sp?.fs; targetFS = fs
        sourceSession = sp?.sess; targetSession = dp.sess
        sourceLocal = sp?.isLocal ?? true; targetLocal = dp.isLocal
        sourceStorage = sourceLocal ? .local : .remote(sp!.hostId!)
        targetStorage = targetLocal ? .local : .remote(dp.hostId!)
        sourceEndpoint = sourceLocal ? nil : sp?.ctl?.verifiedEndpointIdentity
        targetEndpoint = targetLocal ? nil : dp.ctl?.verifiedEndpointIdentity
        sourceLabel = sourceLocal ? L("本地") : sp!.hname
        targetLabel = targetLocal ? L("本地") : dp.hname
        logHostID = targetLocal ? (sourceLocal ? nil : sp?.hostId) : dp.hostId
        logUser = targetLocal ? (sp?.transferUser ?? NSUserName()) : dp.transferUser
        self.destinationDirectory = destinationDirectory ?? cwd
    }
    var isCurrent: Bool {
        dp.fs === targetFS && (targetLocal || dp.sess === targetSession)
            && (sp == nil || (sp?.fs === sourceFS && (sourceLocal || sp?.sess === sourceSession)))
    }
    func key(for entry: FsEntry) -> TransferClaims.Key {
        .init(source: .init(storage: sourceStorage, path: entry.path),
              destination: .init(storage: targetStorage,
                path: SftpKit.pathJoin(destinationDirectory, entry.name)))
    }
}

struct TransferWork {
    let entry: FsEntry
    let owner: UUID
}

/// 传输任务（linux Xfer）。
final class Xfer {
    var id = 0
    var kind: XKind = .up
    var state: XState = .run
    var skipped = false
    var finishedSequence = 0
    var rowHeight: NSLayoutConstraint?
    var buttonWidth: NSLayoutConstraint?
    weak var sp: SftpPane?
    weak var dp: SftpPane?
    var name = "", srcPath = "", dstDir = ""
    var srcLabel = "", dstLabel = ""
    var policy: Int32 = 0             // hb_sftp_conflict
    var req: UInt32 = 0
    weak var sess: Session?
    // relay
    var tmpDir: String?, tmpPath: String?
    var phase = 0                     // 0=download 1=upload
    // direct: the job owns both control channels until cleanup completes.
    var directJob: SftpDirectTransfer?
    var routeStatus = ""
    var routeDetail: String?
    var directionLabel: NSTextField?
    var actualDestination: String?
    var directFiles: UInt64 = 0
    // local copy
    var lcop: LocalCopy?
    var route: TransferRoute?
    var entry: FsEntry?
    var claimOwner: UUID?
    var cancelRequested = false
    var recordResult = true
    var notifyResult = true
    var promiseCompletion: ((Error?) -> Void)?
    var finderExport = false
    var finderHostID:String?, finderUser = ""
    // progress
    var done: UInt64 = 0, total: UInt64 = 0
    var acc: UInt64 = 0
    var t0 = Date()
    var ema = 0.0
    var emaT: Date?
    var emaDone: UInt64 = 0
    var err: String?
    var tick: Timer?
    // row UI
    var row: NSView?
    var progress: TransferProgressView?
    var statusIcon: TransferStatusIcon?
    var pct: NSTextField?
    var xbtn: NSButton?
    var pauseButton: NSButton?
    var pauseButtonWidth:NSLayoutConstraint?
    var checkpoint: SftpCheckpoint?
    var checkpointSavedAt = Date.distantPast
    var persistenceWarning = false
    var verifying = false
    var verified: UInt64 = 0, resumed: UInt64 = 0
}

/// 本地拷贝（lc_walk 等价）：256K 块、递归、不跟随链接、冲突策略、
/// 取消时清理自建目录/半成品文件。
final class LocalCopy {
    let src, dst: String
    let policy: Int32
    private let cancelLock = NSLock()
    private var cancelRequested = false
    private var workerFinished = false
    var finished: Bool {
        cancelLock.lock(); defer { cancelLock.unlock() }
        return workerFinished
    }
    var cancelled: Bool {
        cancelLock.lock(); defer { cancelLock.unlock() }
        return cancelRequested
    }
    var done: UInt64 = 0, total: UInt64 = 0
    var err: String?
    var skipped = false
    /// Called on the copy worker after each chunk; configure before run().
    var onProgress: ((UInt64, UInt64) -> Void)?
    private var nskip = 0
    private var created: [String] = []

    init(src: String, dst: String, policy: Int32) {
        self.src = src; self.dst = dst; self.policy = policy
    }
    @discardableResult
    func cancel() -> Bool {
        cancelLock.lock(); defer { cancelLock.unlock() }
        guard !workerFinished else { return false }
        cancelRequested = true
        return true
    }

    /// 后台线程执行；完成后主线程回调 ok/skip/err/cancelled。
    func run(_ finish: @escaping () -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            defer {
                self.cancelLock.lock()
                self.workerFinished = true
                self.cancelLock.unlock()
                if self.cancelled || self.err != nil { self.cleanupPartial() }
                DispatchQueue.main.async(execute: finish)
            }
            guard let st = SftpKit.statPath(self.src) else {
                self.err = String(cString: strerror(errno))
                return
            }
            guard self.validateDestination(st) else {
                return
            }
            do {
                var topSkip = false
                guard let rd = self.resolveDst(self.dst,
                        isDir: (st.st_mode & S_IFMT) == S_IFDIR,
                        skipped: &topSkip) else {
                    if topSkip { self.skipped = true }
                    else if self.err == nil {
                        self.err = L("无法解析目标路径")
                    }
                    return
                }
                self.addTotal(self.src, top: true)
                if self.walk(self.src, rd, top: true), !self.cancelled,
                   self.err == nil {
                    self.done = self.total
                }
            }
        }
    }

    private func validateDestination(_ source: stat) -> Bool {
        if let target = SftpKit.statPath(dst),
           source.st_dev == target.st_dev && source.st_ino == target.st_ino {
            err = L("不能将文件或目录复制到自身。")
            return false
        }
        if SftpKit.modeIsDir(source.st_mode) {
            let from = resolvedPath(src)
            let to = resolvedPath(dst)
            if to == from || to.hasPrefix(from.hasSuffix("/") ? from : from + "/") {
                err = L("不能将目录复制到其子目录。")
                return false
            }
        }
        return true
    }

    /// realpath requires the leaf to exist. Resolve the closest existing
    /// ancestor too, so a new destination under a symlink cannot bypass the
    /// recursive-copy guard.
    private func resolvedPath(_ path: String) -> String {
        var candidate = URL(fileURLWithPath: path).standardizedFileURL.path
        var suffix: [String] = []
        while true {
            if let resolved = Darwin.realpath(candidate, nil) {
                defer { free(resolved) }
                return suffix.reversed().reduce(String(cString: resolved)) {
                    SftpKit.pathJoin($0, $1)
                }
            }
            guard candidate != "/" else { return path }
            suffix.append((candidate as NSString).lastPathComponent)
            candidate = SftpKit.parentDir(candidate)
        }
    }

    private func addTotal(_ path: String, top: Bool) {
        guard let st = SftpKit.statPath(path, follow: top) else {
            return
        }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            if let ns = try? FileManager.default
                .contentsOfDirectory(atPath: path) {
                for n in ns { addTotal(SftpKit.pathJoin(path, n), top: false) }
            }
        } else if (st.st_mode & S_IFMT) == S_IFREG {
            total += UInt64(st.st_size)
        }
    }

    /// lc_dst：NULL+skipped=跳过，NULL+err=失败，非 NULL=目标路径。
    private func resolveDst(_ dst: String, isDir: Bool,
                            skipped: inout Bool) -> String? {
        var st = stat()
        skipped = false
        if lstat(dst, &st) != 0 { return dst }
        if isDir && (st.st_mode & S_IFMT) == S_IFDIR { return dst }
        if policy == Int32(HB_SFTP_SKIP.rawValue) {
            skipped = true; return nil
        }
        if policy == Int32(HB_SFTP_RENAME.rawValue) {
            let name = URL(fileURLWithPath: dst).lastPathComponent
            let dir = SftpKit.parentDir(dst)
            for n in 1..<1000 {
                let c = SftpKit.pathJoin(dir,
                    SftpKit.renVariant(name, isDir: isDir, n))
                var st2 = stat()
                if lstat(c, &st2) != 0 { return c }
            }
            err = L("无法生成重命名目标"); return nil
        }
        if (st.st_mode & S_IFMT) == S_IFDIR && !isDir {
            err = L("目标是目录"); return nil
        }
        return dst
    }

    /// Write a private sibling first. The destination changes only after a
    /// complete, synced copy; cancellation and all error paths unlink the temp.
    private func copyFile(_ s: String, _ d: String,
                          mode: mode_t, top: Bool) -> Bool {
        if cancelled { return false }
        let inp = Darwin.open(s, O_RDONLY)
        if inp < 0 { err = String(cString: strerror(errno)); return false }
        defer { close(inp) }
        var source = stat()
        if fstat(inp, &source) == 0, let target = SftpKit.statPath(d),
           source.st_dev == target.st_dev && source.st_ino == target.st_ino {
            err = L("不能将文件或目录复制到自身。")
            return false
        }
        var pattern = Array(SftpKit.pathJoin(SftpKit.parentDir(d),
                                             ".harbor-transfer-XXXXXX").utf8CString)
        let out = mkstemp(&pattern)
        if out < 0 {
            err = String(cString: strerror(errno))
            return false
        }
        let temporary = String(cString: pattern)
        defer { close(out); unlink(temporary) }
        let bsz = 256 * 1024
        let buf = UnsafeMutableRawPointer.allocate(byteCount: bsz,
                                                   alignment: 4096)
        defer { buf.deallocate() }
        while true {
            if cancelled { return false }
            let n = read(inp, buf, bsz)
            if n < 0 {
                if errno == EINTR { continue }
                err = String(cString: strerror(errno)); return false
            }
            if n == 0 { break }
            var w = 0
            while w < n {
                let k = write(out, buf + w, n - w)
                if k <= 0 {
                    if k < 0 && errno == EINTR { continue }
                    if k == 0 { errno = EIO }
                    err = String(cString: strerror(errno)); return false
                }
                w += k
            }
            done += UInt64(n)
            onProgress?(done, total)
        }
        guard fchmod(out, mode & 0o777) == 0 else {
            err = String(cString: strerror(errno)); return false
        }
        while fsync(out) != 0 {
            if errno == EINTR { continue }
            err = String(cString: strerror(errno)); return false
        }
        // Serialize the commit with cancel(): once cancellation wins this
        // lock, no replacement is permitted.
        cancelLock.lock(); defer { cancelLock.unlock() }
        guard !cancelRequested else { return false }
        let rc = policy == Int32(HB_SFTP_OVERWRITE.rawValue)
            ? Darwin.rename(temporary, d)
            : renamex_np(temporary, d, UInt32(RENAME_EXCL))
        if rc != 0 { err = String(cString: strerror(errno)); return false }
        // A top-level file is complete at the rename commit, even if its main
        // queue completion has not run yet. A later click cannot undo that.
        if top { workerFinished = true }
        return true
    }

    /// lc_walk：top 跟随符号链接（显式选择），递归内部跳过链接/特殊文件。
    private func walk(_ s: String, _ d: String, top: Bool) -> Bool {
        if cancelled { return false }
        guard let st = SftpKit.statPath(s, follow: top) else {
            err = String(cString: strerror(errno)); return false
        }
        if !top && (st.st_mode & S_IFMT) == S_IFLNK { nskip += 1; return true }
        if (st.st_mode & S_IFMT) == S_IFDIR {
            var sk = false
            guard let rd = resolveDst(d, isDir: true, skipped: &sk) else {
                if sk { nskip += 1; return true }
                if err == nil { err = L("无法解析目标路径") }
                return false
            }
            var ex = stat()
            if lstat(rd, &ex) != 0 {
                if Darwin.mkdir(rd, st.st_mode & 0o777) != 0 {
                    err = String(cString: strerror(errno)); return false
                }
                created.append(rd)
            }
            guard let ns = try? FileManager.default
                .contentsOfDirectory(atPath: s) else {
                err = String(cString: strerror(errno)); return false
            }
            for n in ns {
                if !walk(SftpKit.pathJoin(s, n),
                         SftpKit.pathJoin(rd, n), top: false) {
                    return false
                }
            }
            return true
        }
        if (st.st_mode & S_IFMT) != S_IFREG { nskip += 1; return true }
        var sk = false
        guard let rd = resolveDst(d, isDir: false, skipped: &sk) else {
            if sk { nskip += 1; return true }
            return false
        }
        return copyFile(s, rd, mode: st.st_mode, top: top)
    }

    /// 取消时清掉自建目录或半成品文件（lc_done 清理路径）。
    func cleanupPartial() {
        for c in created.reversed() { _ = LocalFs.rmrf(c) }
        created.removeAll()
    }
}

// ============================ toast ============================

/// 轻量 toast 条（linux hb_toast_undo_destroy / toast_action2 等价）：
/// 底部居中，文本 + 可选动作按钮，ttl 秒后自动消失。
// ============================ Pane ============================

final class SftpPane: NSObject, ConnDelegate, NSTableViewDataSource,
                      NSTableViewDelegate, NSTextFieldDelegate, NSMenuItemValidation {
    enum State { case select, conn, browse }
    unowned let v: SftpView
    let side: Int
    private(set) var state: State = .select
    private(set) var transferGeneration = UUID()

    let container = SftpPaneContainer()
    private let selectView: SftpHostPicker
    private let connView = SftpConnectionPage()
    private let browseView = NSView()

    // conn
    var ctl: ConnCtl?
    var connHostId: String?
    private var connHead: [NSView] = []
    private var hideLogBtn: HBtn?
    private var logHidden = false
    private var hadError = false
    var transferUser: String {
        let user = ctl?.sshUser ?? ""
        return user.isEmpty ? NSUserName() : user
    }

    // browse
    private(set) var isLocal = false
    private(set) var hostId: String?
    var expectedEndpointIdentity: String?
    var preferredInitialPath: String?
    private(set) var hname = ""
    private var osKey = "generic"
    var fs: Fs?
    var sess: Session?
    private var restorationLocation: SessionLayout.FileLocation?
    private var restorationGate: NSView?
    var layoutLocation: SessionLayout.FileLocation? {
        if let restorationLocation { return restorationLocation }
        guard let cwd else { return nil }
        return .init(hostID:isLocal ? nil : hostId,path:cwd)
    }
    func restoreLocation(_ location:SessionLayout.FileLocation) {
        restorationLocation = location
        let gate = NSView(); gate.wantsLayer = true; gate.layer?.hbBg = "content"
        let label = vWrappedLabel(L("已恢复 · 待连接"),font:.systemFont(ofSize:13),token:"text2")
        let button = HBtn(L("连接"),style:.primary)
        button.setAccessibilityIdentifier("sftp-restore-connect-\(side)")
        button.onTap = { [weak self] in self?.pick(location.hostID) }
        let stack = NSStackView(views:[label,button]); stack.orientation = .vertical; stack.spacing = 12
        gate.translatesAutoresizingMaskIntoConstraints = false; stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(gate); gate.addSubview(stack)
        NSLayoutConstraint.activate([
            gate.leadingAnchor.constraint(equalTo:container.leadingAnchor),gate.trailingAnchor.constraint(equalTo:container.trailingAnchor),
            gate.topAnchor.constraint(equalTo:container.topAnchor),gate.bottomAnchor.constraint(equalTo:container.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo:gate.centerXAnchor),stack.centerYAnchor.constraint(equalTo:gate.centerYAnchor)])
        restorationGate?.removeFromSuperview(); restorationGate = gate
    }
    private(set) var cwd: String?
    private var back: [String] = []
    private var fwd: [String] = []
    private var items: [FsEntry] = []
    var shown: [FsEntry] = []
    private var showHidden = true
    private var loading = false
    private var listingFailed = false
    private let listingStatus = NSTextField(labelWithString: "")
    private var transferRefresh:DispatchWorkItem?
    private var listGen: UInt = 0
    private var gen: UInt = 0
    private var backB, fwdB, upB: NSButton!
    private var crumbsBox: NSStackView!
    private var navigationHeight: NSLayoutConstraint!
    private var filterRow: NSView!
    private var filterHeight: NSLayoutConstraint!
    private let filterEntry = NSTextField()
    private var headTile: NSView?
    private var titleL: NSTextField?
    let table = SftpTable()
    private var tableScroll: NSScrollView?
    private var emptyLbl: NSTextField?

    // delete-undo / open
    private var pendDels: [FsDeleteTransaction] = []
    private var openCtxs: [OpenCtx] = []
    private var openReqs: [UInt32: OpenCtx] = [:]

    init(v: SftpView, side: Int) {
        self.v = v; self.side = side
        selectView = SftpHostPicker(side: side)
        super.init()
        build()
        setState(.select)
        table.pane = self
        NotificationCenter.default.addObserver(self, selector: #selector(hostRecordsChanged(_:)),
            name: .hbVaultChanged, object: nil)
    }

    // ---------- 状态 ----------
    func setState(_ s: State) {
        let enteringConnection = state != .conn && s == .conn
        state = s
        closeActions(restoreFocus: false)
        selectView.isHidden = s != .select
        connView.isHidden = s != .conn
        browseView.isHidden = s != .browse
        if enteringConnection { connView.animateLogEntrance() }
    }

    private func build() {
        [selectView, connView, browseView].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview($0)
        }
        NSLayoutConstraint.activate(
            [selectView, connView, browseView].flatMap { x in
                [x.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                 x.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                 x.topAnchor.constraint(equalTo: container.topAnchor),
                 x.bottomAnchor.constraint(equalTo: container.bottomAnchor)]
            })
        buildSelect(); buildConn(); buildBrowse()
    }

    // ---------- select ----------
    private func buildSelect() {
        selectView.onPick = { [weak self] id in self?.pick(id) }
    }
    @objc private func hostRecordsChanged(_ notification: Notification) {
        guard notification.userInfo?["type"] as? String == "host" else { return }
        selectView.invalidateHosts()
    }

    // ---------- conn（prototype sftpConnectPanel） ----------
    private func buildConn() {
        connView.wantsLayer = true
        connView.layer?.hbBg = "content"
        // head：os tile + name + sub + 隐藏日志（居中 max 430）
        let head = connView.header
        head.setAccessibilityIdentifier("sftp-conn-head-\(side)")
        connView.setAccessibilityIdentifier("sftp-conn-scroll-\(side)")
        connView.logCard.setAccessibilityIdentifier("sftp-conn-log-\(side)")
        connView.actions.setAccessibilityIdentifier("sftp-conn-actions-\(side)")
        connHead.append(head)
        let hb = HBtn(L("隐藏日志"), style: .gray, sm: true)
        hb.target = self
        hb.action = #selector(toggleLog)
        hb.translatesAutoresizingMaskIntoConstraints = false
        hb.setAccessibilityIdentifier("sftp-hidelog-\(side)")
        hideLogBtn = hb
        head.addSubview(hb)
        sizeBtn(hb)
        NSLayoutConstraint.activate([
            hb.trailingAnchor.constraint(equalTo: head.trailingAnchor),
            hb.centerYAnchor.constraint(equalTo: head.centerYAnchor),
        ])
        let foot = connView.actions
        let cb = HBtn(L("关闭"), style: .gray)
        cb.target = self
        cb.action = #selector(connClose)
        cb.translatesAutoresizingMaskIntoConstraints = false
        cb.setAccessibilityIdentifier("sftp-close-\(side)")
        foot.addSubview(cb)
        sizeBtn(cb)
        let rb = HBtn(L("重新开始"), style: .primary)
        rb.target = self
        rb.action = #selector(connRetry)
        rb.translatesAutoresizingMaskIntoConstraints = false
        rb.setAccessibilityIdentifier("sftp-retry-\(side)")
        foot.addSubview(rb)
        sizeBtn(rb)
        NSLayoutConstraint.activate([
            cb.leadingAnchor.constraint(equalTo: foot.leadingAnchor),
            cb.centerYAnchor.constraint(equalTo: foot.centerYAnchor),
            rb.trailingAnchor.constraint(equalTo: foot.trailingAnchor),
            rb.centerYAnchor.constraint(equalTo: foot.centerYAnchor),
        ])
    }
    private func sizeBtn(_ b: HBtn) {
        b.constrainToContent()
    }
    private func connReset() {
        hadError = false
        connView.reset()
        logHidden = false
        setLogHidden(false)
    }
    private func setLogHidden(_ h: Bool) {
        connView.setLogsHidden(h)
        hideLogBtn?.titleText = h ? L("显示日志") : L("隐藏日志")
    }
    @objc private func toggleLog() {
        logHidden.toggle()
        setLogHidden(logHidden)
    }
    @objc private func connClose() {
        teardownConn()
        setState(.select)
    }
    @objc private func connRetry() {
        let id = connHostId
        pick(id)
    }
    private func connError(_ title: String, details: String?, code: Int) {
        v.transferDestinationFailed(self)
        hadError = true
        appendLog(title.isEmpty ? L("连接失败") : title, err: true)
        if let d = details, !d.isEmpty { appendLog(d, err: true) }
    }
    @objc private func editHost() {
        guard let id = connHostId else { return }
        v.hostEditor?(id)
    }

    // ---------- ConnDelegate ----------
    func conn(_ c: ConnCtl, stage idx: Int, line: String, mark: Character) {
        guard ctl === c else { return }
        appendLog(line, err: mark == "e")
    }
    private func appendLog(_ line: String, err: Bool) {
        connView.append(line, error: err)
    }
    func connSession(_ c: ConnCtl, _ s: Session) {
        guard ctl === c else { return }
        sess = s
        hb_sftp_set_concurrency(s.sess, Int32(v.conc))
        s.onEvent = { [weak self] ev in
            guard let self else { return }
            var e = ev
            if self.ctl?.handleEvent(&e) == true { return }
            if let rf = self.fs as? RemoteFs, rf.handleEvent(&e) { return }
            if ev.type == HB_SESS_EV_SFTP, let r = ev.sftp {
                // "打开"下载 → openReqs；其余 → 传输队列
                if let oc = self.openReqs[r.pointee.req] {
                    self.openDone(oc: oc, r: r.pointee)
                } else {
                    self.v.xferDispatch(self, r.pointee)
                }
            }
        }
        s.drain()
    }
    func connConnected(_ c: ConnCtl) {
        guard ctl === c, sess != nil else { return }
        if let expectedEndpointIdentity,c.verifiedEndpointIdentity != expectedEndpointIdentity {
            connFailed(c,code:0,title:L("原连接已变化，未读取远端文件"),details:nil)
            return
        }
        fs = RemoteFs(sess: sess!)
        let generation = transferGeneration
        fs?.realpath(nil) { [weak self] r in
            guard let self, self.ctl === c, self.transferGeneration == generation else { return }
            if !r.ok { self.v.transferDestinationFailed(self) }
            if let preferred = self.preferredInitialPath {
                guard r.ok,let home = r.path,let path = SftpKit.remotePath(preferred,home:home) else {
                    self.connFailed(c,code:0,title:L("无法解析远端文件目录"),details:r.message); return
                }
                self.browseTo(path,nav:true)
            } else { self.browseTo(self.restorationLocation?.path ?? (r.ok ? (r.path ?? "/") : "/"), nav:true) }
        }
    }
    func connFailed(_ c: ConnCtl, code: Int, title: String,
                    details: String?) {
        guard ctl === c else { return }
        connError(title, details: details, code: code)
        v.xferFailSession(sess, title.isEmpty ? L("连接失败") : title)
    }
    func connDisconnected(_ c: ConnCtl) {
        guard ctl === c else { return }
        cancelPendingDeletes()
        setState(.conn)
        connError(L("连接已断开"), details: nil, code: 0)
        v.xferFailSession(sess, L("连接已断开"))
        sess = nil
    }
    func connExited(_ c: ConnCtl, code: Int, reason: String) {
        connDisconnected(c)
    }
    func connOSInfo(_ c: ConnCtl, id: String, pretty: String) {}

    // ---------- 生命周期 ----------
    func teardownConn() {
        closeActions(restoreFocus: false)
        v.cancelPendingTransfers(in: self)
        v.xferFailSession(sess, L("连接已断开"))
        transferGeneration = UUID()
        // Direct helpers may retain this Session beyond the pane's lifetime.
        // Their registry drains independently; ordinary callbacks must detach.
        sess?.onEvent=nil
        sess = nil
        for (_, oc) in openReqs { oc.free() }
        openReqs.removeAll()
        openCtxs.forEach { $0.free() }
        openCtxs.removeAll()
        // A disconnect cannot guarantee completion of remote requests. Cancel
        // uncommitted deletes before invalidating the original filesystem.
        cancelPendingDeletes()
        fs?.invalidate(); fs = nil
        if let c = ctl { ctl = nil; c.delegate = nil; c.cancel(); c.join() }
        resetListing()
        cwd = nil
        gen &+= 1
    }

    func resetAfterVaultWipe() {
        restorationLocation = nil; restorationGate?.removeFromSuperview(); restorationGate = nil
        teardownConn()
        connHostId = nil; hostId = nil
        hname = ""; osKey = "generic"; isLocal = false
        back.removeAll(); fwd.removeAll()
        filterEntry.stringValue = ""
        showHidden = true
        setFilterVisible(false)
        selectView.reset()
        connReset()
        setConnHead(name: "", sub: "")
        setState(.select)
    }

    /// pane_pick：nil → Local（直接浏览 home）。
    func pick(_ hid: String?) {
        restorationGate?.removeFromSuperview(); restorationGate = nil
        if restorationLocation?.hostID != hid { restorationLocation = nil }
        SessionLayoutEvents.changed()
        teardownConn()
        connHostId = hid
        hostId = hid
        back.removeAll(); fwd.removeAll()
        guard let hid else {
            isLocal = true
            hname = L("本地"); osKey = "local"
            connReset()
            setConnHead(name: hname, sub: L("本机文件系统"))
            setState(.conn)
            appendLog(L("正在打开本地文件系统…"), err: false)
            let local = LocalFs(), generation = transferGeneration
            fs = local
            local.realpath(nil) { [weak self, weak local] r in
                guard let self, let local, self.fs === local, self.transferGeneration == generation else { return }
                if !r.ok { self.v.transferDestinationFailed(self) }
                self.appendLog(r.ok ? "SFTP ready · " + (r.path ?? NSHomeDirectory()) : L("连接失败"), err: !r.ok)
                self.browseTo(self.preferredInitialPath ?? self.restorationLocation?.path ?? (r.ok ? (r.path ?? NSHomeDirectory()) : "/"),nav:true)
            }
            return
        }
        isLocal = false
        if let h = Vault.shared.get(hid) {
            let nm = hb_obj_get_str(h, "name").str
            let ad = hb_obj_get_str(h, "address").str
            let po = hb_obj_get_int(h, "port", 22)
            let os = hb_obj_get_str(h, "os").str
            hname = nm.isEmpty ? hid : nm
            osKey = (!os.isEmpty && os != "auto") ? os : "generic"
            setConnHead(name: hname,
                        sub: "SFTP · SSH \(ad.isEmpty ? "?" : ad):\(po)")
            hb_obj_free(h)
        } else {
            hname = hid; osKey = "generic"
            setConnHead(name: hid, sub: "SFTP")
        }
        connReset()
        setState(.conn)
        if ctl == nil {
            let c = ConnCtl(mode: .sftp, hostId: hid,
                            window: container.window)
            c.delegate = self
            ctl = c
        }
        ctl?.start(rows: 24, cols: 80)
    }
    private func setConnHead(name: String, sub: String) {
        let head = connHead[0]
        head.subviews.filter { $0 !== hideLogBtn }
            .forEach { $0.removeFromSuperview() }
        let tile = Palette.osTileView(osKey, size: 38)
        tile.translatesAutoresizingMaskIntoConstraints = false
        head.addSubview(tile)
        let col = NSStackView()
        col.orientation = .vertical
        col.spacing = 1
        col.alignment = .leading
        let t = InheritingTextField(labelWithString: name)
        t.hbText = "inherit"
        t.font = .systemFont(ofSize: 14, weight: .bold)
        t.lineBreakMode = .byTruncatingTail
        let s = NSTextField(labelWithString: sub)
        s.font = .systemFont(ofSize: 12)
        s.hbText = "text3"
        col.addArrangedSubview(t); col.addArrangedSubview(s)
        col.translatesAutoresizingMaskIntoConstraints = false
        head.addSubview(col)
        NSLayoutConstraint.activate([
            tile.leadingAnchor.constraint(equalTo: head.leadingAnchor),
            tile.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            col.leadingAnchor.constraint(equalTo: tile.trailingAnchor,
                                         constant: 12),
            col.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            col.trailingAnchor.constraint(lessThanOrEqualTo: hideLogBtn!.leadingAnchor, constant: -8),
        ])
    }

    // ---------- browse 构建 ----------
    private func buildBrowse() {
        browseView.wantsLayer = true
        browseView.layer?.hbBg = "content"
        // head：tile + title + Filter + Actions▾（prototype sftp-head）
        let head = NSView()
        head.translatesAutoresizingMaskIntoConstraints = false
        browseView.addSubview(head)
        head.setAccessibilityIdentifier("sftp-browse-head-\(side)")
        let tile = Palette.osTileView("generic", size: 30)
        tile.translatesAutoresizingMaskIntoConstraints = false
        headTile = tile
        head.addSubview(tile)
        let t = InheritingTextField(labelWithString: "")
        t.hbText = "inherit"
        t.font = .systemFont(ofSize: 13.5, weight: .bold)
        t.translatesAutoresizingMaskIntoConstraints = false
        t.lineBreakMode = .byTruncatingTail
        t.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        t.setAccessibilityIdentifier("sftp-title-\(side)")
        titleL = t
        head.addSubview(t)
        let fb = HBtn(L("筛选"), style: .ghost, sm: true, icon: "search")
        fb.target = self
        fb.action = #selector(toggleFilter)
        fb.translatesAutoresizingMaskIntoConstraints = false
        fb.setAccessibilityIdentifier("sftp-filter-\(side)")
        head.addSubview(fb)
        sizeBtn(fb)
        listingStatus.translatesAutoresizingMaskIntoConstraints = false
        listingStatus.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        listingStatus.hbText = "text2"
        listingStatus.lineBreakMode = .byTruncatingTail
        head.addSubview(listingStatus)
        let mb = HBtn(L("操作 ▾"), style: .ghost, sm: true)
        mb.focusRingType = .none
        mb.target = self
        mb.action = #selector(showActions(_:))
        mb.translatesAutoresizingMaskIntoConstraints = false
        mb.setAccessibilityIdentifier("sftp-actions-\(side)")
        head.addSubview(mb)
        sizeBtn(mb)
        NSLayoutConstraint.activate([
            head.topAnchor.constraint(equalTo: browseView.topAnchor,
                                      constant: 12),
            head.leadingAnchor.constraint(equalTo: browseView.leadingAnchor,
                                          constant: 16),
            head.trailingAnchor.constraint(
                equalTo: browseView.trailingAnchor, constant: -16),
            head.heightAnchor.constraint(equalToConstant: 30),
            tile.leadingAnchor.constraint(equalTo: head.leadingAnchor),
            tile.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            t.leadingAnchor.constraint(equalTo: tile.trailingAnchor,
                                       constant: 10),
            t.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            t.trailingAnchor.constraint(lessThanOrEqualTo: listingStatus.leadingAnchor, constant: -10),
            listingStatus.trailingAnchor.constraint(equalTo: fb.leadingAnchor),
            listingStatus.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            mb.trailingAnchor.constraint(equalTo: head.trailingAnchor),
            mb.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            fb.trailingAnchor.constraint(equalTo: mb.leadingAnchor,
                                         constant: -10),
            fb.centerYAnchor.constraint(equalTo: head.centerYAnchor),
        ])
        // filter row（默认隐藏）
        let fr = NSView()
        fr.translatesAutoresizingMaskIntoConstraints = false
        browseView.addSubview(fr)
        filterRow = fr
        let box = SftpFilterBox(entry: filterEntry, placeholder: L("过滤文件名…"))
        box.setAccessibilityIdentifier("sftp-filterbox-\(side)")
        fr.addSubview(box)
        filterEntry.target = self
        filterEntry.action = #selector(filterChanged)
        filterEntry.delegate = self
        filterEntry.setAccessibilityIdentifier("sftp-filterfield-\(side)")
        filterHeight = fr.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            fr.topAnchor.constraint(equalTo: head.bottomAnchor,
                                    constant: 12),
            fr.leadingAnchor.constraint(equalTo: browseView.leadingAnchor,
                                        constant: 16),
            fr.trailingAnchor.constraint(
                equalTo: browseView.trailingAnchor, constant: -16),
            filterHeight,
            box.topAnchor.constraint(equalTo: fr.topAnchor),
            box.leadingAnchor.constraint(equalTo: fr.leadingAnchor),
            box.trailingAnchor.constraint(equalTo: fr.trailingAnchor),
        ])
        fr.isHidden = true
        // nav row：‹ › ↑ + crumbs（prototype navbtn / crumb）
        let nav = NSStackView()
        nav.orientation = .horizontal
        nav.spacing = 6
        nav.translatesAutoresizingMaskIntoConstraints = false
        browseView.addSubview(nav)
        func navBtn(_ glyph: String, _ sel: Selector, _ id: String) -> NSButton {
            let b = NavGlyph(glyph)
            b.target = self
            b.action = sel
            b.translatesAutoresizingMaskIntoConstraints = false
            b.widthAnchor.constraint(equalToConstant: b.intrinsicContentSize.width).isActive = true
            b.heightAnchor.constraint(equalToConstant: 23).isActive = true
            b.setAccessibilityIdentifier(id)
            nav.addArrangedSubview(b)
            return b
        }
        backB = navBtn("‹", #selector(goBack), "sftp-back-\(side)")
        fwdB = navBtn("›", #selector(goFwd), "sftp-fwd-\(side)")
        upB = navBtn("↑", #selector(goUp), "sftp-up-\(side)")
        let cb = NSStackView()
        cb.orientation = .horizontal
        cb.spacing = 6
        cb.translatesAutoresizingMaskIntoConstraints = false
        crumbsBox = cb
        let crumbScroll = SftpCrumbScroll(stack: cb)
        crumbScroll.setAccessibilityIdentifier("sftp-crumb-scroll-\(side)")
        crumbScroll.translatesAutoresizingMaskIntoConstraints = false
        nav.addArrangedSubview(crumbScroll)
        navigationHeight=nav.heightAnchor.constraint(equalToConstant:23)
        NSLayoutConstraint.activate([
            nav.topAnchor.constraint(equalTo: fr.bottomAnchor),
            nav.leadingAnchor.constraint(equalTo: browseView.leadingAnchor,
                                         constant: 16),
            nav.trailingAnchor.constraint(
                equalTo: browseView.trailingAnchor, constant: -16),
            navigationHeight,
        ])
        // table
        let scr = SftpFilesScroll()
        scr.translatesAutoresizingMaskIntoConstraints = false
        scr.scrollerStyle = .overlay
        scr.hasVerticalScroller = true
        scr.hasHorizontalScroller = true
        scr.autohidesScrollers = true
        scr.drawsBackground = true
        scr.backgroundColor = Theme.dyn("content")
        scr.setAccessibilityIdentifier("sftp-files-scroll-\(side)")
        tableScroll = scr
        let cols: [(String, String, CGFloat, Bool)] = [
            ("name", L("名称"), 220, true),
            ("mtime", L("修改时间"), 135, false),
            ("size", L("大小"), 85, false),
            ("kind", L("类型"), 75, false),
            ("mode", L("权限"), 105, false),
        ]
        for (id, tt, w, grow) in cols {
            let c = NSTableColumn(identifier: .init(id))
            c.title = tt
            c.width = w
            if !grow { c.resizingMask = .userResizingMask }
            c.minWidth = grow ? 100 : min(w, 70)
            c.sortDescriptorPrototype = NSSortDescriptor(key: id,
                                                         ascending: true)
            table.addTableColumn(c)
        }
        // name 列随宽度伸展（linux expand=TRUE）
        table.columnAutoresizingStyle = .noColumnAutoresizing
        table.style = .plain
        table.headerView = SftpHeaderView(frame: NSRect(x: 0, y: 0, width: 600, height: 32))
        table.cornerView = SftpHeaderCorner()
        table.dataSource = self
        table.delegate = self
        table.rowHeight = SftpFileCell.rowHeight
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.backgroundColor = Theme.dyn("content")
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.doubleAction = #selector(rowActivated)
        table.target = self
        table.setAccessibilityIdentifier("sftp-table-\(side)")
        table.registerForDraggedTypes([.string, .fileURL])
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.setDraggingSourceOperationMask(.copy, forLocal: true)
        scr.documentView = table
        browseView.addSubview(scr)
        let el = NSTextField(labelWithString: L("空目录 / 无匹配文件"))
        el.font = .systemFont(ofSize: 12.5)
        el.hbText = "text3"
        el.translatesAutoresizingMaskIntoConstraints = false
        emptyLbl = el
        el.setAccessibilityIdentifier("sftp-file-empty-\(side)")
        browseView.addSubview(el)
        NSLayoutConstraint.activate([
            scr.topAnchor.constraint(equalTo: nav.bottomAnchor, constant: 10),
            scr.leadingAnchor.constraint(equalTo: browseView.leadingAnchor),
            scr.trailingAnchor.constraint(
                equalTo: browseView.trailingAnchor),
            scr.bottomAnchor.constraint(equalTo: browseView.bottomAnchor),
            el.centerXAnchor.constraint(equalTo: scr.centerXAnchor),
            // NSScrollView tiles its clip view with frames, outside Auto Layout.
            // An anchor to that clip view can stay at its pre-tile origin and
            // draw the empty message over the header in the actual window.
            el.topAnchor.constraint(equalTo: scr.topAnchor, constant: 32 + 22),
        ])
        // ctx 菜单
        let cm = NSMenu()
        for (tt, sel) in [
            (L("打开"), #selector(actOpen)),
            (L("复制到对侧栏"), #selector(actCopy)),
            (L("重命名…"), #selector(actRename)),
            (L("删除"), #selector(actDelete)),
            (L("新建文件夹…"), #selector(actMkdir)),
            (L("修改权限…"), #selector(actChmod)),
            (L("刷新"), #selector(actRefresh)),
            (L("全选"), #selector(actSelectAll)),
            (L("显示隐藏文件"), #selector(actHidden)),
        ] as [(String, Selector)] {
            let i = cm.addItem(withTitle: tt, action: sel,
                               keyEquivalent: "")
            i.target = self
        }
        table.menu = cm
    }

    // ---------- 列表模型 ----------
    /// shown 代次：applyShown/rebuildShown 每次递增，后台算完的过期
    /// 结果（filter 连打、翻页中途）直接丢弃，只有最新一代写回。
    private var shownGen: UInt = 0
    /// 过滤 + 排序的纯计算（后台线程可跑；目录恒在前，同 linux
    /// dirfirst+cols）。2000 条 localized 排序在 debug 下单列 ~0.7s。
    private static func computeShown(_ src: [FsEntry], hidden: Bool,
                                     q: String, key: SftpKit.SortKey,
                                     asc: Bool) -> [FsEntry] {
        var f = src
        if !hidden { f = f.filter { !$0.name.hasPrefix(".") } }
        if !q.isEmpty {
            f = f.filter { $0.name.lowercased().contains(q) }
        }
        return SftpKit.sortEntries(f, key: key, ascending: asc,
            isDir: { $0.isDir }, name: { $0.name },
            value: { e in
                switch key {
                case .mtime: return e.mtime
                case .size: return Int64(e.size)
                case .mode: return Int64(e.mode & 0o777)
                default: return 0
                }
            })
    }
    private func updateListingStatus() {
        let active = pendDels.filter { $0.fs === fs && $0.cwd == cwd }
        let running = active.filter { $0.state == .committing }
        let message: String
        if !running.isEmpty {
            message = String(format: L("正在删除，已处理 %d/%d"),
                             running.reduce(0) { $0 + $1.processed },
                             running.reduce(0) { $0 + $1.entries.count })
        } else if let pending = active.first(where: { $0.state == .pending }) {
            message = String(format: L("等待删除 %d 个项目"), pending.entries.count)
        } else if loading {
            message = L("正在读取目录…")
        } else if listingFailed {
            message = L("读取目录失败")
        } else {
            message = ""
        }
        listingStatus.stringValue = shown.isEmpty ? "" : message
        emptyLbl?.isHidden = !shown.isEmpty
        emptyLbl?.stringValue = message.isEmpty ? L("空目录 / 无匹配文件") : message
    }

    /// shown 写回后的表刷新：全量 reloadData 会把全部可见 rowview
    /// 销毁重建（debug ~5ms/行）；行数变化通知 + 仅重载可见行即可，
    /// 离屏行滚动到视野时由 viewFor 惰性生成。
    private func reloadVisible() {
        updateListingStatus()
        table.noteNumberOfRowsChanged()
        let r = table.rows(in: table.visibleRect)
        guard r.length > 0, let range = Range(r) else {
            table.reloadData()
            return
        }
        table.reloadData(
            forRowIndexes: IndexSet(range),
            columnIndexes: IndexSet(integersIn:
                0..<table.numberOfColumns))
    }
    /// shown = items 过滤 + 排序：主线程只拍快照和写回，计算在后台。
    func applyShown() {
        let src = items
        let hidden = showHidden
        let q = filterEntry.stringValue.trimmingCharacters(
            in: .whitespaces).lowercased()
        let sd = table.sortDescriptors.first
        let key = SftpKit.SortKey(raw: sd?.key ?? "name")
        let asc = sd?.ascending ?? true
        shownGen &+= 1
        let g = shownGen
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = Self.computeShown(src, hidden: hidden, q: q,
                                        key: key, asc: asc)
            DispatchQueue.main.async {
                guard let self, self.shownGen == g else { return }
                self.installShown(out)
            }
        }
    }
    func refresh(showFeedback: Bool = false) {
        transferRefresh?.cancel();transferRefresh=nil
        guard let fs, let cwd else { return }
        loading = true
        listingFailed = false
        updateListingStatus()
        let g = { () -> UInt in self.gen &+= 1; return self.gen }()
        let lgen = { () -> UInt in self.listGen &+= 1; return self.listGen }()
        fs.list(cwd) { [weak self] r in
            guard let self, self.listGen == lgen,
                  self.fs === fs, self.cwd == cwd else { return }
            if !r.ok {
                self.loading = false
                self.listingFailed = true
                self.updateListingStatus()
                self.v.toast(L("读取目录失败") + ": " +
                             (r.message ?? L("未知错误")), kind: .err)
                return
            }
            self.rebuildShown(r.entries, cwd: cwd, lgen: lgen) { [weak self] in
                if showFeedback { self?.v.toast(L("目录已刷新")) }
            }
        }
        _ = g
    }
    func refreshAfterTransfer() {
        guard transferRefresh == nil,let fs,let cwd else { return }
        let generation=transferGeneration
        let listing=listGen
        let work=DispatchWorkItem { [weak self] in
            guard let self,self.listGen == listing else { return }
            self.transferRefresh=nil
            guard self.operationContextMatches(fs:fs,directory:cwd,generation:generation) else { return }
            self.refresh()
        }
        transferRefresh=work
        DispatchQueue.main.asyncAfter(deadline:.now()+0.12,execute:work)
    }
    /// 大目录（2000+）：entry 重建 + 过滤 + 排序一次性在后台算完
    /// （原逐条 FsEntry 重建 + applyShown 各一遍，debug 下合计 ~1s
    /// 主线程），回主线程一次提交 items+shown+reloadData。
    private func rebuildShown(_ es: [FsEntry], cwd: String, lgen: UInt,
                              installed: (() -> Void)? = nil) {
        let suppressed = Set(pendDels.filter {
            $0.fs === fs && $0.cwd == cwd &&
                ($0.state == .pending || $0.state == .committing)
        }.flatMap(\.paths))
        let hidden = showHidden
        let q = filterEntry.stringValue.trimmingCharacters(
            in: .whitespaces).lowercased()
        let sd = table.sortDescriptors.first
        let key = SftpKit.SortKey(raw: sd?.key ?? "name")
        let asc = sd?.ascending ?? true
        shownGen &+= 1
        let g = shownGen
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // 一次性替换（linux splice 大目录修复同义）
            var out: [FsEntry] = []
            out.reserveCapacity(es.count)
            for e in es {
                if e.name == "." || e.name == ".." ||
                   e.name.contains("/") { continue }
                let path = SftpKit.pathJoin(cwd, e.name)
                if suppressed.contains(path) { continue }
                out.append(FsEntry(name: e.name,
                    path: path,
                    size: e.size, mtime: e.mtime, mode: e.mode,
                    isDir: e.isDir, isLink: e.isLink, identity: e.identity))
            }
            let sh = Self.computeShown(out, hidden: hidden, q: q,
                                       key: key, asc: asc)
            DispatchQueue.main.async {
                guard let self, self.listGen == lgen else { return }
                // Filtering or deleting while sorting invalidates the snapshot,
                // but the directory result still belongs to this navigation.
                guard self.shownGen == g else {
                    self.rebuildShown(es, cwd: cwd, lgen: lgen, installed: installed)
                    return
                }
                self.loading = false
                self.items = out
                self.installShown(sh)
                installed?()
            }
        }
    }
    private func installShown(_ entries: [FsEntry]) {
        // Keep object paths, not row indexes, across filtering and reordering.
        let selected = Set(selItems().map(\.path))
        shown = entries
        table.deselectAll(nil)
        reloadVisible()
        guard !selected.isEmpty else { return }
        let indexes = IndexSet(entries.indices.filter { selected.contains(entries[$0].path) })
        table.selectRowIndexes(indexes, byExtendingSelection: false)
    }
    private func resetListing() {
        transferRefresh?.cancel();transferRefresh=nil
        listGen &+= 1
        shownGen &+= 1
        table.deselectAll(nil)
        items.removeAll()
        shown.removeAll()
        table.reloadData()
    }
    private func navSync() {
        backB.isEnabled = !back.isEmpty
        fwdB.isEnabled = !fwd.isEmpty
        upB.isEnabled = cwd != nil && cwd != "/"
        for s in crumbsBox.arrangedSubviews {
            crumbsBox.removeArrangedSubview(s)
            s.removeFromSuperview()
        }
        var height:CGFloat=23
        for (i, c) in SftpKit.crumbs(cwd ?? "/").enumerated() {
            if i > 0 {
                let sep = NSTextField(labelWithString: "›")
                sep.font = .systemFont(ofSize: 12.5)
                sep.hbText = "text3"
                crumbsBox.addArrangedSubview(sep)
            }
            let b = CrumbChip(c.label)
            b.target = self
            b.action = #selector(crumb(_:))
            b.setAccessibilityIdentifier("sftp-crumb-\(side)")
            b.identifier = .init(c.path)
            b.translatesAutoresizingMaskIntoConstraints = false
            b.widthAnchor.constraint(
                equalToConstant: b.intrinsicContentSize.width)
                .isActive = true
            let size=b.intrinsicContentSize
            b.heightAnchor.constraint(equalToConstant:size.height).isActive = true
            height=max(height,size.height)
            crumbsBox.addArrangedSubview(b)
        }
        navigationHeight.constant=height
        crumbsBox.enclosingScrollView?.invalidateIntrinsicContentSize()
        crumbsBox.enclosingScrollView?.needsLayout = true
        titleL?.stringValue = isLocal
            ? "\(L("本地")) · \(cwd ?? NSHomeDirectory())" : hname
        syncHeadTile()
    }
    private func syncHeadTile() {
        guard let old = headTile, let head = old.superview,
              let tl = titleL else { return }
        let tile = Palette.osTileView(isLocal ? "local" : osKey, size: 30)
        tile.translatesAutoresizingMaskIntoConstraints = false
        head.addSubview(tile)
        NSLayoutConstraint.activate([
            tile.leadingAnchor.constraint(equalTo: head.leadingAnchor),
            tile.centerYAnchor.constraint(equalTo: head.centerYAnchor),
            tl.leadingAnchor.constraint(equalTo: tile.trailingAnchor,
                                        constant: 10),
        ])
        old.removeFromSuperview()
        headTile = tile
    }
    func browseTo(_ path: String, nav: Bool) {
        restorationLocation = nil
        SessionLayoutEvents.changed()
        let target = path.isEmpty ? "/" : path
        if target != cwd { resetListing() }
        if nav, let c = cwd { back.append(c); fwd.removeAll() }
        cwd = target
        setState(.browse)
        navSync()
        refresh()
        v.transferDestinationReady(self)
    }
    @objc private func crumb(_ b: NSButton) {
        guard let p = b.identifier?.rawValue, p != cwd else { return }
        browseTo(p, nav: true)
    }
    @objc private func goUp() {
        guard let c = cwd else { return }
        guard c != "/" else { v.toast(L("已到根目录")); return }
        browseTo(SftpKit.parentDir(c), nav: true)
    }
    @objc private func goBack() {
        guard let t = back.popLast() else { return }
        if let c = cwd { fwd.append(c) }
        browseTo(t, nav: false)
    }
    @objc private func goFwd() {
        guard let t = fwd.popLast() else { return }
        if let c = cwd { back.append(c) }
        browseTo(t, nav: false)
    }
    // ---------- Actions 下拉（prototype .menu） ----------
    private var menuPanel: NSView?
    private var menuMonitor: Any?
    private var menuObservers: [NSObjectProtocol] = []
    private var menuFocus: FocusBookmark?
    @objc private func showActions(_ b: NSButton) {
        closeActions()
        guard let window = container.window, let cv = window.contentView else { return }
        VMenuSurface.dismissExisting(in: window)
        // AppKit's shared field editor can draw above a sibling overlay. End
        // editing before attaching the menu, retaining the query and selection
        // for Escape without leaving a native focus ring across the first row.
        menuFocus = FocusBookmark(window: window)
        if !window.makeFirstResponder(b) { window.makeFirstResponder(nil) }
        let hasSel = !selItems().isEmpty
        let rows: [(String, Selector?, Bool, Bool)] = [
            (L("打开"), #selector(actOpen), hasSel, false),
            (L("复制到对侧栏"), #selector(actCopy), hasSel, false),
            (L("重命名…"), #selector(actRename), hasSel, false),
            (L("删除"), #selector(actDelete), hasSel, true),
            ("", nil, false, false),
            (L("刷新"), #selector(actRefresh), true, false),
            (L("新建文件夹…"), #selector(actMkdir), true, false),
            (showHidden ? L("不显示隐藏文件") : L("显示隐藏文件"),
             #selector(actHidden), true, false),
            (L("修改权限…"), #selector(actChmod), hasSel, false),
            (L("全选"), #selector(actSelectAll), true, false),
            ("", nil, false, false),
            (L("关闭此栏"), #selector(actClosePane), true, true),
        ]
        let panel = VMenuSurface()
        panel.dismissMenu = { [weak self, weak panel] in
            guard let self, let panel, self.menuPanel === panel else { return }
            self.closeActions(restoreFocus: false)
        }
        panel.wantsLayer = true
        panel.layer?.hbBg = "card"
        panel.layer?.cornerRadius = 10
        if #available(macOS 14, *) { panel.clipsToBounds = false }
        panel.layer?.masksToBounds = false
        panel.layer?.borderWidth = 1
        panel.layer?.hbBorder = "overlayBorder"
        vApplyPopupShadow(panel, radius: 10)
        let stack = FlippedStack()
        stack.orientation = .vertical
        stack.spacing = 0
        // CSS padding is inside the one-point border: rows begin at seven.
        stack.edgeInsets = NSEdgeInsets(top: 7, left: 7,
                                      bottom: 7, right: 7)
        panel.addSubview(stack)
        var h: CGFloat = 14
        for (i, r) in rows.enumerated() {
            if r.1 == nil {
                let sep = NSView()
                sep.translatesAutoresizingMaskIntoConstraints = false
                stack.addArrangedSubview(sep)
                sep.heightAnchor.constraint(equalToConstant: 11).isActive = true
                sep.leadingAnchor.constraint(
                    equalTo: stack.leadingAnchor, constant: 7).isActive = true
                sep.trailingAnchor.constraint(
                    equalTo: stack.trailingAnchor, constant: -7).isActive = true
                let ln = NSView()
                ln.wantsLayer = true
                ln.layer?.hbBg = "line"
                ln.translatesAutoresizingMaskIntoConstraints = false
                sep.addSubview(ln)
                NSLayoutConstraint.activate([
                    ln.centerYAnchor.constraint(equalTo: sep.centerYAnchor),
                    ln.leadingAnchor.constraint(
                        equalTo: sep.leadingAnchor, constant: 8),
                    ln.trailingAnchor.constraint(
                        equalTo: sep.trailingAnchor, constant: -8),
                    ln.heightAnchor.constraint(equalToConstant: 1),
                ])
                h += 11
                continue
            }
            let it = MenuItem(r.0, red: r.3, enabled: r.2)
            it.fire = { [weak self, weak panel] in
                guard let self, let panel, self.menuPanel === panel else { return }
                self.closeActions(restoreFocus: false)
                if let s = r.1 { self.perform(s) }
            }
            it.onCancel = { [weak self, weak panel] in
                guard let self, let panel, self.menuPanel === panel else { return }
                self.closeActions(restoreFocus: false)
            }
            it.setAccessibilityIdentifier("sftp-menuitem-\(side)-\(i)")
            it.translatesAutoresizingMaskIntoConstraints = false
            stack.addArrangedSubview(it)
            it.widthAnchor.constraint(equalToConstant: 196).isActive = true
            it.heightAnchor.constraint(equalToConstant: it.rowHeight).isActive = true
            h += it.rowHeight
        }
        panel.frame = NSRect(x: 0, y: 0, width: 210, height: h)
        stack.frame = panel.bounds
        stack.autoresizingMask = [.width, .height]
        panel.setAccessibilityIdentifier("sftp-menu-\(side)")
        WindowOverlay.attach(panel, to: cv, order: .menu)
        menuPanel = panel
        func position() {
            cv.layoutSubtreeIfNeeded()
            let r = b.convert(b.bounds, to: cv)
            let x = max(cv.bounds.minX + 8, min(r.maxX - 210, cv.bounds.maxX - 218))
            let below = cv.isFlipped ? r.maxY - cv.bounds.minY : cv.bounds.maxY - r.minY
            let top = max(8, min(below + 4, cv.bounds.height - h - 8))
            let y = cv.isFlipped ? cv.bounds.minY + top : cv.bounds.maxY - top - h
            panel.frame.origin = NSPoint(x: x, y: y)
            vUpdatePopupShadow(panel, radius: 10)
        }
        position()
        menuObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification,
            object: window, queue: .main) { _ in position() })
        menuObservers.append(NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
            object: window, queue: .main) { [weak self] _ in self?.closeActions(restoreFocus: false) })
        let clicks = MenuClickDismissal()
        menuMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .leftMouseUp, .keyDown]) {
            [weak self, weak panel] ev in
            guard let self, let panel, let p = self.menuPanel, p === panel else { return ev }
            guard ev.window === p.window else { return ev }
            if ev.type == .keyDown {
                if ev.keyCode == 53,
                   ev.modifierFlags.intersection([.command, .option, .control]).isEmpty {
                    if let window = p.window as? MainWindow { _ = window.dismissTopOverlay() }
                    else { self.closeActions() }
                    return nil
                }
                return ev
            }
            if clicks.shouldDismiss(ev, in: p) { self.closeActions(restoreFocus: false) }
            return ev
        }
    }
    func closeActions(restoreFocus: Bool = true) {
        let window = menuPanel?.window
        let focus = menuFocus
        menuFocus = nil
        menuPanel?.removeFromSuperview()
        menuPanel = nil
        if let m = menuMonitor {
            NSEvent.removeMonitor(m)
            menuMonitor = nil
        }
        menuObservers.forEach { NotificationCenter.default.removeObserver($0) }
        menuObservers.removeAll()
        if restoreFocus, let window { focus?.restore(in: window, within: v) }
    }
    var isMenuOpen: Bool { menuPanel != nil }
    @objc private func actClosePane() {
        closeActions()
        teardownConn()
        setState(.select)
    }
    @objc private func toggleFilter() {
        let on = filterRow.isHidden
        setFilterVisible(on)
        if on { container.window?.makeFirstResponder(filterEntry) }
    }
    private func setFilterVisible(_ visible: Bool) {
        if !visible, isFilterFocused { container.window?.makeFirstResponder(table) }
        filterRow.isHidden = !visible
        filterHeight.constant = visible ? 44 : 0
    }
    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSTextField === filterEntry { filterChanged() }
    }
    @objc private func filterChanged() { applyShown() }

    // ---------- selection ----------
    func selItems() -> [FsEntry] {
        table.selectedRowIndexes.compactMap {
            $0 < shown.count ? shown[$0] : nil
        }
    }
    func validateMenuItem(_ item:NSMenuItem) -> Bool {
        guard state == .browse, fs != nil else { return false }
        switch item.action {
        case #selector(actOpen), #selector(actCopy), #selector(actRename),
             #selector(actDelete), #selector(actChmod):
            return !selItems().isEmpty
        default:
            return true
        }
    }
    // ---------- DEBUG dev hooks ----------
    func devHidden(_ on: Bool) { showHidden = on; applyShown() }
    func devFilter(_ t: String) {
        setFilterVisible(true)
        filterEntry.stringValue = t
        container.window?.makeFirstResponder(filterEntry)
        applyShown()
    }
    func devNav(_ op: String) {
        switch op {
        case "up": goUp()
        case "back": goBack()
        case "fwd": goFwd()
        default: break
        }
    }
    func devSelect(_ idxs: [Int]) {
        table.selectRowIndexes(
            IndexSet(idxs.filter { $0 >= 0 && $0 < shown.count }),
            byExtendingSelection: false)
    }
    func devActivate(_ i: Int) {
        guard i >= 0, i < shown.count else { return }
        let e = shown[i]
        if e.isDir { browseTo(e.path, nav: true) }
        else {
            v.xferEnqueue(sp: self, items: [e],
                          dp: v.panes[side ^ 1])
        }
    }
    /// dev：取消连接/关错误卡 → 回选择页（FR-19.1 cancel 语义）。
    func devCancel() { connClose() }

    @objc private func rowActivated() {
        let r = table.clickedRow
        guard r >= 0, r < shown.count else { return }
        let i = shown[r]
        if i.isDir { browseTo(i.path, nav: true) }
        else {
            v.xferEnqueue(sp: self, items: [i],
                          dp: v.panes[side ^ 1])
        }
    }

    // ---------- table dataSource/delegate ----------
    /// 行图标缓存：hbIcon 每次新建 NSImage+lockFocus 重绘，行渲染
    /// 下是热点；3 种图标全局复用（仅主线程访问）。
    private static var rowIcons: [String: NSImage] = [:]
    private static func rowIcon(dir: Bool, link: Bool) -> NSImage {
        let k = dir ? "d" : link ? "l" : "f"
        if let i = rowIcons[k] { return i }
        let i = hbIcon(dir ? "folder" : link ? "link" : "file",
                       size: 13,
                       tint: dir ? Theme.dyn("blue") : Theme.dyn("text"))
        rowIcons[k] = i
        return i
    }
    /// 文本列复用 cell：列 id 各自进池，重取后只更新文本和 tooltip
    /// （原每格新建 NSTextField，debug 下 reload 重排是行渲染热点）。
    private func textCell(_ t: NSTableView,
                          _ id: NSUserInterfaceItemIdentifier,
                          _ s: String, dim: Bool,
                          mono: Bool = false) -> SftpFileCell {
        let cell: SftpFileCell
        if let reused = t.makeView(withIdentifier: id, owner: self) as? SftpFileCell {
            cell = reused
        } else {
            cell = SftpFileCell()
            cell.identifier = id
            // Each column has a separate reuse pool; its typography and color
            // never change as rows scroll into view.
            cell.l.hbText = dim ? "text2" : "inherit"
            cell.l.font = mono ? .monospacedSystemFont(ofSize: 12.5, weight: .regular)
                               : .systemFont(ofSize: 12.5)
        }
        cell.l.stringValue = s
        cell.toolTip = s
        return cell
    }
    func numberOfRows(in t: NSTableView) -> Int { shown.count }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?,
                   row: Int) -> NSView? {
        guard row < shown.count, let cid = c?.identifier
        else { return nil }
        let e = shown[row]
        switch cid.rawValue {
        case "name":
            let row_ = (t.makeView(withIdentifier: cid, owner: self)
                        as? SftpFileCell) ?? SftpFileCell(icon: true)
            row_.identifier = cid
            row_.ic.image = Self.rowIcon(dir: e.isDir, link: e.isLink)
            row_.l.stringValue = e.name
            row_.toolTip = e.path
            return row_
        case "mtime":
            return textCell(t, cid, SftpKit.fmtMtime(e.mtime),
                            dim: true)
        case "size":
            return textCell(t, cid,
                            e.isDir ? "—" : SftpKit.fmtSize(e.size),
                            dim: false)
        case "kind":
            return textCell(t, cid,
                            SftpKit.fileKind(name: e.name, isDirectory: e.isDir, isLink: e.isLink),
                            dim: true)
        case "mode":
            return textCell(t, cid, SftpKit.modeString(e.mode),
                            dim: true, mono: true)
        default: return nil
        }
    }
    func tableView(_ t: NSTableView, rowViewForRow row: Int)
        -> NSTableRowView? {
        let id = NSUserInterfaceItemIdentifier("sftp-row")
        let rv = (t.makeView(withIdentifier: id, owner: self)
                  as? SftpRowView) ?? SftpRowView()
        rv.identifier = id
        return rv
    }
    func tableView(_ t: NSTableView,
                   sortDescriptorsDidChange o: [NSSortDescriptor]) {
        applyShown()
    }

    // drag source：选中项名写入 "hbsftp|side\nnames"；本地 pane
    // 同时给 fileURL（可拖给 Finder）。
    func tableView(_ t: NSTableView, pasteboardWriterForRow row: Int)
        -> NSPasteboardWriting? {
        guard row < shown.count else { return nil }
        let e = shown[row]
        let item = NSPasteboardItem()
        if isLocal {
            item.setString(URL(fileURLWithPath: e.path).absoluteString,
                           forType: .fileURL)
        }
        let names = (table.selectedRowIndexes.contains(row)
                     ? selItems() : [e]).map { $0.name }
        let payload = "hbsftp|\(side)\n" + names.joined(separator: "\n")
        if !isLocal, !e.name.isEmpty, ![".",".."].contains(e.name), !e.name.contains("/") {
            return SftpFilePromise(pane:self,entry:e,payload:payload)
        }
        item.setString(payload,
                       forType: .string)
        return item
    }
    // drop：对侧 pane 文本串 → 传输；fileURL → 从 Finder 上传。
    func tableView(_ t: NSTableView, validateDrop info: NSDraggingInfo,
                   proposedRow row: Int,
                   proposedDropOperation op: NSTableView.DropOperation)
        -> NSDragOperation {
        .copy
    }
    func tableView(_ t: NSTableView, acceptDrop info: NSDraggingInfo,
                   row: Int, dropOperation: NSTableView.DropOperation)
        -> Bool {
        v.acceptDrop(info, on: self)
    }

    // ---------- 操作 ----------
    @objc func actRefresh() { refresh(showFeedback: true) }
    @objc func actSelectAll() { table.selectAll(nil) }
    @objc func actHidden() { showHidden.toggle(); applyShown() }
    @objc func actCopy() {
        v.xferEnqueue(sp: self, items: selItems(),
                      dp: v.panes[side ^ 1])
    }
    @objc func actDelete() {
        let items = selItems()
        guard !items.isEmpty, let originalFS = fs, let originalCwd = cwd else { return }
        let ndir = items.filter { $0.isDir }.count
        let a = NSAlert()
        a.messageText = L("删除项目")
        a.informativeText = String(format:
            L("将递归删除 %d 个项目（含 %d 个目录）。删除后 9 秒内可撤销。"),
            items.count, ndir)
        a.addButton(withTitle: L("删除"))
        a.addButton(withTitle: L("取消"))
        if #available(macOS 11.0, *) { a.buttons[0].hasDestructiveAction = true }
        DialogRegistry.shared.present(alert: a, kind: "sftp-deldir",
                                      in: container.window) { [weak self] ok in
            guard ok, let self, self.fs === originalFS,
                  self.cwd == originalCwd else { return }
            self.deleteItems(items, fs: originalFS, cwd: originalCwd)
        }
    }
    private func cancelPendingDeletes() {
        var cancelled = false
        for pd in pendDels { cancelled = pd.cancel() || cancelled }
        pendDels.removeAll()
        if cancelled { v.toast(L("待执行的删除已取消")) }
    }
    private func deleteItems(_ its: [FsEntry], fs: Fs, cwd: String) {
        let paths = Set(its.map { $0.path })
        items.removeAll { e in paths.contains(e.path) }
        applyShown()
        let pd = FsDeleteTransaction(fs: fs, cwd: cwd, entries: its)
        pendDels.append(pd)
        updateListingStatus()
        v.toastAction(
            String(format: L("等待删除 %d 个项目"), its.count),
            action: L("撤销"), ttl: 9,
            onAction: { [weak self] in
                guard let self else { return }
                guard pd.cancel() else { return }
                self.pendDels.removeAll { $0 === pd }
                // Re-read the source instead of appending stale rows into
                // whichever directory is now visible.
                if self.fs === pd.fs && self.cwd == pd.cwd { self.refresh() }
            },
            onDismiss: { [weak self] in
                guard let self else { return }
                pd.commit(progress: { [weak self] in
                    self?.updateListingStatus()
                }) { [weak self] failures in
                    guard let self else { return }
                    self.pendDels.removeAll { $0 === pd }
                    if let failure = failures.first {
                        self.v.toast(L("操作失败") + ": " + (failure.message ?? ""))
                    }
                    if self.fs === pd.fs && self.cwd == pd.cwd { self.refresh() }
                }
            })
    }
    func operationContextMatches(fs: Fs, directory: String, generation: UUID) -> Bool {
        self.fs === fs && cwd == directory && transferGeneration == generation
    }
    func finishOperation(_ result: FsRes, fs: Fs, directory: String, generation: UUID,
                         success: String, clearSelection: Bool = false) {
        if result.ok { v.toast(success + "\n" + directory) }
        else { v.toast(L("操作失败") + ": " + (result.message ?? L("未知错误")) + "\n" + directory, kind: .err) }
        guard operationContextMatches(fs: fs, directory: directory, generation: generation) else { return }
        if result.ok && clearSelection { table.deselectAll(nil) }
        refresh()
    }
    private func operationName(_ raw: String, fallback: String? = nil) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? (fallback ?? "") : trimmed
        guard !name.isEmpty else { return nil }
        guard !name.contains("/"), name != ".", name != ".." else {
            v.toast(L("请输入单个文件或文件夹名称"), kind: .err); return nil
        }
        return name
    }
    @objc func actMkdir() {
        guard let fs, let directory = cwd else { return }
        let generation = transferGeneration
        promptSheet(title: L("新建文件夹"), field: L("名称"),
                    initial: "new-folder", accId: "sftp-mkdir") { [weak self] name in
            guard let self, let name else { return }
            guard self.operationContextMatches(fs: fs, directory: directory, generation: generation) else {
                self.v.toast(L("原目录或连接已变化，操作已取消")); return
            }
            guard let name = self.operationName(name, fallback: "new-folder") else { return }
            let full = SftpKit.pathJoin(directory, name)
            fs.mkdir(full, mode: 0o755) { [weak self] result in
                self?.finishOperation(result, fs: fs, directory: directory, generation: generation,
                    success: String(format: L("文件夹已创建：%@"), name))
            }
        }
    }
    @objc func actRename() {
        let items = selItems()
        guard let i = items.first, let fs, let directory = cwd else { return }
        let generation = transferGeneration
        promptSheet(title: L("重命名"), field: L("新文件名"),
                    initial: i.name, accId: "sftp-rename") { [weak self] name in
            guard let self, let name else { return }
            guard self.operationContextMatches(fs: fs, directory: directory, generation: generation) else {
                self.v.toast(L("原目录或连接已变化，操作已取消")); return
            }
            guard let name = self.operationName(name) else { return }
            let to = SftpKit.pathJoin(SftpKit.parentDir(i.path), name)
            fs.rename(i.path, to, overwrite: false) { [weak self] result in
                self?.finishOperation(result, fs: fs, directory: directory, generation: generation,
                    success: String(format: L("已重命名：%@ → %@"), i.name, name), clearSelection: true)
            }
        }
    }
    @objc func actChmod() {
        let items = selItems()
        guard let first = items.first else { return }
        v.chmodSheet(paths: items.map { $0.path },
                     initial: first.mode & 0o777, pane: self)
    }
    @objc func actOpen() {
        let items = selItems()
        guard let i = items.first else { return }
        if i.isDir { browseTo(i.path, nav: true); return }
        if isLocal {
            let opened = NSWorkspace.shared.open(URL(fileURLWithPath: i.path))
            v.toast(String(format: opened ? L("已请求打开 %@") : L("无法打开 %@"), i.name), kind: opened ? .info : .err)
            return
        }
        // 远端：下载到 Caches/harbor/open/<rand>/ → 打开 → 监视改动
        guard let sess else { return }
        let base = v.openCacheDir()
        let dir = base + "/" + UUID().uuidString.prefix(8)
        do {
            try FileManager.default.createDirectory(
                atPath: String(dir), withIntermediateDirectories: true)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: String(dir))
        } catch {
            v.toast(L("无法创建缓存目录")); return
        }
        let oc = OpenCtx(pane: self, name: i.name, remotePath: i.path,
                         localPath: String(dir) + "/" + i.name,
                         dir: String(dir))
        let req = hb_sftp_download(sess.sess, i.path, oc.localPath,
                                   HB_SFTP_OVERWRITE)
        oc.req = req
        openReqs[req] = oc
    }
    private func openDone(oc: OpenCtx, r: hb_sftp_result) {
        if r.kind == HB_SFTP_R_PROGRESS { return }
        openReqs.removeValue(forKey: r.req)
        guard r.status == HB_SFTP_OK else {
            v.toast(L("下载失败") + ": " + (r.message.map {
                String(cString: $0) } ?? ""))
            oc.free(); return
        }
        let url = URL(fileURLWithPath: oc.localPath)
        guard NSWorkspace.shared.open(url) else {
            v.toast(String(format: L("无法打开 %@"), oc.name), kind: .err)
            oc.free(); return
        }
        openCtxs.append(oc)
        v.toast(String(format: L("已下载并请求打开 %@"), oc.name))
        let originSession = sess
        let originGeneration = transferGeneration
        oc.watch { [weak self] in
            guard let self else { return }
            self.v.toastAction(
                String(format: L("已修改 %@ · 上传回远端"), oc.name),
                action: L("上传"), ttl: 9,
                onAction: { [weak self] in
                    guard let self else { return }
                    guard let s = self.sess, s === originSession,
                          self.transferGeneration == originGeneration else {
                        self.v.toast(L("原连接已变化，未上传文件"), kind: .err); return
                    }
                    self.v.enqueueEditedFile(localPath: oc.localPath, remotePath: oc.remotePath, to: self)
                }, onDismiss: nil)
        }
    }

    // ---------- dialogs ----------
    /// hb_dialog_prompt 等价：标题 + 单行输入 + 取消/确定。
    private func promptSheet(title: String, field: String,
                             initial: String, accId: String,
                             done: @escaping (String?) -> Void) {
        SftpPrompt.present(title: title, label: field, initial: initial,
                           id: accId, in: container.window, done: done)
    }

    // ---------- key / misc ----------
    func keyDown(_ ev: NSEvent) -> Bool {
        let foc = container.window?.firstResponder
        if let tf = foc as? NSTextView, tf === filterEntry.currentEditor() {
            if ev.keyCode == 96 { actRefresh(); return true }
            return false
        }
        switch ev.keyCode {
        case 96: actRefresh(); return true                 // F5
        case 120: actRename(); return true                 // F2
        case 51, 117: actDelete(); return true             // ⌫/⌦
        case 126:
            if ev.modifierFlags.contains(.option) { goUp(); return true }
            return false
        case 0:
            if ev.modifierFlags.contains(.command) {
                actSelectAll(); return true
            }
            return false
        default: return false
        }
    }

    private var isFilterFocused: Bool {
        guard let ed = filterEntry.currentEditor() else { return false }
        return (container.window?.firstResponder as? NSTextView) === ed
    }

    /// dev state（DEBUG hook 用）
    var devState: String {
        var sel: [String] = []
        table.selectedRowIndexes.forEach {
            if $0 < shown.count { sel.append(shown[$0].name) }
        }
        return "state=\(state) local=\(isLocal) cwd=\(cwd ?? "-") host=\(hostId ?? "-") error=\(hadError) "
             + "items=\(items.count) shown=\(shown.count) "
             + "hidden=\(showHidden) sel=\(sel.joined(separator: ",")) "
             + "filter='\(filterEntry.stringValue)'"
             + (isFilterFocused ? " foc=filter" : "")
             + (hadError ? " errcard" : "")
    }
}

extension SftpKit.SortKey {
    init(raw: String) {
        switch raw {
        case "mtime": self = .mtime
        case "size": self = .size
        case "kind": self = .kind
        case "mode": self = .mode
        default: self = .name
        }
    }
}

/// prototype .menu button：左对齐 13px，radius 7 hover，red/disabled 变体。
private final class MenuItem: FocusVisibleButton, TactileTarget {
    var tactileStyle:TactileStyle { .row }
    var fire: (() -> Void)?
    var onCancel: (() -> Void)?
    private var hovered = false
    private let enabled_: Bool
    private let destructive: Bool
    private var activated = false
    private let label: VWrappingLabel
    var rowHeight: CGFloat { VMenuTypography.textHeight(label.attributedStringValue, width: 172) + 16 }
    init(_ title: String, red: Bool, enabled: Bool) {
        enabled_ = enabled
        destructive = red
        label = VMenuTypography.label(title, token: red ? "pillErrFg" : enabled ? "text" : "text3")
        super.init(frame: .zero)
        self.title = ""
        isBordered = false
        isEnabled = enabled
        wantsLayer = true
        layer?.cornerRadius = 7
        let l = label
        l.translatesAutoresizingMaskIntoConstraints = false
        addSubview(l)
        NSLayoutConstraint.activate([
            l.leadingAnchor.constraint(equalTo: leadingAnchor,
                                       constant: 12),
            l.trailingAnchor.constraint(equalTo: trailingAnchor,
                                        constant: -12),
            l.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            l.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        target = self
        action = #selector(itemFire)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        // Native button tracking may consume the release itself. A canceled
        // press must still dismiss the current popup without running an action.
        if isEnabled, window != nil { onCancel?() }
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        // Wrapping text is decorative; let the native button track its press.
        guard super.hitTest(point) != nil else { return nil }
        return self
    }
    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(visibleRect, cursor: isEnabled ? .pointingHand : .arrow)
    }
    override func isAccessibilityEnabled() -> Bool { isEnabled }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !activated, window != nil else { return false }
        itemFire()
        return true
    }
    @objc private func itemFire() {
        guard isEnabled, !activated, window != nil else { return }
        activated = true
        fire?()
    }
    private func restyle() {
        layer?.hbBgResolver = { [weak self] in
            guard let self, self.hovered, self.enabled_ else {
                return Theme.RGBA(0, 0).color.cgColor
            }
            return Theme.c(self.destructive ? "dangerBg" : "menuHover").color.cgColor
        }
    }
    override func mouseEntered(with e: NSEvent) {
        hovered = true; restyle()
    }
    override func mouseExited(with e: NSEvent) {
        hovered = false; restyle()
    }
}

/// prototype .select-host-item：radius 10，hover 浅灰底。
class HostItem: FocusVisibleButton, TactileTarget {
    var tactileStyle:TactileStyle { .target }
    private var hovered = false
    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 10
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }
    private func restyle() {
        layer?.hbBgResolver = { [weak self] in
            guard let self, self.hovered else {
                return Theme.RGBA(0, 0).color.cgColor
            }
            return Theme.rowHover.color.cgColor
        }
    }
    override func mouseEntered(with e: NSEvent) {
        hovered = true; restyle()
    }
    override func mouseExited(with e: NSEvent) {
        hovered = false; restyle()
    }
}

/// prototype .navbtn：无底glyph按钮，hover 灰底，禁用半透明。
final class NavGlyph: FocusVisibleButton {
    private var hovered = false
    override func resetCursorRects() { addCursorRect(bounds,cursor:.pointingHand) }
    init(_ glyph: String) {
        super.init(frame: .zero)
        title = glyph
        isBordered = false
        font = NSFont(name: "Arial", size: 15) ?? .systemFont(ofSize: 15)
        contentTintColor = Theme.dyn("text2")
        wantsLayer = true
        layer?.cornerRadius = 6
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
        restyle()
    }
    override var intrinsicContentSize: NSSize {
        let size = (title as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 15)])
        return NSSize(width: ceil(size.width) + 14, height: 23)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isEnabled: Bool {
        didSet { alphaValue = isEnabled ? 1 : 0.45 }
    }
    private func restyle() {
        let foreground = Theme.dyn(hovered ? "text" : "text2")
        contentTintColor = foreground
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: font ?? NSFont.systemFont(ofSize: 15),
            .foregroundColor: foreground,
        ])
        layer?.hbBgResolver = { [weak self] in
            (self?.hovered == true ? Theme.btn : Theme.RGBA(0, 0))
                .color.cgColor
        }
    }
    override func mouseEntered(with e: NSEvent) {
        hovered = true; restyle()
    }
    override func mouseExited(with e: NSEvent) {
        hovered = false; restyle()
    }
}

/// prototype .crumb：灰底圆角chip + folder 图标，hover 加深。
final class CrumbChip: FocusVisibleButton {
    private var hovered = false
    override func resetCursorRects() { addCursorRect(bounds,cursor:.pointingHand) }
    private let pathLabel: String
    private var pathText=NSAttributedString()
    private var folderImage:NSImage?
    private var lineHeight:CGFloat=15,ascent:CGFloat=12
    init(_ label: String) {
        pathLabel = label
        super.init(frame: .zero)
        isBordered = false
        wantsLayer = true
        layer?.cornerRadius = 6
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
        restyle()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var intrinsicContentSize: NSSize {
        let content = pathText.size()
        return NSSize(width:ceil(content.width*64)/64+33,height:lineHeight+8)
    }
    override func draw(_ dirtyRect:NSRect) {
        // NSTextAttachment adds its own ascent/leading to AppKit's line box.
        // Draw the final13px SVG at the CSS baseline−2, independently of text.
        let top=4+ascent-11
        folderImage?.draw(in:NSRect(x:10,y:isFlipped ? top:bounds.height-top-13,width:13,height:13),
            from:.zero,operation:.sourceOver,fraction:1,respectFlipped:true,hints:nil)
        pathText.draw(in:NSRect(x:23,y:4,width:max(0,bounds.width-33),height:max(0,bounds.height-8)))
    }
    private func restyle() {
        // Resolve both text and the lazily drawn folder through the active
        // skin. Rebuilding this title preserves the chip/action/path identity.
        let foreground = Theme.dyn(hovered ? "text" : "text2")
        let s = NSMutableAttributedString()
        let att = NSTextAttachment()
        att.image = hbIcon("folder", size: 13, tint: foreground)
        folderImage=att.image
        let m = NSMutableAttributedString(attachment: att)
        m.addAttribute(.baselineOffset, value: -2,
                       range: NSRange(location: 0, length: m.length))
        s.append(m)
        let font=NSFont.systemFont(ofSize:12.5)
        let text=NSMutableAttributedString(attributedString:vSystemText(" "+pathLabel,font:font,
            fallbackFont:NSFont(name:"PingFangSC-Regular",size:12.5) ?? font,
            breakMode:.byClipping))
        text.addAttribute(.foregroundColor,value:foreground,range:NSRange(location:0,length:text.length))
        pathText=text
        var textAscent:CGFloat=0
        CTLineGetTypographicBounds(CTLineCreateWithAttributedString(text),&textAscent,nil,nil)
        ascent=textAscent.rounded()
        s.append(text)
        if let paragraph=text.attribute(.paragraphStyle,at:0,effectiveRange:nil) {
            s.addAttribute(.paragraphStyle,value:paragraph,range:NSRange(location:0,length:s.length))
            lineHeight=(paragraph as? NSParagraphStyle)?.minimumLineHeight ?? 15
        }
        s.addAttributes([.font:font,.foregroundColor:foreground],range:NSRange(location:0,length:1))
        s.addAttribute(.foregroundColor,value:foreground,range:NSRange(location:0,length:s.length))
        attributedTitle = s
        layer?.hbBgResolver = { [weak self] in
            guard let self else { return nil }
            return (self.hovered ? Theme.btnHover : Theme.btn)
                .color.cgColor
        }
    }
    override func mouseEntered(with e: NSEvent) {
        hovered = true; restyle()
    }
    override func mouseExited(with e: NSEvent) {
        hovered = false; restyle()
    }
}

/// prototype .filetable tr：hover / selected 底色 + 行尾细分隔线。
private final class SftpRowView: NSTableRowView {
    private var hovered = false
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited,
                                   .activeAlways, .inVisibleRect],
            owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }
    override func prepareForReuse() {
        super.prepareForReuse()
        hovered = false
        hbForegroundScope = isSelected ? "text" : nil
        needsDisplay = true
    }
    override func mouseEntered(with e: NSEvent) {
        hovered = true; needsDisplay = true
    }
    override func mouseExited(with e: NSEvent) {
        hovered = false; needsDisplay = true
    }
    override var isSelected: Bool {
        didSet {
            guard isSelected != oldValue else { return }
            hbForegroundScope = isSelected ? "text" : nil
            needsDisplay = true
        }
    }
    override func drawBackground(in dirtyRect: NSRect) {
        let c: Theme.RGBA?
        if isSelected {
            c = Theme.sel
        } else if hovered {
            c = Theme.rowHover
        } else {
            c = nil
        }
        if let c { c.color.setFill(); dirtyRect.fill() }
        Theme.rowLine.color.setFill()
        NSRect(x: 0, y: bounds.maxY - 1, width: bounds.width, height: 1)
            .fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {}
}

/// Share the .field metrics across the host picker and the file browser.
private final class SftpFilterBox: ModalFieldBox {
    init(entry: NSTextField, placeholder: String) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        entry.isBordered = false
        entry.drawsBackground = false
        entry.focusRingType = .none
        entry.font = .systemFont(ofSize: 13)
        entry.textColor = Theme.dyn("text")
        entry.placeholderAttributedString = NSAttributedString(
            string: placeholder, attributes: [.font: entry.font!, .foregroundColor: Theme.dyn("text3")])
        entry.translatesAutoresizingMaskIntoConstraints = false
        addSubview(entry)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),
            entry.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            entry.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            entry.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    required init?(coder: NSCoder) { nil }
}

private func drawSftpHeaderSurface(_ bounds: NSRect) {
    Theme.tableHead.color.setFill()
    bounds.fill()
    Theme.line.color.setFill()
    NSRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: 1).fill()
    NSRect(x: bounds.minX, y: bounds.maxY - 1, width: bounds.width, height: 1).fill()
}

private final class SftpHeaderCorner: NSView {
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) { drawSftpHeaderSurface(bounds) }
}

/// prototype .filetable th：浅灰底 + 上下描边，12px semibold text2。
private final class SftpHeaderView: NSTableHeaderView {
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 32)
    }
    override func draw(_ dirtyRect: NSRect) {
        drawSftpHeaderSurface(bounds)
        guard let tv = tableView else { return }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: Theme.dyn("text2"),
        ]
        for (i, col) in tv.tableColumns.enumerated() {
            let r = headerRect(ofColumn: i)
            guard r.intersects(dirtyRect) else { continue }
            let s = NSAttributedString(string: col.title, attributes: attrs)
            let sz = s.size()
            s.draw(at: NSPoint(x: r.minX + 14, y: r.midY - sz.height / 2))
            if tv.highlightedTableColumn === col {
                let asc = tv.sortDescriptors.first?.ascending ?? true
                let g = NSAttributedString(
                    string: asc ? " ▴" : " ▾",
                    attributes: [.font: NSFont.systemFont(ofSize: 9),
                                 .foregroundColor: Theme.dyn("text3")])
                g.draw(at: NSPoint(x: r.minX + 14 + sz.width + 2,
                                   y: r.midY - g.size().height / 2))
            }
        }
    }
}

/// Keep metadata at its user-selected width and let only Name fill spare space.
/// The document must remain wider than a narrow clip so permissions are reachable.
final class SftpFilesScroll: NSScrollView {
    // AppKit can reapply the preferred style after setup. Legacy gutters change
    // the width used to fit Name and can remove the between-scrollers view
    // during window layout, invalidating constraints on macOS 27.
    override var scrollerStyle: NSScroller.Style {
        get { super.scrollerStyle }
        set { if super.scrollerStyle != .overlay { super.scrollerStyle = .overlay } }
    }

    private var sizingColumns = false
    override func tile() {
        super.tile()
        guard !sizingColumns, let table = documentView as? SftpTable,
              let name = table.tableColumns.first else { return }
        sizingColumns = true
        defer { sizingColumns = false }
        let metadata = table.tableColumns.dropFirst().reduce(CGFloat.zero) { $0 + $1.width }
        let nameWidth = max(name.minWidth, contentView.bounds.width - metadata)
        if name.width != nameWidth { name.width = nameWidth }
        let size = NSSize(width: name.width + metadata, height: table.frame.height)
        if table.frame.size != size { table.setFrameSize(size) }
        reflectScrolledClipView(contentView)
    }
    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        guard clipView === contentView, let table = documentView as? SftpTable,
              let header = table.headerView, let clip = header.superview as? NSClipView else { return }
        // Vertical scrolling does not change header geometry. Avoid scheduling
        // header layout/scroll work for every wheel or momentum tick.
        let size = NSSize(width: table.frame.width, height: header.frame.height)
        if header.frame.size != size { header.setFrameSize(size) }
        let origin = NSPoint(x: contentView.bounds.minX, y: clip.bounds.minY)
        if clip.bounds.origin != origin { clip.scroll(to: origin) }
    }
}

/// 行快捷键：F5 刷新 / F2 重命名 / ⌫ 删除 / ⌥↑ 上级 / ⌘A 全选。
final class SftpTable: NSTableView {
    weak var pane: SftpPane?
    override func menu(for event:NSEvent) -> NSMenu? {
        guard let window, event.window === window, !isHiddenOrHasHiddenAncestor else { return nil }
        VMenuSurface.dismissExisting(in:window)
        let clicked=row(at:convert(event.locationInWindow,from:nil))
        if clicked >= 0 {
            if !selectedRowIndexes.contains(clicked) {
                selectRowIndexes(IndexSet(integer:clicked),byExtendingSelection:false)
            }
        } else { deselectAll(nil) }
        window.makeFirstResponder(self)
        return super.menu(for:event)
    }
    override func setFrameSize(_ newSize: NSSize) {
        // AppKit otherwise fits the document to the clip even after the first
        // column reaches its minimum, leaving trailing metadata unreachable.
        let minimum = tableColumns.reduce(CGFloat.zero) { $0 + $1.width }
        super.setFrameSize(NSSize(width: max(newSize.width, minimum), height: newSize.height))
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if pane?.keyDown(event) == true { return }
        super.keyDown(with: event)
    }
}

/// “打开”下载 → 打开后监视文件改动的上下文（linux OpenCtx）。
final class OpenCtx {
    unowned let pane: SftpPane
    let name, remotePath, localPath, dir: String
    var req: UInt32 = 0
    private var src: DispatchSourceFileSystemObject?
    private var fd: Int32 = -1
    init(pane: SftpPane, name: String, remotePath: String,
         localPath: String, dir: String) {
        self.pane = pane; self.name = name; self.remotePath = remotePath
        self.localPath = localPath; self.dir = dir
    }
    /// 文件被改写 → cb（一次；之后继续监视）。
    func watch(_ cb: @escaping () -> Void) {
        fd = open(localPath, O_EVTONLY)
        guard fd >= 0 else { return }
        let s = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete],
            queue: .main)
        s.setEventHandler { cb() }
        s.setCancelHandler { close(self.fd) }
        s.resume()
        src = s
    }
    func free() {
        src?.cancel(); src = nil
        if fd >= 0 { close(fd); fd = -1 }
    }
    deinit { free() }
}

// ============================ SftpView ============================

/// 双栏 + 传输队列 dock（对齐 linux HbSftpView）。
final class SftpView: NSView {
    unowned var tab: SFTPTab?
    var panes: [SftpPane] = []
    private(set) var xers: [Xfer] = []
    private var directJobs: [Int:Xfer] = [:]
    private var suspendingDirect = false
    private let notifications: NotifyCenter?
    private var nextXid = 0
    private var nextFinishedSequence = 0
    private let transferClaims = SftpResumeRegistry.shared.claims
    private let resumeOwner = UUID()
    private let openCacheOwner = UUID()
    private var ownedOpenCacheDirectory:URL {
        FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("harbor/open").appendingPathComponent(openCacheOwner.uuidString)
    }
    private var resumeWaiting: [Int: UUID] = [:]
    private var resumeLoadAllowed=true
    private final class DestinationRequest {
        let source: SftpPane?, destination: SftpPane, items: [FsEntry]
        let sourceFS: Fs?, sourceSession: Session?, sourceHostID: String?
        let intent = TransferTargetIntent()
        init(source: SftpPane?, destination: SftpPane, items: [FsEntry]) {
            self.source = source; self.destination = destination; self.items = items
            sourceFS = source?.fs; sourceSession = source?.sess
            sourceHostID = source?.isLocal == false ? source?.hostId : nil
        }
        var sourceIsCurrent: Bool {
            source == nil || (source?.state == .browse && source?.fs === sourceFS && source?.sess === sourceSession)
        }
    }
    private var destinationRequest: DestinationRequest?
    private var targetPicker: SftpTargetPicker?
    private var startingDestination = false
    private(set) var conc = 3
    private var settingsObserver: NSObjectProtocol?
    /// 主机编辑器钩子（conn 失败卡 “编辑主机”）——由 tab/host 页注入。
    var hostEditor: ((String) -> Void)?

    private var xlist: NSStackView!
    private var xhead: NSTextField!
    private var xclear: HBtn!
    private var xwrap: TransferQueueDock!
    private var xclearFailed: HBtn!
    private var xwrapZeroH: NSLayoutConstraint!
    private var toastBox: NSView!

    init(frame: NSRect = .zero, notifications: NotifyCenter? = nil,singleRemote:Bool = false,transient:Bool = false) {
        self.notifications = notifications
        super.init(frame: frame)
        conc = Self.configuredConcurrency()
        settingsObserver = NotificationCenter.default.addObserver(forName:.hbVaultChanged,object:nil,queue:.main) { [weak self] note in
            guard note.userInfo?["type"] as? String == "settings" else { return }
            self?.applyConcurrency()
        }
        wantsLayer = true
        layer?.hbBg = "page"

        for k in 0..<2 { panes.append(SftpPane(v: self, side: k)) }
        let cols = SftpColumns(left: panes[0].container, right: panes[1].container,singleRemote:singleRemote)
        cols.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cols)
        // 队列 dock（常驻）
        xwrap = TransferQueueDock()
        xwrap.translatesAutoresizingMaskIntoConstraints = false
        addSubview(xwrap)
        let h = xwrap.header
        let ic = NSImageView(image: hbIcon("fwd", size: 13, tint: Theme.dyn("text2")))
        h.addArrangedSubview(ic)
        let heading = VWrappingLabel(labelWithString: L("传输队列 · 0 进行中"))
        heading.usesGrayscaleText = true; heading.usesRoundedTextBaseline = true
        heading.maximumNumberOfLines = 1; heading.lineBreakMode = .byTruncatingTail
        xhead = heading
        xhead.font = .systemFont(ofSize: 12, weight: .bold); xhead.hbText = "text2"
        xhead.setAccessibilityIdentifier("xfer-heading")
        h.addArrangedSubview(xhead); h.addArrangedSubview(NSView())
        let clear = HBtn(L("清除已完成"), style: .gray, sm: true)
        clear.target = self; clear.action = #selector(clearDone)
        clear.toolTip = L("清除已完成和已取消的传输，保留失败项以便重试")
        clear.setAccessibilityIdentifier("xers-clear")
        xclear = clear
        let failed = HBtn(L("清除失败"), style: .gray, sm: true)
        failed.target = self; failed.action = #selector(clearFailed)
        failed.setAccessibilityIdentifier("xers-clear-failed")
        xclearFailed = failed
        for button in [clear, failed] {
            PanelRowAction.configure(button)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.widthAnchor.constraint(equalToConstant: button.paddedContentSize.width).isActive = true
            button.heightAnchor.constraint(equalToConstant: button.paddedContentSize.height).isActive = true
            h.addArrangedSubview(button)
        }
        xlist = xwrap.list
        NSLayoutConstraint.activate([
            cols.leadingAnchor.constraint(equalTo: leadingAnchor),
            cols.trailingAnchor.constraint(equalTo: trailingAnchor),
            cols.topAnchor.constraint(equalTo: topAnchor),
            cols.bottomAnchor.constraint(equalTo: xwrap.topAnchor),
            xwrap.leadingAnchor.constraint(equalTo: leadingAnchor),
            xwrap.trailingAnchor.constraint(equalTo: trailingAnchor),
            xwrap.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        if !transient { cleanOpenCache() }
        xwrapZeroH = xwrap.heightAnchor.constraint(equalToConstant: 0)
        xwrapZeroH.isActive = true
        xheadSync()
        if transient { resumeLoadAllowed = false; return }
        let owner=resumeOwner
        SftpResumeRegistry.shared.restore(owner:owner) { [weak self] records,ok in
            guard let self,self.resumeLoadAllowed else { SftpResumeRegistry.shared.release(owner:owner);return }
            for record in records {
                let x=Xfer();self.nextXid+=1;x.id=self.nextXid;x.state = .paused
                x.checkpoint=record;x.kind=record.direction == .upload ? .up : .down
                x.srcPath=record.source;x.name=(record.destination as NSString).lastPathComponent
                x.dstDir=(record.destination as NSString).deletingLastPathComponent
                x.srcLabel=record.sourceLabel;x.dstLabel=record.destinationLabel
                x.policy=record.policy;x.done=record.done;x.total=record.size
                self.buildXferRow(x);self.xers.append(x);self.updateResumeButtons(x);self.updateRow(x)
            }
            self.xheadSync()
            if !ok { self.toast(L("无法读取续传记录，原记录已保留；新任务仅本次运行可续传")) }
        }
    }
    required init?(coder: NSCoder) { nil }

    private static func configuredConcurrency() -> Int {
        let vault = Vault.shared
        let value = Int(vault.setting("sftp_concurrency") ?? "") ?? Int(clamping:vault.settingsInt("sftp_concurrency",3))
        return min(8,max(1,value))
    }
    deinit {
        try? FileManager.default.removeItem(at:ownedOpenCacheDirectory)
        SftpResumeRegistry.shared.release(owner:resumeOwner)
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }
    func applyConcurrency() {
        let value = Self.configuredConcurrency()
        guard conc != value else { return }
        conc = value
        for pane in panes {
            if let session = pane.sess?.sess { hb_sftp_set_concurrency(session,Int32(conc)) }
        }
        pumpDirectTransfers()
    }

    // ---------------- toast ----------------
    func toast(_ text: String, kind: ToastKind = .info) {
        let t = SftpToast(text: text, kind: kind)
        showToast(t)
    }
    func toastAction(_ text: String, action: String, ttl: TimeInterval,
                     onAction: @escaping () -> Void,
                     onDismiss: (() -> Void)?) {
        let t = SftpToast(text: text, action: action, ttl: ttl,
                          onAction: onAction, onDismiss: onDismiss)
        showToast(t)
    }
    private func showToast(_ t: SftpToast) {
        OperationFeedback.show(t, from: self)
    }

    // ---------------- open 缓存 ----------------
    func openCacheDir() -> String {
        let base = ownedOpenCacheDirectory.path
        try? FileManager.default.createDirectory(
            atPath: base, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        return base
    }
    /// linux clean_open_cache：启动/释放时清 open 缓存。
    func cleanOpenCache() {
        let base = openCacheDir()
        if let subs = try? FileManager.default
            .contentsOfDirectory(atPath: base) {
            for s in subs {
                _ = LocalFs.rmrf(SftpKit.pathJoin(base, s))
            }
        }
    }

    // ---------------- drop（外源 → 本 pane） ----------------
    @discardableResult
    func acceptDrop(_ info: NSDraggingInfo, on dp: SftpPane) -> Bool {
        guard dp.state == .browse, dp.fs != nil else {
            toast(L("请先在对侧栏选择主机")); return false
        }
        let pb = info.draggingPasteboard
        // Finder fileURL → 源按 local 处理（同 linux on_drop）
        if let urls = pb.readObjects(forClasses: [NSURL.self],
            options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            let entries = urls.map { u -> FsEntry in
                var st = stat()
                let p = u.path
                let isD = lstat(p, &st) == 0 &&
                          (st.st_mode & S_IFMT) == S_IFDIR
                return FsEntry(name: u.lastPathComponent, path: p,
                               size: 0, mtime: 0, mode: 0,
                               isDir: isD, isLink: false)
            }
            let sp = panes.first { $0.isLocal && $0.state == .browse }
            xferEnqueue(sp: sp, items: entries, dp: dp)
            return true
        }
        // 内联文本 "hbsftp|side\nnames" → 对侧传输
        if let s = pb.string(forType: .string),
           s.hasPrefix("hbsftp|") {
            let head = s.dropFirst(7).prefix(while: { $0 != "\n" })
            guard let sside = Int(head), sside >= 0, sside <= 1 else {
                return false
            }
            let sp = panes[sside]
            let names = s.split(separator: "\n").dropFirst()
                .map(String.init)
            let wanted=Set(names)
            let byName=Dictionary(sp.shown.filter { wanted.contains($0.name) }.map { ($0.name,$0) },
                                  uniquingKeysWith:{ first,_ in first })
            let entries = names.map { name in
                byName[name] ?? FsEntry(name:name,
                    path:SftpKit.pathJoin(sp.cwd ?? "/",name),size:0,mtime:0,mode:0,isDir:false,isLink:false)
            }
            xferEnqueue(sp: sp, items: entries, dp: dp)
            return true
        }
        return false
    }

    // ============================ 传输队列 ============================

    /// 目标 stat → 冲突问对话框（policy_all 复用）→ 入队。
    /// 对齐 linux ConfCtx/stat_cb/conf_ask 流程。
    private struct ConfCtx {
        let id = UUID()
        let retry: Xfer?
        var todo: [TransferWork]
        var policyAll: Int32   // -1 未选
        let route: TransferRoute
    }
    private var confQueue: [ConfCtx] = []
    private var activeConf: ConfCtx?

    func xferEnqueue(sp: SftpPane?, items: [FsEntry], dp: SftpPane) {
        guard !items.isEmpty else { return }
        if dp.state != .browse || dp.fs == nil {
            pickTransferDestination(sp: sp, items: items, dp: dp)
            return
        }
        guard let route = TransferRoute(sp: sp, dp: dp) else {
            toast(L("请先在对侧栏选择主机")); return
        }
        queueTransfer(items, route: route, policy: -1)
    }
    /// Save back to the original file even if the browser has navigated since
    /// Open With. Queue ownership supplies progress, retry and failure feedback.
    func enqueueEditedFile(localPath: String, remotePath: String, to pane: SftpPane) {
        let remote = remotePath as NSString
        guard let route = TransferRoute(sp: nil, dp: pane,
                destinationDirectory: remote.deletingLastPathComponent) else {
            toast(L("原连接已变化，未上传文件"), kind: .err); return
        }
        let entry = FsEntry(name: remote.lastPathComponent, path: localPath,
                            size: 0, mtime: 0, mode: 0, isDir: false, isLink: false)
        queueTransfer([entry], route: route, policy: Int32(HB_SFTP_OVERWRITE.rawValue))
    }
    private func pickTransferDestination(sp: SftpPane?, items: [FsEntry], dp: SftpPane) {
        guard destinationRequest == nil else { toast(L("请先完成当前传输目标选择")); return }
        let request = DestinationRequest(source: sp, destination: dp, items: items)
        guard request.sourceIsCurrent, let window = window ?? NSApp.mainWindow else { return }
        destinationRequest = request
        targetPicker = SftpTargetPicker(names: items.map(\.name), sourceHostID: request.sourceHostID,
            window: window, choose: { [weak self] target in self?.connectTransferDestination(request, target: target) },
            cancel: { [weak self] in
                if self?.destinationRequest === request { self?.cancelTransferDestination() }
            })
    }
    private func connectTransferDestination(_ request: DestinationRequest, target: TransferTargetIntent.Target) {
        guard destinationRequest === request, request.sourceIsCurrent else { cancelTransferDestination(); return }
        targetPicker = nil
        let hostID: String?
        switch target {
        case .local: hostID = nil
        case .ssh(let id):
            let store = HostStore(); store.reload()
            guard id != request.sourceHostID,
                  HostRoutes.validate([id], targetID: nil, hosts: store.hosts) == nil else {
                cancelTransferDestination(); toast(L("经由主机须为可用的 SSH 主机")); return
            }
            hostID = id
        }
        startingDestination = true
        request.destination.pick(hostID)
        startingDestination = false
        request.intent.connect(to: target, generation: request.destination.transferGeneration)
    }
    private func cancelTransferDestination() {
        let request = destinationRequest, picker = targetPicker
        destinationRequest = nil; targetPicker = nil
        request?.intent.cancel()
        picker?.dismiss()
    }
    func transferDestinationReady(_ pane: SftpPane) {
        let waiting=resumeWaiting.filter { $0.value == pane.transferGeneration }.map(\.key)
        for id in waiting {
            resumeWaiting.removeValue(forKey:id)
            if let x=xers.first(where: { $0.id==id && $0.state == .paused }) { resumeTransfer(x) }
        }
        guard let request = destinationRequest, request.destination === pane else { return }
        guard request.sourceIsCurrent else { cancelTransferDestination(); return }
        let target: TransferTargetIntent.Target
        if pane.isLocal { target = .local }
        else if let id = pane.hostId { target = .ssh(id) }
        else { return }
        guard request.intent.consume(target: target, generation: pane.transferGeneration) else { return }
        destinationRequest = nil
        xferEnqueue(sp: request.source, items: request.items, dp: pane)
    }
    func transferDestinationFailed(_ pane: SftpPane) {
        resumeWaiting=resumeWaiting.filter { $0.value != pane.transferGeneration }
        if destinationRequest?.destination === pane {
            cancelTransferDestination()
            toast(L("传输目标连接未成功，未创建传输任务"))
        }
    }
    private func queueTransfer(_ items: [FsEntry], route: TransferRoute, policy: Int32, retry: Xfer? = nil) {
        guard route.isCurrent else { toast(L("原传输连接已变化，请重新选择文件")); return }
        var work: [TransferWork] = []
        for entry in items {
            let owner = UUID()
            if let rejection = transferClaims.reserve(route.key(for: entry), owner: owner) {
                toast(String(format: rejection == .duplicate ? L("%@ 已在传输中")
                             : L("目标正在被另一任务写入：%@"), entry.name))
            } else { work.append(TransferWork(entry: entry, owner: owner)) }
        }
        guard !work.isEmpty else { return }
        confQueue.append(ConfCtx(retry: retry, todo: work, policyAll: policy, route: route))
        if activeConf == nil { confNext() }
    }
    private func confNext() {
        guard confCurrent == nil else { return }
        if activeConf == nil {
            guard !confQueue.isEmpty else { return }
            activeConf = confQueue.removeFirst()
        }
        guard var cc = activeConf else { return }
        guard let work = cc.todo.first else {
            activeConf = nil
            confNext()
            return
        }
        cc.todo.removeFirst()
        activeConf = cc
        confCurrent = work
        guard cc.route.isCurrent else { cancelConflicts(); return }
        let dst = SftpKit.pathJoin(cc.route.destinationDirectory, work.entry.name)
        cc.route.targetFS.stat(dst) { [weak self] r in
            guard let self, let current = self.activeConf, current.id == cc.id,
                  self.confCurrent?.owner == work.owner else { return }
            guard cc.route.isCurrent else { self.cancelConflicts(); return }
            if cc.retry != nil {
                self.enqOne(work, cc: cc, policy: cc.policyAll)
                self.confNext()
            } else if r.ok && !r.entries.isEmpty {
                if cc.policyAll >= 0 {
                    self.enqOne(work, cc: cc, policy: cc.policyAll)
                    self.confNext()
                } else {
                    self.confAsk(work.entry)
                }
            } else {
                self.enqOne(work, cc: cc, policy: HB_SFTP_OVERWRITE_I)
                self.confNext()
            }
        }
    }
    /// linux conf_ask：覆盖/跳过/重命名/取消 + “对本次其余项目都适用”。
    /// DialogRegistry.present 只回 Bool，4 分支用 track + raw response。
    private func confAsk(_ it: FsEntry) {
        let a = NSAlert()
        a.messageText = L("目标已存在")
        a.informativeText = it.isDir
            ? String(format:
                L("「%@」已存在 — 将合并目录，按所选方式处理同名文件"),
                it.name)
            : String(format:
                L("「%@」在对侧目录已存在。选择处理方式："), it.name)
        let all = NSButton(checkboxWithTitle: L("对本次其余项目都适用"),
                           target: nil, action: nil)
        all.setAccessibilityIdentifier("conf-applyall")
        a.accessoryView = all
        a.addButton(withTitle: L("覆盖"))       // first = default
        a.addButton(withTitle: L("跳过"))
        a.addButton(withTitle: L("重命名"))
        a.addButton(withTitle: L("取消传输"))
        presentConflict4(a, applyAll: all)
    }
    /// 4 选项冲突 sheet（保留 dev 可观测 kind）。
    private func presentConflict4(_ a: NSAlert,
                                  applyAll all: NSButton) {
        guard let contextID = activeConf?.id else { return }
        guard let w = window else {
            cancelConflicts(); return
        }
        conflictAlert = a
        a.beginSheetModal(for: DialogRegistry.sheetParent(for: w)) { [weak self] resp in
            DialogRegistry.shared.untrack(alert: a)
            if self?.conflictAlert === a { self?.conflictAlert = nil }
            guard let self, var cc = self.activeConf, cc.id == contextID else { return }
            let pol: Int32?
            switch resp {
            case .alertFirstButtonReturn:
                pol = Int32(HB_SFTP_OVERWRITE.rawValue)
            case .alertSecondButtonReturn:
                pol = Int32(HB_SFTP_SKIP.rawValue)
            case .alertThirdButtonReturn:
                pol = Int32(HB_SFTP_RENAME.rawValue)
            default: pol = nil
            }
            guard let p = pol else {
                // 取消传输：丢弃整个批次（linux conf_decide 同义）
                self.cancelConflicts()
                return
            }
            if all.state == .on { cc.policyAll = p; self.activeConf = cc }
            guard let work = self.confCurrent else { return }
            self.enqOne(work, cc: cc, policy: p)
            self.confNext()
        }
        DialogRegistry.shared.track(alert: a, kind: "sftp-conflict")
    }
    /// 当前正在问的 item（confAsk → presentConflict4 链路传参）。
    private var confCurrent: TransferWork?
    private var conflictAlert: NSAlert?

    private func cancelConflicts() {
        if let work = confCurrent { transferClaims.release(work.owner) }
        for context in ([activeConf].compactMap { $0 } + confQueue) {
            for work in context.todo { transferClaims.release(work.owner) }
        }
        confCurrent = nil; activeConf = nil; confQueue.removeAll()
        if let alert = conflictAlert {
            conflictAlert = nil
            DialogRegistry.shared.untrack(alert: alert)
            alert.window.sheetParent?.endSheet(alert.window, returnCode: .abort)
        }
    }
    func cancelPendingTransfers(in pane: SftpPane) {
        if let request = destinationRequest,
           request.source === pane || (request.destination === pane && !startingDestination) {
            cancelTransferDestination()
        }
        let contexts = [activeConf].compactMap { $0 } + confQueue
        if contexts.contains(where: { $0.route.sp === pane || $0.route.dp === pane }) {
            cancelConflicts()
            toast(L("原传输连接已变化，请重新选择文件"))
        }
    }

    private func enqOne(_ work: TransferWork, cc: ConfCtx,
                        policy: Int32) {
        confCurrent = nil
        guard cc.route.isCurrent else {
            transferClaims.release(work.owner)
            toast(L("原传输连接已变化，请重新选择文件")); return
        }
        let it = work.entry, route = cc.route
        if let old = cc.retry {
            xers.removeAll { $0 === old }
            if let row = old.row { xlist.removeArrangedSubview(row); row.removeFromSuperview() }
        }
        let x = Xfer()
        x.route = route; x.entry = it; x.claimOwner = work.owner
        nextXid += 1
        x.id = nextXid
        x.state = .run
        x.t0 = Date()
        x.sp = route.sp; x.dp = route.dp
        x.name = it.name
        x.srcPath = it.path
        x.dstDir = route.destinationDirectory
        x.srcLabel = route.sourceLabel
        x.dstLabel = route.targetLabel
        x.policy = policy
        if !route.sourceLocal && !route.targetLocal {
            x.kind = it.isLink ? .relay : .direct
            x.routeStatus = x.kind == .direct ? L("等待直传") : L("本机中转")
        } else if route.sourceLocal && !route.targetLocal {
            x.kind = .up
        } else if !route.sourceLocal && route.targetLocal {
            x.kind = .down
        } else {
            x.kind = .local
        }
        if !it.isDir && !it.isLink && (x.kind == .up || x.kind == .down),
           let remote = x.kind == .up ? route.dp : route.sp,
           let host=remote.hostId,let endpoint=remote.ctl?.verifiedEndpointIdentity, !endpoint.isEmpty {
            x.checkpoint=SftpCheckpoint(direction:x.kind == .up ? .upload : .download,
                hostID:host,endpoint:endpoint,source:x.srcPath,destination:SftpKit.pathJoin(x.dstDir,x.name),
                sourceLabel:x.srcLabel,destinationLabel:x.dstLabel,size:it.size,mtime:it.mtime,mode:it.mode,policy:policy)
        }
        buildXferRow(x)
        xers.append(x)
        xheadSync()
        updateRow(x)
        if x.checkpoint != nil {
            persistCheckpoint(x,force:true) { [weak self,weak x] in
                guard let self,let x,x.state == .run else { return }
                guard route.isCurrent, let session = x.kind == .up ? route.targetSession : route.sourceSession else {
                    self.finishXfer(x,.paused,L("连接已断开"));return
                }
                self.beginResumable(x,session:session)
            }
            return
        }
        // Core appends the source basename to an existing directory. A failed
        // directory copy may already have created the destination root.
        let target = cc.retry != nil && it.isDir && (it.path as NSString).lastPathComponent == it.name
            ? x.dstDir : SftpKit.pathJoin(x.dstDir, x.name)
        switch x.kind {
        case .up:
            guard let ds = route.targetSession else {
                finishXfer(x, .fail, L("连接已断开")); return
            }
            x.req = hb_sftp_upload(ds.sess, x.srcPath, target,
                                   hb_sftp_conflict(x.policy))
            x.sess = ds
        case .down:
            guard let ss = route.sourceSession else {
                finishXfer(x, .fail, L("连接已断开")); return
            }
            x.req = hb_sftp_download(ss.sess, x.srcPath, target,
                                     hb_sftp_conflict(x.policy))
            x.sess = ss
        case .direct:
            pumpDirectTransfers()
        case .relay:
            startRelay(x)
        case .local:
            startLocal(x)
        }
    }

    private func startRelay(_ x: Xfer) {
        guard x.state == .run,let route=x.route,route.isCurrent,
              let source=route.sourceSession,route.targetSession != nil else {
            finishXfer(x,.fail,L("连接已断开"));return
        }
        x.kind = .relay;x.routeStatus=L("本机中转")
        let directory=NSTemporaryDirectory()+"harbor-relay-"+UUID().uuidString
        do {
            try FileManager.default.createDirectory(atPath:directory,withIntermediateDirectories:false,
                attributes:[.posixPermissions:0o700])
        } catch { finishXfer(x,.fail,L("无法创建临时目录"));return }
        x.tmpDir=directory;x.tmpPath=SftpKit.pathJoin(directory,x.name);x.phase=0
        x.req=hb_sftp_download(source.sess,x.srcPath,x.tmpPath!,HB_SFTP_OVERWRITE);x.sess=source
        if x.req == 0 { finishXfer(x,.fail,L("传输失败")) }
        updateRow(x)
    }
    private func pumpDirectTransfers() {
        guard !suspendingDirect else { return }
        for x in xers where x.state == .run && x.kind == .direct && x.directJob == nil {
            guard directJobs.count < min(conc,2) else { break }
            guard let route=x.route,route.isCurrent,let source=route.sourceSession,let target=route.targetSession else {
                finishXfer(x,.fail,L("连接已断开"));continue
            }
            let job=SftpDirectTransfer(
                source:.init(session:source,host:route.sp?.ctl?.transferAddress ?? ""),
                target:.init(session:target,host:route.dp.ctl?.transferAddress ?? ""),
                sourcePath:x.srcPath,destination:SftpKit.pathJoin(x.dstDir,x.name),policy:x.policy)
            x.directJob=job;directJobs[x.id]=x
            let claims=transferClaims
            job.onPhase={ [weak self,weak x] phase in
                guard let self,let x,x.state == .run else { return }
                x.routeStatus = phase == .connecting ? L("建立直传") : L("直传")
                self.updateRow(x)
            }
            job.onProgress={ [weak self,weak x] done,total,files in
                guard let self,let x,x.state == .run else { return }
                let now=Date()
                x.acc += done >= x.done ? done-x.done:0;x.done=done;x.total=total;x.directFiles=files
                if let previous=x.emaT,now.timeIntervalSince(previous)>=0.25 {
                    let speed=Double(done >= x.emaDone ? done-x.emaDone:0)/now.timeIntervalSince(previous)
                    x.ema=x.ema>0 ? x.ema*0.6+speed*0.4:speed;x.emaT=now;x.emaDone=done
                } else if x.emaT == nil { x.emaT=now;x.emaDone=done }
                self.updateRow(x)
            }
            job.onCompletion={ [weak self,x] outcome in
                x.directJob=nil
                // Release after helper cleanup even when reset removed the row or the view died.
                defer {
                    if x.directJob == nil && !(x.state == .run && x.kind == .relay),let owner=x.claimOwner {
                        claims.release(owner);x.claimOwner=nil
                    }
                }
                guard let self else { return }
                self.directJobs.removeValue(forKey:x.id)
                defer { self.pumpDirectTransfers() }
                guard x.state == .run else { return }
                switch outcome {
                case .success(let receipt):
                    x.actualDestination=receipt.path;x.skipped=receipt.skipped
                    x.done=receipt.bytes;x.total=receipt.bytes;x.acc=receipt.bytes
                    self.finishXfer(x,.done,nil)
                case .unavailable(let reason):
                    x.routeDetail=reason;self.startRelay(x)
                case .failure(let reason): self.finishXfer(x,.fail,reason)
                case .cancelled: self.finishXfer(x,.cancel,nil)
                }
            }
            job.start()
        }
    }

    private func persistCheckpoint(_ x:Xfer,force:Bool=false,completion:(()->Void)?=nil) {
        guard var record=x.checkpoint else { completion?();return }
        guard force || Date().timeIntervalSince(x.checkpointSavedAt)>2 else { completion?();return }
        x.checkpointSavedAt=Date();record.done=x.done;record.updated=Date();x.checkpoint=record
        SftpResumeRegistry.shared.update(record,owner:resumeOwner) { [weak self,weak x] ok in
            if !ok,let x,!x.persistenceWarning {
                x.persistenceWarning=true
                self?.toast(L("续传记录保存失败，此任务仅本次运行可续传"))
            }
            completion?()
        }
    }
    private func beginResumable(_ x:Xfer,session:Session) {
        guard let record=x.checkpoint,x.state == .run else { return }
        x.sess=session;x.cancelRequested=false;x.ema=0;x.emaT=nil;x.emaDone=0
        x.resumed=0;x.verified=0;x.verifying=false;x.done=0;x.err=nil
        x.req = record.direction == .upload
            ? hb_sftp_upload_resumable(session.sess,record.source,record.destination,hb_sftp_conflict(record.policy),record.id.uuidString)
            : hb_sftp_download_resumable(session.sess,record.source,record.destination,hb_sftp_conflict(record.policy),record.id.uuidString)
        updateResumeButtons(x);updateRow(x);xheadSync()
        if x.req == 0 { finishXfer(x,.fail,L("无法启动续传任务")) }
    }
    private func updateResumeButtons(_ x:Xfer) {
        guard x.checkpoint != nil else { return }
        x.pauseButton?.isEnabled=true
        x.pauseButton?.isHidden = x.state == .done || x.state == .cancel
        x.pauseButton?.title = x.state == .run ? L("暂停") : L("移除")
        if let button=x.pauseButton as? HBtn { x.pauseButtonWidth?.constant=max(46,button.paddedContentSize.width) }
        x.pauseButton?.toolTip = x.state == .run ? L("暂停并保留已传内容") : L("移除续传记录，保留磁盘上的未完成文件")
        x.xbtn?.isEnabled=true
        x.xbtn?.isHidden = x.state == .done || x.state == .cancel
        (x.xbtn as? TransferActionButton)?.showResume(x.state != .run)
        let labelWidth=x.xbtn.map { ($0.title as NSString).size(withAttributes:[.font:$0.font ?? NSFont.systemFont(ofSize:12.5)]).width+12 } ?? 46
        x.buttonWidth?.constant = x.state == .run ? 23 : max(46,labelWidth)
    }
    @objc private func pauseTransfer(_ sender:NSButton) {
        guard let x=xers.first(where: { $0.id==sender.tag }),x.checkpoint != nil else { return }
        if x.state == .run {
            if x.req != 0,let session=x.sess { hb_sftp_pause(session.sess,x.req);sender.isEnabled=false }
            else { finishXfer(x,.paused,nil) }
            return
        }
        guard let window else { return }
        let alert=NSAlert();alert.messageText=L("移除续传记录？")
        alert.informativeText=L("此操作保留磁盘上的 .harbor-resume 未完成文件，不会删除最终文件。移除记录后无法继续此任务，可稍后手动清理未完成文件。")
        alert.addButton(withTitle:L("移除记录"));alert.addButton(withTitle:L("取消"))
        alert.beginSheetModal(for:window) { [weak self,weak x] response in
            guard response == .alertFirstButtonReturn,let self,let x,x.state != .run else { return }
            if let id=x.checkpoint?.id { SftpResumeRegistry.shared.remove(id,owner:self.resumeOwner) }
            self.resumeWaiting.removeValue(forKey:x.id)
            if let row=x.row { self.xlist.removeArrangedSubview(row);row.removeFromSuperview() }
            self.xers.removeAll { $0 === x };self.xheadSync()
        }
    }
    private func resumeTransfer(_ x:Xfer) {
        guard let record=x.checkpoint,x.state == .paused || x.state == .fail else { return }
        guard let pane=panes.first(where: { $0.state == .browse && !$0.isLocal && $0.hostId == record.hostID }) else {
            guard let empty=panes.first(where: { $0.state == .select }) else {
                toast(L("请先在任一栏连接原主机，再继续此任务"));return
            }
            let hosts=HostStore();hosts.reload()
            guard hosts.hosts.contains(where: { $0.id==record.hostID }) else { toast(L("原主机已删除，无法继续此任务"));return }
            x.state = .paused;empty.pick(record.hostID);resumeWaiting[x.id]=empty.transferGeneration
            toast(L("连接原主机后将校验并继续此任务"));return
        }
        guard pane.ctl?.verifiedEndpointIdentity == record.endpoint,let session=pane.sess else {
            toast(L("主机、账号、跳板链或主机密钥已变化，已阻止续传"));return
        }
        // Reserve the original absolute target across every window. A pane's
        // current directory never retargets a saved task.
        let key=TransferClaims.Key(
            source:.init(storage:record.direction == .upload ? .local : .remote(record.hostID),path:record.source),
            destination:.init(storage:record.direction == .upload ? .remote(record.hostID) : .local,path:record.destination))
        let owner=UUID()
        guard transferClaims.reserve(key,owner:owner)==nil else { toast(L("目标正在被另一任务写入"));return }
        x.claimOwner=owner;x.state = .run;x.err=nil
        x.sp = record.direction == .download ? pane : nil
        x.dp = record.direction == .upload ? pane : nil
        x.route=nil;x.sess=session;x.finderHostID=record.hostID;x.finderUser=pane.transferUser
        updateResumeButtons(x);updateRow(x);xheadSync()
        let generation=pane.transferGeneration
        let checked:(FsRes)->Void = { [weak self,weak x,weak pane] result in
            guard let self,let x,x.state == .run else { return }
            guard let pane,pane.transferGeneration==generation,pane.sess === session else {
                self.finishXfer(x,.paused,L("连接已变化"));return
            }
            guard result.ok,let entry=result.entries.first,!entry.isDir,!entry.isLink,
                  entry.size==record.size,entry.mtime==record.mtime else {
                self.finishXfer(x,.fail,L("源文件已变化或不可用，未修改目标文件"));return
            }
            self.persistCheckpoint(x,force:true) { [weak self,weak x,weak pane] in
                guard let self,let x,x.state == .run,let pane,pane.transferGeneration==generation,pane.sess === session else { return }
                self.beginResumable(x,session:session)
            }
        }
        if record.direction == .upload { LocalFs().stat(record.source,checked) }
        else { pane.fs?.stat(record.source,checked) }
    }

    func downloadPromise(from pane:SftpPane,entry:FsEntry,to url:URL,completion:@escaping (Error?) -> Void) {
        guard pane.state == .browse, !pane.isLocal, let session = pane.sess else {
            completion(CocoaError(.fileReadUnknown)); return
        }
        let owner = UUID()
        let key = TransferClaims.Key(source:.init(storage:.remote(pane.hostId ?? ""),path:entry.path),
            destination:.init(storage:.local,path:url.path))
        guard transferClaims.reserve(key,owner:owner) == nil else { completion(CocoaError(.fileWriteFileExists)); return }
        let x = Xfer(); nextXid += 1; x.id = nextXid; x.claimOwner = owner
        x.kind = .down; x.sp = pane; x.sess = session; x.name = url.lastPathComponent
        x.srcPath = entry.path; x.dstDir = url.deletingLastPathComponent().path
        x.srcLabel = pane.hname; x.dstLabel = L("Finder")
        x.promiseCompletion = completion; x.finderExport = true
        x.finderHostID = pane.hostId; x.finderUser = pane.transferUser
        buildXferRow(x); xers.append(x); xheadSync(); updateRow(x)
        x.req = hb_sftp_download(session.sess,entry.path,url.path,HB_SFTP_SKIP)
        if x.req == 0 { finishXfer(x,.fail,L("无法启动下载")) }
    }

    // ---------------- row UI ----------------
    private func buildXferRow(_ x: Xfer) {
        let row = TransferQueueRow()
        row.orientation = .horizontal
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 10
        row.edgeInsets = NSEdgeInsets(top: 7, left: 16,
                                      bottom: 6, right: 16)
        let ic = TransferStatusIcon()
        ic.setAccessibilityIdentifier("xfer-status-\(x.id)")
        ic.translatesAutoresizingMaskIntoConstraints = false
        ic.widthAnchor.constraint(equalToConstant: 13).isActive = true
        ic.heightAnchor.constraint(equalToConstant: 13).isActive = true
        x.statusIcon = ic
        ic.update(state: x.state, skipped: x.skipped)
        row.addArrangedSubview(ic)
        let nm = TransferQueueLabel(x.name, role: .name)
        nm.hbText = "inherit"
        nm.lineBreakMode = .byTruncatingTail
        nm.translatesAutoresizingMaskIntoConstraints = false
        nm.widthAnchor.constraint(equalToConstant: 150).isActive = true
        nm.toolTip = x.name
        nm.setAccessibilityIdentifier("xfer-name-\(x.id)")
        row.addArrangedSubview(nm)
        let dl = TransferQueueLabel("\(x.srcLabel) → \(x.dstLabel)", role: .direction)
        dl.hbText = "text3"
        dl.lineBreakMode = .byTruncatingTail
        dl.translatesAutoresizingMaskIntoConstraints = false
        dl.widthAnchor.constraint(equalToConstant: 130).isActive = true
        x.directionLabel=dl
        dl.toolTip = dl.stringValue
        dl.setAccessibilityIdentifier("xfer-direction-\(x.id)")
        row.addArrangedSubview(dl)
        let track = TransferProgressView(frame: .zero)
        track.translatesAutoresizingMaskIntoConstraints = false
        track.setAccessibilityIdentifier("xfer-progress-\(x.id)")
        NSLayoutConstraint.activate([
            track.heightAnchor.constraint(equalToConstant: 5),
            track.widthAnchor.constraint(greaterThanOrEqualToConstant: 60),
        ])
        x.progress = track
        row.addArrangedSubview(track)
        let pct = TransferQueueLabel("0%", role: .stats)
        pct.hbText = "text2"
        pct.alignment = .right
        pct.lineBreakMode = .byTruncatingTail
        pct.translatesAutoresizingMaskIntoConstraints = false
        pct.widthAnchor.constraint(equalToConstant: 110).isActive = true
        row.addArrangedSubview(pct)
        pct.setAccessibilityIdentifier("xfer-stats-\(x.id)")
        x.pct = pct
        if x.checkpoint != nil {
            let pause=HBtn(L("暂停"),style:.gray,sm:true)
            pause.target=self;pause.action=#selector(pauseTransfer(_:));pause.tag=x.id
            pause.translatesAutoresizingMaskIntoConstraints=false
            let width=pause.widthAnchor.constraint(equalToConstant:max(46,pause.paddedContentSize.width))
            width.isActive=true;x.pauseButtonWidth=width
            pause.heightAnchor.constraint(equalToConstant:23).isActive=true
            pause.setAccessibilityIdentifier("xfer-pause")
            row.addArrangedSubview(pause);x.pauseButton=pause
        }
        let xb = TransferActionButton(target:self,action:#selector(xferBtn(_:)))
        xb.translatesAutoresizingMaskIntoConstraints = false
        xb.tag = x.id
        let actionWidth = xb.widthAnchor.constraint(equalToConstant: 23)
        actionWidth.isActive = true; x.buttonWidth = actionWidth
        xb.heightAnchor.constraint(equalToConstant: 23).isActive = true
        xb.setAccessibilityIdentifier("xfer-btn")
        row.addArrangedSubview(xb)
        x.xbtn = xb
        x.row = row
        row.translatesAutoresizingMaskIntoConstraints = false
        xlist.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: xlist.widthAnchor).isActive = true
        let height = row.heightAnchor.constraint(equalToConstant: row.naturalHeight)
        height.isActive = true; x.rowHeight = height
    }

    private func xferByReq(_ req: UInt32, _ s: Session?) -> Xfer? {
        xers.first { $0.state == .run && $0.req == req &&
                   (s == nil || $0.sess === s) }
    }

    func updateRow(_ x: Xfer) {
        let endpoints="\(x.srcLabel) → \(x.dstLabel)"
        x.directionLabel?.stringValue = x.routeStatus.isEmpty ? endpoints : x.routeStatus+" · "+endpoints
        x.directionLabel?.toolTip = [endpoints,x.routeStatus,x.routeDetail ?? ""].filter { !$0.isEmpty }.joined(separator:"\n")
        var pct = x.total > 0 ? Double(x.done) / Double(x.total) * 100
                            : (x.kind == .direct ? 0 : (x.done > 0 ? 100 : 0))
        if x.state == .done { pct = 100 }
        pct = min(100, pct)
        let color = x.state == .done ? (x.skipped ? "line" : "green") : x.state == .fail ? "red"
            : x.state == .cancel ? "cancelled" : "blue"
        x.progress?.update(percent: pct, color: color)
        x.statusIcon?.update(state: x.state, skipped: x.skipped)
        switch x.state {
        case .run:
            if x.kind == .direct && x.total == 0 {
                x.pct?.stringValue = x.done > 0 ? SftpKit.fmtSize(x.done)+" · "+SftpKit.fmtSpeed(x.ema) : x.routeStatus
                x.pct?.toolTip = String(format:L("已接收 %@，%llu 个文件"),SftpKit.fmtSize(x.done),x.directFiles)
                break
            }
            if x.verifying {
                x.pct?.stringValue=L("校验已传内容")
                x.pct?.toolTip=String(format:L("已校验 %@，校验成功后继续传输"),SftpKit.fmtSize(x.verified))
                break
            }
            var t = "\(Int(pct))%"
            if x.phase == 1 { t += " · " + L("上传") }
            else if x.kind == .relay { t += " · " + L("下载") }
            if x.total > 0 && x.ema > 0 && x.done < x.total {
                let s = Int((Double(x.total - x.done)) / x.ema)
                t += " · ~\(max(1, s))s"
            }
            t += " · " + SftpKit.fmtSpeed(x.ema)
            x.pct?.stringValue = "\(Int(pct))% · " + SftpKit.fmtSpeed(x.ema)
            x.pct?.toolTip = t
        case .done:
            let el = Date().timeIntervalSince(x.t0)
            x.pct?.stringValue = x.skipped ? L("已跳过") : L("完成")
            x.pct?.toolTip = x.pct?.stringValue
            if !x.skipped && el > 0.05 && x.acc > 0 {
                x.pct?.toolTip = L("完成") + " · " + SftpKit.fmtSpeed(Double(x.acc) / el)
            }
        case .fail:
            x.pct?.stringValue = L("失败") + ": "
                + (x.err ?? L("未知错误"))
        case .cancel:
            x.pct?.stringValue = L("已取消")
        case .paused:
            x.pct?.stringValue = L("已暂停")
            if let error=x.err { x.pct?.stringValue += " · " + error }
        }
        if x.state != .run && x.state != .done { x.pct?.toolTip = x.pct?.stringValue }
        if let row = x.row as? TransferQueueRow, x.rowHeight?.constant != row.naturalHeight {
            x.rowHeight?.constant = row.naturalHeight
            xheadSync()
        }
    }

    private func xheadSync() {
        let kept = TransferQueueRetention.retained(xers)
        let keptIDs=Set(kept.map(\.id))
        for job in xers where !keptIDs.contains(job.id) {
            if let row = job.row { xlist.removeArrangedSubview(row); row.removeFromSuperview() }
        }
        xers = kept
        let active = xers.filter { $0.state == .run }.count
        let title = String(format: L("传输队列 · %d 进行中"), active)
        let font = NSFont.systemFont(ofSize: 12, weight: .bold)
        let text = vSystemText(title, font: font,
            fallbackFont: NSFont(name: "PingFangSC-Semibold", size: 12) ?? font,
            breakMode: .byTruncatingTail)
        xhead.attributedStringValue = text
        xclear.isHidden = !xers.contains { $0.state == .done || $0.state == .cancel }
        xclearFailed.isHidden = !xers.contains { $0.state == .fail }
        let empty = xers.isEmpty
        xwrap.isHidden = empty
        let titleHeight = (text.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
            as? NSParagraphStyle)?.minimumLineHeight ?? 0
        let actions: [HBtn] = [xclear, xclearFailed]
        let actionHeight = actions
            .filter { !$0.isHidden }.map { $0.paddedContentSize.height }.max() ?? 0
        xwrap.headerHeight = max(13, titleHeight, actionHeight) + 14
        xwrap.rowsHeight = xers.reduce(0) { $0 + ($1.rowHeight?.constant ?? 0) }
        xwrapZeroH.constant = empty ? 0 : min(180, 1 + xwrap.headerHeight + xwrap.rowsHeight)
        xwrap.needsLayout = true
    }

    func cleanupTmp(_ x: Xfer) {
        if let d = x.tmpDir { _ = LocalFs.rmrf(d) }
        x.tmpDir = nil; x.tmpPath = nil
    }

    private func notifyXfer(_ x: Xfer, _ st: XState) {
        let center = notifications ?? NotifyCenter.shared
        let ok = st == .done
        let kind = ok ? (x.skipped ? "info" : "ok") : st == .cancel ? "info" : "err"
        let verb = ok ? (x.skipped ? L("已跳过") : L("传输完成"))
                 : st == .cancel ? L("传输已取消") : L("传输失败")
        let t = "\(verb) · \(x.name)"
        let b = "\(x.srcLabel) → \(x.dstLabel)"
        let notificationID = center.post(kind: kind, title: t, body: b,
                                                       targetID: tab?.id)
        if v_tabFocused() {
            let target = tab?.id
            let owner = window as? MainWindow
            showToast(SftpToast(text: b, title: t, kind: ToastKind(rawValue: kind) ?? .info,
                onBody: { [weak owner] in
                    center.markRead(notificationID)
                    if let target { owner?.selectNotificationTarget(target) }
                }))
        } else {
            center.system.post(
                title: t, body: b, notificationID: notificationID, targetID: tab?.id,
                priorityHigh: !ok)
        }
    }
    private func v_tabFocused() -> Bool {
        guard let w = window as? MainWindow else { return false }
        return w.selTab < w.tabs.count && w.tabs[w.selTab] === tab
    }

    func finishXfer(_ x: Xfer, _ st: XState, _ err: String?, releaseClaim: Bool = true) {
        guard x.state == .run, st != .run else { return }
        if releaseClaim, let owner = x.claimOwner { transferClaims.release(owner); x.claimOwner = nil }
        x.state = st
        nextFinishedSequence += 1; x.finishedSequence = nextFinishedSequence
        x.req = 0
        x.sess = nil
        if let err { x.err = err }
        if st != .run {
            if x.checkpoint != nil {
                if st == .done || st == .cancel {
                    SftpResumeRegistry.shared.remove(x.checkpoint!.id,owner:resumeOwner) { [weak self] ok in
                        if !ok { self?.toast(L("续传记录清理失败，下次启动可能再次显示旧任务")) }
                    }
                } else { persistCheckpoint(x,force:true) }
                updateResumeButtons(x)
            }
            if st != .paused, x.recordResult, let vault = Vault.shared.vault, x.route != nil || x.finderExport || x.checkpoint != nil {
                let outcome: TransferLog.Outcome = st == .done ? (x.skipped ? .skipped : .completed)
                    : st == .cancel ? .cancelled : .failed
                let log = TransferLog(user: x.route?.logUser ?? x.finderUser,
                    host: x.name + " · " + x.srcLabel + " → " + x.dstLabel,
                    hostID: x.route?.logHostID ?? x.finderHostID ?? x.checkpoint?.hostID,
                    paths: x.srcPath + " → " + (x.actualDestination ?? SftpKit.pathJoin(x.dstDir, x.name)))
                if log.append(to: vault, outcome: outcome,
                    duration: Int64(Date().timeIntervalSince(x.t0)), error: x.err) != HB_OK {
                    toast(L("传输结果日志写入失败"))
                }
            }
            cleanupTmp(x)
            if x.lcop != nil { x.lcop = nil }
            if x.checkpoint == nil {
                x.xbtn?.isHidden = st != .fail || x.finderExport
                if st == .fail { (x.xbtn as? TransferActionButton)?.showRetry(); x.buttonWidth?.constant = 46 }
            }
            if x.notifyResult && st != .paused { notifyXfer(x, st) }
        }
        updateRow(x)
        xheadSync()
        if st == .done, let dp = x.dp, dp.state == .browse,
           dp.fs === x.route?.targetFS, dp.cwd == x.dstDir {
            dp.refreshAfterTransfer()
        }
        if let completion = x.promiseCompletion {
            x.promiseCompletion = nil
            completion(st == .done && !x.skipped ? nil : NSError(domain:NSCocoaErrorDomain,
                code: st == .cancel ? NSUserCancelledError : NSFileWriteUnknownError,
                userInfo:[NSLocalizedDescriptionKey:err ?? L("下载失败")]))
        }
    }

    /// SFTP DONE/PROGRESS 分发（pane 事件泵调用）。
    func xferDispatch(_ p: SftpPane, _ r: hb_sftp_result) {
        guard let x = xferByReq(r.req, p.sess) else { return }
        let now = Date()
        if r.kind == HB_SFTP_R_PROGRESS {
            let dd = r.done
            x.verifying=r.verifying;x.verified=r.verified
            if r.resumed > x.resumed { x.done=max(x.done,r.resumed);x.emaDone=max(x.emaDone,r.resumed);x.resumed=r.resumed }
            x.acc += dd >= x.done ? dd - x.done : 0
            x.done = dd
            if x.emaT == nil { x.emaT = now; x.emaDone = dd }
            else if dd > x.emaDone {
                let dt = now.timeIntervalSince(x.emaT!)
                if dt >= 0.25 {
                    let inst = Double(dd - x.emaDone) / dt
                    x.ema = x.ema > 0 ? x.ema * 0.6 + inst * 0.4 : inst
                    x.emaT = now; x.emaDone = dd
                }
            }
            x.total = r.total
            persistCheckpoint(x)
            updateRow(x)
            return
        }
        guard r.kind == HB_SFTP_R_DONE else { return }
        // DONE
        if var record=x.checkpoint {
            record.done=r.done
            if let path=r.partial_path { record.partial=String(cString:path) }
            x.checkpoint=record;x.done=r.done;x.total=r.total
        }
        if x.kind == .relay && x.phase == 0 && r.status == HB_SFTP_OK {
            x.phase = 1
            x.done = 0; x.total = 0
            guard let route = x.route, route.isCurrent, let ds = route.targetSession else {
                finishXfer(x, .fail, L("连接已断开")); return
            }
            let t = SftpKit.pathJoin(x.dstDir, x.name)
            x.req = hb_sftp_upload(ds.sess, x.tmpPath!, t,
                                   hb_sftp_conflict(x.policy))
            x.sess = ds
            updateRow(x)
            return
        }
        if r.skipped { x.skipped = true }
        if r.status == HB_SFTP_OK || r.skipped {
            finishXfer(x, .done, nil)
        } else if r.status == HB_SFTP_ERR_PAUSED || (x.checkpoint != nil && r.status == HB_SFTP_ERR_CONN) {
            finishXfer(x,.paused,r.status == HB_SFTP_ERR_PAUSED ? nil : L("连接已断开"))
        } else if r.status == HB_SFTP_ERR_CANCELLED {
            finishXfer(x, x.err == nil ? .cancel : .fail, x.err)
        } else {
            finishXfer(x, .fail,
                r.message.map { String(cString: $0) } ?? L("传输失败"))
        }
    }

    /// session 断 → 其上所有 run xfer fail。
    func xferFailSession(_ s: Session?, _ why: String) {
        guard let s else { return }
        for x in xers where x.state == .run {
            if x.kind == .direct && (x.route?.sourceSession === s || x.route?.targetSession === s) {
                if let job=x.directJob { job.endpointLost(s) }
                else { finishXfer(x,.fail,why) }
            } else if x.sess === s {
                finishXfer(x, x.cancelRequested ? .cancel : x.checkpoint != nil ? .paused : .fail, x.cancelRequested ? nil : why)
            } else if x.kind == .relay, x.phase == 0, x.route?.targetSession === s,
                      let active = x.sess, x.req != 0 {
                x.err = why
                hb_sftp_cancel(active.sess, x.req)
            }
        }
    }

    // ---------------- local copy ----------------
    private func startLocal(_ x: Xfer) {
        let dst = SftpKit.pathJoin(x.dstDir, x.name)
        let op = LocalCopy(src: x.srcPath, dst: dst, policy: x.policy)
        x.lcop = op
        x.tick = Timer.scheduledTimer(withTimeInterval: 0.12,
                                      repeats: true) { [weak self, weak x] _ in
            guard let self, let x, x.state == .run else { return }
            self.lcTick(x)
        }
        op.run { [weak self, x] in
            guard let self else { return }
            defer {
                if let owner = x.claimOwner { self.transferClaims.release(owner); x.claimOwner = nil }
            }
            x.tick?.invalidate(); x.tick = nil
            self.lcTick(x)
            // LocalCopy cleans its own partial files before this callback.
            // A reset must not delete an already committed successful copy.
            if x.state != .run {
                // 已被外部置位（取消/断连）
            } else if let e = op.err {
                self.finishXfer(x, .fail, e)
            } else if op.cancelled {
                self.finishXfer(x, .cancel, nil)
            } else if op.skipped {
                x.skipped = true
                self.finishXfer(x, .done, nil)
            } else {
                self.finishXfer(x, .done, nil)
            }
        }
    }
    private func lcTick(_ x: Xfer) {
        guard let o = x.lcop else { return }
        let now = Date()
        x.acc += o.done >= x.done ? o.done - x.done : o.done
        x.done = o.done
        if x.emaT == nil { x.emaT = now; x.emaDone = o.done }
        else if o.done > x.emaDone {
            let dt = now.timeIntervalSince(x.emaT!)
            if dt >= 0.25 {
                let inst = Double(o.done - x.emaDone) / dt
                x.ema = x.ema > 0 ? x.ema * 0.6 + inst * 0.4 : inst
                x.emaT = now; x.emaDone = o.done
            }
        }
        x.total = o.total
        updateRow(x)
    }

    // ---------------- queue buttons ----------------
    @objc private func xferBtn(_ b: NSButton) {
        guard let x = xers.first(where: { $0.id == b.tag }) else { return }
        if x.state == .run {
            if x.kind == .direct {
                if let job=x.directJob { x.cancelRequested=true;x.xbtn?.isEnabled=false;job.cancel() }
                else { finishXfer(x,.cancel,nil) }
                return
            }
            if x.req != 0, let s = x.sess {
                hb_sftp_cancel(s.sess, x.req)
            }
            if let o = x.lcop, !o.cancel() { return }
            if x.kind != .local && !(x.req != 0 && x.sess != nil) {
                finishXfer(x, .cancel, nil)
            }
            if x.kind == .local {
                x.cancelRequested = true
                x.xbtn?.isEnabled = false
            }
            return
        }
        if x.checkpoint != nil && (x.state == .paused || x.state == .fail) {
            resumeTransfer(x);return
        }
        if x.state == .fail {
            guard let original = x.route, let entry = x.entry else { return }
            guard let route = TransferRoute(sp: original.sp, dp: original.dp,
                                            destinationDirectory: original.destinationDirectory) else {
                toast(L("请先在原栏重新连接原主机，再重试传输")); return
            }
            guard route.sourceStorage == original.sourceStorage, route.targetStorage == original.targetStorage,
                  route.sourceEndpoint == original.sourceEndpoint, route.targetEndpoint == original.targetEndpoint else {
                toast(L("原传输连接已变化，请重新选择文件")); return
            }
            queueTransfer([entry], route: route, policy: x.policy, retry: x)
        }
    }
    @objc private func clearDone() {
        for x in xers where x.state == .done || x.state == .cancel {
            if let row = x.row { xlist.removeArrangedSubview(row); row.removeFromSuperview() }
        }
        xers.removeAll { $0.state == .done || $0.state == .cancel }
        xheadSync()
    }

    @objc private func clearFailed() {
        for job in xers where job.state == .fail && job.checkpoint == nil {
            if let row = job.row { xlist.removeArrangedSubview(row); row.removeFromSuperview() }
        }
        xers.removeAll { $0.state == .fail && $0.checkpoint == nil }; xheadSync()
    }

    // ---------------- 断开/释放 ----------------
    /// dev：取消（run）/重试（fail）指定 xfer —— 与 xferBtn 同路径。
    func devXfer(_ id: Int) {
        let b = NSButton()
        b.tag = id
        xferBtn(b)
    }
    func devClearDone() { clearDone() }

    func disconnectAll() {
        for p in panes {
            if p.ctl != nil || p.sess != nil {
                p.teardownConn()
                p.setState(.select)
            }
        }
    }
    func disconnect(hostID: String) {
        for pane in panes where pane.hostId == hostID || pane.connHostId == hostID {
            pane.teardownConn()
            pane.setState(.select)
        }
    }
    func closeMenus() { for p in panes { p.closeActions() } }
    func dismissMenu() -> Bool {
        guard let pane = panes.first(where: { $0.isMenuOpen }) else { return false }
        pane.closeActions()
        return true
    }
    func resetAfterVaultWipe() {
        teardown(recordResults: false)
        confQueue.removeAll(); activeConf = nil; confCurrent = nil
        for row in xlist.arrangedSubviews {
            xlist.removeArrangedSubview(row); row.removeFromSuperview()
        }
        OperationFeedback.dismiss(from: self)
        for pane in panes { pane.resetAfterVaultWipe() }
    }
    /// End every old route before revealing fresh pickers. Detached local-copy
    /// workers finish their own cancellation cleanup; late callbacks cannot
    /// reinsert cleared rows or publish a successful result for the new panes.
    func reset(feedbackIn source: NSView? = nil) {
        suspendingDirect=true
        defer { suspendingDirect=false }
        let running = xers.contains { $0.state == .run }
        let resumable=xers.contains { $0.state == .run && $0.checkpoint != nil }
        cancelTransferDestination(); cancelConflicts()
        for job in xers where job.state == .run {
            if job.checkpoint != nil {
                if job.req != 0,let session=job.sess { hb_sftp_pause(session.sess,job.req) }
                finishXfer(job,.paused,nil);continue
            }
            job.cancelRequested = true; job.notifyResult = false
            if let direct=job.directJob {
                direct.cancel()
                finishXfer(job,.cancel,nil,releaseClaim:false)
                continue
            }
            job.tick?.invalidate(); job.tick = nil
            if let copy = job.lcop, !copy.cancel() {
                job.skipped = copy.skipped
                lcTick(job)
                finishXfer(job, copy.err == nil ? .done : .fail, copy.err, releaseClaim: false)
                continue
            }
            if job.req != 0, let session = job.sess { hb_sftp_cancel(session.sess, job.req) }
            // LocalCopy seals its result before worker cleanup ends. Even if
            // finished is already true, retain its claim until the callback.
            finishXfer(job, .cancel, nil, releaseClaim: job.lcop == nil && job.directJob == nil)
        }
        for pane in panes { pane.resetAfterVaultWipe() }
        let keep=xers.filter { $0.checkpoint != nil && ($0.state == .paused || $0.state == .fail) }
        for job in xers where !keep.contains(where: { $0 === job }) {
            if let row=job.row { xlist.removeArrangedSubview(row);row.removeFromSuperview() }
        }
        xers=keep
        xheadSync()
        cleanOpenCache()
        OperationFeedback.dismiss(from: self)
        let message = resumable ? L("SFTP 已重置：可续传任务已暂停，其他进行中任务已取消") : running ? L("SFTP 已重置：双栏回到选择主机，进行中传输已取消") : L("SFTP 已重置：双栏回到选择主机")
        if let source { OperationFeedback.dismiss(from: source); OperationFeedback.info(message, in: source) }
        else { toast(message) }
    }
    /// Cancel uncommitted deletes and running transfers before disconnecting.
    func teardown(recordResults: Bool = true) {
        suspendingDirect=true
        defer { suspendingDirect=false }
        resumeLoadAllowed=false;resumeWaiting.removeAll()
        cancelTransferDestination()
        cancelConflicts()
        for x in xers where recordResults && x.state == .run && x.checkpoint != nil {
            if x.req != 0,let session=x.sess { hb_sftp_pause(session.sess,x.req) }
            finishXfer(x,.paused,nil)
        }
        for x in xers where x.state == .run {
            x.recordResult = recordResults
            x.notifyResult = false
            x.directJob?.cancel()
            if let op = x.lcop { x.cancelRequested = op.cancel() }
            else { x.cancelRequested = true }
        }
        for p in panes { p.teardownConn() }
        for x in xers where x.state == .run {
            if x.req != 0, let s = x.sess { hb_sftp_cancel(s.sess, x.req) }
            x.lcop?.cancel()
        }
        if !recordResults {
            for x in xers { if let record=x.checkpoint { SftpResumeRegistry.shared.remove(record.id,owner:resumeOwner) } }
        }
        xers.removeAll()
        SftpResumeRegistry.shared.release(owner:resumeOwner)
        cleanOpenCache()
        xheadSync()
    }

    // ============================ chmod sheet ============================
    /// linux act_chmod：3×3 rwx 矩阵 + 八进制，双向同步。
    func chmodSheet(paths: [String], initial: UInt32, pane: SftpPane) {
        guard !paths.isEmpty, let fs = pane.fs, let directory = pane.cwd else { return }
        let generation = pane.transferGeneration
        let a = NSAlert()
        a.messageText = L("修改权限")
        let sy = ChmodSync()
        let grid = NSGridView()
        grid.rowSpacing = 6
        grid.columnSpacing = 14
        let heads = [L("所有者"), L("组"), L("其他")]
        grid.addRow(with: [NSTextField(labelWithString: "")] +
            heads.map { h -> NSTextField in
                let l = NSTextField(labelWithString: h)
                l.textColor = .secondaryLabelColor
                return l
            })
        let colNames = ["r", "w", "x"]
        for row in 0..<3 {
            var cells: [NSView] = []
            let l = NSTextField(labelWithString: colNames[row])
            l.textColor = .secondaryLabelColor
            cells.append(l)
            for _ in 0..<3 {
                let cb = NSButton(checkboxWithTitle: "",
                                  target: nil, action: nil)
                cb.setAccessibilityIdentifier("chmod-cb")
                cb.target = sy
                cb.action = #selector(ChmodSync.cbToggled)
                sy.cbs.append(cb)
                cells.append(cb)
            }
            grid.addRow(with: cells)
        }
        let oct = NSTextField(frame: NSRect(x: 0, y: 0,
                                            width: 80, height: 22))
        oct.placeholderString = L("八进制，如 755")
        oct.setAccessibilityIdentifier("chmod-oct")
        oct.delegate = sy
        oct.target = sy
        oct.action = #selector(ChmodSync.octChanged(_:))
        sy.oct = oct
        let box = NSStackView()
        box.orientation = .vertical
        box.spacing = 10
        box.edgeInsets = NSEdgeInsets(top: 4, left: 10,
                                      bottom: 4, right: 10)
        box.addArrangedSubview(grid)
        box.addArrangedSubview(oct)
        a.accessoryView = box
        a.addButton(withTitle: L("应用"))
        a.addButton(withTitle: L("取消"))
        sy.toMatrix(initial)
        DialogRegistry.shared.present(alert: a, kind: "sftp-chmod",
                                      in: window) { [weak pane] ok in
            _ = sy   // sheet 期间保活
            guard ok, let pane else { return }
            guard pane.operationContextMatches(fs: fs, directory: directory, generation: generation) else {
                pane.v.toast(L("原目录或连接已变化，操作已取消")); return
            }
            guard let m = sy.parsedMode() else {
                pane.v.toast(L("请输入 000–777 范围内的八进制权限"), kind: .err); return
            }
            var results: [Int: FsRes] = [:]
            for (index, path) in paths.enumerated() {
                fs.chmod(path, mode: m) { [weak pane] result in
                    guard results[index] == nil else { return }
                    results[index] = result
                    guard results.count == paths.count, let pane else { return }
                    let failures = results.values.filter { !$0.ok }
                    var aggregate = FsRes(ok: failures.isEmpty)
                    if let failure = failures.first {
                        aggregate.message = String(format: L("权限已更新 %d/%d，%d 项失败：%@"),
                            paths.count - failures.count, paths.count, failures.count,
                            failure.message ?? L("未知错误"))
                    }
                    pane.finishOperation(aggregate, fs: fs, directory: directory, generation: generation,
                        success: String(format: L("已更新 %d 个条目的权限"), paths.count))
                }
            }
        }
    }


    // ---------------- dev state ----------------
    var devState: String {
        var s = ""
        for (i, p) in panes.enumerated() {
            s += "pane\(i): \(p.devState)\n"
        }
        s += "xers=\(xers.count)["
        s += xers.map {
            "\($0.id):\($0.name):\($0.state):\($0.done)/\($0.total)"
            + ($0.err.map { ":err=\($0)" } ?? "")
        }.joined(separator: ",")
        s += "]"
        return s
    }
}
extension hb_sftp_conflict {
    init(_ v: Int32) {
        self.init(rawValue: UInt32(bitPattern: v))
    }
}
private let HB_SFTP_OVERWRITE_I = Int32(HB_SFTP_OVERWRITE.rawValue)
extension XState: CustomStringConvertible {
    var description: String {
        switch self {
        case .run: return "run"
        case .done: return "done"
        case .fail: return "fail"
        case .cancel: return "cancel"
        case .paused: return "paused"
        }
    }
}

/// NSScrollView 的 document view 默认非翻转 → 内容吸底；
/// 翻转栈顶排（linux GtkBox 自上而下同序）。
private final class FlippedStack: NSStackView {
    override var isFlipped: Bool { true }
}

/// chmod sheet 的矩阵↔八进制同步（linux ChmodCtx 等价）。
private final class ChmodSync: NSObject, NSTextFieldDelegate {
    var cbs: [NSButton] = []
    weak var oct: NSTextField?
    private var updating = false
    func fromMatrix() -> UInt32 {
        var m: UInt32 = 0
        for col in 0..<3 { for row in 0..<3 {
            if cbs[row * 3 + col].state == .on {
                m |= 1 << (8 - (col * 3 + row))
            }
        } }
        return m
    }
    func toMatrix(_ m: UInt32) {
        updating = true
        for col in 0..<3 { for row in 0..<3 {
            cbs[row * 3 + col].state =
                (m & (1 << (8 - (col * 3 + row)))) != 0 ? .on : .off
        } }
        updating = false
        oct?.stringValue = String(m, radix: 8)
    }
    @objc func cbToggled() {
        guard !updating else { return }
        oct?.stringValue = String(fromMatrix(), radix: 8)
    }
    func parsedMode() -> UInt32? {
        guard let text = oct?.stringValue, !text.isEmpty,
              text.utf8.allSatisfy({ $0 >= 48 && $0 <= 55 }),
              let mode = UInt32(text, radix: 8), mode <= 0o777 else { return nil }
        return mode
    }
    func controlTextDidChange(_ notification: Notification) {
        if let field = notification.object as? NSTextField { octChanged(field) }
    }
    @objc func octChanged(_ tf: NSTextField) {
        guard !updating, let mode = parsedMode() else { return }
        toMatrix(mode)
    }
}

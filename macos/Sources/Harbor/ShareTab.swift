import AppKit
import CHarbor
import HarborKit

/// FR-12 viewer tab（对齐 linux/src/hb-share-page.c）：
/// 渲染 hb_share_peer 的 vt（TerminalView ext 模式）+ banner（观看 X ·
/// 权限 pill · 端到端加密 · 离开）+ 只读提示（rate-limit 3s）+ ended
/// overlay（保留最后一帧 + 原因 + 关闭）。
final class ShareTab: TermTab {
    override var sessionListState: SessionListState { ended ? .ended : hasSnapshot ? .ready : .connecting }
    override var sessionListDetail: String { ended ? L("已结束") : hasSnapshot ? L("共享会话") : L("正在连接共享会话…") }
    override var sessionListIcon: String { "generic" }
    /// 共享查看页不计在线（linux 无对应 tab 类型），也不做唤醒重连
    /// （restart() 会错误地起本地 shell）。
    override var onlineCount: Int { 0 }
    override var wakeReconnectable: Bool { false }
    /// 引擎 ctx（service peers 拥有；kill 时归还）。
    private(set) var ctx: ShareService.PeerCtx?
    private(set) var ended = false
    private(set) var endText = ""

    private var banner: SharePeerBanner!
    private var hasSnapshot = false
    private var noticeHeight: NSLayoutConstraint!
    private var noticeLbl: NSTextField!
    private var endBox: NSView!
    private var endReasonLbl: NSTextField!
    private var endClose: HBtn?
    override var stateDefaultAction: NSButton? { ended ? endClose : nil }
    private var viewport: ShareTerminalViewport?
    private var noticeTimer: Timer?
    private var lastNotice = Date.distantPast
    private var obs: [NSObjectProtocol] = []

    init(ctx: ShareService.PeerCtx, title: String) {
        self.ctx = ctx
        super.init(title: title, view: NSView())
        iconName = "broadcast"
        buildView(ctx)
        subscribe()
        updatePerm()
        fitTerm()
        term?.poke()
    }

    // ---------------- view ----------------

    private func buildView(_ ctx: ShareService.PeerCtx) {
        banner = SharePeerBanner { [weak self] in self?.onLeave() }
        banner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(banner)

        // 只读提示（banner 下小条，rate-limited）
        noticeLbl = NSTextField(labelWithString: "")
        noticeLbl.font = .systemFont(ofSize: 11)
        noticeLbl.hbText = "amber"
        noticeLbl.isHidden = true
        noticeLbl.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(noticeLbl)

        // 终端 letterbox + ended overlay
        let body = NSView()
        body.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(body)
        let term = TerminalView()
        term.extVt = ctx.vt
        term.onDeadInput = { [weak self] _ in
            self?.showNotice(L("只读模式，输入未生效"))
        }
        let viewport = ShareTerminalViewport(terminal:term)
        viewport.translatesAutoresizingMaskIntoConstraints = false
        body.addSubview(viewport); self.viewport = viewport
        self.term = term
        NSLayoutConstraint.activate([
            banner.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            banner.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            banner.topAnchor.constraint(equalTo: view.topAnchor),
            banner.heightAnchor.constraint(equalToConstant: banner.intrinsicContentSize.height),
            noticeLbl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            noticeLbl.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -14),
            noticeLbl.topAnchor.constraint(equalTo: banner.bottomAnchor),
            body.topAnchor.constraint(equalTo: noticeLbl.bottomAnchor),
            body.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            body.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            body.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            viewport.leadingAnchor.constraint(equalTo:body.leadingAnchor),
            viewport.trailingAnchor.constraint(equalTo:body.trailingAnchor),
            viewport.topAnchor.constraint(equalTo:body.topAnchor),
            viewport.bottomAnchor.constraint(equalTo:body.bottomAnchor),
        ])

        noticeHeight = noticeLbl.heightAnchor.constraint(equalToConstant: 0)
        noticeHeight.isActive = true

        // ended overlay：保留最后一帧 + 原因 + 关闭
        endBox = NSView()
        endBox.setAccessibilityIdentifier("share-ended-overlay")
        endBox.wantsLayer = true
        endBox.layer?.backgroundColor =
            Theme.card.color.withAlphaComponent(0.92).cgColor
        endBox.layer?.cornerRadius = 8
        endBox.isHidden = true
        endBox.translatesAutoresizingMaskIntoConstraints = false
        let eic = NSImageView(image: hbIcon("broadcast", size: 28,
                                            tint: Theme.dyn("termDim")))
        endReasonLbl = NSTextField(wrappingLabelWithString: L("共享已结束"))
        endReasonLbl.setAccessibilityIdentifier("share-end-reason")
        endReasonLbl.font = .systemFont(ofSize: 13)
        endReasonLbl.hbText = "text"
        endReasonLbl.alignment = .center
        let closeB = HBtn(L("关闭"))
        endClose = closeB
        closeB.target = self; closeB.action = #selector(onLeave)
        closeB.keyEquivalent = "\r"
        closeB.keyEquivalentModifierMask = []
        closeB.setAccessibilityIdentifier("share-end-close")
        closeB.constrainToContent(minimumWidth: 72)
        [eic, endReasonLbl, closeB].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            endBox.addSubview($0)
        }
        body.addSubview(endBox)
        NSLayoutConstraint.activate([
            endBox.centerXAnchor.constraint(equalTo: body.centerXAnchor),
            endBox.centerYAnchor.constraint(equalTo: body.centerYAnchor),
            endBox.widthAnchor.constraint(equalToConstant: 320),
            eic.topAnchor.constraint(equalTo: endBox.topAnchor,
                                     constant: 18),
            eic.centerXAnchor.constraint(
                equalTo: endBox.centerXAnchor),
            endReasonLbl.topAnchor.constraint(
                equalTo: eic.bottomAnchor, constant: 10),
            endReasonLbl.leadingAnchor.constraint(equalTo: endBox.leadingAnchor, constant: 16),
            endReasonLbl.trailingAnchor.constraint(equalTo: endBox.trailingAnchor, constant: -16),
            closeB.topAnchor.constraint(
                equalTo: endReasonLbl.bottomAnchor, constant: 14),
            closeB.centerXAnchor.constraint(
                equalTo: endBox.centerXAnchor),
            closeB.bottomAnchor.constraint(
                equalTo: endBox.bottomAnchor, constant: -16),
        ])
    }

    // ---------------- 事件 ----------------

    private func subscribe() {
        let nc = NotificationCenter.default
        obs.append(nc.addObserver(
            forName: ShareService.nPeerEvent, object: ctx,
            queue: .main) { [weak self] n in
                guard let ev = n.userInfo?["ev"]
                        as? ShareService.ShareEv else { return }
                self?.onPeerEv(ev)
            })
        obs.append(nc.addObserver(
            forName: ShareService.nPeerEnded, object: ctx,
            queue: .main) { [weak self] n in
                self?.showEnded(n.userInfo?["reason"] as? String)
            })
    }

    private func onPeerEv(_ ev: ShareService.ShareEv) {
        switch ev.type {
        case HB_SH_EV_SNAPSHOT:
            hasSnapshot = true
            updatePerm(); fitTerm(); term?.poke()
        case HB_SH_EV_RESIZE:
            fitTerm(); term?.poke()
        case HB_SH_EV_PAKE_OK:
            updatePerm()
        case HB_SH_EV_PERM:
            updatePerm()
        case HB_SH_EV_NOTICE:
            if !ev.text.isEmpty { showNotice(ev.text) }
        case HB_SH_EV_ENDED:
            showEnded(ev.text)
        case HB_SH_EV_PAKE_FAIL:
            showNotice(L("配对码错误"))
        case HB_SH_EV_LOCKED:
            showEnded("locked")
        case HB_SH_EV_ERROR:
            showNotice(ev.text.isEmpty ? L("共享出错") : ev.text)
        default: break
        }
        // JOINED/PRESENCE 等也可能改了 vt
        term?.poke()
    }

    // ---------------- 状态 ----------------

    private func updatePerm() {
        guard let ctx else { return }
        let collab = ctx.perm == HB_SHARE_COLLAB
        banner.update(title: ctx.peerTitle, collab: collab, ready: hasSnapshot, ended: ended)
        if let actual = ctx.peerTitle, !actual.isEmpty, actual != title { title = actual }
        term?.extWritable = collab && !ended
    }

    /// vt rows×cols → letterbox 尺寸约束（对齐 fit_term）。
    private func fitTerm() {
        guard let ctx, let v = ctx.vt, let term else { return }
        var r: Int32 = 24, c: Int32 = 80
        hb_vt_size(v, &r, &c)
        let cs = term.cellSizePx()
        if cs.width > 0 && cs.height > 0 {
            viewport?.terminalSize = NSSize(width:CGFloat(c)*cs.width+32,height:CGFloat(r)*cs.height+28)
        }
    }

    private func showNotice(_ txt: String) {
        let now = Date()
        if now.timeIntervalSince(lastNotice) < 3 { return }  // 3s rate-limit
        lastNotice = now
        noticeLbl.stringValue = txt
        noticeLbl.isHidden = false
        noticeHeight.constant = 20
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 3,
            repeats: false) { [weak self] _ in
            self?.noticeLbl.isHidden = true
            self?.noticeHeight.constant = 0
        }
    }

    func showEnded(_ reason: String?) {
        if ended { return }
        ended = true
        endText = ShareKit.endReason(reason)
        endReasonLbl.stringValue = endText
        endBox.isHidden = false
        updatePerm()
        statusDot = Theme.dotErr
    }

    @objc private func onLeave() {
        (view.window as? MainWindow)?.closeShareTab(self)
    }

    /// dev：viewer vt 可见屏文本（对齐 hb_share_page_screen）。
    func screenText() -> String {
        guard let v = ctx?.vt else { return "" }
        var rows: Int32 = 0, cols: Int32 = 0
        var out = ""
        hb_vt_lock(v)
        hb_vt_size(v, &rows, &cols)
        for r in 0..<rows {
            if let s = hb_vt_get_text(v, r, 0, r, cols - 1, false) {
                out += String(cString: s); free(s)
            }
            out += "\n"
        }
        hb_vt_unlock(v)
        return out
    }

    // ---------------- 生命周期 ----------------

    override func kill() {
        // 对齐 hb_share_page_dispose：先摘外部 vt（滞留的渲染/计时器
        // 不得再碰已释放的 vt），再 release peer。
        noticeTimer?.invalidate(); noticeTimer = nil
        for o in obs { NotificationCenter.default.removeObserver(o) }
        obs = []
        term?.extVt = nil
        if let c = ctx {
            ctx = nil
            ShareService.shared.releasePeer(c)
        }
        super.kill()
    }
}

/// Keep the owner's grid intact and expose every cell in a smaller window.
private final class ShareTerminalCanvas: NSView {
    let terminal: TerminalView
    override var isFlipped: Bool { true }

    init(terminal: TerminalView) {
        self.terminal = terminal
        super.init(frame: .zero)
        addSubview(terminal)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshMargins),
                                               name: TerminalView.nTheme, object: terminal)
    }
    required init?(coder: NSCoder) { nil }
    @objc private func refreshMargins() { needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        // Leave translucent terminal pixels to the renderer.
        let margins = NSBezierPath(rect: bounds)
        margins.append(NSBezierPath(rect: terminal.frame))
        margins.windingRule = .evenOdd
        terminal.terminalBackground.color.setFill()
        margins.fill()
    }
}

final class ShareTerminalViewport:NSScrollView {
    let terminal:TerminalView
    var terminalSize = NSSize(width:640,height:400) { didSet { needsLayout = true } }
    var isClipped:Bool { terminalSize.width > contentSize.width || terminalSize.height > contentSize.height }
    init(terminal:TerminalView) {
        self.terminal = terminal
        super.init(frame:.zero)
        drawsBackground = false; hasHorizontalScroller = true; hasVerticalScroller = true
        autohidesScrollers = true
        documentView = ShareTerminalCanvas(terminal:terminal)
        setAccessibilityIdentifier("share-terminal-viewport")
    }
    required init?(coder:NSCoder) { nil }
    override func layout() {
        super.layout()
        let size = NSSize(width:max(contentSize.width,terminalSize.width),height:max(contentSize.height,terminalSize.height))
        documentView?.setFrameSize(size)
        let frame = NSRect(x:(size.width-terminalSize.width)/2,y:(size.height-terminalSize.height)/2,
            width:terminalSize.width,height:terminalSize.height)
        if terminal.frame != frame {
            terminal.frame = frame
            documentView?.needsDisplay = true
        }
    }
}

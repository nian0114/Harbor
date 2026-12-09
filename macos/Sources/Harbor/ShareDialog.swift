import AppKit
import CHarbor
import HarborKit

/// FR-12 owner 共享对话框（对齐 linux/src/hb-share-dialog.c /
/// prototype openShareModal）：开启云端共享开关、参与权限、链接 + 配对码
/// （可复制/重新生成）、参与者列表（移除）、停止共享。
final class ShareDialog: NSObject {
    /// 自持有直到 sheet 关闭。
    private static var live: [ShareDialog] = []

    private weak var window: NSWindow?
    private weak var sess: Session?
    private let title: String
    private let host: String
    private var shareId: String?
    private var starting = false
    private var updating = false
    private var stopping = false
    private var modeUpdating = false
    private var regenerating = false
    private var ttlChoiceInitialized = false
    private var regenerateButton:HBtn!
    private let ttlPicker = NSPopUpButton()
    private let codeCaption = NSTextField(labelWithString:"")
    private let ttlChoices = [300,1800,3600,86400]
    private(set) var modal: HModal!
    private var modeRow: NSView!
    private var stopButton: HBtn!
    private var hintBox: NSView!
    private var hintActive = false
    private var participantsTitle: NSTextField!
    private var activePill: VPill!

    private var sw: VSwitch!
    private var enableRow: ShareEnableRow!
    private var modePop: ModalSegmentedControl!
    private var bodyBox: NSStackView!
    private var linkField: ShareLinkField!
    private var codeLbl: SharePairingCodeLabel!
    private var plist: NSStackView!
    private var emptyLbl: NSTextField!
    private var signedOut: NSView!
    private var obs: [NSObjectProtocol] = []

    /// 引擎无参与者枚举 API → 跟随事件/快照维护（对齐 dialog 的
    /// parts 表 + service participants() 种子）。
    private var parts: [ShareService.Part] = []
    private var renderedParts: [ShareService.Part]?
    private var participantRows: [UInt32: ShareParticipantRow] = [:]

    private init(sess: Session, title: String, host: String,
                 window: NSWindow?) {
        self.sess = sess; self.title = title; self.host = host
        self.window = window
    }

    @discardableResult
    static func present(sess: Session, title: String, host: String,
                        in window: NSWindow?) -> ShareDialog {
        let d = ShareDialog(sess: sess, title: title, host: host,
                            window: window)
        live.append(d)
        d.show()
        return d
    }

    // ---------------- 构造 ----------------

    private func rowLabel(_ t: String, size: CGFloat = 12,
                          bold: Bool = false) -> NSTextField {
        if size == 12 { return makeFormLabel(t) }
        let l = NSTextField(labelWithString: t)
        l.font = .systemFont(ofSize: size,
                             weight: bold ? .semibold : .regular)
        l.hbText = "text"
        return l
    }

    private func show() {
        activePill = VPill(L("共享中"), kind: .on)
        activePill.setAccessibilityIdentifier("share-active-status")
        activePill.setContentHuggingPriority(.required, for: .horizontal)
        activePill.setContentCompressionResistancePriority(.required, for: .horizontal)
        activePill.isHidden = true
        modal = HModal(title: L("共享 Console"), icon: "broadcast", iconSize: 13, pill: activePill)

        // 未登录提示
        signedOut = NSView()
        let so1 = vWrappedLabel(L("共享需要登录 Harbor 账号"),
            font: .systemFont(ofSize: 13, weight: .semibold), token: "text", lineHeight: 20)
        so1.alignment = .center
        let goBtn = HBtn(L("前往账号登录"), style: .primary)
        goBtn.target = self; goBtn.action = #selector(onGotoAccount)
        goBtn.setAccessibilityIdentifier("share-goto-account")
        goBtn.constrainToContent(minimumWidth: 72)
        [so1, goBtn].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            signedOut.addSubview($0)
        }
        NSLayoutConstraint.activate([
            so1.topAnchor.constraint(equalTo: signedOut.topAnchor,
                                     constant: 4),
            so1.leadingAnchor.constraint(equalTo: signedOut.leadingAnchor),
            so1.trailingAnchor.constraint(equalTo: signedOut.trailingAnchor),
            goBtn.topAnchor.constraint(equalTo: so1.bottomAnchor,
                                       constant: 12),
            goBtn.centerXAnchor.constraint(
                equalTo: signedOut.centerXAnchor),
            goBtn.bottomAnchor.constraint(
                equalTo: signedOut.bottomAnchor, constant: -4),
        ])

        // 开启云端共享 + 参与权限
        enableRow = ShareEnableRow(target: self, action: #selector(onSwitch))
        sw = enableRow.toggle
        modePop = ModalSegmentedControl([L("仅观看（只读）"), L("可协作输入")])
        modePop.setAccessibilityLabel(L("参与权限"))
        modePop.target = self; modePop.action = #selector(onMode)
        modePop.setAccessibilityIdentifier("share-mode")
        let mrow = formLabeledGroup(L("参与权限"), input: modePop)
        modeRow = mrow
        modeRow.setAccessibilityIdentifier("share-mode-row")
        let swRow = enableRow!
        ttlPicker.addItems(withTitles:[L("5 分钟"),L("30 分钟"),L("1 小时"),L("24 小时")])
        ttlPicker.selectItem(at:ttlChoices.firstIndex(of:Int(Vault.shared.settingsInt("share_guest_ttl",1800))) ?? 1)
        ttlPicker.target = self; ttlPicker.action = #selector(onTTL)
        ttlPicker.setAccessibilityIdentifier("share-guest-ttl")

        // 共享信息区
        bodyBox = NSStackView()
        bodyBox.orientation = .vertical
        bodyBox.alignment = .leading
        bodyBox.spacing = 13

        let lrow = ShareLinkField(value: { [weak self] in
            guard let self, !self.stopping, let sid = self.shareId,
                  !ShareService.shared.starting(sid) else { return nil }
            return ShareService.shared.link(sid)
        })
        linkField = lrow
        func appendField(_ field: NSView) {
            field.translatesAutoresizingMaskIntoConstraints = false
            bodyBox.addArrangedSubview(field)
            field.widthAnchor.constraint(equalTo: bodyBox.widthAnchor).isActive = true
        }

        appendField(modalSectionLabel(L("邀请加入")))
        codeCaption.font = .systemFont(ofSize:12,weight:.semibold); codeCaption.hbText = "text2"
        let codeHeader = NSStackView(views: [codeCaption, NSView()])
        codeHeader.orientation = .horizontal; codeHeader.alignment = .centerY; codeHeader.spacing = 8
        let rg = HBtn(L("重新生成"), sm: true)
        regenerateButton = rg
        rg.onTap = { [weak self] in self?.onRegen() }
        rg.setAccessibilityIdentifier("share-regen")
        codeHeader.addArrangedSubview(rg)
        codeHeader.translatesAutoresizingMaskIntoConstraints = false
        rg.constrainToContent()
        let crow = SharePairingCodeBox()
        codeLbl = crow.codeLabel
        appendField(formLabeledGroup(caption: codeHeader, input: crow))
        appendField(formLabeledGroup(L("共享链接"), input: lrow))

        participantsTitle = rowLabel("", bold: true)
        participantsTitle.setAccessibilityIdentifier("share-participants-title")
        emptyLbl = rowLabel(L("等待设备加入…可在同账号设备发现此会话，或使用链接和配对码加入。"), size: 12.5)
        emptyLbl.lineBreakMode = .byWordWrapping
        emptyLbl.maximumNumberOfLines = 0
        emptyLbl.setAccessibilityIdentifier("share-participants-empty")
        emptyLbl.hbText = "termDim"
        plist = NSStackView()
        plist.orientation = .vertical
        plist.alignment = .leading
        plist.spacing = 4
        let participantContent = VFlippedStack()
        participantContent.orientation = .vertical; participantContent.alignment = .leading; participantContent.spacing = 0
        for view in [emptyLbl as NSView, plist!] {
            view.translatesAutoresizingMaskIntoConstraints = false
            participantContent.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: participantContent.widthAnchor).isActive = true
        }
        appendField(formLabeledGroup(caption: participantsTitle, input: participantContent))

        // Only shared details collapse. The blue explanation remains visible off/on.
        [signedOut, swRow, mrow, formLabeledGroup(L("配对码有效期（修改后重新生成）"),input:formField(ttlPicker)), bodyBox].forEach { modal.addBody($0) }
        hintBox = vHintBox(ShareDialog.offHint)
        hintBox.setAccessibilityIdentifier("share-lifecycle-hint")
        modal.addBody(hintBox)
        stopButton = modal.addFootBtn(L("停止共享"), style: .danger, id: "share-stop") { [weak self] in self?.stop(close: true) }
        modal.moveFooterActionToLeading(stopButton)
        modal.addFootBtn(L("完成"), style: .primary, accept: true, id: "share-done")

        let nc = NotificationCenter.default
        obs.append(nc.addObserver(
            forName: ShareService.nChanged, object: nil,
            queue: .main) { [weak self] n in
                guard let self else { return }
                self.refresh()
            })
        obs.append(nc.addObserver(
            forName: ShareService.nOwnerEvent, object: nil,
            queue: .main) { [weak self] n in
                guard let self,
                      (n.object as? String) == self.shareId,
                      let ev = n.userInfo?["ev"]
                          as? ShareService.ShareEv else { return }
                self.onOwnerEv(ev)
            })

        if let s = sess, let sid = ShareService.shared.shareForSession(s) {
            shareId = sid
        }
        refresh()
        modal.present(kind: "share", in: window) { [weak self] _ in
            if let s = self {
                s.unsub()
                ShareDialog.live.removeAll { $0 === s }
            }
        }
    }

    private func unsub() {
        for o in obs { NotificationCenter.default.removeObserver(o) }
        obs = []
    }

    // ---------------- 参与者 ----------------

    private func refreshPlist() {
        guard renderedParts != parts else { return }
        renderedParts = parts
        let ids = Set(parts.map(\.id))
        for id in Array(participantRows.keys) where !ids.contains(id) {
            if let row = participantRows.removeValue(forKey: id) {
                plist.removeArrangedSubview(row); row.removeFromSuperview()
            }
        }
        plist.spacing = 0
        for (index, part) in parts.enumerated() {
            let last = index == parts.count-1
            let row: ShareParticipantRow
            if let existing = participantRows[part.id] {
                row = existing; row.update(part: part, last: last)
            } else {
                row = ShareParticipantRow(part: part, last: last) { [weak self] in
                    guard let sid = self?.shareId else { return }
                    ShareService.shared.kick(sid, part.id)
                }
                participantRows[part.id] = row
                row.translatesAutoresizingMaskIntoConstraints = false
                plist.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: plist.widthAnchor).isActive = true
            }
            if plist.arrangedSubviews[index] !== row {
                plist.removeArrangedSubview(row); plist.insertArrangedSubview(row, at: index)
            }
        }
        emptyLbl.isHidden = !parts.isEmpty
        participantsTitle.stringValue = String(format: L("参与者 (%d)"), parts.count)
    }

    // The service applies owner events before publishing them. Reuse that
    // snapshot so PAKE guests never inherit the owner's collaborative mode.
    private func onOwnerEv(_ ev: ShareService.ShareEv) {
        guard let shareId else { return }
        parts = ShareService.shared.participants(shareId)
        refreshPlist()
    }

    // ---------------- 动作 ----------------

    @objc private func onGotoAccount() {
        modal.dismiss(false) { [weak window] in
            (window as? MainWindow)?.showSectionByName("account")
        }
    }

    @objc private func onSwitch() {
        guard !updating, !starting, !stopping, let sess else { return }
        let svc = ShareService.shared
        if sw.isOn && shareId == nil {
            starting = true
            refresh()
            svc.start(sess: sess, title: title, host: host, mode: HB_SHARE_VIEW) { [weak self, weak window] sid, err in
                if let err, let root = window?.contentView { OperationFeedback.info(err, in: root, kind: .err) }
                guard let self else { return }
                self.starting = false
                self.shareId = sid
                self.refresh()
            }
        } else if !sw.isOn, shareId != nil {
            stop(close: false)
        }
    }

    @objc private func onMode() {
        guard !updating, !modeUpdating, !stopping, let sid = shareId else { return }
        modeUpdating = true
        let mode = modePop.selectedIndex == 1 ? HB_SHARE_COLLAB : HB_SHARE_VIEW
        ShareService.shared.setMode(sid, mode) { [weak self, weak window] error in
            if let root = window?.contentView {
                OperationFeedback.info(error ?? L("本机权限已更新，共享目录已确认；参与者生效状态以连接为准。"),
                    in: root, kind: error == nil ? .info : .err)
            }
            guard let self else { return }
            self.modeUpdating = false
            self.refresh()
        }
        refresh()
    }

    @objc private func onRegen() {
        guard let sid = shareId,!regenerating,!stopping else { return }
        regenerating = true
        ShareService.shared.regen(sid,ttl:ttlChoices[ttlPicker.indexOfSelectedItem]) { [weak self] error in
            guard let self else { return }
            self.regenerating = false
            if let error { OperationFeedback.info(error,in:self.modal,kind:.err) }
            self.refresh()
        }
        refresh()
    }
    @objc private func onTTL() {
        guard ttlChoices.indices.contains(ttlPicker.indexOfSelectedItem) else { return }
        Vault.shared.setSettingsInt("share_guest_ttl",Int64(ttlChoices[ttlPicker.indexOfSelectedItem]))
        if shareId != nil { onRegen() }
    }

    private func stop(close: Bool) {
        guard !stopping, let sid = shareId else { return }
        stopping = true
        refresh()
        ShareService.shared.stop(sid) { [weak self, weak window] result in
            if let root = window?.contentView { OperationFeedback.info(result.message, in: root, kind: result.isWarning ? .err : .info) }
            guard let self else { return }
            self.stopping = false
            self.shareId = nil
            self.parts = []
            if close { self.modal.dismiss(true) }
            else { self.refresh() }
        }
        refresh()
    }

    @objc private func onKick(_ b: NSButton) {
        guard let sid = shareId else { return }
        ShareService.shared.kick(sid, UInt32(b.tag))
    }

    // ---------------- refresh ----------------

    static var offHint: String { L("开启后可在 Android / 其它 Mac 上实时观看或协作本会话。画面与输入全程端到端加密。") }
    static var onHint: String { L("所有者关闭应用或断线后共享会结束（断线检测最长约 10 秒）；标签页蓝点表示共享连接已建立。完成或关闭此窗口不会停止共享。") }

    private func refresh() {
        let svc = ShareService.shared
        shareId = sess.flatMap { svc.shareForSession($0) }
        let active = shareId.map { !svc.starting($0) } ?? false
        let inAcct = SyncService.shared.state != .signedOut
        signedOut.isHidden = inAcct
        let pendingStart = starting || (shareId.map { svc.starting($0) } ?? false)
        activePill.isHidden = !active || pendingStart || stopping
        sw.isEnabled = inAcct && !pendingStart && !stopping
        ttlPicker.isEnabled = inAcct && !pendingStart && !stopping && !regenerating
        regenerateButton.isEnabled = active && !stopping && !regenerating
        enableRow.titleLabel.stringValue = stopping ? L("正在停止…") : pendingStart ? L("正在开启…") : L("开启云端共享")
        updating = true
        sw.setOn(active || pendingStart)
        modeRow.isHidden = !active
        modePop.isEnabled = active && !modeUpdating && !stopping
        bodyBox.isHidden = !active
        stopButton.isHidden = !active && !stopping
        stopButton.isEnabled = active && !stopping
        if active != hintActive {
            hintActive = active
            let replacement = vHintBox(active ? Self.onHint : Self.offHint)
            replacement.setAccessibilityIdentifier("share-lifecycle-hint")
            let index = modal.body.arrangedSubviews.firstIndex(of: hintBox)!
            modal.body.removeArrangedSubview(hintBox); hintBox.removeFromSuperview()
            hintBox = replacement
            modal.body.insertArrangedSubview(replacement, at: index)
            replacement.translatesAutoresizingMaskIntoConstraints = false
            replacement.widthAnchor.constraint(equalTo: modal.body.widthAnchor, constant: -44).isActive = true
        }
        defer { updating = false }
        guard let sid = shareId, active else {
            parts = []; linkField.link = nil; codeLbl.setCode(""); refreshPlist()
            return
        }
        parts = svc.participants(sid)
        refreshPlist()
        linkField.link = svc.link(sid)
        codeLbl.setCode(svc.code(sid) ?? "")
        let ttl = svc.guestTTL(sid)
        codeCaption.stringValue = String(format:L("配对码（%d 分钟内有效）"),ttl/60)
        if !ttlChoiceInitialized { ttlPicker.selectItem(at:ttlChoices.firstIndex(of:ttl) ?? 1); ttlChoiceInitialized = true }
        modePop.selectedIndex = svc.mode(sid) == HB_SHARE_COLLAB ? 1 : 0
    }
}

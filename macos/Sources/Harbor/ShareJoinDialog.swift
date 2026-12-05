import AppKit
import HarborKit

/// Keep the guest's draft until a real connection is available. The operation
/// cancellation belongs to this sheet, so closing it cannot open a late viewer.
final class ShareJoinDialog {
    typealias Completion = (ShareService.PeerCtx?, String?) -> Void
    typealias Join = (String, String, @escaping Completion) -> (() -> Void)
    let modal = HModal(title: L("加入共享会话"), icon: "link")
    let link = NSTextField()
    let code = SharePairingCodeField()
    let error = vWrappedLabel("", font: .systemFont(ofSize: 12), token: "red")
    private(set) var submit: HBtn!
    private let join: Join
    private let release: (ShareService.PeerCtx) -> Void
    private let onReady: (ShareService.PeerCtx) -> Void
    private var request: UUID?
    private var cancelRequest: (() -> Void)?
    private var closed = false
    private var parentClosing = false
    private var closeObserver: NSObjectProtocol?

    init(join: @escaping Join = ShareJoinDialog.startGuestJoin,
         release: @escaping (ShareService.PeerCtx) -> Void = { ShareService.shared.releasePeer($0) },
         onReady: @escaping (ShareService.PeerCtx) -> Void) {
        self.join = join; self.release = release; self.onReady = onReady
        link.setAccessibilityIdentifier("join-link"); link.setAccessibilityLabel(L("共享链接"))
        modal.addBody(formLabeledGroup(L("共享链接"), input: formField(link, placeholder: "harbor://share/...")))
        code.setAccessibilityLabel(L("配对码"))
        code.isBordered = false; code.drawsBackground = false; code.focusRingType = .none
        code.translatesAutoresizingMaskIntoConstraints = false
        let codeBox = ModalFieldBox(frame: .zero)
        codeBox.addSubview(code)
        NSLayoutConstraint.activate([
            codeBox.heightAnchor.constraint(equalToConstant: 36),
            code.leadingAnchor.constraint(equalTo: codeBox.leadingAnchor, constant: 13),
            code.trailingAnchor.constraint(equalTo: codeBox.trailingAnchor, constant: -13),
            code.centerYAnchor.constraint(equalTo: codeBox.centerYAnchor),
        ])
        modal.addBody(formLabeledGroup(L("配对码"), input: codeBox))
        code.applyTextStyle()
        modal.addBody(vHintBox(L("配对码仅在本地通过 PAKE 协商 E2EE 密钥，服务端无法解密画面。")))
        error.setAccessibilityIdentifier("share-join-error"); error.isHidden = true
        modal.addBody(error)
        modal.addFootBtn(L("取消"), accept: false)
        submit = modal.addFootBtn(L("加入"), style: .primary, accept: true, id: "share-join-confirm") { [weak self] in self?.start() }
    }

    func present(in window: NSWindow?) {
        if let window {
            closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                object: window, queue: .main) { [weak self] _ in
                    guard let self else { return }
                    self.parentClosing = true
                    self.modal.dismiss(false)
                }
        }
        // HModal releases this temporary ownership when it dismisses the sheet.
        modal.present(kind: "share-join", in: window) { [self] accepted in finish(accepted: accepted) }
    }

    private func showError(_ message: String) {
        error.stringValue = message; error.isHidden = false
        modal.refitToContent()
    }
    private func setPending(_ pending: Bool) {
        submit.isEnabled = !pending
        submit.titleText = pending ? L("连接中…") : L("加入")
        link.isEnabled = !pending; code.isEnabled = !pending
    }
    private func start() {
        guard !closed, request == nil else { return }
        let value = link.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let pairing = code.stringValue.filter { !$0.isWhitespace }
        guard !value.isEmpty, !pairing.isEmpty else { showError(L("需要链接和配对码")); return }
        guard ShareKit.parseLink(value)?.secret == true, ShareKit.codeValid(pairing),
              pairing.utf8.allSatisfy({ (48...57).contains($0) }) else {
            showError(L("链接或配对码无效")); return
        }
        error.isHidden = true
        let id = UUID(); request = id; setPending(true)
        let release = self.release
        let cancellation = join(value, pairing) { [weak self] peer, failure in
            guard let self, !self.closed, self.request == id else {
                if let peer { release(peer) }; return
            }
            self.request = nil; self.cancelRequest = nil; self.setPending(false)
            if let failure {
                if let peer { release(peer) }
                self.showError(failure); return
            }
            guard let peer else { self.showError(L("共享连接失败")); return }
            self.modal.dismiss(true) { [self] in
                defer { self.removeCloseObserver() }
                if self.parentClosing { release(peer) } else { self.onReady(peer) }
            }
        }
        // Validation/transport setup can fail synchronously; don't retain a
        // completed operation as the cancellation for the next retry.
        if request == id { cancelRequest = cancellation }
    }
    private func finish(accepted: Bool) {
        closed = true; request = nil
        let cancel = cancelRequest; cancelRequest = nil; cancel?()
        if !accepted { removeCloseObserver() }
    }
    private func removeCloseObserver() {
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
    }
    deinit { removeCloseObserver() }
    private static func startGuestJoin(_ link: String, _ code: String,
                                       completion: @escaping Completion) -> (() -> Void) {
        let service = ShareService.shared
        let peer = service.joinGuest(link, code, completion)
        return { [weak peer] in if let peer { service.releasePeer(peer) } }
    }
}

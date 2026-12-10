import AppKit
import CHarbor
import HarborKit

final class SerialTab: TermTab {
    let configuration: SerialConfiguration
    private(set) var connectionError: String?
    init(configuration: SerialConfiguration) {
        self.configuration = configuration
        super.init(title:configuration.summary,view:NSView())
        let terminal = TerminalView(); terminal.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(terminal)
        NSLayoutConstraint.activate([
            terminal.leadingAnchor.constraint(equalTo:view.leadingAnchor),terminal.trailingAnchor.constraint(equalTo:view.trailingAnchor),
            terminal.topAnchor.constraint(equalTo:view.topAnchor),terminal.bottomAnchor.constraint(equalTo:view.bottomAnchor)])
        term = terminal; iconName = "plug"
    }
    override var wsIconName: String { "plug" }
    override var wsHeadIconName: String { "plug" }
    override var sessionListIcon: String { "plug" }
    override var wsBarTitle: String { configuration.summary }
    override var wsHeadTitle: String { configuration.summary }
    override var shareHost: String { configuration.device }
    override var sessionListDetail: String { connectionError ?? configuration.summary + " · " + sessionListState.label }
    override var wakeReconnectable: Bool { false }
    override func wsClone() -> TermTab? { nil } // One owner per physical port.
    override func applyHistoryEnabled() {
        if let session { hb_session_set_history(session.sess,false) }
    }
    override func start(reuse: OpaquePointer? = nil) {
        guard let term else { return }
        resetExit(); connectionError = nil; title = configuration.summary
        let grid = term.sessionGrid()
        let candidate = Session(serial:configuration,rows:Int32(grid.rows),cols:Int32(grid.cols),
            scrollback:Int32(Vault.shared.setting("scrollback") ?? "10000") ?? 10000,reuse:reuse)
        guard candidate.sess != nil else {
            connectionError = candidate.serialError ?? L("无法打开串口")
            statusDot = Theme.dotErr; showExit(code:-1,reason:connectionError!); return
        }
        candidate.onEvent = { [weak self,weak term] event in
            guard let self else { return }
            switch event.type {
            case HB_SESS_EV_OUTPUT: term?.poke()
            case HB_SESS_EV_BELL: term?.bell()
            case HB_SESS_EV_EXIT:
                self.statusDot = Theme.dotErr
                self.showExit(code:event.code,reason:event.code == 0 ? L("串口已关闭") : L("串口已断开"))
            default: break
            }
        }
        term.session = candidate; session = candidate; statusDot = Theme.dotOk
        applyHistoryEnabled(); applyWatch(); candidate.drain()
    }
}

import AppKit
import CHarbor
import HarborKit

/// Workspace 目标选择器（对齐 linux hb_workspace_pick_targets）：
/// 勾选 2–4 个分屏目标（Local + 各 host），创建后并排铺一行。
/// 用 NSAlert + accessoryView 承载 → DialogRegistry 自动可驱动。
final class WsPickSheet: NSObject {
    /// 自持有直到 sheet 关闭（NSButton.target 不 retain）。
    private static var live: [WsPickSheet] = []

    private weak var window: MainWindow?
    private weak var alertRef: NSAlert?
    private var checks: [(btn: NSButton, kind: String)] = []

    init(window: MainWindow) { self.window = window }

    func present() {
        WsPickSheet.live.append(self)
        let a = NSAlert()
        a.messageText = L("新建 Workspace")
        a.informativeText = L("选择 2–4 个分屏目标（并排一行）")
        a.addButton(withTitle: L("创建 Workspace"))
        a.addButton(withTitle: L("取消"))
        let acc = NSView()
        acc.translatesAutoresizingMaskIntoConstraints = false
        addRow(acc, L("Local · 本地终端 1"), "local", "local")
        addRow(acc, L("Local · 本地终端 2"), "local-2", "local")
        let store = HostStore(); store.reload()
        for host in store.hosts where HostRoutes.isSSH(host)
            && HostRoutes.validate([host.id], targetID: nil, hosts: store.hosts) == nil {
            addRow(acc, host.label + " · ssh, " + (host.user.isEmpty ? "?" : host.user),
                   "pick-" + host.id, host.id)
        }
        var prev: NSView = acc
        for (b, _) in checks {
            NSLayoutConstraint.activate([
                b.leadingAnchor.constraint(equalTo: acc.leadingAnchor,
                                           constant: 4),
                prev === acc
                    ? b.topAnchor.constraint(equalTo: acc.topAnchor,
                                             constant: 6)
                    : b.topAnchor.constraint(equalTo: prev.bottomAnchor,
                                             constant: 4),
            ])
            prev = b
        }
        NSLayoutConstraint.activate([
            acc.widthAnchor.constraint(equalToConstant: 300),
            prev.bottomAnchor.constraint(equalTo: acc.bottomAnchor,
                                         constant: -4),
        ])
        a.accessoryView = acc
        alertRef = a
        updateCreate()
        DialogRegistry.shared.present(alert: a, kind: "ws-pick",
                                      in: window, waitForDismissal: true) { [weak self] ok in
            defer {
                if let s = self {
                    WsPickSheet.live.removeAll { $0 === s }
                }
            }
            guard ok, let self, let w = self.window else { return }
            self.finish(w)
        }
    }

    private func addRow(_ acc: NSView, _ t: String, _ aid: String,
                        _ kind: String) {
        let b = NSButton(checkboxWithTitle: t, target: self,
                         action: #selector(toggle(_:)))
        b.translatesAutoresizingMaskIntoConstraints = false
        b.setAccessibilityIdentifier(aid)
        b.font = .systemFont(ofSize: 12)
        acc.addSubview(b)
        checks.append((b, kind))
    }
    @objc private func toggle(_ b: NSButton) { updateCreate() }
    private func updateCreate() {
        let n = checks.filter { $0.btn.state == .on }.count
        alertRef?.buttons.first?.isEnabled = (n >= 2 && n <= 4)
    }
    private func finish(_ w: MainWindow) {
        let selected = checks.filter { $0.btn.state == .on }.map { $0.kind }
        let store = HostStore(); store.reload()
        guard (2...4).contains(selected.count), selected.allSatisfy({ kind in
            kind == "local" || (store.hosts.contains { $0.id == kind && HostRoutes.isSSH($0) }
                && HostRoutes.validate([kind], targetID: nil, hosts: store.hosts) == nil)
        }) else {
            terminalInputFeedback(L("Workspace 目标已变更，请重新选择"), in: w.content)
            return
        }
        let leaves = selected.compactMap { kind -> TermTab? in
            if kind == "local" { return TermTab.local(rows: 24, cols: 80) }
            guard let host = store.hosts.first(where: { $0.id == kind }) else { return nil }
            return SSHTab(hostId: kind, quickTarget: nil, window: w, title: host.label)
        }
        w.openWorkspace(leaves: leaves)
    }
}
